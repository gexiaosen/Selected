import XCTest
@testable import SelectedCore

final class WatchRowEntityTests: XCTestCase {

    func testItemParsesAllFields() {
        let r = WatchItemRow(JSONValue([
            "code": "603031", "name": "安孚科技", "added_at": "2026-09-01 09:31:00",
            "group_id": 1, "is_holding": 1, "cost_price": 12.34, "shares": 1000,
        ]))
        XCTAssertEqual(r.code, "603031")
        XCTAssertEqual(r.name, "安孚科技")
        XCTAssertEqual(r.groupId, 1)
        XCTAssertEqual(r.isHoldingRaw, 1)
        XCTAssertTrue(r.isHolding)
        XCTAssertEqual(r.costPrice, 12.34)
        XCTAssertEqual(r.shares, 1000)
        XCTAssertTrue(try EntityTestSupport.roundTrip(r.json).dict.count == 7)
    }

    func testItemWithoutHoldingDegradesSafely() {
        let r = WatchItemRow(JSONValue(["code": "000001", "name": "", "group_id": 1]))
        XCTAssertEqual(r.costPrice, 0)
        XCTAssertEqual(r.shares, 0)
        XCTAssertFalse(r.isHolding)
        XCTAssertEqual(r.displayName, "000001")
        XCTAssertEqual(r.groupId, 1)
    }

    func testGroupParses() {
        let g = WatchGroupRow(JSONValue(["id": 2, "name": "核心持仓", "stock_count": 3, "holding_count": 1]))
        XCTAssertEqual(g.id, 2)
        XCTAssertEqual(g.name, "核心持仓")
        XCTAssertEqual(g.stockCount, 3)
    }

    func testEmptyRowFallsBackWithoutCrash() throws {
        try EntityTestSupport.assertLossless(WatchGroupRow(JSONValue([:])), JSONValue([:]), "group-empty")
        try EntityTestSupport.assertLossless(WatchItemRow(JSONValue([:])), JSONValue([:]), "item-empty")
        XCTAssertEqual(WatchItemRow(JSONValue([:])).groupId, 1)
    }
}
