import SwiftUI
import SelectedCore

// MARK: - P1 看板

struct DashboardView: View {
    let store = Store.shared

    /// 显式把当前外观传进 hero（`ViewThatFits`）与信号分类卡 —— 两张卡都靠 `.primary/.secondary` 铺文字。
    /// ⚠ 实测：深色冷启动下，`ViewThatFits` 选中的子树会按**系统外观**解析
    ///   `.primary / .secondary`（整张 hero 卡黑字压在 #1E1E1E 上，价格不可读），
    ///   而页面其余文字正常。这里把父视图拿到的 colorScheme 强制注入子树兜底；
    ///   根因在 macOS 26 + ViewThatFits + NSApp.appearance 的解析链，别删这条。
    @Environment(\.colorScheme) var colorScheme

    /// 指数历史分时弹窗目标（点大盘 Hero 的指数格打开）
    @State var indexIntradayTarget: MarketIndex?
    /// 进入看板/切日补数期间不触发报价脉冲；刷新落定后，才接受后续真实行情变化。
    @State var quotePulseArmed = false

    var body: some View {
        VStack(spacing: 0) {
            PageActionBar {
                // 龙虎榜 / 热榜已收为左侧独立页面，顶栏不再放入口按钮。
                DateChip()
                RefreshButton { refreshDashboard() }
            }
            // ⚠ 用共享组件 `FitScrollView`：`ScrollView{VStack}` 内容不足一屏时底部露白，
            //   且滚动容器内的 `.frame(maxHeight:.infinity)` 无法让卡片拉伸。
            //   FitScrollView 的行为：自然高度 ≤ 视口 → **等高铺满**（卡片按 maxHeight
            //   拉满到底部，无留白）；自然高度 > 视口 → 真实滚动，不裁切。
            FitScrollView {
                naturalColumn
                    .padding(16)
            }
        }
        // 每次进入看板：默认落到当天；补自选/持仓数据；拉四指数与 3 日趋势；
        // 盘中情绪/板块/指数交给常驻 `DashboardLiveMonitor`（切页不取消）
        .task {
            quotePulseArmed = false
            store.applyDashboardDefaultDate()
            store.prepareDashboard()
            store.forceRefreshLiveIndex()
            store.loadLive3dTrendIfNeeded()
            store.loadMarginTradingIfNeeded()
            store.loadBreadthDistributionIfNeeded()
            store.loadMarketBreadthIfNeeded()
            store.loadBreadthTurnoverIfNeeded()
        }
        // 进入看板/切日会先补一轮快照：这一轮只建立价格基线，不闪红绿底。
        // liveIndexFetching 完成与报价写在同一 MainActor 事务里；这里等它落定后再武装，
        // 后续的常驻盘中轮询和手动刷新仍有完整报价脉冲。
        .task(id: store.liveIndexFetching) {
            if !store.liveIndexFetching && store.isDashboardToday {
                quotePulseArmed = true
            }
        }
        .task(id: store.marketBreadth?.date ?? "") {
            store.loadPreviousBreadthIfNeeded()
        }
        // 设置里改了指数的选择/顺序 → 今天补拉实时，历史日作废缓存并按新列表回填
        .onChange(of: DashboardPrefs.shared.displayedSymbols) { _, _ in
            quotePulseArmed = false
            if store.isDashboardToday {
                store.forceRefreshLiveIndex()
            } else {
                store.invalidateHistoricalIndices()
                store.loadHistoricalIndicesIfNeeded()
            }
        }
        // 切日：回到今天拉实时；历史日按该日收盘回填四指数
        .onChange(of: store.viewDate) { _, _ in
            quotePulseArmed = false
            if store.isDashboardToday {
                store.forceRefreshLiveIndex()
                DashboardLiveMonitor.shared.kick()
            } else {
                store.loadHistoricalIndicesIfNeeded()
            }
            store.loadBreadthTurnoverIfNeeded()
        }
        // 涨跌停榜 / 龙虎榜 / 股票热榜 已收为左侧独立页面，看板顶栏与卡片入口直接切页。
        // 大盘指数历史分时与回放（最近 5 个交易日；只展示、不落库）
        .sheet(item: $indexIntradayTarget) { item in
            IndexIntradaySheet(index: item,
                               initialDate: store.isDashboardToday ? nil : store.viewDate)
                .id(item.symbol + "|" + (store.isDashboardToday ? "today" : store.viewDate))
                .toastOverlay()
        }
    }

