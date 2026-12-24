import Foundation
import SelectedCore

/// 看板右卡：两市成交额分时（今日累计曲线 vs 昨日同时段累计曲线 + 盘中预计全天额）。
///
/// ⚠ 只展示、不落库、不进评分 / 大盘灯；与市场宽度同一姿势：独立 `Task.detached`，
///   不阻塞主线程，由看板 `.task` / 切日 / 手动刷新触发，盘中 60s 轮询补一轮。
extension Store {

    /// 按需补抓成交额分时；`force: true` 绕过当日缓存（手动刷新）。
    func loadBreadthTurnoverIfNeeded(force: Bool = false) {
        guard !previewMode else { return }
        let key = isDashboardToday ? today : viewDate
        // 与市场宽度同一纪律：收盘后定稿前抓到的分时曲线（末点可能是初值）不能锁死一天，
        // 15:05 之后且抓取时刻早于 15:40 → 允许补抓一次，拿到定稿后的全天成交额。
        let needsFinal = isDashboardToday && MarketCloseFinalize.needsFinalRefresh(
            fetchedAt: breadthTurnover?.fetchedAt, day: key)
        if !force, !needsFinal, breadthTurnoverAttemptKey == key { return }
        guard !breadthTurnoverFetching else { return }
        breadthTurnoverAttemptKey = key
        breadthTurnoverFetching = true
        Task.detached(priority: .utility) { [weak self] in
            let days = await BreadthTurnoverSource.fetch(ndays: 5)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.breadthTurnoverFetching = false
                guard let days, !days.isEmpty else {
                    self.breadthTurnoverAttemptKey = ""
                    return
                }
                let target = self.isDashboardToday ? self.today : self.viewDate
                // 目标日必须在近 5 日窗口内；更早的历史日不拿最近一天曲线冒充。
                let targetDay = days.first { $0.date == target }
                let prevDay: BreadthTurnoverDay? = {
                    guard let targetDay,
                          let idx = days.firstIndex(where: { $0.date == targetDay.date }),
                          idx > 0 else { return nil }
                    return days[idx - 1]
                }()
                let estimate: BreadthTurnoverEstimate? = {
                    guard self.isDashboardToday, let targetDay else { return nil }
                    return BreadthTurnoverSource.estimate(day: targetDay, prevDay: prevDay, now: Date())
                }()
                self.breadthTurnover = BreadthTurnoverBundle(
                    targetDate: target,
                    targetDay: targetDay,
                    prevDay: prevDay,
                    estimate: estimate,
                    isLive: self.isDashboardToday,
                    fetchedAt: Date())
            }
        }
    }
}

/// 成交额分时数据包（视图只读，跨线程传递）。
struct BreadthTurnoverBundle: Equatable, Sendable {
    /// 查看日 `yyyy-MM-dd`
    let targetDate: String
    /// 目标日累计成交额曲线；窗口内无该日 → nil（历史日空态）
    let targetDay: BreadthTurnoverDay?
    /// 前一交易日累计成交额曲线（对比线）；无 → nil
    let prevDay: BreadthTurnoverDay?
    /// 盘中预计全天额；历史日 / 开盘前 / 收盘后为 nil
    let estimate: BreadthTurnoverEstimate?
    /// 是否为今日实时视图
    let isLive: Bool
    /// 抓取时刻（北京时间）
    let fetchedAt: Date?
}
