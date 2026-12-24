import SwiftUI
import SelectedCore

// MARK: - 热榜与 T+0 ETF 弹窗（股票热榜 / ETF 热榜 / T+0 ETF）

/// 看板顶栏「热榜」入口：三个页签收在一张弹窗里。
///
/// ## 数据来自哪
/// · 股票热榜 / ETF 热榜：同花顺热榜 1 小时 / 12 小时（人气排名、热度值、涨跌、排名变化、题材）；
/// · T+0 ETF：东财 ETF 筛选器（涨跌幅 / 溢价率 / 成交额 / 规模 / 跟踪指数），
///   分类按跟踪指数匹配（与爱盯盘同款指数表），支持「每指数仅留规模最大」。
/// · 点名称 → 关本弹窗再弹个股 / 基金详情（同一时刻只留一层 sheet）。
///
/// ## 口径
///  / 不进大盘灯 / 不进筛选。
struct HotRankSheet: View {
    @Environment(\.dismiss) private var dismiss

    /// 是否嵌入独立页面（隐藏页内头部/关闭按钮、去掉弹窗固定尺寸；由页面顶栏承载日期与刷新）
    let embedded: Bool
    /// 独立页面初始页签：股票热榜页只保留 股票/ETF 热榜；T+0 页只保留 T+0
    let initialTab: HotTab
    /// 顶栏刷新令牌：自增触发当前页签重抓
    let refreshToken: Int
    /// 取数成功回调（供嵌入页顶部显示「实时 · 更新 HH:mm」）
    let onUpdated: ((Date) -> Void)?
    let onBusyChange: ((Bool) -> Void)?

    init(embedded: Bool = false, initialTab: HotTab = .stock,
         refreshToken: Int = 0,
         onUpdated: ((Date) -> Void)? = nil,
         onBusyChange: ((Bool) -> Void)? = nil) {
        self.embedded = embedded
        self.initialTab = initialTab
        self.refreshToken = refreshToken
        self.onUpdated = onUpdated
        self.onBusyChange = onBusyChange
        _tab = State(initialValue: initialTab)
    }

    enum HotTab: String, CaseIterable, Identifiable {
        case stock, etf, t0
        var id: String { rawValue }
        var title: String {
            switch self {
            case .stock: return "股票热榜"
            case .etf: return "ETF 热榜"
            case .t0: return "T+0 ETF"
            }
        }
    }

    @State private var tab: HotTab
    @State private var period: HotRankPeriod = .hour

    private var availableTabs: [HotTab] {
        if embedded {
            return initialTab == .t0 ? [.t0] : [.stock, .etf]
        }
        return HotTab.allCases
    }

    @State private var stockCache: [HotRankPeriod: [HotStockItem]] = [:]
    @State private var etfCache: [HotRankPeriod: [HotETFItem]] = [:]
    @State private var stockLoading: Set<HotRankPeriod> = []
    @State private var etfLoading: Set<HotRankPeriod> = []
    @State private var stockFailed: Set<HotRankPeriod> = []
    @State private var etfFailed: Set<HotRankPeriod> = []

    @State private var t0All: [T0ETFItem] = []
    @State private var t0Loading = false
    @State private var t0Failed = false
    @State private var t0Loaded = false
    @State private var t0Category: T0ETFCategory = .all
    @State private var t0MaxScaleOnly = true
    /// T+0 表头排序；nil = 默认口径（现状：涨幅降序，代码升序兜底）
    @State private var t0Sort: T0Sort?

    // MARK: 列

    private static let stockColumns: [DataTableColumn] = [
        DataTableColumn("rank", "排名", width: 38, alignment: .trailing, isNumeric: true),
        DataTableColumn("name", "名称", width: 150),
        DataTableColumn("pct", "涨跌幅", width: 72, alignment: .trailing, isNumeric: true),
        DataTableColumn("hot", "热度", width: 78, alignment: .trailing, isNumeric: true),
        DataTableColumn("chg", "排名变化", width: 60, alignment: .trailing, isNumeric: true),
        DataTableColumn("tag", "人气", width: 72, alignment: .leading),
        DataTableColumn("concepts", "相关概念", width: 118, alignment: .leading),
        DataTableColumn("topic", "上榜看点"),
    ]

