import XCTest
@testable import SelectedCore

// MARK: - 第六批：全球行情并入自选 / 提醒（目录映射 / 行情适配 / 跨市场时段）

final class GlobalWatchIntegrationTests: XCTestCase {

    // MARK: 目录与自选标识

    func testCatalogResolvesWatchCodesAndRejectsLocalCodes() throws {
        let aapl = try XCTUnwrap(GlobalMarketCatalog.instrument(forWatchCode: "105.AAPL"))
        XCTAssertEqual(aapl.code, "AAPL")
        XCTAssertEqual(aapl.watchCode, "105.AAPL")
        XCTAssertEqual(aapl.quoteMarket, "us")
        XCTAssertEqual(aapl.alertMarket, .us)

        let spy = try XCTUnwrap(GlobalMarketCatalog.instrument(forWatchCode: "107.SPY"))
        XCTAssertEqual(spy.tab, .usETFs)
        XCTAssertEqual(spy.alertMarket, .us)

        // 港股 ETF 用 5 位原始代码入自选（与既有港股口径一致），secid 仍可宽容解析
        let hk = try XCTUnwrap(GlobalMarketCatalog.instrument(forWatchCode: "02800"))
        XCTAssertEqual(hk.tab, .hkETFs)
        XCTAssertEqual(hk.watchCode, "02800")
        XCTAssertEqual(hk.alertMarket, .hk)
        XCTAssertEqual(GlobalMarketCatalog.instrument(forAnyCode: "116.02800")?.watchCode, "02800")
        XCTAssertEqual(GlobalMarketCatalog.instrument(forAnyCode: "aapl")?.secid, "105.AAPL")

        let fut = try XCTUnwrap(GlobalMarketCatalog.instrument(forWatchCode: "103.NQ00Y"))
        XCTAssertEqual(fut.alertMarket, .futures)
        XCTAssertEqual(GlobalMarketCatalog.instrument(forWatchCode: "133.USDCNH")?.priceDigits, 4)

        XCTAssertNil(GlobalMarketCatalog.instrument(forWatchCode: "600276"))
        XCTAssertNil(GlobalMarketCatalog.instrument(forAnyCode: "000001"))
        XCTAssertNil(GlobalMarketCatalog.instrument(forWatchCode: "300750"))
    }

    func testAlertMarketResolverCoversHKStocksAndRejectsUnsupportedIndices() {
        XCTAssertEqual(AlertMarketResolver.market(forWatchCode: "00700"), .hk)
        XCTAssertEqual(AlertMarketResolver.market(forWatchCode: "hk00100"), .hk)
        XCTAssertEqual(AlertMarketResolver.market(forWatchCode: "02800"), .hk)
        XCTAssertEqual(AlertMarketResolver.market(forWatchCode: "600276"), .cn)
        XCTAssertEqual(AlertMarketResolver.market(forWatchCode: "105.AAPL"), .us)
        XCTAssertEqual(AlertMarketResolver.market(forWatchCode: "103.NQ00Y"), .futures)
        XCTAssertEqual(AlertMarketResolver.market(forWatchCode: "100.HSI"), .hk)
        XCTAssertEqual(AlertMarketResolver.market(forWatchCode: "100.SPX"), .us)
        XCTAssertNil(AlertMarketResolver.market(forWatchCode: "100.N225"))
        XCTAssertNotNil(AlertMarketResolver.unsupportedMessage(forWatchCode: "100.N225"))
        XCTAssertNil(AlertMarketResolver.unsupportedMessage(forWatchCode: "00700"))
    }

