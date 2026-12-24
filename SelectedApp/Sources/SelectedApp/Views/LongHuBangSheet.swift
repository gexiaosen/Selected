import SwiftUI
import SelectedCore

// MARK: - 龙虎榜弹窗（当日榜单 + 个股席位 / 营业部查询 / 游资标签 / 机构净额）

/// 已关注的营业部（本地 UserDefaults 持久化，只存 id 与名称）
struct FollowedBranch: Codable, Identifiable, Hashable {
    let id: String
    let name: String

    static let defaultsKey = "selected.lhb.followedBranches"

    static func loadAll() -> [FollowedBranch] {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let list = try? JSONDecoder().decode([FollowedBranch].self, from: data) else { return [] }
        return list
    }

    static func save(_ list: [FollowedBranch]) {
        if let data = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }
}

/// 看板顶栏「龙虎榜」入口。
///
/// ## 数据来自哪
/// · 榜单 / 席位 / 历史上榜：同花顺 dataapi（游资标签、机构净额、概念一步到位）；
/// · 营业部搜索 / 基本信息 / 操作记录：同花顺 fuyao 营业部接口；
/// · 严格按所选日期取数：目标日无榜单（如当日尚未发布 / 周末）→ 显示空态，并提供「查看上一交易日」按钮，
///   **不再静默回退**（否则全局日期显示 12-24、内容却是 12-23，用户会以为两天数据一样）；
/// · 席位明细与营业部详情在同一弹窗内下钻（不 sheet 叠 sheet），点「个股详情」才关本弹窗再开详情。
///
/// ## 口径
///  / 不进大盘灯 / 不进筛选。
struct LongHuBangSheet: View {
    @Environment(\.dismiss) private var dismiss

    private enum RootTab: Hashable { case list, branch }

    /// 目标日（直接跟随页面右上角统一日期控件 viewDate；无榜单时显示空态，不静默回退）
    let targetDate: String
    /// 是否嵌入独立页面（隐藏页内头部/关闭按钮、去掉弹窗固定尺寸；由页面顶栏承载日期与刷新）
    let embedded: Bool
    let refreshToken: Int
    let onBusyChange: ((Bool) -> Void)?

    init(targetDate: String, embedded: Bool = false,
         refreshToken: Int = 0, onBusyChange: ((Bool) -> Void)? = nil) {
        self.targetDate = targetDate
        self.embedded = embedded
        self.refreshToken = refreshToken
        self.onBusyChange = onBusyChange
    }

    @State private var rootTab: RootTab = .list
    @State private var date = ""
    @State private var rows: [LhbStock] = []
    @State private var loading = true
    @State private var failed = false
    @State private var notFound = false
    /// 所选日无榜单时，往前探测到的最近一期有数据日期（供空态按钮一键跳转；不自动展示其内容）
    @State private var previousAvailableDate: String?
    @State private var loaded = false
    @State private var atLatest = false
    @State private var navigating = false

    // 下钻：个股席位明细
    @State private var selected: LhbStock?
    @State private var detail: LhbDetail?
    @State private var detailLoading = false
    @State private var detailFailed = false
    @State private var detailTask: Task<Void, Never>?

    // 营业部查询 / 详情
    @State private var branchQuery = ""
    @State private var branchSearchResults: [BranchSeatHit] = []
    @State private var branchSearching = false
    @State private var branchSearchFailed = false
    @State private var branchSearchDone = false
    @State private var branchSearchTask: Task<Void, Never>?
    @State private var branchId = ""
    @State private var branchName = ""
    @State private var branchInfo: BranchSeatInfo?
    @State private var branchInfoLoading = false
    @State private var branchInfoFailed = false
    @State private var branchOps: [BranchOperation] = []
    @State private var branchOpsTotal = 0
    @State private var branchOpsLoading = false
    @State private var branchOpsMoreLoading = false
    @State private var branchOpsFailed = false
    @State private var branchOpsMoreFailed = false
    @State private var branchTask: Task<Void, Never>?
    @State private var followed: [FollowedBranch] = FollowedBranch.loadAll()

    // MARK: 列

    private static let branchSearchColumns: [DataTableColumn] = [
        DataTableColumn("seat", "营业部名称"),
        DataTableColumn("action", "查看", width: 54, alignment: .center),
    ]

    private static let branchOpColumns: [DataTableColumn] = [
        DataTableColumn("date", "上榜日", width: 84, alignment: .leading),
        DataTableColumn("stock", "股票"),
        DataTableColumn("pct", "涨跌幅", width: 72, alignment: .trailing, isNumeric: true),
        DataTableColumn("net", "净买入额", width: 78, alignment: .trailing, isNumeric: true),
    ]

