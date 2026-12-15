import SwiftUI
import SelectedCore

// MARK: - 指数卡片行
//
// 全池 30 只按「跟踪指数」归类，一张卡一个指数：命中只数当大数字，下面是这组里
// 每只的放量倍数迷你柱（命中=靛蓝）。点卡 = 清单只看这个指数，再点同卡回全池。
//
// ⚠ 版面口径：卡宽 152 / 高 86，整行**横向滚动**而不是换行 —— 换行会把下面清单挤下去，
//   而且 13 个指数在不同窗口宽度下会变成 2~4 行，页面高度跟着跳。
struct EtfIndexCards: View {
    let rows: [EtfRow]
    let settings: EtfSettings
    /// 盘中看窗口倍数；收盘没有窗口，退回当日累计放量（否则整排卡全是 0 命中）
    let isLive: Bool
    let selection: String?
    let onSelect: (String?) -> Void

    private struct Group: Identifiable {
        let id: String
        let count: Int
        let hits: Int
        let medianRatio: Double?
        let ratios: [Double]
    }

    private var groups: [Group] {
        var byIndex: [String: [EtfRow]] = [:]
        for row in rows { byIndex[row.fund.indexCategory, default: []].append(row) }
        return byIndex.map { name, list in
            let ratios = list.compactMap { ratio($0) }
            let hits = list.filter { hit($0) }.count
            return Group(id: name, count: list.count, hits: hits,
                         medianRatio: EtfMath.median(ratios), ratios: ratios)
        }
        .sorted {
            ($0.hits, $0.medianRatio ?? 0, $0.count) > ($1.hits, $1.medianRatio ?? 0, $1.count)
        }
    }

    private var totalHits: Int { rows.filter { hit($0) }.count }

    private func ratio(_ row: EtfRow) -> Double? {
        isLive ? row.window.ratio : (row.cumulativeRatio ?? row.window.ratio)
    }

    private func hit(_ row: EtfRow) -> Bool {
        if isLive {
            return (row.window.ratio ?? 0) >= settings.volumeRatio
                && (row.window.amountYi ?? 0) >= settings.minWindowYi
        }
        return (row.cumulativeRatio ?? 0) >= settings.volumeRatio
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                card(id: nil, title: "全部指数", detail: "\(rows.count) 只",
                     hits: totalHits, count: rows.count,
                     median: EtfMath.median(rows.compactMap { ratio($0) }),
                     ratios: rows.compactMap { ratio($0) })
                ForEach(groups) { g in
                    card(id: g.id, title: g.id, detail: "\(g.count) 只",
                         hits: g.hits, count: g.count,
                         median: g.medianRatio, ratios: g.ratios)
                }
            }
            .padding(.vertical, 2)
            .padding(.horizontal, 2)
        }
        .scrollIndicators(.hidden)
    }

    private func card(id: String?, title: String, detail: String,
                      hits: Int, count: Int, median: Double?, ratios: [Double]) -> some View {
        let isOn = selection == id
        let hit = hits > 0
        return Button { onSelect(id) } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 4) {
                    Text(title)
                        .font(AppFont.detail.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 2)
                    Circle()
                        .fill(hit ? Sem.info : Tok.dim)
                        .frame(width: 5, height: 5)
                }
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text("\(hits)")
                        .font(AppFont.displayNumeric(18, weight: .bold))
                        .foregroundStyle(hit ? Sem.info : .secondary)
                    Text("/ \(count) 只命中")
                        .font(AppFont.micro)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                EtfMiniBars(values: ratios, threshold: settings.volumeRatio, height: 13)
                Text(median.map { String(format: "中位 %.2f×", $0) } ?? "中位 —")
                    .font(AppFont.micro)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(width: 152, height: 86, alignment: .topLeading)
            .background(isOn ? Tok.row : Tok.cardFill,
                        in: RoundedRectangle(cornerRadius: Radius.tile, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.tile, style: .continuous)
                    .strokeBorder(isOn ? Sem.info : Tok.hairline,
                                  lineWidth: isOn ? 1.5 : 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .offset(y: isOn ? -2 : 0)
        .motionAware(Mot.value, value: isOn)
        .help("\(title)：\(detail)，命中 \(hits) 只；点一下让清单只看这一组，再点回全池")
    }
}

