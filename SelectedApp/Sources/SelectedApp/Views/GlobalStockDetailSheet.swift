import SwiftUI
import AppKit
import SelectedCore

// MARK: - 全球标的详情弹窗（从自选 / 持仓行点击打开）
//
// 六批起全球行情不再有独立页面：美股 / 美股 ETF / 港股 ETF / 期货全部并入自选与提醒，
// 行点击后由本弹窗按东财 push2delay2 展示快照与资料，并补日 / 周 / 月 / 年 K 线
// （东财 push2his kline/get，前复权；分时暂不接入，口径与 A 股详情隔离）。
// 2026-12 详情页统一：顶部改为「行情走势 + 概览」两个页签，复用 DetailTabBar / StockKLineChart /
// GlobalOverviewSection。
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

    private enum DetailTab: String, CaseIterable {
        case quote, overview
        var title: String {
            switch self {
            case .quote: return "行情走势"
            case .overview: return "概览"
            }
        }
    }
    @State private var tab: DetailTab = .quote

    // 全球 K 线（日 / 周 / 月 / 年）：走东财 push2his kline/get，与 A 股腾讯 K 线隔离
    private static let chartPeriods: [KLinePeriod] = [.daily, .weekly, .monthly, .yearly]
    @State private var showBoll = false
    @State private var selectedMAs: [KLineMA] = KLineMA.loadSelection()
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
                    DetailTabBar(tabs: DetailTab.allCases, selection: tab, title: \.title) { t in
                        tab = t
                    }
                    switch tab {
                    case .quote:
                        chartCard
                    case .overview:
                        GlobalOverviewSection(
                            detail: detail,
                            fallbackMarketCap: quote?.marketCap,
                            fallbackFloatMarketCap: quote?.floatMarketCap,
                            fallbackPE: quote?.peRatio,
                            fallbackPB: quote?.pbRatio,
                            code: instrument.watchCode,
                            note: instrument.note,
                            loading: detailLoading,
                            failed: detailFailed
                        ) {
                            Task { await loadDetail(force: true) }
                        }
                    }
                }
                // 与 A 股详情一致：内容宽度固定（640 - 左右各 16），切页签不抖动。
                .frame(width: SheetMetrics.globalDetail.width - 32, alignment: .leading)
                .padding(16)
            }
            .scrollIndicators(.hidden)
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

    // MARK: K 线（日 / 周 / 月 / 年，东财前复权）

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
                HStack(spacing: 6) {
                    Button {
                        showBoll.toggle()
                    } label: {
                        Text("BOLL")
                            .font(AppFont.detail.weight(.medium))
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(showBoll ? AnyShapeStyle(Sem.brand) : AnyShapeStyle(Tok.chip),
                                        in: RoundedRectangle(cornerRadius: 6))
                            .foregroundStyle(showBoll ? Tok.onAccent : .secondary)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(showBoll ? "关闭 BOLL(20,2) 布林带" : "叠加 BOLL(20,2) 布林带")
                    Text("均线")
                        .font(AppFont.detail)
                        .foregroundStyle(.secondary)
                    ForEach(KLineMA.allCases) { ma in
                        let on = selectedMAs.contains(ma)
                        Button {
                            toggleMA(ma)
                        } label: {
                            Text(ma.title)
                                .font(AppFont.detail.weight(.medium))
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(on ? AnyShapeStyle(Sem.brand) : AnyShapeStyle(Tok.chip),
                                            in: RoundedRectangle(cornerRadius: 6))
                                .foregroundStyle(on ? Tok.onAccent : .secondary)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(on ? "点击隐藏 \(ma.title) 均线" : "点击显示 \(ma.title) 均线")
                    }
                    Spacer(minLength: 0)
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
                                chartWidth: chartWidth,
                                showBoll: showBoll,
                                selectedMAs: selectedMAs)
                    .frame(height: 260)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            .id(chartPeriod)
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

    private func toggleMA(_ ma: KLineMA) {
        if let idx = selectedMAs.firstIndex(of: ma) {
            selectedMAs.remove(at: idx)
        } else {
            selectedMAs = KLineMA.normalize(selectedMAs.map(\.rawValue) + [ma.rawValue])
        }
        UserDefaults.standard.set(selectedMAs.map(\.rawValue), forKey: KLineMA.defaultsKey)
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
