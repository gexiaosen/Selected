import Foundation

/// 动态标的池的全市场发现（每个交易日一次，随 ETF 轮动日更任务执行）。
///
/// 数据源：
/// 1. 东财全量 ETF 清单（`push2delay2`，每页 100，全量约 15 页）→ 代码/名称/成交额/上市日
/// 2. 天天基金基本概况 HTML → 「跟踪标的」官方指数名
/// 3. 腾讯前复权日线（复用 `EtfRotationJob.fetchBars`）→ 判 60 日历史 + 20 日均额
///
/// 入池规则（与回测共用 `EtfRotationUniverseRules`）：
/// 名称/跟踪指数属于 A 股股票型 ETF（剔除债券/货币/跨境/商品/增强/主动/联接）
/// · 上市满 60 个交易日
/// · 近 20 个交易日日均成交额 ≥ 5000 万
/// 满足后写入 `rot_universe`（source=auto，added_date=当天）；条件未满足的进 `rot_candidates` 待复查。
/// 同一指数只留流动性最好的一只由策略选股时按 20 日均额动态去重，不在这里删候选。
public enum EtfRotationUniverseDiscovery {

    public struct ListedFund: Sendable, Equatable {
        public let code: String
        public let name: String
        public let amount: Double
        public let listedDate: String

        public var symbol: String {
            (code.hasPrefix("5") ? "sh" : "sz") + code
        }
    }

    public struct SyncSummary: Sendable {
        public var listAvailable = false
        public var scanned = 0
        public var checked = 0
        public var added: [String] = []
        public var pending: [String] = []
        public var rejected: [String] = []
        public var removed: [String] = []
    }

    // MARK: - 全量清单

    /// 拉取东财当前存续 ETF 清单；任何一页失败都整轮作废（防止把"半截清单"当成全市场）。
    public static func fetchAllETFList() -> [ListedFund]? {
        let pz = 100
        let maxPages = 20
        var out: [ListedFund] = []
        var total = -1
        for page in 1...maxPages {
            let url = DataSourceEndpoints.eastmoneyFundList
                + "?pn=\(page)&pz=\(pz)&po=1&np=1&fltt=2&invt=2&fid=f6"
                + "&fs=b:MK0021&fields=f12,f14,f2,f3,f6,f26"
            guard let text = DataSources.httpGet(url, referer: DataSourceEndpoints.eastmoneyReferer,
                                                 retries: 1),
                  let data = text.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let d = obj["data"] as? [String: Any] else {
                DataSources.logDataSource("etfrot", "universe_list_failed",
                                          "东财 ETF 清单第 \(page) 页取数失败 → 本轮发现跳过")
                return nil
            }
            if total < 0 { total = (d["total"] as? Int) ?? (d["total"] as? NSNumber)?.intValue ?? 0 }
            let raw: [[String: Any]]
            if let arr = d["diff"] as? [[String: Any]] {
                raw = arr
            } else if let dict = d["diff"] as? [String: Any] {
                raw = dict.values.compactMap { $0 as? [String: Any] }
            } else {
                raw = []
            }
            if raw.isEmpty { break }
            for r in raw {
                guard let code = r["f12"] as? String, DataSourceEndpoints.isSixDigitCode(code),
                      let name = r["f14"] as? String, !name.isEmpty else { continue }
                let amt = (r["f6"] as? NSNumber)?.doubleValue ?? 0
                let listed = formatListedDate(r["f26"])
                out.append(ListedFund(code: code, name: name, amount: amt, listedDate: listed))
            }
            if raw.count < pz { break }
            if total > 0 && out.count >= total { break }
        }
        return out.isEmpty ? nil : out
    }

    static func formatListedDate(_ value: Any?) -> String {
        let s: String
        if let n = value as? NSNumber { s = String(n.intValue) }
        else if let t = value as? String { s = t.filter(\.isNumber) }
        else { return "" }
        guard s.count == 8 else { return "" }
        return "\(s.prefix(4))-\(s.dropFirst(4).prefix(2))-\(s.dropFirst(6).prefix(2))"
    }

