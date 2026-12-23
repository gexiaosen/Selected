import Foundation
import Observation
import SelectedCore

/// 两融余额（展示型数据，只展示、不进评分 / 不进大盘灯）。
extension Store {

    /// 拉取两融余额（按天缓存：同一天只尝试一次；失败下次手动刷新再试）。
    ///
    /// 两融数据 T+1 披露，源给的是最近若干交易日降序。
    /// 放在独立 Task 里，不阻塞界面；由看板 `.task` / 手动刷新触发。
    func loadMarginTradingIfNeeded(force: Bool = false) {
        guard !previewMode else { return }
        let day = ChinaTime.day()
        if !force, marginTradingAttemptDay == day { return }
        guard !marginTradingFetching else { return }
        marginTradingAttemptDay = day
        marginTradingFetching = true
        Task.detached(priority: .utility) { [weak self] in
            let rows = MarginTradingSource.fetchRecent(pageSize: 3)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.marginTradingFetching = false
                if let rows, !rows.isEmpty {
                    self.marginTradingRows = rows
                } else {
                    // 失败：当天不再自动重试，手动刷新会 force 重试
                    self.marginTradingAttemptDay = ""
                }
            }
        }
    }
}