    private static let listColumns: [DataTableColumn] = [
        DataTableColumn("name", "名称"),
        DataTableColumn("pct", "涨幅", width: 72, alignment: .trailing, isNumeric: true),
        DataTableColumn("net", "榜单净额", width: 78, alignment: .trailing, isNumeric: true),
        DataTableColumn("rate", "净占比", width: 60, alignment: .trailing, isNumeric: true),
        DataTableColumn("range", "区间", width: 44, alignment: .center),
        DataTableColumn("org", "机构净额", width: 74, alignment: .trailing, isNumeric: true),
        DataTableColumn("hot", "游资净额", width: 74, alignment: .trailing, isNumeric: true),
        DataTableColumn("tags", "游资标签", width: 118, alignment: .leading),
        DataTableColumn("detail", "席位", width: 44, alignment: .center),
    ]

    private static let seatColumns: [DataTableColumn] = [
        DataTableColumn("rank", "#", width: 26, alignment: .trailing, isNumeric: true),
        DataTableColumn("seat", "席位名称"),
        DataTableColumn("buy", "买入", width: 68, alignment: .trailing, isNumeric: true),
        DataTableColumn("sell", "卖出", width: 68, alignment: .trailing, isNumeric: true),
        DataTableColumn("net", "净额", width: 68, alignment: .trailing, isNumeric: true),
        DataTableColumn("tag", "游资", width: 66, alignment: .leading),
    ]

    // MARK: Body

    private var isBusy: Bool { loading || navigating }