    func testPriceDigitsAndMarketLabelsForGlobalSymbols() {
        XCTAssertEqual(StockFmt.priceDigits(code: "105.AAPL"), 2)
        XCTAssertEqual(StockFmt.priceDigits(code: "107.SPY"), 2)
        XCTAssertEqual(StockFmt.priceDigits(code: "02800"), 3)
        XCTAssertEqual(StockFmt.priceDigits(code: "133.USDCNH"), 4)
        // 既有个股 / 场内基金口径不受影响
        XCTAssertEqual(StockFmt.priceDigits(code: "600276"), 2)
        XCTAssertEqual(StockFmt.priceDigits(code: "159338"), 3)

        XCTAssertEqual(StockFmt.price(6.7093, code: "133.USDCNH"), "6.7093")
        XCTAssertEqual(StockFmt.price(22.82, code: "02800"), "22.820")
        XCTAssertEqual(StockFmt.price(342.01, code: "105.AAPL"), "342.01")

        let us = StockQuotes.marketInfo("105.AAPL")
        XCTAssertEqual(us.tag, "美")
        XCTAssertEqual(us.display, "US.AAPL")
        let hk = StockQuotes.marketInfo("02800")
        XCTAssertEqual(hk.tag, "港")
        XCTAssertEqual(hk.display, "HK02800")
        let fut = StockQuotes.marketInfo("103.NQ00Y")
        XCTAssertEqual(fut.tag, "期")
        XCTAssertEqual(fut.display, "FUT.NQ00Y")
        // A 股 / 港股标识保持原样
        XCTAssertEqual(StockQuotes.marketInfo("600276").display, "SH600276")
        XCTAssertEqual(StockQuotes.marketInfo("00100").display, "HK00100")

        XCTAssertEqual(StockQuotes.fullCode("105.AAPL"), "105.AAPL")
        XCTAssertEqual(StockQuotes.fullCode("02800"), "02800")
        XCTAssertEqual(StockQuotes.fullCode("600276"), "sh600276")
    }

    func testCatalogSearchCoversCodeNameAndTab() {
        XCTAssertEqual(GlobalMarketCatalog.search("aapl").first?.instrument.code, "AAPL")
        XCTAssertEqual(GlobalMarketCatalog.search("105.AAPL").first?.instrument.code, "AAPL")
        XCTAssertEqual(GlobalMarketCatalog.search("nq00y").first?.instrument.code, "NQ00Y")
        XCTAssertEqual(GlobalMarketCatalog.search("盈富").first?.instrument.watchCode, "02800")
        XCTAssertTrue(GlobalMarketCatalog.search("02800").contains { $0.instrument.tab == .hkETFs })
        let us = GlobalMarketCatalog.search("美股")
        XCTAssertTrue(us.contains { $0.instrument.tab == .usStocks })
        XCTAssertTrue(us.contains { $0.instrument.tab == .usETFs })
        let futures = GlobalMarketCatalog.search("期货")
        XCTAssertEqual(futures.count, GlobalMarketCatalog.futures.count)
        XCTAssertTrue(GlobalMarketCatalog.search("zzzz-no-such").isEmpty)
        XCTAssertTrue(GlobalMarketCatalog.search("  ").isEmpty)
    }

    // MARK: 行情适配

