import XCTest
@testable import SelectedCore

/// 龙虎榜营业部（同花顺）：搜索 / 基本信息 / 操作记录解析 + URL 形状。
final class BranchSeatTests: XCTestCase {

    private let searchSample = #"""
    {"status_code":0,"status_msg":"success","data":[{"id":"c3604b6035319f09","name":"东方财富证券股份有限公司拉萨北京中路营业部","org_id":"T004121818","type":"depart","hid":null,"icon":null},{"id":"f92580ad95be338b","name":"广发证券股份有限公司拉萨金珠西路证券营业部","org_id":"T000258204","type":"depart","hid":null,"icon":null}],"succeed":true}
    """#

    private let infoSample = #"""
    {"status_code":0,"data":{"trade_amount":334139890.14,"floating_capital_info":{"name":"","id":null,"img":""},"stock_info":null,"id":"c3604b6035319f09","sales_dept_info":{"full_name":"东方财富证券股份有限公司拉萨北京中路营业部","org_id":"T004121818","name":"东方财富证券拉萨北京中路第二证券营业部","id":"c3604b6035319f09"},"type":"1","dept_count":55},"status_msg":"success"}
    """#

    private let opSample = #"""
    {"status_code":0,"data":{"total_count":57,"list":[{"net_buy_amount_first":-2408088.0,"code":"600719.SH","change":10.029499999999999,"name":"大连热电","market_id":"17","stock_code":"600719","rank_type":0,"trade_date":"20261215"},{"net_buy_amount_first":-3518720.0,"code":"600719.SH","change":10.0649,"name":"大连热电","market_id":"17","stock_code":"600719","rank_type":1,"trade_date":"20261214"},{"net_buy_amount_first":-4211939.3,"code":"920489.BJ","change":10.963199999999999,"name":"佳先股份","market_id":"151","stock_code":"920489","rank_type":0,"trade_date":"20261203"},{"net_buy_amount_first":-2266431.33,"code":"688069.SH","change":20.0156,"name":"德林海","market_id":"17","stock_code":"688069","rank_type":0,"trade_date":"20261127"}]}}
    """#

    // MARK: URL 形状

    func testSearchURLEncodesKeyword() {
        let url = BranchSeatSource.searchURL(keyword: "拉萨 东方财富", limit: 8) ?? ""
        XCTAssertTrue(url.hasPrefix(DataSourceEndpoints.thsLhbDepartList))
        XCTAssertTrue(url.contains("type=depart"))
        XCTAssertTrue(url.contains("limit=8"))
        XCTAssertTrue(url.contains("keyword="))
        XCTAssertTrue(url.contains("%20") || url.contains("+"), "关键词必须做 URL 编码")
    }

    func testOperationURLFields() {
        let url = BranchSeatSource.fetchOperationsURL(id: "cid", page: 2, pageSize: 30) ?? ""
        XCTAssertTrue(url.contains("id=cid"))
        XCTAssertTrue(url.contains("type=1"))
        XCTAssertTrue(url.contains("sort_type=DESC"))
        XCTAssertTrue(url.contains("sort_field=0"))
        XCTAssertTrue(url.contains("page=2"))
        XCTAssertTrue(url.contains("page_size=30"))
    }

    // MARK: 搜索

    func testParseSearchRealResponse() {
        let hits = BranchSeatSource.parseSearch(searchSample)
        XCTAssertEqual(hits?.count, 2)
        XCTAssertEqual(hits?.first?.id, "c3604b6035319f09")
        XCTAssertEqual(hits?.first?.name, "东方财富证券股份有限公司拉萨北京中路营业部")
        XCTAssertEqual(hits?.first?.orgId, "T004121818")
    }

    func testParseSearchRejectsErrorAndSkipsIncomplete() {
        XCTAssertNil(BranchSeatSource.parseSearch(#"{"status_code":1,"status_msg":"err"}"#))
        let hits = BranchSeatSource.parseSearch(#"{"status_code":0,"data":[{"id":"x","name":"某营业部"},{"id":"","name":"缺 id"},{"id":"y","name":""}]}"#)
        XCTAssertEqual(hits?.count, 1)
        XCTAssertEqual(hits?.first?.orgId, "")
    }

    // MARK: 基本信息

    func testParseInfoRealResponse() {
        let info = BranchSeatSource.parseInfo(infoSample, requestedId: "c3604b6035319f09")
        XCTAssertEqual(info?.id, "c3604b6035319f09")
        XCTAssertEqual(info?.displayName, "东方财富证券股份有限公司拉萨北京中路营业部")
        XCTAssertEqual(info?.shortName, "东方财富证券拉萨北京中路第二证券营业部")
        XCTAssertEqual(info?.orgId, "T004121818")
        XCTAssertEqual(info?.tradeAmount ?? 0, 334139890.14, accuracy: 1e-2)
        XCTAssertNil(info?.netAmount, "源缺 net_amount → nil，不补 0")
        XCTAssertEqual(info?.deptCount, 55)
        XCTAssertNil(info?.stockName)
        XCTAssertNil(info?.stockBoards)
    }

    func testParseInfoRejectsIdentityMismatch() {
        XCTAssertNil(BranchSeatSource.parseInfo(infoSample, requestedId: "other-id"),
                     "返回 id 与 org_id 都对不上请求 id → 拒绝（避免串席位）")
        let byOrg = BranchSeatSource.parseInfo(infoSample, requestedId: "T004121818")
        XCTAssertEqual(byOrg?.id, "c3604b6035319f09", "按 org_id 也能匹配（插件同口径）")
    }

    func testParseInfoHandlesStockInfoAndZeroNet() {
        let json = #"{"status_code":0,"data":{"id":"abc","trade_amount":100,"net_amount":0,"dept_count":3,"sales_dept_info":{"full_name":"某营业部","name":"简称","org_id":"T1"},"stock_info":{"name":"大连热电","few_days_boards":"2"}}}"#
        let info = BranchSeatSource.parseInfo(json, requestedId: "abc")
        XCTAssertEqual(info?.netAmount, 0, "显式 0 保留（与缺省 nil 区分）")
        XCTAssertEqual(info?.stockName, "大连热电")
        XCTAssertEqual(info?.stockBoards, "2")
    }

    // MARK: 操作记录

    func testParseOperationsRealResponse() {
        let page = BranchSeatSource.parseOperations(opSample)
        XCTAssertEqual(page?.total, 57)
        XCTAssertEqual(page?.rows.count, 4)
        let first = page!.rows[0]
        XCTAssertEqual(first.code, "600719")
        XCTAssertEqual(first.name, "大连热电")
        XCTAssertEqual(first.tradeDate, "2026-12-15", "yyyymmdd → yyyy-MM-dd")
        XCTAssertEqual(first.changePct ?? 0, 10.0295, accuracy: 1e-4, "change 源已是百分数，不再 ×100")
        XCTAssertEqual(first.netBuy, -2408088.0, accuracy: 1e-3)
        XCTAssertEqual(page?.rows[2].code, "920489")
        XCTAssertEqual(page?.rows[2].tradeDate, "2026-12-03")
    }

    func testOperationsDedupeKeepsLargerAbsNetBuy() {
        let json = #"{"status_code":0,"data":{"total_count":2,"list":[{"net_buy_amount_first":100,"stock_code":"600000","name":"浦发银行","trade_date":"20261215"},{"net_buy_amount_first":-350,"stock_code":"600000","name":"浦发银行","trade_date":"20261215"},{"net_buy_amount_first":50,"stock_code":"600000","name":"浦发银行","trade_date":"20261214"}]}}"#
        let page = BranchSeatSource.parseOperations(json)
        XCTAssertEqual(page?.rows.count, 2, "同日同股去重；不同日保留")
        XCTAssertEqual(page?.rows[0].netBuy, -350, "保留绝对值更大的那条")
        XCTAssertEqual(page?.rows[1].tradeDate, "2026-12-14")
    }

    func testParseOperationsRejectsError() {
        XCTAssertNil(BranchSeatSource.parseOperations(#"{"status_code":1}"#))
        let empty = BranchSeatSource.parseOperations(#"{"status_code":0,"data":{"total_count":0,"list":[]}}"#)
        XCTAssertEqual(empty?.total, 0)
        XCTAssertTrue(empty?.rows.isEmpty ?? false)
    }
}