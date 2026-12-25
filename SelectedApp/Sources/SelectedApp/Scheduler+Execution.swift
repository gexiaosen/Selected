import Foundation
import os
import SelectedCore

// MARK: - 任务执行分派

extension Scheduler {

    /// 执行任务：全部原生；失败走既有重试逻辑。
    func execute(_ task: Task) {
        runningTaskId = task.id
        lastError = nil

        // 所有分支共用取消盒：stop() 直接置位。
        let box = CancellationBox()
        inFlightCancelBox = box
        let shouldStop: @Sendable () -> Bool = { box.isCancelled }

        // 收盘后板块热度
        //
        // ⚠ 同样**独立任务**（理由见 `BoardHeatJob` 类注释）：收盘后时点数据，与其它任务互不影响。
        if task.id == "boardheat" {
            runningTask = Swift.Task.detached(priority: .userInitiated) { [weak self] in
                let outcome: ([String: Any]?, String?) = {
                    do { return (try BoardHeatJob.run(shouldStop: shouldStop), nil) }
                    catch { return (nil, (error as? LocalizedError)?.errorDescription
                                    ?? String(describing: error)) }
                }()
                await MainActor.run {
                    guard let json = outcome.0 else {
                        self?.finish(task: task, ok: false, json: nil,
                                     errorMessage: "板块热度失败：\(outcome.1 ?? "未知")")
                        return
                    }
                    self?.finish(task: task, ok: true, json: JSONValue(json), errorMessage: nil)
                }
            }
            return
        }

        // 周频 ETF 动量轮动（拉 40 只 ETF 前复权日线 → 算信号 → 落库）
        if task.id == "etfrot" {
            runningTask = Swift.Task.detached(priority: .userInitiated) { [weak self] in
                do {
                    let json = try await EtfRotationJob.run(shouldStop: shouldStop)
                    let value = JSONValue(json)
                    await MainActor.run {
                        self?.finish(task: task, ok: true, json: value, errorMessage: nil)
                    }
                } catch {
                    let why = (error as? LocalizedError)?.errorDescription
                        ?? String(describing: error)
                    await MainActor.run {
                        self?.finish(task: task, ok: false, json: nil,
                                     errorMessage: "ETF 轮动失败：\(why)")
                    }
                }
            }
            return
        }

        // 收盘后涨停统计
        //
        // ⚠ 同样**独立任务**（理由见 `LimitUpPoolJob` 类注释）：收盘后时点数据，与其它任务互不影响。
        //
        // ⚠ **顺手算昨日涨停表现（情绪）**，不另设调度项 ——
        //   输入是「昨日涨停池 + 今日收盘行情」，与本任务同时点、同数据面。
        //   `runQuietly` 任何失败只留痕（`data_source_logs`），**不影响本任务的状态与通知**：
        //   情绪是展示型增量，它挂了不该把"涨停统计"带成红色。
        if task.id == "limitup" {
            runningTask = Swift.Task.detached(priority: .userInitiated) { [weak self] in
                let outcome: ([String: Any]?, String?) = {
                    do {
                        var json = try LimitUpPoolJob.run(shouldStop: shouldStop)
                        // ⚠ 情绪只在**今天**的池子今天落库时才算：回看补漏（`backfilled`）时
                        //   池子是历史日 D 的，而行情取到的是**今天**的 —— 两者一配就是日期错位
                        //   且不报错。补漏日直接跳过。
                        if json["status"] as? String == "ok",
                           json["backfilled"] as? Bool != true,
                           let day = json["date"] as? String {
                            let (sent, _) = ZtSentimentJob.runQuietly(today: day)
                            if let s = sent {
                                json["zt_sentiment"] = [
                                    "sample": s.sample, "missing": s.missing,
                                    "avg_pct": s.avgPct, "median_pct": s.medianPct,
                                    "promoted": s.promoted, "loss_count": s.lossCount,
                                ]
                            }
                        }
                        return (json, nil)
                    } catch { return (nil, (error as? LocalizedError)?.errorDescription
                                    ?? String(describing: error)) }
                }()
                await MainActor.run {
                    guard let json = outcome.0 else {
                        self?.finish(task: task, ok: false, json: nil,
                                     errorMessage: "涨停统计失败：\(outcome.1 ?? "未知")")
                        return
                    }
                    self?.finish(task: task, ok: true, json: JSONValue(json), errorMessage: nil)
                }
            }
            return
        }

        // 收盘后指标快照
        //
        // ⚠ 同样**独立任务**（理由见 `IndicatorSnapshotJob` 类注释）：收盘后派生数据，
        //   失败与其它任务互不影响。历史库滞后类失败的文案**指向"设置 › 数据 › 历史日K缓存"**
        //   （需要用户动作，自动重试补不出来 —— 见该 Job 的 Failure 注释）。
        if task.id == "indsnap" {
            runningTask = Swift.Task.detached(priority: .userInitiated) { [weak self] in
                let outcome: ([String: Any]?, String?) = {
                    do { return (try IndicatorSnapshotJob.run(shouldStop: shouldStop), nil) }
                    catch { return (nil, (error as? LocalizedError)?.errorDescription
                                    ?? String(describing: error)) }
                }()
                await MainActor.run {
                    guard let json = outcome.0 else {
                        self?.finish(task: task, ok: false, json: nil,
                                     errorMessage: "指标快照失败：\(outcome.1 ?? "未知")")
                        return
                    }
                    self?.finish(task: task, ok: true, json: JSONValue(json), errorMessage: nil)
                }
            }
            return
        }


        // 任务模板与上面的分支必须一一对应：漏一个就显式失败
        finish(task: task, ok: false, json: nil,
               errorMessage: "任务 \(task.id) 没有原生实现（任务模板与执行分支不一致）")
    }
}

// MARK: - 取消状态传递盒

/// 承载"是否已被取消"，供 `ScanRunner` 的同步代码读取。
///
/// ## 为什么需要它
/// `Scheduler.stop()` 会 `runningTask?.cancel()`，但 `ScanRunner.runRound` 是
/// **全同步函数**（在 `Task.detached` 里跑到底），**它内部没有 Task 上下文** ⇒
/// `Task.isCancelled` 恒为 false ⇒ "一并取消在飞任务"实际不会发生。
/// 也不能在 detached 闭包里直接取 Task 句柄读实例属性（类型参数无法推断、Unsafe 语义多余）
/// ⇒ 改为：`stop()` 置位这个盒子，Core 每批请求前读它。语义等价、可测、跨线程安全。
///
/// ## 线程安全
/// `flag` 被写一次（`stop()`）、被读多次（Core 每批）。
/// 用 `OSAllocatedUnfairLock`（macOS 13+；本仓最低 macOS 26，无需降级路径）。
/// 读路径极短、锁内不做任何 IO。
/// ⚠ 标 `nonisolated`（Swift 6）：嵌套类型默认继承外层 `@MainActor` 隔离，
///   而它恰好要在 `Task.detached`（非隔离）里被 Core 每批读取 ⇒ 不标会编译报错。
///   本类型全部状态都由 `OSAllocatedUnfairLock` 保护、本身线程安全 ⇒ 显式声明它**不参与** actor 隔离。
nonisolated final class CancellationBox: @unchecked Sendable {
    private let flag = OSAllocatedUnfairLock(initialState: false)
    /// 由 `stop()` 置位；Core 每批请求前读一次。
    func cancel() { flag.withLock { $0 = true } }
    var isCancelled: Bool { flag.withLock { $0 } }
}