// MARK: - 迷你柱（每只的放量倍数）
//
// 高度按 log 压缩：1× 与 5× 差 5 倍，线性画会把所有常规标的压成一条线。
struct EtfMiniBars: View {
    let values: [Double]
    let threshold: Double
    let height: CGFloat

    var body: some View {
        let peak = max(values.max() ?? 1, threshold * 1.5, 0.01)
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(Array(values.prefix(10).enumerated()), id: \.offset) { _, v in
                let h = height * CGFloat(log(1 + max(v, 0)) / log(1 + peak))
                Capsule()
                    .fill(v >= threshold ? Sem.info : Tok.dim)
                    .frame(width: 4, height: max(2, h))
            }
            if values.isEmpty {
                Capsule().fill(Tok.dim).frame(width: 4, height: 2)
            }
        }
        .frame(height: height, alignment: .bottom)
    }
}

// MARK: - 单只分析面板
//
// 清单里已经有现价/涨跌，这里不再重复。面板只回答四件事：
//   ① 今天这 5 分钟在历史里算多大（分位 + 基线分布）
//   ② 这 5 分钟的钱是怎么进的（逐分钟柱）
//   ③ 价、量、方向三条门槛各差多少（紧凑勾选）
//   ④ 结论一句话
struct EtfAnalysisPanel: View {
    let row: EtfRow
    let settings: EtfSettings
    let isLive: Bool
    let verdict: String
    let onExpand: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            header
            HStack(spacing: 8) {
                InsightMetric(label: "窗口涨跌",
                              value: row.window.returnPct.map { String(format: "%+.3f%%", $0) } ?? "—",
                              color: (row.window.returnPct ?? 0) >= 0 ? Sem.up : Sem.down)
                InsightMetric(label: "方向差额",
                              value: row.window.imbalance.map { String(format: "%+.0f%%", $0 * 100) } ?? "—",
                              color: abs(row.window.imbalance ?? 0) >= settings.imbalance ? Sem.info : .secondary)
                InsightMetric(label: "今日累计",
                              value: row.cumulativeRatio.map { String(format: "%.2f×", $0) } ?? "—",
                              color: (row.cumulativeRatio ?? 0) >= 1.5 ? Sem.warn : .secondary)
            }

            baselineBlock
            minuteBlock
            gateBlock

