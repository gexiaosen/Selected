import XCTest
@testable import SelectedCore

/// 周频 ETF 动量轮动 v1.0 的规则回归：
/// · 核心计算（闸门 / 动量前 3 / 波动率目标 / 目标权重）用合成日线钉住；
/// · 与 Python 参考实现（`docs/策略调优/etf轮动`）的对照测试：用同一份日线数据复算
///   回测与最新信号，必须复现 `results_v1.json` 的结论（数据目录不在时自动跳过）。
final class EtfRotationTests: XCTestCase {

    // MARK: - 合成数据工具

    /// 生成一段等间隔交易日（只跳周末），从 `start` 起 `count` 天
    private func weekdays(from start: String, count: Int) -> [String] {
        var out: [String] = []
        var cur = start
        while out.count < count {
            guard let d = ChinaTime.parseDay(cur) else { break }
            let wd = ChinaTime.weekday(d)
            if wd != 1 && wd != 7 { out.append(cur) }
            cur = ChinaTime.shiftDays(cur, 1) ?? cur
            if cur == "" { break }
        }
        return out
    }

    /// 按收盘价序列造日线（开=前收，高/低=收盘，量额固定）
    private func bars(days: [String], closes: [Double]) -> [EtfRotationBar] {
        var out: [EtfRotationBar] = []
        for (i, d) in days.enumerated() where i < closes.count {
            let c = closes[i]
            let o = i > 0 ? closes[i - 1] : c
            out.append(EtfRotationBar(day: d, open: o, high: max(o, c), low: min(o, c),
                                      close: c, volume: 1000, amount: 1_000_000))
        }
        return out
    }

    private func makeMarket(days: [String], benchSlope: Double, includeBenchGateUp: Bool = true) -> [String: [EtfRotationBar]] {
        var m: [String: [EtfRotationBar]] = [:]
        let n = days.count
        // 沪深300ETF：linear 走势（benchSlope>0 在均线上方开闸）
        let benchCloses = (0..<n).map { 100.0 * (1 + benchSlope * Double($0)) }
        m["sh510300"] = bars(days: days, closes: benchCloses)
        // 国债ETF：几乎不走
        m["sh511010"] = bars(days: days, closes: Array(repeating: 100.0, count: n))
        // 4 只候选：不同斜率；整体斜率决定波动率大小
        for (k, item) in Array(EtfRotationPool.equity.enumerated().prefix(4)) where item.symbol != EtfRotationPool.benchmark.symbol {
            let slope = 0.002 + Double(k) * 0.0008
            let closes = (0..<n).map { 10.0 * pow(1 + slope, Double($0)) }
            m[item.symbol] = bars(days: days, closes: closes)
        }
        return m
    }

    // MARK: - 规则

    func testGateClosedGoesAllTreasury() {
        let days = weekdays(from: "2026-01-01", count: 160)
        // 基准一路下行：收盘 < MA120 → 闸门关
        let m = makeMarket(days: days, benchSlope: -0.001)
        let sig = EtfRotation.computeSignal(bars: m)
        XCTAssertNotNil(sig)
        XCTAssertFalse(sig!.gateOn)
        XCTAssertEqual(sig!.equityWeight, 0, accuracy: 1e-12)
        XCTAssertEqual(sig!.defenseWeight, 1, accuracy: 1e-12)
        XCTAssertTrue(sig!.picks.isEmpty)
    }

    func testGateOpenPicksTop3Momentum() {
        let days = weekdays(from: "2026-01-01", count: 160)
        let m = makeMarket(days: days, benchSlope: 0.0005)
        let sig = EtfRotation.computeSignal(bars: m)!
        XCTAssertTrue(sig.gateOn)
        XCTAssertEqual(sig.picks.count, 3, "动量前 3 等权")
        // 斜率最大的 3 只：池中第 4、3、2 只（k=3>2>1）
        let names = sig.picks.map(\.name)
        let expect = [EtfRotationPool.equity[3].name, EtfRotationPool.equity[2].name, EtfRotationPool.equity[1].name]
        XCTAssertEqual(names, expect, "按 60 日动量降序取前 3")
        XCTAssertTrue(sig.picks[0].momentumPct > sig.picks[1].momentumPct)
        // 权重和 = 1（股票 + 国债）
        let total = sig.picks.reduce(0.0) { $0 + $1.weight } + sig.defenseWeight
        XCTAssertEqual(total, 1.0, accuracy: 1e-9)
        // 单调上涨 → 波动率接近 0 → 不加杠杆（scale=1）
        XCTAssertEqual(sig.equityWeight, 1.0, accuracy: 1e-6)
        XCTAssertEqual(sig.defenseWeight, 0, accuracy: 1e-6)
    }