    // MARK: 内容柱（自然布局，由 FitScrollContentLayout 单份测量并放置）
    // ⚠ `maxHeight: .infinity` 的「拉伸」依赖 Layout 放置时发放有界高度提案；
    //   自然高度查询使用 nil 高度，卡片回落内容尺寸，不参与第二份视图树测量。
    private var naturalColumn: some View {
        VStack(spacing: 14) {
            marketHero
            // 持仓当日盈亏：盘中最高频的"我怎么样"，紧跟大盘 Hero
            holdingsCard
            // 市场宽度：左右等宽等高两张卡 —— 左：涨跌分布 / 摘要 / 涨跌停；右：两市成交额分时
            // 用自定义 EqualHeightRow 无条件等高（ScrollView 内高度提案无界时 frame(maxHeight:.infinity) 不会拉齐）
            EqualHeightRow(spacing: 14) {
                breadthLeftCard
                BreadthTurnoverCard()
            }
            if isEmptyDashboard {
                // 所有来源都无数据（无扫描、无持仓、无实时情绪/板块）→ 合并成一张可操作引导卡
                dashboardEmptyCard
                    .frame(maxHeight: .infinity, alignment: .top)
            } else {
                // 昨涨停表现（盘中 60s）+ 领涨板块（盘中 60s）
                // ⚠ **只展示、不进评分/大盘灯**（与基本面/资金流同一姿势）。
                // 2026-11-05 与下面那行换位：这两张开盘就有数据，放中间会让
                // 「还没扫所以空着」的信号分类/今日结论卡在页面正中，看着像坏了。
                HStack(alignment: .top, spacing: 14) {
                    ztSentimentCard
                        .frame(maxHeight: hasSentimentContent ? .infinity : nil, alignment: .top)
                    topBoardsCard
                        .frame(maxHeight: hasSentimentContent ? .infinity : nil, alignment: .top)
                }
                // 下方指标行：ETF 轮动目标 + 涨停梯队（标题都不带副标题，左右对齐）
                HStack(alignment: .top, spacing: 14) {
                    etfRotationCard
                    limitUpBreadthCard
                }
            }
        }
    }

    private func refreshDashboard() {
        store.refresh()
        // 手动刷新时强制重拉实时行情（绕过当日缓存）
        store.forceRefreshLiveIndex()
        store.loadLive3dTrendIfNeeded(force: true)
        // 盘中情绪/板块也立刻补一轮，不必等下一个 60s
        DashboardLiveMonitor.shared.kick()
        AlertMonitor.shared.kick()
        // 历史日手动刷新：重试四指数日K回填
        store.loadHistoricalIndicesIfNeeded(force: true)
        // 两融余额（展示型脚注）：手动刷新强制重试
        store.loadMarginTradingIfNeeded(force: true)
        store.loadBreadthDistributionIfNeeded(force: true)
        store.loadMarketBreadthIfNeeded(force: true)
        store.loadBreadthTurnoverIfNeeded(force: true)
    }

    /// 昨涨停/领涨板块行是否有内容（决定是否让两卡等高拉伸）。
    private var hasSentimentContent: Bool {
        (store.ztSentimentLive?.result.sample ?? 0) > 0
            || (store.ztSentimentToday?.sample ?? 0) > 0
            || !store.liveTopBoards.isEmpty
            || !store.boardHeatRows.isEmpty
    }

    /// 首页所有来源都无数据（今日尚未扫描 / 历史日无记录 / 无持仓 / 无实时情绪与板块）。
    ///
    /// ⚠ 必须把持仓与盘中快照算进来：10:00 尚未扫描但已有持仓/情绪/板块时，
    ///   不能再落"整页空看板"的合并空态。
    private var isEmptyDashboard: Bool {
        let hasHoldings = store.watchItems.contains(where: \.isHolding)
        let hasZt = (store.ztSentimentLive?.result.sample ?? 0) > 0
            || (store.ztSentimentToday?.sample ?? 0) > 0
        let hasBoards = !store.liveTopBoards.isEmpty || !store.boardHeatRows.isEmpty
        let hasRotation = store.rotationLatest != nil || store.rotationObservation != nil
        let hasLimitUp = store.limitUpSummary != nil
        let hasBreadth = store.marketBreadth != nil
        return !hasHoldings && !hasZt && !hasBoards && !hasRotation && !hasLimitUp && !hasBreadth
    }