            Text(verdict)
                .font(AppFont.bodySmall)
                .foregroundStyle(row.window.direction.isActionable ? Sem.info : .secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button("展开完整详情", action: onExpand)
                    .btnSecondary()
                    .help("看基线分布、逐分钟额与今天的信号时间轴；双击清单行同样打开")
                Spacer(minLength: 0)
                if let early = row.early {
                    Text(early.label)
                        .font(AppFont.micro)
                        .foregroundStyle(Sem.warn)
                        .lineLimit(1)
                }
            }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(row.window.direction.label)
                .font(AppFont.body.weight(.semibold))
                .foregroundStyle(directionColor(row.window.direction))
            if let r = row.window.ratio {
                Text(String(format: "%.2f×", r))
                    .font(AppFont.displayNumeric(15, weight: .semibold))
                    .foregroundStyle(r >= settings.volumeRatio ? Sem.warn : .secondary)
                    .help("窗口成交额 ÷ 近 \(settings.baselineDays) 日同时段\(settings.baselineStat.title)")
            }
            Spacer(minLength: 0)
            if let p = row.window.percentile {
                Text(String(format: "同时段分位 %.0f%%", p * 100))
                    .font(AppFont.detailSmall)
                    .foregroundStyle(p >= 0.9 ? Sem.warn : .secondary)
                    .monospacedDigit()
            } else {
                Text("分位 —").font(AppFont.detailSmall).foregroundStyle(.tertiary)
            }
        }
    }

    // ① 基线分布：轴只画刻度与今天的位置，四个数值改成下面一行文字 —— 标签不再互相压
    private var baselineBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("基线分布")
                    .font(AppFont.micro.weight(.semibold))
                    .foregroundStyle(.tertiary)
                Text("\(row.window.baselineDays) 日同时段 · \(settings.baselineStat.title)")
                    .font(AppFont.micro)
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 0)
                if let a = row.window.amountYi, let m = row.window.baselineP50Yi, m > 0 {
                    Text(String(format: "%.2f 亿 · 中位的 %.1f 倍", a, a / m))
                        .font(AppFont.micro)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            EtfBaselineScale(p10: row.window.baselineP10Yi,
                             p50: row.window.baselineP50Yi,
                             p90: row.window.baselineP90Yi,
                             peak: row.window.baselineMaxYi,
                             today: row.window.amountYi)
            HStack(spacing: 10) {
                scaleLegend("P10", row.window.baselineP10Yi)
                scaleLegend("中位", row.window.baselineP50Yi)
                scaleLegend("P90", row.window.baselineP90Yi)
                scaleLegend("最高", row.window.baselineMaxYi)
            }
        }
    }

    private func scaleLegend(_ label: String, _ value: Double?) -> some View {
        HStack(spacing: 3) {
            Text(label).font(AppFont.micro).foregroundStyle(.tertiary)
            Text(value.map { String(format: "%.2f", $0) } ?? "—")
                .font(AppFont.micro).foregroundStyle(.secondary).monospacedDigit()
        }
    }

    // ② 逐分钟柱
    private var minuteBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("窗口逐分钟")
                    .font(AppFont.micro.weight(.semibold))
                    .foregroundStyle(.tertiary)
                Text("亿元 / 分钟")
                    .font(AppFont.micro)
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 0)
                if let m = row.window.minuteAmountsYi, let peak = m.max() {
                    Text(String(format: "峰值 %.3f", peak))
                        .font(AppFont.micro).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            EtfMinuteBars(values: row.window.minuteAmountsYi ?? [], height: 34)
        }
    }

    // ③ 三条门槛：一行三个勾，未达直接给差多少
    private var gateBlock: some View {
        let ratioPass = (row.window.ratio ?? 0) >= settings.volumeRatio
        let pctPass = (row.window.returnPct ?? 0) >= 0.03
        let imbPass = abs(row.window.imbalance ?? 0) >= settings.imbalance
        return HStack(spacing: 6) {
            gateChip("量", ratioPass, String(format: "%.2f/%.2f×", row.window.ratio ?? 0, settings.volumeRatio))
            gateChip("价", pctPass, row.window.returnPct.map { String(format: "%+.3f%%", $0) } ?? "—")
            gateChip("方向", imbPass,
                     row.window.imbalance.map { String(format: "%+.0f%%", $0 * 100) } ?? "—")
            Spacer(minLength: 0)
        }
    }

    private func gateChip(_ title: String, _ pass: Bool, _ detail: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: pass ? "checkmark.circle.fill" : "circle.dashed")
                .font(AppFont.glyph(9))
                .foregroundStyle(pass ? Sem.info : Tok.dim)
            Text("\(title) \(detail)")
                .font(AppFont.micro)
                .foregroundStyle(pass ? .primary : .secondary)
                .monospacedDigit()
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(Tok.chip, in: Capsule())
    }

    private func directionColor(_ d: EtfDirection) -> Color {
        switch d {
        case .buy: return Sem.up
        case .support: return Sem.warn
        case .sell: return Sem.down
        default: return .secondary
        }
    }
}

// MARK: - 图元

struct InsightMetric: View {
    let label: String
    let value: String
    var color: Color = .primary

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(AppFont.micro)
                .foregroundStyle(.tertiary)
            Text(value)
                .font(AppFont.numeric(AppFont.bodySmall).weight(.medium))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Tok.sunken, in: RoundedRectangle(cornerRadius: Radius.tile - 4, style: .continuous))
    }
}

/// 基线分布轴：一条灰轨 + P10/中位/P90/最高 四根刻度 + 今天的位置（靛蓝针）
struct EtfBaselineScale: View {
    let p10: Double?
    let p50: Double?
    let p90: Double?
    let peak: Double?
    let today: Double?

