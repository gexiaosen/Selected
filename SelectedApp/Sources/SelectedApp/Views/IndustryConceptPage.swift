import SwiftUI
import SelectedCore

/// 概念板块缓存（按日；切页返回不重复打 6 页接口）。
@MainActor
enum ConceptBoardCache {
    static var date = ""
    static var updatedAt: Date?
    static var rows: [BoardHeatPoint] = []
}

/// 行业概念页（独立页面）：行业板块（库内全量 496+）+ 概念板块（东财全量 576+），
/// 支持搜索 / 排序 / 选中查看详情；行业可跳板块热度页定位，领涨股可打开个股详情。
struct IndustryConceptView: View {
    let store = Store.shared

    enum Scope: String, CaseIterable, Identifiable {
        case industry, concept
        var id: String { rawValue }
        var title: String { self == .industry ? "行业" : "概念" }
    }

    enum SortMode: String, CaseIterable, Identifiable {
        case pct, mainNet, amount, turnover
        var id: String { rawValue }
        var title: String {
            switch self {
            case .pct: return "涨幅"
            case .mainNet: return "主力净流入"
            case .amount: return "成交额"
            case .turnover: return "换手率"
            }
        }
    }

    @State private var scope: Scope = .industry
    @State private var conceptRows: [BoardHeatPoint] = []
    @State private var conceptLoading = false
    @State private var conceptFailed = false
    @State private var conceptUpdatedAt: Date?
    @State private var query = ""
    @State private var sortMode: SortMode = .pct
    @State private var selectedCode: String?
    @State private var loadedOnce = false

    private static let columns: [DataTableColumn] = [
        DataTableColumn("name", "板块", width: 136),
        DataTableColumn("pct", "涨跌幅", width: 70, alignment: .trailing, isNumeric: true),
        DataTableColumn("main", "主力净流入", width: 88, alignment: .trailing, isNumeric: true),
        DataTableColumn("amount", "成交额", width: 80, alignment: .trailing, isNumeric: true),
        DataTableColumn("turnover", "换手率", width: 60, alignment: .trailing, isNumeric: true),
        DataTableColumn("updown", "涨 / 跌", width: 80, alignment: .trailing, isNumeric: true),
        DataTableColumn("leader", "领涨股", width: 108, alignment: .leading),
        DataTableColumn("gap", "", width: 60, alignment: .leading),
        DataTableColumn("action", "查看", width: 52, alignment: .center),
    ]

    private var rawRows: [BoardHeatPoint] {
        scope == .industry ? store.boardHeatRows : conceptRows
    }