    private static let etfColumns: [DataTableColumn] = [
        DataTableColumn("rank", "排名", width: 38, alignment: .trailing, isNumeric: true),
        DataTableColumn("name", "名称"),
        DataTableColumn("code", "代码", width: 64, alignment: .leading, isNumeric: true),
        DataTableColumn("hot", "热度", width: 90, alignment: .trailing, isNumeric: true),
        DataTableColumn("pct", "涨跌幅", width: 72, alignment: .trailing, isNumeric: true),
        DataTableColumn("market", "市场", width: 46, alignment: .center),
    ]

    private static let t0Columns: [DataTableColumn] = [
        DataTableColumn("name", "名称"),
        DataTableColumn("pct", "涨幅", width: 72, alignment: .trailing, isNumeric: true),
        DataTableColumn("premium", "溢价率", width: 68, alignment: .trailing, isNumeric: true),
        DataTableColumn("amount", "成交额", width: 76, alignment: .trailing, isNumeric: true),
        DataTableColumn("scale", "规模", width: 78, alignment: .trailing, isNumeric: true),
        DataTableColumn("week", "近一周", width: 64, alignment: .trailing, isNumeric: true),
        DataTableColumn("month", "近一月", width: 64, alignment: .trailing, isNumeric: true),
        DataTableColumn("three", "近三月", width: 64, alignment: .trailing, isNumeric: true),
        DataTableColumn("index", "跟踪指数", width: 126, alignment: .leading),
    ]

    // MARK: Body