    var body: some View {
        GeometryReader { geo in
            let top = max(peak ?? 0, today ?? 0, 0.01)
            let w = geo.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Tok.dim.opacity(0.35))
                    .frame(height: 4)
                if let xa = pos(p10, top: top, width: w), let xb = pos(p90, top: top, width: w) {
                    Capsule().fill(Tok.tint(Sem.info, .strong))
                        .frame(width: max(2, xb - xa), height: 4)
                        .offset(x: xa)
                }
                if let xv = pos(p50, top: top, width: w) {
                    Rectangle().fill(Tok.hairline)
                        .frame(width: 1, height: 10)
                        .offset(x: xv)
                }
                if let xp = pos(peak, top: top, width: w) {
                    Rectangle().fill(.secondary.opacity(0.5))
                        .frame(width: 1, height: 12)
                        .offset(x: xp)
                }
                if let xt = pos(today, top: top, width: w) {
                    Capsule().fill(Sem.info)
                        .frame(width: 3, height: 16)
                        .offset(x: max(0, xt - 1.5))
                }
            }
            .frame(width: w, height: 16, alignment: .leading)
        }
        .frame(height: 16)
    }

    private func pos(_ v: Double?, top: Double, width: CGFloat) -> CGFloat? {
        guard let v, top > 0 else { return nil }
        let raw = CGFloat(v / top) * width
        return min(max(raw, 0), max(0, width - 3))
    }
}

/// 逐分钟成交额柱；无数据时给一句解释，不画空轨假装有数
struct EtfMinuteBars: View {
    let values: [Double]
    let height: CGFloat

    var body: some View {
        if values.count < 2 {
            Text("逐分钟额暂不可用：窗口内采样不足两分钟（断档或刚补齐窗口）")
                .font(AppFont.micro)
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: height)
        } else {
            let peak = max(values.max() ?? 0.01, 0.0001)
            GeometryReader { geo in
                let n = values.count
                let gap: CGFloat = 1.5
                let bw = max(1, (geo.size.width - gap * CGFloat(n - 1)) / CGFloat(n))
                HStack(alignment: .bottom, spacing: gap) {
                    ForEach(Array(values.enumerated()), id: \.offset) { _, v in
                        let h = height * CGFloat(v / peak)
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(Sem.info)
                            .frame(width: bw, height: max(1.5, h))
                    }
                }
                .frame(height: height, alignment: .bottom)
            }
            .frame(height: height)
        }
    }
}

// MARK: - 完整详情弹窗
//
// 比分析卡多出来的：六格指标全览 + 更大的分布轴/逐分钟图 + 今天这只的信号时间轴。
struct EtfFundSheetView: View {
    let row: EtfRow
    let settings: EtfSettings
    let verdict: String
    let onClose: () -> Void