    private var rows: [BoardHeatPoint] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var list = rawRows
        if !q.isEmpty {
            list = list.filter {
                $0.boardName.lowercased().contains(q)
                    || $0.boardCode.lowercased().contains(q)
                    || $0.leaderName.lowercased().contains(q)
            }
        }
        switch sortMode {
        case .pct: list.sort { $0.changePct > $1.changePct }
        case .mainNet: list.sort { $0.mainNet > $1.mainNet }
        case .amount: list.sort { $0.amount > $1.amount }
        case .turnover: list.sort { $0.turnoverRate > $1.turnoverRate }
        }
        return list
    }

    private var selectedRow: BoardHeatPoint? {
        if let code = selectedCode, let row = rows.first(where: { $0.boardCode == code }) { return row }
        return rows.first
    }

    private var busy: Bool {
        (scope == .industry && store.busy.contains("boardheat")) || conceptLoading
    }

    var body: some View {
        VStack(spacing: 0) {
            PageActionBar {
                DateChip()
                RefreshButton(isBusy: busy) {
                    refresh()
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    controls
                    if let row = selectedRow {
                        detailCard(row)
                    }
                    tableCard
                }
                .padding(16)
            }
        }
        .task { await firstLoad() }
        .onChange(of: scope) { _, newValue in
            selectedCode = nil
            if newValue == .concept, conceptRows.isEmpty { loadConcept(force: false) }
        }
    }

    private var controls: some View {
        HStack(spacing: 10) {
            // 行左对齐：行业 / 概念 → 排序切换（紧跟，只留 10pt 间距）→ 搜索框最右。
            // ⚠ 不要给 GlassSegmented 套定宽 frame：默认居中对齐会把胶囊往右推半个余量，
            //   导致控件左缘比下方卡片左缘靠右（2026-12-23 截图确认 x≈304 vs 282）。
            GlassSegmented(selection: $scope, options: [
                (value: Scope.industry, label: "行业板块"),
                (value: Scope.concept, label: "概念板块"),
            ])
            .fixedSize()
            if scope == .concept {
                RealtimeChip(updatedAt: conceptUpdatedAt,
                             helpText: "概念板块来自东财实时截面，不随全局日期切换")
            }
            GlassSegmented(selection: $sortMode, options: SortMode.allCases.map {
                (value: $0, label: $0.title)
            })
            .fixedSize()
            Spacer(minLength: 8)
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(AppFont.detailSmall)
                    .foregroundStyle(Tok.labelSecondary)
                TextField("搜索板块 / 领涨股", text: $query)
                    .textFieldStyle(.plain)
                    .font(AppFont.detail)
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(Tok.chip, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Tok.stroke, lineWidth: 0.5))
            .frame(width: 190)
        }
    }

    private func detailCard(_ r: BoardHeatPoint) -> some View {
        Card("\(r.boardName) · \(r.boardCode)", subtitle: "\(scope.title)板块") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    metric("涨跌幅", String(format: "%+.2f%%", r.changePct), Sem.pnl(r.changePct))
                    metric("主力净流入", StockFmt.signedFlow(r.mainNet), Sem.pnl(r.mainNet))
                    metric("成交额", StockFmt.marketAmount(r.amount), Tok.label)
                    metric("换手率", String(format: "%.2f%%", r.turnoverRate), Tok.label)
                    metric("涨 / 跌 / 平", "\(r.upCount) / \(r.downCount) / \(r.flatCount)", Tok.label)
                    metric("总市值", StockFmt.marketAmount(r.totalCap), Tok.label)
                }
                HStack(spacing: 8) {
                    if !r.leaderName.isEmpty {
                        Button {
                            openLeader(r)
                        } label: {
                            Label("领涨股 \(r.leaderName)", systemImage: "chart.line.uptrend.xyaxis")
                                .font(AppFont.detail)
                        }
                        .btnSecondary()
                        .controlSize(.small)
                        .help("打开领涨股详情（板块分析页签）")
                    }
                    if scope == .industry {
                        Button {
                            BoardRoute.pendingCode = r.boardCode
                            Page.select(.board)
                        } label: {
                            Label("在板块热度查看", systemImage: "square.3.layers.3d")
                                .font(AppFont.detail)
                        }
                        .btnSecondary()
                        .controlSize(.small)
                        .help("跳到板块热度页并定位该行业")
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private func metric(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(AppFont.numeric(AppFont.bodySmall.weight(.semibold)))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            Text(label)
                .font(AppFont.detailSmall)
                .foregroundStyle(Tok.labelSecondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 7).padding(.vertical, 5)
        .background(Tok.sunken, in: RoundedRectangle(cornerRadius: 6))
    }

    @ViewBuilder
    private var tableCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            if scope == .concept && !store.isDashboardToday {
                HStack(spacing: 5) {
                    Image(systemName: "info.circle")
                    Text("概念板块仅提供实时数据，不随所选日期（\(store.viewDate)）切换")
                }
                .font(AppFont.detailSmall)
                .foregroundStyle(Tok.labelSecondary)
            }
            if scope == .industry && store.boardHeatRows.isEmpty && store.busy.contains("boardheat") {
                loadingRow("加载行业板块行情…")
            } else if scope == .concept && conceptLoading && conceptRows.isEmpty {
                loadingRow("加载概念板块行情（全量分页）…")
            } else if scope == .concept && conceptFailed && conceptRows.isEmpty {
                EmptyStateView(icon: "square.stack.3d.up",
                               title: "概念板块未取到",
                               hint: "东财概念板块全量接口暂不可用或返回异常，可稍后刷新")
                HStack {
                    Spacer()
                    Button("重试") { loadConcept(force: true) }
                        .btnSecondary()
                }
            } else if rows.isEmpty {
                EmptyStateView(icon: "tray", title: query.isEmpty ? "暂无板块数据" : "没有匹配的板块", compact: true)
            } else {
                SharedDataTable(columns: Self.columns, rows: rows) { r, c in
                    cell(r, c)
                }
            }
        }
    }

    private func loadingRow(_ text: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(text)
                .font(AppFont.detail)
                .foregroundStyle(Tok.labelSecondary)
        }
        .frame(maxWidth: .infinity, minHeight: 140)
    }

    @ViewBuilder
    private func cell(_ r: BoardHeatPoint, _ c: DataTableColumn) -> some View {
        switch c.id {
        case "name":
            Button {
                selectedCode = r.boardCode
            } label: {
                HStack(spacing: 5) {
                    Text(r.boardName)
                        .font(AppFont.bodySmall.weight(.medium))
                        .foregroundStyle(selectedRow?.boardCode == r.boardCode ? Sem.brand : Tok.label)
                        .lineLimit(1)
                    Text(r.boardCode)
                        .font(AppFont.micro.monospacedDigit())
                        .foregroundStyle(Tok.labelSecondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("点击查看 \(r.boardName) 详情")
        case "pct":
            PnlText(value: r.changePct)
                .font(AppFont.numeric(AppFont.bodySmall))
        case "main":
            Text(StockFmt.signedFlow(r.mainNet))
                .font(AppFont.numeric(AppFont.bodySmall))
                .foregroundStyle(Sem.pnl(r.mainNet))
                .monospacedDigit()
        case "amount":
            Text(StockFmt.marketAmount(r.amount))
                .font(AppFont.numeric(AppFont.bodySmall))
                .foregroundStyle(Tok.label)
                .monospacedDigit()
        case "turnover":
            Text(String(format: "%.2f%%", r.turnoverRate))
                .font(AppFont.numeric(AppFont.bodySmall))
                .foregroundStyle(Tok.labelSecondary)
                .monospacedDigit()
        case "updown":
            HStack(spacing: 3) {
                Text("\(r.upCount)").foregroundStyle(Sem.up)
                Text("/").foregroundStyle(Tok.labelSecondary)
                Text("\(r.downCount)").foregroundStyle(Sem.down)
            }
            .font(AppFont.numeric(AppFont.bodySmall))
            .monospacedDigit()
        case "leader":
            if r.leaderName.isEmpty {
                Text("—").foregroundStyle(Tok.labelSecondary)
            } else {
                Button {
                    openLeader(r)
                } label: {
                    Text(r.leaderName)
                        .font(AppFont.bodySmall)
                        .foregroundStyle(Sem.brand)
                        .lineLimit(1)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("打开领涨股 \(r.leaderName) 详情")
            }
        case "action":
            Button(scope == .industry ? "板块" : "详情") {
                if scope == .industry {
                    BoardRoute.pendingCode = r.boardCode
                    Page.select(.board)
                } else {
                    selectedCode = r.boardCode
                }
            }
            .btnSecondary()
            .controlSize(.mini)
        default:
            EmptyView()
        }
    }

    private func openLeader(_ r: BoardHeatPoint) {
        guard !r.leaderCode.isEmpty else { return }
        store.showStockDetail(code: r.leaderCode, name: r.leaderName, tab: .plate)
    }

    private func refresh() {
        if scope == .industry {
            store.refreshBoardHeat()
        } else {
            ConceptBoardCache.date = ""
            loadConcept(force: true)
        }
    }

    @MainActor
    private func firstLoad() async {
        let pending = IndustryConceptRoute.consume()
        if pending.scope == "concept" { scope = .concept }
        else if pending.scope == "industry" { scope = .industry }
        if let code = pending.code {
            selectedCode = code
            query = ""
        }
        store.loadBoardHeat()
        if store.isDashboardToday && store.boardHeatRows.isEmpty
            && !store.busy.contains("boardheat") {
            store.refreshBoardHeat(silent: true)
        }
        if scope == .concept {
            loadConcept(force: false)
        } else if !ConceptBoardCache.rows.isEmpty, ConceptBoardCache.date == ChinaTime.day() {
            conceptRows = ConceptBoardCache.rows
            conceptUpdatedAt = ConceptBoardCache.updatedAt
        }
        loadedOnce = true
    }

    private func loadConcept(force: Bool) {
        let today = ChinaTime.day()
        if !force, ConceptBoardCache.date == today, !ConceptBoardCache.rows.isEmpty {
            conceptRows = ConceptBoardCache.rows
            conceptUpdatedAt = ConceptBoardCache.updatedAt
            conceptFailed = false
            if selectedCode == nil { selectedCode = conceptRows.first?.boardCode }
            return
        }
        guard !conceptLoading else { return }
        conceptLoading = true
        conceptFailed = false
        Task.detached(priority: .userInitiated) {
            let rows = BoardConceptSource.fetchAll()
            await MainActor.run {
                conceptLoading = false
                if let rows, !rows.isEmpty {
                    let now = Date()
                    ConceptBoardCache.date = today
                    ConceptBoardCache.updatedAt = now
                    ConceptBoardCache.rows = rows
                    conceptRows = rows
                    conceptUpdatedAt = now
                    conceptFailed = false
                    if selectedCode == nil || !rows.contains(where: { $0.boardCode == selectedCode }) {
                        selectedCode = rows.first?.boardCode
                    }
                } else {
                    conceptFailed = true
                }
            }
        }
    }
}
