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

    private func settings() -> EtfSettings {
        var s = EtfSettings()
        s.sampleSeconds = 5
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
        // 5 秒采样：09:33:00–09:34:55 每 5 秒一点，末笔跳到 4 倍以上
        let hm = ChinaTime.formatter("HH:mm:ss")
        var history: [EtfQuote] = []
        for step in stride(from: 0, to: 120, by: 5) {
            let ts = date("09:33:00").addingTimeInterval(Double(step))
            history.append(quote("sh510300", price: 3.0,
                                 amountYi: 1.0 + Double(step) / 1200,
                                 outer: 1000, inner: 800,
                                 at: hm.string(from: ts), pct: 0.4))
        }
        let q = quote("sh510300", price: 3.03, amountYi: 5.0, outer: 1800, inner: 900,
                      at: "09:35:00", pct: 0.5)
        let hits = EtfRules.earlyWarnings(fund: fund(), quote: q, history: history,
                                          baseline: baseline("sh510300"), settings: settings(),
                                          now: date("09:35:05"))
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits.first?.candidate, "lift")
        XCTAssertEqual(hits.first?.windowMinutes, 1)
    }

    func testEarlyWarningRespectsFloor() {
        var history: [EtfQuote] = []
        for hm in ["09:33", "09:34"] {
            history.append(quote("sh510300", price: 3.0, amountYi: 0.98, outer: 1000, inner: 800,
                                 at: "\(hm):00", pct: 0.4))
        }
        // 只放量 0.5 亿，低于 1 亿门槛
        let q = quote("sh510300", price: 3.03, amountYi: 1.5, outer: 1100, inner: 850,
                      at: "09:35:00", pct: 0.5)
        let hits = EtfRules.earlyWarnings(fund: fund(), quote: q, history: history,
                                          baseline: baseline("sh510300"), settings: settings(),
                                          now: date("09:35:05"))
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
        var settings = self.settings()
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
        XCTAssertEqual(EtfPool.builtin.filter { $0.group == .core }.count, 20)
        XCTAssertEqual(EtfPool.builtin.count, 30)
    }
}