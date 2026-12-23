import SwiftUI
import AppKit
import SelectedCore

// MARK: - 全球标的详情弹窗（从自选 / 持仓行点击打开）
//
// 六批起全球行情不再有独立页面：美股 / 美股 ETF / 港股 ETF / 期货全部并入自选与提醒，
// 行点击后由本弹窗按东财 push2delay2 展示快照与资料，并补日 / 周 / 月 K 线
// （东财 push2his kline/get，前复权；分时暂不接入，口径与 A 股详情隔离）。
// 主行情由自选轮询写入 `Store.liveQuotes`，这里只在打开时补一次列表快照与资料字段。

struct GlobalStockDetailSheet: View {
    let instrument: GlobalInstrument
    let displayName: String

    private let store = Store.shared
    @Environment(\.dismiss) private var dismiss

    @State private var quote: GlobalQuote?
    @State private var detail: GlobalDetail?
    @State private var quoteLoading = true
    @State private var quoteFailed = false
    @State private var detailLoading = true
    @State private var detailFailed = false

    // 全球 K 线（日 / 周 / 月）：走东财 push2his kline/get，与 A 股腾讯 K 线隔离
    private static let chartPeriods: [KLinePeriod] = [.daily, .weekly, .monthly]
    @State private var chartPeriod: KLinePeriod = .daily
    @State private var kline: [KLineItem] = []
    @State private var klineLoading = true
    @State private var klineError: String?
    @State private var chartReload = 0
    @State private var chartWidth: CGFloat = 0

