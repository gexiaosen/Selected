import SwiftUI
import SelectedCore

/// 涨跌分布页（独立页面）：市场摘要 6 格 + 上涨占比 + 11 档涨跌分布 + 涨跌停概览。
/// 与看板同源（`Store.marketBreadth` / `Store.breadthDistribution`），点击涨跌停指标跳涨跌停榜。
struct BreadthView: View {
    let store = Store.shared
    @State private var refreshToken = 0

    var body: some View {
        VStack(spacing: 0) {
            PageActionBar {
                DateChip()
                RefreshButton(isBusy: store.breadthDistributionFetching || store.marketBreadthFetching) {
                    store.loadBreadthDistributionIfNeeded(force: true)
                    store.loadMarketBreadthIfNeeded(force: true)
                    store.loadPreviousBreadthIfNeeded(force: true)
                    refreshToken += 1
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let s = store.marketBreadth, s.hasCounts {
                        summaryCard(s)
                        distributionCard
                        limitCard(s)
                    } else if store.marketBreadthFetching {
                        Card("涨跌分布") {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("加载市场宽度…")
                                    .font(AppFont.body)
                                    .foregroundStyle(Tok.labelSecondary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 140)
                        }
                    } else {
                        Card("涨跌分布") {
                            EmptyStateView(icon: "chart.bar.xaxis",
                                           title: "暂无涨跌分布数据",
                                           hint: "交易时段自动刷新；也可点右上角刷新重试")
                        }
                    }
                }
                .padding(16)
            }
        }
        .task {
            store.loadBreadthDistributionIfNeeded()
            store.loadMarketBreadthIfNeeded()
            store.loadPreviousBreadthIfNeeded()
        }
        .task(id: store.marketBreadth?.date ?? "") {
            store.loadPreviousBreadthIfNeeded()
        }
    }

    private func summaryCard(_ s: MarketBreadthSnapshot) -> some View {
        Card("市场概览", subtitle: subtitle(s)) {
            VStack(alignment: .leading, spacing: 10) {
                BreadthSummaryGrid(snapshot: s, prevAmount: store.marketBreadthPrevAmount)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("上涨占比")
                            .font(AppFont.detailSmall)
                            .foregroundStyle(Tok.labelSecondary)
                        Spacer()
                        Text(String(format: "%.1f%%", s.upRatio * 100))
                            .font(AppFont.detailSmall.monospacedDigit())
                            .foregroundStyle(Tok.label)
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Tok.sunken)
                            Capsule().fill(Sem.up)
                                .frame(width: max(4, geo.size.width * CGFloat(s.upRatio)))
                        }
                    }
                    .frame(height: 6)
                }
            }
        }
    }

    private var distributionCard: some View {
        Card("涨跌分布 · 11 档", subtitle: distributionSubtitle) {
            if store.isDashboardToday, let d = store.breadthDistribution {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text("跌 \(d.down)")
                            .foregroundStyle(Sem.down)
                        Spacer()
                        Text("平 \(d.flat)")
                            .foregroundStyle(Tok.labelSecondary)
                        Spacer()
                        Text("涨 \(d.up)")
                            .foregroundStyle(Sem.up)
                    }
                    .font(AppFont.detailSmall.monospacedDigit())
                    VStack(spacing: 5) {
                        ForEach(d.buckets) { b in
                            bucketRow(b, maxCount: d.maxCount)
                        }
                    }
                }
            } else if store.breadthDistributionFetching {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("加载涨跌分布…")
                        .font(AppFont.detail)
                        .foregroundStyle(Tok.labelSecondary)
                }
                .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                EmptyStateView(icon: "chart.bar.xaxis",
                               title: "11 档分布仅当日实时",
                               hint: store.isDashboardToday ? "数据源暂不可用，可稍后刷新" : "历史日只展示库内市场宽度快照",
                               compact: true)
            }
        }
    }

    private func bucketRow(_ b: BreadthBucket, maxCount: Int) -> some View {
        HStack(spacing: 8) {
            Text(b.label)
                .font(AppFont.detailSmall)
                .foregroundStyle(Tok.labelSecondary)
                .frame(width: 78, alignment: .leading)
                .lineLimit(1)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3).fill(Tok.sunken)
                    RoundedRectangle(cornerRadius: 3)
                        .fill(bucketColor(b))
                        .frame(width: max(2, geo.size.width * CGFloat(Double(b.count) / Double(max(1, maxCount)))))
                }
            }
            .frame(height: 10)
            Text("\(b.count)")
                .font(AppFont.detailSmall.monospacedDigit())
                .foregroundStyle(b.count == 0 ? Tok.labelSecondary : Tok.label)
                .frame(width: 52, alignment: .trailing)
        }
        .help("\(b.label)：\(b.count) 家")
    }

    private func limitCard(_ s: MarketBreadthSnapshot) -> some View {
        Card("涨跌停概览") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    metric("涨停", s.limitUpCount.map { "\($0)" } ?? "—", Sem.up)
                    metric("炸板", s.brokenCount.map { "\($0)" } ?? "—", Sem.warn)
                    metric("跌停", s.limitDownCount.map { "\($0)" } ?? "—", Sem.down)
                    metric("封板率", s.sealRate.map { String(format: "%.1f%%", $0 * 100) } ?? "—", Tok.label)
                }
                .contentShape(Rectangle())
                .onTapGesture { Page.select(.limit) }
                .clickableRow()
                .help("点击查看涨跌停榜")
                HStack(spacing: 8) {
                    Button("查看涨跌停榜") { Page.select(.limit) }
                        .btnSecondary()
                        .controlSize(.small)
                    Button("查看龙虎榜") { Page.select(.longhu) }
                        .btnSecondary()
                        .controlSize(.small)
                        .help("龙虎榜与当日榜单")
                }
            }
        }
    }

    private func metric(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(AppFont.numeric(AppFont.body.weight(.semibold)))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(AppFont.detailSmall)
                .foregroundStyle(Tok.labelSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(Tok.sunken, in: RoundedRectangle(cornerRadius: 6))
    }

    private func bucketColor(_ b: BreadthBucket) -> Color {
        switch b.direction {
        case .up: return Sem.up
        case .down: return Sem.down
        case .flat: return Tok.labelSecondary
        }
    }

    private func subtitle(_ s: MarketBreadthSnapshot) -> String {
        let t = s.fetchedAt.count >= 8 ? String(s.fetchedAt.suffix(8)) : s.fetchedAt
        return "\(s.date) · \(t) 快照 · 沪深两市"
    }

    private var distributionSubtitle: String {
        if let d = store.breadthDistribution, store.isDashboardToday {
            let t = d.updatedTime.count >= 16 ? String(d.updatedTime.dropFirst(5).prefix(11)) : ""
            return t.isEmpty ? "同花顺 · 实时" : "同花顺 · \(t)"
        }
        return "同花顺实时 11 档（仅当日）"
    }
}
