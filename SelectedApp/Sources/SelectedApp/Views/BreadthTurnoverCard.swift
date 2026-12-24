import SwiftUI
import Charts
import SelectedCore

/// 看板右卡：两市成交额分时（今日累计曲线 vs 昨日同时段累计曲线 + 盘中预计全天额）。
///
/// 布局（2026-12-24 调整）：顶部三格「成交额 / 量能 / 昨成交」与左卡「上涨 / 平盘 / 下跌」三格
/// 等宽等高；下方仅保留图例 + 盘中「预计全天」估算（右对齐）+ 折线图；底部只留盘中同期对比。
/// 折线图使用**交易分钟** X 轴（09:30=0、11:30=120、13:00=120、15:00=240），午休不占宽度，
/// 中间刻度合并为 `11:30/13:00`；左右两侧各有紧凑成交额刻度；鼠标悬浮显示竖线、落点与对应时刻数值。
/// 今日 / 昨日用 `series` 显式分系列，昨日线不会被合并或吞掉。
///
/// 数据只展示、不落库，由 `Store.loadBreadthTurnoverIfNeeded()` 在进页 / 切日 / 手动刷新 /
/// 盘中 60s 轮询时补拉。
struct BreadthTurnoverCard: View {
    let store = Store.shared

    /// 图表序列点（交易轴分钟 0…240）。
    private struct ChartPoint: Identifiable {
        let id: String
        let axisMinute: Double
        let amount: Double
        let series: String
    }

    private static let todaySeries = "今日"
    private static let prevSeries = "昨日"
    /// 左右金额刻度列宽（紧凑，避免挤压折线绘图区）。
    private static let yAxisGutter: CGFloat = 38