    /// 天天基金基本概况页里的「跟踪标的」；取不到返回空串（不阻断，按名称归一化兜底）。
    public static func fetchTrackingIndex(code: String) -> String {
        guard DataSourceEndpoints.isSixDigitCode(code) else { return "" }
        let url = DataSourceEndpoints.eastmoneyFundProfile + code + ".html"
        guard let html = DataSources.httpGet(url, referer: DataSourceEndpoints.eastmoneyFundProfileReferer,
                                             retries: 1),
              let regex = try? NSRegularExpression(
                pattern: "跟踪标的</th>\\s*<td[^>]*>([^<]+)</td>", options: []) else { return "" }
        let ns = html as NSString
        guard let m = regex.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges > 1 else { return "" }
        return ns.substring(with: m.range(at: 1))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - 同步

    /// 全市场发现一次：剔除消失标的、检查未知高流动性/待复查候选、合格者入池。
    public static func sync(today: String, shouldStop: () -> Bool = { false }) async -> SyncSummary {
        var sum = SyncSummary()
        guard !shouldStop() else { return sum }
        guard let list = fetchAllETFList() else { return sum }
        sum.listAvailable = true
        sum.scanned = list.count
        EtfRotationStore.seedUniverseIfNeeded()

        // 1) 消失的权益 ETF 标永久剔除（国债防守不在清单口径内，跳过）
        let universe = EtfRotationStore.allUniverse()
        var universeSymbols = Set(universe.map(\.symbol))
        let listSymbols = Set(list.map(\.symbol))
        let gone = universe.filter {
            !$0.isDefense && ($0.removedDate ?? "").isEmpty && !listSymbols.contains($0.symbol)
        }.map(\.symbol).sorted()
        if !gone.isEmpty {
            EtfRotationStore.markUniverseRemoved(symbols: gone, date: today)
            sum.removed = gone
        }

        // 2) 未知标的：当前成交额 ≥ 5000 万才进入初筛（避免把上千只低流动性老基金拉一遍）
        let rejected = EtfRotationStore.candidates()
        for row in list {
            if shouldStop() { break }
            let sym = row.symbol
            if universeSymbols.contains(sym) { continue }
            let prior = rejected[sym]
            if prior?.status == "rejected" { continue }
            if prior == nil {
                guard row.amount >= EtfRotationUniverseRules.minAvgAmount20 else { continue }
                guard EtfRotationUniverseRules.isEligibleEquityName(row.name) else { continue }
            }
            sum.checked += 1

            let indexName: String = {
                if let old = prior?.indexName, !old.isEmpty { return old }
                let fetched = fetchTrackingIndex(code: row.code)
                return fetched.isEmpty ? EtfRotationUniverseRules.normalizedName(row.name) : fetched
            }()
            guard EtfRotationUniverseRules.isEligibleTrackingIndex(indexName) else {
                let c = EtfRotationStore.DiscoveryCandidate(
                    symbol: sym, name: row.name, indexName: indexName, listedDate: row.listedDate,
                    status: "rejected", reason: "跟踪指数不符：" + indexName,
                    firstSeen: prior?.firstSeen ?? today, lastChecked: today)
                EtfRotationStore.saveCandidate(c, today: today)
                sum.rejected.append(sym)
                continue
            }

            let got = await EtfRotationJob.fetchBars(symbol: sym, full: true, shouldStop: shouldStop)
            if got.failed || got.bars.isEmpty {
                let c = EtfRotationStore.DiscoveryCandidate(
                    symbol: sym, name: row.name, indexName: indexName, listedDate: row.listedDate,
                    status: "pending", reason: "日线取数失败",
                    firstSeen: prior?.firstSeen ?? today, lastChecked: today)
                EtfRotationStore.saveCandidate(c, today: today)
                sum.pending.append(sym)
                continue
            }
            _ = try? EtfRotationStore.saveBars(symbol: sym, bars: got.bars)

            let completed = EtfRotationJob.completedBars(
                [sym: got.bars], today: today, minutesOfDay: ChinaTime.minutesOfDay())[sym] ?? got.bars
            var reason = ""
            if completed.count < EtfRotationUniverseRules.minHistoryDays + 1 {
                reason = "上市不足 60 个交易日"
            } else {
                let tail = completed.suffix(EtfRotationRule.volWindow)
                let avg = tail.reduce(0.0) { $0 + $1.amount } / Double(max(tail.count, 1))
                if avg < EtfRotationUniverseRules.minAvgAmount20 {
                    reason = "20 日均额不足 5000 万"
                }
            }
            if !reason.isEmpty {
                let c = EtfRotationStore.DiscoveryCandidate(
                    symbol: sym, name: row.name, indexName: indexName, listedDate: row.listedDate,
                    status: "pending", reason: reason,
                    firstSeen: prior?.firstSeen ?? today, lastChecked: today)
                EtfRotationStore.saveCandidate(c, today: today)
                sum.pending.append(sym)
                continue
            }

            let item = EtfRotationUniverseItem(
                symbol: sym, name: row.name, indexName: indexName, listedDate: row.listedDate,
                addedDate: today, removedDate: nil, source: "auto")
            EtfRotationStore.addUniverseItem(item)
            EtfRotationStore.removeCandidate(symbol: sym)
            universeSymbols.insert(sym)
            sum.added.append(sym)
        }

        let stamp = ChinaTime.stamp()
        try? EtfRotationStore.setMeta("universe_last_sync", value: today)
        try? EtfRotationStore.setMeta("universe_last_sync_at", value: stamp)
        try? EtfRotationStore.setMeta("universe_last_added", value: sum.added.joined(separator: ","))
        try? EtfRotationStore.setMeta("universe_last_removed", value: sum.removed.joined(separator: ","))
        DataSources.logDataSource(
            "etfrot", "universe_sync",
            "全市场 \(sum.scanned) 只｜检查 \(sum.checked)｜新入池 \(sum.added.count)"
            + "｜待复查 \(sum.pending.count)｜剔除 \(sum.removed.count)")
        return sum
    }
}
