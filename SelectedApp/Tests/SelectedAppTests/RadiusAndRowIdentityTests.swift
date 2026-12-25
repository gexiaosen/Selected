import XCTest
@testable import SelectedCore
@testable import Selected

@MainActor
final class RadiusAndRowIdentityTests: XCTestCase {
    func testConcentricRadiusUsesRealInsetAndNeverTurnsNegative() {
        XCTAssertEqual(Radius.concentric(outer: 22, inset: 10), 12)
        XCTAssertEqual(Radius.tile, 12)
        XCTAssertEqual(Radius.concentric(outer: 8, inset: 12), 0)
    }

    func testRankAndQuoteChangesDoNotChangeRowIdentity() {
        let first = HotStockItem(rank: 1, code: "600000", name: "浦发银行",
                                 hotValue: 100, changePct: 1.2, rankChange: 0,
                                 popularityTag: nil, conceptTags: [], analyseTitle: "")
        let updated = HotStockItem(rank: 8, code: "600000", name: "浦发银行",
                                   hotValue: 80, changePct: -0.4, rankChange: -7,
                                   popularityTag: nil, conceptTags: [], analyseTitle: "更新")
        XCTAssertEqual(first.id, updated.id)

        let seat = LhbSeat(rank: 1, name: "席位 A", fullName: "席位 A 全称",
                           buyValue: 100, sellValue: 0, netValue: 100,
                           hotMoney: [], isInstitution: false, seatID: "seat-a", orgID: "")
        let reordered = LhbSeat(rank: 5, name: "席位 A", fullName: "席位 A 全称",
                                buyValue: 60, sellValue: 10, netValue: 50,
                                hotMoney: [], isInstitution: false, seatID: "seat-a", orgID: "")
        XCTAssertEqual(seat.id, reordered.id)
    }
}
