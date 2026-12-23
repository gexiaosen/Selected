import SwiftUI
import SelectedCore

// MARK: - 详情页：板块分析（对齐爱盯盘：行业 hero / 涨跌家数环图 / 概念前10条形图 / 概念网格 / 地域胶囊）

/// 概念默认折叠阈值（对齐爱盯盘 E=12；超过后显示「展开全部」）
private let boardConceptCollapsedLimit = 12

extension StockDetailSheet {

    /// 所属板块分析：行业链 / 概念 / 地域 + 板块行情。
    ///
    /// 数据链路：腾讯 `jiankuang` 公司概况 → 东财 F10 `ssbk` 映射板块代码 → 东财 `ulist` 批量行情；
    /// 东财缺行情时用腾讯板块排行（行业 / 概念 / 地域全量）按名称兜底，保证展开全部也有数据。
    @ViewBuilder
    var boardAnalysisCard: some View {
        Card("板块分析", subtitle: "行业 · 概念 · 地域") {
            if let a = boardAnalysis {
                if a.industries.isEmpty && a.concepts.isEmpty && a.areas.isEmpty {
                    Text("该标的没有板块归属数据（仅 A 股个股支持）")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        boardHero(a)
                        if !a.concepts.isEmpty {
                            boardConceptBars(a)
                        }
                        if !a.concepts.isEmpty {
                            HStack(spacing: 6) {
                                boardSectionTitle("关联概念")
                                Text("\(a.concepts.count)")
                                    .font(AppFont.micro)
                                    .foregroundStyle(Tok.labelSecondary)
                                Spacer(minLength: 8)
                                if a.concepts.count > boardConceptCollapsedLimit {
                                    Button(boardAnalysisExpanded
                                           ? "收起"
                                           : "展开全部 \(a.concepts.count) 个") {
                                        boardAnalysisExpanded.toggle()
                                    }
                                    .btnSecondary()
                                    .controlSize(.mini)
                                }
                            }
                            boardGrid(visibleBoardConcepts(a))
                                .revealIn(1)
                        }
                        if !a.areas.isEmpty {
                            boardSectionTitle("地域板块")
                            boardAreaPills(a.areas)
                                .revealIn(2)
                        }
                        Text("行业、概念与涨跌幅暂不可用时自动切换备用数据源。")
                            .font(AppFont.micro)
                            .foregroundStyle(Tok.labelSecondary)
                        CaliberTip(text: "板块归属来自腾讯自选股公司概况（行业链 / 概念 / 地域），"
                                   + "板块行情来自东财板块快照（涨跌幅 / 主力净额 / 涨跌家数）；"
                                   + "东财缺行情时按名称回退腾讯板块排行（行业 / 概念 / 地域全量）。"
                                   + "已过滤「融资融券 / 深股通 / MSCI」等风格指数类伪概念。"
                                   + "点有东财代码的板块可在「板块热度」页查看其成份。",
                                   title: "板块分析口径")
                    }
                }
            } else if boardAnalysisLoading {
                VStack(alignment: .leading, spacing: 8) {
                    RoundedRectangle(cornerRadius: 6).fill(Tok.skeleton).frame(height: 84)
                    RoundedRectangle(cornerRadius: 6).fill(Tok.skeleton).frame(height: 74)
                }
            } else {
                Text("暂无板块归属数据（仅 A 股个股支持）")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: 行业 hero

    @ViewBuilder
    private func boardHero(_ a: StockBoardAnalysis) -> some View {
        if let primary = a.primaryIndustry ?? a.industries.last {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 5) {
                    Text("所属行业")
                        .font(AppFont.detailSmall.weight(.medium))
                        .foregroundStyle(Tok.labelSecondary)
                    Spacer()
                    if let net = primary.mainNet {
                        Text("主力 " + StockFmt.signedFlowYi(net))
                            .font(AppFont.micro)
                            .foregroundStyle(Sem.pnl(net))
                    }
                }
                if !a.parentIndustries.isEmpty {
                    Text((a.parentIndustries.map(\.name) + [primary.name]).joined(separator: " › "))
                        .font(AppFont.detailSmall)
                        .foregroundStyle(Tok.labelSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(primary.name)
                            .font(AppFont.display(20, weight: .bold))
                            .foregroundStyle(Tok.label)
                            .lineLimit(1)
                        HStack(spacing: 8) {
                            if let pct = primary.changePct {
                                Text(String(format: "%+.2f%%", pct))
                                    .font(AppFont.numeric(AppFont.body.weight(.bold)))
                                    .foregroundStyle(Sem.pnl(pct))
                            } else {
                                Text("—").font(AppFont.body).foregroundStyle(Tok.labelSecondary)
                            }
                            if let up = primary.upCount, let down = primary.downCount {
                                Text("\(up) 涨 / \(down) 跌")
                                    .font(AppFont.detailSmall)
                                    .foregroundStyle(Tok.labelSecondary)
                            }
                        }
                    }
                    Spacer(minLength: 8)
                    if let up = primary.upCount, let down = primary.downCount, up + down > 0 {
                        BoardBreadthRing(up: up, down: down)
                            .frame(width: 58, height: 58)
                    }
                }
                if let up = primary.upCount, let down = primary.downCount, up + down > 0 {
                    HStack(spacing: 12) {
                        boardLegend("上涨 \(up)", color: Sem.up)
                        boardLegend("下跌 \(down)", color: Sem.down)
                        Spacer()
                    }
                }
            }
            .padding(11)
            .background(Tok.sunken, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Tok.hairline, lineWidth: 1))
            .revealIn(0)
        }
    }

    private func boardLegend(_ text: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(AppFont.micro).foregroundStyle(Tok.labelSecondary)
        }
    }

    // MARK: 概念前 10 横向条形图

    @ViewBuilder
    private func boardConceptBars(_ a: StockBoardAnalysis) -> some View {
        let top = Array(a.concepts
            .filter { $0.changePct != nil }
            .sorted { abs($0.changePct ?? 0) > abs($1.changePct ?? 0) }
            .prefix(10))
            .sorted { ($0.changePct ?? 0) < ($1.changePct ?? 0) }
        if !top.isEmpty {
            VStack(alignment: .leading, spacing: 7) {
                boardSectionTitle("关联概念表现")
                let maxAbs = max(0.01, top.map { abs($0.changePct ?? 0) }.max() ?? 1)
                VStack(spacing: 5) {
                    ForEach(top) { item in
                        boardBarRow(item, maxAbs: maxAbs)
                    }
                }
                .revealIn(0)
            }
        }
    }

    @ViewBuilder
    private func boardBarRow(_ item: StockBoardQuote, maxAbs: Double) -> some View {
        let pct = item.changePct ?? 0
        let ratio = min(1.0, abs(pct) / maxAbs)
        let color = Sem.pnl(pct)
        let row = HStack(spacing: 7) {
            Text(item.name)
                .font(AppFont.detailSmall)
                .foregroundStyle(Tok.label)
                .lineLimit(1)
                .frame(width: 92, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: pct >= 0 ? .leading : .trailing) {
                    RoundedRectangle(cornerRadius: 4).fill(Tok.chip)
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Tok.tint(color, .strong))
                        .frame(width: max(4, geo.size.width * ratio))
                }
            }
            .frame(height: 12)
            Text(String(format: "%+.2f%%", pct))
                .font(AppFont.micro.monospacedDigit())
                .foregroundStyle(color)
                .frame(width: 58, alignment: .trailing)
        }
        .frame(height: 18)
        .contentShape(Rectangle())
        if item.code.isEmpty {
            row
        } else {
            Button {
                openBoard(item)
            } label: {
                row
            }
            .buttonStyle(.plain)
            .help("在板块热度中查看「\(item.name)」的成份")
        }
    }

    // MARK: 版式

    private func boardSectionTitle(_ text: String) -> some View {
        Text(text)
            .font(AppFont.detail.weight(.medium))
            .foregroundStyle(Tok.labelSecondary)
    }

    private func boardGrid(_ items: [StockBoardQuote]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 6)], spacing: 6) {
            ForEach(items) { item in
                BoardQuoteCell(item: item) { tapped in
                    openBoard(tapped)
                }
            }
        }
    }

    private func boardAreaPills(_ items: [StockBoardQuote]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 6)], spacing: 6) {
            ForEach(items) { item in
                let content = HStack(spacing: 6) {
                    Text(item.name)
                        .font(AppFont.detailSmall.weight(.medium))
                        .foregroundStyle(Tok.label)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    if let pct = item.changePct {
                        Text(String(format: "%+.2f%%", pct))
                            .font(AppFont.micro.monospacedDigit())
                            .foregroundStyle(Sem.pnl(pct))
                    }
                }
                .padding(.horizontal, 9).padding(.vertical, 6)
                .background(Tok.chip, in: Capsule())
                .contentShape(Capsule())
                if item.code.isEmpty {
                    content
                } else {
                    Button { openBoard(item) } label: { content }
                        .buttonStyle(.plain)
                        .help("在板块热度中查看「\(item.name)」的成份")
                }
            }
        }
    }

    /// 概念：带「涨停」标签的优先，其次按涨跌幅降序（无行情的排最后）；折叠时只留前 N 个
    private func visibleBoardConcepts(_ a: StockBoardAnalysis) -> [StockBoardQuote] {
        let sorted = a.concepts.sorted { lhs, rhs in
            let lt = lhs.tag.isEmpty ? 0 : 1
            let rt = rhs.tag.isEmpty ? 0 : 1
            if lt != rt { return lt > rt }
            return (lhs.changePct ?? -999) > (rhs.changePct ?? -999)
        }
        return boardAnalysisExpanded
            ? sorted
            : Array(sorted.prefix(boardConceptCollapsedLimit))
    }

    // MARK: 动作

    /// 点板块 → 关详情、切到「板块热度」页并选中该板块（与看板「领涨板块」同一通道 `BoardRoute`）。
    private func openBoard(_ item: StockBoardQuote) {
        let code = item.code
        guard !code.isEmpty else { return }
        Store.shared.closeStockDetail()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(280))
            BoardRoute.pendingCode = code
            Page.select(.board)
        }
    }

    // MARK: 取数

    func loadBoardAnalysis() async {
        boardAnalysisLoading = true
        let target = code
        let result = await Task.detached(priority: .utility) {
            StockBoardSource.fetch(target)
        }.value
        guard !Task.isCancelled, target == code else { return }
        boardAnalysis = result
        boardAnalysisLoading = false
    }
}