    func testVolTargetScalesEquityAndPutsRestInTreasury() {
        let days = weekdays(from: "2026-01-01", count: 160)
        var m = makeMarket(days: days, benchSlope: 0.0005)
        // 给 3 只候选 ETF 注入 ±3% 隔日震荡（年化波动 ≈ 45% > 20%）→ 股票总仓位 < 1
        for idx in [1, 2, 3] {
            let sym = EtfRotationPool.equity[idx].symbol
            var closes: [Double] = []
            for i in 0..<days.count {
                let base = 10.0 * pow(1.002, Double(i))
                let wobble = (i % 2 == 0) ? 1.03 : 1.0 / 1.03
                closes.append(base * wobble)
            }
            m[sym] = bars(days: days, closes: closes)
        }
        let sig = EtfRotation.computeSignal(bars: m)!
        XCTAssertTrue(sig.gateOn)
        guard let sigmaPct = sig.sigmaPct else { return XCTFail("应有 σ 估计") }
        XCTAssertGreaterThan(sigmaPct, 20)
        let expectScale = min(1.0, 20.0 / sigmaPct)
        XCTAssertEqual(sig.equityWeight, expectScale, accuracy: 0.02)
        XCTAssertEqual(sig.defenseWeight, 1 - expectScale, accuracy: 0.02)
        for p in sig.picks {
            XCTAssertEqual(p.weight, expectScale / 3, accuracy: 0.01)
        }
    }

    func testInsufficientHistoryReturnsNil() {
        let days = weekdays(from: "2026-01-01", count: 30)
        let m = makeMarket(days: days, benchSlope: 0.001)
        // 有数据但不足 120 日 → 信号可算（闸门默认关，防御 100%）
        let sig = EtfRotation.computeSignal(bars: m)
        XCTAssertNotNil(sig)
        XCTAssertFalse(sig!.gateOn, "算不出 MA120 时闸门按关闭处理")
        XCTAssertNil(EtfRotation.computeSignal(bars: [:]))
    }

    // MARK: - 少动：只认周收盘调仓单

    private func fakeSignal(date: String, weekly: Bool) -> EtfRotationSignal {
        EtfRotationSignal(date: date, gateOn: false, shClose: 4, shMA: 4.2,
                          shGapPct: -4.7, sigmaPct: nil, equityWeight: 0,
                          defenseWeight: 1, defenseClose: 142, picks: [],
                          isWeeklyClose: weekly)
    }

    func testLatestWeeklySignalIgnoresDailyObservation() {
        let dailyMon = fakeSignal(date: "2026-12-21", weekly: false)
        let weeklyFri = fakeSignal(date: "2026-12-18", weekly: true)
        let weeklyPrev = fakeSignal(date: "2026-12-11", weekly: true)
        let newestFirst = [dailyMon, weeklyFri, weeklyPrev]
        XCTAssertEqual(EtfRotationStore.latestWeekly(fromNewestFirst: newestFirst)?.date, "2026-12-18",
                       "周中/每日观察信号不能取代上周五的周收盘调仓单")
        XCTAssertNil(EtfRotationStore.latestWeekly(fromNewestFirst: [dailyMon]),
                     "没有任何周收盘信号时不能把每日观察当调仓单")
    }