    @State private var timeline: [(ts: Date, kind: String, label: String, ratio: Double)] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(row.fund.name)
                    .font(AppFont.body.weight(.semibold))
                Text(row.fund.code)
                    .font(AppFont.mono)
                    .foregroundStyle(.secondary)
                Text(row.fund.indexName)
                    .font(AppFont.detailSmall)
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 0)
                Text(row.window.direction.label)
                    .font(AppFont.detail.weight(.medium))
                    .foregroundStyle(row.window.direction.isActionable ? Sem.info : .secondary)
                Button { onClose() } label: {
                    Image(systemName: "xmark").font(AppFont.glyph(10))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .keyboardShortcut(.cancelAction)
            }

            HStack(spacing: 8) {
                InsightMetric(label: "现价", value: row.quote.map { String(format: "%.3f", $0.price) } ?? "—")
                InsightMetric(label: "日内涨跌",
                              value: row.quote.map { String(format: "%+.2f%%", $0.pct) } ?? "—",
                              color: (row.quote?.pct ?? 0) >= 0 ? Sem.up : Sem.down)
                InsightMetric(label: "窗口涨跌",
                              value: row.window.returnPct.map { String(format: "%+.3f%%", $0) } ?? "—",
                              color: (row.window.returnPct ?? 0) >= 0 ? Sem.up : Sem.down)
            }
            HStack(spacing: 8) {
                InsightMetric(label: "窗口成交额",
                              value: row.window.amountYi.map { String(format: "%.2f 亿", $0) } ?? "—")
                InsightMetric(label: "放量倍数",
                              value: row.window.ratio.map { String(format: "%.2f×", $0) } ?? "—",
                              color: (row.window.ratio ?? 0) >= settings.volumeRatio ? Sem.warn : .secondary)
                InsightMetric(label: "同时段分位",
                              value: row.window.percentile.map { String(format: "%.0f%%", $0 * 100) } ?? "—",
                              color: (row.window.percentile ?? 0) >= 0.9 ? Sem.warn : .secondary)
                InsightMetric(label: "今日累计",
                              value: row.cumulativeRatio.map { String(format: "%.2f×", $0) } ?? "—")
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("基线分布 · \(row.window.baselineDays) 日同时段 · \(settings.baselineStat.title)")
                    .font(AppFont.micro.weight(.semibold))
                    .foregroundStyle(.tertiary)
                EtfBaselineScale(p10: row.window.baselineP10Yi, p50: row.window.baselineP50Yi,
                                 p90: row.window.baselineP90Yi, peak: row.window.baselineMaxYi,
                                 today: row.window.amountYi)
                HStack(spacing: 14) {
                    legend("P10", row.window.baselineP10Yi)
                    legend("中位", row.window.baselineP50Yi)
                    legend("P90", row.window.baselineP90Yi)
                    legend("最高", row.window.baselineMaxYi)
                    Spacer(minLength: 0)
                    legend("今天", row.window.amountYi)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("窗口逐分钟成交额（亿元 / 分钟）")
                    .font(AppFont.micro.weight(.semibold))
                    .foregroundStyle(.tertiary)
                EtfMinuteBars(values: row.window.minuteAmountsYi ?? [], height: 56)
            }

            VStack(alignment: .leading, spacing: 5) {
                Text("今日信号")
                    .font(AppFont.micro.weight(.semibold))
                    .foregroundStyle(.tertiary)
                if timeline.isEmpty {
                    Text("这只今天还没有落库信号。命中门槛的那一分钟才会写一条。")
                        .font(AppFont.detailSmall)
                        .foregroundStyle(.secondary)
                } else {
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(Array(timeline.enumerated()), id: \.offset) { _, item in
                                HStack(spacing: 8) {
                                    Text(ChinaTime.hhmmss(item.ts))
                                        .font(AppFont.monoSmall)
                                        .foregroundStyle(.secondary)
                                    Text(item.kind == "early" ? "早期" : (item.kind == "pool" ? "全池" : "确认"))
                                        .font(AppFont.micro)
                                        .foregroundStyle(item.kind == "early" ? Sem.warn : Sem.info)
                                        .frame(width: 30, alignment: .leading)
                                    Text(item.label)
                                        .font(AppFont.detailSmall)
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                    Text(String(format: "%.2f×", item.ratio))
                                        .font(AppFont.monoSmall)
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.vertical, 4)
                                if item.ts != timeline.last?.ts { TableRule() }
                            }
                        }
                    }
                    .frame(maxHeight: 132)
                }
            }

            Text(verdict)
                .font(AppFont.detailSmall)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .frame(width: 560)
        .task { loadTimeline() }
    }

    private func legend(_ label: String, _ value: Double?) -> some View {
        HStack(spacing: 3) {
            Text(label).font(AppFont.micro).foregroundStyle(.tertiary)
            Text(value.map { String(format: "%.2f", $0) } ?? "—")
                .font(AppFont.micro).foregroundStyle(.secondary).monospacedDigit()
        }
    }

    private func loadTimeline() {
        let events = EtfStore.events(day: ChinaTime.day(), limit: 600)
            .filter { $0.symbol == row.fund.code || $0.symbol.isEmpty == false && $0.symbol == row.fund.code }
        var out: [(Date, String, String, Double)] = []
        for e in events {
            guard let data = e.payload.data(using: .utf8),
                  let o = try? JSONDecoder().decode(EtfObservation.self, from: data),
                  o.code == row.fund.code else { continue }
            out.append((e.ts, e.kind, o.label, o.ratio))
        }
        timeline = out.sorted { $0.0 > $1.0 }
    }
}
// MARK: - 指数 / 全池概览面板
//
// 「点指数卡 → 右边跟着变」显示的就是这块：这一组整体在干什么。
// 没有选具体基金时占位，选了具体基金后换成 `EtfAnalysisPanel`。
struct EtfGroupPanel: View {
    let title: String                 // 指数名 或「全池」
    let rows: [EtfRow]                // 已按指数筛过的行
    let settings: EtfSettings
    let isLive: Bool
    let onPick: (String) -> Void      // 点组内某只 → 切到它的分析

