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