    /// 当前悬浮的交易轴分钟（0…240）；nil = 鼠标不在图上。
    @State private var hoverAxisMinute: Double?

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 9) {
                // 顶部三格：成交额 / 量能 / 昨成交（从原左卡摘要 6 格移来，与左卡三格同款同高）
                amountsRow
                if let bundle = store.breadthTurnover, let target = bundle.targetDay,
                   !target.points.isEmpty {
                    legendAndEstimateRow(bundle: bundle)
                    turnoverChart(bundle: bundle, target: target)
                    footerRow(bundle: bundle, target: target)
                } else if store.breadthTurnoverFetching {
                    loadingPlaceholder
                } else {
                    emptyState
                }
            }
            // 与左卡等高：EqualHeightRow 传入统一行高提案时铺满卡面（折线随富余高度拉伸）
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(maxHeight: .infinity, alignment: .top)
            .onChange(of: store.breadthTurnover?.targetDate) { _, _ in
                hoverAxisMinute = nil
            }
        }
    }

    // MARK: - 顶部三格

    @ViewBuilder
    private var amountsRow: some View {
        if let s = store.marketBreadth, s.hasCounts {
            BreadthAmountsGrid(snapshot: s, prevAmount: store.marketBreadthPrevAmount)
        } else {
            HStack(spacing: 8) {
                ForEach(0..<3, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Tok.skeleton)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                }
            }
        }
    }

    // MARK: - 图例 + 盘中预计全天

    private func legendAndEstimateRow(bundle: BreadthTurnoverBundle) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            legendItem(color: Sem.brand, dashed: false, label: Self.todaySeries)
            legendItem(color: Tok.labelSecondary, dashed: true, label: Self.prevSeries)
            Spacer(minLength: 8)
            estimateInline(bundle)
        }
        .font(AppFont.detailSmall)
    }

    @ViewBuilder
    private func estimateInline(_ bundle: BreadthTurnoverBundle) -> some View {
        if bundle.isLive, let estimate = bundle.estimate {
            if let full = estimate.fullDayEstimate, full > 0 {
                // 盘中：预计全天成交额（口径见 help；不再用右上角大字块）
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text("预计全天")
                        .foregroundStyle(Tok.labelSecondary)
                    Text(StockFmt.marketAmount(full))
                        .font(AppFont.numeric(AppFont.detail.weight(.semibold)))
                        .foregroundStyle(Tok.label)
                        .monospacedDigit()
                    Text(estimateBasisShort(estimate))
                        .foregroundStyle(Tok.labelSecondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .help(estimateBasisHelp(estimate))
            } else if estimate.elapsedMinutes == 0 {
                // 开盘前：无数据可估，仅轻提示
                Text("开盘前")
                    .foregroundStyle(Tok.labelSecondary)
            }
        }
    }

    private func estimateBasisShort(_ estimate: BreadthTurnoverEstimate) -> String {
        switch estimate.basis {
        case .prevDayRatio: return "· 昨日同期占比"
        case .timeProgress: return "· 时间进度外推"
        case nil: return ""
        }
    }

    private func estimateBasisHelp(_ estimate: BreadthTurnoverEstimate) -> String {
        switch estimate.basis {
        case .prevDayRatio:
            return "预计全天口径：当前累计成交额 ÷ 昨日同一时刻累计成交额 × 昨日全天成交额"
                + "（昨日全天 \(StockFmt.marketAmount(estimate.prevDayFullDay ?? 0))）。盘中估算，仅供参考。"
        case .timeProgress:
            return "预计全天口径：当前累计成交额 × 240 ÷ 已交易分钟数（昨日曲线缺失，时间进度兜底）。盘中估算，仅供参考。"
        case nil:
            return "成交额分时只展示、不进评分。"
        }
    }

    private func legendItem(color: Color, dashed: Bool, label: String) -> some View {
        HStack(spacing: 5) {
            if dashed {
                // 用直线路径画虚线；Capsule 描边的圆角会把短虚线画成几个小色块。
                Canvas { context, size in
                    var path = Path()
                    path.move(to: CGPoint(x: 0, y: size.height / 2))
                    path.addLine(to: CGPoint(x: size.width, y: size.height / 2))
                    context.stroke(path, with: .color(color),
                                   style: StrokeStyle(lineWidth: 1.6, lineCap: .butt, dash: [4, 3]))
                }
                .frame(width: 18, height: 4)
            } else {
                Capsule()
                    .fill(color)
                    .frame(width: 18, height: 3)
            }
            Text(label).foregroundStyle(Tok.labelSecondary)
        }
    }

    // MARK: - 折线图（交易分钟 X 轴 0…240，午休不占宽度）

    private func seriesPoints(_ day: BreadthTurnoverDay?, prefix: String,
                              series: String) -> [ChartPoint] {
        guard let day else { return [] }
        var out: [ChartPoint] = []
        var indexByAxis: [Double: Int] = [:]
        for p in day.points {
            guard let axis = BreadthTurnoverAxis.axisMinute(for: p.time) else { continue }
            let point = ChartPoint(id: "\(prefix)-\(p.time)", axisMinute: axis,
                                   amount: p.amount, series: series)
            if let idx = indexByAxis[axis] {
                // 11:30 与 13:00 落在同一压缩刻度：折线只保留较晚一点，避免同 x 重复点。
                out[idx] = point
            } else {
                indexByAxis[axis] = out.count
                out.append(point)
            }
        }
        return out.sorted { $0.axisMinute < $1.axisMinute }
    }

    /// 悬浮位置的最近点；超出该系列已有范围（如今日尚未走到该时刻）→ nil，不拿末端值冒充。
    private func nearestPoint(at axis: Double, in points: [ChartPoint]) -> ChartPoint? {
        guard let first = points.first, let last = points.last,
              axis >= first.axisMinute - 0.51, axis <= last.axisMinute + 0.51 else { return nil }
        return points.min { abs($0.axisMinute - axis) < abs($1.axisMinute - axis) }
    }

    private func turnoverChart(bundle: BreadthTurnoverBundle, target: BreadthTurnoverDay) -> some View {
        let todayPoints = seriesPoints(target, prefix: "today", series: Self.todaySeries)
        let prevPoints = seriesPoints(bundle.prevDay, prefix: "prev", series: Self.prevSeries)
        let allPoints = todayPoints + prevPoints
        let maxAmount = allPoints.map(\.amount).max() ?? 1
        let yUpper = BreadthTurnoverAxis.niceUpperBound(maxAmount: maxAmount)
        let valueTicks = BreadthTurnoverAxis.valueTicks(maxAmount: maxAmount)
        return VStack(spacing: 2) {
            Chart {
                ForEach(allPoints) { p in
                    LineMark(x: .value("交易分钟", p.axisMinute),
                             y: .value("成交额", p.amount),
                             series: .value("系列", p.series))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(by: .value("系列", p.series))
                        .lineStyle(StrokeStyle(lineWidth: p.series == Self.prevSeries ? 1.5 : 2,
                                               dash: p.series == Self.prevSeries ? [4, 3] : []))
                }
            }
            .chartForegroundStyleScale([
                Self.todaySeries: Sem.brand,
                Self.prevSeries: Tok.labelSecondary,
            ])
            .chartXScale(domain: 0...BreadthTurnoverAxis.totalAxisMinutes)
            .chartYScale(domain: 0...yUpper)
            .chartXAxis {
                AxisMarks(values: BreadthTurnoverAxis.timeTicks.map(\.axisMinute)) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
                }
            }
            .chartYAxis(.hidden)
            .chartLegend(.hidden)
            .chartOverlay { proxy in
                hoverOverlay(proxy: proxy, todayPoints: todayPoints,
                             prevPoints: prevPoints, yUpper: yUpper)
            }
            // 最低 136pt；右卡比左卡矮时由等高行把富余高度给折线图（不留大片卡底空白）
            .frame(minHeight: 136, maxHeight: .infinity)
            .padding(.horizontal, Self.yAxisGutter + 4)
            .padding(.vertical, 4)
            .overlay {
                yAxisOverlay(ticks: valueTicks)
            }
            axisLabelRow
        }
        .onChange(of: target.date) { _, _ in
            hoverAxisMinute = nil
        }
    }

    /// 左右两侧的成交额刻度（底 0 / 中 / 顶），与 Chart 的上下留白（4pt）对齐。
    private func yAxisOverlay(ticks: [BreadthTurnoverValueTick]) -> some View {
        GeometryReader { geo in
            let usable = max(geo.size.height - 8, 0)
            ZStack(alignment: .topLeading) {
                ForEach(ticks, id: \.fraction) { tick in
                    let y = 4 + usable * CGFloat(1 - tick.fraction)
                    Text(tick.label)
                        .font(AppFont.micro.monospacedDigit())
                        .foregroundStyle(Tok.labelSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                        .frame(width: Self.yAxisGutter, alignment: .trailing)
                        .position(x: Self.yAxisGutter / 2, y: y)
                    Text(tick.label)
                        .font(AppFont.micro.monospacedDigit())
                        .foregroundStyle(Tok.labelSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                        .frame(width: Self.yAxisGutter, alignment: .leading)
                        .position(x: geo.size.width - Self.yAxisGutter / 2, y: y)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        .allowsHitTesting(false)
    }

    /// 悬浮交互：竖线 + 两条线各自的落点 + 对应时刻数值；鼠标移出即消失。
    private func hoverOverlay(proxy: ChartProxy,
                              todayPoints: [ChartPoint], prevPoints: [ChartPoint],
                              yUpper: Double) -> some View {
        GeometryReader { geo in
            if let plotFrame = proxy.plotFrame {
                let rect = geo[plotFrame]
                ZStack(alignment: .topLeading) {
                    Rectangle()
                        .fill(Color.clear)
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let location):
                                guard rect.width > 0 else { return }
                                let ratio = min(max((location.x - rect.minX) / rect.width, 0), 1)
                                let snapped = (Double(ratio) * BreadthTurnoverAxis.totalAxisMinutes).rounded()
                                if hoverAxisMinute != snapped { hoverAxisMinute = snapped }
                            case .ended:
                                hoverAxisMinute = nil
                            }
                        }
                    if let axis = hoverAxisMinute {
                        let x = rect.minX + rect.width * CGFloat(axis / BreadthTurnoverAxis.totalAxisMinutes)
                        let today = nearestPoint(at: axis, in: todayPoints)
                        let prev = nearestPoint(at: axis, in: prevPoints)
                        Rectangle()
                            .fill(Tok.stroke)
                            .frame(width: 0.8, height: rect.height)
                            .position(x: x, y: rect.midY)
                        if let p = today {
                            hoverMarker(color: Sem.brand, x: x,
                                        y: yPosition(p.amount, yUpper: yUpper, rect: rect))
                        }
                        if let p = prev {
                            hoverMarker(color: Tok.labelSecondary, x: x,
                                        y: yPosition(p.amount, yUpper: yUpper, rect: rect))
                        }
                        let half: CGFloat = 46
                        let lo = min(rect.minX + half, rect.midX)
                        let hi = max(rect.maxX - half, rect.midX)
                        hoverTooltip(axis: axis, today: today, prev: prev)
                            .position(x: min(max(x, lo), hi), y: rect.minY + 24)
                            .allowsHitTesting(false)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            }
        }
    }

    private func yPosition(_ amount: Double, yUpper: Double, rect: CGRect) -> CGFloat {
        let ratio = yUpper > 0 ? min(max(amount / yUpper, 0), 1) : 0
        return rect.maxY - rect.height * CGFloat(ratio)
    }

    private func hoverMarker(color: Color, x: CGFloat, y: CGFloat) -> some View {
        Circle()
            .fill(color)
            .frame(width: 7, height: 7)
            .overlay(Circle().stroke(Tok.cardFill, lineWidth: 1.5))
            .position(x: x, y: y)
    }

    private func hoverTooltip(axis: Double, today: ChartPoint?, prev: ChartPoint?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(BreadthTurnoverAxis.displayTime(axisMinute: axis))
                .font(AppFont.micro.monospacedDigit())
                .foregroundStyle(Tok.labelSecondary)
            hoverValueRow(color: Sem.brand, label: Self.todaySeries, point: today)
            hoverValueRow(color: Tok.labelSecondary, label: Self.prevSeries, point: prev)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(Tok.cardFill, in: RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(Tok.hairline, lineWidth: 1))
        .fixedSize(horizontal: true, vertical: true)
    }

    private func hoverValueRow(color: Color, label: String, point: ChartPoint?) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 5, height: 5)
            Text(label)
                .foregroundStyle(Tok.labelSecondary)
            Text(point.map { StockFmt.marketAmount($0.amount) } ?? "—")
                .font(AppFont.detailSmall.monospacedDigit().weight(.medium))
                .foregroundStyle(point == nil ? Tok.labelSecondary : Tok.label)
        }
        .font(AppFont.detailSmall)
    }

    /// 自定义 X 轴刻度行：09:30 贴左缘、15:00 贴右缘；午休压缩后 11:30/13:00 只占一个刻度。
    private var axisLabelRow: some View {
        HStack(spacing: 4) {
            Color.clear.frame(width: Self.yAxisGutter)
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .topLeading) {
                    ForEach(BreadthTurnoverAxis.timeTicks, id: \.axisMinute) { tick in
                        let f = tick.axisMinute / BreadthTurnoverAxis.totalAxisMinutes
                        let isFirst = tick.axisMinute == 0
                        let isLast = tick.axisMinute == BreadthTurnoverAxis.totalAxisMinutes
                        let labelW: CGFloat = tick.label.contains("/") ? 70 : 44
                        let align: Alignment = isFirst ? .leading : (isLast ? .trailing : .center)
                        Text(tick.label)
                            .font(AppFont.micro.monospacedDigit())
                            .foregroundStyle(Tok.labelSecondary)
                            .frame(width: labelW, alignment: align)
                            .offset(x: isFirst ? 0 : (isLast ? w - labelW : f * w - labelW / 2))
                    }
                }
            }
            .frame(height: 12)
            Color.clear.frame(width: Self.yAxisGutter)
        }
    }

    // MARK: - 底部同期对比（仅盘中，不重复顶部三格的全天口径）

    @ViewBuilder
    private func footerRow(bundle: BreadthTurnoverBundle, target: BreadthTurnoverDay) -> some View {
        if bundle.isLive, let estimate = bundle.estimate,
           let prevAt = estimate.prevDayAmountAtSameTime, prevAt > 0,
           let cur = target.amount, cur > 0 {
            let pct = (cur - prevAt) / prevAt
            HStack(spacing: 6) {
                Text("昨日同期 \(StockFmt.marketAmount(prevAt))")
                    .foregroundStyle(Tok.labelSecondary)
                Text(String(format: "较昨日同期 %@ %.1f%%", pct >= 0 ? "放量" : "缩量", abs(pct) * 100))
                    .foregroundStyle(Sem.pnl(pct))
                Spacer(minLength: 0)
            }
            .font(AppFont.detailSmall.monospacedDigit())
            .lineLimit(1)
        }
    }

    // MARK: - 空态 / 加载

    private var loadingPlaceholder: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("加载成交额分时…")
                .font(AppFont.detail)
                .foregroundStyle(Tok.labelSecondary)
        }
        .frame(maxWidth: .infinity, minHeight: 120)
    }

    private var emptyState: some View {
        EmptyStateView(icon: "chart.xyaxis.line",
                       title: "暂无成交额分时",
                       hint: "近 5 个交易日可查分时曲线；更早历史日展示库内市场宽度快照",
                       compact: true)
    }
}