import SwiftUI
import SelectedCore

// MARK: - 涨停复盘弹窗（涨停 / 炸板 / 跌停三池 + 封板率）

/// 涨跌停榜页与看板「涨停梯队」卡的嵌入视图：三个池子按页签切换，顶部汇总条给家数与封板率。
///
/// ## 数据来自哪
/// · 涨停池：先读库（`limit_up_pool`，15:15 收盘任务落库）；库里没有该日 → 现抓一次（不落库）。
/// · 炸板池 / 跌停池：**不落库**，打开弹窗时按需现抓（与涨停池同一 push2ex 接口族）。
///   源只覆盖最近约 10 余个交易日 —— 更早的日期会取不到（如实显示空态，不编数）。
///
/// ## 交互
/// · 点名称 → 关掉本弹窗再弹个股详情（同一时刻只留一层 sheet，不叠两层）；
/// · 表格走 `SharedDataTable`（表头 26 / 行 34 / 只留 hairline，无斑马纹）；
/// · 页签切换：`.id(tab)` 换子树 + 淡入上移 4pt（open-ui 的切换动效口径）。
struct LimitReviewSheet: View {
    @Environment(\.dismiss) private var dismiss

    /// 复盘交易日 `yyyy-MM-dd`
    let date: String
    /// 是否嵌入独立页面（隐藏页内头部/关闭按钮、去掉弹窗固定尺寸；由页面顶栏承载日期与刷新）
    let embedded: Bool
    let refreshToken: Int
    let onBusyChange: ((Bool) -> Void)?

    init(date: String, embedded: Bool = false,
         refreshToken: Int = 0, onBusyChange: ((Bool) -> Void)? = nil) {
        self.date = date
        self.embedded = embedded
        self.refreshToken = refreshToken
        self.onBusyChange = onBusyChange
    }

    enum PoolTab: String, CaseIterable, Identifiable {
        case limitUp, broken, limitDown
        var id: String { rawValue }
        var title: String {
            switch self {
            case .limitUp: return "涨停"
            case .broken: return "炸板"
            case .limitDown: return "跌停"
            }
        }
    }

    @State private var tab: PoolTab = .limitUp
    /// 涨停页签展示形态：表格 / 涨停天梯（按连板高度分组）
    @State private var limitUpMode: LimitUpViewMode = .table

    enum LimitUpViewMode: String, Hashable {
        case table, ladder
    }

    @State private var limitUpRows: [LimitUpRecord] = []
    @State private var brokenRows: [BrokenBoardRecord] = []
    @State private var limitDownRows: [LimitDownRecord] = []
    /// 涨停原因补齐（同花顺涨停池，按代码索引；取不到留空，列显示「—」）
    @State private var limitUpReasons: [String: LimitUpReason] = [:]
    @State private var loadingReasons = true

    @State private var loadingUp = true
    @State private var loadingBroken = true
    @State private var loadingDown = true
    @State private var brokenFailed = false
    @State private var downFailed = false

    @State private var loaded = false
    /// 涨停池本地库里没有该日、由接口按所选日期现抓（未落库；当日盘中即实时数据）
    @State private var limitUpFetchedLive = false

    // MARK: 布局

    private static let limitUpColumns: [DataTableColumn] = [
        DataTableColumn("name", "名称"),
        DataTableColumn("price", "现价", width: 54, alignment: .trailing, isNumeric: true),
        DataTableColumn("pct", "涨幅", width: 72, alignment: .trailing, isNumeric: true),
        DataTableColumn("boards", "连板", width: 50, alignment: .trailing, isNumeric: true),
        DataTableColumn("firstSeal", "首封", width: 64, alignment: .trailing, isNumeric: true),
        DataTableColumn("broken", "炸板", width: 42, alignment: .trailing, isNumeric: true),
        DataTableColumn("seal", "封单额", width: 64, alignment: .trailing, isNumeric: true),
        DataTableColumn("industry", "行业", width: 74, alignment: .leading),
        DataTableColumn("reason", "涨停原因", width: 140, alignment: .leading),
    ]

