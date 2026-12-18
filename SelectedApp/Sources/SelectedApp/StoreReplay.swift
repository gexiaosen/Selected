import Foundation
import SwiftUI
import Observation
import SelectedCore

/// 回放 / 下载的**取消标志**。
///
/// **为什么必须是独立对象、不能用 Store 上的 `@Observable` 属性**：
/// 取消标志由**后台线程**轮询（`HistoryReplayJob.downloadBars` 的 `shouldStop` 在
/// `concurrentPerform` 的每个 worker 里被调用），而 `Store` 是 `@MainActor` ——
/// 从后台线程读它的属性是数据竞争（Swift 6 会直接拒绝编译）。
/// 所以用一个自持 `NSLock` 的 `@unchecked Sendable` 盒子
/// （与 `HistoryReplayMode.Box` / `DataSources.KLineCache` 同一手法）。
///
/// ⚠ `nonisolated`：`Selected` target **默认 MainActor 隔离**（`Package.swift` 的 `defaultIsolation`），
///   而本类的**全部意义就是给后台线程用** —— 不标 `nonisolated` 会被默认隔离成 MainActor，
///   `Task.detached` 里读它直接编译失败。
nonisolated final class ReplayCancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false

    var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return flag
    }

    func cancel() {
        lock.lock(); defer { lock.unlock() }
        flag = true
    }

    /// 开始新任务前复位。⚠ 不复位的话，上一次点过"取消"会让新任务**立刻自行中断**
    /// （表现为"点了开始但什么都没发生"）。
    func reset() {
        lock.lock(); defer { lock.unlock() }
        flag = false
    }
}

/// 进度中转：**后台线程 → 主 actor**。
///
/// **为什么需要它**：`HistoryReplayJob.downloadBars` 的 `onProgress` 是 `@Sendable`，
/// 而目标状态在 `@MainActor` 的 `Store` 上。直接在里面写
/// `Task { @MainActor [weak self] in … }` 会被 Swift 6 拒绝
/// （内层闭包重新捕获了外层那个 `weak var self`）。
/// 用一个自持锁的盒子把"目标是个 `@MainActor` 闭包"这件事写进类型里，两层都干净。
///
/// ⚠ `nonisolated`：同 `ReplayCancelFlag` —— 本类供**后台线程调用**（`onProgress` 是 `@Sendable`），
///   必须显式 `nonisolated` 才不被默认隔离成 MainActor。
///   ⚠ 内部那个 `Task { @MainActor in h(…) }` 是跨回主 actor 的**唯一**通道，别删。
nonisolated final class ReplayProgressRelay: @unchecked Sendable {
    private let lock = NSLock()
    private var handler: (@MainActor (Int, Int) -> Void)?

    func set(_ h: @escaping @MainActor (Int, Int) -> Void) {
        lock.lock(); defer { lock.unlock() }
        handler = h
    }

    func report(_ done: Int, _ total: Int) {
        lock.lock()
        let h = handler
        lock.unlock()
        guard let h else { return }
        Task { @MainActor in h(done, total) }
    }
}

// MARK: - 日K缓存下载

extension Store {
    /// 缓存概况是否正在读取（>0 = 有读取在飞）
    var replayCacheLoading: Bool { replayCacheLoadsInFlight > 0 }

    /// 刷新日K缓存概况（后台全表统计，避免阻塞主线程）
    func refreshReplayCache() {
        replayCacheLoadsInFlight += 1
        Task.detached(priority: .utility) {
            let stats = HistoryBarStore.stats()
            let covered = HistoryBarStore.coverage().count
            let days = HistoryBarStore.indexDays(symbol: HistoryBarDownloader.indexSymbols[0]).count
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.replayCache = stats
                self.replayCoveredCodes = covered
                self.replayIndexDayCount = days
                self.replayCacheLoadsInFlight -= 1
            }
        }
    }

    /// 取消正在跑的下载
    func cancelReplay() {
        replayCancel.cancel()
        ToastCenter.shared.show("已请求取消，正在收尾（已下载的部分会保留）", style: .info)
    }

    /// 清空日K缓存（后台删除，避免按住主线程）
    func clearReplayCache() {
        let key = "replayClear"
        guard !busy.contains(key) else { return }
        busy.insert(key)
        ToastCenter.shared.show("正在清空日K缓存…", style: .info)
        Task.detached(priority: .utility) {
            let failure: String?
            do {
                try HistoryBarStore.deleteAll()
                failure = nil
            } catch {
                failure = String(describing: error)
            }
            await MainActor.run {
                self.busy.remove(key)
                if let failure {
                    self.lastError = "清空缓存失败：\(failure)"
                    self.lastErrorKey = key
                    ToastCenter.shared.show("清空缓存失败", style: .error)
                } else {
                    self.refreshReplayCache()
                    self.replaySummary = nil
                    ToastCenter.shared.show("日K缓存已清空")
                }
            }
        }
    }

    /// 下载日K缓存（可取消、可续传）：先下指数再下全市场个股。
    func downloadReplayCache(beg: String, end: String) {
        let key = "replayDownload"
        guard !busy.contains(key) else { return }
        guard beg <= end else {
            lastError = "起始日（\(beg)）不能晚于结束日（\(end)）"
            lastErrorKey = key
            ToastCenter.shared.show("日期区间不合法", style: .warning)
            return
        }
        busy.insert(key)
        replayCancel.reset()
        replayDownloadDone = 0
        replayDownloadTotal = 0
        lastError = nil
        lastErrorKey = nil
        let cancel = replayCancel
        let relay = replayProgressRelay
        relay.set { [weak self] done, total in
            self?.replayDownloadDone = done
            self?.replayDownloadTotal = total
        }

        Task.detached(priority: .utility) { [weak self] in
            let idx = HistoryBarDownloader.downloadIndex(beg: beg, end: end)
            let codes = DataSources.fetchStockList().compactMap { $0["code"] as? String }
            let bars = HistoryBarDownloader.downloadBars(
                codes: codes, beg: beg, end: end,
                shouldStop: { cancel.isCancelled },
                onProgress: { done, total in relay.report(done, total) })
            let summary = "指数 \(idx.summary)\n个股 \(bars.summary)"
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.busy.remove(key)
                self.replayDownloadDone = 0
                self.replayDownloadTotal = 0
                self.refreshReplayCache()
                self.lastError = nil
                self.lastErrorKey = nil
                if bars.stopped {
                    ToastCenter.shared.show("下载已取消（可再次点击继续，已下载的不会重下）", style: .info)
                } else if bars.failed > 0 || bars.noData > 0 {
                    ToastCenter.shared.show("下载完成，但有 \(bars.failed) 只失败 / \(bars.noData) 只无数据（下次会重试）", style: .warning)
                } else {
                    ToastCenter.shared.show("日K缓存下载完成")
                }
                self.replaySummary = summary
            }
        }
    }
}
