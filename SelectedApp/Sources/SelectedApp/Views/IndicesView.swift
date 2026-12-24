import SwiftUI
import SelectedCore

/// 指数行情页（独立页面）：
/// · 6 组卡片：大盘指数 / 中国指数 / 50 指数 / 港股指数 / 汇率期货黄金 / 国外指数；
/// · A 股指数点击打开近 5 日历史分时，并可一键固定到看板；
/// · 国外指数 / 期货点击走全球详情，已并入全球目录，可搜索添加自选与提醒。
struct IndicesView: View {
    let store = Store.shared
    private let prefs = DashboardPrefs.shared

    @State private var aQuotes: [String: StockQuote] = [:]
    @State private var globalQuotes: [String: GlobalQuote] = [:]
    @State private var loading = true
    @State private var failed = false
    @State private var refreshToken = 0
    @State private var updatedAt: Date?
    @State private var intradayTarget: MarketIndex?
    /// 网格实测宽度：用于按窗口宽度计算列数（窄窗口自动减少列数，不挤压文字）。
    @State private var stripWidth: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            PageActionBar {
                RealtimeChip(updatedAt: updatedAt)
                RefreshButton(isBusy: loading) {
                    refreshToken += 1
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if loading && aQuotes.isEmpty && globalQuotes.isEmpty {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("加载指数行情…")
                                .font(AppFont.body)
                                .foregroundStyle(Tok.labelSecondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 180)
                    } else if failed && aQuotes.isEmpty && globalQuotes.isEmpty {
                        EmptyStateView(icon: "chart.line.uptrend.xyaxis",
                                       title: "指数行情加载失败",
                                       hint: "可稍后重试，或点击右上角刷新")
                    } else {
                        ForEach(Array(IndexBoardCatalog.groups.enumerated()), id: \.offset) { _, entry in
                            groupSection(entry.group, items: entry.items)
                        }
                    }
                }
                .padding(16)
            }
        }
        .task(id: refreshToken) { await load() }
        .sheet(item: $intradayTarget) { item in
            // 指数卡片是本页实时数据；分时弹窗自带近 5 日切换，默认从最新一日打开
            IndexIntradaySheet(index: item)
                .id(item.symbol)
                .toastOverlay()
        }
    }

    /// 卡片最小宽度：低于该宽度时文字靠 `minimumScaleFactor` / `lineLimit` 兜底，不挤压。
    private static let cardMinWidth: CGFloat = 132
    private static let cardSpacing: CGFloat = 10
    /// 全页统一列网格的基准列数：所有分组都按同一列数 / 同一卡宽排布，
    /// 不足 6 项的分组保持同宽、右侧留空，不再被 flex 拉伸变宽。
    private static let maxColumns = 6
    /// 卡片内容固定高度：长名称截断不撑高，所有分组卡片等高。
    private static let cardContentHeight: CGFloat = 58

    private func groupSection(_ group: IndexBoardGroup, items: [IndexBoardItem]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(group.title)
                    .font(AppFont.body.weight(.semibold))
                    .foregroundStyle(Tok.label)
                Text("\(items.count)")
                    .font(AppFont.detailSmall.monospacedDigit())
                    .foregroundStyle(Tok.labelSecondary)
                Spacer(minLength: 0)
            }
            LazyVGrid(columns: indexColumns(),
                      spacing: Self.cardSpacing) {
                ForEach(items) { item in
                    card(for: item)
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
            if w > 0 { stripWidth = w }
        }
    }

    /// 当前页宽可容纳的列数（基准 6 列，窄窗口自动降到 5/4…，全页所有分组同一口径）。
    private var columnCount: Int {
        let fit = stripWidth > 0
            ? Int((stripWidth + Self.cardSpacing) / (Self.cardMinWidth + Self.cardSpacing))
            : Self.maxColumns
        return max(1, min(Self.maxColumns, fit))
    }

    /// 固定卡宽网格：列数不随分组标的数变化，不足一行的槽位留空不拉伸。
    private func indexColumns() -> [GridItem] {
        let n = columnCount
        if stripWidth > 0 {
            let w = max(Self.cardMinWidth,
                        (stripWidth - CGFloat(n - 1) * Self.cardSpacing) / CGFloat(n))
            return Array(repeating: GridItem(.fixed(w), spacing: Self.cardSpacing, alignment: .top),
                         count: n)
        }
        return Array(repeating: GridItem(.flexible(), spacing: Self.cardSpacing, alignment: .top),
                     count: n)
    }

    private func card(for item: IndexBoardItem) -> some View {
        let aQuote = aQuote(for: item)
        let gQuote = globalQuote(for: item)
        let priceText = aQuote.map { StockFmt.price($0.currentPrice, code: $0.code) }
            ?? gQuote.map { String(format: "%.\(item.globalInstrument?.priceDigits ?? 2)f", $0.price) }
            ?? "—"
        let pct = aQuote?.changePercent ?? gQuote?.changePercent
        let amountText = aQuote.map { StockFmt.marketAmount($0.turnover * 10000) }
            ?? gQuote?.amount.map { StockFmt.marketAmount($0) }
            ?? "—"
        let color = Sem.pnl(pct)

        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(item.name)
                        .font(AppFont.bodySmall.weight(.semibold))
                        .foregroundStyle(Tok.label)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if let g = item.globalInstrument {
                        Text(g.tab.title == "全球指数" ? "全球" : g.tab.title)
                            .font(AppFont.micro)
                            .foregroundStyle(Tok.labelSecondary)
                            .fixedSize()
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(priceText)
                        .font(AppFont.numeric(AppFont.body.weight(.semibold)))
                        .foregroundStyle(color)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    PnlText(value: pct)
                        .font(AppFont.detailSmall)
                        .lineLimit(1)
                }
                Text("成交额 \(amountText)")
                    .font(AppFont.detailSmall.monospacedDigit())
                    .foregroundStyle(Tok.labelSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { openDetail(item) }
            .clickableRow()

            if item.isAShare, let idx = item.marketIndex {
                pinButton(idx)
            } else if let g = item.globalInstrument {
                Button {
                    store.addWatch(code: g.watchCode, name: g.name, group: 1)
                } label: {
                    Image(systemName: "star")
                        .font(AppFont.glyph(12))
                        .foregroundStyle(Tok.labelSecondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("加入自选（\(g.name)）")
            }
        }
        .frame(height: Self.cardContentHeight, alignment: .center)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Tok.cardFill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .strokeBorder(Tok.hairline, lineWidth: 0.5))
        .help(item.isAShare ? "点击查看近 5 日历史分时" : "点击查看全球行情详情")
    }

    private func pinButton(_ idx: MarketIndex) -> some View {
        let pinned = prefs.selected.contains(idx.symbol)
        return Button {
            if let err = prefs.toggle(idx.symbol) {
                ToastCenter.shared.show(err, style: .warning)
            } else {
                ToastCenter.shared.show(pinned ? "已取消固定 \(idx.shortName)" : "已固定 \(idx.shortName) 到看板")
            }
        } label: {
            Image(systemName: pinned ? "pin.fill" : "pin")
                .font(AppFont.glyph(12))
                .foregroundStyle(pinned ? Sem.brand : Tok.labelSecondary)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(pinned ? "取消固定看板指数" : "固定到看板（最多 4 个）")
    }

    private func aQuote(for item: IndexBoardItem) -> StockQuote? {
        guard case .aShare(let symbol) = item.source else { return nil }
        return aQuotes[symbol.lowercased()]
    }

    private func globalQuote(for item: IndexBoardItem) -> GlobalQuote? {
        guard case .global(let secid) = item.source else { return nil }
        return globalQuotes[secid]
    }

    private func openDetail(_ item: IndexBoardItem) {
        if item.isAShare, let idx = item.marketIndex {
            intradayTarget = idx
        } else if let g = item.globalInstrument {
            store.showStockDetail(code: g.watchCode, name: g.name)
        }
    }

    @MainActor
    private func load() async {
        loading = true
        failed = false
        let symbols = IndexBoardCatalog.aShareSymbols
        let instruments = IndexBoardCatalog.globalInstruments
        async let aTask = QuoteAPI.indexes(symbols)
        let gTask = Task.detached(priority: .utility) {
            GlobalMarketSource.fetchQuotes(instruments)
        }
        let a = await aTask
        let g = await gTask.value
        aQuotes = a
        globalQuotes = g
        if !a.isEmpty || !g.isEmpty { updatedAt = Date() }
        loading = false
        failed = a.isEmpty && g.isEmpty
    }
}
