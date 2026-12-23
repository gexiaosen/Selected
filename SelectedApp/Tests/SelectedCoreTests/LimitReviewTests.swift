import XCTest
@testable import SelectedCore

/// 涨停复盘（炸板池 / 跌停池）：解析口径 + 封板率 + URL 形状。
final class LimitReviewTests: XCTestCase {

    /// 真实抓取片段（2026-12-22 盘后，pagesize=3 截 2 行，字段原样）
    private let brokenSample = #"""
    {"rc":0,"rt":114,"svr":181669720,"lt":1,"full":0,"data":{"tc":29,"qdate":20261222,"pool":[
    {"c":"603955","m":1,"n":"灵动股份","p":35400,"ztp":35770,"zdp":8.856088638305664,"amount":580495776,"ltsz":4804488000.0,"tshare":5801892699.599999,"hs":12.070358276367188,"fbt":93714,"zbc":8,"zf":8.179581642150879,"zs":0.0,"zttj":{"days":2,"ct":1},"hybk":"基础建设"},
    {"c":"002931","m":0,"n":"锋龙股份","p":55990,"ztp":57350,"zdp":7.383966445922852,"amount":2319479520,"ltsz":11342222289.42,"tshare":12234142877.44,"hs":20.34391212463379,"fbt":95703,"zbc":7,"zf":9.301878929138184,"zs":0.0,"zttj":{"days":0,"ct":0},"hybk":"通用设备"}
    ]}}
    """#

    private let limitDownSample = #"""
    {"rc":0,"rt":111,"svr":181669721,"lt":1,"full":0,"data":{"tc":23,"qdate":20261222,"pool":[
    {"c":"603580","m":1,"n":"艾艾精工","p":45520,"zdp":-10.00395393371582,"amount":252901500,"ltsz":5948244064.0,"tshare":5948244064.0,"pe":621.1552734375,"hs":4.116325378417969,"fund":27312,"lbt":150000,"fba":552580936,"days":2,"oc":2,"hybk":"塑料"},
    {"c":"603030","m":1,"n":"全筑股份","p":1890,"zdp":-10.0,"amount":362764704,"ltsz":2489004352.7999997,"tshare":2489004352.7999997,"pe":-142.54722595214844,"hs":14.164590835571289,"fund":459838,"lbt":144915,"fba":30547314,"days":1,"oc":0,"hybk":"装修装饰"}
    ]}}
    """#

    // MARK: - 炸板池解析

    func testParseBrokenRealResponse() {
        let (rows, total) = LimitReviewSource.parseBrokenPage(brokenSample, date: "2026-12-22")
        XCTAssertEqual(total, 29)
        XCTAssertEqual(rows.count, 2)
        let a = rows[0]
        XCTAssertEqual(a.code, "603955")
        XCTAssertEqual(a.name, "灵动股份")
        XCTAssertEqual(a.date, "2026-12-22", "日期由请求日期盖章")
        XCTAssertEqual(a.price, 35.4, accuracy: 1e-9, "p 是 ×1000 的整数")
        XCTAssertEqual(a.changePct, 8.856088638305664, accuracy: 1e-6)
        XCTAssertEqual(a.amount, 580495776, accuracy: 1e-6)
        XCTAssertEqual(a.turnoverRate, 12.070358276367188, accuracy: 1e-9)
        XCTAssertEqual(a.floatCap, 4804488000.0, accuracy: 1e-3)
        XCTAssertEqual(a.totalCap, 5801892699.599999, accuracy: 1e-2)
        XCTAssertEqual(a.firstSeal, "09:37:14", "fbt 93714 → 09:37:14（补零）")
        XCTAssertEqual(a.brokenCount, 8, "zbc = 炸板次数")
        XCTAssertEqual(a.statDays, 2)
        XCTAssertEqual(a.statBoards, 1)
        XCTAssertEqual(a.statText, "2 天 1 板")
        XCTAssertEqual(a.industry, "基础建设")
    }

    func testBrokenStatTextFallsBackToDash() {
        let (rows, _) = LimitReviewSource.parseBrokenPage(brokenSample, date: "2026-12-22")
        XCTAssertEqual(rows[1].statText, "—", "zttj 0/0（锋龙股份）→ 不给编造板数")
        XCTAssertEqual(rows[1].brokenCount, 7)
    }

    // MARK: - 跌停池解析

    func testParseLimitDownRealResponse() {
        let (rows, total) = LimitReviewSource.parseLimitDownPage(limitDownSample, date: "2026-12-22")
        XCTAssertEqual(total, 23)
        XCTAssertEqual(rows.count, 2)
        let a = rows[0]
        XCTAssertEqual(a.code, "603580")
        XCTAssertEqual(a.name, "艾艾精工")
        XCTAssertEqual(a.date, "2026-12-22")
        XCTAssertEqual(a.price, 45.52, accuracy: 1e-9)
        XCTAssertEqual(a.changePct, -10.00395393371582, accuracy: 1e-6)
        XCTAssertEqual(a.amount, 252901500, accuracy: 1e-6)
        XCTAssertEqual(a.turnoverRate, 4.116325378417969, accuracy: 1e-9)
        XCTAssertEqual(a.pe, 621.1552734375, accuracy: 1e-3)
        XCTAssertEqual(a.sealFund, 27312, accuracy: 1e-6, "fund = 封单资金")
        XCTAssertEqual(a.boardAmount, 552580936, accuracy: 1e-6, "fba = 板上成交额")
        XCTAssertEqual(a.lastSeal, "15:00:00", "lbt 150000")
        XCTAssertEqual(a.days, 2)
        XCTAssertEqual(a.openCount, 2)
        XCTAssertEqual(a.industry, "塑料")
        XCTAssertEqual(a.streakText, "2 连跌停")

        let b = rows[1]
        XCTAssertEqual(b.lastSeal, "14:49:15", "lbt 144915 必须补零")
        XCTAssertEqual(b.streakText, "首跌停")
        XCTAssertEqual(b.days, 1)
    }

    // MARK: - 失败/畸形形状

    func testParseRejectsMalformed() {
        XCTAssertEqual(LimitReviewSource.parseBrokenPage("", date: "2026-12-22").rows.count, 0)
        XCTAssertEqual(LimitReviewSource.parseBrokenPage("<html>", date: "2026-12-22").total, 0)
        XCTAssertEqual(LimitReviewSource.parseBrokenPage(#"{"data":null}"#, date: "2026-12-22").total, 0)
        XCTAssertEqual(LimitReviewSource.parseLimitDownPage("<html>", date: "2026-12-22").total, 0)
        // 有 data 无 pool（超出覆盖窗口）→ rows 空、tc 仍可读
        let (r, t) = LimitReviewSource.parseLimitDownPage(#"{"data":{"tc":0}}"#, date: "2026-12-22")
        XCTAssertTrue(r.isEmpty)
        XCTAssertEqual(t, 0)
    }

    func testParseSkipsBadCodes() {
        let zb = #"{"data":{"tc":3,"pool":[{"c":"603955","n":"A","p":1000},{"c":"12345","n":"B","p":1000},{"c":"abc","n":"C","p":1000}]}}"#
        XCTAssertEqual(LimitReviewSource.parseBrokenPage(zb, date: "2026-12-22").rows.map(\.code),
                       ["603955"])
        let dt = #"{"data":{"tc":3,"pool":[{"c":"603580","n":"A","p":1000},{"c":"1234","n":"B","p":1000}]}}"#
        XCTAssertEqual(LimitReviewSource.parseLimitDownPage(dt, date: "2026-12-22").rows.map(\.code),
                       ["603580"])
    }

    func testParseToleratesMissingStatAndTimes() {
        let zb = #"{"data":{"tc":1,"pool":[{"c":"603955","n":"A","p":1000,"zbc":2}]}}"#
        let (rows, _) = LimitReviewSource.parseBrokenPage(zb, date: "2026-12-22")
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].statDays, 0)
        XCTAssertEqual(rows[0].statBoards, 0)
        XCTAssertEqual(rows[0].statText, "—")
        XCTAssertEqual(rows[0].firstSeal, "", "缺失的封板时间不能变成 00:00:00")
    }

    // MARK: - 封板率 / URL

    func testSealRate() {
        XCTAssertEqual(try XCTUnwrap(LimitReviewSource.sealRate(limitUp: 31, broken: 29)),
                       31.0 / 60.0, accuracy: 1e-9)
        XCTAssertNil(LimitReviewSource.sealRate(limitUp: 0, broken: 0))
        XCTAssertEqual(try XCTUnwrap(LimitReviewSource.sealRate(limitUp: 5, broken: 0)),
                       1.0, accuracy: 1e-9)
    }

    func testURLShapes() {
        let zb = LimitReviewSource.brokenURL(date: "2026-12-22", page: 0)
        XCTAssertTrue(zb.contains("/getTopicZBPool?"))
        XCTAssertTrue(zb.contains("sort=zbc%3Adesc"))
        XCTAssertTrue(zb.contains("date=20261222"))
        XCTAssertTrue(zb.contains("pagesize=200"))
        let dt = LimitReviewSource.limitDownURL(date: "2026-12-22", page: 1)
        XCTAssertTrue(dt.contains("/getTopicDTPool?"))
        XCTAssertTrue(dt.contains("sort=fund%3Aasc"))
        XCTAssertTrue(dt.contains("Pageindex=1"))
        XCTAssertTrue(dt.contains("ut="))
    }
}