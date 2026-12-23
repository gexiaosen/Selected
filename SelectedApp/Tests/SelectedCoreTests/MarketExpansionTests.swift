import XCTest
@testable import SelectedCore

/// 爱盯盘行情扩展：资金流排行解析 / 概念板块接口 / 指数行情目录 / 东财稳定 host。
final class MarketExpansionTests: XCTestCase {

    // MARK: - 资金流排行解析

    func testFundFlowParseArray() {
        let text = """
        {"rc":0,"data":{"total":2,"diff":[
          {"f2":10.5,"f3":10.02,"f12":"000001","f14":"平安银行","f62":123456789.0,"f184":12.3,"f66":100.0,"f72":23.0,"f78":-50.0,"f84":-30.0},
          {"f2":"-","f3":-1.2,"f12":"600000","f14":"浦发银行","f62":"-","f184":"-","f66":null,"f72":"-4","f78":0,"f84":2}
        ]}}
        """
        let rows = FundFlowRankSource.parse(text)
        XCTAssertEqual(rows?.count, 2)
        XCTAssertEqual(rows?.first?.code, "000001")
        XCTAssertEqual(rows?.first?.mainNet, 123456789.0)
        XCTAssertEqual(rows?.first?.mainRatio, 12.3)
        XCTAssertEqual(rows?.first?.superLargeNet, 100.0)
        XCTAssertEqual(rows?.first?.largeNet, 23.0)
        XCTAssertEqual(rows?.first?.mediumNet, -50.0)
        XCTAssertEqual(rows?.first?.smallNet, -30.0)
        let second = rows?[1]
        XCTAssertEqual(second?.code, "600000")
        XCTAssertNil(second?.price)
        XCTAssertNil(second?.mainNet)
        XCTAssertNil(second?.mainRatio)
        XCTAssertNil(second?.superLargeNet)
        XCTAssertEqual(second?.largeNet, -4)
        XCTAssertEqual(second?.changePct, -1.2)
    }

    func testFundFlowParseDictionaryAndBadShape() {
        let dictText = """
        {"data":{"total":1,"diff":{"1":{"f12":"000002","f14":"万科A","f62":1.5}}}}
        """
        let rows = FundFlowRankSource.parse(dictText)
        XCTAssertEqual(rows?.map(\.code), ["000002"])
        XCTAssertEqual(rows?.first?.mainNet, 1.5)

        XCTAssertNil(FundFlowRankSource.parse("not json"))
        XCTAssertNil(FundFlowRankSource.parse("{\"data\":{}}"))
        let missingFields = FundFlowRankSource.parse("{\"data\":{\"diff\":[{\"f12\":\"000001\"}]}}")
        XCTAssertEqual(missingFields?.count, 0)
    }

    func testFundFlowURLUsesStableHostAndScope() {
        let stock = FundFlowRankSource.url(scope: .stock, ascending: false)
        XCTAssertTrue(stock.hasPrefix(DataSourceEndpoints.eastmoneyPush2Delay2 + "/api/qt/clist/get?"))
        XCTAssertTrue(stock.contains("fid=f62"))
        XCTAssertTrue(stock.contains("po=1"))
        XCTAssertTrue(stock.contains("pz=100"))
        let concept = FundFlowRankSource.url(scope: .concept, ascending: true)
        XCTAssertTrue(concept.contains("po=0"))
        XCTAssertTrue(concept.contains("fs=m:90+t:3"))
        let industry = FundFlowRankSource.url(scope: .industry)
        XCTAssertTrue(industry.contains("fs=m:90+t:2"))
    }

    // MARK: - 概念板块全量抓取参数

    func testBoardConceptURLAndConstants() {
        let url = BoardConceptSource.url(page: 3)
        XCTAssertTrue(url.hasPrefix(DataSourceEndpoints.eastmoneyPush2Delay2 + "/api/qt/clist/get?"))
        XCTAssertTrue(url.contains("pn=3"))
        XCTAssertTrue(url.contains("pz=100"))
        XCTAssertTrue(url.contains("fid=f12"))
        XCTAssertTrue(url.contains("fs=m:90+t:3"))
        XCTAssertGreaterThanOrEqual(BoardConceptSource.minBoards, 300)
        XCTAssertGreaterThanOrEqual(BoardConceptSource.maxPages * BoardConceptSource.pageSize,
                                    BoardConceptSource.minBoards)
    }

    func testBoardHeatSourceUsesStableHost() {
        XCTAssertTrue(BoardHeatSource.url(page: 1).hasPrefix(DataSourceEndpoints.eastmoneyPush2Delay2))
        XCTAssertTrue(MarketBreadthSource.quotesURL.hasPrefix(DataSourceEndpoints.eastmoneyPush2Delay2))
    }

    // MARK: - 指数行情目录

    func testIndexBoardCatalogGroupsAndUniqueAShare() {
        XCTAssertEqual(IndexBoardCatalog.groups.count, 6)
        XCTAssertEqual(IndexBoardCatalog.groups.map(\.group), IndexBoardGroup.allCases)
        for entry in IndexBoardCatalog.groups {
            XCTAssertFalse(entry.items.isEmpty, "分组 \(entry.group.rawValue) 为空")
        }
        let aSymbols = IndexBoardCatalog.aShareSymbols
        XCTAssertEqual(aSymbols.count, Set(aSymbols).count, "A 股指数代码有重复")
        XCTAssertTrue(aSymbols.contains("sh000001"))
        XCTAssertTrue(aSymbols.contains("bj899050"))
        let ids = IndexBoardCatalog.all.map(\.id)
        XCTAssertEqual(ids.count, Set(ids).count, "指数卡片 id 重复")
    }

    func testIndexBoardCatalogItemsResolve() {
        for item in IndexBoardCatalog.all {
            if case .global(let secid) = item.source {
                XCTAssertNotNil(item.globalInstrument, "全球目录缺少 \(secid)")
            } else {
                XCTAssertNotNil(item.marketIndex, "A 股指数缺少 \(item.name)")
            }
        }
    }
}