    func testGlobalQuoteAdaptsToStockQuoteWithUnitsAndNoLimits() {
        let g = GlobalQuote(secid: "105.AAPL", code: "AAPL", name: "苹果", price: 342.01,
                            change: 4.25, changePercent: 1.26,
                            open: 336.195, high: 342.59, low: 336.0, previousClose: 337.76,
                            volume: 39_085_316, amount: 13_333_286_912,
                            amplitude: 1.95, turnoverRate: 0.27,
                            peRatio: 37.6, pbRatio: 44.34,
                            marketCap: 4_970_151_565_820, floatMarketCap: 4_970_151_565_820)
        let q = g.stockQuote(market: "us")
        XCTAssertEqual(q.currentPrice, 342.01, accuracy: 1e-9)
        XCTAssertEqual(q.change, 4.25, accuracy: 1e-9)
        XCTAssertEqual(q.changePercent, 1.26, accuracy: 1e-9)
        XCTAssertEqual(q.turnover, 1_333_328.6912, accuracy: 1e-3, "成交额 元 → 万元")
        XCTAssertEqual(q.marketCap ?? 0, 49_701.5156582, accuracy: 1e-4, "市值 元 → 亿元")
        XCTAssertEqual(q.circulationMarketCap ?? 0, 49_701.5156582, accuracy: 1e-4)
        XCTAssertEqual(q.amplitude ?? 0, 1.95, accuracy: 1e-9)
        XCTAssertEqual(q.turnoverRate ?? 0, 0.27, accuracy: 1e-9)
        XCTAssertNil(q.volumeRatio, "东财列表无量比字段，不能造 0")
        XCTAssertNil(q.limitUp, "全球标的无涨跌停价")
        XCTAssertNil(q.limitDown)

        // 缺昨收时用 现价 - 涨跌额 补；再缺则回落现价
        let noPrev = GlobalQuote(secid: "116.02800", code: "02800", name: "", price: 22.82,
                                 change: 0.38, changePercent: 1.69,
                                 open: nil, high: nil, low: nil, previousClose: nil,
                                 volume: nil, amount: nil, amplitude: nil, turnoverRate: nil,
                                 peRatio: nil, pbRatio: nil, marketCap: nil, floatMarketCap: nil)
        let hk = noPrev.stockQuote(market: "hk", fallbackName: "盈富基金")
        XCTAssertEqual(hk.previousClose, 22.44, accuracy: 1e-9)
        XCTAssertEqual(hk.name, "盈富基金")
        XCTAssertEqual(hk.turnover, 0)
        XCTAssertEqual(hk.volume, 0)
    }

    func testCatalogMapsFetchedQuotesByWatchCode() {
        let aapl = GlobalQuote(secid: "105.AAPL", code: "AAPL", name: "苹果", price: 342.01,
                               change: 4.25, changePercent: 1.26,
                               open: 336.195, high: 342.59, low: 336.0, previousClose: 337.76,
                               volume: 39_085_316, amount: 13_333_286_912,
                               amplitude: 1.95, turnoverRate: 0.27,
                               peRatio: 37.6, pbRatio: 44.34,
                               marketCap: 4_970_151_565_820, floatMarketCap: 4_970_151_565_820)
        let hk = GlobalQuote(secid: "116.02800", code: "02800", name: "盈富基金", price: 22.82,
                             change: 0.38, changePercent: 1.69,
                             open: 22.6, high: 22.82, low: 22.6, previousClose: 22.44,
                             volume: 60_864_411, amount: 1_385_088_720,
                             amplitude: 1.07, turnoverRate: nil,
                             peRatio: nil, pbRatio: nil,
                             marketCap: nil, floatMarketCap: nil)
        let list = GlobalMarketCatalog.uniqueInstruments(
            forWatchCodes: ["105.AAPL", "600276", "02800", "105.AAPL", "105.UNKNOWN"])
        XCTAssertEqual(list.map(\.secid), ["105.AAPL", "116.02800"])

        let mapped = GlobalMarketCatalog.stockQuotes(
            from: ["105.AAPL": aapl, "116.02800": hk], for: list)
        XCTAssertEqual(Set(mapped.keys), ["105.AAPL", "02800"])
        XCTAssertEqual(mapped["105.AAPL"]?.currentPrice, 342.01)
        XCTAssertEqual(mapped["02800"]?.currentPrice, 22.82)
        XCTAssertEqual(mapped["02800"]?.market, "hketf")
    }

    // MARK: 跨市场时段与提醒判据

