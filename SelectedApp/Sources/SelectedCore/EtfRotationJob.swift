import Foundation

/// 周频 ETF 动量轮动的日更任务（调度器入口，15:12）。
///
/// ## 流程
/// 1. 全市场发现新 ETF（每个交易日一次）→ 动态池 `rot_universe`；
/// 2. 拉动态池全部 ETF 的腾讯前复权日线（首次/定期全量翻页补齐历史，平时只拉最近 640 根增量合并）并落库 `rot_bars`；
/// 3. 从库里读回全部日线 → 算最新一期信号 → 落 `rot_signals`；
/// 4. 返回摘要给调度通知。
///
/// ## 时点
/// 收盘 15:00 定稿，排在板块热度（15:10）之后、涨停统计（15:15）之前：
/// 日线数据是行情自身状态，不需要等交易所延迟发布。
///
/// ## 数据源口径
/// 只接受腾讯**前复权**日线（`KLineSource.tencent`）。同花顺兜底只有 140 根、新浪是不复权，
/// 混进来会让动量/均线口径漂移 ⇒ 非腾讯来源一律按失败跳过该只，由调度器窗口内重试。
public enum EtfRotationJob {

    public enum Failure: LocalizedError {
        case fetchFailed(String)
        case insufficientHistory(String)

        public var errorDescription: String? {
            switch self {
            case .fetchFailed(let why):
                return "ETF 轮动日线取数失败：\(why)"
            case .insufficientHistory(let why):
                return "ETF 轮动历史数据不足（\(why)），调度器将在窗口内自动重试"
            }
        }
    }

    /// 定时任务跑一次：休市直接跳过；首次/每 30 天自动全量翻页刷新历史。
    ///
    /// - Parameter force: 手动「更新」按钮用 —— 跳过交易日闸门（周末也能把最新数据补齐）
    /// - Parameter fullRefresh: 强制全量重拉历史（qfq 除权后旧价会有调整，定期对齐）
    /// - Returns: `status` = `ok` / `not_trading_day` / `cancelled`
    public static func run(force: Bool = false, fullRefresh: Bool = false,
                           shouldStop: () -> Bool = { false }) async throws -> [String: Any] {
        let started = Date()
        let today = ChinaTime.day()

        if !force {
            if case .closed(let reason) = DataSources.tradingDayVerdict() {
                DataSources.logDataSource("etfrot", "skip_not_trading_day",
                                          "非交易日（\(reason)）→ 跳过 ETF 轮动")
                return ["status": "not_trading_day", "trading_day_reason": reason, "date": today]
            }
        }

        // 动态池种子（首次运行幂等写入）
        EtfRotationStore.seedUniverseIfNeeded()

        // 每天第一次运行做一轮全市场发现（新 ETF 自动入池 / 消失标的剔除）
        var syncSummary = EtfRotationUniverseDiscovery.SyncSummary()
        if EtfRotationStore.meta("universe_last_sync") != today {
            syncSummary = await EtfRotationUniverseDiscovery.sync(today: today, shouldStop: shouldStop)
            if shouldStop() { return ["status": "cancelled", "date": today] }
        }

        // 首次（库内无数据）或距上次全量刷新超过 30 天 → 全量翻页
        let existing = Dictionary(uniqueKeysWithValues:
            EtfRotationStore.coverage().map { ($0.symbol, $0) })
        let lastFull = EtfRotationStore.meta("last_full_refresh") ?? ""
        let needFull = fullRefresh || existing[EtfRotationPool.benchmark.symbol] == nil
            || lastFull.isEmpty || daysBetween(lastFull, today) >= 30

        // 动态池（补齐防守与基准，防种子表被异常改空）
        var universe = EtfRotationStore.activeUniverse()
        if !universe.contains(where: { $0.symbol == EtfRotationPool.defense.symbol }) {
            universe.append(EtfRotationUniverseItem(
                symbol: EtfRotationPool.defense.symbol, name: EtfRotationPool.defense.name,
                indexName: "", listedDate: "", addedDate: EtfRotationUniverseSeed.date, source: "defense"))
        }
        if !universe.contains(where: { $0.symbol == EtfRotationPool.benchmark.symbol }) {
            universe.append(EtfRotationUniverseItem(
                symbol: EtfRotationPool.benchmark.symbol, name: EtfRotationPool.benchmark.name,
                indexName: "沪深300指数", listedDate: "", addedDate: EtfRotationUniverseSeed.date, source: "seed"))
        }

        var failed: [String] = []
        var fetchedCount = 0
        for item in universe {
            if shouldStop() { return ["status": "cancelled", "date": today] }
            let fullForItem = needFull || existing[item.symbol] == nil
            let got = await fetchBars(symbol: item.symbol, full: fullForItem, shouldStop: shouldStop)
            if got.failed {
                failed.append(item.symbol)
                continue
            }
            if got.bars.isEmpty { continue }
            if shouldStop() { return ["status": "cancelled", "date": today] }
            do {
                try EtfRotationStore.saveBars(symbol: item.symbol, bars: got.bars)
                fetchedCount += got.bars.count
            } catch {
                failed.append(item.symbol)
            }
        }
        if shouldStop() { return ["status": "cancelled", "date": today] }

        // 从库里读回全部日线再算信号（保证与回测读的是同一份数据）。
        // 手动「更新」可能在盘中触发：未到收盘定稿（15:05）前剔除当日未完成 bar，
        // 避免周五盘中一根半截 K 线被算成「周收盘调仓单」。
        var symbols = Set(universe.map(\.symbol))
        symbols.insert(EtfRotationPool.benchmark.symbol)
        symbols.insert(EtfRotationPool.defense.symbol)
        let rawBars = EtfRotationStore.allBars(symbols: Array(symbols))
        let bars = completedBars(rawBars, today: today, minutesOfDay: ChinaTime.minutesOfDay())
        let benchCount = bars[EtfRotationPool.benchmark.symbol]?.count ?? 0
        let defenseCount = bars[EtfRotationPool.defense.symbol]?.count ?? 0
        guard benchCount > 0, defenseCount > 0 else {
            let why = failed.isEmpty ? "沪深300ETF / 国债ETF 日线为空" : "失败标的：\(failed.joined(separator: "、"))"
            throw Failure.fetchFailed(why)
        }
        guard let signal = EtfRotation.computeSignal(bars: bars, universe: universe) else {
            throw Failure.insufficientHistory("有效日线不足，无法计算信号")
        }
        if needFull && failed.isEmpty {
            try? EtfRotationStore.setMeta("last_full_refresh", value: today)
        }
        let stamp = ChinaTime.stamp()
        do {
            try EtfRotationStore.saveSignal(signal, at: stamp)
            try EtfRotationStore.setMeta("last_run_at", value: stamp)
        } catch {
            throw Failure.fetchFailed("落库失败：\(error)")
        }

        let elapsed = Date().timeIntervalSince(started)
        DataSources.logDataSource(
            "etfrot", "etfrot_ok",
            "\(signal.date) 信号落库｜闸门\(signal.gateOn ? "开" : "关")"
            + "｜股票仓位 \(Int((signal.equityWeight * 100).rounded()))%"
            + "｜拉取 \(fetchedCount) 根｜耗时 \(String(format: "%.1f", elapsed))s")

        var json: [String: Any] = [
            "status": "ok",
            "date": signal.date,
            "gate": signal.gateOn,
            "sh_close": signal.shClose,
            "sh_ma": signal.shMA,
            "sh_gap_pct": signal.shGapPct,
            "equity_weight": signal.equityWeight,
            "defense_weight": signal.defenseWeight,
            "weekly_close": signal.isWeeklyClose,
            "picks": signal.picks.map {
                ["symbol": $0.symbol, "name": $0.name,
                 "momentum_pct": $0.momentumPct, "weight": $0.weight] as [String: Any]
            },
            "fetched_bars": fetchedCount,
            "failed": failed,
            "elapsed_s": elapsed,
            "universe_total": universe.count,
            "universe_added": syncSummary.added,
            "universe_removed": syncSummary.removed,
        ]
        if let s = signal.sigmaPct { json["sigma_pct"] = s }
        return json
    }