    private struct Item: Identifiable {
        let id: String
        let name: String
        let code: String
        let value: Double?            // 盘中=放量倍数，收盘=累计放量
        let amount: Double?
        let hit: Bool
    }

    private var items: [Item] {
        rows.map { row in
            let v = isLive ? row.window.ratio : (row.cumulativeRatio ?? row.window.ratio)
            let hit = isLive
                ? (row.window.ratio ?? 0) >= settings.volumeRatio && (row.window.amountYi ?? 0) >= settings.minWindowYi
                : (row.cumulativeRatio ?? 0) >= settings.volumeRatio
            return Item(id: row.fund.code, name: row.fund.name, code: row.fund.code,
                        value: v, amount: row.window.amountYi, hit: hit)
        }
        .sorted { ($0.value ?? -1) > ($1.value ?? -1) }
    }

    private var hits: Int { items.filter { $0.hit }.count }
    private var median: Double? { EtfMath.median(items.compactMap { $0.value }) }
    private var totalYi: Double? {
        let list = rows.compactMap { $0.window.amountYi }
        return list.isEmpty ? nil : list.reduce(0, +)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                    .font(AppFont.body.weight(.semibold))
                Text("\(rows.count) 只")
                    .font(AppFont.detailSmall)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text(isLive ? "窗口口径" : "收盘看累计")
                    .font(AppFont.micro)
                    .foregroundStyle(.tertiary)
            }

            HStack(spacing: 8) {
                InsightMetric(label: isLive ? "命中" : "累计达标",
                              value: "\(hits) / \(rows.count)",
                              color: hits > 0 ? Sem.info : .secondary)
                InsightMetric(label: isLive ? "中位放量" : "中位累计",
                              value: median.map { String(format: "%.2f×", $0) } ?? "—",
                              color: (median ?? 0) >= settings.volumeRatio ? Sem.warn : .secondary)
                InsightMetric(label: "合计额",
                              value: totalYi.map { String(format: "%.1f 亿", $0) } ?? "—")
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(isLive ? "组内放量倍数（门槛 \(String(format: "%.2f", settings.volumeRatio))×）"
                            : "组内累计放量（门槛 \(String(format: "%.2f", settings.volumeRatio))×）")
                    .font(AppFont.micro.weight(.semibold))
                    .foregroundStyle(.tertiary)
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(items) { item in
                            Button { onPick(item.code) } label: {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(item.hit ? Sem.info : Tok.dim)
                                        .frame(width: 4, height: 4)
                                    Text(item.name)
                                        .font(AppFont.detailSmall)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer(minLength: 4)
                                    EtfRatioBar(value: item.value, threshold: settings.volumeRatio)
                                    Text(item.value.map { String(format: "%.2f×", $0) } ?? "—")
                                        .font(AppFont.micro)
                                        .foregroundStyle(item.hit ? Sem.info : .secondary)
                                        .monospacedDigit()
                                        .frame(width: 40, alignment: .trailing)
                                }
                                .padding(.vertical, 3)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("看 \(item.name) 的详细分析")
                            if item.id != items.last?.id { TableRule() }
                        }
                    }
                }
                .frame(maxHeight: .infinity)
            }
        }
    }
}

/// 一行小比值条：宽度按该组最大值归一（只在组内比较，不跨组）
struct EtfRatioBar: View {
    let value: Double?
    let threshold: Double

    var body: some View {
        GeometryReader { geo in
            let v = value ?? 0
            let cap = max(threshold * 1.6, 1)
            ZStack(alignment: .leading) {
                Capsule().fill(Tok.dim.opacity(0.35)).frame(height: 4)
                Capsule()
                    .fill(v >= threshold ? Sem.info : Tok.dim)
                    .frame(width: max(2, geo.size.width * CGFloat(min(v / cap, 1))), height: 4)
            }
            .frame(height: 4)
        }
        .frame(width: 46, height: 4)
    }
}