    var body: some View {
        Group {
            if embedded {
                sheetContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .task(id: "\(tab.rawValue)|\(period.rawValue)") { await loadCurrentIfNeeded() }
            } else {
                sheetContent
                    .frame(width: SheetMetrics.hotRank.width, height: SheetMetrics.hotRank.height)
                    .task(id: "\(tab.rawValue)|\(period.rawValue)") { await loadCurrentIfNeeded() }
            }
        }
        .onChange(of: refreshToken) { _, _ in
            Task { await refreshCurrent() }
        }
        .onChange(of: isCurrentLoading) { _, busy in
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
                    if showControlRow {
                        controlRow
                    }
                    tabContent
                }
                .padding(16)
            }
        }
    }

    /// 股票 / ETF 热榜：左侧页签切换靠左，右侧「1 小时 / 12 小时」周期切换最右对齐；
    /// T+0 页无周期切换，整行隐藏（避免留空行）。
    private var showControlRow: Bool {
        availableTabs.count > 1 || tab != .t0
    }

    private var controlRow: some View {
        HStack(spacing: 8) {
            if availableTabs.count > 1 {
                GlassSegmented(selection: $tab, options: availableTabs.map { (value: $0, label: $0.title) })
                    .revealIn(0)
            }
            Spacer(minLength: 8)
            if tab != .t0 {
                GlassSegmented(selection: $period, options: [
                    (value: HotRankPeriod.hour, label: HotRankPeriod.hour.title),
                    (value: HotRankPeriod.day, label: HotRankPeriod.day.title),
                ])
            }
        }
    }

    private var headerTitle: String {
        if embedded {
            return initialTab == .t0 ? "T+0 ETF" : "热榜"
        }
        return "热榜与 T+0 ETF"
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: embedded && initialTab == .t0 ? "arrow.2.squarepath" : "flame.fill")
                .foregroundStyle(embedded && initialTab == .t0 ? Sem.info : Sem.warn)
            Text(headerTitle)
                .font(.headline)
            Text(periodTitle)
                .font(.callout)
                .foregroundStyle(Tok.labelSecondary)
            Spacer()
            RefreshButton(isBusy: isCurrentLoading, isDisabled: isCurrentLoading) {
                Task { await refreshCurrent() }
            }
            if !embedded {
                Button("关闭") { dismiss() }
                    .btnSecondary()
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    private var periodTitle: String {
        switch tab {
        case .stock, .etf: return "同花顺 · \(period.title)"
        case .t0: return "东财 ETF 筛选器 · T+0"
        }
    }

    private var isCurrentLoading: Bool {
        switch tab {
        case .stock: return stockLoading.contains(period)
        case .etf: return etfLoading.contains(period)
        case .t0: return t0Loading
        }
    }

    @ViewBuilder
    private var tabContent: some View {
        Group {
            switch tab {
            case .stock: stockTab
            case .etf: etfTab
            case .t0: t0Tab
            }
        }
        .id(tab)
        .motionAwareTransition(.opacity.combined(with: .offset(y: 4)))
        .motionAware(Mot.swap, value: tab)
    }

    // MARK: 股票热榜

    @ViewBuilder
    private var stockTab: some View {
        let failed = stockFailed.contains(period)
        if let list = stockCache[period], !list.isEmpty, !stockLoading.contains(period) {
            SharedDataTable(columns: Self.stockColumns, rows: list) { r, c in
                stockCell(r, c)
            }
            .revealIn(1)
        } else if failed && !stockLoading.contains(period) {
            failureView(title: "股票热榜未取到") { Task { await loadStock(period, force: true) } }
        } else if stockLoading.contains(period) || stockCache[period] == nil {
            tableSkeleton
        } else {
            EmptyStateView(icon: "tray", title: "该时段热榜为空", compact: true)
        }
    }

    @ViewBuilder
    private func stockCell(_ r: HotStockItem, _ c: DataTableColumn) -> some View {
        switch c.id {
        case "rank":
            Text("\(r.rank)")
                .font(AppFont.numeric(TableMetrics.rowFont.weight(.semibold)))
                .foregroundStyle(r.rank <= 10 ? Sem.warn : Tok.label)
        case "name": hotNameCell(code: r.code, name: r.name, isFund: false)
        case "pct": PnlText(value: r.changePct)
        case "hot": Text(StockFmt.compact(r.hotValue))
        case "chg": rankChangeText(r.rankChange)
        case "tag":
            if let t = r.popularityTag, !t.isEmpty {
                Text(t)
                    .font(AppFont.detailSmall.weight(.medium))
                    .foregroundStyle(Sem.warn)
                    .lineLimit(1)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Tok.tint(Sem.warn, .chip), in: RoundedRectangle(cornerRadius: 4))
            } else {
                dash
            }
        case "concepts":
            if r.conceptTags.isEmpty {
                dash
            } else {
                Text(r.conceptTags.joined(separator: " · "))
                    .font(AppFont.detailSmall)
                    .foregroundStyle(Tok.labelSecondary)
                    .lineLimit(1)
                    .help(r.conceptTags.joined(separator: " · "))
            }
        case "topic":
            Text(r.analyseTitle.isEmpty ? "—" : r.analyseTitle)
                .font(AppFont.detailSmall)
                .foregroundStyle(Tok.labelSecondary)
                .lineLimit(1)
                .help(r.analyseTitle)
        default: dash
        }
    }

    @ViewBuilder
    private func rankChangeText(_ v: Int) -> some View {
        if v > 0 {
            Text("↑ \(v)").foregroundStyle(Sem.up)
        } else if v < 0 {
            Text("↓ \(abs(v))").foregroundStyle(Sem.down)
        } else {
            Text("—").foregroundStyle(Tok.labelSecondary)
        }
    }

    // MARK: ETF 热榜

    @ViewBuilder
    private var etfTab: some View {
        if let list = etfCache[period], !list.isEmpty, !etfLoading.contains(period) {
            SharedDataTable(columns: Self.etfColumns, rows: list) { r, c in
                etfCell(r, c)
            }
            .revealIn(1)
        } else if etfFailed.contains(period) && !etfLoading.contains(period) {
            failureView(title: "ETF 热榜未取到") { Task { await loadETF(period, force: true) } }
        } else if etfLoading.contains(period) || etfCache[period] == nil {
            tableSkeleton
        } else {
            EmptyStateView(icon: "tray", title: "该时段 ETF 热榜为空", compact: true)
        }
    }

    @ViewBuilder
    private func etfCell(_ r: HotETFItem, _ c: DataTableColumn) -> some View {
        switch c.id {
        case "rank":
            Text("\(r.rank)")
                .font(AppFont.numeric(TableMetrics.rowFont.weight(.semibold)))
                .foregroundStyle(r.rank <= 10 ? Sem.warn : Tok.label)
        case "name": hotNameCell(code: r.code, name: r.name, isFund: true)
        case "code":
            Text(r.code)
                .font(AppFont.detailSmall.monospacedDigit())
                .foregroundStyle(Tok.labelSecondary)
        case "hot": Text(StockFmt.compact(r.hotValue))
        case "pct": PnlText(value: r.changePct)
        case "market": Text(r.market.isEmpty ? "—" : r.market)
        default: dash
        }
    }

    // MARK: T+0 ETF

    /// 可排序数值列（与 `t0Columns` 的 id 对应；排序纯逻辑在 `T0EtfSource.sorted`）。
    private static let t0SortableIDs: Set<String> = [
        "pct", "premium", "amount", "scale", "week", "month", "three",
    ]

    private var t0Filtered: [T0ETFItem] {
        var base = T0EtfSource.filter(t0All, category: t0Category)
        if t0MaxScaleOnly { base = T0EtfSource.maxScalePerIndex(base) }
        return T0EtfSource.sorted(base, sort: t0Sort)
    }

    @ViewBuilder
    private var t0Tab: some View {
        VStack(alignment: .leading, spacing: 10) {
            // 分类 chips 与「仅留规模最大」开关同一行：开关最右对齐，不再单独占一行。
            HStack(spacing: 8) {
                GlassSegmented(selection: $t0Category,
                               options: T0ETFCategory.allCases.map { (value: $0, label: $0.title) })
                    .revealIn(1)
                Spacer(minLength: 8)
                Text("\(t0Filtered.count) 只")
                    .font(AppFont.detailSmall)
                    .foregroundStyle(Tok.labelSecondary)
                Button {
                    t0MaxScaleOnly.toggle()
                } label: {
                    Label(t0MaxScaleOnly ? "已开启 · 仅留规模最大" : "仅留规模最大",
                          systemImage: t0MaxScaleOnly ? "checkmark.circle.fill" : "circle")
                }
                .btnSecondary()
                .controlSize(.small)
                .help("同一跟踪指数有多只 ETF 时，只保留基金规模最大的一只")
            }
            if t0Loading && t0All.isEmpty {
                tableSkeleton
            } else if t0Failed && t0All.isEmpty {
                failureView(title: "T+0 ETF 列表未取到") {
                    Task { await loadT0(force: true) }
                }
            } else if t0Loaded && t0All.isEmpty {
                EmptyStateView(icon: "tray", title: "没有 T+0 ETF 数据", compact: true)
            } else if t0Filtered.isEmpty {
                EmptyStateView(icon: "tray", title: "该分类下没有匹配的 T+0 ETF", compact: true)
            } else {
                SortableDataTable(columns: Self.t0Columns, rows: t0Filtered,
                                  sortableIDs: Self.t0SortableIDs, sort: $t0Sort,
                                  value: t0Value) { r, c in
                    t0Cell(r, c)
                }
                .revealIn(2)
            }
        }
    }

    /// T+0 可排序列取值；取不到返回 nil（排序兜底按代码升序）。
    private func t0Value(_ item: T0ETFItem, key: String) -> Double? {
        switch key {
        case "pct": item.changePct
        case "premium": item.premiumRatio
        case "amount": item.dealAmount
        case "scale": item.scale
        case "week": item.weekPct
        case "month": item.monthPct
        case "three": item.threeMonthPct
        default: nil
        }
    }

    @ViewBuilder
    private func t0Cell(_ r: T0ETFItem, _ c: DataTableColumn) -> some View {
        switch c.id {
        case "name": hotNameCell(code: r.code, name: r.name, isFund: true)
        case "pct": PnlText(value: r.changePct)
        case "premium":
            Text(String(format: "%+.2f%%", r.premiumRatio))
                .foregroundStyle(Sem.pnl(r.premiumRatio))
        case "amount": Text(StockFmt.compact(r.dealAmount))
        case "scale": Text(StockFmt.compact(r.scale))
        case "week": PnlText(value: r.weekPct)
        case "month": PnlText(value: r.monthPct)
        case "three": PnlText(value: r.threeMonthPct)
        case "index":
            Text(r.indexName.isEmpty ? (r.indexCode.isEmpty ? "—" : r.indexCode) : r.indexName)
                .font(AppFont.detailSmall)
                .foregroundStyle(Tok.labelSecondary)
                .lineLimit(1)
                .help(r.indexName + (r.indexCode.isEmpty ? "" : " · " + r.indexCode))
        default: dash
        }
    }

    // MARK: 公共

    private var dash: some View {
        Text("—").foregroundStyle(Tok.labelSecondary)
    }

    /// 名称格：按钮点击 → 关本弹窗 → 280ms 后弹个股 / 基金详情
    private func hotNameCell(code: String, name: String, isFund: Bool) -> some View {
        Button {
            openDetail(code: code, name: name)
        } label: {
            HStack(spacing: 4) {
                Text(name)
                    .foregroundStyle(Tok.label)
                    .lineLimit(1)
                Text(code)
                    .font(AppFont.detailSmall.monospacedDigit())
                    .foregroundStyle(Tok.labelSecondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("查看 \(name) \(isFund ? "基金" : "个股")详情")
    }

    private var tableSkeleton: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(0..<8, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 4)
                    .fill(Tok.skeleton)
                    .frame(height: TableMetrics.rowHeight)
            }
        }
    }

    private func failureView(title: String, retry: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            EmptyStateView(icon: "exclamationmark.triangle",
                           title: title,
                           hint: "数据源暂不可用或返回异常，可稍后重试",
                           compact: true)
            HStack {
                Spacer()
                Button("重试", action: retry)
                    .btnSecondary()
            }
        }
    }

    // MARK: 动作

    /// 先关本弹窗再弹详情（同一时刻只留一层 sheet）；嵌入页面时直接弹详情并定位热度页签
    private func openDetail(code: String, name: String) {
        let detailTab: StockDetailSheet.DetailTab? = tab == .stock ? .hot : nil
        if embedded {
            Store.shared.showStockDetail(code: code, name: name, tab: detailTab)
            return
        }
        dismiss()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(280))
            Store.shared.showStockDetail(code: code, name: name, tab: detailTab)
        }
    }

    // MARK: 取数

    @MainActor
    private func loadCurrentIfNeeded() async {
        switch tab {
        case .stock:
            if stockCache[period] == nil && !stockLoading.contains(period) {
                await loadStock(period, force: false)
            }
        case .etf:
            if etfCache[period] == nil && !etfLoading.contains(period) {
                await loadETF(period, force: false)
            }
        case .t0:
            if !t0Loaded && !t0Loading { await loadT0(force: false) }
        }
    }

    @MainActor
    private func refreshCurrent() async {
        switch tab {
        case .stock:
            stockCache[period] = nil
            await loadStock(period, force: true)
        case .etf:
            etfCache[period] = nil
            await loadETF(period, force: true)
        case .t0:
            t0All = []
            t0Loaded = false
            await loadT0(force: true)
        }
    }

    @MainActor
    private func loadStock(_ p: HotRankPeriod, force: Bool) async {
        guard !stockLoading.contains(p) else { return }
        if !force, stockCache[p] != nil { return }
        stockLoading.insert(p)
        stockFailed.remove(p)
        let res = await Task.detached(priority: .userInitiated) {
            HotRankSource.fetchStocks(period: p)
        }.value
        stockLoading.remove(p)
        guard !Task.isCancelled else { return }
        if let res {
            onUpdated?(Date())
            if !res.isEmpty {
                stockCache[p] = res
            } else {
                stockCache[p] = []
            }
        } else {
            stockFailed.insert(p)
        }
    }

    @MainActor
    private func loadETF(_ p: HotRankPeriod, force: Bool) async {
        guard !etfLoading.contains(p) else { return }
        if !force, etfCache[p] != nil { return }
        etfLoading.insert(p)
        etfFailed.remove(p)
        let res = await Task.detached(priority: .userInitiated) {
            HotRankSource.fetchETFs(period: p)
        }.value
        etfLoading.remove(p)
        guard !Task.isCancelled else { return }
        if let res {
            onUpdated?(Date())
            if !res.isEmpty {
                etfCache[p] = res
            } else {
                etfCache[p] = []
            }
        } else {
            etfFailed.insert(p)
        }
    }

    @MainActor
    private func loadT0(force: Bool) async {
        guard !t0Loading else { return }
        if !force, t0Loaded { return }
        t0Loading = true
        t0Failed = false
        let res = await Task.detached(priority: .userInitiated) {
            T0EtfSource.fetchAll()
        }.value
        t0Loading = false
        guard !Task.isCancelled else { return }
        t0Loaded = true
        if let res {
            t0All = res
            onUpdated?(Date())
        } else {
            t0Failed = true
        }
    }
}