import XCTest
@testable import SelectedCore

/// 个股公告（东财）与财务趋势 / 业绩脉搏（腾讯 finance）：解析 + URL 形状。
final class AnnouncementAndFinancialTests: XCTestCase {

    private let announcementSample = #"""
    {"data":{"list":[{"art_code":"AN202612211832949606","codes":[{"ann_type":"A,SHA","inner_code":"33361422937467","market_code":"1","short_name":"恒瑞医药","stock_code":"600276"}],"columns":[{"column_code":"001002008","column_name":"其他"}],"display_time":"2026-12-21 17:21:27:545","eiTime":"2026-12-21 17:20:58:000","listing_state":"0","notice_date":"2026-12-22 00:00:00","sort_date":"2026-12-22 12:00:00","title":"恒瑞医药:H股公告-翌日披露报表","title_ch":"恒瑞医药:H股公告-翌日披露报表","title_en":""},{"art_code":"AN202612181832876686","codes":[{"stock_code":"600276"}],"columns":[{"column_name":"其他"}],"display_time":"2026-12-18 17:27:27:721","notice_date":"2026-12-19 00:00:00","title":"恒瑞医药:H股公告-翌日披露报表","title_ch":""}],"page_index":1,"page_size":12,"total_hits":200},"error":"","success":true}
    """#

    private let financialBasicSample = #"""
    {"code":0,"msg":"ok","data":{"codeType":"general","latest":"2026Q3","lrb":{"OperatingRevenue":{"single":[{"EndDate":20260630,"EndStr":"2026Q2","ReportType":"single","TBBD":"-14.50","value":"7315018407.3400"},{"EndDate":20260930,"EndStr":"2026Q3","ReportType":"single","TBBD":"20.55","value":"8953178996.0800"},{"EndDate":20260331,"EndStr":"2026Q1","ReportType":"single","TBBD":"12.98","value":"8140565320.7700"}]},"NPParentCompanyOwners":{"single":[{"EndDate":20260930,"EndStr":"2026Q3","ReportType":"single","TBBD":"88.92","value":"2457964788.1500"},{"EndDate":20260331,"EndStr":"2026Q1","ReportType":"single","TBBD":"21.78","value":"2282268233.1300"},{"EndDate":20260630,"EndStr":"2026Q2","ReportType":"single","TBBD":"-15.25","value":"2183171194.9700"}]},"NPDeductNonRecurringPL":{"single":[{"EndDate":20260930,"EndStr":"2026Q3","ReportType":"single","TBBD":"90.93","value":2513573273.9300003},{"EndDate":20260630,"EndStr":"2026Q2","ReportType":"single","TBBD":"-35.37","value":1557190224.1599998},{"EndDate":20260331,"EndStr":"2026Q1","ReportType":"single","TBBD":"16.59","value":"2172398804.5400"}]}},"zcfz":{},"xjll":{"NetOperateCashFlow":{"single":[{"EndDate":20260930,"EndStr":"2026Q3","ReportType":"single","TBBD":"21.76","value":"5856646257.0700"},{"EndDate":20260630,"EndStr":"2026Q2","ReportType":"single","TBBD":"-67.94","value":"1200557971.6300"},{"EndDate":20260331,"EndStr":"2026Q1","ReportType":"single","TBBD":"41.66","value":"786445900.7100"}]}}}}
    """#

    private let financialMainSample = #"""
    {"code":0,"msg":"ok","data":{"codeType":"general","data":{"ylnl":{"EPS":{"single":[{"EndDate":20260930,"EndStr":"2026Q3","ReportType":"single","TBBD":"88.91","value":"0.37033"},{"EndDate":20260630,"EndStr":"2026Q2","ReportType":"single","TBBD":"-15.25","value":"0.32893"},{"EndDate":20260331,"EndStr":"2026Q1","ReportType":"single","TBBD":"17.04","value":"0.34386"}]},"ROE":{"single":[{"EndDate":20260930,"EndStr":"2026Q3","ReportType":"single","TBBD":"68.25","value":"3.6788"},{"EndDate":20260630,"EndStr":"2026Q2","ReportType":"single","TBBD":"-23.14","value":"3.3865"},{"EndDate":20260331,"EndStr":"2026Q1","ReportType":"single","TBBD":"-10.07","value":"3.5870"}]},"NetProfitRatio":{"single":[{"EndDate":20260930,"EndStr":"2026Q3","ReportType":"single","TBBD":"56.71","value":"27.4535"},{"EndDate":20260630,"EndStr":"2026Q2","ReportType":"single","TBBD":"-0.88","value":"29.8451"},{"EndDate":20260331,"EndStr":"2026Q1","ReportType":"single","TBBD":"7.80","value":"28.0357"}]}}},"latest":"2026Q3"}}
    """#

    // MARK: URL 形状

    func testAnnouncementURLShape() {
        let url = AnnouncementSource.url(code: "600276") ?? ""
        XCTAssertTrue(url.hasPrefix(DataSourceEndpoints.eastmoneyAnnouncement))
        XCTAssertTrue(url.contains("stock_list=600276"))
        XCTAssertTrue(url.contains("ann_type=A"))
        XCTAssertTrue(url.contains("page_size=12"))
        XCTAssertTrue(url.contains("sr=-1"))
        XCTAssertNil(AnnouncementSource.url(code: "abc"), "不足 6 位 → nil")
    }

    func testFinancialURLShape() {
        let b = StockFinancialSource.basicURL(code: "600276") ?? ""
        let m = StockFinancialSource.mainURL(code: "600276") ?? ""
        XCTAssertTrue(b.hasPrefix(DataSourceEndpoints.tencentFinanceBasic))
        XCTAssertTrue(m.hasPrefix(DataSourceEndpoints.tencentFinanceMain))
        XCTAssertTrue(b.contains("symbol=sh600276"))
        XCTAssertTrue(m.contains("symbol=sh600276"))
    }

    // MARK: 公告解析

    func testParseAnnouncementsRealResponse() {
        let rows = AnnouncementSource.parse(announcementSample, stockCode: "600276")
        XCTAssertEqual(rows?.count, 2)
        let a = rows![0]
        XCTAssertEqual(a.artCode, "AN202612211832949606")
        XCTAssertEqual(a.title, "恒瑞医药:H股公告-翌日披露报表")
        XCTAssertEqual(a.date, "2026-12-22")
        XCTAssertEqual(a.displayTime, "2026-12-21 17:21")
        XCTAssertEqual(a.category, "其他")
        XCTAssertEqual(a.url, "https://data.eastmoney.com/notices/detail/600276/AN202612211832949606.html")
        let b = rows![1]
        XCTAssertEqual(b.title, "恒瑞医药:H股公告-翌日披露报表", "title_ch 为空 → 回退 title")
        XCTAssertEqual(b.date, "2026-12-19")
    }

    func testParseAnnouncementsFallbackCodeAndErrors() {
        let json = #"{"success":true,"data":{"list":[{"art_code":"AN1","codes":[{"stock_code":"000001"}],"columns":[],"display_time":"2026-12-21 09:05:00","notice_date":"","title":"平安银行:公告"}]}}"#
        let rows = AnnouncementSource.parse(json)
        XCTAssertEqual(rows?.first?.date, "2026-12-21", "notice_date 为空 → 用 display_time 日期")
        XCTAssertEqual(rows?.first?.category, "")
        XCTAssertEqual(rows?.first?.url, "https://data.eastmoney.com/notices/detail/000001/AN1.html")
        XCTAssertNil(AnnouncementSource.parse(#"{"success":false,"error":"x"}"#))
        XCTAssertNil(AnnouncementSource.parse(#"{"success":true}"#))
        XCTAssertEqual(AnnouncementSource.parse(#"{"success":true,"data":{"list":[]}}"#)?.count, 0,
                       "合法空列表 → []（不是 nil）")
    }

    func testParseAnnouncementsDedupeAndSkipsInvalid() {
        let json = #"{"success":true,"data":{"list":[{"art_code":"A","title_ch":"一","notice_date":"2026-12-21 00:00:00"},{"art_code":"A","title_ch":"重复","notice_date":"2026-12-21 00:00:00"},{"art_code":"","title_ch":"缺代码"},{"art_code":"B","title_ch":"","title":""}]}}"#
        let rows = AnnouncementSource.parse(json, stockCode: "600000")
        XCTAssertEqual(rows?.count, 1)
        XCTAssertEqual(rows?.first?.title, "一")
    }

    // MARK: 财务趋势解析

    func testParseFinancialRealShape() {
        let trend = StockFinancialSource.parse(basicText: financialBasicSample, mainText: financialMainSample)
        XCTAssertNotNil(trend)
        XCTAssertEqual(trend?.periods.map(\.label), ["2026Q1", "2026Q2", "2026Q3"], "按 EndDate 升序")
        XCTAssertEqual(trend?.latestLabel, "2026Q3")
        let p = trend!.latest!
        XCTAssertEqual(p.revenue ?? 0, 8953178996.08, accuracy: 1e-2)
        XCTAssertEqual(p.revenueYoY ?? 0, 20.55, accuracy: 1e-6)
        XCTAssertEqual(p.netProfit ?? 0, 2457964788.15, accuracy: 1e-2)
        XCTAssertEqual(p.netProfitYoY ?? 0, 88.92, accuracy: 1e-6)
        XCTAssertEqual(p.deductProfit ?? 0, 2513573273.93, accuracy: 1e-2)
        XCTAssertEqual(p.deductProfitYoY ?? 0, 90.93, accuracy: 1e-6)
        XCTAssertEqual(p.operatingCashFlow ?? 0, 5856646257.07, accuracy: 1e-2)
        XCTAssertEqual(p.operatingCashFlowYoY ?? 0, 21.76, accuracy: 1e-6)
        XCTAssertEqual(p.eps ?? 0, 0.37033, accuracy: 1e-6)
        XCTAssertEqual(p.epsYoY ?? 0, 88.91, accuracy: 1e-6)
        XCTAssertEqual(p.roe ?? 0, 3.6788, accuracy: 1e-6)
        XCTAssertEqual(p.roeYoY ?? 0, 68.25, accuracy: 1e-6)
        XCTAssertEqual(p.netMargin ?? 0, 27.4535, accuracy: 1e-6)
        XCTAssertEqual(p.netMarginYoY ?? 0, 56.71, accuracy: 1e-6)
        XCTAssertEqual(p.value(for: .revenue) ?? 0, p.revenue ?? 0, accuracy: 1e-6)
        XCTAssertEqual(p.yoy(for: .netMargin) ?? 0, 56.71, accuracy: 1e-6)
        XCTAssertTrue(StockFinancialMetric.revenue.isMoney)
        XCTAssertFalse(StockFinancialMetric.eps.isMoney)
    }

    func testParseFinancialWithoutMainKeepsBasicMetrics() {
        let trend = StockFinancialSource.parse(basicText: financialBasicSample, mainText: nil)
        XCTAssertEqual(trend?.periods.count, 3)
        let p = trend!.latest!
        XCTAssertEqual(p.revenue ?? 0, 8953178996.08, accuracy: 1e-2)
        XCTAssertNil(p.eps, "main 缺失 → EPS nil，不补 0")
        XCTAssertNil(p.roe)
        XCTAssertNil(p.netMargin)
        let q1 = trend!.periods.first!
        XCTAssertEqual(q1.label, "2026Q1")
        XCTAssertEqual(q1.deductProfit ?? 0, 2172398804.54, accuracy: 1e-2)
    }

    func testParseFinancialRejectsErrorsAndEmpty() {
        XCTAssertNil(StockFinancialSource.parse(basicText: #"{"code":1,"msg":"err"}"#, mainText: nil))
        XCTAssertNil(StockFinancialSource.parse(basicText: "not json", mainText: nil))
        XCTAssertNil(StockFinancialSource.parse(basicText: #"{"code":0,"data":{"lrb":{},"xjll":{}}}"#, mainText: nil),
                     "没有任何 single 序列 → nil")
        let badMain = #"{"code":1,"data":{}}"#
        let still = StockFinancialSource.parse(basicText: financialBasicSample, mainText: badMain)
        XCTAssertNotNil(still, "main 报错不影响 basic 指标")
        XCTAssertNil(still?.latest?.eps)
    }
}