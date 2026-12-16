import XCTest
@testable import SelectedCore

/// ETF 异动监控的**规则契约**（纯函数，无网络）。
///
/// 这一组锁的是"什么时候能出信号、什么时候必须闭嘴"：
/// 行情过期 / 窗口断档 / 累计字段回退 / 源码切换 / 基线不足 / 覆盖不足 —— 任一不满足都必须
/// 降级成「数据不足」而不是硬判方向。改阈值或改门控，先改这里的用例。
final class EtfRulesTests: XCTestCase {

    private let day = "2026-12-11"

    // MARK: - 工具

    private func date(_ hhmmss: String) -> Date {
        let f = ChinaTime.formatter("yyyy-MM-dd HH:mm:ss")
        return f.date(from: "\(day) \(hhmmss)")!
    }

    private func quote(_ symbol: String, price: Double, amountYi: Double, outer: Double?,
                       inner: Double?, at hhmmss: String, source: String = "tencent",
                       pct: Double = 0, book: EtfBook? = nil) -> EtfQuote {
        let code = String(symbol.dropFirst(2))
        return EtfQuote(symbol: symbol, code: code, name: "测试ETF", ts: date(hhmmss),
                        price: price, prevClose: price / (1 + pct / 100), pct: pct,
                        amountYuan: amountYi * 1e8, volumeLots: amountYi * 1e6,
                        outerLots: outer, innerLots: inner, source: source, book: book)
    }

    /// 5 个完整交易日的基线：每个 5 分钟格恰好 1 亿元
    private func baseline(_ symbol: String, days: Int = 5, perSlotYi: Double = 1) -> EtfBaseline {
        let amounts = Array(repeating: perSlotYi * 1e8, count: EtfBaseline.labels.count)
        let dayList = (0..<days).map { i -> EtfBaselineDay in
            let d = String(format: "2026-12-%02d", 1 + i)
            return EtfBaselineDay(date: d, amounts: amounts, estimated: false)
        }
        return EtfBaseline(symbol: symbol, asOf: "2026-12-10", days: dayList)
    }

    /// 09:30 → 09:35 每分钟一点、成交额线性增长，末点相对起点放量 2 倍
    private func windowSeries(_ symbol: String, priceEnd: Double = 3.0, pct: Double = 0.5,
                              outerFrom: Double = 1000, innerFrom: Double = 800)
        -> (history: [EtfQuote], quote: EtfQuote) {
        var history: [EtfQuote] = []
        let minutes = ["09:30", "09:31", "09:32", "09:33", "09:34"]
        for (i, hm) in minutes.enumerated() {
            let amount = 1.0 + Double(i) * 0.25
            history.append(quote(symbol, price: priceEnd * (1 - 0.001 * Double(5 - i)),
                                 amountYi: amount, outer: outerFrom, inner: innerFrom,
                                 at: "\(hm):00", pct: pct))
        }
        let end = quote(symbol, price: priceEnd, amountYi: 3.0,
                        outer: outerFrom + 900, inner: innerFrom + 200,
                        at: "09:35:00", pct: pct)
        return (history, end)
    }

    /// 09:33–09:35 每 5 秒一点：前两分钟小量，09:35 这一整分钟多出 4 亿（价 3.00 → 3.03）
    private func minuteSurge(_ symbol: String = "sh510300") -> (history: [EtfQuote], next: EtfQuote) {
        let hm = ChinaTime.formatter("HH:mm:ss")
        var history: [EtfQuote] = []
        func add(_ minute: String, amount: (Int) -> Double, price: (Int) -> Double) {
            for step in 0..<12 {
                let ts = date("\(minute):00").addingTimeInterval(Double(step * 5))
                history.append(quote(symbol, price: price(step), amountYi: amount(step),
                                     outer: 1000, inner: 800, at: hm.string(from: ts), pct: 0.4))
            }
        }
        add("09:33", amount: { 1.00 + Double($0) * 0.005 }, price: { _ in 3.00 })
        add("09:34", amount: { 1.06 + Double($0) * 0.005 }, price: { _ in 3.00 })
        add("09:35", amount: { 1.20 + Double($0 + 1) * (4.0 / 12) },
            price: { 3.00 + Double($0 + 1) * 0.0025 })
        let next = quote(symbol, price: 3.03, amountYi: 5.20, outer: 1800, inner: 900,
                         at: "09:36:00", pct: 0.5)
        return (history, next)
    }

