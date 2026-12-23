import SwiftUI
import SelectedCore

// MARK: - 个股详情：分时历史切换与回放

/// 分时历史模式的状态机（视图控件在 +Strategy 的 chartCard 头部）。
///
/// ## 口径
/// · 历史分时来自腾讯 history/minute（MD5 签名），1 分钟累计量 / 累计额，与当日分时同槽位口径；
/// · 源只支持**较早的历史交易日**（当日 / 近日走实时 `fetchMinute`）；非交易日回包为空列表 →
///   自动按 ‹ › 方向继续翻，一个方向最多翻 16 个自然日；
/// · 历史模式下 `refreshTick` 只刷行情、**不覆盖 minute**（见 +Load）；
/// · 回放：把当日完整分时按 35ms / 点逐点写入 `minute`，图表折线从 09:30 起生长；停止即恢复全天。
extension StockDetailSheet {

    /// 分时图 Y 轴对称锚点与涨跌基准：历史模式用该日昨收（preClose），当日用实时行情昨收。
    var chartPreviousClose: Double? {
        if period == .fiveDay { return fiveDayPrevClose ?? quote?.previousClose }
        if historyDate != nil { return historyPrevClose ?? quote?.previousClose }
        return quote?.previousClose
    }

    // MARK: 重置 / 回今日

    /// 退出历史模式（不触发重载；切周期 / 关闭时调用）
    func resetHistoryMinute() {
        historyStepTask?.cancel()
        historyStepTask = nil
        stopHistoryReplay()
        historyDate = nil
        historyPrevClose = nil
        historyFullMinute = []
    }

    /// 回到当日实时分时：清历史状态并触发 `loadChart()` 重载实时分时
    func backToTodayMinute() {
        historyStepTask?.cancel()
        historyStepTask = nil
        stopHistoryReplay()
        historyDate = nil
        historyPrevClose = nil
        historyFullMinute = []
        chartLoading = true
        chartError = nil
        reloadToken += 1
    }

    // MARK: 前后翻交易日

    /// 翻页入口：先置加载态（骨架屏），再由任务去逐日找有数据的交易日。
    func beginHistoryStep(_ delta: Int) {
        guard period == .minute else { return }
        if delta > 0 && historyDate == nil { return }
        historyStepTask?.cancel()
        stopHistoryReplay()
        chartLoading = true
        chartError = nil
        historyStepTask = Task { @MainActor in
            await performHistoryStep(delta)
        }
    }

    /// 逐日探测：空列表 = 非交易日 / 无数据 → 继续按方向翻；
    /// 往后越过今天 → 回到当日实时；网络/解析失败 → 明确报错（不静默跳日）。
    @MainActor
    private func performHistoryStep(_ delta: Int) async {
        guard period == .minute else {
            chartLoading = false
            return
        }
        let today = ChinaTime.day()
        let fc = fullCode
        var cursor = historyDate ?? today
        for _ in 0..<16 {
            guard !Task.isCancelled else { return }
            guard let next = Store.shiftDate(cursor, by: delta) else { break }
            if delta > 0 && next >= today {
                historyDate = nil
                historyPrevClose = nil
                historyFullMinute = []
                historyStepTask = nil
                reloadToken += 1
                return
            }
            cursor = next
            let res = await KLineService.fetchHistoryMinute(fullCode: fc, date: cursor)
            guard !Task.isCancelled else { return }
            guard let res else {
                chartLoading = false
                chartError = "历史分时获取失败（\(fc) · \(cursor)）\n可能原因：网络受限或该日数据不可用"
                return
            }
            if !res.points.isEmpty {
                historyDate = cursor
                historyPrevClose = res.previousClose
                historyFullMinute = res.points
                minute = res.points
                kline = []
                chartMinuteFallback = false
                chartError = nil
                chartLoading = false
                return
            }
            // 回包合法但 minList 为空 = 非交易日 / 该日无行情 → 继续翻
        }
        chartLoading = false
        chartError = "没有找到可用的历史分时（\(fc)）\n可能原因：超出历史分时可查范围，或该方向连续多日无行情"
    }

    // MARK: 逐点回放

    func toggleHistoryReplay() {
        if historyReplayPlaying {
            stopHistoryReplay()
        } else {
            startHistoryReplay()
        }
    }

    /// 从 09:30 起逐点回放：`minute` 先清空，再按 35ms / 点追加；播完自动停在全天。
    func startHistoryReplay() {
        guard historyDate != nil, !historyFullMinute.isEmpty else { return }
        historyReplayTask?.cancel()
        minute = []
        historyReplayPlaying = true
        let full = historyFullMinute
        historyReplayTask = Task { @MainActor in
            for p in full {
                try? await Task.sleep(for: .milliseconds(35))
                guard !Task.isCancelled else { return }
                minute.append(p)
            }
            historyReplayPlaying = false
            historyReplayTask = nil
        }
    }

    /// 停止回放并恢复全天分时
    func stopHistoryReplay() {
        historyReplayTask?.cancel()
        historyReplayTask = nil
        historyReplayPlaying = false
        if historyDate != nil, !historyFullMinute.isEmpty {
            minute = historyFullMinute
        }
    }
}