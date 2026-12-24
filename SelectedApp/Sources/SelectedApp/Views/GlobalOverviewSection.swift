import SwiftUI
import SelectedCore

/// 全球标的（美/港股 ETF、指数、期货）与港股个股共用的「概览」页签。
/// 数据来自东财 `stock/get`（`GlobalDetail`）；字段缺失时不显示，避免堆一排「—」。
struct GlobalOverviewSection: View {
    let detail: GlobalDetail?
    var fallbackMarketCap: Double? = nil
    var fallbackFloatMarketCap: Double? = nil
    var fallbackPE: Double? = nil
    var fallbackPB: Double? = nil
    let code: String
    var note: String = ""
    let loading: Bool
    let failed: Bool
    let onRetry: () -> Void

    var body: some View {
        if loading && detail == nil {
            Card("关键数据", subtitle: "加载中") { detailSkeleton }
        } else if failed && detail == nil {
            Card("关键数据") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("详细资料未取到")
                        .font(AppFont.detail.weight(.medium))
                        .foregroundStyle(Tok.labelSecondary)
                    Text("行情与走势仍可查看；可点重试重新拉取资料字段")
                        .font(AppFont.detailSmall)
                        .foregroundStyle(Tok.labelSecondary)
                    Button("重试") { onRetry() }
                        .btnSecondary()
                        .controlSize(.small)
                        .padding(.top, 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else if let d = detail {
            metricsCard(d)
            infoCard(d)
        } else {
            Card("关键数据") {
                Text("暂无资料")
                    .font(AppFont.detail)
                    .foregroundStyle(Tok.labelSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func metricsCard(_ d: GlobalDetail) -> some View {
        let all: [(String, String)] = [
            ("今开", StockFmt.price(d.open, code: code)),
            ("最高", StockFmt.price(d.high, code: code)),
            ("最低", StockFmt.price(d.low, code: code)),
            ("昨收", StockFmt.price(d.previousClose, code: code)),
            ("振幅", percentText(d.amplitude)),
            ("换手率", percentText(d.turnoverRate)),
            ("成交额", compactOrDash(d.amount)),
            ("成交量", compactOrDash(d.volume)),
            ("总市值", compactOrDash(d.marketCap ?? fallbackMarketCap)),
            ("流通市值", compactOrDash(d.floatMarketCap ?? fallbackFloatMarketCap)),
            ("市盈率", ratioText(d.peRatio ?? fallbackPE)),
            ("市净率", ratioText(d.pbRatio ?? fallbackPB)),
        ]
        let metrics = all.filter { !$0.1.isEmpty && $0.1 != "—" }
        return Card("关键数据") {
            if metrics.isEmpty {
                Text("暂无关键数据")
                    .font(AppFont.detail)
                    .foregroundStyle(Tok.labelSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8),
                                    GridItem(.flexible(), spacing: 8)],
                          spacing: 6) {
                    ForEach(metrics.indices, id: \.self) { i in
                        metricCell(metrics[i].0, metrics[i].1)
                    }
                }
            }
        }
    }

    private func infoCard(_ d: GlobalDetail) -> some View {
        let rows: [(String, String)] = [
            ("行业", cleanText(d.industry)),
            ("地区", cleanText(d.region)),
            ("每股净资产", ratioText(d.bps)),
            ("总股本", compactOrDash(d.totalShares)),
            ("流通股本", compactOrDash(d.floatShares)),
            ("品种说明", note.trimmingCharacters(in: .whitespacesAndNewlines)),
        ].filter { !$0.1.isEmpty && $0.1 != "—" }
        return Card("资料") {
            if rows.isEmpty {
                Text("暂无资料")
                    .font(AppFont.detail)
                    .foregroundStyle(Tok.labelSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(rows.indices, id: \.self) { i in
                        infoRow(rows[i].0, rows[i].1)
                    }
                }
            }
        }
    }

    private func metricCell(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(AppFont.detailSmall)
                .foregroundStyle(Tok.labelSecondary)
            Text(value)
                .font(AppFont.numeric(TableMetrics.rowFont.weight(.medium)))
                .foregroundStyle(Tok.label)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tok.chip, in: RoundedRectangle(cornerRadius: Radius.tile, style: .continuous))
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(AppFont.detailSmall)
                .foregroundStyle(Tok.labelSecondary)
                .frame(width: 64, alignment: .leading)
            Text(value)
                .font(AppFont.detail)
                .foregroundStyle(Tok.label)
                .lineLimit(2)
                .help(value)
            Spacer(minLength: 0)
        }
    }

    private var detailSkeleton: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(0..<3, id: \.self) { _ in
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 4).fill(Tok.skeleton).frame(height: 34)
                    RoundedRectangle(cornerRadius: 4).fill(Tok.skeleton).frame(height: 34)
                }
            }
        }
    }

    private func percentText(_ v: Double?) -> String {
        guard let v, v.isFinite else { return "—" }
        return String(format: "%.2f%%", v)
    }

    /// 全球源里期货 / 外汇的量额与部分股本是 0（字段缺失），展示为「—」而不是 0.00。
    private func compactOrDash(_ v: Double?) -> String {
        guard let v, v.isFinite, v > 0 else { return "—" }
        return StockFmt.compact(v)
    }

    private func ratioText(_ v: Double?) -> String {
        guard let v, v.isFinite, v != 0 else { return "—" }
        return String(format: "%.2f", v)
    }

    private func cleanText(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return (t.isEmpty || t == "-" || t == "--") ? "—" : t
    }
}