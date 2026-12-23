import XCTest
@testable import Selected

/// 自选 / 持仓列持久化串的解析与顺序保留（纯逻辑，不依赖行情）。
/// 回归点：解析必须保留用户拖拽后的顺序，不能被 `allCases` 定义序覆盖；
/// 非法值丢弃；空串回退黄金默认列。
@MainActor
final class WatchColumnSettingsTests: XCTestCase {

    func testWatchParsePreservesUserOrder() {
        let cols = WatchColumn.parse(raw: "turnover,changePct,volumeRatio")
        XCTAssertEqual(cols.map(\.rawValue), ["turnover", "changePct", "volumeRatio"])
    }

    func testWatchParseDropsInvalidTokens() {
        let cols = WatchColumn.parse(raw: "changePct,__bad__,volume")
        XCTAssertEqual(cols.map(\.rawValue), ["changePct", "volume"])
    }

    func testWatchParseEmptyFallsBackToDefaults() {
        XCTAssertEqual(WatchColumn.parse(raw: ""), WatchColumn.defaultColumns)
        XCTAssertEqual(WatchColumn.parse(raw: ",,,"), WatchColumn.defaultColumns)
    }

    func testWatchEncodeParseRoundTrip() {
        let ordered: [WatchColumn] = [.change, .turnoverRate, .amplitude]
        let raw = WatchColumn.encode(ordered)
        XCTAssertEqual(WatchColumn.parse(raw: raw), ordered)
    }

    func testHoldingParsePreservesUserOrder() {
        let cols = HoldingColumn.parse(raw: "pnlPct,marketValue,costPrice")
        XCTAssertEqual(cols.map(\.rawValue), ["pnlPct", "marketValue", "costPrice"])
    }

    func testHoldingParseDropsInvalidAndFallsBack() {
        XCTAssertEqual(HoldingColumn.parse(raw: "shares,__nope__"), [.shares])
        XCTAssertEqual(HoldingColumn.parse(raw: ""), HoldingColumn.defaultColumns)
    }
}
