import XCTest
@testable import SelectedCore

/// 两融余额 + 涨停原因补齐：解析口径。
final class MarginAndReasonTests: XCTestCase {

    private let marginSample = #"""
    {"version":"x","result":{"pages":1355,"data":[{"DIM_DATE":"2026-12-21 00:00:00","RZRQYE":2231553385873,"RZJME":5332561306},{"DIM_DATE":"2026-12-18 00:00:00","RZRQYE":2226040664216,"RZJME":-6498537310}],"count":4063},"success":true,"code":0}
    """#

    private let ztSample = #"""
    {"status_code":0,"data":{"page":{"limit":200,"total":31,"count":1,"page":1},"info":[{"open_num":6,"first_limit_up_time":"1797902702","last_limit_up_time":"1797922595","code":"605118","limit_up_type":"T字板","order_volume":230000.0,"change_rate":9.9887,"turnover_rate":6.0157,"reason_type":"机器人视觉+无人机光学+AR/VR镜头+股份回购","order_amount":6736700.0,"high_days":"2天2板","name":"力鼎光电","latest":29.29}]}}
    """#

    // MARK: 两融

    func testParseMarginRealResponse() {
        let rows = MarginTradingSource.parse(marginSample)!
        XCTAssertEqual(rows.count, 2)
        let a = rows[0]
        XCTAssertEqual(a.date, "2026-12-21", "去掉 00:00:00 后缀")
        XCTAssertEqual(a.balance, 2231553385873, accuracy: 1, "元")
        XCTAssertEqual(a.financingNetBuy, 5332561306, accuracy: 1, "RZJME = 融资净买入，不是余额差")
        XCTAssertEqual(a.balanceYi, 22315.53385873, accuracy: 1e-5, "换算亿元")
        XCTAssertEqual(a.financingNetBuyYi, 53.32561306, accuracy: 1e-5)
        let b = rows[1]
        XCTAssertEqual(b.date, "2026-12-18")
        XCTAssertEqual(b.financingNetBuyYi, -64.9853731, accuracy: 1e-5, "净偿还为负")
        XCTAssertGreaterThan(rows[0].date, rows[1].date, "按日期降序")
    }

    func testMarginInvalidPayloadReturnsNil() {
        XCTAssertNil(MarginTradingSource.parse(#"{"result":null,"success":false}"#))
        XCTAssertNil(MarginTradingSource.parse("not json"))
    }

    func testMarginDateNormalize() {
        XCTAssertEqual(MarginTradingSource.normalizeDate("2026-12-21 00:00:00"), "2026-12-21")
        XCTAssertEqual(MarginTradingSource.normalizeDate("2026-12-21"), "2026-12-21")
    }

    // MARK: 涨停原因

    func testParseLimitUpReasonRealResponse() {
        let (rows, total) = LimitUpReasonSource.parsePage(ztSample, page: 1)!
        XCTAssertEqual(total, 31, "同花顺涨停池家数（仅用于分页 / 补齐，不替换东财家数）")
        XCTAssertEqual(rows.count, 1)
        let a = rows[0]
        XCTAssertEqual(a.code, "605118")
        XCTAssertEqual(a.reason, "机器人视觉+无人机光学+AR/VR镜头+股份回购")
        XCTAssertEqual(a.form, "T字板")
        XCTAssertEqual(a.highDays, "2天2板")
        XCTAssertEqual(a.orderAmount, 6736700, accuracy: 1e-3)
        XCTAssertEqual(a.openNum, 6)
        XCTAssertEqual(a.firstSeal, "09:25:02", "Unix 秒 → 北京时间 HH:mm:ss")
        XCTAssertEqual(a.lastSeal, "14:56:35")
    }

    func testParseLimitUpReasonRejectsError() {
        XCTAssertNil(LimitUpReasonSource.parsePage(#"{"status_code":1,"status_msg":"error"}"#, page: 1))
        XCTAssertNil(LimitUpReasonSource.parsePage("oops", page: 1))
    }

    func testLimitUpReasonURLShape() {
        let url = LimitUpReasonSource.pageURL(date: "20261222", page: 2)!
        XCTAssertTrue(url.contains("page=2"))
        XCTAssertTrue(url.contains("limit=200"))
        XCTAssertTrue(url.contains("date=20261222"))
        XCTAssertTrue(url.contains("filter=HS,GEM2STAR"))
    }
}