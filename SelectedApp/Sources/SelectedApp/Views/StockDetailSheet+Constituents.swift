import SwiftUI
import SelectedCore

// MARK: - 详情页：成分股（指数走腾讯成份，ETF 走最新季报重仓股 + 实时行情）

extension StockDetailSheet {

    private static let constituentIndexColumns: [DataTableColumn] = [
        DataTableColumn("rank", "#", width: 22, alignment: .trailing, isNumeric: true),
        DataTableColumn("name", "名称 / 代码"),
        DataTableColumn("price", "最新", width: 52, alignment: .trailing, isNumeric: true),
        DataTableColumn("change", "涨跌幅", width: 72, alignment: .trailing, isNumeric: true),
        DataTableColumn("turnover", "换手", width: 52, alignment: .trailing, isNumeric: true),
        DataTableColumn("weight", "权重", width: 54, alignment: .trailing, isNumeric: true),
        DataTableColumn("cap", "总市值", width: 66, alignment: .trailing, isNumeric: true),
    ]

    private static let constituentETFColumns: [DataTableColumn] = [
        DataTableColumn("rank", "#", width: 22, alignment: .trailing, isNumeric: true),
        DataTableColumn("name", "名称 / 代码"),
        DataTableColumn("price", "最新", width: 52, alignment: .trailing, isNumeric: true),
        DataTableColumn("change", "涨跌幅", width: 72, alignment: .trailing, isNumeric: true),
        DataTableColumn("weight", "占净值", width: 54, alignment: .trailing, isNumeric: true),
        DataTableColumn("note", "较上期", width: 92, alignment: .trailing),
    ]

    @ViewBuilder
    var constituentsTab: some View {
        if constituentsLoading && stockConstituents == nil {
            Card("成分股", subtitle: "加载中") { researchSkeleton }
            if isFundLikeDetail { fundInfoCard }
        } else if constituentsFailed && stockConstituents == nil {
            Card("成分股", subtitle: "指数成份 / 基金季报重仓股") {
                researchFailure("成分股未取到", hint: constituentsFailureHint) {
                    Task { await loadConstituents(force: true) }
                }
            }
            if isFundLikeDetail { fundInfoCard }
        } else if let data = stockConstituents, !data.items.isEmpty {
            constituentsTableCard(data)
            if isFundLikeDetail { fundInfoCard }
        } else {
            Card("成分股", subtitle: "指数成份 / 基金季报重仓股") {
                Text(isIndexDetail ? "该指数暂无成份股数据" : "该 ETF 暂无最新季报重仓股数据")
                    .font(AppFont.detail)
                    .foregroundStyle(Tok.labelSecondary)
            }
            if isFundLikeDetail { fundInfoCard }
        }
    }

    private var constituentsFailureHint: String {
        if isIndexDetail { return "腾讯指数成份接口暂不可用或返回异常" }
        return "天天基金季报持仓接口暂不可用，或该基金暂未披露持仓"
    }

    @ViewBuilder
    private func constituentsTableCard(_ data: StockConstituents) -> some View {
        let cols = data.isQuarterHoldings ? Self.constituentETFColumns : Self.constituentIndexColumns
        Card("成分股", subtitle: data.sourceText) {
            VStack(alignment: .leading, spacing: 8) {
                SharedDataTable(columns: cols, rows: data.items) { item, col in
                    constituentCell(item, col)
                }
                CaliberTip(text: data.isQuarterHoldings
                           ? "ETF 持仓来自天天基金最新季报前十大重仓股，占比为占净值比例；实时价/涨跌幅/换手/市值为腾讯行情批量补齐（可能延迟）。"
                           : "指数成份来自腾讯 constituent_stock/getList，按涨跌幅降序；权重按总市值占已返回成份合计市值估算；成交量为源口径。",
                           title: "成分股口径")
            }
        }
    }

    @ViewBuilder
    private func constituentCell(_ item: StockConstituent, _ col: DataTableColumn) -> some View {
        switch col.id {
        case "rank":
            Text("\(constituentRank(item))")
        case "name":
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name)
                    .foregroundStyle(Tok.label)
                    .lineLimit(1)
                    .help(item.name + " " + item.code)
                Text(item.code)
                    .font(AppFont.micro.monospacedDigit())
                    .foregroundStyle(Tok.labelSecondary)
            }
        case "price":
            if let p = item.price {
                Text(StockFmt.price(p, code: item.code))
                    .foregroundStyle(Sem.pnl(item.changePct))
                    .monospacedDigit()
            } else {
                Text("—").foregroundStyle(Tok.labelSecondary)
            }
        case "change":
            if let pct = item.changePct {
                Text(String(format: "%+.2f%%", pct))
                    .foregroundStyle(Sem.pnl(pct))
                    .monospacedDigit()
            } else {
                Text("—").foregroundStyle(Tok.labelSecondary)
            }
        case "turnover":
            if let t = item.turnoverRate {
                Text(String(format: "%.2f%%", t)).monospacedDigit()
            } else {
                Text("—").foregroundStyle(Tok.labelSecondary)
            }
        case "weight":
            if let w = item.weightPct {
                Text(String(format: "%.2f%%", w)).monospacedDigit()
            } else {
                Text("—").foregroundStyle(Tok.labelSecondary)
            }
        case "cap":
            if let cap = item.marketCap {
                Text(StockFmt.compact(cap)).monospacedDigit()
            } else {
                Text("—").foregroundStyle(Tok.labelSecondary)
            }
        case "note":
            if item.changeNote.isEmpty || item.changeNote == "—" {
                Text("—").foregroundStyle(Tok.labelSecondary)
            } else {
                Text(item.changeNote)
                    .lineLimit(1)
                    .foregroundStyle(item.changeNote.hasPrefix("-") ? Sem.down
                                     : item.changeNote.hasPrefix("+") ? Sem.up : Tok.labelSecondary)
            }
        default:
            Text("—").foregroundStyle(Tok.labelSecondary)
        }
    }

    private func constituentRank(_ item: StockConstituent) -> Int {
        stockConstituents?.items.firstIndex(where: { $0.code == item.code }).map { $0 + 1 } ?? 0
    }

    /// 成分股页签按需加载。
    func loadConstituents(force: Bool = false) async {
        guard !constituentsLoading else { return }
        if stockConstituents != nil && !force { return }
        constituentsLoading = true
        constituentsFailed = false
        let target = code
        let targetName = stockName
        let indexFlag = isIndexDetail
        let fetched = await Task.detached(priority: .utility) {
            StockConstituentsSource.fetch(code: target, name: targetName, isIndex: indexFlag)
        }.value
        guard !Task.isCancelled, target == code else {
            constituentsLoading = false
            return
        }
        stockConstituents = fetched
        constituentsFailed = fetched == nil
        constituentsLoading = false
    }
}
