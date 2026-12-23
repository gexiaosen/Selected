import SwiftUI
import SelectedCore

// MARK: - 详情页：涨停分析（对齐爱盯盘 limit：同花顺涨停池按交易日回看 20 / 40 / 60 日）

extension StockDetailSheet {

    @ViewBuilder
    var limitAnalysisTab: some View {
        if limitHistoryLoading && limitHistoryPoints.isEmpty {
            Card("涨停分析", subtitle: "加载最近 \(limitHistoryDays) 个交易日") { researchSkeleton }
        } else if limitHistoryFailed && limitHistoryPoints.isEmpty {
            Card("涨停分析", subtitle: "同花顺涨停池") {
                researchFailure("涨停分析未取到", hint: "同花顺交易日 / 涨停池接口暂不可用或返回异常") {
                    Task { await loadLimitHistory(force: true) }
                }
            }
        } else {
            limitAnalysisCard
        }
    }

    @ViewBuilder
    private var limitAnalysisCard: some View {
        let points = limitHistoryPoints
        let latest = points.first
        let maxBoards = points.map(\.boards).max() ?? 1
        Card("涨停分析", subtitle: limitAnalysisSubtitle(points)) {
            VStack(alignment: .leading, spacing: 10) {
                if points.isEmpty {
                    Text("近 \(limitHistoryDays) 个交易日没有涨停记录")
                        .font(AppFont.detail)
                        .foregroundStyle(Tok.labelSecondary)
                } else if let latest {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .center, spacing: 8) {
                            Text("最近一次涨停")
                                .font(AppFont.detail.weight(.semibold))
                                .foregroundStyle(Tok.label)
                            Text(latest.date)
                                .font(AppFont.detailSmall.monospacedDigit())
                                .foregroundStyle(Tok.labelSecondary)
                            limitBoardBadge(latest.boardsText, boards: latest.boards)
                            if !latest.limitType.isEmpty { limitTypeBadge(latest.limitType) }
                            Spacer()
                        }
                        Text(latest.reason)
                            .font(AppFont.detail)
                            .foregroundStyle(Tok.label)
                            .fixedSize(horizontal: false, vertical: true)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 102), spacing: 8)], spacing: 8) {
                            researchMetric("收盘价", latest.price.map { StockFmt.price($0, code: code) } ?? "—")
                            researchMetric("涨跌幅", latest.pct.map { String(format: "%+.2f%%", $0) } ?? "—",
                                           color: Sem.pnl(latest.pct))
                            researchMetric("换手率", latest.turnoverRate.map { String(format: "%.2f%%", $0) } ?? "—")
                            researchMetric("流通市值", latest.marketValue.map { StockFmt.compact($0) } ?? "—")
                            researchMetric("封单额", StockFmt.compact(latest.sealMoney))
                            researchMetric("首封时间", latest.firstLimitTime.isEmpty ? "—" : latest.firstLimitTime)
                            researchMetric("最后封板", latest.lastLimitTime.isEmpty ? "—" : latest.lastLimitTime)
                            researchMetric("涨停次数", "\(points.count) 次")
                            researchMetric("最高连板", "\(maxBoards) 板")
                        }
                    }
                    Divider().overlay(Tok.hairline)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("历史封单与连板高度")
                            .font(AppFont.detailSmall.weight(.semibold))
                            .foregroundStyle(Tok.labelSecondary)
                        LimitUpHistoryChart(points: points)
                            .frame(height: 76)
                        HStack {
                            Text(points.first?.date ?? "")
                            Spacer()
                            Text(points.last?.date ?? "")
                        }
                        .font(AppFont.micro.monospacedDigit())
                        .foregroundStyle(Tok.labelSecondary)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(points.enumerated()), id: \.offset) { idx, p in
                            limitHistoryRow(p)
                            if idx < points.count - 1 {
                                Rectangle().fill(Tok.hairline).frame(height: 0.5)
                            }
                        }
                    }
                }
                HStack(spacing: 8) {
                    if limitHistoryMoreFailed && !limitHistoryLoading {
                        Text("加载更多失败，可重试")
                            .font(AppFont.micro)
                            .foregroundStyle(Tok.labelSecondary)
                    }
                    Spacer()
                    if limitHistoryDays < 60 {
                        Button(limitHistoryLoading ? "加载中…" : "查看更多交易日（每次多回看 20 个交易日）") {
                            Task { await loadLimitHistory(more: true) }
                        }
                        .btnSecondary()
                        .controlSize(.small)
                        .disabled(limitHistoryLoading)
                    } else {
                        Text("已回看最近 60 个交易日")
                            .font(AppFont.micro)
                            .foregroundStyle(Tok.labelSecondary)
                    }
                }
                CaliberTip(text: "数据来自同花顺涨停池与交易日接口：逐日筛选该股涨停记录（最近 \(limitHistoryDays) 个交易日，最多 60 日）；"
                           + "封单额为涨停封单金额；连板高度按 high_days_value / 65536 解码；首封 / 最后封板时间为北京时间。"
                           + "", title: "涨停分析口径")
            }
        }
    }

    private func limitAnalysisSubtitle(_ points: [LimitUpHistoryPoint]) -> String {
        if limitHistoryLoading { return "加载最近 \(limitHistoryDays) 个交易日" }
        guard let latest = points.first else { return "最近 \(limitHistoryDays) 个交易日 · 无涨停记录" }
        return "最近 \(limitHistoryDays) 个交易日 · 涨停 \(points.count) 次 · 最新 \(latest.date)"
    }

    private func limitBoardBadge(_ text: String, boards: Int) -> some View {
        Text(text.isEmpty ? "\(boards)板" : text)
            .font(AppFont.micro.weight(.semibold))
            .foregroundStyle(Sem.up)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Tok.tint(Sem.up, .chip), in: RoundedRectangle(cornerRadius: 5))
    }

    private func limitTypeBadge(_ text: String) -> some View {
        Text(text)
            .font(AppFont.micro.weight(.medium))
            .foregroundStyle(Sem.info)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Tok.tint(Sem.info, .chip), in: RoundedRectangle(cornerRadius: 5))
    }

    @ViewBuilder
    private func limitHistoryRow(_ p: LimitUpHistoryPoint) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(p.date)
                    .font(AppFont.detailSmall.monospacedDigit().weight(.medium))
                    .foregroundStyle(Tok.label)
                limitBoardBadge(p.boardsText, boards: p.boards)
                if !p.limitType.isEmpty { limitTypeBadge(p.limitType) }
                Spacer()
                Text("封单 " + StockFmt.compact(p.sealMoney))
                    .font(AppFont.detailSmall.monospacedDigit())
                    .foregroundStyle(Tok.labelSecondary)
                if let pct = p.pct {
                    Text(String(format: "%+.2f%%", pct))
                        .font(AppFont.detailSmall.monospacedDigit().weight(.medium))
                        .foregroundStyle(Sem.up)
                }
            }
            Text(p.reason)
                .font(AppFont.detailSmall)
                .foregroundStyle(Tok.labelSecondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                if let price = p.price {
                    Text("收盘 " + StockFmt.price(price, code: code))
                }
                if let t = p.turnoverRate {
                    Text("换手 " + String(format: "%.2f%%", t))
                }
                if let mv = p.marketValue {
                    Text("流通市值 " + StockFmt.compact(mv))
                }
                Spacer()
                if !p.firstLimitTime.isEmpty {
                    Text("首封 " + p.firstLimitTime)
                }
            }
            .font(AppFont.micro.monospacedDigit())
            .foregroundStyle(Tok.labelSecondary)
        }
        .padding(.vertical, 7)
    }

    // MARK: - 取数

    /// 涨停分析按需加载；`more` 每次多回看 20 个交易日，最多 60 日。
    func loadLimitHistory(force: Bool = false, more: Bool = false) async {
        guard !limitHistoryLoading else { return }
        if !force && !more && !limitHistoryPoints.isEmpty { return }
        let targetDays: Int
        if more {
            targetDays = min(60, limitHistoryDays + 20)
        } else {
            targetDays = max(20, min(60, limitHistoryDays))
        }
        limitHistoryLoading = true
        limitHistoryFailed = false
        limitHistoryMoreFailed = false
        let target = code
        let fetched = await Task.detached(priority: .utility) {
            LimitUpHistorySource.fetch(code: target, limit: targetDays)
        }.value
        guard !Task.isCancelled, target == code else {
            limitHistoryLoading = false
            return
        }
        if let fetched {
            limitHistoryDays = targetDays
            limitHistoryPoints = fetched
            limitHistoryFailed = false
        } else if limitHistoryPoints.isEmpty {
            limitHistoryFailed = true
        } else {
            limitHistoryMoreFailed = true
        }
        limitHistoryLoading = false
    }
}

