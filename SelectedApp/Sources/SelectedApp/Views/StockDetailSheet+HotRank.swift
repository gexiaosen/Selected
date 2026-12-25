import SwiftUI
import SelectedCore

// MARK: - 详情页：热度排名（对齐爱盯盘：区间切换 / 当前排名 / 四项统计 / 人气走势 / 同花顺兜底）

extension StockDetailSheet {

    @ViewBuilder
    var hotRankCard: some View {
        Card("热度排名", subtitle: hotRankSubtitle) {
            if hotRankLoading && hotRankSnapshot == nil {
                researchSkeleton
            } else if hotRankFailed && hotRankSnapshot == nil {
                researchFailure("热度排名加载失败", hint: "东财人气榜与同花顺热榜均暂不可用") {
                    Task { await loadHotRank() }
                }
            } else if let snap = hotRankSnapshot {
                hotRankContent(snap)
            } else {
                Text("该股票暂时没有进入人气榜")
                    .font(AppFont.detail)
                    .foregroundStyle(Tok.labelSecondary)
            }
        }
    }

    private var hotRankSubtitle: String {
        guard let snap = hotRankSnapshot else { return hotRankLoading ? "加载中" : "东财人气榜" }
        if snap.source == .ths { return "同花顺热榜兜底" }
        if let c = snap.current { return "当前第 \(c.rank) 名" }
        return "东财人气榜"
    }

    @ViewBuilder
    private func hotRankContent(_ snap: StockHotRankSnapshot) -> some View {
        let days = snap.history(for: hotRankRange)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                ForEach(StockHotRankRange.allCases) { r in
                    Button {
                        hotRankRange = r
                    } label: {
                        Text(r.title)
                            .font(AppFont.detail.weight(.medium))
                            .padding(.horizontal, 11).padding(.vertical, 5)
                            .background(hotRankRange == r ? AnyShapeStyle(Sem.brand) : AnyShapeStyle(Tok.chip),
                                        in: RoundedRectangle(cornerRadius: 6))
                            .foregroundStyle(hotRankRange == r ? Tok.onAccent : .secondary)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            if let cur = snap.current {
                HStack(spacing: 8) {
                    Text("当前")
                        .font(AppFont.detailSmall)
                        .foregroundStyle(Tok.labelSecondary)
                    Text("第 \(cur.rank) 名")
                        .font(AppFont.detail.weight(.bold))
                        .foregroundStyle(Tok.label)
                    if let chg = cur.rankChange {
                        let text = chg > 0 ? "上升 \(chg)" : (chg < 0 ? "下降 \(abs(chg))" : "持平")
                        let color: Color = chg > 0 ? Sem.up : (chg < 0 ? Sem.down : Tok.labelSecondary)
                        Text(text)
                            .font(AppFont.micro.weight(.semibold))
                            .foregroundStyle(color)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Tok.tint(color, .chip), in: RoundedRectangle(cornerRadius: 4))
                    }
                    if let total = cur.marketAllCount, total > 0 {
                        Text("共 \(total) 只")
                            .font(AppFont.micro)
                            .foregroundStyle(Tok.labelSecondary)
                    }
                    Spacer()
                    if let hot = snap.fallbackHotValue {
                        Text("热度 \(StockFmt.num(hot, digits: 0))")
                            .font(AppFont.micro)
                            .foregroundStyle(Tok.labelSecondary)
                    }
                }
            }
            let stats = hotRankStats(snap, days: days)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 108), spacing: 8)], spacing: 8) {
                researchMetric("最新排名", stats.latest.map { "第 \($0) 名" } ?? "—")
                researchMetric("区间最佳", stats.best.map { "第 \($0) 名" } ?? "—")
                researchMetric("区间平均", stats.average.map { String(format: "%.1f 名", $0) } ?? "—")
                researchMetric("上榜天数", "\(days.count) 天")
            }
            if let c = snap.current, !c.calcTime.isEmpty {
                Text("最近计算：\(c.calcTime)")
                    .font(AppFont.micro.monospacedDigit())
                    .foregroundStyle(Tok.labelSecondary)
            }
            if !days.isEmpty {
                HStack(spacing: 6) {
                    Text("人气排名走势")
                        .font(AppFont.detail.weight(.semibold))
                        .foregroundStyle(Tok.label)
                    Spacer()
                    Text("名次越小越靠前")
                        .font(AppFont.micro)
                        .foregroundStyle(Tok.labelSecondary)
                    if days.map(\.rank).min() ?? 999 <= 30 {
                        Text("· 虚线为 Top 30")
                            .font(AppFont.micro)
                            .foregroundStyle(Sem.warn)
                    }
                }
                HotRankChart(points: days)
                    .frame(height: 220)
                    .background(Tok.sunken, in: RoundedRectangle(cornerRadius: 8))
                    .revealIn(0)
            }
            if snap.source == .ths {
                Text("东方财富人气榜历史暂不可用，当前展示同花顺热榜排名；热榜历史曲线需东财接口恢复后显示。")
                    .font(AppFont.micro)
                    .foregroundStyle(Tok.labelSecondary)
            } else {
                Text("人气榜数据约 120 天历史，排名按交易日计算，名次越小代表人气越高。")
                    .font(AppFont.micro)
                    .foregroundStyle(Tok.labelSecondary)
            }
        }
    }

    private func hotRankStats(_ snap: StockHotRankSnapshot,
                              days: [StockHotRankDay]) -> (latest: Int?, best: Int?, average: Double?) {
        let latest = snap.current?.rank ?? days.last?.rank
        guard !days.isEmpty else { return (latest, nil, nil) }
        let ranks = days.map(\.rank)
        let best = ranks.min()
        let avg = Double(ranks.reduce(0, +)) / Double(ranks.count)
        return (latest, best, avg)
    }

    /// 进入热度页签时按需加载（保留已加载结果；失败可重试）
    func loadHotRank(force: Bool = false) async {
        if !force && hotRankSnapshot != nil { return }
        hotRankLoading = true
        hotRankFailed = false
        let target = code
        let result = await StockHotRankSource.fetch(code: target)
        guard !Task.isCancelled, target == code else { return }
        hotRankSnapshot = result
        hotRankFailed = result == nil
        hotRankLoading = false
    }
}