    private static let brokenColumns: [DataTableColumn] = [
        DataTableColumn("name", "名称"),
        DataTableColumn("price", "现价", width: 58, alignment: .trailing, isNumeric: true),
        DataTableColumn("pct", "涨幅", width: 72, alignment: .trailing, isNumeric: true),
        DataTableColumn("broken", "炸板", width: 48, alignment: .trailing, isNumeric: true),
        DataTableColumn("firstSeal", "首封", width: 64, alignment: .trailing, isNumeric: true),
        DataTableColumn("stat", "涨停统计", width: 84, alignment: .trailing, isNumeric: true),
        DataTableColumn("industry", "行业", width: 96, alignment: .leading),
    ]

    private static let limitDownColumns: [DataTableColumn] = [
        DataTableColumn("name", "名称"),
        DataTableColumn("price", "现价", width: 58, alignment: .trailing, isNumeric: true),
        DataTableColumn("pct", "跌幅", width: 72, alignment: .trailing, isNumeric: true),
        DataTableColumn("streak", "连跌", width: 64, alignment: .trailing, isNumeric: true),
        DataTableColumn("seal", "封单额", width: 70, alignment: .trailing, isNumeric: true),
        DataTableColumn("lastSeal", "封板", width: 64, alignment: .trailing, isNumeric: true),
        DataTableColumn("open", "开板", width: 46, alignment: .trailing, isNumeric: true),
        DataTableColumn("industry", "行业", width: 84, alignment: .leading),
    ]

    // MARK: Body

    private var isBusy: Bool { loadingUp || loadingBroken || loadingDown || loadingReasons }

    var body: some View {
        Group {
            if embedded {
                sheetContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .task { await load() }
            } else {
                sheetContent
                    .frame(width: SheetMetrics.limitReview.width, height: SheetMetrics.limitReview.height)
                    .task { await load() }
            }
        }
        .onChange(of: refreshToken) { _, _ in
            Task { await reload() }
        }
        .onChange(of: isBusy) { _, busy in
            onBusyChange?(busy)
        }
    }