    /// ⚠ 默认 `volumeRatio` 现在是 **2.5**（中位数基线会把倍数整体抬高，门槛同步上调）。
///   方向判据的用例只关心"量价方向三者同时成立"，统一压到 1.8 让 2.0× 的样本能触发；
///   「默认门槛 2.5× 挡不挡 2.0×」单独由 `testDefaultVolumeRatioBlocksTwoTimes` 锁。
    private func settings(volumeRatio: Double = 1.8, minHitCount: Int? = nil) -> EtfSettings {
        var s = EtfSettings()
        s.sampleSeconds = 5
        s.volumeRatio = volumeRatio
        s.activityVolumeRatio = volumeRatio
        if let minHitCount { s.minHitCount = minHitCount }
        return s
    }

    private func fund(_ code: String = "510300", group: EtfGroup = .core) -> EtfFund {
        EtfFund(code: code, name: "测试ETF", indexName: "沪深300", group: group)
    }

    // MARK: - 新鲜度

    func testStaleQuoteIsNotFresh() {
        let q = quote("sh510300", price: 3, amountYi: 1, outer: 1, inner: 1, at: "09:35:00")
        XCTAssertTrue(EtfRules.isFresh(q, now: date("09:37:00")))
        XCTAssertFalse(EtfRules.isFresh(q, now: date("09:39:00")))   // 240s > 180s
        // 缺时间戳（源没给 quoteTime）→ 永远不新鲜，不能拿"现在"顶上
        var missing = q
        missing = EtfQuote(symbol: q.symbol, code: q.code, name: q.name, ts: .distantPast,
                           price: q.price, prevClose: q.prevClose, pct: q.pct,
                           amountYuan: q.amountYuan, volumeLots: q.volumeLots,
                           outerLots: q.outerLots, innerLots: q.innerLots,
                           source: q.source, book: nil)
        XCTAssertFalse(EtfRules.isFresh(missing, now: date("09:35:00")))
    }

    // MARK: - 标准窗口

    func testBuyWhenVolumeDirectionAndPriceAllAgree() {
        let (history, q) = windowSeries("sh510300")
        let w = EtfRules.window(quote: q, history: history, baseline: baseline("sh510300"),
                                settings: settings(), now: date("09:35:05"))
        XCTAssertEqual(w.direction, .buy)
        XCTAssertEqual(w.ratio ?? 0, 2.0, accuracy: 0.01)
        XCTAssertGreaterThan(w.imbalance ?? 0, 0.12)
    }

    // MARK: - 分析面板用的两个派生量（只画图，不参与判据）

    func testWindowMinuteAmountsFollowCumulativeDeltas() {
        let (history, q) = windowSeries("sh510300")
        // 夹具前四分钟每分钟 +0.25 亿，末分钟 2.0 → 3.0 亿（+1.0 亿）
        let w = EtfRules.window(quote: q, history: history, baseline: baseline("sh510300"),
                                settings: settings(), now: date("09:35:05"))
        let minutes = w.minuteAmountsYi ?? []
        XCTAssertEqual(minutes.count, 5)
        XCTAssertEqual(minutes[0], 0.25, accuracy: 0.0001)
        XCTAssertEqual(minutes[3], 0.25, accuracy: 0.0001)
        XCTAssertEqual(minutes[4], 1.0, accuracy: 0.0001)
        // 逐分钟额之和必须等于窗口总成交额（这是"有没有多算/漏算"的唯一硬约束）
        XCTAssertEqual(minutes.reduce(0, +), w.amountYi ?? -1, accuracy: 0.0001)
        // 按时钟分钟聚合：标签 31…35，末根是当前进行中的 09:35
        XCTAssertEqual(w.minuteLabels ?? [], ["31", "32", "33", "34", "35"])
        XCTAssertTrue(w.minutePartial)
    }

    func testWindowBaselineSpreadComesFromDailySamples() {
        let (history, q) = windowSeries("sh510300")
        // 每天落在窗口里的只有一个 5 分钟格 = 1 亿，五天完全一致 → 四个分位都是 1 亿
        let w = EtfRules.window(quote: q, history: history, baseline: baseline("sh510300"),
                                settings: settings(), now: date("09:35:05"))
        XCTAssertEqual(w.baselineP10Yi ?? 0, 1, accuracy: 0.01)
        XCTAssertEqual(w.baselineP50Yi ?? 0, 1, accuracy: 0.01)
        XCTAssertEqual(w.baselineP90Yi ?? 0, 1, accuracy: 0.01)
        XCTAssertEqual(w.baselineMaxYi ?? 0, 1, accuracy: 0.01)
    }

    func testSupportWhenPriceStabilizesAfterIntradayDrop() {
        let (history, q) = windowSeries("sh510300", pct: -1.2)
        let w = EtfRules.window(quote: q, history: history, baseline: baseline("sh510300"),
                                settings: settings(), now: date("09:35:05"))
        // 日内下跌 + 窗口价格企稳 → 承接；价格仍微涨，不满足"回拉"，走 support 分支
        XCTAssertEqual(w.direction, .support)
    }

