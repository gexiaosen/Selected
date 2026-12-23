import Foundation
import Observation
import SelectedCore

/// 全市场涨跌分布（展示型数据，只展示、不进评分 / 不进大盘灯 / 不落库）。
extension Store {

    /// 拉涨跌分布（按天缓存：同一天只尝试一次；失败下次手动刷新再试）。
    /// 与两融脚注同一姿势：独立 Task、不阻塞界面，由看板 `.task` / 手动刷新触发。
    func loadBreadthDistributionIfNeeded(force: Bool = false) {
        guard !previewMode else { return }
        let day = ChinaTime.day()
        if !force, breadthDistributionAttemptDay == day { return }
        guard !breadthDistributionFetching else { return }
        breadthDistributionAttemptDay = day
        breadthDistributionFetching = true
        Task.detached(priority: .utility) { [weak self] in
            let d = BreadthDistributionSource.fetch()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.breadthDistributionFetching = false
                if let d {
                    self.breadthDistribution = d
                } else {
                    self.breadthDistributionAttemptDay = ""
                }
            }
        }
    }
}