    func testIntradayBarsAreExcludedBeforeClose() {
        let rows = [
            EtfRotationBar(day: "2026-12-18", open: 4, high: 4, low: 4, close: 4, volume: 1, amount: 1),
            EtfRotationBar(day: "2026-12-21", open: 4, high: 4, low: 4, close: 4, volume: 1, amount: 1),
        ]
        let beforeClose = EtfRotationJob.completedBars(
            ["sh510300": rows], today: "2026-12-21", minutesOfDay: 14 * 60)
        XCTAssertEqual(beforeClose["sh510300"]?.map(\.day), ["2026-12-18"],
                       "15:05 前手动更新：剔除当日未收盘 bar，避免周五盘中提前生成周收盘信号")
        let afterClose = EtfRotationJob.completedBars(
            ["sh510300": rows], today: "2026-12-21", minutesOfDay: 15 * 60 + 10)
        XCTAssertEqual(afterClose["sh510300"]?.map(\.day), ["2026-12-18", "2026-12-21"])
        let weekend = EtfRotationJob.completedBars(
            ["sh510300": Array(rows.prefix(1))], today: "2026-12-20", minutesOfDay: 10 * 60)
        XCTAssertEqual(weekend["sh510300"]?.count, 1, "周末没有当日 bar，历史数据原样保留")
    }

    // MARK: - 动态标的池规则

    private func customBars(days: [String], base: Double, slope: Double, amount: Double,
                            startIndex: Int = 0) -> [EtfRotationBar] {
        var out: [EtfRotationBar] = []
        for i in startIndex..<days.count {
            let c = base * pow(1 + slope, Double(i - startIndex))
            let o = i == startIndex ? c : base * pow(1 + slope, Double(i - startIndex - 1))
            out.append(EtfRotationBar(day: days[i], open: o, high: max(o, c), low: min(o, c),
                                      close: c, volume: 1_000_000, amount: amount))
        }
        return out
    }

    /// 合成动态市：基准开闸；同一指数两只（高动量低流动性 vs 低动量高流动性）；
    /// 一只高动量但 20 日均额 < 5000 万被剔除；其余三组指数各一只合格。
    private func makeDynamicMarket(days: [String]) -> (bars: [String: [EtfRotationBar]], universe: [EtfRotationUniverseItem]) {
        let n = days.count
        var m: [String: [EtfRotationBar]] = [:]
        let bench = (0..<n).map { 100.0 * pow(1.0005, Double($0)) }
        m["sh510300"] = bars(days: days, closes: bench)
        m["sh511010"] = bars(days: days, closes: Array(repeating: 100.0, count: n))

        let defs: [(String, String, String, Double, Double, Double)] = [
            // symbol, name, index, base, slope, amount
            ("sh510310", "沪深300ETF易方达", "沪深300指数", 10, 0.010, 60_000_000),   // 高动量但同指数流动性较低
            ("sh510330", "沪深300ETF华夏", "沪深300指数", 10, 0.006, 120_000_000),  // 同指数流动性最高 → 保留
            ("sh512480", "半导体ETF", "中证全指半导体产品与设备指数", 10, 0.020, 10_000_000), // 动量最高但流动性不足
            ("sh512880", "证券ETF", "中证全指证券公司指数", 10, 0.005, 100_000_000),
            ("sh512800", "银行ETF", "中证银行指数", 10, 0.004, 100_000_000),
        ]
        var universe: [EtfRotationUniverseItem] = []
        for (sym, name, idx, base, slope, amt) in defs {
            m[sym] = customBars(days: days, base: base, slope: slope, amount: amt)
            universe.append(EtfRotationUniverseItem(
                symbol: sym, name: name, indexName: idx, listedDate: "2010-01-01",
                addedDate: "2026-12-21", source: "seed"))
        }
        return (m, universe)
    }