    func testMarketSpecificAlertWindows() {
        // 美股全天按美东 09:30–16:00（570...960）
        XCTAssertTrue(AlertWindow.anytime.contains(minuteOfDay: 600, market: .us))
        XCTAssertFalse(AlertWindow.anytime.contains(minuteOfDay: 300, market: .us))
        XCTAssertTrue(AlertWindow.open.contains(minuteOfDay: 580, market: .us))
        XCTAssertFalse(AlertWindow.open.contains(minuteOfDay: 601, market: .us))
        XCTAssertTrue(AlertWindow.tail.contains(minuteOfDay: 940, market: .us))
        // 港股午休 12:00–13:00 跳过（720...780）
        XCTAssertTrue(AlertWindow.anytime.contains(minuteOfDay: 700, market: .hk))
        XCTAssertFalse(AlertWindow.anytime.contains(minuteOfDay: 750, market: .hk))
        XCTAssertTrue(AlertWindow.anytime.contains(minuteOfDay: 800, market: .hk))
        // 期货随时全天；A 股窗口不变
        XCTAssertTrue(AlertWindow.anytime.contains(minuteOfDay: 30, market: .futures))
        XCTAssertFalse(AlertWindow.anytime.contains(minuteOfDay: 30, market: .cn))
        XCTAssertTrue(AlertWindow.anytime.contains(minuteOfDay: 630, market: .cn))
    }

    func testGlobalAlertEvaluationUsesMarketWindowAndNeverFiresLimits() {
        let upRule = AlertRule(kind: .upPct, threshold: 1.0, repeatMode: .daily)
        let limitRule = AlertRule(kind: .limitUp, threshold: 0, repeatMode: .daily)
        let us = AlertSubject(code: "105.AAPL", name: "苹果", price: 342.01,
                              changeAmount: 4.25, changePercent: 1.26,
                              rules: [upRule, limitRule], window: .anytime,
                              limitUp: nil, limitDown: nil, market: .us)
        let stamp = "2026-12-23 23:00:00"
        let openClock = AlertClock(day: "2026-12-23", minuteOfDay: 600,
                                   isTradingDay: true, stamp: stamp)
        let firings = AlertEval.evaluate([us], at: openClock)
        XCTAssertEqual(firings.count, 1, "美股开盘时段涨幅提醒应触发，涨停规则因无涨跌停价不触发")
        XCTAssertEqual(firings.first?.kind, .upPct)

        let closedClock = AlertClock(day: "2026-12-23", minuteOfDay: 300,
                                     isTradingDay: true, stamp: stamp)
        XCTAssertTrue(AlertEval.evaluate([us], at: closedClock).isEmpty,
                      "美东非交易时段不评估")
    }

    func testMarketSessionConvertsDateAndWeekday() throws {
        let iso = ISO8601DateFormatter()
        let winterNY = try XCTUnwrap(iso.date(from: "2026-12-23T15:00:00Z"))
        // 北京时间 23:00 = 美东冬令时 10:00（同一天）
        XCTAssertEqual(GlobalMarketSession.day(winterNY, market: .us), "2026-12-23")
        XCTAssertEqual(GlobalMarketSession.minuteOfDay(winterNY, market: .us), 600)
        XCTAssertTrue(GlobalMarketSession.isTradingDay(winterNY, market: .us))
        XCTAssertTrue(GlobalMarketSession.isOpen(now: winterNY, market: .us))

        let afterMidnight = try XCTUnwrap(iso.date(from: "2026-12-23T16:30:00Z"))
        // 北京时间已跨到 12-24 00:30，美东仍是 12-23 11:30
        XCTAssertEqual(GlobalMarketSession.day(afterMidnight, market: .cn), "2026-12-24")
        XCTAssertEqual(GlobalMarketSession.day(afterMidnight, market: .us), "2026-12-23")
        XCTAssertEqual(GlobalMarketSession.minuteOfDay(afterMidnight, market: .us), 690)

        let saturday = try XCTUnwrap(iso.date(from: "2026-12-26T10:00:00Z"))   // 周六 18:00 北京
        XCTAssertFalse(GlobalMarketSession.isTradingDay(saturday, market: .cn))
        XCTAssertFalse(GlobalMarketSession.isTradingDay(saturday, market: .futures))
        let fridayNight = try XCTUnwrap(iso.date(from: "2026-12-25T18:00:00Z")) // 周六 02:00 北京（周五夜盘）
        XCTAssertTrue(GlobalMarketSession.isTradingDay(fridayNight, market: .futures))
    }

    // MARK: 全球 K 线（东财 kline/get）

