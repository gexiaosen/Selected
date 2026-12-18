import XCTest
@testable import SelectedCore

final class ScheduleCatalogTests: XCTestCase {

    func testIdsAreUnique() {
        let ids = ScheduleCatalog.ids
        XCTAssertEqual(Set(ids).count, ids.count)
    }

    func testLabelsAreNonEmpty() {
        for t in ScheduleCatalog.tasks {
            XCTAssertFalse(t.label.isEmpty)
        }
    }

    func testDeclaredInAscendingTimeOrder() {
        let mins = ScheduleCatalog.tasks.map(\.minuteOfDay)
        XCTAssertEqual(mins, mins.sorted())
    }

    func testNotifyTitlesFollowTheSingleDerivation() {
        let expected: [String: String] = [
            "boardheat": "板块热度已入库",
            "etfrot": "ETF 轮动已入库",
            "limitup": "涨停统计已入库",
            "indsnap": "指标快照已入库",
        ]
        for (id, title) in expected {
            XCTAssertEqual(ScheduleCatalog.task(id)?.notifyTitle, title)
        }
        XCTAssertEqual(Set(ScheduleCatalog.ids), Set(expected.keys))
    }

    func testDefaultTimes() {
        let got = Dictionary(uniqueKeysWithValues: ScheduleCatalog.tasks.map { ($0.id, $0.minuteOfDay) })
        XCTAssertEqual(got, [
            "boardheat": 910,
            "etfrot": 912,
            "limitup": 915,
            "indsnap": 925,
        ])
    }

    func testDisplayOrderCoversEveryTaskExactlyOnce() {
        XCTAssertEqual(Set(ScheduleCatalog.displayOrder), Set(ScheduleCatalog.ids))
        XCTAssertEqual(ScheduleCatalog.displayOrder.count, ScheduleCatalog.ids.count)
    }

    func testDisplayOrderIsChronological() {
        let mins = ScheduleCatalog.tasksInDisplayOrder.map(\.minuteOfDay)
        XCTAssertEqual(mins, mins.sorted())
    }
}