    private var sheetContent: some View {
        VStack(spacing: 0) {
            if !embedded {
                header
                Divider()
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    summaryBar
                        .revealIn(0)
                    HStack(spacing: 8) {
                        GlassSegmented(selection: $tab, options: [
                            (value: .limitUp, label: "涨停"),
                            (value: .broken, label: "炸板"),
                            (value: .limitDown, label: "跌停"),
                        ])
                        .revealIn(1)
                        // 「表格 / 涨停天梯」紧跟池切换同一行（仅涨停池生效），不再单独占一行。
                        if tab == .limitUp {
                            GlassSegmented(selection: $limitUpMode, options: [
                                (value: .table, label: "表格"),
                                (value: .ladder, label: "涨停天梯"),
                            ])
                        }
                        if limitUpFetchedLive {
                            Text("实时抓取 · 未落库")
                                .font(.caption2.bold())
                                .foregroundStyle(Sem.info)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Tok.tint(Sem.info), in: Capsule())
                                .help("本地库暂无该日涨停池，当前为接口按所选日期现抓（不落库；当日盘中为实时数据）")
                        }
                        Spacer(minLength: 8)
                    }
                    tabContent
                }
                .padding(16)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "flame")
                .foregroundStyle(Sem.info)
            Text(embedded ? "涨跌停榜" : "涨停复盘")
                .font(.headline)
            Text(date)
                .font(.callout.monospacedDigit())
                .foregroundStyle(Tok.labelSecondary)
            Spacer()
            if !embedded {
                Button("关闭") { dismiss() }
                    .btnSecondary()
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    // MARK: 汇总条（涨停 / 炸板 / 跌停 / 封板率）

    private var summaryBar: some View {
        HStack(spacing: 8) {
            MetricCell(label: "涨停", value: loadingUp ? "…" : "\(limitUpRows.count)",
                       valueColor: Sem.up, boxed: true)
            MetricCell(label: "炸板", value: loadingBroken ? "…" : (brokenFailed ? "—" : "\(brokenRows.count)"),
                       valueColor: Sem.warn, boxed: true)
            MetricCell(label: "跌停", value: loadingDown ? "…" : (downFailed ? "—" : "\(limitDownRows.count)"),
                       valueColor: Sem.down, boxed: true)
            MetricCell(label: "封板率", value: sealRateText, boxed: true)
        }
    }

    /// 封板率 = 涨停 /（涨停 + 炸板）；任一池没取到 → 「—」（不拿 0 充当）
    private var sealRateText: String {
        guard !loadingUp, !loadingBroken, !brokenFailed else { return "—" }
        guard let r = LimitReviewSource.sealRate(limitUp: limitUpRows.count,
                                                 broken: brokenRows.count) else { return "—" }
        return String(format: "%.1f%%", r * 100)
    }

    // MARK: 页签内容（切换：`id` 换子树 + 淡入上移）

    @ViewBuilder
    private var tabContent: some View {
        Group {
            switch tab {
            case .limitUp: limitUpTab
            case .broken: brokenTab
            case .limitDown: limitDownTab
            }
        }
        .id(tab)
        .motionAwareTransition(.opacity.combined(with: .offset(y: 4)))
        .motionAware(Mot.swap, value: tab)
    }

    @ViewBuilder
    private var limitUpTab: some View {
        if loadingUp {
            tableSkeleton
        } else if limitUpRows.isEmpty {
            EmptyStateView(icon: "tray",
                           title: "该日没有涨停池数据",
                           hint: "涨停池由收盘任务落库；超出覆盖窗口的日期取不到",
                           compact: true)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                if limitUpMode == .table {
                    SharedDataTable(columns: Self.limitUpColumns, rows: limitUpRows) { r, c in
                        limitUpCell(r, c)
                    }
                    .revealIn(2)
                } else {
                    limitUpLadderView
                        .revealIn(2)
                }
            }
        }
    }

