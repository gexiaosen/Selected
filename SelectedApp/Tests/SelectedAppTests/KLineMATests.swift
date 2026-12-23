import XCTest
@testable import Selected

@MainActor
final class KLineMATests: XCTestCase {

    private func makeDefaults() -> UserDefaults {
        let suite = "KLineMATests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    func testDefaultSelectionIsMarketStandardFourLines() {
        let defaults = makeDefaults()
        XCTAssertEqual(KLineMA.loadSelection(defaults: defaults),
                       [.ma5, .ma10, .ma20, .ma60])
    }

    func testExplicitEmptySelectionStaysEmpty() {
        let defaults = makeDefaults()
        defaults.set([Int](), forKey: KLineMA.defaultsKey)
        XCTAssertEqual(KLineMA.loadSelection(defaults: defaults), [])
    }

    func testNormalizeDedupesSortsAndIgnoresOldPeriods() {
        // 7 / 25 / 99 是旧版写死的非主流周期，加载旧偏好时不再出现
        XCTAssertEqual(KLineMA.normalize([99, 20, 7, 5, 20, 250, 25]),
                       [.ma5, .ma20, .ma250])
        XCTAssertEqual(KLineMA.normalize([]), [])
    }

    func testAllCasesAreCommonMarketPeriods() {
        XCTAssertEqual(KLineMA.allCases.map(\.rawValue), [5, 10, 20, 60, 120, 250])
        XCTAssertEqual(KLineMA.allCases.map(\.title),
                       ["MA5", "MA10", "MA20", "MA60", "MA120", "MA250"])
    }
}