    func testSellWhenSellersDominateAndPriceFalls() {
        var (history, _) = windowSeries("sh510300")
        history = history.map {
            EtfQuote(symbol: $0.symbol, code: $0.code, name: $0.name, ts: $0.ts, price: $0.price,
                     prevClose: $0.prevClose, pct: $0.pct, amountYuan: $0.amountYuan,
                     volumeLots: $0.volumeLots, outerLots: 800, innerLots: 1000,
                     source: $0.source, book: nil)
        }
        let q = quote("sh510300", price: 2.98, amountYi: 3.0, outer: 900, inner: 1900,
                      at: "09:35:00", pct: -1)
        let w = EtfRules.window(quote: q, history: history, baseline: baseline("sh510300"),
                                settings: settings(), now: date("09:35:05"))
        XCTAssertEqual(w.direction, .sell)
    }

    func testPassiveAbsorptionNeedsStablePrice() {
        var (history, _) = windowSeries("sh510300", priceEnd: 3.0, pct: -0.6)
        history = history.map {
            EtfQuote(symbol: $0.symbol, code: $0.code, name: $0.name, ts: $0.ts, price: 3.0,
                     prevClose: $0.prevClose, pct: $0.pct, amountYuan: $0.amountYuan,
                     volumeLots: $0.volumeLots, outerLots: 800, innerLots: 1000,
                     source: $0.source, book: nil)
        }
        let q = quote("sh510300", price: 3.0, amountYi: 3.0, outer: 900, inner: 1900,
                      at: "09:35:00", pct: -0.6)
        let w = EtfRules.window(quote: q, history: history, baseline: baseline("sh510300"),
                                settings: settings(), now: date("09:35:05"))
        XCTAssertEqual(w.direction, .support)
        XCTAssertEqual(w.evidence, "passive_absorption")
    }

    func testCounterRegressionSuspendsDirection() {
        var (history, q) = windowSeries("sh510300")
        // 倒数第二点累计额高于末点 → 视为重置，暂停判定
        history[history.count - 1] = quote("sh510300", price: 3.0, amountYi: 9.0,
                                           outer: 5000, inner: 4000, at: "09:34:00")
        let w = EtfRules.window(quote: q, history: history, baseline: baseline("sh510300"),
                                settings: settings(), now: date("09:35:05"))
        XCTAssertEqual(w.direction, .insufficient)
        XCTAssertTrue(w.reason.contains("回退"))
    }

    func testSourceSwitchSuspendsDirection() {
        var (history, q) = windowSeries("sh510300")
        history = history.map {
            EtfQuote(symbol: $0.symbol, code: $0.code, name: $0.name, ts: $0.ts, price: $0.price,
                     prevClose: $0.prevClose, pct: $0.pct, amountYuan: $0.amountYuan,
                     volumeLots: $0.volumeLots, outerLots: $0.outerLots, innerLots: $0.innerLots,
                     source: "eastmoney", book: nil)
        }
        let w = EtfRules.window(quote: q, history: history, baseline: baseline("sh510300"),
                                settings: settings(), now: date("09:35:05"))
        XCTAssertEqual(w.direction, .insufficient)
        XCTAssertTrue(w.reason.contains("行情源"))
    }

    func testBaselineTooShortSuspendsDirection() {
        let (history, q) = windowSeries("sh510300")
        let w = EtfRules.window(quote: q, history: history, baseline: baseline("sh510300", days: 3),
                                settings: settings(), now: date("09:35:05"))
        XCTAssertEqual(w.direction, .insufficient)
        XCTAssertTrue(w.reason.contains("基线"))
    }

    func testMissingBaselineSuspendsDirection() {
        let (history, q) = windowSeries("sh510300")
        let w = EtfRules.window(quote: q, history: history, baseline: nil,
                                settings: settings(), now: date("09:35:05"))
        XCTAssertEqual(w.direction, .insufficient)
    }

    func testGapInSequenceWarmsInsteadOfJudging() {
        // 只剩 09:30 与 09:35 两点，中间断档 > 100 秒
        let q = quote("sh510300", price: 3.0, amountYi: 3.0, outer: 1900, inner: 1000,
                      at: "09:35:00", pct: 0.5)
        let history = [quote("sh510300", price: 3.0, amountYi: 1.0, outer: 1000, inner: 800,
                             at: "09:30:00", pct: 0.5)]
        let w = EtfRules.window(quote: q, history: history, baseline: baseline("sh510300"),
                                settings: settings(), now: date("09:35:05"))
        XCTAssertEqual(w.direction, .warming)
        XCTAssertTrue(w.reason.contains("断档"))
    }

