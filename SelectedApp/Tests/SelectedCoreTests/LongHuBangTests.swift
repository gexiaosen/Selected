import XCTest
@testable import SelectedCore

/// 龙虎榜（同花顺 dataapi）：列表 / 席位明细 / 历史上榜解析 + URL 形状。
final class LongHuBangTests: XCTestCase {

    /// 真实回包截 2 行（2026-12-18，count 保留原值 76）
    private let listSample = #"""
    {"status_code":0,"status_msg":"success","succeed":true,"data":{"count":76,"stock_count":72,"module":"all","page":1,"size":100,"items":[{"sell_value":80240310.3,"stock_name":"京基智农","change":-0.099753,"concept_list":[{"code":"885521","name":"粤港澳大湾区","market_id":"48"},{"code":"886095","name":"IP经济(谷子经济)","market_id":"48"},{"code":"885418","name":"文化传媒概念","market_id":"48"}],"market_id":"33","buy_value":53765342.5,"hot_rank":577,"tags":[],"range_days":1,"net_value":-26474967.8,"net_rate":-0.07693323,"limit_reason":null,"stock_code":"000048","org_net_value":-12046323,"hot_money_net_value":null},{"sell_value":24800491.89,"stock_name":"ST海王","change":-0.096774,"concept_list":[{"code":"886015","name":"创新药","market_id":"48"},{"code":"885879","name":"流感","market_id":"48"},{"code":"885539","name":"医疗器械概念","market_id":"48"}],"market_id":"33","buy_value":13568278,"hot_rank":420,"tags":[{"color":"orange","name":"3日","id":null,"type":"range"},{"color":"orange","name":"低位挖掘T","id":"YZ00076","type":"hot_money"},{"color":"green","name":"T王卖","id":"YZ00090","type":"hot_money"}],"range_days":3,"net_value":-11232213.89,"net_rate":-0.08328681,"limit_reason":null,"stock_code":"000078","org_net_value":null,"hot_money_net_value":-12168849}]}}
    """#

    /// 000078 于 2026-12-18 的详情（details.one 为空，three 一条）
    private let infoSample = #"""
    {"status_code":0,"data":{"stock_code":"000078","stock_name":"ST海王","concept_list":[{"code":"886015","name":"创新药","count":0,"market_id":"48"},{"code":"885879","name":"流感","count":0,"market_id":"48"}],"details":{"one":[],"three":[{"range_type":"3","reason":[{"id":"08","content":"连续三个交易日内,跌幅偏离值累计达20%的证券"}],"start_date":"2026-12-16","end_date":"2026-12-18","net_value":-11232213.89,"buy_value":13568278,"sell_value":24800491.89,"org_net_value":null,"org_buy_value":null,"org_sell_value":null,"org_buy_number":0,"org_sell_number":0,"hot_money_net_value":-12168849,"stock_net_rate":-0.08328681,"org_net_rate":null,"hot_money_net_rate":-0.09023196,"latest":0.84,"change":-0.096774,"limit_status":-1,"turnover_rate":0.009444,"amount":134861856.59,"current_amount":20862324,"market_value":2209021006.08,"buy_items":[{"id":"a463b5b968ec281c","org_id":"T000249665","name":"东莞证券股份有限公司四川分公司","short_name":"东莞证券四川分公司","buy_value":2062555.0,"sell_value":1976040.0,"net_value":86515.0,"rank_value":1,"hot_money":[{"id":"YZ00076","hid":null,"name":"低位挖掘","icon":null,"follow":null,"remark":null}],"depart_tag":null,"department_tag_summary":null,"follow":null,"remark":null},{"id":"9ef239188b9d9bcf","org_id":"Q11D4B419D","name":"国信证券股份有限公司浙江互联网分公司","short_name":"国信证券浙江互联网分公司","buy_value":1678959.0,"sell_value":909315.0,"net_value":769644.0,"rank_value":2,"hot_money":[],"depart_tag":null,"department_tag_summary":null,"follow":null,"remark":null}],"sell_items":[{"id":"1e8ae82acbcb677","org_id":"T000237784","name":"东方财富证券股份有限公司拉萨团结路第一证券营业部","short_name":"东方财富证券拉萨团结路第一证券营业部","buy_value":1132073.0,"sell_value":6217771.0,"net_value":-5085698.0,"rank_value":1,"hot_money":[{"id":"YZ00090","hid":null,"name":"T王","icon":null,"follow":null,"remark":null}],"depart_tag":null,"department_tag_summary":null,"follow":null,"remark":null}]}],"ten":[],"thirty":[]}}}
    """#

    private let historySample = #"""
    {"status_code":0,"data":[{"date":"2026-12-16","range_days":3,"buy_value":100.0,"sell_value":200.0,"type":"跌幅偏离值累计达20%"},{"date":"2026-12-18","range_days":3,"buy_value":13568278,"sell_value":24800491.89,"type":"跌幅偏离值累计达20%"}]}
    """#

    // MARK: 列表解析

    func testParseListRealResponse() {
        let (rows, count) = LhbSource.parseListPage(listSample, date: "2026-12-18")!
        XCTAssertEqual(count, 76, "data.count 保留原值（分页判据）")
        XCTAssertEqual(rows.count, 2)
        let a = rows[0]
        XCTAssertEqual(a.code, "000048")
        XCTAssertEqual(a.name, "京基智农")
        XCTAssertEqual(a.date, "2026-12-18", "列表体不带 date，按请求日盖章")
        XCTAssertEqual(a.changePct, -9.9753, accuracy: 1e-6, "change 为小数 → ×100")
        XCTAssertEqual(a.netValue, -26474967.8, accuracy: 1e-3)
        XCTAssertEqual(a.netRate ?? 0, -7.693323, accuracy: 1e-4)
        XCTAssertEqual(a.rangeDays, 1)
        XCTAssertEqual(a.orgNet ?? 0, -12046323, accuracy: 1e-3)
        XCTAssertNil(a.hotMoneyNet, "源为 null → nil，不补 0")
        XCTAssertEqual(a.concepts.count, 3)
        XCTAssertEqual(a.concepts.first, "粤港澳大湾区")
        XCTAssertEqual(a.hotRank, 577)
        XCTAssertTrue(a.tags.isEmpty, "空 tags 不应造标签")
        XCTAssertNil(a.limitReason)
    }

    func testParseListTagsOnlyKeepHotMoney() {
        let (rows, _) = LhbSource.parseListPage(listSample, date: "2026-12-18")!
        let b = rows[1]
        XCTAssertEqual(b.code, "000078")
        XCTAssertEqual(b.rangeDays, 3)
        XCTAssertEqual(b.tags, ["低位挖掘T", "T王卖"], "tags 只取 type=hot_money，range 标签剔除")
        XCTAssertEqual(b.tagText, "低位挖掘T · T王卖")
        XCTAssertEqual(b.hotMoneyNet ?? 0, -12168849, accuracy: 1e-3)
        XCTAssertEqual(b.changePct, -9.6774, accuracy: 1e-6)
    }

    func testParseListRejectsErrorPayload() {
        XCTAssertNil(LhbSource.parseListPage(#"{"status_code":1,"status_msg":"param error"}"#),
                     "status_code != 0 → nil（不当成空榜）")
        let (emptyRows, emptyCount) = LhbSource.parseListPage(#"{"status_code":0,"data":{"count":0,"items":[]}}"#)!
        XCTAssertEqual(emptyCount, 0)
        XCTAssertTrue(emptyRows.isEmpty, "count=0 才是真正的空榜")
    }

    // MARK: 席位明细

    func testParseInfoRealResponse() {
        let d = LhbSource.parseInfo(infoSample, code: "000078", date: "2026-12-18")
        XCTAssertNotNil(d)
        XCTAssertEqual(d?.name, "ST海王")
        XCTAssertEqual(d?.ranges.count, 1, "one 为空 → 只有 3 日档")
        let r = d!.ranges[0]
        XCTAssertEqual(r.rangeDays, 3)
        XCTAssertEqual(r.rangeTitle, "3 日")
        XCTAssertEqual(r.startDate, "2026-12-16")
        XCTAssertEqual(r.endDate, "2026-12-18")
        XCTAssertEqual(r.reasons.first, "连续三个交易日内,跌幅偏离值累计达20%的证券")
        XCTAssertEqual(r.netValue, -11232213.89, accuracy: 1e-2)
        XCTAssertEqual(r.netRate ?? 0, -8.328681, accuracy: 1e-4, "stock_net_rate 小数 → ×100")
        XCTAssertEqual(r.changePct ?? 0, -9.6774, accuracy: 1e-6)
        XCTAssertEqual(r.turnoverRate ?? 0, 0.9444, accuracy: 1e-4)
        XCTAssertEqual(r.amount ?? 0, 134861856.59, accuracy: 1e-2)
        XCTAssertEqual(r.hotMoneyNet ?? 0, -12168849, accuracy: 1e-3)
        XCTAssertNil(r.orgNet)
        XCTAssertEqual(r.buyItems.count, 2)
        XCTAssertEqual(r.buyItems[0].name, "东莞证券四川分公司", "优先取 short_name")
        XCTAssertEqual(r.buyItems[0].rank, 1)
        XCTAssertEqual(r.buyItems[0].buyValue, 2062555, accuracy: 1e-3)
        XCTAssertEqual(r.buyItems[0].netValue, 86515, accuracy: 1e-3)
        XCTAssertEqual(r.buyItems[0].hotMoney, ["低位挖掘"])
        XCTAssertEqual(r.buyItems[0].tagText, "低位挖掘")
        XCTAssertFalse(r.buyItems[0].isInstitution)
        XCTAssertEqual(r.sellItems.first?.hotMoney, ["T王"])
        XCTAssertEqual(r.sellItems.first?.netValue ?? 0, -5085698, accuracy: 1e-3)
    }

    func testInstitutionSeatDetected() {
        let seat = LhbSource.parseSeat(["name": "机构专用", "short_name": "", "buy_value": 100, "rank_value": 1])
        XCTAssertEqual(seat?.name, "机构专用")
        XCTAssertEqual(seat?.isInstitution, true)
        let seat2 = LhbSource.parseSeat(["name": "某券商营业部", "short_name": "某券商", "sell_value": 5, "rank_value": 2])
        XCTAssertEqual(seat2?.isInstitution, false)
    }

    func testParseInfoWithNoRangesReturnsNil() {
        XCTAssertNil(LhbSource.parseInfo(#"{"status_code":0,"data":{"stock_name":"空","details":{"one":[],"three":[]}}}"#,
                                         code: "000001", date: "2026-12-18"))
    }

    // MARK: 历史上榜

    func testParseHistoryDates() {
        let rows = LhbSource.parseHistoryDates(historySample)
        XCTAssertEqual(rows?.count, 2)
        XCTAssertEqual(rows?.last?.date, "2026-12-18", "最新一次上榜取 last（升序）")
        XCTAssertEqual(rows?.last?.rangeDays, 3)
    }

    // MARK: URL 形状

    func testListAndInfoURLShape() {
        let list = LhbSource.listURL(date: "2026-12-18", page: 2)!
        XCTAssertTrue(list.contains("date=2026-12-18"))
        XCTAssertTrue(list.contains("page=2"))
        XCTAssertTrue(list.contains("size=100"))
        XCTAssertTrue(list.contains("module=all"))
        let info = LhbSource.infoURL(code: "000078", date: "2026-12-18")!
        XCTAssertTrue(info.contains("code=000078"))
        XCTAssertTrue(info.contains("date=2026-12-18"))
    }
}