    /// 涨停天梯：最高连板在最上方，逐级向下到首板。
    private var limitUpLadderView: some View {
        let groups = LimitUpLadder.groups(from: limitUpRows)
        return VStack(alignment: .leading, spacing: 12) {
            ForEach(groups) { g in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(g.title)
                            .font(AppFont.body.weight(.semibold))
                            .foregroundStyle(g.boards >= 2 ? Sem.up : Tok.label)
                        Text("\(g.total) 家")
                            .font(AppFont.detailSmall.monospacedDigit())
                            .foregroundStyle(Tok.labelSecondary)
                        Spacer(minLength: 4)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 208), spacing: 8, alignment: .top)],
                              alignment: .leading, spacing: 8) {
                        ForEach(g.rows, id: \.code) { r in
                            ladderCard(r)
                        }
                    }
                }
            }
        }
    }

    private func ladderCard(_ r: LimitUpRecord) -> some View {
        Button {
            openDetail(r.code, r.name)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(r.name)
                        .font(AppFont.body.weight(.semibold))
                        .foregroundStyle(Tok.label)
                        .lineLimit(1)
                    Text(r.code)
                        .font(AppFont.detailSmall.monospacedDigit())
                        .foregroundStyle(Tok.labelSecondary)
                    Spacer(minLength: 4)
                    PnlText(value: r.changePct)
                        .font(AppFont.detailSmall.monospacedDigit())
                }
                HStack(spacing: 8) {
                    Text(StockFmt.price(r.price, code: r.code))
                        .font(AppFont.detailSmall.monospacedDigit())
                        .foregroundStyle(Tok.label)
                    Text("封单 \(StockFmt.turnover(r.sealFund / 10000))")
                        .font(AppFont.detailSmall.monospacedDigit())
                        .foregroundStyle(Tok.labelSecondary)
                    Spacer(minLength: 4)
                    Text(r.firstSeal.isEmpty ? "—" : r.firstSeal)
                        .font(AppFont.detailSmall.monospacedDigit())
                        .foregroundStyle(Tok.labelSecondary)
                    if r.brokenCount > 0 {
                        Text("炸 \(r.brokenCount)")
                            .font(AppFont.detailSmall)
                            .foregroundStyle(Sem.warn)
                    }
                }
                if let reason = limitUpReasons[r.code]?.reason, !reason.isEmpty {
                    Text(reason)
                        .font(AppFont.detailSmall)
                        .foregroundStyle(Tok.labelSecondary)
                        .lineLimit(1)
                } else if !r.industry.isEmpty {
                    Text(r.industry)
                        .font(AppFont.detailSmall)
                        .foregroundStyle(Tok.labelSecondary)
                        .lineLimit(1)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Tok.sunken, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .help("查看 \(r.name) 个股详情")
    }

    @ViewBuilder
    private var brokenTab: some View {
        if loadingBroken {
            tableSkeleton
        } else if brokenFailed {
            EmptyStateView(icon: "exclamationmark.triangle",
                           title: "炸板池未取到",
                           hint: "该日可能超出涨停池覆盖窗口（约最近 10 余个交易日），或数据源暂不可用",
                           compact: true)
        } else if brokenRows.isEmpty {
            EmptyStateView(icon: "tray", title: "该日没有炸板股", compact: true)
        } else {
            SharedDataTable(columns: Self.brokenColumns, rows: brokenRows) { r, c in
                brokenCell(r, c)
            }
            .revealIn(2)
        }
    }

    @ViewBuilder
    private var limitDownTab: some View {
        if loadingDown {
            tableSkeleton
        } else if downFailed {
            EmptyStateView(icon: "exclamationmark.triangle",
                           title: "跌停池未取到",
                           hint: "该日可能超出涨停池覆盖窗口（约最近 10 余个交易日），或数据源暂不可用",
                           compact: true)
        } else if limitDownRows.isEmpty {
            EmptyStateView(icon: "tray", title: "该日没有跌停股", compact: true)
        } else {
            SharedDataTable(columns: Self.limitDownColumns, rows: limitDownRows) { r, c in
                limitDownCell(r, c)
            }
            .revealIn(2)
        }
    }

    /// 加载骨架：三行与 `TableMetrics.rowHeight` 同高的占位（避免加载完成时跳动）
    private var tableSkeleton: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(0..<3, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 4)
                    .fill(Tok.skeleton)
                    .frame(height: TableMetrics.rowHeight)
            }
        }
    }

    // MARK: 单元格

    @ViewBuilder
    private func limitUpCell(_ r: LimitUpRecord, _ c: DataTableColumn) -> some View {
        switch c.id {
        case "name": nameCell(r.code, r.name)
        case "price": Text(StockFmt.price(r.price, code: r.code))
        case "pct": PnlText(value: r.changePct)
        case "boards": Text(r.streakText)
        case "firstSeal": Text(r.firstSeal.isEmpty ? "—" : r.firstSeal)
        case "broken": Text("\(r.brokenCount)")
        case "seal": Text(StockFmt.compact(r.sealFund))
        case "industry": Text(r.industry.isEmpty ? "—" : r.industry).lineLimit(1)
        case "reason":
            if let reason = limitUpReasons[r.code]?.reason, !reason.isEmpty {
                Text(reason)
                    .font(AppFont.detailSmall)
                    .foregroundStyle(Tok.labelSecondary)
                    .lineLimit(1)
                    .help(reason)
            } else {
                Text(loadingReasons ? "…" : "—")
                    .foregroundStyle(Tok.labelSecondary)
            }
        default: Text("—")
        }
    }

    @ViewBuilder
    private func brokenCell(_ r: BrokenBoardRecord, _ c: DataTableColumn) -> some View {
        switch c.id {
        case "name": nameCell(r.code, r.name)
        case "price": Text(StockFmt.price(r.price, code: r.code))
        case "pct": PnlText(value: r.changePct)
        case "broken": Text("\(r.brokenCount) 次")
        case "firstSeal": Text(r.firstSeal.isEmpty ? "—" : r.firstSeal)
        case "stat": Text(r.statText)
        case "industry": Text(r.industry.isEmpty ? "—" : r.industry).lineLimit(1)
        default: Text("—")
        }
    }

    @ViewBuilder
    private func limitDownCell(_ r: LimitDownRecord, _ c: DataTableColumn) -> some View {
        switch c.id {
        case "name": nameCell(r.code, r.name)
        case "price": Text(StockFmt.price(r.price, code: r.code))
        case "pct": PnlText(value: r.changePct)
        case "streak": Text(r.streakText)
        case "seal": Text(StockFmt.compact(r.sealFund))
        case "lastSeal": Text(r.lastSeal.isEmpty ? "—" : r.lastSeal)
        case "open": Text("\(r.openCount)")
        case "industry": Text(r.industry.isEmpty ? "—" : r.industry).lineLimit(1)
        default: Text("—")
        }
    }

    private func nameCell(_ code: String, _ name: String) -> some View {
        Button {
            openDetail(code, name)
        } label: {
            HStack(spacing: 4) {
                Text(name)
                    .foregroundStyle(Tok.label)
                    .lineLimit(1)
                Text(code)
                    .font(AppFont.detailSmall)
                    .foregroundStyle(Tok.labelSecondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("查看 \(name) 个股详情")
    }

    // MARK: 动作

    /// 先关本弹窗再弹个股详情 —— 同一时刻只留一层 sheet（不 sheet 叠 sheet）。
    private func openDetail(_ code: String, _ name: String) {
        if embedded {
            Store.shared.showStockDetail(code: code, name: name, tab: .limit)
            return
        }
        dismiss()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(280))
            Store.shared.showStockDetail(code: code, name: name, tab: .limit)
        }
    }

    // MARK: 取数

    /// 顶栏刷新：重置三池状态后重拉（保留当前页签）
    @MainActor
    private func reload() async {
        guard !isBusy else { return }
        loaded = false
        limitUpRows = []
        brokenRows = []
        limitDownRows = []
        limitUpReasons = [:]
        loadingUp = true
        loadingBroken = true
        loadingDown = true
        loadingReasons = true
        brokenFailed = false
        downFailed = false
        limitUpFetchedLive = false
        await load()
    }

    @MainActor
    private func load() async {
        guard !loaded else { return }
        loaded = true
        let d = date

        // ① 涨停池：先读库；库里没有 → 现抓一次（不落库，落库归收盘任务）
        let cached = LimitUpPoolStore.dayRecords(d)
        if !cached.isEmpty {
            limitUpRows = cached
            limitUpFetchedLive = false
            loadingUp = false
        } else {
            let fetched = await Task.detached(priority: .userInitiated) {
                LimitUpPoolSource.fetchDay(d)
            }.value
            guard !Task.isCancelled else { return }
            limitUpRows = fetched ?? []
            limitUpFetchedLive = !limitUpRows.isEmpty
            loadingUp = false
        }

        // ①b 涨停原因补齐（同花顺涨停池，按代码索引）：只补字段、不替换家数；失败留空
        if !limitUpRows.isEmpty {
            let reasons = await Task.detached(priority: .utility) {
                LimitUpReasonSource.fetch(date: d)
            }.value
            guard !Task.isCancelled else { return }
            if let reasons { limitUpReasons = reasons }
        }
        loadingReasons = false

        // ② 炸板池（按需现抓）
        let broken = await Task.detached(priority: .userInitiated) {
            LimitReviewSource.fetchBrokenDay(d)
        }.value
        guard !Task.isCancelled else { return }
        if let broken { brokenRows = broken } else { brokenFailed = true }
        loadingBroken = false

        // ③ 跌停池（按需现抓）
        let down = await Task.detached(priority: .userInitiated) {
            LimitReviewSource.fetchLimitDownDay(d)
        }.value
        guard !Task.isCancelled else { return }
        if let down { limitDownRows = down } else { downFailed = true }
        loadingDown = false
    }
}