// MARK: - 历史封单 / 连板高度组合图（柱 = 封单额，线 = 连板高度）

private struct LimitUpHistoryChart: View {
    let points: [LimitUpHistoryPoint]

    var body: some View {
        GeometryReader { geo in
            Canvas { context, size in
                guard !points.isEmpty else { return }
                let slot = size.width / CGFloat(points.count)
                let barW = min(18, max(3, slot * 0.5))
                let maxSeal = max(1, points.map(\.sealMoney).max() ?? 1)
                let maxBoards = max(1, points.map(\.boards).max() ?? 1)
                let chartH = size.height - 4
                var grid = Path()
                for i in 0..<3 {
                    let y = 2 + chartH * CGFloat(i) / 2
                    grid.move(to: CGPoint(x: 0, y: y))
                    grid.addLine(to: CGPoint(x: size.width, y: y))
                }
                context.stroke(grid, with: .color(Tok.hairline), lineWidth: 0.6)
                var line = Path()
                for (idx, p) in points.enumerated() {
                    let cx = slot * (CGFloat(idx) + 0.5)
                    let h = max(2, chartH * CGFloat(p.sealMoney / maxSeal) * 0.78)
                    let rect = CGRect(x: cx - barW / 2, y: size.height - h, width: barW, height: h)
                    context.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(Tok.tint(Sem.brand, .strong)))
                    let y = 2 + chartH * (1 - CGFloat(p.boards) / CGFloat(maxBoards))
                    let pt = CGPoint(x: cx, y: y)
                    if idx == 0 { line.move(to: pt) } else { line.addLine(to: pt) }
                    let dot = Path(ellipseIn: CGRect(x: pt.x - 2.5, y: pt.y - 2.5, width: 5, height: 5))
                    context.fill(dot, with: .color(Sem.warn))
                }
                context.stroke(line, with: .color(Sem.warn), style: StrokeStyle(lineWidth: 1.4, lineJoin: .round))
            }
        }
    }
}