    private static let timeFormatter = ChinaTime.formatter("MM-dd HH:mm")

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            // 行情头部固定在滚动区上方：价格 / 涨跌额永远可见，不随资料滚动跑掉。
            quoteHeadline
                .padding(.horizontal, 16).padding(.vertical, 10)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    chartCard
                    detailContent
                }
                .padding(16)
            }
            Divider()
            footer
        }
        .frame(width: SheetMetrics.globalDetail.width,
               height: SheetMetrics.globalDetail.height)
        .task {
            await loadQuote(force: false)
            await loadDetail(force: false)
        }
        .task(id: chartTaskKey) {
            await loadChart()
        }
    }

    private var chartTaskKey: String {
        "\(chartPeriod.rawValue)-\(chartReload)"
    }

    // MARK: 顶栏

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "globe")
                .foregroundStyle(Sem.brand)
            VStack(alignment: .leading, spacing: 2) {
                Text(displayName.isEmpty ? instrument.name : displayName)
                    .font(.headline)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    MarketCodeLabel(code: instrument.watchCode, font: .caption)
                    Text(instrument.tab.title)
                        .font(.caption)
                        .foregroundStyle(Tok.labelSecondary)
                }
            }
            Spacer()
            Button {
                chartReload += 1
                if kline.isEmpty { klineLoading = true }
                Task {
                    await loadQuote(force: true)
                    await loadDetail(force: true)
                }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .btnIcon()
            .controlSize(.small)
            .disabled(quoteLoading || detailLoading || klineLoading)
            .help("刷新行情、K 线与资料")
            Button("关闭") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .btnSecondary()
                .controlSize(.small)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    // MARK: 行情头部

    private var liveQuote: StockQuote? {
        store.liveQuotes[instrument.watchCode]
    }

    private var currentPrice: Double? {
        detail?.price ?? quote?.price ?? liveQuote?.currentPrice
    }

    private var currentPercent: Double? {
        detail?.changePercent ?? quote?.changePercent ?? liveQuote?.changePercent
    }

    private var currentChange: Double? {
        detail?.change ?? quote?.change ?? liveQuote?.change
    }

    private var quoteHeadline: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(StockFmt.price(currentPrice, code: instrument.watchCode))
                    .font(AppFont.displayNumeric(28, weight: .bold))
                    .foregroundStyle(Tok.label)
                    .contentTransition(.numericText(value: currentPrice ?? 0))
                    .motionAware(Mot.value, value: currentPrice ?? 0)
                PnlText(value: currentPercent)
                    .font(.callout.bold())
                Text(StockFmt.signedPrice(currentChange, code: instrument.watchCode))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Sem.pnl(currentPercent))
            }
            if let at = detail?.updatedAt {
                Text("行情时间 \(Self.timeFormatter.string(from: at))（北京时间）· 延迟行情")
                    .font(AppFont.detailSmall)
                    .foregroundStyle(Tok.labelSecondary)
            } else if quoteLoading, quote == nil {
                HStack(spacing: 6) {
                    ThinkingDot(design: .connecting, diameter: 14)
                    Text("正在获取全球行情…")
                        .font(AppFont.detailSmall)
                        .foregroundStyle(Tok.labelSecondary)
                }
            } else if quoteFailed, quote == nil, liveQuote == nil {
                Text("行情未取到，点右上角刷新重试")
                    .font(AppFont.detailSmall)
                    .foregroundStyle(Tok.labelSecondary)
            } else {
                Text("延迟行情 · 无涨跌停价")
                    .font(AppFont.detailSmall)
                    .foregroundStyle(Tok.labelSecondary)
            }
        }
    }

    // MARK: K 线（日 / 周 / 月，东财前复权）

    private var chartStatusText: String {
        if klineLoading { return "加载中…" }
        if klineError != nil { return "K 线加载失败" }
        return "东财 · 前复权"
    }

    private var chartCard: some View {
        Card {
            VStack(spacing: 8) {
                HStack(spacing: 4) {
                    ForEach(Self.chartPeriods, id: \.self) { p in
                        Button {
                            guard chartPeriod != p else { return }
                            chartPeriod = p
                            kline = []
                            klineError = nil
                            klineLoading = true
                        } label: {
                            Text(p.displayName)
                                .font(AppFont.detail.weight(.medium))
                                .padding(.horizontal, 12).padding(.vertical, 5)
                                .background(
                                    chartPeriod == p ? AnyShapeStyle(Sem.brand) : AnyShapeStyle(Tok.chip),
                                    in: RoundedRectangle(cornerRadius: 6)
                                )
                                .foregroundStyle(chartPeriod == p ? Tok.onAccent : .secondary)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                    Text(chartStatusText)
                        .font(.caption2).foregroundStyle(Tok.labelSecondary)
                }
                chartBody
                    .frame(maxWidth: .infinity)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { chartWidth = $0 }
            }
        }
    }

    /// 图表本体（骨架 / 错误 / 空态 / 图表四态，高度统一 260，互切不位移）。
    @ViewBuilder
    private var chartBody: some View {
        if klineLoading && kline.isEmpty {
            RoundedRectangle(cornerRadius: 8)
                .fill(Tok.skeleton)
                .frame(maxWidth: .infinity, minHeight: 260)
                .overlay(ProgressView().controlSize(.small))
        } else if let msg = klineError, kline.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.title2).foregroundStyle(Sem.warn)
                Text(msg).font(.caption).foregroundStyle(Tok.labelSecondary)
                    .multilineTextAlignment(.center)
                Button("重试") {
                    klineLoading = true
                    chartReload += 1
                }
                .btnSecondary()
                .controlSize(.small)
            }
            .frame(maxWidth: .infinity, minHeight: 260)
        } else if kline.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "chart.bar.xaxis.ascending")
                    .font(AppFont.glyph(28)).foregroundStyle(Tok.dim)
                Text("暂无 K 线数据").font(.caption).foregroundStyle(Tok.labelSecondary)
            }
            .frame(maxWidth: .infinity, minHeight: 260)
        } else {
            GlobalChartFirstFrameMask {
                StockKLineChart(items: kline, minute: [], period: chartPeriod,
                                code: instrument.watchCode,
                                chartWidth: chartWidth)
                    .frame(height: 260)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            .id(chartPeriod)
        }
    }

    // MARK: 资料与关键数据

    @ViewBuilder
    private var detailContent: some View {
        if let d = detail {
            metricsGrid(d)
            infoSection(d)
        } else if detailFailed {
            VStack(alignment: .leading, spacing: 6) {
                Text("详细资料未取到")
                    .font(AppFont.detail.weight(.medium))
                    .foregroundStyle(Tok.labelSecondary)
                Text("上方行情仍可查看；点右上角刷新重试资料字段")
                    .font(AppFont.detailSmall)
                    .foregroundStyle(Tok.labelSecondary)
            }
        } else {
            detailSkeleton
        }
    }

    private func metricsGrid(_ d: GlobalDetail) -> some View {
        let metrics: [(String, String)] = [
            ("今开", StockFmt.price(d.open, code: instrument.watchCode)),
            ("最高", StockFmt.price(d.high, code: instrument.watchCode)),
            ("最低", StockFmt.price(d.low, code: instrument.watchCode)),
            ("昨收", StockFmt.price(d.previousClose, code: instrument.watchCode)),
            ("振幅", percentText(d.amplitude)),
            ("换手率", percentText(d.turnoverRate)),
            ("成交额", compactOrDash(d.amount)),
            ("成交量", compactOrDash(d.volume)),
            ("总市值", compactOrDash(d.marketCap ?? quote?.marketCap)),
            ("流通市值", compactOrDash(d.floatMarketCap ?? quote?.floatMarketCap)),
            ("市盈率", ratioText(d.peRatio ?? quote?.peRatio)),
            ("市净率", ratioText(d.pbRatio ?? quote?.pbRatio)),
        ]
        return VStack(alignment: .leading, spacing: 8) {
            Text("关键数据")
                .font(AppFont.detail.weight(.semibold))
                .foregroundStyle(Tok.label)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8),
                                GridItem(.flexible(), spacing: 8)],
                      spacing: 6) {
                ForEach(metrics.indices, id: \.self) { i in
                    metricCell(metrics[i].0, metrics[i].1)
                }
            }
        }
    }

    private func infoSection(_ d: GlobalDetail) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("资料")
                .font(AppFont.detail.weight(.semibold))
                .foregroundStyle(Tok.label)
            infoRow("行业", d.industry.isEmpty ? "—" : d.industry)
            infoRow("地区", d.region.isEmpty ? "—" : d.region)
            infoRow("每股净资产", ratioText(d.bps))
            infoRow("总股本", compactOrDash(d.totalShares))
            infoRow("流通股本", compactOrDash(d.floatShares))
            if !instrument.note.isEmpty {
                infoRow("品种说明", instrument.note)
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
                .lineLimit(1)
                .help(value)
            Spacer(minLength: 0)
        }
    }

    private var detailSkeleton: some View {
        VStack(alignment: .leading, spacing: 8) {
            RoundedRectangle(cornerRadius: 4).fill(Tok.skeleton).frame(width: 64, height: 12)
            ForEach(0..<3, id: \.self) { _ in
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 4).fill(Tok.skeleton).frame(width: 120, height: 34)
                    RoundedRectangle(cornerRadius: 4).fill(Tok.skeleton).frame(width: 120, height: 34)
                }
            }
        }
    }

    // MARK: 底栏

    private var footer: some View {
        HStack(spacing: 8) {
            Text("全球行情延迟展示，不参与 A 股评分与大盘灯；可在自选列表中设置提醒")
                .font(AppFont.detailSmall)
                .foregroundStyle(Tok.labelSecondary)
                .lineLimit(1)
            Spacer(minLength: 8)
            Button {
                if let url = URL(string: instrument.detailPageURL) {
                    NSWorkspace.shared.open(url)
                }
            } label: {
                Label("打开东财行情页", systemImage: "arrow.up.right.square")
            }
            .btnSecondary()
            .controlSize(.small)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    // MARK: 加载

    private func loadQuote(force: Bool) async {
        guard force || (quote == nil && !quoteFailed) else { return }
        quoteLoading = true
        if force { quoteFailed = false }
        let inst = instrument
        let result: GlobalQuote? = await Task.detached(priority: .userInitiated) {
            GlobalMarketSource.fetchQuotes([inst])[inst.secid]
        }.value
        quoteLoading = false
        if let result {
            quote = result
            quoteFailed = false
        } else if quote == nil {
            quoteFailed = true
        }
    }

    private func loadDetail(force: Bool) async {
        guard force || (detail == nil && !detailFailed) else { return }
        detailLoading = true
        if force { detailFailed = false }
        let secid = instrument.secid
        let result: GlobalDetail? = await Task.detached(priority: .userInitiated) {
            GlobalMarketSource.fetchDetail(secid: secid)
        }.value
        detailLoading = false
        if let result {
            detail = result
            detailFailed = false
        } else if detail == nil {
            detailFailed = true
        }
    }

    private func loadChart() async {
        klineLoading = true
        klineError = nil
        let secid = instrument.secid
        let p = chartPeriod
        let count = KLineService.initialCount(for: p)
        let result: [KLineItem]? = await Task.detached(priority: .userInitiated) {
            GlobalMarketSource.fetchKLines(secid: secid, period: p, count: count)
        }.value
        guard !Task.isCancelled, p == chartPeriod else { return }
        klineLoading = false
        if let result, !result.isEmpty {
            kline = result
            klineError = nil
        } else {
            kline = []
            klineError = "K 线数据获取失败，点重试或刷新"
        }
    }

    // MARK: 格式化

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
}

/// 全球 K 线首帧遮罩：库的 `scrollTo("chartEnd")` 在首帧之后才生效，
/// 未遮住会看到画面从最早一根整段跳到最新一根；状态放在子视图里、
/// `.id(chartPeriod)` 挂在外面，切周期重建后自动从隐藏起步。
private struct GlobalChartFirstFrameMask<Content: View>: View {
    @ViewBuilder var content: Content
    @State private var painted = false

    var body: some View {
        content
            .opacity(painted ? 1 : 0)
            .task {
                painted = false
                await Task.yield()
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled else { return }
                painted = true
            }
    }
}
