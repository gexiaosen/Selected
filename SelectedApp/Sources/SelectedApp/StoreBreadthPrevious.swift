import Foundation
import SelectedCore

@MainActor
extension Store {

    /// 确保看板 / 涨跌分布页有「昨成交」可用（库内优先，缺失时异步走指数日 K 兜底，失败显示 —）。
    func loadPreviousBreadthIfNeeded(force: Bool = false) {
        guard let snap = marketBreadth, snap.totalAmount > 0, !snap.date.isEmpty else {
            marketBreadthPrevDate = nil
            marketBreadthPrevAmount = nil
            return
        }
        if let prev = MarketBreadthPrevious.stored(before: snap.date) {
            marketBreadthPrevDate = prev.date
            marketBreadthPrevAmount = prev.totalAmount
            return
        }
        let key = snap.date
        if !force, marketBreadthPrevAttemptKey == key { return }
        marketBreadthPrevAttemptKey = key
        marketBreadthPrevDate = nil
        marketBreadthPrevAmount = nil
        let date = snap.date
        Task.detached(priority: .utility) { [weak self] in
            let amt = MarketBreadthPrevious.fallbackAmount(before: date)
            await MainActor.run { [weak self] in
                guard let self else { return }
                guard self.marketBreadth?.date == date else { return }
                self.marketBreadthPrevAmount = amt
                self.marketBreadthPrevDate = amt == nil ? nil : "fallback"
            }
        }
    }
}

@MainActor
extension Store {

    /// 进入看板 / 涨跌分布页时补抓一次当日市场宽度：不依赖 `DashboardLiveMonitor` 的交易时段门控，
    /// 收盘后或刚启动也能立刻有快照；同一天只自动尝试一次，手动刷新传 `force: true`。
    func loadMarketBreadthIfNeeded(force: Bool = false) {
        guard !previewMode, isDashboardToday else { return }
        let day = today
        // 收盘后定稿前抓过的值（例如 15:00 刚过抓到 1.15 万亿）不能缓存一整天：
        // 再次进入看板 / 休眠唤醒后若仍早于定稿截止（15:40），允许绕过当日缓存补抓一次。
        let needsFinal = MarketCloseFinalize.needsFinalRefresh(
            fetchedAt: marketBreadth?.fetchedAt, day: day)
        if !force, !needsFinal, marketBreadthAttemptDay == day { return }
        guard !marketBreadthFetching else { return }
        marketBreadthAttemptDay = day
        marketBreadthFetching = true
        Task.detached(priority: .utility) { [weak self] in
            let snap: MarketBreadthSnapshot? = {
                guard let s = MarketBreadthSource.fetch(date: day) else { return nil }
                do { try MarketBreadthStore.save(s) }
                catch { NSLog("[ERROR] 市场宽度落库失败（%@）：%@", day, String(describing: error)) }
                return s
            }()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.marketBreadthFetching = false
                guard let snap else {
                    self.marketBreadthAttemptDay = ""
                    return
                }
                self.marketBreadthLive = snap
                if self.viewDate == snap.date {
                    self.marketBreadthStored = snap
                    self.loadPreviousBreadthIfNeeded(force: force)
                }
            }
        }
    }
}
