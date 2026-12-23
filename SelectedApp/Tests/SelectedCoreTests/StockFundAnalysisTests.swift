import XCTest
@testable import SelectedCore

/// 腾讯个股资金分析（hsfundtab）与个股两融（hspublic rzrq）：解析 + URL 形状。
final class StockFundAnalysisTests: XCTestCase {

    /// 真实回包（600276，2026-12-22）：trade stockType=GP-A
    private let fundSample = #"""
    {"code":0,"msg":"ok","data":{"todayFundFlow":{"desc":"逐笔统计","stockCode":"sh600276","mainNetIn":"-219599520","mainIn":"727529217","mainInRate":"18","mainOut":"947128737","mainOutRate":"23","retailIn":"1293434302","retailInRate":"32","retailOut":"1073834782","retailOutRate":"27","superFlow":"-254527384","bigFlow":"34927864","normalFlow":"104260649","smallFlow":"115338871","rank":"","summary":{"mcRatio":"0.08","rank":"5501/5583","s0":"主力净流入额市场排名5501/5583，占流通市值比例0.08%；连续7日净流出；今日净流入较近5日净流入的均值增加1064.43万元。"}},"todayFundTrend":{"stockCode":"sh600276","minList":[{"time":"202612220930","Price":"45.26","MainNetInflow":"-13908241","RetailNetInflow":"13908241","SuperNetInflow":"-16686828","BigNetInflow":"2778586","NormalNetInflow":"5451207","SmallNetInflow":"8457034","MainInflow":"16108041","MainOutflow":"30016282"},{"time":"202612220931","Price":"45.20","MainNetInflow":"-18000000","RetailNetInflow":"18000000"}]},"fiveDayFundFlow":{"fiveDayMainNetIn":"-1219368298","DayMainNetInList":[{"date":"2026-12-18","mainNetIn":"-282409010"},{"date":"2026-12-22","mainNetIn":"-219599520"}]},"historyFundFlow":{"oneDayKlineList":[{"date":"2026-12-22","mainNetIn":"-219599520","price":"44.9","avgIn":"-2548101"},{"date":"2026-11-25","mainNetIn":"-39463735","price":"47.7","avgIn":"2869600"},{"date":"2026-12-18","mainNetIn":"-282409010","price":"45.6","avgIn":"470941"}],"summary":{"v0":"-1219368298","v1":"0.43"}},"activeFlow":null,"prec":"","insCode":"","ffHide":""}}
    """#

    private let marginSample = #"""
    {"code":0,"msg":"ok","data":{"cwjsg":null,"desc":{"nbzj":"沪股通持股比例"},"dzjy":null,"jjfe":null,"lhb":null,"nbzj":{},"rzrq":{"code":0,"data":[{"date":"20261221","rqye":"24911752","rzjmr":"11461729","rzmr":"242919335","rzrqce":"4359135229","rzye":"4384046981"},{"date":"20261218","rqye":"26503222","rzjmr":"-9043165","rzmr":"176372153","rzrqce":"4463258307","rzye":"4436258307"},{"date":"20260921","rqye":"34085484","rzjmr":"12191016","rzmr":"358562293","rzrqce":"5592586719","rzye":"5626672203"}]}}}
    """#

    // MARK: URL 形状

    func testFundFlowURLShape() {
        let url = TencentFundFlowSource.url(code: "600276") ?? ""
        XCTAssertTrue(url.hasPrefix(DataSourceEndpoints.tencentStockFundFlow))
        XCTAssertTrue(url.contains("code=sh600276"))
        XCTAssertTrue(url.contains("stockType=GP-A"))
        XCTAssertTrue(url.contains("app=mini_h5"))
        XCTAssertTrue(url.contains("historyFundFlow"))
        XCTAssertTrue(url.contains("todayFundTrend"))
        XCTAssertFalse(url.contains("type=historyFundFlow%2C"), "逗号保持字面量（与插件同 URL）")
    }

    func testMarginURLShape() {
        let url = TencentMarginSource.url(code: "600276") ?? ""
        XCTAssertTrue(url.hasPrefix(DataSourceEndpoints.tencentStockMargin))
        XCTAssertTrue(url.contains("code=sh600276"))
        XCTAssertTrue(url.contains("plate=rzrq"))
        XCTAssertTrue(url.contains("app=mini_h5"))
        XCTAssertEqual(TencentMarginSource.url(code: "abc"), nil, "不足 6 位代码 → nil")
    }

    // MARK: 资金分析解析

    func testParseFundFlowRealResponse() {
        let snap = TencentFundFlowSource.parse(fundSample)
        XCTAssertNotNil(snap)
        let t = snap!.today!
        XCTAssertEqual(t.mainNetIn ?? 0, -219599520, accuracy: 1)
        XCTAssertEqual(t.mainIn ?? 0, 727529217, accuracy: 1)
        XCTAssertEqual(t.mainOut ?? 0, 947128737, accuracy: 1)
        XCTAssertEqual(t.mainInRate ?? 0, 18, accuracy: 1e-6)
        XCTAssertEqual(t.mainOutRate ?? 0, 23, accuracy: 1e-6)
        XCTAssertEqual(t.retailIn ?? 0, 1293434302, accuracy: 1)
        XCTAssertEqual(t.retailOut ?? 0, 1073834782, accuracy: 1)
        XCTAssertEqual(t.retailNetIn ?? 0, 219599520, accuracy: 1, "源无 retailNetIn → 散户流入-流出")
        XCTAssertEqual(t.retailInRate ?? 0, 32, accuracy: 1e-6)
        XCTAssertEqual(t.superFlow ?? 0, -254527384, accuracy: 1)
        XCTAssertEqual(t.bigFlow ?? 0, 34927864, accuracy: 1)
        XCTAssertEqual(t.normalFlow ?? 0, 104260649, accuracy: 1)
        XCTAssertEqual(t.smallFlow ?? 0, 115338871, accuracy: 1)
        XCTAssertEqual(t.rank, "5501/5583")
        XCTAssertTrue(t.summary?.contains("连续7日净流出") ?? false)
    }

    func testParseFundFlowIntradayAndDays() {
        let snap = TencentFundFlowSource.parse(fundSample)!
        XCTAssertEqual(snap.intraday.count, 2)
        XCTAssertEqual(snap.intraday[0].time, "09:30", "yyyyMMddHHmm → HH:mm")
        XCTAssertEqual(snap.intraday[0].price ?? 0, 45.26, accuracy: 1e-6)
        XCTAssertEqual(snap.intraday[0].mainNetIn, -13908241, accuracy: 1)
        XCTAssertEqual(snap.intraday[0].retailNetIn, 13908241, accuracy: 1)
        XCTAssertEqual(snap.days.count, 3)
        XCTAssertEqual(snap.days.map(\.date), ["2026-11-25", "2026-12-18", "2026-12-22"], "按日期升序")
        XCTAssertEqual(snap.days.last?.price ?? 0, 44.9, accuracy: 1e-6)
        XCTAssertEqual(snap.days.last?.mainNetIn ?? 0, -219599520, accuracy: 1)
        XCTAssertEqual(snap.fiveDayMainNetIn ?? 0, -1219368298, accuracy: 1)
    }

    func testParseFundFlowFallbacksAndErrors() {
        let json = #"{"code":0,"data":{"todayFundFlow":{"superFlow":"-100","bigFlow":"40","retailIn":"500","retailOut":"450"}}}"#
        let snap = TencentFundFlowSource.parse(json)
        XCTAssertEqual(snap?.today?.mainNetIn, -60, "缺 mainNetIn → 超大单+大单")
        XCTAssertEqual(snap?.today?.retailNetIn, 50, "缺 retailNetIn → 流入-流出")
        XCTAssertNil(snap?.today?.rank)
        XCTAssertEqual(snap?.days.count, 0)
        XCTAssertNil(TencentFundFlowSource.parse(#"{"code":1,"msg":"param error"}"#))
        XCTAssertNil(TencentFundFlowSource.parse(#"{"code":0,"data":{"activeFlow":null}}"#),
                     "四个数据块全空 → nil（不当成空数据）")
        XCTAssertNil(TencentFundFlowSource.parse("not json"))
    }

    // MARK: 个股两融解析

    func testParseMarginRealResponse() {
        let rows = TencentMarginSource.parse(marginSample)
        XCTAssertEqual(rows?.count, 3)
        XCTAssertEqual(rows?.map(\.date), ["2026-09-21", "2026-12-18", "2026-12-21"], "源降序 → 解析统一升序")
        let latest = rows!.last!
        XCTAssertEqual(latest.financingBalance ?? 0, 4384046981, accuracy: 1)
        XCTAssertEqual(latest.shortBalance ?? 0, 24911752, accuracy: 1)
        XCTAssertEqual(latest.totalBalance ?? 0, 4359135229, accuracy: 1)
        XCTAssertEqual(latest.financingBuy ?? 0, 242919335, accuracy: 1)
        XCTAssertEqual(latest.financingNetBuy ?? 0, 11461729, accuracy: 1)
        XCTAssertEqual(rows![1].financingNetBuy ?? 0, -9043165, accuracy: 1, "净偿还为负")
    }

    func testParseMarginRejectsEmptyAndErrors() {
        XCTAssertNil(TencentMarginSource.parse(#"{"code":0,"data":{"rzrq":{"code":0,"data":[]}}}"#),
                     "空列表 → nil")
        XCTAssertNil(TencentMarginSource.parse(#"{"code":0,"data":{"rzrq":{"code":1,"data":[]}}}"#))
        XCTAssertNil(TencentMarginSource.parse(#"{"code":1,"msg":"error"}"#))
        XCTAssertNil(TencentMarginSource.parse(#"{"code":0,"data":{"rzrq":null}}"#))
    }

    func testParseMarginDedupeDates() {
        let json = #"{"code":0,"data":{"rzrq":{"code":0,"data":[{"date":"20261221","rzye":"10","rzjmr":"1"},{"date":"20261221","rzye":"20","rzjmr":"2"},{"date":"20261218","rzye":"30","rzjmr":"-3"}]}}}"#
        let rows = TencentMarginSource.parse(json)
        XCTAssertEqual(rows?.count, 2, "同日重复只留一条")
        XCTAssertEqual(rows?.last?.financingBalance, 10, "保留首条")
    }
}