import XCTest
@testable import Selected
@testable import SelectedCore

final class SchedulerDispatchCoverageTests: XCTestCase {

    /// 调度注册表（`ScheduleCatalog.tasks`）里的**每个任务**都必须在
    /// `Scheduler.execute(_:)` 里有对应的 `if task.id == "…"` 分支。
    ///
    /// 漏一个的后果不是编译错误，而是每天到点必报：
    /// 「任务 <id> 没有原生实现（任务模板与执行分支不一致）」。
    /// 2.0.0 精简旧任务时曾把 `limitup`（涨停统计）分支误删，
    /// 而注册表里仍留着它 → 15:15 的涨停统计连续失败。本测试防回归。
    func testEveryCatalogTaskHasDispatchBranch() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // SelectedAppTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // SelectedApp
            .appendingPathComponent("Sources/SelectedApp/Scheduler+Execution.swift")
        let source = try String(contentsOf: url, encoding: .utf8)

        for id in ScheduleCatalog.ids {
            XCTAssertTrue(source.contains("task.id == \"\(id)\""),
                          "ScheduleCatalog 注册了任务 \(id)，但 Scheduler+Execution.swift 没有它的执行分支")
        }
    }
}

@MainActor
final class ScheduleTimesTests: XCTestCase {
    private func makeDefaults() -> (UserDefaults, String) {
        let suite = "ScheduleTimesTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    func testLegacyOverrideIsVisibleAndResetRestoresFactoryTime() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set([["key": "limitup", "label": "涨停统计", "hour": 15, "minute": 41]],
                     forKey: "scheduleTimes")
        let times = ScheduleTimes(defaults: defaults)
        XCTAssertEqual(times.clock("limitup"), "15:41")
        XCTAssertEqual(times.customEntries.map(\.key), ["limitup"])

        times.reset()
        let factory = ScheduleCatalog.task("limitup")
        XCTAssertEqual(times.clock("limitup"),
                       String(format: "%02d:%02d", factory?.hour ?? -1, factory?.minute ?? -1))
        XCTAssertTrue(times.customEntries.isEmpty)
    }

    func testUpdateUsesInjectedDefaults() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let times = ScheduleTimes(defaults: defaults)
        times.update(key: "etfrot", hour: 15, minute: 33)

        let reloaded = ScheduleTimes(defaults: defaults)
        XCTAssertEqual(reloaded.clock("etfrot"), "15:33")
        XCTAssertEqual(reloaded.customEntries.map(\.key), ["etfrot"])
    }
}