import SwiftUI
import SelectedCore

/// 股票热榜页：复用弹窗内容（股票热榜 / ETF 热榜），顶部统一日期 + 刷新。
struct HotRankView: View {
    @State private var refreshToken = 0
    @State private var loading = false

    var body: some View {
        VStack(spacing: 0) {
            PageActionBar {
                DateChip()
                RefreshButton(isBusy: loading) { refreshToken += 1 }
            }
            HotRankSheet(embedded: true, initialTab: .stock,
                         refreshToken: refreshToken) { loading = $0 }
        }
    }
}

/// T+0 ETF 页：复用 T+0 ETF 筛选器（分类 / 每指数仅留规模最大）。
struct TZeroEtfView: View {
    @State private var refreshToken = 0
    @State private var loading = false

    var body: some View {
        VStack(spacing: 0) {
            PageActionBar {
                DateChip()
                RefreshButton(isBusy: loading) { refreshToken += 1 }
            }
            HotRankSheet(embedded: true, initialTab: .t0,
                         refreshToken: refreshToken) { loading = $0 }
        }
    }
}

/// 涨跌停榜页：复用涨停 / 炸板 / 跌停三池 + 封板率，点名称弹详情并定位「涨停分析」页签。
struct LimitRankView: View {
    let store = Store.shared
    @State private var refreshToken = 0
    @State private var loading = false

    private var date: String { store.limitUpSummary?.date ?? store.viewDate }

    var body: some View {
        VStack(spacing: 0) {
            PageActionBar {
                DateChip()
                RefreshButton(isBusy: loading || store.busy.contains("boardheat")) {
                    store.loadBoardHeat()
                    refreshToken += 1
                }
            }
            LimitReviewSheet(date: date, embedded: true,
                             refreshToken: refreshToken) { loading = $0 }
                .id(date)
        }
        .task(id: store.viewDate) {
            store.loadBoardHeat()
        }
    }
}

/// 龙虎榜页：复用上榜榜单 / 营业部查询 / 席位明细，点个股详情定位「龙虎榜」页签。
/// 日期直接跟随右上角全局 DateChip；无榜单自动向前找最近一期。
struct LongHuView: View {
    let store = Store.shared
    @State private var refreshToken = 0
    @State private var loading = false

    var body: some View {
        VStack(spacing: 0) {
            PageActionBar {
                DateChip()
                RefreshButton(isBusy: loading) { refreshToken += 1 }
            }
            LongHuBangSheet(targetDate: store.viewDate, embedded: true,
                            refreshToken: refreshToken) { loading = $0 }
                .id(store.viewDate)
        }
    }
}
