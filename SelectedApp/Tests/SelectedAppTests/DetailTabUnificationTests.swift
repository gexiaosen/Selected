import XCTest
@testable import Selected

@MainActor
final class DetailTabUnificationTests: XCTestCase {

    func testAShareKeepsAnalysisTabs() {
        let sheet = StockDetailSheet(code: "600519", stockName: "贵州茅台")
        XCTAssertEqual(sheet.visibleDetailTabs,
                       [.quote, .plate, .fund, .lhb, .hot, .limit, .overview])
        XCTAssertFalse(sheet.isHKStockDetail)
        XCTAssertNil(sheet.hkOverviewSecid)
    }

    func testFundSplitsFundInfoAndHoldingsTabs() {
        let sheet = StockDetailSheet(code: "159338", stockName: "中证A500ETF")
        XCTAssertEqual(sheet.visibleDetailTabs, [.quote, .fundInfo, .constituents])
        XCTAssertFalse(sheet.isHKStockDetail)
        XCTAssertNil(sheet.hkOverviewSecid)
    }

    func testHKStockShowsQuoteAndOverviewOnly() {
        let sheet = StockDetailSheet(code: "00100", stockName: "MINIMAX-W")
        XCTAssertTrue(sheet.isHKStockDetail)
        XCTAssertEqual(sheet.visibleDetailTabs, [.quote, .overview])
        XCTAssertEqual(sheet.hkOverviewSecid, "116.00100")
    }

    func testHKOverviewSecidRequiresFiveDigitCode() {
        let aShare = StockDetailSheet(code: "600519", stockName: "贵州茅台")
        XCTAssertNil(aShare.hkOverviewSecid)
        let fund = StockDetailSheet(code: "159338", stockName: "中证A500ETF")
        XCTAssertNil(fund.hkOverviewSecid)
    }
}