    var body: some View {
        Group {
            if embedded {
                sheetContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                sheetContent
                    .frame(width: SheetMetrics.longHuBang.width, height: SheetMetrics.longHuBang.height)
            }
        }
        .task {
            guard !loaded else { return }
            loaded = true
            await resolveAndLoad(start: targetDate)
        }
        .onDisappear {
            detailTask?.cancel()
            branchSearchTask?.cancel()
            branchTask?.cancel()
        }
        .onChange(of: refreshToken) { _, _ in
            Task {
                if date.isEmpty { await resolveAndLoad(start: targetDate) }
                else { await refreshCurrent() }
            }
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
                    if branchId.isEmpty && selected == nil {
                        GlassSegmented(selection: $rootTab, options: [
                            (value: RootTab.list, label: "上榜榜单"),
                            (value: RootTab.branch, label: "营业部查询"),
                        ])
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if !branchId.isEmpty {
                        branchDetailContent
                    } else if rootTab == .branch {
                        branchSearchContent
                    } else if let sel = selected {
                        detailContent(sel)
                    } else {
                        listContent
                    }
                }
                .padding(16)
            }
        }
    }

    // MARK: 头部

    private var header: some View {
        HStack(spacing: 8) {
            if !branchId.isEmpty {
                Image(systemName: "building.columns")
                    .foregroundStyle(Sem.info)
                Text("营业部详情")
                    .font(.headline)
                Text(branchInfo?.displayName ?? branchName)
                    .font(.callout)
                    .foregroundStyle(Tok.labelSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button("返回查询") { closeBranchDetail() }
                    .btnSecondary()
                    .controlSize(.small)
            } else if rootTab == .branch {
                Image(systemName: "building.columns")
                    .foregroundStyle(Sem.info)
                Text("营业部追踪")
                    .font(.headline)
                Spacer()
                if branchSearchDone {
                    Button("刷新搜索") {
                        runBranchSearch(keyword: branchQuery)
                    }
                    .btnSecondary()
                    .controlSize(.small)
                    .disabled(branchSearching || branchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            } else {
                Image(systemName: "list.bullet.rectangle")
                    .foregroundStyle(Sem.info)
                Text("龙虎榜")
                    .font(.headline)
                Button {
                    Task { await navigate(-1) }
                } label: {
                    Image(systemName: "chevron.left")
                }
                .btnIcon()
                .disabled(loading || navigating)
                .help("上一交易日")

                Text(date.isEmpty ? targetDate : date)
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(Tok.labelSecondary)
                    .frame(minWidth: 88, alignment: .center)

                Button {
                    Task { await navigate(1) }
                } label: {
                    Image(systemName: "chevron.right")
                }
                .btnIcon()
                .disabled(loading || navigating || atLatest)
                .help(atLatest ? "已是最新一期龙虎榜" : "下一交易日")

                Spacer()
                if selected != nil {
                    Button("返回榜单") {
                        selected = nil
                        detail = nil
                        detailFailed = false
                    }
                    .btnSecondary()
                    .controlSize(.small)
                } else {
                    RefreshButton(isBusy: loading || navigating,
                                  isDisabled: loading || navigating || date.isEmpty) {
                        Task { await refreshCurrent() }
                    }
                }
            }
            if !embedded {
                Button("关闭") { dismiss() }
                    .btnSecondary()
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    // MARK: 榜单

    @ViewBuilder
    private var listContent: some View {
        if loading {
            listSkeleton
        } else if failed {
            EmptyStateView(icon: "exclamationmark.triangle",
                           title: "龙虎榜未取到",
                           hint: "同花顺 dataapi 暂不可用或返回异常，可稍后点「刷新」重试",
                           compact: true)
            HStack {
                Spacer()
                Button("重试") { Task { await resolveAndLoad(start: targetDate) } }
                    .btnSecondary()
            }
        } else if notFound {
            let shownDate = date.isEmpty ? targetDate : date
            EmptyStateView(icon: "tray",
                           title: "\(shownDate) 龙虎榜尚未发布",
                           hint: "当日榜单通常收盘后由交易所披露；可稍后点「刷新」重试，或查看上一交易日",
                           compact: true)
            if let prev = previousAvailableDate {
                HStack {
                    Spacer()
                    Button("查看上一交易日 \(prev)") {
                        Store.shared.jump(toDate: prev)
                        if !embedded { dismiss() }
                    }
                    .btnSecondary()
                }
            }
        } else {
            summaryBar
                .revealIn(0)
            SharedDataTable(columns: Self.listColumns, rows: rows) { r, c in
                listCell(r, c)
            }
            .revealIn(1)
            CaliberTip(text: "龙虎榜来自同花顺 dataapi（当日榜单 + 个股席位明细 + 游资标签）。"
                       + "净额 / 买入 / 卖出为榜单口径的营业部合计；机构净额为机构专用席位净额（未披露显示「—」）；"
                       + "游资标签为同花顺标注的知名游资 / 量化席位。当日榜单通常收盘后由交易所披露，"
                       + "未发布时本页显示空态，可点「查看上一交易日」查看最近一期。",
                       title: "龙虎榜口径")
        }
    }

    private var summaryBar: some View {
        let stocks = Set(rows.map(\.code)).count
        let net = rows.reduce(0.0) { $0 + $1.netValue }
        let org = rows.compactMap(\.orgNet).reduce(0.0, +)
        return HStack(spacing: 8) {
            MetricCell(label: "上榜个股", value: "\(stocks)", boxed: true)
            MetricCell(label: "上榜记录", value: "\(rows.count)", boxed: true)
            MetricCell(label: "榜单净额合计", value: StockFmt.signedFlow(net),
                       valueColor: Sem.pnl(net), boxed: true)
            MetricCell(label: "机构净额合计", value: StockFmt.signedFlow(org),
                       valueColor: Sem.pnl(org), boxed: true)
        }
    }

    private var listSkeleton: some View {
        VStack(alignment: .leading, spacing: 8) {
            RoundedRectangle(cornerRadius: 4).fill(Tok.skeleton).frame(height: 40)
            ForEach(0..<6, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 4)
                    .fill(Tok.skeleton)
                    .frame(height: TableMetrics.rowHeight)
            }
        }
    }

    @ViewBuilder
    private func listCell(_ r: LhbStock, _ c: DataTableColumn) -> some View {
        switch c.id {
        case "name": nameCell(r)
        case "pct": PnlText(value: r.changePct)
        case "net":
            Text(StockFmt.signedFlow(r.netValue))
                .foregroundStyle(Sem.pnl(r.netValue))
        case "rate":
            if let nr = r.netRate {
                Text(String(format: "%+.2f%%", nr))
                    .foregroundStyle(Sem.pnl(nr))
            } else {
                dash
            }
        case "range":
            Text(r.rangeDays <= 1 ? "单日" : "\(r.rangeDays)日")
                .foregroundStyle(Tok.labelSecondary)
        case "org": signedOptional(r.orgNet)
        case "hot": signedOptional(r.hotMoneyNet)
        case "tags":
            if r.tagText.isEmpty {
                dash
            } else {
                Text(r.tagText)
                    .font(AppFont.detailSmall.weight(.medium))
                    .foregroundStyle(Sem.warn)
                    .lineLimit(1)
                    .help(r.tagText)
            }
        case "detail":
            Button("查看") { selectStock(r) }
                .btnSecondary()
                .controlSize(.mini)
                .help("查看 \(r.name) 的买卖席位明细")
        default: dash
        }
    }

    private var dash: some View {
        Text("—").foregroundStyle(Tok.labelSecondary)
    }

    @ViewBuilder
    private func signedOptional(_ v: Double?) -> some View {
        if let v {
            Text(StockFmt.signedFlow(v)).foregroundStyle(Sem.pnl(v))
        } else {
            dash
        }
    }

    private func nameCell(_ r: LhbStock) -> some View {
        Button {
            selectStock(r)
        } label: {
            HStack(spacing: 4) {
                Text(r.name)
                    .foregroundStyle(Tok.label)
                    .lineLimit(1)
                Text(r.code)
                    .font(AppFont.detailSmall)
                    .foregroundStyle(Tok.labelSecondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(r.concepts.isEmpty ? "查看 \(r.name) 席位明细"
              : "查看 \(r.name) 席位明细 · 概念：\(r.concepts.joined(separator: " / "))")
    }

    // MARK: 个股席位明细

    @ViewBuilder
    private func detailContent(_ sel: LhbStock) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(sel.name).font(.headline)
                        Text(sel.code).font(.callout.monospacedDigit())
                            .foregroundStyle(Tok.labelSecondary)
                        PnlText(value: sel.changePct)
                            .font(.callout.bold())
                    }
                    Text("上榜日 \(date) · 游资标签：\(sel.tagText.isEmpty ? "无" : sel.tagText)")
                        .font(AppFont.detailSmall)
                        .foregroundStyle(Tok.labelSecondary)
                }
                Spacer()
                Button("个股详情") { openStockDetail(sel.code, sel.name) }
                    .btnSecondary()
                    .controlSize(.small)
                    .help("关闭龙虎榜并打开 \(sel.name) 个股详情")
            }
            .revealIn(0)

            if detailLoading {
                detailSkeleton
            } else if detailFailed {
                EmptyStateView(icon: "exclamationmark.triangle",
                               title: "席位明细未取到",
                               hint: "同花顺 dataapi 返回异常，可重试",
                               compact: true)
                HStack {
                    Spacer()
                    Button("重试") { selectStock(sel) }
                        .btnSecondary()
                }
            } else if let d = detail, !d.ranges.isEmpty {
                ForEach(d.ranges) { r in
                    rangeBlock(r, concepts: d.concepts)
                }
            } else {
                EmptyStateView(icon: "tray", title: "该股该日没有席位明细", compact: true)
            }
        }
    }

    private var detailSkeleton: some View {
        VStack(alignment: .leading, spacing: 10) {
            RoundedRectangle(cornerRadius: 6).fill(Tok.skeleton).frame(height: 44)
            RoundedRectangle(cornerRadius: 6).fill(Tok.skeleton).frame(height: 54)
            ForEach(0..<5, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 4).fill(Tok.skeleton).frame(height: TableMetrics.rowHeight)
            }
        }
    }

    @ViewBuilder
    private func rangeBlock(_ r: LhbRangeDetail, concepts: [String]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(r.rangeTitle)
                    .font(AppFont.detail.weight(.semibold))
                    .foregroundStyle(Sem.info)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Tok.tint(Sem.info, .chip), in: Capsule())
                Text("\(r.startDate) ~ \(r.endDate)")
                    .font(AppFont.detail.monospacedDigit())
                    .foregroundStyle(Tok.labelSecondary)
                Spacer(minLength: 8)
                if let pct = r.changePct {
                    Text("区间涨跌")
                        .font(AppFont.detailSmall)
                        .foregroundStyle(Tok.labelSecondary)
                    PnlText(value: pct).font(.callout.bold())
                }
            }
            if !r.reasons.isEmpty {
                Text(r.reasonText)
                    .font(AppFont.detail)
                    .foregroundStyle(Tok.label)
                    .fixedSize(horizontal: false, vertical: true)
            }
            metricsGrid(r)
            if !concepts.isEmpty {
                Text("关联概念：" + concepts.prefix(8).joined(separator: " · "))
                    .font(AppFont.detailSmall)
                    .foregroundStyle(Tok.labelSecondary)
                    .lineLimit(2)
            }
            seatSection("买入前五", seats: r.buyItems)
            seatSection("卖出前五", seats: r.sellItems)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tok.sunken, in: RoundedRectangle(cornerRadius: 10))
    }

    private func metricsGrid(_ r: LhbRangeDetail) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 108), spacing: 8)], spacing: 8) {
            detailMetric("买入额", StockFmt.compact(r.buyValue))
            detailMetric("卖出额", StockFmt.compact(r.sellValue))
            detailMetric("榜单净额", StockFmt.signedFlow(r.netValue), color: Sem.pnl(r.netValue))
            detailMetric("净占比", r.netRate.map { String(format: "%+.2f%%", $0) } ?? "—",
                         color: r.netRate.map { Sem.pnl($0) })
            detailMetric("机构净额", StockFmt.signedFlow(r.orgNet), color: r.orgNet.map { Sem.pnl($0) })
            detailMetric("机构买入", StockFmt.compact(r.orgBuy))
            detailMetric("机构卖出", StockFmt.compact(r.orgSell))
            detailMetric("游资净额", StockFmt.signedFlow(r.hotMoneyNet),
                         color: r.hotMoneyNet.map { Sem.pnl($0) })
            detailMetric("换手率", r.turnoverRate.map { String(format: "%.2f%%", $0) } ?? "—")
            detailMetric("成交额", StockFmt.compact(r.amount))
        }
    }

    private func detailMetric(_ label: String, _ value: String, color: Color? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(AppFont.numeric(AppFont.bodySmall.weight(.semibold)))
                .foregroundStyle(color ?? Tok.label)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(AppFont.detailSmall)
                .foregroundStyle(Tok.labelSecondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(Tok.chip, in: RoundedRectangle(cornerRadius: 6))
    }

    @ViewBuilder
    private func seatSection(_ title: String, seats: [LhbSeat]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(AppFont.detail.weight(.medium))
                .foregroundStyle(Tok.labelSecondary)
            if seats.isEmpty {
                Text("无席位明细")
                    .font(AppFont.detailSmall)
                    .foregroundStyle(Tok.labelSecondary)
            } else {
                SharedDataTable(columns: Self.seatColumns, rows: seats) { s, c in
                    seatCell(s, c)
                }
            }
        }
    }

    @ViewBuilder
    private func seatCell(_ s: LhbSeat, _ c: DataTableColumn) -> some View {
        switch c.id {
        case "rank": Text("\(s.rank)")
        case "seat":
            HStack(spacing: 4) {
                if s.isInstitution {
                    Text(s.name)
                        .foregroundStyle(Tok.label)
                        .lineLimit(1)
                        .help(s.name)
                } else {
                    let full = s.fullName.isEmpty ? s.name : s.fullName
                    Button {
                        jumpToBranchSearch(keyword: full)
                    } label: {
                        Text(s.name)
                            .foregroundStyle(Tok.label)
                            .lineLimit(1)
                            .underline(color: Tok.labelSecondary)
                    }
                    .buttonStyle(.plain)
                    .help("查询营业部：\(full)")
                }
                if s.isInstitution {
                    Text("机构")
                        .font(AppFont.micro.weight(.semibold))
                        .foregroundStyle(Sem.info)
                        .padding(.horizontal, 4).padding(.vertical, 1)
                        .background(Tok.tint(Sem.info, .chip), in: RoundedRectangle(cornerRadius: 4))
                }
            }
        case "buy": Text(StockFmt.compact(s.buyValue))
        case "sell": Text(StockFmt.compact(s.sellValue))
        case "net":
            Text(StockFmt.signedFlow(s.netValue))
                .foregroundStyle(Sem.pnl(s.netValue))
        case "tag":
            if s.tagText.isEmpty {
                dash
            } else {
                Text(s.tagText)
                    .font(AppFont.detailSmall.weight(.medium))
                    .foregroundStyle(Sem.warn)
                    .lineLimit(1)
                    .help(s.tagText)
            }
        default: dash
        }
    }

    // MARK: 营业部查询

    @ViewBuilder
    private var branchSearchContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(Tok.labelSecondary)
                    TextField("输入营业部名称，如 拉萨 / 东方财富", text: $branchQuery)
                        .textFieldStyle(.plain)
                        .font(AppFont.detail)
                        .onSubmit { runBranchSearch(keyword: branchQuery) }
                }
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(Tok.sunken, in: RoundedRectangle(cornerRadius: 8))
                Button("搜索") { runBranchSearch(keyword: branchQuery) }
                    .btnPrimary()
                    .controlSize(.small)
                    .disabled(branchSearching || branchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .revealIn(0)

            if !followed.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("已关注营业部")
                        .font(AppFont.detailSmall.weight(.semibold))
                        .foregroundStyle(Tok.labelSecondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(followed) { f in
                                Button {
                                    openBranch(id: f.id, name: f.name)
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "star.fill")
                                            .foregroundStyle(Sem.warn)
                                        Text(f.name)
                                            .foregroundStyle(Tok.label)
                                            .lineLimit(1)
                                        Image(systemName: "chevron.right")
                                            .font(.caption2)
                                            .foregroundStyle(Tok.labelSecondary)
                                    }
                                    .font(AppFont.detailSmall)
                                    .padding(.horizontal, 8).padding(.vertical, 4)
                                    .background(Tok.chip, in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .help(f.name)
                            }
                        }
                    }
                }
                .revealIn(1)
            }

            if branchSearching {
                listSkeleton
            } else if branchSearchFailed {
                EmptyStateView(icon: "exclamationmark.triangle",
                               title: "营业部搜索未取到",
                               hint: "同花顺营业部接口暂不可用或返回异常，可重试",
                               compact: true)
                HStack {
                    Spacer()
                    Button("重试") { runBranchSearch(keyword: branchQuery) }
                        .btnSecondary()
                }
            } else if branchSearchDone && branchSearchResults.isEmpty {
                EmptyStateView(icon: "building.columns",
                               title: "没有匹配的营业部",
                               hint: "试试公司名或城市关键词，如 东方财富 / 拉萨 / 中信证券",
                               compact: true)
            } else if !branchSearchResults.isEmpty {
                SharedDataTable(columns: Self.branchSearchColumns, rows: branchSearchResults) { hit, c in
                    branchSearchCell(hit, c)
                }
                .revealIn(2)
            } else {
                EmptyStateView(icon: "building.columns",
                               title: "搜索龙虎榜营业部",
                               hint: "输入营业部名称关键词查询；也可在个股席位明细里点席位名称直达",
                               compact: true)
            }

            CaliberTip(text: "营业部数据来自同花顺 fuyao 龙虎榜接口：搜索最多返回 8 家；"
                       + "操作记录按同一股票同一天去重（保留净额绝对值更大的一条）；"
                       + "",
                       title: "营业部口径")
        }
    }

    @ViewBuilder
    private func branchSearchCell(_ hit: BranchSeatHit, _ c: DataTableColumn) -> some View {
        switch c.id {
        case "seat":
            Button {
                openBranch(id: hit.id, name: hit.name)
            } label: {
                HStack(spacing: 6) {
                    Text(hit.name)
                        .foregroundStyle(Tok.label)
                        .lineLimit(1)
                    if isFollowed(hit.id) {
                        Image(systemName: "star.fill")
                            .font(.caption2)
                            .foregroundStyle(Sem.warn)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(hit.name)
        case "action":
            Button("查看") { openBranch(id: hit.id, name: hit.name) }
                .btnSecondary()
                .controlSize(.mini)
        default: dash
        }
    }

    // MARK: 营业部详情

    @ViewBuilder
    private var branchDetailContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(branchInfo?.displayName ?? branchName)
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                    if let info = branchInfo, !info.shortName.isEmpty,
                       info.shortName != info.displayName {
                        Text(info.shortName)
                            .font(AppFont.detailSmall)
                            .foregroundStyle(Tok.labelSecondary)
                    }
                    if let info = branchInfo, !info.orgId.isEmpty {
                        Text("机构编号 \(info.orgId)")
                            .font(AppFont.detailSmall.monospacedDigit())
                            .foregroundStyle(Tok.labelSecondary)
                    }
                }
                Spacer()
                Button {
                    toggleFollowCurrent()
                } label: {
                    Label(isFollowed(branchId) ? "已关注" : "关注",
                          systemImage: isFollowed(branchId) ? "star.fill" : "star")
                }
                .btnSecondary()
                .controlSize(.small)
                .help(isFollowed(branchId) ? "取消关注该营业部" : "关注后可在营业部查询页快速进入")
            }
            .revealIn(0)

            if branchInfoLoading {
                HStack(spacing: 8) {
                    ForEach(0..<3, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 6).fill(Tok.skeleton).frame(height: 44)
                    }
                }
            } else if branchInfoFailed {
                HStack(spacing: 8) {
                    Text("基本信息未取到")
                        .font(AppFont.detail)
                        .foregroundStyle(Tok.labelSecondary)
                    Spacer()
                    Button("重试") { openBranch(id: branchId, name: branchName) }
                        .btnSecondary()
                        .controlSize(.small)
                }
            } else if let info = branchInfo {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 108), spacing: 8)], spacing: 8) {
                    detailMetric("上榜成交额", StockFmt.compact(info.tradeAmount))
                    detailMetric("净额", info.netAmount.map { StockFmt.signedFlow($0) } ?? "—",
                                 color: info.netAmount.map { Sem.pnl($0) })
                    detailMetric("上榜次数", info.deptCount.map { "\($0) 次" } ?? "—")
                    if let stock = info.stockName {
                        detailMetric("近期操作", stock + (info.stockBoards.map { " · \($0)" } ?? ""))
                    }
                }
                .revealIn(1)
            }

            HStack(spacing: 6) {
                Text("最近上榜操作")
                    .font(AppFont.detail.weight(.medium))
                    .foregroundStyle(Tok.label)
                if branchOpsTotal > 0 {
                    Text("共 \(branchOpsTotal) 条")
                        .font(AppFont.detailSmall)
                        .foregroundStyle(Tok.labelSecondary)
                }
                Spacer()
                if branchOps.count > 0 && branchOpsTotal > branchOps.count {
                    Text("已显示 \(branchOps.count) 条")
                        .font(AppFont.detailSmall)
                        .foregroundStyle(Tok.labelSecondary)
                }
            }
            .revealIn(2)

            if branchOpsLoading {
                detailSkeleton
            } else if branchOpsFailed && branchOps.isEmpty {
                EmptyStateView(icon: "exclamationmark.triangle",
                               title: "营业部操作记录未取到",
                               hint: "同花顺营业部接口返回异常，可重试",
                               compact: true)
                HStack {
                    Spacer()
                    Button("重试") { openBranch(id: branchId, name: branchName) }
                        .btnSecondary()
                }
            } else if branchOps.isEmpty {
                EmptyStateView(icon: "tray", title: "该营业部暂无上榜操作记录", compact: true)
            } else {
                SharedDataTable(columns: Self.branchOpColumns, rows: branchOps) { op, c in
                    branchOpCell(op, c)
                }
                .revealIn(3)
                if branchOps.count < branchOpsTotal {
                    HStack(spacing: 8) {
                        if branchOpsMoreFailed {
                            Text("加载更多失败")
                                .font(AppFont.detailSmall)
                                .foregroundStyle(Tok.labelSecondary)
                        }
                        Spacer()
                        Button(branchOpsMoreLoading ? "加载中…" : "加载更多") {
                            loadMoreBranchOps()
                        }
                        .btnSecondary()
                        .controlSize(.small)
                        .disabled(branchOpsMoreLoading)
                    }
                }
            }

            CaliberTip(text: "营业部基本信息与操作记录来自同花顺 fuyao 龙虎榜接口；"
                       + "净买入额为龙虎榜口径，涨跌幅为源给出的百分数；"
                       + "同一股票同一天出现多条记录时只保留净额绝对值更大的一条（与爱盯盘同口径）。"
                       + "",
                       title: "营业部口径")
        }
    }

    @ViewBuilder
    private func branchOpCell(_ op: BranchOperation, _ c: DataTableColumn) -> some View {
        switch c.id {
        case "date":
            Text(op.tradeDate)
                .font(AppFont.detailSmall.monospacedDigit())
                .foregroundStyle(Tok.labelSecondary)
        case "stock":
            Button {
                openStockDetail(op.code, op.name)
            } label: {
                HStack(spacing: 4) {
                    Text(op.name)
                        .foregroundStyle(Tok.label)
                        .lineLimit(1)
                    Text(op.code)
                        .font(AppFont.detailSmall.monospacedDigit())
                        .foregroundStyle(Tok.labelSecondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("打开 \(op.name) 个股详情")
        case "pct":
            if let pct = op.changePct {
                PnlText(value: pct)
            } else {
                dash
            }
        case "net":
            Text(StockFmt.signedFlow(op.netBuy))
                .foregroundStyle(Sem.pnl(op.netBuy))
        default: dash
        }
    }

    // MARK: 营业部取数

    private func isFollowed(_ id: String) -> Bool {
        followed.contains { $0.id == id }
    }

    private func toggleFollowCurrent() {
        guard !branchId.isEmpty else { return }
        if let idx = followed.firstIndex(where: { $0.id == branchId }) {
            followed.remove(at: idx)
        } else {
            let name = branchInfo?.displayName ?? branchName
            followed.insert(FollowedBranch(id: branchId, name: name), at: 0)
        }
        FollowedBranch.save(followed)
    }

    private func runBranchSearch(keyword: String) {
        let q = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        branchQuery = q
        branchSearching = true
        branchSearchFailed = false
        branchSearchDone = false
        branchSearchTask?.cancel()
        branchSearchTask = Task { @MainActor in
            let res = await Task.detached(priority: .userInitiated) {
                BranchSeatSource.search(keyword: q)
            }.value
            guard !Task.isCancelled else { return }
            branchSearching = false
            branchSearchDone = true
            if let hits = res {
                branchSearchResults = hits
                branchSearchFailed = false
            } else {
                branchSearchResults = []
                branchSearchFailed = true
            }
        }
    }

    private func jumpToBranchSearch(keyword: String) {
        detailTask?.cancel()
        selected = nil
        detail = nil
        closeBranchDetail()
        rootTab = .branch
        runBranchSearch(keyword: keyword)
    }

    private func closeBranchDetail() {
        branchTask?.cancel()
        branchId = ""
        branchName = ""
        branchInfo = nil
        branchInfoLoading = false
        branchInfoFailed = false
        branchOps = []
        branchOpsTotal = 0
        branchOpsLoading = false
        branchOpsMoreLoading = false
        branchOpsFailed = false
        branchOpsMoreFailed = false
    }

    private func openBranch(id: String, name: String) {
        branchTask?.cancel()
        branchId = id
        branchName = name
        branchInfo = nil
        branchInfoLoading = true
        branchInfoFailed = false
        branchOps = []
        branchOpsTotal = 0
        branchOpsLoading = true
        branchOpsMoreLoading = false
        branchOpsFailed = false
        branchOpsMoreFailed = false
        branchTask = Task { @MainActor in
            let infoTask = Task.detached(priority: .userInitiated) {
                BranchSeatSource.fetchInfo(id: id)
            }
            let opsTask = Task.detached(priority: .userInitiated) {
                BranchSeatSource.fetchOperations(id: id, page: 1, pageSize: 30)
            }
            let info = await infoTask.value
            let page = await opsTask.value
            guard !Task.isCancelled, branchId == id else { return }
            branchInfoLoading = false
            branchOpsLoading = false
            if let info {
                branchInfo = info
                branchInfoFailed = false
                if let latest = branchInfo?.displayName, !latest.isEmpty { branchName = latest }
            } else {
                branchInfoFailed = true
            }
            if let page {
                branchOps = page.rows
                branchOpsTotal = page.total
                branchOpsFailed = false
            } else {
                branchOpsFailed = true
            }
        }
    }

    private func loadMoreBranchOps() {
        guard !branchOpsMoreLoading, !branchId.isEmpty, branchOps.count < branchOpsTotal else { return }
        let id = branchId
        let nextPage = branchOps.count / 30 + 1
        branchOpsMoreLoading = true
        branchOpsMoreFailed = false
        Task { @MainActor in
            let page = await Task.detached(priority: .userInitiated) {
                BranchSeatSource.fetchOperations(id: id, page: nextPage, pageSize: 30)
            }.value
            guard branchId == id else { return }
            branchOpsMoreLoading = false
            guard let page else {
                branchOpsMoreFailed = true
                return
            }
            var seen = Set(branchOps.map(\.id))
            for r in page.rows where seen.insert(r.id).inserted {
                branchOps.append(r)
            }
            branchOpsTotal = max(branchOpsTotal, page.total)
        }
    }

    // MARK: 取数

/// 首次进入：严格按目标日取数；当日无榜单时显示空态，并探测上一有数据日供按钮跳转。
    @MainActor
    private func resolveAndLoad(start: String) async {
        loading = true
        failed = false
        notFound = false
        previousAvailableDate = nil
        selected = nil
        detail = nil
        let today = ChinaTime.day()
        let d = min(start, today)
        let res = await Task.detached(priority: .userInitiated) {
            LhbSource.fetchDay(date: d)
        }.value
        guard !Task.isCancelled else { return }
        loading = false
        date = d
        atLatest = d >= today
        if let list = res {
            if list.isEmpty {
                rows = []
                notFound = true
                previousAvailableDate = await findPreviousAvailableDate(before: d)
            } else {
                rows = list
            }
        } else {
            rows = []
            failed = true
        }
    }

    /// 当前日期重抓（手动刷新）
    @MainActor
    private func refreshCurrent() async {
        guard !date.isEmpty else { return }
        loading = true
        failed = false
        let d = date
        let res = await Task.detached(priority: .userInitiated) {
            LhbSource.fetchDay(date: d)
        }.value
        guard !Task.isCancelled else { return }
        loading = false
        if let list = res {
            rows = list
            notFound = list.isEmpty
            failed = false
            if list.isEmpty {
                if previousAvailableDate == nil {
                    previousAvailableDate = await findPreviousAvailableDate(before: d)
                }
            } else {
                previousAvailableDate = nil
            }
        } else {
            failed = true
        }
    }

    /// 往前探测最近一期有数据的日期（最多 10 个自然日；只用于空态按钮提示，不自动加载）
    @MainActor
    private func findPreviousAvailableDate(before start: String) async -> String? {
        var cursor = start
        for _ in 0..<10 {
            guard let prev = Store.shiftDate(cursor, by: -1) else { return nil }
            cursor = prev
            let d = cursor
            let res = await Task.detached(priority: .userInitiated) {
                LhbSource.fetchDay(date: d)
            }.value
            guard !Task.isCancelled else { return nil }
            guard let list = res else { return nil }
            if !list.isEmpty { return d }
        }
        return nil
    }

    /// 前后切换交易日：跳过周末 / 无数据日；往后最多到今天（今天无榜单时停在今天并显示空态）
    @MainActor
    private func navigate(_ delta: Int) async {
        guard !loading, !navigating, !date.isEmpty else { return }
        navigating = true
        defer { navigating = false }
        let today = ChinaTime.day()
        var cursor = date
        for _ in 0..<14 {
            guard let next = Store.shiftDate(cursor, by: delta) else { break }
            if delta > 0 && next > today {
                atLatest = true
                return
            }
            cursor = next
            let d = cursor
            let res = await Task.detached(priority: .userInitiated) {
                LhbSource.fetchDay(date: d)
            }.value
            guard !Task.isCancelled else { return }
            if let list = res {
                if !list.isEmpty {
                    date = d
                    rows = list
                    atLatest = d >= today
                    failed = false
                    notFound = false
                    previousAvailableDate = nil
                    selected = nil
                    detail = nil
                    return
                }
                if d == today {
                    date = d
                    rows = []
                    atLatest = true
                    failed = false
                    notFound = true
                    selected = nil
                    detail = nil
                    previousAvailableDate = await findPreviousAvailableDate(before: d)
                    return
                }
            } else {
                failed = true
                return
            }
        }
        if delta > 0 { atLatest = true }
    }

    /// 点名称 / 查看 → 拉该股当日席位明细（留在本弹窗内）
    private func selectStock(_ r: LhbStock) {
        selected = r
        detail = nil
        detailFailed = false
        detailLoading = true
        detailTask?.cancel()
        let d = date.isEmpty ? r.date : date
        detailTask = Task { @MainActor in
            let fetched = await Task.detached(priority: .userInitiated) {
                LhbSource.fetchDetail(code: r.code, date: d)
            }.value
            guard !Task.isCancelled, selected?.code == r.code else { return }
            detailLoading = false
            if let fetched {
                detail = fetched
                detailFailed = false
            } else {
                detailFailed = true
            }
        }
    }

    /// 先关本弹窗再弹个股详情（同一时刻只留一层 sheet）
    private func openStockDetail(_ code: String, _ name: String) {
        detailTask?.cancel()
        if embedded {
            Store.shared.showStockDetail(code: code, name: name, tab: .lhb)
            return
        }
        dismiss()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(280))
            Store.shared.showStockDetail(code: code, name: name, tab: .lhb)
        }
    }
}