    func testGlobalKLineURLMapsPeriodsAndRejectsUnsafeSecid() throws {
        let fixed = ISO8601DateFormatter().date(from: "2026-12-23T00:00:00Z")!
        let daily = try XCTUnwrap(GlobalMarketSource.klineURL(
            secid: "105.AAPL", period: .daily, count: 500, now: fixed))
        XCTAssertTrue(daily.contains("secid=105.AAPL"))
        XCTAssertTrue(daily.contains("klt=101"))
        XCTAssertTrue(daily.contains("fqt=1"))
        XCTAssertTrue(daily.contains("lmt=500"))

        let weekly = try XCTUnwrap(GlobalMarketSource.klineURL(
            secid: "116.02800", period: .weekly, count: 250, now: fixed))
        XCTAssertTrue(weekly.contains("klt=102"))
        let monthly = try XCTUnwrap(GlobalMarketSource.klineURL(
            secid: "103.NQ00Y", period: .monthly, count: 120, now: fixed))
        XCTAssertTrue(monthly.contains("klt=103"))

        XCTAssertNil(GlobalMarketSource.klineURL(secid: "105.AAPL", period: .minute, count: 120, now: fixed),
                     "全球 K 线只做日 / 周 / 月，分时不走 kline 接口")
        XCTAssertNil(GlobalMarketSource.klineURL(secid: "105.AAPL&x=1", period: .daily, count: 10, now: fixed))
        XCTAssertNil(GlobalMarketSource.klineURL(secid: "AAPL", period: .daily, count: 10, now: fixed))
    }

    func testGlobalKLineParserKeepsValidOHLCVAndSkipsMalformedRows() {
        let json = """
        {"data":{"klines":[
        "2026-12-22,341.200,345.100,346.000,340.800,30000000,10200000000.000,1.52,1.14,3.900,0.20",
        "2026-12-21,340.000,341.200,342.000,339.500,28000000,9500000000.000,0.74,0.35,1.200,0.18",
        "bad-date,1,1,1,1,10,10.0,0,0,0,0",
        "2026-12-20,10,12,11,9,10,100.0,0,0,0,0",
        "2026-12-19,10,10,10,10,0,0.0,0,0,0,0"
        ]}}
        """
        let items = GlobalMarketSource.parseKLines(json)
        XCTAssertEqual(items.count, 3, "坏日期 / 最高低于收盘的坏行被跳过，零量行保留")
        XCTAssertEqual(items.first?.date, "2026-12-19")
        XCTAssertEqual(items.last?.date, "2026-12-22")
        let last = items.last!
        XCTAssertEqual(last.open, 341.2, accuracy: 1e-9)
        XCTAssertEqual(last.close, 345.1, accuracy: 1e-9)
        XCTAssertEqual(last.high, 346.0, accuracy: 1e-9)
        XCTAssertEqual(last.low, 340.8, accuracy: 1e-9)
        XCTAssertEqual(last.volume, 30_000_000, accuracy: 1e-9)
        XCTAssertEqual(last.amount, 10_200_000_000, accuracy: 1e-3)

        XCTAssertTrue(GlobalMarketSource.parseKLines("{\"data\":null}").isEmpty)
        XCTAssertTrue(GlobalMarketSource.parseKLines("not-json").isEmpty)
    }

    func testAlertBodyUsesGlobalPricePrecision() {
        let f = AlertFiring(code: "133.USDCNH", name: "美元兑离岸人民币",
                            kind: .upPrice, threshold: 6.8, price: 6.8093,
                            changeAmount: 0.0093, changePercent: 0.14,
                            repeatMode: .once, firedAt: "2026-12-23 23:00:00",
                            day: "2026-12-23")
        let body = f.body
        XCTAssertTrue(body.contains("6.8000"), "USDCNH 阈值按 4 位小数显示：\(body)")
        XCTAssertTrue(body.contains("6.8093"), "USDCNH 现价按 4 位小数显示：\(body)")
    }
}