import XCTest
@testable import SelectedCore

/// 热榜（同花顺股票 / ETF）+ T+0 ETF（东财 ETF 筛选器）：解析与分类过滤。
final class HotRankAndEtfTests: XCTestCase {

    private let hotStockSample = #"""
    {"status_code":0,"data":{"stock_list":[{"market":33,"code":"002467","rate":"814040.0","rise_and_fall":-9.9635,"name":"二六三","analyse":"1、据2026年12月21日公告，公司就网络安全及量子科技概念澄清称，未开展网络安全产品或网络安全服务业务，不存","hot_rank_chg":0,"topic":null,"tag":{"concept_tag":["云办公","Web3.0"],"popularity_tag":"持续上榜"},"order":1,"analyse_title":"未开展网络安全及量子科技业务+此前涨幅较大"}]}}
    """#

    private let hotETFSample = #"""
    {"status_code":0,"data":{"list":[{"market":"20","sdate":"20261222","code":"588170","rate":19915575.8,"rise_and_fall":-5.8677,"name":"科创半导体ETF华夏","stime":"14"},{"market":"20","sdate":"20261222","code":"588060","rate":16870758.5,"rise_and_fall":-4.2503,"name":"科创50ETF广发","stime":"14"}]}}
    """#

    private let selectorSample = #"""
    {"result":{"pages":1,"data":[{"ETF_TYPE_CODE":"006","DEAL_AMOUNT":262867945.0,"SECURITY_CODE":"513690","CHANGE_RATE_1W":2.08,"CHANGE_RATE_1M":2.36,"CHANGE_RATE_3M":0.36,"CHANGE_RATE_12M":3.77,"ETF_SCALE":2663201937.24,"SECURITY_NAME_ABBR":"港股红利ETF博时","DERIVE_INDEX_CODE":"HSSCHKY.HI","INDEXNAME":"恒生港股通红利指数","CHANGE_RATE":2.36,"PREMIUM_RATIO":-0.35},{"ETF_TYPE_CODE":"006","DEAL_AMOUNT":39902453.7,"SECURITY_CODE":"159569","CHANGE_RATE_1W":2.07,"CHANGE_RATE_1M":3.99,"CHANGE_RATE_3M":-1.22,"CHANGE_RATE_12M":3.68,"ETF_SCALE":402582559.4154,"SECURITY_NAME_ABBR":"港股红利低波ETF景顺","DERIVE_INDEX_CODE":"987016.SZ","INDEXNAME":"港股通红利低波","CHANGE_RATE":1.99,"PREMIUM_RATIO":-0.17}]},"success":true,"code":0}
    """#

    // MARK: 股票热榜

    func testParseHotStockRealResponse() {
        let rows = HotRankSource.parseStocks(hotStockSample)!
        XCTAssertEqual(rows.count, 1)
        let a = rows[0]
        XCTAssertEqual(a.rank, 1)
        XCTAssertEqual(a.code, "002467")
        XCTAssertEqual(a.name, "二六三")
        XCTAssertEqual(a.hotValue, 814040.0, accuracy: 1e-3, "rate 是字符串数字")
        XCTAssertEqual(a.changePct, -9.9635, accuracy: 1e-6, "rise_and_fall 已是百分数，不再 ×100")
        XCTAssertEqual(a.rankChange, 0)
        XCTAssertEqual(a.popularityTag, "持续上榜")
        XCTAssertEqual(a.conceptTags, ["云办公", "Web3.0"])
        XCTAssertEqual(a.analyseTitle, "未开展网络安全及量子科技业务+此前涨幅较大")
    }

    func testHotStockURLShape() {
        let url = HotRankSource.stocksURL(period: .hour)!
        XCTAssertTrue(url.contains("stock_type=a"))
        XCTAssertTrue(url.contains("type=hour"))
        XCTAssertTrue(url.contains("list_type=normal"))
        XCTAssertTrue(url.contains("limit=100"))
        XCTAssertTrue(HotRankSource.stocksURL(period: .day)!.contains("type=day"))
    }

    // MARK: ETF 热榜

    func testParseHotETFRealResponse() {
        let rows = HotRankSource.parseETFs(hotETFSample)!
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[0].rank, 1)
        XCTAssertEqual(rows[0].code, "588170")
        XCTAssertEqual(rows[0].name, "科创半导体ETF华夏")
        XCTAssertEqual(rows[0].hotValue, 19915575.8, accuracy: 1e-3)
        XCTAssertEqual(rows[0].changePct, -5.8677, accuracy: 1e-6)
        XCTAssertEqual(rows[0].market, "20")
        XCTAssertEqual(rows[1].rank, 2, "ETF 列表无 order 字段 → 按顺序编号")
        XCTAssertEqual(rows[1].code, "588060")
    }

    // MARK: T+0 ETF

    func testParseETFSelectorRealResponse() {
        let rows = T0EtfSource.parseSelector(selectorSample)!
        XCTAssertEqual(rows.count, 2)
        let a = rows[0]
        XCTAssertEqual(a.code, "513690")
        XCTAssertEqual(a.name, "港股红利ETF博时")
        XCTAssertEqual(a.changePct, 2.36, accuracy: 1e-6)
        XCTAssertEqual(a.premiumRatio, -0.35, accuracy: 1e-6, "PREMIUM_RATIO 已是百分数，不再 ×100")
        XCTAssertEqual(a.dealAmount, 262867945, accuracy: 1e-3)
        XCTAssertEqual(a.scale, 2663201937.24, accuracy: 1e-2)
        XCTAssertEqual(a.weekPct, 2.08, accuracy: 1e-6)
        XCTAssertEqual(a.monthPct, 2.36, accuracy: 1e-6)
        XCTAssertEqual(a.threeMonthPct, 0.36, accuracy: 1e-6)
        XCTAssertEqual(a.indexName, "恒生港股通红利指数")
        XCTAssertEqual(a.indexCode, "HSSCHKY.HI")
    }

    func testT0CategoryFilter() {
        let rows = T0EtfSource.parseSelector(selectorSample)!
        XCTAssertEqual(T0EtfSource.filter(rows, category: .all).count, 2, "全部 T+0 = 不过滤")
        let dividend = T0EtfSource.filter(rows, category: .hkDividend)
        XCTAssertEqual(dividend.map(\.code), ["513690", "159569"], "两只都在港股红利指数表内")
        XCTAssertTrue(T0EtfSource.filter(rows, category: .nasdaq).isEmpty)
        XCTAssertTrue(T0EtfSource.filter(rows, category: .gold).isEmpty)
        XCTAssertEqual(T0ETFCategory.allCases.count, 8)
        XCTAssertEqual(T0ETFCategory.gold.title, "黄金 ETF")
        XCTAssertTrue(T0ETFCategory.gold.indexCodes?.contains("SHAU.SGE") == true)
        XCTAssertNil(T0ETFCategory.all.indexCodes)
    }

    func testMaxScalePerIndexKeepsLargest() {
        let rows = T0EtfSource.parseSelector(selectorSample)!
        // 两只跟踪指数不同 → 都保留
        XCTAssertEqual(T0EtfSource.maxScalePerIndex(rows).map(\.code), ["513690", "159569"])
        // 构造同指数三只 → 只留规模最大的一只
        let same = [
            T0ETFItem(code: "A", name: "a", changePct: 0, premiumRatio: 0, dealAmount: 0, scale: 10,
                      weekPct: 0, monthPct: 0, threeMonthPct: 0, indexName: "x", indexCode: "IDX"),
            T0ETFItem(code: "B", name: "b", changePct: 0, premiumRatio: 0, dealAmount: 0, scale: 30,
                      weekPct: 0, monthPct: 0, threeMonthPct: 0, indexName: "x", indexCode: "IDX"),
            T0ETFItem(code: "C", name: "c", changePct: 0, premiumRatio: 0, dealAmount: 0, scale: 20,
                      weekPct: 0, monthPct: 0, threeMonthPct: 0, indexName: "y", indexCode: "IDY"),
        ]
        XCTAssertEqual(T0EtfSource.maxScalePerIndex(same).map(\.code), ["B", "C"])
    }

    func testSelectorURLShape() {
        let url = T0EtfSource.selectorURL()!
        XCTAssertTrue(url.contains("RPTA_APP_ETFSELECT"))
        XCTAssertTrue(url.contains("ps=530"))
        XCTAssertTrue(url.contains("IS_SUPPORT"))
    }
}