    /// 只保留已收盘定稿的日线：交易日 15:05 前剔除 `today` 当天的未完成 bar。
    /// 周末/节假日 `today` 本来就没有 bar，原样返回（纯函数，供单测）。
    static func completedBars(_ bars: [String: [EtfRotationBar]],
                              today: String, minutesOfDay: Int) -> [String: [EtfRotationBar]] {
        guard minutesOfDay < 15 * 60 + 5 else { return bars }
        var out = bars
        for (symbol, rows) in bars where rows.contains(where: { $0.day >= today }) {
            out[symbol] = rows.filter { $0.day < today }
        }
        return out
    }

    // MARK: - 取数

    struct FetchResult {
        let bars: [EtfRotationBar]
        let failed: Bool
    }

    /// 拉单只 ETF 的日线：`full` 时按日期向历史翻页（单页 640 根），否则只拉最近一页合并。
    static func fetchBars(symbol: String, full: Bool,
                          shouldStop: () -> Bool = { false }) async -> FetchResult {
        var merged: [String: EtfRotationBar] = [:]
        var before: Date?
        var earliest: String?
        let maxPages = full ? 12 : 1
        var anyTencent = false
        var sawFailure = false

        for page in 0..<maxPages {
            if shouldStop() { break }
            guard let res = await KLineService.fetchKLine(fullCode: symbol, period: .daily,
                                                          count: 640, before: before) else {
                sawFailure = true
                break
            }
            // 只认腾讯前复权（见类注释：兜底源口径不同）
            guard res.source == .tencent, !res.items.isEmpty else {
                sawFailure = true
                break
            }
            anyTencent = true
            for it in res.items {
                guard it.open > 0, it.close > 0 else { continue }
                merged[it.date] = EtfRotationBar(day: it.date, open: it.open, high: it.high,
                                                 low: it.low, close: it.close,
                                                 volume: it.volume, amount: it.amount)
            }
            guard let first = res.items.first?.date else { break }
            if res.items.count < 640 || first <= EtfRotationRule.historyStart { break }
            if let e = earliest, first >= e { break }
            earliest = first
            guard let d = ChinaTime.parseDay(first) else { break }
            before = d
            if page + 1 < maxPages {
                try? await Task.sleep(nanoseconds: 80_000_000)
            }
        }
        if !anyTencent {
            return FetchResult(bars: [], failed: sawFailure)
        }
        // 增量模式只取最近 30 个交易日？不——保存整页，旧行由 OR REPLACE 覆盖为最新前复权值；
        // 这也会顺带修正近 640 天内的历史复权价。
        let bars = merged.values.sorted { $0.day < $1.day }
        return FetchResult(bars: bars, failed: false)
    }

    /// 两个 `yyyy-MM-dd` 日期之间相差的自然日数（解析失败按 0：不触发全量）
    static func daysBetween(_ from: String, _ to: String) -> Int {
        guard let a = ChinaTime.parseDay(from), let b = ChinaTime.parseDay(to) else { return 0 }
        return Int(b.timeIntervalSince(a) / 86400)
    }
}