import SwiftUI
import SelectedCore

/// 资金流向页（独立页面）：东财资金流排行（个股 / 行业 / 概念，净流入 / 净流出，前 100 名）。
/// 跨页联动：个股行 → 详情「资金分析」页签；行业 / 概念行 → 行业概念页定位该板块。
struct FundFlowView: View {
    let store = Store.shared

    @State private var scope: FundFlowRankScope = .stock
    @State private var outflow = false
    @State private var rows: [FundFlowRankRow] = []
    @State private var loading = true
    @State private var failed = false
    @State private var refreshToken = 0
    @State private var updatedAt: Date?

    private static let columns: [DataTableColumn] = [
        DataTableColumn("rank", "#", width: 30, alignment: .trailing, isNumeric: true),
        DataTableColumn("name", "名称 / 板块", width: 132),
        DataTableColumn("pct", "涨跌幅", width: 72, alignment: .trailing, isNumeric: true),
        DataTableColumn("main", "主力净额", width: 86, alignment: .trailing, isNumeric: true),
        DataTableColumn("ratio", "主力净占比", width: 78, alignment: .trailing, isNumeric: true),
        DataTableColumn("super", "超大单净额", width: 84, alignment: .trailing, isNumeric: true),
        DataTableColumn("large", "大单净额", width: 80, alignment: .trailing, isNumeric: true),
        DataTableColumn("medium", "中单净额", width: 80, alignment: .trailing, isNumeric: true),
        DataTableColumn("small", "小单净额", width: 80, alignment: .trailing, isNumeric: true),
        DataTableColumn("action", "查看", width: 46, alignment: .center),
    ]

    var body: some View {
        VStack(spacing: 0) {
            PageActionBar {
                RealtimeChip(updatedAt: updatedAt)
                RefreshButton(isBusy: loading) {
                    refreshToken += 1
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    controls
                    if let first = rows.first, !failed {
                        summary(first)
                    }
                    tableCard
                }
                .padding(16)
            }
        }
        .task(id: "\(scope.rawValue)|\(outflow)|\(refreshToken)") {
            await load()
        }
    }

    private var controls: some View {
        HStack(spacing: 12) {
            GlassSegmented(selection: $scope, options: FundFlowRankScope.allCases.map {
                (value: $0, label: $0.title)
            })
            .frame(width: 210)
            GlassSegmented(selection: $outflow, options: [
                (value: false, label: "净流入榜"),
                (value: true, label: "净流出榜"),
            ])
            .frame(width: 180)
            Spacer(minLength: 0)
        }
    }

    private func summary(_ first: FundFlowRankRow) -> some View {
        let total = rows.compactMap(\.mainNet).reduce(0, +)
        return HStack(spacing: 10) {
            summaryCell(outflow ? "净流出榜首" : "净流入榜首", first.name,
                        detail: StockFmt.signedFlow(first.mainNet),
                        color: Sem.pnl(first.mainNet))
            summaryCell("榜单合计净额", StockFmt.signedFlow(total),
                        detail: "", color: Sem.pnl(total))
            summaryCell("涨跌分布", "\(rows.filter { ($0.changePct ?? 0) > 0 }.count) 涨 / \(rows.filter { ($0.changePct ?? 0) < 0 }.count) 跌",
                        detail: "", color: Tok.label)
        }
    }

    private func summaryCell(_ label: String, _ value: String,
                             detail: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(AppFont.detailSmall)
                .foregroundStyle(Tok.labelSecondary)
            Text(value)
                .font(AppFont.numeric(AppFont.body.weight(.semibold)))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if !detail.isEmpty {
                Text(detail)
                    .font(AppFont.detailSmall.monospacedDigit())
                    .foregroundStyle(Tok.labelSecondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(Tok.sunken, in: RoundedRectangle(cornerRadius: 7))
    }

    @ViewBuilder
    private var tableCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            if loading && rows.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("加载\(scope.title)资金流向排行…")
                        .font(AppFont.detail)
                        .foregroundStyle(Tok.labelSecondary)
                }
                .frame(maxWidth: .infinity, minHeight: 160)
            } else if failed {
                EmptyStateView(icon: "banknote",
                               title: "\(scope.title)资金流向未取到",
                               hint: "东财资金流排行接口暂不可用或返回异常，可稍后重试")
                HStack {
                    Spacer()
                    Button("重试") { refreshToken += 1 }
                        .btnSecondary()
                }
            } else if rows.isEmpty {
                EmptyStateView(icon: "tray", title: "暂无资金流向排行", compact: true)
            } else {
                SharedDataTable(columns: Self.columns, rows: rows) { r, c in
                    cell(r, c)
                }
            }
        }
    }

    @ViewBuilder
    private func cell(_ r: FundFlowRankRow, _ c: DataTableColumn) -> some View {
        switch c.id {
        case "rank":
            Text("\(((rows.firstIndex(where: { $0.code == r.code }) ?? 0) + 1))")
                .font(AppFont.detailSmall.monospacedDigit())
                .foregroundStyle(Tok.labelSecondary)
        case "name":
            Button {
                open(r)
            } label: {
                HStack(spacing: 5) {
                    Text(r.name)
                        .font(AppFont.bodySmall.weight(.medium))
                        .foregroundStyle(Tok.label)
                        .lineLimit(1)
                    if scope != .stock {
                        Text(r.code)
                            .font(AppFont.micro.monospacedDigit())
                            .foregroundStyle(Tok.labelSecondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(scope == .stock ? "查看个股详情 · 资金分析" : "查看板块定位")
        case "pct":
            PnlText(value: r.changePct)
                .font(AppFont.numeric(AppFont.bodySmall))
        case "main":
            netText(r.mainNet)
        case "ratio":
            Text(r.mainRatio.map { String(format: "%+.2f%%", $0) } ?? "—")
                .font(AppFont.numeric(AppFont.bodySmall))
                .foregroundStyle(Sem.pnl(r.mainRatio))
                .monospacedDigit()
        case "super":
            netText(r.superLargeNet)
        case "large":
            netText(r.largeNet)
        case "medium":
            netText(r.mediumNet)
        case "small":
            netText(r.smallNet)
        case "action":
            Button(scope == .stock ? "资金" : "板块") { open(r) }
                .btnSecondary()
                .controlSize(.mini)
        default:
            EmptyView()
        }
    }

    private func netText(_ v: Double?) -> some View {
        Text(StockFmt.signedFlow(v))
            .font(AppFont.numeric(AppFont.bodySmall))
            .foregroundStyle(v == nil ? Tok.labelSecondary : Sem.pnl(v))
            .monospacedDigit()
    }

    private func open(_ r: FundFlowRankRow) {
        if scope == .stock {
            store.showStockDetail(code: r.code, name: r.name, tab: .fund)
        } else {
            IndustryConceptRoute.open(scope: scope, boardCode: r.code)
        }
    }

    @MainActor
    private func load() async {
        let s = scope
        let asc = outflow
        loading = true
        failed = false
        let result = await Task.detached(priority: .userInitiated) {
            FundFlowRankSource.fetch(scope: s, ascending: asc)
        }.value
        guard !Task.isCancelled else { return }
        if let result {
            rows = result
            failed = false
            updatedAt = Date()
        } else {
            rows = []
            failed = true
        }
        loading = false
    }
}