    func testDynamicUniverseLiquidityAndIndexDedup() {
        let days = weekdays(from: "2026-01-01", count: 160)
        let (m, u) = makeDynamicMarket(days: days)
        let sig = EtfRotation.computeSignal(bars: m, universe: u)
        XCTAssertNotNil(sig)
        XCTAssertTrue(sig!.gateOn)
        let symbols = sig!.picks.map(\.symbol)
        XCTAssertEqual(sig!.picks.count, 3)
        XCTAssertFalse(symbols.contains("sh512480"), "20 日均额 < 5000 万的半导体 ETF 应被剔除")
        XCTAssertTrue(symbols.contains("sh510330"), "同指数只留 20 日均额最高的沪深300ETF华夏")
        XCTAssertFalse(symbols.contains("sh510310"), "同指数流动性较低的 ETF 不能入选")
        XCTAssertTrue(symbols.contains("sh512880"))
        XCTAssertTrue(symbols.contains("sh512800"))
        XCTAssertEqual(symbols, ["sh510330", "sh512880", "sh512800"], "按 60 日动量降序")
    }

    func testDynamicUniverseRequiresSixtyDayHistory() {
        let days = weekdays(from: "2026-01-01", count: 160)
        var (m, u) = makeDynamicMarket(days: days)
        // 新上市 30 个交易日、动量极高的 ETF：历史不足 60 日不得入选
        m["sh588999"] = customBars(days: days, base: 10, slope: 0.03, amount: 200_000_000,
                                   startIndex: days.count - 30)
        u.append(EtfRotationUniverseItem(
            symbol: "sh588999", name: "科创999ETF", indexName: "上证科创板999指数",
            listedDate: "2026-11-20", addedDate: "2026-12-21", source: "auto"))
        let sig = EtfRotation.computeSignal(bars: m, universe: u)!
        XCTAssertFalse(sig.picks.contains { $0.symbol == "sh588999" },
                       "上市不足 60 个交易日的新 ETF 不能直接入选")
    }

    func testUniverseSeedAndClassification() {
        XCTAssertGreaterThan(EtfRotationUniverseSeed.items.count, 200, "动态池初始快照应覆盖全市场代表 ETF")
        let syms = Set(EtfRotationUniverseSeed.items.map(\.symbol))
        XCTAssertTrue(syms.contains("sh511010"))
        XCTAssertTrue(syms.contains("sh510300"))
        XCTAssertTrue(EtfRotationUniverseRules.isEligibleEquityName("沪深300ETF华泰柏瑞"))
        XCTAssertTrue(EtfRotationUniverseRules.isEligibleEquityName("半导体ETF国联安"))
        XCTAssertFalse(EtfRotationUniverseRules.isEligibleEquityName("国债ETF"))
        XCTAssertFalse(EtfRotationUniverseRules.isEligibleEquityName("恒生科技ETF"))
        XCTAssertFalse(EtfRotationUniverseRules.isEligibleEquityName("沪深300增强ETF"))
        XCTAssertFalse(EtfRotationUniverseRules.isEligibleEquityName("价值主动ETF"))
        XCTAssertFalse(EtfRotationUniverseRules.isEligibleTrackingIndex("恒生沪深港创新药精选50指数"))
        XCTAssertEqual(EtfRotationUniverseRules.normalizeIndex("创业板指数(价格)"), "创业板指数")
    }

    // MARK: - 交易费率

    func testTradingFeeRuleRateAndMinimum() {
        let free = TradingFeeRule(rateWan: 0.8, minFee: 0)
        XCTAssertEqual(free.fee(forAmount: 30_000), 2.4, accuracy: 1e-9, "万0.8 买 3 万 = 2.4 元")
        XCTAssertEqual(free.fee(forAmount: 0), 0)
        let min2 = TradingFeeRule(rateWan: 0.8, minFee: 2)
        XCTAssertEqual(min2.fee(forAmount: 30_000), 2.4, accuracy: 1e-9, "超过 2 元下限按实际收")
        XCTAssertEqual(min2.fee(forAmount: 10_000), 2.0, accuracy: 1e-9, "低于 2 元按下限收")
        let min5 = TradingFeeRule(rateWan: 0.8, minFee: 5)
        XCTAssertEqual(min5.fee(forAmount: 10_000), 5.0, accuracy: 1e-9)
        XCTAssertEqual(min5.fee(forAmount: 100_000), 8.0, accuracy: 1e-9)
        XCTAssertEqual(min5.minFeeLabel, "最低5元")
        XCTAssertEqual(free.minFeeLabel, "免5")
    }

