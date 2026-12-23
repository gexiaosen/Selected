import SwiftUI
import SelectedCore

/// 大盘指数历史分时与回放（东财 trends2 ndays=5：最近 5 个交易日逐分钟）。
///
/// 入口：看板大盘 Hero 的指数格点击。
struct IndexIntradaySheet: View {
    @Environment(\.dismiss) private var dismiss

    let index: MarketIndex
    /// 看板当时查看的日期（历史日打开时优先定位到该日；近 5 日之外会退回最新可用日并注明）
    let initialDate: String?

    @State private var days: [IndexIntradayDay] = []
    @State private var selectedDate = ""
    @State private var loading = true
    @State private var failed = false
    @State private var rangeNote: String?

    @State private var replayTask: Task<Void, Never>?
    @State private var replayVisibleCount = 0
    @State private var isReplaying = false

    init(index: MarketIndex, initialDate: String? = nil) {
        self.index = index
        self.initialDate = initialDate
    }

    private var currentDay: IndexIntradayDay? {
        if let d = days.first(where: { $0.date == selectedDate }) { return d }
        return days.last
    }

    private var currentIndex: Int? {
        days.firstIndex(where: { $0.date == selectedDate })
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if loading {
                loadSkeleton
            } else if failed {
                failureView
            } else if let day = currentDay {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        dateBar(day)
                        if let rangeNote {
                            Text(rangeNote)
                                .font(AppFont.detailSmall)
                                .foregroundStyle(Tok.labelSecondary)
                        }
                        chartCard(day)
                        statsGrid(day)
                        footnote
                    }
                    .padding(16)
                }
            } else {
                EmptyStateView(icon: "chart.xyaxis.line",
                               title: "暂无分时数据",
                               hint: "指数历史分时覆盖最近 5 个交易日，请稍后重试",
                               compact: true)
            }
        }
        .frame(width: SheetMetrics.indexIntraday.width, height: SheetMetrics.indexIntraday.height)
        .task(id: index.symbol) { await load() }
        .onDisappear { replayTask?.cancel() }
    }

    // MARK: 顶栏

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "chart.xyaxis.line")
                .foregroundStyle(Sem.info)
            Text(index.name)
                .font(.headline)
            Text(index.symbol.uppercased())
                .font(.caption.monospacedDigit())
                .foregroundStyle(Tok.labelSecondary)
            Spacer()
            Button("关闭") { dismiss() }
                .btnSecondary()
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    // MARK: 日期切换 + 回放

    private func dateBar(_ day: IndexIntradayDay) -> some View {
        HStack(spacing: 8) {
            Button {
                stepDate(-1)
            } label: {
                Image(systemName: "chevron.left")
            }
            .btnIcon()
            .disabled((currentIndex ?? 0) <= 0)
            .help("上一个交易日")

            Text(day.date)
                .font(AppFont.body.weight(.semibold).monospacedDigit())
                .foregroundStyle(Tok.label)
            Text(weekdayText(day.date))
                .font(AppFont.detailSmall)
                .foregroundStyle(Tok.labelSecondary)

            Button {
                stepDate(1)
            } label: {
                Image(systemName: "chevron.right")
            }
            .btnIcon()
            .disabled((currentIndex ?? 0) >= days.count - 1)
            .help("下一个交易日")

            Spacer(minLength: 8)

            Button(isReplaying ? "停止回放" : "分时回放") {
                toggleReplay(day)
            }
            .btnSecondary()

            if selectedDate != days.last?.date ?? "" {
                Button(Terms.backToLatest) {
                    stopReplay()
                    selectedDate = days.last?.date ?? ""
                }
                .btnSecondary()
            }
        }
    }

    private func stepDate(_ delta: Int) {
        guard let i = currentIndex else { return }
        let next = i + delta
        guard days.indices.contains(next) else { return }
        stopReplay()
        selectedDate = days[next].date
    }

    private func toggleReplay(_ day: IndexIntradayDay) {
        if isReplaying {
            stopReplay()
            return
        }
        guard day.points.count > 1 else { return }
        replayTask?.cancel()
        replayVisibleCount = 0
        isReplaying = true
        let total = day.points.count
        replayTask = Task { @MainActor in
            var i = 0
            while i < total {
                if Task.isCancelled { return }
                i = min(total, i + 2)
                replayVisibleCount = i
                try? await Task.sleep(for: .milliseconds(30))
            }
            isReplaying = false
            replayVisibleCount = 0
        }
    }

    private func stopReplay() {
        replayTask?.cancel()
        replayTask = nil
        isReplaying = false
        replayVisibleCount = 0
    }

    private func weekdayText(_ date: String) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        guard let d = f.date(from: date) else { return "" }
        let w = DateFormatter()
        w.locale = Locale(identifier: "zh_CN")
        w.dateFormat = "EEEE"
        return w.string(from: d)
    }

    // MARK: 分时图

    private func visiblePoints(_ day: IndexIntradayDay) -> [MinutePoint] {
        if replayVisibleCount > 0, replayVisibleCount < day.points.count {
            return Array(day.points.prefix(replayVisibleCount))
        }
        return day.points
    }

    private func chartCard(_ day: IndexIntradayDay) -> some View {
        let points = visiblePoints(day)
        let last = points.last?.price ?? day.lastPrice
        let change: Double? = {
            guard let last, let pre = day.previousClose, pre > 0 else { return nil }
            return last - pre
        }()
        let pct: Double? = {
            guard let change, let pre = day.previousClose, pre > 0 else { return nil }
            return change / pre * 100
        }()
        let lineColor = Sem.pnl(change)
        return Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(last.map { StockFmt.price($0, code: index.symbol) } ?? "—")
                        .font(AppFont.displayNumeric(26, weight: .bold))
                        .foregroundStyle(Tok.label)
                        .monospacedDigit()
                    PnlText(value: pct)
                        .font(.callout.bold())
                    if let change {
                        Text(String(format: "%+.2f", change))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(Sem.pnl(change))
                    }
                    Spacer(minLength: 8)
                    Text(isReplaying ? "回放中 \(points.count)/\(day.points.count)" : "昨收 \(day.previousClose.map { StockFmt.price($0, code: index.symbol) } ?? "—")")
                        .font(AppFont.detailSmall.monospacedDigit())
                        .foregroundStyle(Tok.labelSecondary)
                }
                IndexIntradayCanvas(points: points,
                                    totalCount: day.points.count,
                                    previousClose: day.previousClose,
                                    lineColor: lineColor)
                    .frame(height: 230)
                HStack {
                    Text("09:30")
                    Spacer()
                    Text("11:30 / 13:00")
                    Spacer()
                    Text("15:00")
                }
                .font(AppFont.detailSmall.monospacedDigit())
                .foregroundStyle(Tok.labelSecondary)
            }
        }
    }

    // MARK: 统计格

    private func statsGrid(_ day: IndexIntradayDay) -> some View {
        let pts = visiblePoints(day)
        let last = pts.last?.price
        let high = pts.map(\.price).max()
        let low = pts.map(\.price).min()
        let open = pts.first?.price
        let pre = day.previousClose
        let amp: Double? = {
            guard let high, let low, let pre, pre > 0 else { return nil }
            return (high - low) / pre * 100
        }()
        let amount = pts.last?.amount
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                statCell("今开", open.map { StockFmt.price($0, code: index.symbol) } ?? "—")
                statCell("最高", high.map { StockFmt.price($0, code: index.symbol) } ?? "—",
                         color: compareColor(high, against: pre, higher: true))
                statCell("最低", low.map { StockFmt.price($0, code: index.symbol) } ?? "—",
                         color: compareColor(low, against: pre, higher: false))
                statCell("昨收", pre.map { StockFmt.price($0, code: index.symbol) } ?? "—")
            }
            HStack(spacing: 8) {
                statCell("振幅", amp.map { String(format: "%.2f%%", $0) } ?? "—")
                statCell("成交额", amount.map { StockFmt.marketAmount($0) } ?? "—")
                statCell("数据点", "\(pts.count) / \(day.points.count)")
                statCell("最新", last.map { StockFmt.price($0, code: index.symbol) } ?? "—")
            }
        }
    }

    private func compareColor(_ value: Double?, against base: Double?, higher: Bool) -> Color? {
        guard let value, let base else { return nil }
        if higher { return value > base ? Sem.up : nil }
        return value < base ? Sem.down : nil
    }

    private func statCell(_ label: String, _ value: String, color: Color? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(AppFont.numeric(AppFont.body.weight(.semibold)))
                .foregroundStyle(color ?? Tok.label)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(AppFont.detailSmall)
                .foregroundStyle(Tok.labelSecondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Tok.sunken, in: RoundedRectangle(cornerRadius: 6))
    }

    private var footnote: some View {
        Text("历史分时来自东财（最近 5 个交易日 1 分钟）；腾讯 history/minute 对指数仅返回当日。")
            .font(AppFont.detailSmall)
            .foregroundStyle(Tok.labelSecondary)
    }

    // MARK: 状态

    private var loadSkeleton: some View {
        VStack(alignment: .leading, spacing: 12) {
            RoundedRectangle(cornerRadius: 6).fill(Tok.skeleton).frame(height: 28)
            RoundedRectangle(cornerRadius: 12).fill(Tok.skeleton).frame(height: 300)
            RoundedRectangle(cornerRadius: 8).fill(Tok.skeleton).frame(height: 64)
            Spacer()
        }
        .padding(16)
    }

    private var failureView: some View {
        VStack(spacing: 10) {
            Spacer()
            EmptyStateView(icon: "exclamationmark.triangle",
                           title: "指数分时未取到",
                           hint: "东财 trends2 暂不可用，或该指数代码无对应行情",
                           compact: true)
            Button("重试") {
                Task { await load() }
            }
            .btnSecondary()
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: 取数

    @MainActor
    private func load() async {
        stopReplay()
        loading = true
        failed = false
        rangeNote = nil
        let fetched = await IndexIntradaySource.fetch(fullCode: index.symbol)
        guard !Task.isCancelled else { return }
        loading = false
        guard let list = fetched, !list.isEmpty else {
            days = []
            failed = true
            return
        }
        days = list
        if let wanted = initialDate, list.contains(where: { $0.date == wanted }) {
            selectedDate = wanted
        } else if let last = list.last {
            selectedDate = last.date
            if let wanted = initialDate, wanted != last.date {
                rangeNote = "指数历史分时仅覆盖最近 \(IndexIntradaySource.maxDays) 个交易日，已定位到最新可用日 \(last.date)。"
            }
        }
    }
}

// MARK: - 分时 Canvas（价格线 + 昨收基准线 + 网格）

private struct IndexIntradayCanvas: View {
    let points: [MinutePoint]
    /// 当日完整点数（x 轴槽位固定，回放时线从左往右展开而不缩放）
    let totalCount: Int
    let previousClose: Double?
    let lineColor: Color

    var body: some View {
        Canvas { context, size in
            guard !points.isEmpty, size.width > 8, size.height > 8 else { return }
            let plot = CGRect(x: 0, y: 4, width: size.width, height: size.height - 8)
            let values = points.map(\.price) + (previousClose.map { [$0] } ?? [])
            let lo = values.min() ?? 0
            let hi = values.max() ?? 1
            let pad = max((hi - lo) * 0.08, 0.01)
            let low = lo - pad
            let high = hi + pad
            let span = max(high - low, 1e-9)
            func y(_ v: Double) -> CGFloat {
                plot.minY + plot.height * CGFloat(1 - (v - low) / span)
            }
            func x(_ i: Int) -> CGFloat {
                let slots = max(totalCount - 1, 1)
                return plot.minX + plot.width * CGFloat(min(i, slots)) / CGFloat(slots)
            }

            // 3 条水平网格
            for frac in [0.0, 0.5, 1.0] {
                let gy = plot.minY + plot.height * CGFloat(frac)
                var grid = Path()
                grid.move(to: CGPoint(x: plot.minX, y: gy))
                grid.addLine(to: CGPoint(x: plot.maxX, y: gy))
                context.stroke(grid, with: .color(Tok.hairline), lineWidth: 0.5)
            }
            // 昨收基准线
            if let pre = previousClose {
                let py = y(pre)
                var base = Path()
                base.move(to: CGPoint(x: plot.minX, y: py))
                base.addLine(to: CGPoint(x: plot.maxX, y: py))
                context.stroke(base, with: .color(Tok.labelSecondary),
                               style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                context.draw(Text(StockFmt.price(pre, code: "sh000001"))
                    .font(.caption2).foregroundStyle(Tok.labelSecondary),
                             at: CGPoint(x: plot.maxX - 2, y: max(plot.minY + 6, py - 8)),
                             anchor: .trailing)
            }
            // 价格线
            var path = Path()
            for (i, p) in points.enumerated() {
                let pt = CGPoint(x: x(i), y: y(p.price))
                if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
            context.stroke(path, with: .color(lineColor),
                           style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
            if let last = points.last {
                let pt = CGPoint(x: x(points.count - 1), y: y(last.price))
                let dot = Path(ellipseIn: CGRect(x: pt.x - 3, y: pt.y - 3, width: 6, height: 6))
                context.fill(dot, with: .color(lineColor))
            }
        }
    }
}