    private var dashboardEmptyCard: some View {
        let viewingPast = store.viewDate != store.today
        return Card(viewingPast ? "该日暂无数据" : "暂无市场数据") {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: viewingPast ? "calendar.badge.exclamationmark" : "chart.line.uptrend.xyaxis")
                    .font(AppFont.glyph(24))
                    .foregroundStyle(viewingPast ? Sem.warn : Sem.info)
                VStack(alignment: .leading, spacing: 8) {
                    Text(viewingPast
                         ? "该日没有持仓盈亏、涨停情绪或板块数据，可切换日期或回到当日。"
                         : "盘中会显示指数行情、持仓盈亏、昨涨停表现与领涨板块。")
                        .font(.callout).foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        if viewingPast {
                            Button("回到当日") { store.backToDashboardToday() }
                                .btnSecondary()
                        } else {
                            Button("刷新数据") { refreshDashboard() }
                                .btnSecondary()
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    /// 「今天几号 星期几」—— **北京时间**口径。
    ///
    /// ⚠ 原先这里是 `Text(Date.now, format: .dateTime.month().day().weekday(.wide))`
    ///   （2026-10-16 审查 B5-13）：`Date.now` + `.dateTime` 走的是**设备时区与设备日历**，
    ///   而同一个 VStack 的兄弟分支用的是 `store.viewDate`（`ChinaTime` 钉死 Asia/Shanghai），
    ///   全 App 其余日期也一律 `ChinaTime`。于是设备不在东八区时，
    ///   这块作为"今天"锚点的看板卡会显示**前一天/错误星期**（且星期名还跟随设备语言，
    ///   与"中文为唯一界面语言"的既定口径不符）。
    /// 盘中卡片统一用 `HH:mm:ss`（北京时间）—— 与顶栏更新时间同格式。
    private static let clockFmt = ChinaTime.formatter("HH:mm:ss")
    static func clockText(_ date: Date) -> String { clockFmt.string(from: date) }
}

// MARK: - 等高双列布局（看板市场宽度双卡）

/// 左右等宽 + 等高：按两列中较高的内容高度定行高，并把同一个高度提案传给两列，
/// 子卡内部用 `.frame(maxHeight: .infinity, alignment: .top)` 铺满卡面。
/// 为什么不用 `HStack + frame(maxHeight: .infinity)`：看板列在 ScrollView 内先做无界高度测量，
/// maxHeight 拿不到确定提案就不生效（2026-12-23 快照实测两卡底边差约 46pt）。
private struct EqualHeightRow: Layout {
    var spacing: CGFloat = 14

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let totalW = proposal.width ?? 0
        let n = max(subviews.count, 1)
        let colW = max(0, (totalW - spacing * CGFloat(n - 1)) / CGFloat(n))
        var maxH: CGFloat = 0
        for sv in subviews {
            let size = sv.sizeThatFits(ProposedViewSize(width: colW, height: nil))
            maxH = max(maxH, size.height)
        }
        return CGSize(width: totalW, height: maxH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize,
                       subviews: Subviews, cache: inout ()) {
        let n = subviews.count
        guard n > 0 else { return }
        let colW = max(0, (bounds.width - spacing * CGFloat(n - 1)) / CGFloat(n))
        for (i, sv) in subviews.enumerated() {
            sv.place(at: CGPoint(x: bounds.minX + CGFloat(i) * (colW + spacing), y: bounds.minY),
                     proposal: ProposedViewSize(width: colW, height: bounds.height))
        }
    }
}

// MARK: - SwiftUI Preview
// ⚠ 预览读**真实开发库**（`Store.shared`），仅置 `previewMode` 抑制网络拉取；
//   空库时正好看各卡片空态。预览进程独立，不写生产数据。
#Preview("看板（真实库 · 禁网络）") {
    Store.shared.previewMode = true
    return DashboardView()
        .frame(width: 900, height: 620)
}