    func testSessionJustStartedIsWarming() {
        let q = quote("sh510300", price: 3.0, amountYi: 1.0, outer: 1, inner: 1, at: "09:32:00")
        let w = EtfRules.window(quote: q, history: [], baseline: baseline("sh510300"),
                                settings: settings(), now: date("09:32:05"))
        XCTAssertEqual(w.direction, .warming)
    }

    func testMissingDirectionIsInsufficientNotSell() {
        let (history, _) = windowSeries("sh510300")
        let q = quote("sh510300", price: 3.0, amountYi: 3.0, outer: nil, inner: nil,
                      at: "09:35:00", pct: 0.5)
        let w = EtfRules.window(quote: q, history: history, baseline: baseline("sh510300"),
                                settings: settings(), now: date("09:35:05"))
        XCTAssertEqual(w.direction, .insufficient)
        XCTAssertTrue(w.reason.contains("主动买卖方向"))
    }

    // MARK: - 基线

    func testExpectedAmountSplitsBarsByOverlap() {
        let b = baseline("sh510300", perSlotYi: 1)
        // 09:30–09:35 恰好一个完整 bar；09:32:30–09:35 只覆盖 2.5/5
        let full = b.expected(start: 570, end: 575, beforeDate: day)
        XCTAssertEqual(full?.yuan ?? 0, 1e8, accuracy: 1)
        XCTAssertEqual(full?.interpolated, false)
        let half = b.expected(start: 572.5, end: 575, beforeDate: day)
        XCTAssertEqual(half?.yuan ?? 0, 0.5e8, accuracy: 1)
        XCTAssertEqual(half?.interpolated, true)
    }

    func testExpectedAmountExcludesCurrentDay() {
        let b = baseline("sh510300")
        XCTAssertNil(b.expected(start: 570, end: 575, beforeDate: "2026-11-01"))
    }

    // MARK: - 早期预警

    func testEarlyWarningLiftsOnOneMinuteSurge() {
        let m = minuteSurge()
        let hits = EtfRules.earlyWarnings(fund: fund(), quote: m.next, history: m.history,
                                          baseline: baseline("sh510300"), settings: settings(),
                                          now: date("09:36:05"))
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits.first?.candidate, "lift")
        XCTAssertEqual(hits.first?.windowMinutes, 1)
        // 09:35 整分钟 = 5.20 − 1.115 亿（不是滚动 60 秒）
        XCTAssertEqual(hits.first?.amountYi ?? 0, 4.085, accuracy: 0.01)