// MARK: - 涨跌家数环图

private struct BoardBreadthRing: View {
    let up: Int
    let down: Int

    var body: some View {
        let total = max(1, up + down)
        let upRatio = CGFloat(up) / CGFloat(total)
        ZStack {
            ZStack {
                Circle()
                    .trim(from: upRatio, to: 1)
                    .stroke(Sem.down, style: StrokeStyle(lineWidth: 8, lineCap: .butt))
                Circle()
                    .trim(from: 0, to: upRatio)
                    .stroke(Sem.up, style: StrokeStyle(lineWidth: 8, lineCap: .butt))
            }
            .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text(String(format: "%.0f%%", upRatio * 100))
                    .font(AppFont.micro.weight(.bold))
                    .foregroundStyle(Sem.up)
                Text("上涨")
                    .font(AppFont.micro)
                    .foregroundStyle(Tok.labelSecondary)
            }
        }
    }
}

// MARK: - 概念卡（名称 + 标签 + 涨跌幅 + 涨跌家数 / 主力净额）

private struct BoardQuoteCell: View {
    let item: StockBoardQuote
    let onTap: (StockBoardQuote) -> Void

    @State private var hover = false

    var body: some View {
        if item.code.isEmpty {
            content
        } else {
            Button {
                onTap(item)
            } label: {
                content
            }
            .buttonStyle(.plain)
            .onHover { hover = $0 }
            .help("在板块热度中查看「\(item.name)」的成份")
        }
    }

