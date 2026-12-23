import Foundation
import Observation
import SelectedCore

/// ETF 轮动（周频动量轮动 v1.0）的加载与手动触发。
///
/// ## 口径
/// 策略信号与回测都从主库 `rot_bars`（动态池 ETF 前复权日线）离线重算，页面不直接打网络；
/// 取数只发生在调度任务（交易日 15:12）或用户点「更新」（`EtfRotationJob.run(force: true)`）。
/// 回测较重（约 270 只 × ~2500 根），在后台 detach 算，结果按数据版本键缓存。
extension Store {

    /// 完整加载（ETF 轮动页进入 / 更新后调用：摘要 + 覆盖统计 + 最新收盘）。
    func loadEtfRotation() {
        loadEtfRotationSummary()
        loadEtfRotationDetails()
    }

    /// 轻量摘要（看板 / 全局 `refresh()` 用）：只读 `rot_signals` / `rot_meta` 小表，
    /// 不扫 32 万行的 `rot_bars`。`rotationLatest` / `rotationObservation` 供看板展示。
    func loadEtfRotationSummary() {
        EtfRotationStore.seedUniverseIfNeeded()
        rotationLatest = EtfRotationStore.latestWeeklySignal()
        rotationObservation = EtfRotationStore.latestSignal()
        rotationRecent = EtfRotationStore.recentWeeklySignals(limit: 10)
        rotationUniverse = EtfRotationStore.activeUniverse()
        rotationSignalCount = EtfRotationStore.signalCount()
        rotationLastRunAt = EtfRotationStore.meta("last_run_at")
        rotationFeeSummary = TradingFeeSettings.load().summaryText
    }

    /// 重量明细（只在 ETF 轮动页调用）：`coverage()` 与 `lastCloses()` 都会全扫
    /// `rot_bars`（实测 32.8 万行约 30ms + 20ms）；不得放进全局 `refresh()` 主线程路径。
    func loadEtfRotationDetails() {
        rotationCoverage = EtfRotationStore.coverage()
        rotationLastClose = EtfRotationStore.lastCloses()
        // 数据变了 → 作废回测缓存（视图 onChange 收到 key 变化后重新触发计算）
        let key = rotationDataKey()
        if rotationBacktestKey != key {
            rotationBacktestKey = ""
            rotationBacktest = nil
        }
    }

    /// 回测输入的数据版本键：覆盖（每只的根数/最后日期）+ 最新信号日期 + 信号条数
    func rotationDataKey() -> String {
        let cov = rotationCoverage.map { "\($0.symbol):\($0.count):\($0.last)" }
            .joined(separator: ",")
        let uni = rotationUniverse.map { "\($0.symbol):\($0.addedDate):\($0.removedDate ?? "")" }
            .joined(separator: ",")
        let fees = TradingFeeSettings.load().cacheKey
        return "\(cov)|\(uni)|\(fees)|\(rotationLatest?.date ?? "")|\(rotationObservation?.date ?? "")|\(rotationSignalCount)"
    }

    /// 按需在后台计算历史回测（已有同一版本的缓存则直接返回）
    func loadEtfRotationBacktestIfNeeded() {
        let key = rotationDataKey()
        guard rotationBacktest == nil || rotationBacktestKey != key else { return }
        guard !rotationBacktestLoading, !rotationCoverage.isEmpty else { return }
        rotationBacktestLoading = true
        Task.detached(priority: .utility) { [weak self, key] in
            let universe = EtfRotationStore.allUniverse()
            var symbols = Set(universe.map(\.symbol))
            symbols.formUnion(EtfRotationPool.all.map(\.symbol))
            let bars = EtfRotationStore.allBars(symbols: Array(symbols))
            let fees = TradingFeeSettings.load()
            let bt: EtfRotationBacktest?
            if universe.isEmpty {
                bt = EtfRotation.backtest(bars: bars, fees: fees)
            } else {
                bt = EtfRotation.backtest(bars: bars, universe: universe, fees: fees)
            }
            await MainActor.run {
                guard let self else { return }
                self.rotationBacktestLoading = false
                self.rotationBacktest = bt
                self.rotationBacktestKey = key
            }
        }
    }

    /// 更新 ETF 轮动数据与信号（手动「更新」按钮 / 首次进页自动拉一次）。
    ///
    /// 与调度任务同一份 `EtfRotationJob.run`，区别是手动路径跳过交易日闸门（`force: true`），
    /// 周末也能把最新已收盘日线补进来。
    /// - Parameter auto: 首次进页自动拉取（静默：不弹成功 toast、不触发全量 refresh）
    func refreshEtfRotation(auto: Bool = false) {
        if auto {
            guard Scheduler.shared.runningTaskId == nil else { return }
        } else {
            guard !blockedByScheduler("更新 ETF 轮动") else { return }
        }
        let key = "etfrot"
        guard !busy.contains(key) else { return }
        busy.insert(key)
        Task.detached(priority: auto ? .utility : .userInitiated) { [weak self] in
            do {
                let json = try await EtfRotationJob.run(force: true)
                let value = JSONValue(json)
                await MainActor.run {
                    guard let self else { return }
                    self.busy.remove(key)
                    let date = value["date"].string ?? ""
                    if auto {
                        self.loadEtfRotation()
                    } else {
                        // 手动「更新」只刷新日线与观察值；正式调仓单仍只认周收盘信号（少动）。
                        ToastCenter.shared.show("ETF 轮动数据已更新（最新 \(date)）")
                        self.refresh()
                        self.loadEtfRotationDetails()
                    }
                    self.loadEtfRotationBacktestIfNeeded()
                }
            } catch {
                let why = (error as? LocalizedError)?.errorDescription
                    ?? String(describing: error)
                await MainActor.run {
                    guard let self else { return }
                    self.busy.remove(key)
                    if !auto {
                        ToastCenter.shared.show("ETF 轮动更新失败：\(why)", style: .error)
                    }
                }
            }
        }
    }

    /// ETF 轮动 → 自选持仓（同一张 `watchlist` 表，自选「持仓」视图同步显示/更新）：
    /// · `upserts`：新建仓或调整股数（已持仓保留原成本价）
    /// · `clears`：清仓（移出持仓视图，自选列表保留）
    func applyRotationHoldings(upserts: [WatchStore.HoldingUpsert], clears: [String],
                               successMessage: String) {
        guard !upserts.isEmpty || !clears.isEmpty else {
            ToastCenter.shared.show("没有可同步的持仓变化", style: .info)
            return
        }
        runWatchWrite(native: {
            try WatchStore.shared.syncHoldings(upserts: upserts, clears: clears)
        }, successMessage: successMessage, key: "etfrot-holdings")
    }
}