        // 同一分钟内再来一笔：仍在判 09:35 这一分钟，值不变（不会每 5 秒变一次）
        let later = quote("sh510300", price: 3.04, amountYi: 5.40, outer: 1900, inner: 900,
                          at: "09:36:05", pct: 0.6)
        let again = EtfRules.earlyWarnings(fund: fund(), quote: later, history: m.history + [m.next],
                                           baseline: baseline("sh510300"), settings: settings(),
                                           now: date("09:36:10"))
        XCTAssertEqual(again.first?.amountYi ?? 0, 4.085, accuracy: 0.01)
        XCTAssertEqual(again.first?.end, hits.first?.end)
    }

    func testEarlyWarningRespectsFloor() {
        // 09:35 这一分钟放量 0.82 亿：倍数够（基线 0.2 亿/分钟）但低于绝对额门槛 1 亿
        let hm = ChinaTime.formatter("HH:mm:ss")
        var history: [EtfQuote] = []
        for step in 0..<12 {
            history.append(quote("sh510300", price: 3.0, amountYi: 0.98, outer: 1000, inner: 800,
                                 at: "09:34:\(String(format: "%02d", step * 5))", pct: 0.4))
            history.append(quote("sh510300", price: 3.01, amountYi: 1.0 + Double(step + 1) * (0.8 / 12),
                                 outer: 1000, inner: 800,
                                 at: "09:35:\(String(format: "%02d", step * 5))", pct: 0.4))
        }
        _ = hm
        let q = quote("sh510300", price: 3.02, amountYi: 2.0, outer: 1100, inner: 850,
                      at: "09:36:00", pct: 0.5)
        var s = settings()
        s.earlyMinYi = 1.0
        s.earlyVolumeRatio = 3.0
        let hits = EtfRules.earlyWarnings(fund: fund(), quote: q, history: history,
                                          baseline: baseline("sh510300"), settings: s,
                                          now: date("09:36:05"))
        XCTAssertTrue(hits.isEmpty)
    }

    // MARK: - 连续确认

    func testConfirmCountsNewMinutesOnly() {
        let a = EtfObservation(symbol: "sh510300", code: "510300", name: "t", indexName: "沪深300",
                               tier: "confirmation", candidate: "lift", family: "entry",
                               label: "l", windowMinutes: 5, amountYi: 3, ratio: 2,
                               returnPct: 0.1, reboundPct: 0, imbalance: 0.2,
                               directionNote: "", start: date("09:30:00"), end: date("09:35:10"),
                               baselineDays: 5, estimated: false, reason: "")
        var s = settings()
        s.confirmMinutes = 2
        let first = EtfConfirm.step([a], previous: [], settings: s, sameRules: true)
        XCTAssertEqual(first.first?.confirmCount, 1)
        XCTAssertFalse(first.first?.confirmed ?? true)

        // 同一分钟内重复采样：不累加
        var sameMinute = a
        sameMinute.end = date("09:35:50")
        let repeatRun = EtfConfirm.step([sameMinute], previous: first, settings: s, sameRules: true)
        XCTAssertEqual(repeatRun.first?.confirmCount, 1)

        // 下一个新分钟：+1 并确认
        var next = a
        next.end = date("09:36:10")
        let second = EtfConfirm.step([next], previous: repeatRun, settings: s, sameRules: true)
        XCTAssertEqual(second.first?.confirmCount, 2)
        XCTAssertTrue(second.first?.confirmed ?? false)

        // 规则变了：不继承
        let reset = EtfConfirm.step([next], previous: second, settings: s, sameRules: false)
        XCTAssertEqual(reset.first?.confirmCount, 1)
    }

    func testConfirmResetsOnLongGap() {
        var s = settings()
        s.confirmMinutes = 2
        let a = EtfObservation(symbol: "sh510300", code: "510300", name: "t", indexName: "沪深300",
                               tier: "confirmation", candidate: "lift", family: "entry",
                               label: "l", windowMinutes: 5, amountYi: 3, ratio: 2,
                               returnPct: 0.1, reboundPct: 0, imbalance: 0.2,
                               directionNote: "", start: date("09:30:00"), end: date("09:35:10"),
                               baselineDays: 5, estimated: false, reason: "")
        let first = EtfConfirm.step([a], previous: [], settings: s, sameRules: true)
        var late = a
        late.end = date("09:40:10")   // 间隔 5 分钟 > 90 秒
        let reset = EtfConfirm.step([late], previous: first, settings: s, sameRules: true)
        XCTAssertEqual(reset.first?.confirmCount, 1)
    }

    // MARK: - 全池

    func testPoolCoverageBelowThresholdIsInsufficient() {
        var settings = self.settings()
        settings.minCoverage = 0.8
        let pool = (0..<5).map { EtfFund(code: "51030\($0)", name: "f\($0)", indexName: "沪深300", group: .core) }
        // 只有 2 只有完整窗口 → 覆盖 40%
        var quotes: [String: EtfQuote] = [:]
        var histories: [String: [EtfQuote]] = [:]
        var baselines: [String: EtfBaseline] = [:]
        for f in pool.prefix(2) {
            let (h, q) = windowSeries(f.symbol)
            histories[f.symbol] = h
            quotes[f.symbol] = q
            baselines[f.symbol] = baseline(f.symbol)
        }
        let ev = EtfRules.evaluate(pool: pool, quotes: quotes, histories: histories,
                                   baselines: baselines, settings: settings, now: date("09:35:05"))
        XCTAssertEqual(ev.candidate, .insufficient)
        XCTAssertEqual(ev.coverage, 0.4, accuracy: 0.001)
        XCTAssertTrue(ev.reasons.first?.contains("覆盖") ?? false)
    }

    func testPoolBuyRequiresTwoIndexCategories() {
        var settings = self.settings(volumeRatio: 1.8, minHitCount: 2)
        settings.minCoverage = 0.5
        // 3 只重点，其中 2 只有介入；两只都是沪深300 → 只有 1 个指数类别 → 不出全池买入
        let pool = [
            EtfFund(code: "510300", name: "a", indexName: "沪深300", group: .core),
            EtfFund(code: "159919", name: "b", indexName: "沪深300", group: .core),
            EtfFund(code: "510500", name: "c", indexName: "中证500", group: .core),
        ]
        var quotes: [String: EtfQuote] = [:]
        var histories: [String: [EtfQuote]] = [:]
        var baselines: [String: EtfBaseline] = [:]
        for f in pool.prefix(2) {
            let (h, q) = windowSeries(f.symbol)
            histories[f.symbol] = h
            quotes[f.symbol] = q
            baselines[f.symbol] = baseline(f.symbol)
        }
        let ev = EtfRules.evaluate(pool: pool, quotes: quotes, histories: histories,
                                   baselines: baselines, settings: settings, now: date("09:35:05"))
        XCTAssertNotEqual(ev.candidate, .buy)
        XCTAssertEqual(ev.buyCount, 2)
    }

    // MARK: - 口径（2026-12-15 改版：中位数基线 / 类别广度 / 命中只数）

    /// 默认门槛 2.5×：2.0× 的窗口不算放量（中位数基线会把倍数整体抬高后的配套调整）
    func testDefaultVolumeRatioBlocksTwoTimes() {
        let (history, q) = windowSeries("sh510300")
        var s = EtfSettings()
        s.sampleSeconds = 5
        XCTAssertEqual(s.volumeRatio, 2.5)
        let w = EtfRules.window(quote: q, history: history, baseline: baseline("sh510300"),
                                settings: s, now: date("09:35:05"))
        XCTAssertEqual(w.direction, .neutral)
        XCTAssertEqual(w.ratio ?? 0, 2.0, accuracy: 0.01)
    }

    /// 基线：中位数抗异常值，均值被放量日抬高
    func testMedianBaselineIgnoresOutlierDay() {
        let amounts = Array(repeating: 1e8, count: EtfBaseline.labels.count)
        var days = (0..<4).map { i in
            EtfBaselineDay(date: String(format: "2026-12-%02d", 1 + i), amounts: amounts, estimated: false)
        }
        days.append(EtfBaselineDay(date: "2026-12-05",
                                   amounts: Array(repeating: 10e8, count: EtfBaseline.labels.count),
                                   estimated: false))
        let b = EtfBaseline(symbol: "sh510300", asOf: "2026-12-10", days: days)
        let mean = b.expected(start: 570, end: 575, beforeDate: day, stat: .mean)
        let median = b.expected(start: 570, end: 575, beforeDate: day, stat: .median)
        XCTAssertEqual(mean?.yuan ?? 0, 2.8e8, accuracy: 1)
        XCTAssertEqual(median?.yuan ?? 0, 1e8, accuracy: 1)
        XCTAssertEqual(median?.samples.count, 5)
    }

    /// 分位：不依赖分母口径，只回答"今天这个数在过去几天里排第几成"
    func testPercentileRanksAmountAmongDays() {
        let b = baseline("sh510300", days: 5)
        XCTAssertEqual(b.percentile(of: 1e8, start: 570, end: 575, beforeDate: day) ?? 0, 1.0, accuracy: 0.001)
        XCTAssertEqual(b.percentile(of: 0.5e8, start: 570, end: 575, beforeDate: day) ?? 1, 0.0, accuracy: 0.001)
    }

    /// 全池：命中只数、类别广度都按**指数类别**去重（同指数多只基金只算一票）
    func testPoolMetricsDedupeIndexCategory() {
        var settings = self.settings(volumeRatio: 1.8, minHitCount: 3)
        settings.minCoverage = 0.5
        settings.minBreadth = 0.5
        // 6 只重点：4 只沪深300（全命中）+ 中证500、科创50 各 1 只（无行情）
        let pool = (0..<4).map { EtfFund(code: "51030\($0)", name: "h\($0)", indexName: "沪深300", group: .core) }
            + [EtfFund(code: "510500", name: "c", indexName: "中证500", group: .core),
               EtfFund(code: "588000", name: "k", indexName: "科创50", group: .core)]
        var quotes: [String: EtfQuote] = [:]
        var histories: [String: [EtfQuote]] = [:]
        var baselines: [String: EtfBaseline] = [:]
        for f in pool.prefix(4) {
            let (h, q) = windowSeries(f.symbol)
            histories[f.symbol] = h
            quotes[f.symbol] = q
            baselines[f.symbol] = baseline(f.symbol)
        }
        let ev = EtfRules.evaluate(pool: pool, quotes: quotes, histories: histories,
                                   baselines: baselines, settings: settings, now: date("09:35:05"))
        XCTAssertEqual(ev.coreTotal, 6)
        XCTAssertEqual(ev.hitCount, 4)              // 只数
        XCTAssertEqual(ev.categoryTotal, 3)         // 类别数
        XCTAssertEqual(ev.hitCategoryCount, 1)      // 4 只都在沪深300 → 只算一票
        XCTAssertNotEqual(ev.candidate, .buy)       // 类别广度 1/3 < 0.5，不出全池方向
        XCTAssertEqual(ev.medianRatio ?? 0, 2.0, accuracy: 0.01)
    }

    /// 全池：两个指数类别各一只命中 → 类别广度满足，可以出全池买入
    func testPoolBuyWithTwoCategories() {
        var settings = self.settings(volumeRatio: 1.8, minHitCount: 2)
        settings.minCoverage = 0.5
        settings.minBreadth = 0.5
        let pool = [EtfFund(code: "510300", name: "a", indexName: "沪深300", group: .core),
                    EtfFund(code: "510500", name: "b", indexName: "中证500", group: .core)]
        var quotes: [String: EtfQuote] = [:]
        var histories: [String: [EtfQuote]] = [:]
        var baselines: [String: EtfBaseline] = [:]
        for f in pool {
            let (h, q) = windowSeries(f.symbol)
            histories[f.symbol] = h
            quotes[f.symbol] = q
            baselines[f.symbol] = baseline(f.symbol)
        }
        let ev = EtfRules.evaluate(pool: pool, quotes: quotes, histories: histories,
                                   baselines: baselines, settings: settings, now: date("09:35:05"))
        XCTAssertEqual(ev.hitCategoryCount, 2)
        XCTAssertEqual(ev.candidate, .buy)
    }

    /// 早先「关掉单只集中放量」会连带关掉早期预警 —— 两个开关必须互不牵连
    func testEarlyWarningIndependentOfActivitySwitch() {
        let m = minuteSurge()
        var s = settings()
        s.activityEnabled = false
        s.earlyEnabled = true
        let hits = EtfRules.earlyWarnings(fund: fund(), quote: m.next, history: m.history,
                                          baseline: baseline("sh510300"), settings: s,
                                          now: date("09:36:05"))
        XCTAssertEqual(hits.count, 1)
    }

    /// 参数库升级：老 JSON 缺新字段时必须回落默认，不能整体解码失败（否则用户设置静默回到出厂）
    func testSettingsDecodeFillsMissingKeys() throws {
        let legacy = """
        {"enabled":true,"activityEnabled":true,"activityVolumeRatio":2.0,"activityMinYi":3.0,
         "sampleSeconds":5,"earlyEnabled":true,"earlyMinYi":1.0,"earlyVolumeRatio":3.0,
         "windowMinutes":5,"volumeRatio":1.8,"imbalance":0.12,"minWindowYi":2.0,
         "minCoverage":0.8,"minBreadth":0.3,"confirmMinutes":2,"cooldownMinutes":10,
         "notifyEnabled":true,"holidays":[]}
        """
        let decoded = try JSONDecoder().decode(EtfSettings.self, from: Data(legacy.utf8))
        XCTAssertEqual(decoded.volumeRatio, 1.8)          // 老值保留
        XCTAssertEqual(decoded.baselineDays, 20)          // 新字段取默认
        XCTAssertEqual(decoded.baselineStat, .median)
        XCTAssertEqual(decoded.minHitCount, 8)
        XCTAssertEqual(decoded.notifyMaxEarly, 3)
    }

    // MARK: - 解析 / 换算

    func testConvertKeepsAmountAndMissingTime() {
        let q = StockQuote(market: "sh", code: "510300", name: "沪深300ETF", currentPrice: 4.0,
                           previousClose: 3.96, openPrice: 3.97, highPrice: 4.01, lowPrice: 3.96,
                           volume: 123456, turnover: 49382.4, change: 0.04, changePercent: 1.01,
                           turnoverRate: nil, peRatio: nil, marketCap: nil,
                           circulationMarketCap: nil, amplitude: nil, volumeRatio: nil,
                           pbRatio: nil, limitUp: nil, limitDown: nil, quoteTime: nil,
                           outerLots: 70000, innerLots: 53456)
        let e = EtfQuoteSource.convert(q, book: nil)
        XCTAssertEqual(e.amountYuan, 49382.4 * 10_000, accuracy: 0.01)
        XCTAssertEqual(e.ts, .distantPast)
        XCTAssertEqual(e.outerLots, 70000)
        XCTAssertFalse(EtfRules.isFresh(e, now: Date()))
    }

    func testOuterInnerLotsRequirePair() {
        var fields = Array(repeating: "0", count: 50)
        fields[7] = "1200"; fields[8] = "800"
        let ok = StockQuotes.outerInnerLots(fields, isHK: false)
        XCTAssertEqual(ok?.outer, 1200)
        XCTAssertEqual(ok?.inner, 800)
        XCTAssertNil(StockQuotes.outerInnerLots(fields, isHK: true))   // 港股布局不同
        fields[8] = "0"; fields[7] = "0"
        XCTAssertNil(StockQuotes.outerInnerLots(fields, isHK: false))  // 合计 0 → 缺字段
    }

    func testPoolCodeValidation() {
        XCTAssertTrue(EtfPool.isValidCode("510300"))
        XCTAssertTrue(EtfPool.isValidCode("159915"))
        XCTAssertFalse(EtfPool.isValidCode("600519"))
        XCTAssertFalse(EtfPool.isValidCode("51030"))
        // 2026-12-16 起：清单 = 13 个宽基指数下「有可用基线」的场内 ETF（删掉 67 只不运行的），不分重点/观察
        XCTAssertGreaterThanOrEqual(EtfPool.builtin.count, 80)
        // 已删除的不运行标的不得回流
        for gone in ["510390", "159212", "530580", "563520", "561930"] {
            XCTAssertFalse(EtfPool.builtin.contains { $0.code == gone }, gone)
        }
        XCTAssertEqual(EtfPool.builtin.filter { $0.group == .core }.count, EtfPool.builtin.count)
        // 每只都必须：代码合法、代码唯一、指数类别非空
        XCTAssertEqual(Set(EtfPool.builtin.map { $0.code }).count, EtfPool.builtin.count)
        XCTAssertTrue(EtfPool.builtin.allSatisfy { EtfPool.isValidCode($0.code) })
        XCTAssertTrue(EtfPool.builtin.allSatisfy { !$0.indexCategory.isEmpty })
        // 覆盖的指数类别要够宽（宽基 + 板块）
        XCTAssertGreaterThanOrEqual(Set(EtfPool.builtin.map { $0.indexCategory }).count, 12)
    }

    // MARK: - 详情弹窗展示口径（2026-12-16）

    private func quote(_ hm: String, amount: Double, outer: Double = 0, inner: Double = 0,
                       price: Double = 1.0) -> EtfQuote {
        let ts = ChinaTime.formatter("yyyy-MM-dd HH:mm").date(from: "2026-12-16 " + hm)!
        return EtfQuote(symbol: "sh510300", code: "510300", name: "沪深300ETF", ts: ts,
                        price: price, prevClose: 1.0, pct: 0, amountYuan: amount,
                        volumeLots: 0, outerLots: outer, innerLots: inner,
                        source: "test", book: nil)
    }

    func testDetailSeriesKeepsLastTradedMinutesAcrossLunch() {
        let quotes = [
            quote("11:27", amount: 1e8), quote("11:28", amount: 1.2e8), quote("11:29", amount: 1.5e8),
            quote("13:01", amount: 2.0e8)
        ]
        let end = quotes.last!.ts
        let s = EtfRules.detailSeries(quotes, end: end, slots: 5)
        // 跨午休也能出最近有成交的分钟桶（不因 11:29→13:01 断档整段为空）
        XCTAssertFalse(s.values.isEmpty)
        XCTAssertEqual(s.values.count, s.labels.count)
        XCTAssertTrue(s.labels.contains("29"))
        XCTAssertEqual(s.labels.last, "01")
        XCTAssertTrue(s.partial)
        XCTAssertFalse(s.values.contains { $0 <= 0 })
    }

    func testDetailWindowComputedFromStoredQuotesWithoutFreshness() {
        // 模拟午休/收盘后打开详情：行情不新鲜、窗口也早就不在判定期内，展示口径仍要算出来
        var quotes: [EtfQuote] = []
        for (i, hm) in ["09:55", "09:56", "09:57", "09:58", "09:59", "10:00"].enumerated() {
            quotes.append(quote(hm, amount: Double(i) * 0.1e8, outer: Double(i) * 100,
                                inner: Double(i) * 50))
        }
        let end = quotes.last!.ts
        var settings = EtfSettings()
        settings.windowMinutes = 5
        // 基线：前 6 日，每天同时段都约 0.5 亿
        let days = (1...6).map { d in
            EtfBaselineDay(date: String(format: "2026-12-%02d", 9 + d),
                           amounts: Array(repeating: 0.1e8, count: EtfBaseline.labels.count),
                           estimated: false)
        }
        let baseline = EtfBaseline(symbol: "sh510300", asOf: "2026-12-16", days: days)
        let w = EtfRules.detailWindow(quotes: quotes, baseline: baseline, settings: settings, end: end)
        XCTAssertEqual(w.amountYi ?? 0, 0.5, accuracy: 1e-9)
        XCTAssertNotNil(w.ratio)
        XCTAssertEqual(w.baselineDays, 6)
        XCTAssertNotNil(w.baselineP50Yi)
        XCTAssertEqual(w.minuteAmountsYi?.count, 5)
        XCTAssertNotNil(w.imbalance)
    }
}