    private var content: some View {
        HStack(alignment: .center, spacing: 6) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(item.name)
                        .font(AppFont.bodySmall.weight(.medium))
                        .foregroundStyle(Tok.label)
                        .lineLimit(1)
                    if !item.tag.isEmpty {
                        Text(formattedTag)
                            .font(AppFont.micro.weight(.semibold))
                            .foregroundStyle(Sem.warn)
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(Tok.tint(Sem.warn), in: RoundedRectangle(cornerRadius: 4))
                            .help(item.tag)
                    }
                }
                Text(footnote)
                    .font(AppFont.detailSmall)
                    .foregroundStyle(Tok.labelSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: 4)
            if let pct = item.changePct {
                Text(String(format: "%+.2f%%", pct))
                    .font(AppFont.numeric(AppFont.bodySmall.weight(.semibold)))
                    .foregroundStyle(Sem.pnl(pct))
                    .lineLimit(1)
            } else {
                Text("—")
                    .font(AppFont.bodySmall)
                    .foregroundStyle(Tok.labelSecondary)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(hover && !item.code.isEmpty ? Tok.row : Tok.sunken,
                    in: RoundedRectangle(cornerRadius: 8))
        .contentShape(RoundedRectangle(cornerRadius: 8))
    }

    /// 标签对齐爱盯盘：`涨停15` → `涨停 15`
    private var formattedTag: String {
        if item.tag.hasPrefix("涨停"), item.tag.count > 2 {
            return "涨停 " + item.tag.dropFirst(2)
        }
        return item.tag
    }

    /// 副行：涨跌家数 + 主力净额（都没有 → 「—」）
    private var footnote: String {
        guard item.hasQuote else { return "无板块行情" }
        var parts: [String] = []
        if let up = item.upCount, let down = item.downCount { parts.append("\(up)↑ \(down)↓") }
        if let net = item.mainNet, net != 0 { parts.append("主力 " + StockFmt.signedFlowYi(net)) }
        return parts.isEmpty ? "—" : parts.joined(separator: "\n")
    }
}