    func testTradingFeeSummaryText() {
        var s = TradingFeeSettings()
        XCTAssertEqual(s.summaryText, "基金 万0.8（免5）")
        s.fund.minFee = 2
        s.backtestCapital = 100_000
        XCTAssertEqual(s.summaryText, "基金 万0.8（最低2元） · 本金10万")
        s.fundHoldingAnnualPct = 0.6
        XCTAssertEqual(s.summaryText, "基金 万0.8（最低2元） · 本金10万 · 持有费0.6%/年")
    }

    func testAffordableSharesDeductsCommissionAndMinimum() {
        let free = TradingFeeSettings(stock: TradingFeeRule(rateWan: 2.5, minFee: 5),
                                      fund: TradingFeeRule(rateWan: 0.8, minFee: 0))
        let min5 = TradingFeeSettings(stock: TradingFeeRule(rateWan: 2.5, minFee: 5),
                                      fund: TradingFeeRule(rateWan: 0.8, minFee: 5))
        // 预算 30004 元、价格 1 元：30000 份佣金 2.4 元（免5）→ 可买 30000 份；
        // 最低 5 元时 30000 份需 30005 元，只能退到 29900 份。
        XCTAssertEqual(free.affordableShares(budget: 30_004, price: 1.0), 30_000)
        XCTAssertEqual(min5.affordableShares(budget: 30_004, price: 1.0), 29_900)
        XCTAssertEqual(min5.affordableShares(budget: 100, price: 1.0), 0)
    }

    func testBacktestAppliesMinimumFeeAndHoldingCost() {
        let days = weekdays(from: "2017-10-02", count: 180)
        let m = makeMarket(days: days, benchSlope: 0.001)
        let free = TradingFeeSettings(stock: TradingFeeRule(rateWan: 2.5, minFee: 5),
                                      fund: TradingFeeRule(rateWan: 0.8, minFee: 0),
                                      fundHoldingAnnualPct: 0, backtestCapital: 10_000)
        let min5 = TradingFeeSettings(stock: free.stock,
                                      fund: TradingFeeRule(rateWan: 0.8, minFee: 5),
                                      fundHoldingAnnualPct: 0, backtestCapital: 10_000)
        let hold = TradingFeeSettings(stock: free.stock,
                                      fund: TradingFeeRule(rateWan: 0.8, minFee: 0),
                                      fundHoldingAnnualPct: 10, backtestCapital: 10_000)
        guard let a = EtfRotation.backtest(bars: m, fees: free),
              let b = EtfRotation.backtest(bars: m, fees: min5),
              let c = EtfRotation.backtest(bars: m, fees: hold) else {
            return XCTFail("合成行情应可回测")
        }
        XCTAssertLessThan(b.metrics.totalReturnPct, a.metrics.totalReturnPct,
                          "最低 5 元佣金应降低小额本金回测收益")
        XCTAssertLessThan(c.metrics.totalReturnPct, a.metrics.totalReturnPct,
                          "年化持有费应降低回测收益")
    }

    // MARK: - 与 Python 参考实现对照

