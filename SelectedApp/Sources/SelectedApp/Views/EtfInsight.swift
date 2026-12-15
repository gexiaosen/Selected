import SwiftUI
import SelectedCore

// MARK: - 指数卡片行
//
// 一张卡一个跟踪指数：命中只数当大数字，下面是组内每只的倍数迷你柱（命中=靛蓝）。
// 点卡 = 清单只看这个指数，再点同卡回全池。
//
// 排序口径（老板要求「按权威性」）：不按命中数，按**指数在市场里的地位**：
//   ① 沪深300（最通用的业绩基准）② 上证50（沪市核心蓝筹）③ 中证A500（新一代行业中性宽基）
//   ④ 中证500 ⑤ 中证1000（中盘 / 小盘基准）⑥ 中证800（大中盘合并）
//   ⑦ 创业板指 ⑧ 创业板50 ⑨ 科创50（成长板块）⑩ 深证100 ⑪ 上证180 ⑫ 上证综指
//   ⑬ 上证180金融（单一行业，垫底）
struct EtfIndexCards: View {
    let rows: [EtfRow]
    let settings: EtfSettings
    /// 盘中看窗口倍数；收盘没有窗口，退回当日累计放量（否则整排卡全是 0 命中）
    let isLive: Bool
    let selection: String?
    let onSelect: (String?) -> Void