// MARK: - 人气排名走势（名次越小越靠前，反向 Y 轴 + Top 30 虚线 + 悬停明细）

private struct HotRankChart: View {
    let points: [StockHotRankDay]
    @State private var hoverIndex: Int?

    private let padLeft: CGFloat = 42
    private let padRight: CGFloat = 12
    private let padTop: CGFloat = 16
    private let padBottom: CGFloat = 24

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let lo = points.map(\.rank).min() ?? 1
            let hi = points.map(\.rank).max() ?? 1
            let pad = max(2, Int(Double(max(hi - lo, 1)) * 0.08))
            let minRank = max(1, lo - pad)
            let maxRank = hi + pad
            let plotW = max(1, size.width - padLeft - padRight)
            let plotH = max(1, size.height - padTop - padBottom)
            ZStack(alignment: .topLeading) {
                Canvas { context, canvasSize in
                    let step = niceStep(max(1, (maxRank - minRank) / 4))
                    var tick = ((minRank + step - 1) / step) * step
                    while tick <= maxRank {
                        let y = yPos(tick, minRank: minRank, maxRank: maxRank, plotH: plotH)
                        var grid = Path()
                        grid.move(to: CGPoint(x: padLeft, y: y))
                        grid.addLine(to: CGPoint(x: padLeft + plotW, y: y))
                        context.stroke(grid, with: .color(Tok.hairline), lineWidth: 0.5)
                        context.draw(Text("\(tick)")
                            .font(AppFont.micro)
                            .foregroundStyle(Tok.labelSecondary),
                            at: CGPoint(x: padLeft - 5, y: y), anchor: .trailing)
                        tick += step
                    }
                    if minRank <= 30 && maxRank >= 30 {
                        let y30 = yPos(30, minRank: minRank, maxRank: maxRank, plotH: plotH)
                        var guide = Path()
                        guide.move(to: CGPoint(x: padLeft, y: y30))
                        guide.addLine(to: CGPoint(x: padLeft + plotW, y: y30))
                        context.stroke(guide, with: .color(Sem.warn),
                                       style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        context.draw(Text("Top 30")
                            .font(AppFont.micro)
                            .foregroundStyle(Sem.warn),
                            at: CGPoint(x: padLeft + plotW - 3, y: y30 - 8), anchor: .trailing)
                    }
                    guard points.count > 1 else {
                        if let only = points.first {
                            let x = padLeft + plotW / 2
                            let y = yPos(only.rank, minRank: minRank, maxRank: maxRank, plotH: plotH)
                            context.fill(Path(ellipseIn: CGRect(x: x - 3, y: y - 3, width: 6, height: 6)),
                                         with: .color(Sem.brand))
                        }
                        return
                    }
                    var line = Path()
                    var area = Path()
                    let firstX = padLeft
                    let firstY = yPos(points[0].rank, minRank: minRank, maxRank: maxRank, plotH: plotH)
                    area.move(to: CGPoint(x: firstX, y: padTop + plotH))
                    for (i, p) in points.enumerated() {
                        let x = xPos(i, count: points.count, plotW: plotW)
                        let y = yPos(p.rank, minRank: minRank, maxRank: maxRank, plotH: plotH)
                        if i == 0 { line.move(to: CGPoint(x: x, y: y)) }
                        else { line.addLine(to: CGPoint(x: x, y: y)) }
                        area.addLine(to: CGPoint(x: x, y: y))
                    }
                    let lastX = xPos(points.count - 1, count: points.count, plotW: plotW)
                    area.addLine(to: CGPoint(x: lastX, y: padTop + plotH))
                    area.closeSubpath()
                    context.fill(area, with: .color(Tok.tint(Sem.brand, .block)))
                    context.stroke(line, with: .color(Sem.brand), lineWidth: 1.8)
                    if let idx = hoverIndex, idx >= 0, idx < points.count {
                        let x = xPos(idx, count: points.count, plotW: plotW)
                        let y = yPos(points[idx].rank, minRank: minRank, maxRank: maxRank, plotH: plotH)
                        var vline = Path()
                        vline.move(to: CGPoint(x: x, y: padTop))
                        vline.addLine(to: CGPoint(x: x, y: padTop + plotH))
                        context.stroke(vline, with: .color(Tok.stroke), lineWidth: 0.6)
                        context.fill(Path(ellipseIn: CGRect(x: x - 4, y: y - 4, width: 8, height: 8)),
                                     with: .color(Sem.brand))
                    }
                    let firstLabel = String(points.first?.date.suffix(5) ?? "")
                    let lastLabel = String(points.last?.date.suffix(5) ?? "")
                    let mid = points[points.count / 2]
                    let midLabel = String(mid.date.suffix(5))
                    context.draw(Text(firstLabel).font(AppFont.micro).foregroundStyle(Tok.labelSecondary),
                                 at: CGPoint(x: padLeft, y: size.height - 8), anchor: .leading)
                    context.draw(Text(midLabel).font(AppFont.micro).foregroundStyle(Tok.labelSecondary),
                                 at: CGPoint(x: padLeft + plotW / 2, y: size.height - 8), anchor: .center)
                    context.draw(Text(lastLabel).font(AppFont.micro).foregroundStyle(Tok.labelSecondary),
                                 at: CGPoint(x: padLeft + plotW, y: size.height - 8), anchor: .trailing)
                    _ = firstY
                }
                if let idx = hoverIndex, idx >= 0, idx < points.count {
                    let x = xPos(idx, count: points.count, plotW: plotW)
                    let y = yPos(points[idx].rank, minRank: minRank, maxRank: maxRank, plotH: plotH)
                    let prev = idx > 0 ? points[idx - 1] : nil
                    let delta = prev.map { prev in prev.rank - points[idx].rank }
                    hotRankTooltip(idx: idx, prevDelta: delta)
                        .position(x: min(max(x, 92), size.width - 92),
                                  y: max(36, y - 30))
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let location):
                    let plotW = max(1, size.width - padLeft - padRight)
                    let clamped = min(max(location.x - padLeft, 0), plotW)
                    let ratio = points.count > 1 ? clamped / plotW : 0
                    let idx = Int((ratio * CGFloat(max(points.count - 1, 1))).rounded())
                    hoverIndex = min(max(idx, 0), max(points.count - 1, 0))
                case .ended:
                    hoverIndex = nil
                }
            }
        }
    }

    private func xPos(_ i: Int, count: Int, plotW: CGFloat) -> CGFloat {
        guard count > 1 else { return padLeft + plotW / 2 }
        return padLeft + plotW * CGFloat(i) / CGFloat(count - 1)
    }

    /// 坐标刻度取整：跨度大时用 10 / 20 / 25 / 50 / 100，避免出现 6 / 33 / 60 这类零碎刻度。
    private func niceStep(_ raw: Int) -> Int {
        let candidates = [1, 2, 5, 10, 20, 25, 50, 100, 200]
        return candidates.first { $0 >= raw } ?? max(1, raw)
    }

    private func yPos(_ rank: Int, minRank: Int, maxRank: Int, plotH: CGFloat) -> CGFloat {
        let span = CGFloat(max(maxRank - minRank, 1))
        return padTop + plotH * CGFloat(rank - minRank) / span
    }

    @ViewBuilder
    private func hotRankTooltip(idx: Int, prevDelta: Int?) -> some View {
        let p = points[idx]
        VStack(alignment: .leading, spacing: 2) {
            Text(p.date)
                .font(AppFont.detail)
                .foregroundStyle(Tok.labelSecondary)
            Text("排名：第 \(p.rank) 名")
                .font(AppFont.bodySmall.weight(.semibold))
                .foregroundStyle(Tok.label)
            if let d = prevDelta {
                let text = d > 0 ? "较前一交易日升 \(d) 名"
                    : (d < 0 ? "较前一交易日降 \(abs(d)) 名" : "与前一交易日持平")
                Text(text)
                    .font(AppFont.detail)
                    .foregroundStyle(d > 0 ? Sem.up : (d < 0 ? Sem.down : Tok.labelSecondary))
            } else {
                Text("区间首个交易日")
                    .font(AppFont.detail)
                    .foregroundStyle(Tok.labelSecondary)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(Tok.cardFill, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Tok.hairline, lineWidth: 1))
    }
}