    private var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // SelectedCoreTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // SelectedApp
            .deletingLastPathComponent()   // Selected
    }

    private func loadDocsBars() -> [String: [EtfRotationBar]]? {
        let dir = repoRoot.appendingPathComponent("docs/策略调优/etf轮动/data")
        guard FileManager.default.fileExists(atPath: dir.path) else { return nil }
        var out: [String: [EtfRotationBar]] = [:]
        for item in EtfRotationPool.all {
            let url = dir.appendingPathComponent("\(item.symbol).json")
            guard let data = try? Data(contentsOf: url),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let rows = obj["bars"] as? [[Any]] else { continue }
            var barsOut: [EtfRotationBar] = []
            for r in rows {
                guard r.count >= 6, let day = r[0] as? String,
                      let o = (r[1] as? NSNumber)?.doubleValue,
                      let c = (r[2] as? NSNumber)?.doubleValue,
                      let h = (r[3] as? NSNumber)?.doubleValue,
                      let l = (r[4] as? NSNumber)?.doubleValue,
                      let v = (r[5] as? NSNumber)?.doubleValue else { continue }
                let amt = r.count > 6 ? (r[6] as? NSNumber)?.doubleValue ?? 0 : 0
                barsOut.append(EtfRotationBar(day: day, open: o, high: h, low: l,
                                              close: c, volume: v, amount: amt))
            }
            out[item.symbol] = barsOut
        }
        return out[EtfRotationPool.benchmark.symbol] == nil ? nil : out
    }

    /// 回归：调仓日已持仓从昨收到今开的隔夜跳空必须计入净值。
    /// 2026-12-21 修复前 `backtest` 漏乘 `tot`，导致 2018 年以来累计收益从约 +191% 虚高到 +225%。
    func testBacktestIncludesOvernightGapOnRebalance() {
        let dates = ["2018-01-02", "2018-01-03", "2018-01-04", "2018-01-05", "2018-01-08",
                     "2018-01-09", "2018-01-10", "2018-01-11", "2018-01-12", "2018-01-15",
                     "2018-01-16", "2018-01-17", "2018-01-18", "2018-01-19"]
        var m: [String: [EtfRotationBar]] = [:]
        // 基准横盘：闸门按默认关闭处理，目标恒为国债 100%
        m["sh510300"] = dates.map {
            EtfRotationBar(day: $0, open: 100, high: 100, low: 100, close: 100, volume: 1000, amount: 1_000_000)
        }
        // 国债：1/8 首次建仓价 100；1/15 调仓日开盘跳空到 90（前收 100）
        m["sh511010"] = dates.map { d in
            let px = d >= "2018-01-15" ? 90.0 : 100.0
            return EtfRotationBar(day: d, open: px, high: px, low: px, close: px, volume: 1000, amount: 1_000_000)
        }
        guard let bt = EtfRotation.backtest(bars: m) else { return XCTFail("回测返回 nil") }
        XCTAssertEqual(bt.metrics.end, "2018-01-19")
        XCTAssertEqual(bt.metrics.totalReturnPct, -10.0, accuracy: 0.15,
                       "1/15 调仓日持仓从昨收 100→今开 90 的 -10% 隔夜跳空必须计入，不能再丢掉")
        XCTAssertLessThan(bt.metrics.totalReturnPct, -5.0)
    }

    /// 用同一份日线复算：必须复现 Python 的 `results_v1.json`（误差 = 四舍五入一位小数）
    func testParityWithPythonReference() throws {
        guard let bars = loadDocsBars() else {
            throw XCTSkip("docs/策略调优/etf轮动/data 不在，跳过 Python 对照")
        }
        guard let bt = EtfRotation.backtest(bars: bars) else {
            return XCTFail("回测返回 nil")
        }
        let m = bt.metrics
        XCTAssertEqual(m.start, "2018-01-02")
        XCTAssertEqual(m.end, "2026-12-17")
        XCTAssertEqual(m.totalWeeks, 458)
        XCTAssertEqual(m.gateClosedWeeks, 225)
        XCTAssertEqual(m.cagrPct, 12.6, accuracy: 0.15, "年化")
        XCTAssertEqual(m.volPct, 13.4, accuracy: 0.15, "波动")
        XCTAssertEqual(m.mddPct, -15.5, accuracy: 0.15, "最大回撤")
        XCTAssertEqual(m.sharpe, 0.94, accuracy: 0.02, "夏普")
        XCTAssertEqual(m.turnoverPerYear, 8.5, accuracy: 0.3, "换手/年")

        let sig = try XCTUnwrap(EtfRotation.computeSignal(bars: bars))
        XCTAssertEqual(sig.date, "2026-12-17")
        XCTAssertFalse(sig.gateOn, "2026-12-17 沪深300ETF 收盘 4.069 < MA120 4.459")
        XCTAssertEqual(sig.defenseWeight, 1.0, accuracy: 1e-9)
        XCTAssertEqual(sig.equityWeight, 0.0, accuracy: 1e-9)
        XCTAssertTrue(sig.picks.isEmpty)
    }
}