    private static let authority = [
        "沪深300", "上证50", "中证A500", "中证500", "中证1000", "中证800",
        "创业板", "创业板50", "科创50", "深证100", "上证180", "上证综合", "上证180金融",
    ]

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
            return Group(id: name, count: list.count, hits: list.filter { hit($0) }.count,
                         medianRatio: EtfMath.median(ratios), ratios: ratios)
        }
        .sorted { a, b in
            let ai = Self.authority.firstIndex(of: a.id) ?? Int.max
            let bi = Self.authority.firstIndex(of: b.id) ?? Int.max
            return ai == bi ? a.id < b.id : ai < bi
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
                card(id: nil, title: "全部指数", hits: totalHits, count: rows.count,
                     median: EtfMath.median(rows.compactMap { ratio($0) }),
                     ratios: rows.compactMap { ratio($0) })
                ForEach(groups) { g in
                    card(id: g.id, title: g.id, hits: g.hits, count: g.count,
                         median: g.medianRatio, ratios: g.ratios)
                }
            }
            .padding(.vertical, 2)
            .padding(.horizontal, 2)
        }
        .scrollIndicators(.hidden)
    }

    private func card(id: String?, title: String, hits: Int, count: Int,
                      median: Double?, ratios: [Double]) -> some View {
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
        .help("\(title)：命中 \(hits) / \(count) 只；点一下让清单只看这一组，再点回全池")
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
// 清单里已经有现价/涨跌/当日额，这里不重复罗列，而是回答四个问题：
//   ① 今天这 5 分钟在历史里算多大（分位 + 基线分布）
//   ② 这 5 分钟的钱是怎么进的（逐分钟柱）
//   ③ 价、量、方向三条门槛各差多少
//   ④ 这只今天出过哪些信号（时间轴）
struct EtfAnalysisPanel: View {
    let row: EtfRow
    let settings: EtfSettings
    let isLive: Bool
    let verdict: String
    let onExpand: () -> Void

    @State private var timeline: [Signal] = []

    struct Signal: Identifiable {
        let id: String
        let ts: Date
        let kind: String
        let label: String
        let ratio: Double
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            metrics
            if isLive {
                baselineBlock
                minuteBlock
                gateBlock
            } else {
                closedBlock
            }
            timelineBlock
            Text(verdict)
                .font(AppFont.detailSmall)
                .foregroundStyle(row.window.direction.isActionable ? Sem.info : .secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("展开完整详情", action: onExpand)
                .btnSecondary()
                .help("更大的分布图与逐分钟图；双击清单行同样打开")
        }
        .task(id: "\(row.fund.code)-\(isLive)") { loadTimeline() }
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
                Text(String(format: "分位 %.0f%%", p * 100))
                    .font(AppFont.detailSmall)
                    .foregroundStyle(p >= 0.9 ? Sem.warn : .secondary)
                    .monospacedDigit()
            }
        }
    }

    // 指标：清单里没有的那几项（现价/涨跌清单已有，不重复）
    private var metrics: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                InsightMetric(label: "窗口成交额",
                              value: row.window.amountYi.map { String(format: "%.2f 亿", $0) } ?? "—")
                InsightMetric(label: "窗口涨跌",
                              value: row.window.returnPct.map { String(format: "%+.3f%%", $0) } ?? "—",
                              color: (row.window.returnPct ?? 0) >= 0 ? Sem.up : Sem.down)
                InsightMetric(label: "方向差额",
                              value: row.window.imbalance.map { String(format: "%+.0f%%", $0 * 100) } ?? "—",
                              color: abs(row.window.imbalance ?? 0) >= settings.imbalance ? Sem.info : .secondary)
            }
            HStack(spacing: 6) {
                InsightMetric(label: "窗口净额",
                              value: row.window.netYi.map { String(format: "%+.2f 亿", $0) } ?? "—",
                              color: (row.window.netYi ?? 0) >= 0 ? Sem.up : Sem.down)
                InsightMetric(label: "累计放量",
                              value: row.cumulativeRatio.map { String(format: "%.2f×", $0) } ?? "—",
                              color: (row.cumulativeRatio ?? 0) >= settings.volumeRatio ? Sem.warn : .secondary)
                InsightMetric(label: "基线天数",
                              value: "\(row.window.baselineDays) 日",
                              color: row.window.baselineDays >= settings.baselineMinDays ? .secondary : Sem.warn)
            }
        }
    }

    // 收盘：窗口类指标不存在，改说当日与基线状态，不留大片空白
    private var closedBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                InsightMetric(label: "当日成交额",
                              value: row.quote.map { String(format: "%.1f 亿", $0.amountYuan / 1e8) } ?? "—")
                InsightMetric(label: "日内涨跌",
                              value: row.quote.map { String(format: "%+.2f%%", $0.pct) } ?? "—",
                              color: (row.quote?.pct ?? 0) >= 0 ? Sem.up : Sem.down)
                InsightMetric(label: "五档失衡",
                              value: row.quote?.book?.imbalance.map { String(format: "%+.0f%%", $0 * 100) } ?? "—",
                              color: (row.quote?.book?.imbalance ?? 0) >= 0 ? Sem.up : Sem.down)
            }
            Text("已收盘：窗口类指标（放量倍数、分位、逐分钟）在下一个连续交易时段重新判定，现在看当日累计口径。")
                .font(AppFont.micro)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // ① 基线分布：轴只画刻度与今天的位置，四个数值改成下面一行文字 —— 标签不再互相压
    private var baselineBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("基线分布")
                    .font(AppFont.micro.weight(.semibold))
                    .foregroundStyle(.tertiary)
                Text("\(row.window.baselineDays) 日同时段")
                    .font(AppFont.micro)
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 0)
                if let a = row.window.amountYi, let m = row.window.baselineP50Yi, m > 0 {
                    Text(String(format: "中位的 %.1f 倍", a / m))
                        .font(AppFont.micro)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            EtfBaselineScale(p10: row.window.baselineP10Yi, p50: row.window.baselineP50Yi,
                             p90: row.window.baselineP90Yi, peak: row.window.baselineMaxYi,
                             today: row.window.amountYi)
            HStack(spacing: 10) {
                legend("P10", row.window.baselineP10Yi)
                legend("中位", row.window.baselineP50Yi)
                legend("P90", row.window.baselineP90Yi)
                legend("最高", row.window.baselineMaxYi)
            }
        }
    }

    private func legend(_ label: String, _ value: Double?) -> some View {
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
            EtfMinuteBars(values: row.window.minuteAmountsYi ?? [], height: 30)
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

    // ④ 今日信号时间轴
    private var timelineBlock: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("今日信号 \(timeline.count)")
                .font(AppFont.micro.weight(.semibold))
                .foregroundStyle(.tertiary)
            if timeline.isEmpty {
                Text("这只今天还没有落库信号。命中门槛的那一分钟才会写一条。")
                    .font(AppFont.micro)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(timeline) { item in
                            HStack(spacing: 6) {
                                Text(ChinaTime.hhmmss(item.ts))
                                    .font(AppFont.monoSmall)
                                    .foregroundStyle(.secondary)
                                Text(item.kind == "early" ? "早期" : "确认")
                                    .font(AppFont.micro)
                                    .foregroundStyle(item.kind == "early" ? Sem.warn : Sem.info)
                                    .frame(width: 26, alignment: .leading)
                                Text(item.label)
                                    .font(AppFont.micro)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                                Text(String(format: "%.2f×", item.ratio))
                                    .font(AppFont.monoSmall)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            .padding(.vertical, 3)
                            if item.id != timeline.last?.id { TableRule() }
                        }
                    }
                }
                .frame(maxHeight: 96)
            }
        }
    }

    private func loadTimeline() {
        let events = EtfStore.events(day: ChinaTime.day(), limit: 800)
        var out: [Signal] = []
        for e in events {
            guard let data = e.payload.data(using: .utf8),
                  let o = try? JSONDecoder().decode(EtfObservation.self, from: data),
                  o.code == row.fund.code else { continue }
            out.append(Signal(id: "e\(e.id)", ts: e.ts, kind: e.kind, label: o.label, ratio: o.ratio))
        }
        timeline = out.sorted { $0.ts > $1.ts }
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
                .lineLimit(1)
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

/// 基线分布轴：一条灰轨 + P10/中位/P90/最高 刻度 + 今天的位置（靛蓝针）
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

// MARK: - 指数 / 全池分析面板
//
// 只给**指标**，不列清单（清单在左边已经是了）。
struct EtfGroupPanel: View {
    let title: String
    let rows: [EtfRow]
    let settings: EtfSettings
    let isLive: Bool

    private var values: [Double] {
        rows.compactMap { isLive ? $0.window.ratio : ($0.cumulativeRatio ?? $0.window.ratio) }
    }

    private var hits: Int {
        rows.filter { row in
            if isLive {
                return (row.window.ratio ?? 0) >= settings.volumeRatio
                    && (row.window.amountYi ?? 0) >= settings.minWindowYi
            }
            return (row.cumulativeRatio ?? 0) >= settings.volumeRatio
        }.count
    }

    private var ups: Int { rows.filter { ($0.quote?.pct ?? 0) > 0 }.count }
    private var downs: Int { rows.filter { ($0.quote?.pct ?? 0) < 0 }.count }
    private var totalYi: Double { rows.compactMap { $0.quote?.amountYuan }.reduce(0, +) / 1e8 }

    /// 倍数分档：直方图比列表更能一眼看出「是普遍放量，还是个别异常」
    private var buckets: [(label: String, count: Int)] {
        let edges: [(String, (Double) -> Bool)] = [
            ("<1×", { $0 < 1 }),
            ("1–1.5×", { $0 >= 1 && $0 < 1.5 }),
            ("1.5–2.5×", { $0 >= 1.5 && $0 < 2.5 }),
            ("2.5–4×", { $0 >= 2.5 && $0 < 4 }),
            ("≥4×", { $0 >= 4 }),
        ]
        return edges.map { (label, test) in (label, values.filter(test).count) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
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

            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    InsightMetric(label: isLive ? "命中" : "累计达标",
                                  value: "\(hits) / \(rows.count)",
                                  color: hits > 0 ? Sem.info : .secondary)
                    InsightMetric(label: isLive ? "中位放量" : "中位累计",
                                  value: EtfMath.median(values).map { String(format: "%.2f×", $0) } ?? "—",
                                  color: (EtfMath.median(values) ?? 0) >= settings.volumeRatio ? Sem.warn : .secondary)
                    InsightMetric(label: "当日合计", value: String(format: "%.0f 亿", totalYi))
                }
                HStack(spacing: 6) {
                    InsightMetric(label: "最高", value: values.max().map { String(format: "%.2f×", $0) } ?? "—",
                                  color: (values.max() ?? 0) >= settings.volumeRatio ? Sem.warn : .secondary)
                    InsightMetric(label: "最低", value: values.min().map { String(format: "%.2f×", $0) } ?? "—")
                    InsightMetric(label: "上涨 / 下跌", value: "\(ups) / \(downs)",
                                  color: ups >= downs ? Sem.up : Sem.down)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(isLive ? "倍数分布（窗口）" : "倍数分布（累计）")
                    .font(AppFont.micro.weight(.semibold))
                    .foregroundStyle(.tertiary)
                let peak = max(buckets.map { $0.count }.max() ?? 1, 1)
                ForEach(Array(buckets.enumerated()), id: \.offset) { _, b in
                    HStack(spacing: 6) {
                        Text(b.label)
                            .font(AppFont.micro)
                            .foregroundStyle(.secondary)
                            .frame(width: 52, alignment: .leading)
                            .monospacedDigit()
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Tok.dim.opacity(0.28)).frame(height: 6)
                                Capsule()
                                    .fill(b.label == "<1×" ? Tok.dim : Sem.info)
                                    .frame(width: max(b.count == 0 ? 0 : 3,
                                                      geo.size.width * CGFloat(b.count) / CGFloat(peak)),
                                           height: 6)
                            }
                            .frame(height: 6)
                        }
                        .frame(height: 6)
                        Text("\(b.count)")
                            .font(AppFont.micro)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .frame(width: 22, alignment: .trailing)
                    }
                }
            }
        }
    }
}

// MARK: - 完整详情弹窗
//
// 比分析卡多出来的：更大的分布轴/逐分钟图 + 今天这只的完整信号时间轴。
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
                                    Text(item.kind == "early" ? "早期" : "确认")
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
        let events = EtfStore.events(day: ChinaTime.day(), limit: 800)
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