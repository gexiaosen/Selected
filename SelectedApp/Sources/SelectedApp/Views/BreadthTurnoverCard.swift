import SwiftUI
import Charts
import SelectedCore

/// 看板右卡：两市成交额分时（今日累计曲线 vs 昨日同时段累计曲线 + 盘中预计全天额）。
///
/// 布局（2026-12-23 调整）：顶部三格「成交额 / 量能 / 昨成交」与左卡「上涨 / 平盘 / 下跌」三格
/// 等宽等高；下方仅保留图例 + 盘中「预计全天」估算（右对齐）+ 折线图；底部只留盘中同期对比。
/// 折线图使用数值 X 轴（09:30=570 … 15:00=900）铺满整卡宽度，起点贴左边缘；今日 / 昨日用
/// `series` 显式分系列，昨日线不会被合并或吞掉。
///
/// 数据只展示、不落库，由 `Store.loadBreadthTurnoverIfNeeded()` 在进页 / 切日 / 手动刷新 /
/// 盘中 60s 轮询时补拉。
struct BreadthTurnoverCard: View {
    let store = Store.shared

    /// 图表序列点（今日 / 昨日两条线）。
    private struct ChartPoint: Identifiable {
        let id: String
        let minute: Double
        let amount: Double
        let series: String
    }

    private static let todaySeries = "今日"
    private static let prevSeries = "昨日"
    /// 交易时段（分钟数）：09:30 = 570，15:00 = 900。
    private static let sessionStartMinute: Double = 570
    private static let sessionEndMinute: Double = 900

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
                Capsule()
                    .stroke(color, style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
                    .frame(width: 16, height: 3)
            } else {
                Capsule()
                    .fill(color)
                    .frame(width: 16, height: 3)
            }
            Text(label).foregroundStyle(Tok.labelSecondary)
        }
    }

    // MARK: - 折线图（数值 X 轴铺满 09:30–15:00 全宽）

    /// "HH:mm" → 当日分钟数（09:30 → 570，15:00 → 900）。
    private func minuteValue(_ time: String) -> Double? {
        let parts = time.split(separator: ":")
        guard parts.count >= 2, let h = Int(parts[0]), let m = Int(parts[1]) else { return nil }
        return Double(h * 60 + m)
    }

    private func timeLabel(_ minute: Double) -> String {
        let total = Int(minute)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    private func turnoverChart(bundle: BreadthTurnoverBundle, target: BreadthTurnoverDay) -> some View {
        let todayPoints: [ChartPoint] = target.points.compactMap { p in
            guard let m = minuteValue(p.time) else { return nil }
            return ChartPoint(id: "today-\(p.time)", minute: m, amount: p.amount,
                              series: Self.todaySeries)
        }
        let prevPoints: [ChartPoint] = (bundle.prevDay?.points ?? []).compactMap { p in
            guard let m = minuteValue(p.time) else { return nil }
            return ChartPoint(id: "prev-\(p.time)", minute: m, amount: p.amount,
                              series: Self.prevSeries)
        }
        let allPoints = todayPoints + prevPoints
        let maxAmount = allPoints.map(\.amount).max() ?? 1
        let yUpper = max(maxAmount * 1.06, 1)
        return VStack(spacing: 2) {
            Chart {
                ForEach(allPoints) { p in
                    LineMark(x: .value("时间", p.minute),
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
            .chartXScale(domain: Self.sessionStartMinute...Self.sessionEndMinute)
            .chartYScale(domain: 0...yUpper)
            .chartXAxis {
                // 只画网格线；刻度文字用下方自定义行贴齐左右边缘（原生轴标签在
                // 15:00 边界处会被自动裁掉，2026-12-23 快照实测只剩 09:30/11:30/13:00）。
                AxisMarks(values: [570.0, 690.0, 780.0, 900.0]) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
                }
            }
            .chartYAxis(.hidden)
            .chartLegend(.hidden)
            // 最低 136pt；右卡比左卡矮时由等高行把富余高度给折线图（不留大片卡底空白）
            .frame(minHeight: 136, maxHeight: .infinity)
            axisLabelRow
        }
    }

    /// 自定义 X 轴刻度行：09:30 贴左缘、15:00 贴右缘，11:30 / 13:00 按分钟比例定位。
    private var axisLabelRow: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let ticks: [Double] = [570, 690, 780, 900]
            ZStack(alignment: .topLeading) {
                ForEach(ticks, id: \.self) { m in
                    let f = (m - Self.sessionStartMinute)
                        / (Self.sessionEndMinute - Self.sessionStartMinute)
                    let align: Alignment = m == 570 ? .leading : (m == 900 ? .trailing : .center)
                    Text(timeLabel(m))
                        .font(AppFont.micro)
                        .foregroundStyle(Tok.labelSecondary)
                        .frame(width: 44, alignment: align)
                        .offset(x: f * w - (m == 570 ? 0 : (m == 900 ? 44 : 22)))
                }
            }
        }
        .frame(height: 12)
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