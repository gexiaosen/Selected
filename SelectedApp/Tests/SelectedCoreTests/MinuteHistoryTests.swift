import XCTest
@testable import SelectedCore

/// 历史分时（腾讯 generalminute/history/minute）：签名 / 解析 / 交易时段过滤。
final class MinuteHistoryTests: XCTestCase {

    private let sample = #"""
    {"code":0,"msg":"ok","data":{"stockCode":"sh600519","date":"20261218","preClose":"1486.40","minList":["0930 1490.00 358 53342000.00","0931 1492.03 1398 208319875.00","1129 1507.01 14907 2235896713.03","1130 1506.00 14986 2247800595.66","1458 1520.98 31187 4698216869.20","1530 1516.44 33483 5046391320.40"]}}
    """#

    private let emptySample = #"""
    {"code":0,"msg":"ok","data":{"stockCode":"sh600519","date":"20261220","preClose":"","minList":[]}}
    """#

    // MARK: 签名

    func testHistoryMinuteSignMatchesReal() {
        // 2026-12-18 实测：date=20261218&stockCode=sh600519 → f130453f829c066145045a39eb364de9
        XCTAssertEqual(KLineService.historyMinuteSign(date: "20261218", fullCode: "sh600519"),
                       "f130453f829c066145045a39eb364de9")
    }

    func testHistoryMinuteURLShape() {
        let url = KLineService.tencentHistoryMinuteURL(fullCode: "sh600519", date: "2026-12-18")!
        XCTAssertTrue(url.contains("date=20261218"), "日期必须 yyyyMMdd（带横杠会 check param failed）")
        XCTAssertTrue(url.contains("stockCode=sh600519"))
        XCTAssertTrue(url.contains("sign=f130453f829c066145045a39eb364de9"))
        XCTAssertNil(KLineService.tencentHistoryMinuteURL(fullCode: "sh600519", date: "2026-12"),
                     "非法日期直接拒绝")
    }

    // MARK: 解析

    func testParseHistoryMinuteRealResponse() {
        let result = KLineService.parseTencentHistoryMinute(Data(sample.utf8))
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.previousClose ?? 0, 1486.40, accuracy: 1e-6, "preClose 字符串数字")
        // 6 行中 1530 盘后行被过滤 → 5 个交易时段点
        XCTAssertEqual(result?.points.count, 5)
        let first = result!.points[0]
        XCTAssertEqual(first.time, "09:30", "HHmm → HH:mm")
        XCTAssertEqual(first.price, 1490.00, accuracy: 1e-6)
        XCTAssertEqual(first.volume, 358, accuracy: 1e-3, "累计量（手）")
        XCTAssertEqual(first.amount, 53342000.00, accuracy: 1e-2, "累计额（元）")
        XCTAssertEqual(result!.points[1].time, "09:31")
        XCTAssertEqual(result!.points[4].time, "14:58")
        XCTAssertFalse(result!.points.contains { $0.time == "15:30" }, "盘后行不得混入分时")
    }

    func testParseHistoryMinuteEmptyMeansNonTradingDay() {
        let result = KLineService.parseTencentHistoryMinute(Data(emptySample.utf8))
        XCTAssertNotNil(result, "非交易日返回空列表（不是解析失败）")
        XCTAssertTrue(result!.points.isEmpty)
        XCTAssertNil(result!.previousClose, "preClose 为空串 → nil")
    }

    func testParseHistoryMinuteRejectsGarbage() {
        XCTAssertNil(KLineService.parseTencentHistoryMinute(Data(#"{"code":1,"msg":"check param failed"}"#.utf8)))
        XCTAssertNil(KLineService.parseTencentHistoryMinute(Data("not json".utf8)))
    }

    func testTradingMinuteBoundary() {
        XCTAssertTrue(KLineService.isTradingMinute(930))
        XCTAssertTrue(KLineService.isTradingMinute(1130))
        XCTAssertTrue(KLineService.isTradingMinute(1300))
        XCTAssertTrue(KLineService.isTradingMinute(1500))
        XCTAssertFalse(KLineService.isTradingMinute(929))
        XCTAssertFalse(KLineService.isTradingMinute(1131))
        XCTAssertFalse(KLineService.isTradingMinute(1259))
        XCTAssertFalse(KLineService.isTradingMinute(1501))
        XCTAssertFalse(KLineService.isTradingMinute(1530))
    }
}