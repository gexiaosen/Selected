import SwiftUI
import SelectedCore

// MARK: - 命中口径（指数卡 / 汇总条 / 组概览共用一份）
//
// 盘中看「窗口倍数 + 金额门槛」；收盘没有窗口，退回当日累计放量（否则整排卡全是 0 命中）。
enum EtfHitRule {
    static func ratio(_ row: EtfRow, isLive: Bool) -> Double? {
        isLive ? row.window.ratio : (row.cumulativeRatio ?? row.window.ratio)
    }

    static func isHit(_ row: EtfRow, settings: EtfSettings, isLive: Bool) -> Bool {
        if isLive {
            return (row.window.ratio ?? 0) >= settings.volumeRatio
                && (row.window.amountYi ?? 0) >= settings.minWindowYi
        }
        return (row.cumulativeRatio ?? 0) >= settings.volumeRatio
    }
}

// MARK: - 卡面（对齐设计稿 `.card`：圆角 16、1pt 发丝边、轻投影）

extension View {
    /// ETF 异动页的卡片外壳：白卡 + hairline + 轻投影；标题坐在卡内左上（不是卡面上方）。
    func etfCard(radius: CGFloat = 16) -> some View {
        modifier(EtfCardSurface(radius: radius))
    }
}

private struct EtfCardSurface: ViewModifier {
    var radius: CGFloat = 16

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(shape.fill(Tok.cardFill)
                .shadow(color: Tok.cardShadow, radius: 10, x: 0, y: 3))
            .overlay(shape.strokeBorder(Tok.hairline, lineWidth: 1))
    }
}

// MARK: - 指数卡片行
//
// 一张卡一个跟踪指数：命中只数当大数字，右侧给中位倍数，底部是组内每只的迷你柱（命中=靛青）。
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
            let ratios = list.compactMap { EtfHitRule.ratio($0, isLive: isLive) }
            return Group(id: name, count: list.count,
                         hits: list.filter { EtfHitRule.isHit($0, settings: settings, isLive: isLive) }.count,
                         medianRatio: EtfMath.median(ratios), ratios: ratios)
        }
        .sorted { a, b in
            let ai = Self.authority.firstIndex(of: a.id) ?? Int.max
            let bi = Self.authority.firstIndex(of: b.id) ?? Int.max
            return ai == bi ? a.id < b.id : ai < bi
        }
    }

    private var totalHits: Int {
        rows.filter { EtfHitRule.isHit($0, settings: settings, isLive: isLive) }.count
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 10) {
                card(id: nil, title: "全部指数", hits: totalHits, count: rows.count,
                     median: EtfMath.median(rows.compactMap { EtfHitRule.ratio($0, isLive: isLive) }),
                     ratios: rows.compactMap { EtfHitRule.ratio($0, isLive: isLive) })
                ForEach(groups) { g in
                    card(id: g.id, title: g.id, hits: g.hits, count: g.count,
                         median: g.medianRatio, ratios: g.ratios)
                }
            }
            .padding(.top, 4)
            .padding(.horizontal, 2)
            .padding(.bottom, 10)
        }
        .scrollIndicators(.hidden)
    }

    private func card(id: String?, title: String, hits: Int, count: Int,
                      median: Double?, ratios: [Double]) -> some View {
        let isOn = selection == id
        let dot: Color = hits >= 2 ? Sem.brand : (hits == 1 ? Sem.warn : Tok.dim)
        return Button { onSelect(id) } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(dot)
                        .frame(width: 6, height: 6)
                    Text(title)
                        .font(AppFont.bodySmall.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 4)
                    Text("\(count) 只")
                        .font(AppFont.detailSmall)
                        .foregroundStyle(.tertiary)
                        .monospacedDigit()
                }
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(hits)")
                        .font(AppFont.displayNumeric(20, weight: .semibold))
                        .foregroundStyle(hits > 0 ? Color.primary : Tok.dim)
                    Text("命中")
                        .font(AppFont.detail)
                        .foregroundStyle(.tertiary)
                    Spacer(minLength: 4)
                    Text(median.map { String(format: "中位 %.2f×", $0) } ?? "中位 —")
                        .font(AppFont.detail)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
                .padding(.top, 6)

                EtfMiniBars(values: ratios, threshold: settings.volumeRatio, height: 16)
                    .padding(.top, 8)
            }
            .padding(.top, 11)
            .padding(.horizontal, 12)
            .padding(.bottom, 9)
            .frame(width: 172, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Tok.cardFill)
                    .shadow(color: Tok.cardShadow, radius: isOn ? 14 : 8, x: 0, y: isOn ? 8 : 3)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(isOn ? Sem.brand : Tok.hairline, lineWidth: isOn ? 1.5 : 1)
            }
            .offset(y: isOn ? -3 : 0)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .motionAware(Mot.value, value: isOn)
        .help("\(title)：命中 \(hits) / \(count) 只；点一下让清单只看这一组，再点回全池")
    }
}

// MARK: - 迷你柱（每只的放量倍数）
//
// 高度按 log 压缩：1× 与 5× 差 5 倍，线性画会把所有常规标的压成一条线。
// 柱宽 flex 平分整行（对齐设计稿的 `.bars i { flex:1 }`）。
struct EtfMiniBars: View {
    let values: [Double]
    let threshold: Double
    let height: CGFloat

    var body: some View {
        let shown = Array(values.prefix(10))
        let peak = max(values.max() ?? 1, threshold * 1.5, 0.01)
        HStack(alignment: .bottom, spacing: 2) {
            if shown.isEmpty {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(Tok.dim)
                    .frame(maxWidth: .infinity)
                    .frame(height: 2)
            } else {
                ForEach(Array(shown.enumerated()), id: \.offset) { _, v in
                    let h = height * CGFloat(log(1 + max(v, 0)) / log(1 + peak))
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(v >= threshold ? Sem.brand : Tok.dim)
                        .frame(maxWidth: .infinity)
                        .frame(height: max(2, h))
                }
            }
        }
        .frame(height: height, alignment: .bottom)
    }
}

// MARK: - 汇总条
//
// 设计稿 `.summary`：一条浅底整条，左侧「指数 沪深300 · 命中 3/4 只 · 中位倍数 4.77×」，
// 右端给「放量：…」名单（全池时给一句读懂口径的提示）。
struct EtfSummaryBar: View {
    let rows: [EtfRow]
    let settings: EtfSettings
    let isLive: Bool
    let indexFilter: String?

    var body: some View {
        let ratios = rows.compactMap { EtfHitRule.ratio($0, isLive: isLive) }
        let med = EtfMath.median(ratios)
        let hitRows = rows.filter { EtfHitRule.isHit($0, settings: settings, isLive: isLive) }
            .sorted { (EtfHitRule.ratio($0, isLive: isLive) ?? 0) > (EtfHitRule.ratio($1, isLive: isLive) ?? 0) }
        let names = hitRows.prefix(3).map(\.fund.name).joined(separator: "、")
        HStack(spacing: 6) {
            if let indexFilter {
                k("指数")
                b(indexFilter)
                k("命中")
                b("\(hitRows.count)/\(rows.count)")
                k("只")
            } else {
                k("全池")
                b("\(rows.count)")
                k("只")
                k("命中")
                b("\(hitRows.count)")
                k("只")
            }
            k("中位倍数")
            b(med.map { String(format: "%.2f×", $0) } ?? "—")
            Spacer(minLength: 12)
            Text(trailing(hitRows: hitRows, names: names))
                .font(AppFont.bodySmall)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Tok.cardFill)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Tok.hairline, lineWidth: 1)
        }
    }

    private func trailing(hitRows: [EtfRow], names: String) -> String {
        if hitRows.isEmpty { return "没有基金达到门槛" }
        if indexFilter == nil { return "命中越分散越像真实需求；只有一只畸高先当异常" }
        return "放量：" + names + (hitRows.count > 3 ? " 等 \(hitRows.count) 只" : "")
    }

    private func k(_ s: String) -> some View {
        Text(s)
            .font(AppFont.bodySmall)
            .foregroundStyle(.tertiary)
    }

    private func b(_ s: String) -> some View {
        Text(s)
            .font(AppFont.bodySmall.weight(.semibold))
            .foregroundStyle(.primary)
            .monospacedDigit()
    }
}

// MARK: - 单只分析面板
//
// 设计稿 `.analysis`：面包屑由 `EtfView.breadcrumb` 给；这里从「方向大字 + 倍数徽章」开始：
//   ① 同时段分位（轨道 + 靛青 pin）
//   ② 窗口内逐分钟成交（亿）
//   ③ 今天落在基线的哪一格（P10/中位/P90 刻度 + 今天针）
//   ④ 方向与累计（方向差额 / 窗口净额 / 今日累计 三格）
//   ⑤ 靛青软底结论条 + 通栏「展开完整详情」
struct EtfAnalysisPanel: View {
    let row: EtfRow
    let settings: EtfSettings
    let isLive: Bool
    let verdict: String
    let onExpand: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            head
            if isLive {
                percentileBlock
                minuteBlock
                distBlock
                directionBlock
            } else {
                closedBlock
            }
            verdictLine
            expandButton
        }
    }

    private var head: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(row.window.direction.label)
                    .font(AppFont.display(17, weight: .semibold))
                    .foregroundStyle(row.window.direction.isActionable ? Color.primary : Color.secondary)
                if let r = row.window.ratio { ratioBadge(r) }
                Spacer(minLength: 0)
            }
            Text(subline)
                .font(AppFont.detail)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .padding(.top, 8)
        .padding(.bottom, 2)
    }

    private var subline: String {
        var parts: [String] = [row.fund.indexName]
        if let s = row.window.start, let e = row.window.end {
            parts.append("窗口 \(hm(s))–\(hm(e))")
        } else {
            parts.append("窗口 \(settings.windowMinutes) 分钟")
        }
        parts.append("基线 \(row.window.baselineDays) 日\(settings.baselineStat.title)")
        return parts.joined(separator: " · ")
    }

    private func hm(_ d: Date) -> String { String(ChinaTime.hhmmss(d).prefix(5)) }

    private func ratioBadge(_ r: Double) -> some View {
        let pass = r >= settings.volumeRatio
        let text = pass ? String(format: "%.2f× ≥ %.2f×", r, settings.volumeRatio)
                        : String(format: "差 %.2f×", max(0, settings.volumeRatio - r))
        let color = pass ? Sem.brand : Sem.warn
        return Text(text)
            .font(AppFont.detailSmall.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(Tok.tint(color, .chip),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .help("窗口成交额 ÷ 基线同时段数值（近 \(settings.baselineDays) 日\(settings.baselineStat.title)），门槛 \(String(format: "%.1f×", settings.volumeRatio))")
    }

    private func block<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(AppFont.detailSmall.weight(.medium))
                .foregroundStyle(.tertiary)
                .kerning(0.6)
            content()
        }
        .padding(.top, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // ① 同时段分位
    private var percentileBlock: some View {
        block("同时段分位") {
            if let p = row.window.percentile {
                VStack(spacing: 2) {
                    EtfPercentileScale(value: p)
                    HStack(spacing: 6) {
                        Text("近 \(row.window.baselineDays) 日最低")
                        Spacer(minLength: 4)
                        Text(String(format: "第 %d 成 · %.0f%%", min(10, Int(p * 10)) + 1, p * 100))
                            .font(AppFont.detailSmall.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        Spacer(minLength: 4)
                        Text("最高")
                    }
                    .font(AppFont.detailSmall)
                    .foregroundStyle(.tertiary)
                }
            } else {
                Text("分位暂不可用：基线或窗口尚未就绪")
                    .font(AppFont.detailSmall)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    // ② 窗口内逐分钟成交
    private var minuteBlock: some View {
        let mins = row.window.minuteAmountsYi ?? []
        let base = row.window.baselineP50Yi
        return block("窗口内逐分钟成交（亿）") {
            VStack(spacing: 4) {
                EtfMinuteBars(values: mins, height: 56,
                              labels: EtfMinuteBars.labels(from: row.window.start, count: mins.count),
                              highlight: base)
                HStack(spacing: 6) {
                    Text(base.map { String(format: "基线同时段中位 %.2f 亿/分钟", $0) } ?? "基线中位 —")
                    Spacer(minLength: 4)
                    Text(row.window.amountYi.map { String(format: "合计 %.2f 亿", $0) } ?? "合计 —")
                }
                .font(AppFont.detailSmall)
                .foregroundStyle(.tertiary)
                .monospacedDigit()
            }
        }
    }

    // ③ 今天落在基线的哪一格
    private var distBlock: some View {
        block("今天落在基线的哪一格") {
            VStack(spacing: 4) {
                EtfBaselineScale(p10: row.window.baselineP10Yi, p50: row.window.baselineP50Yi,
                                 p90: row.window.baselineP90Yi, peak: row.window.baselineMaxYi,
                                 today: row.window.amountYi)
                HStack(spacing: 6) {
                    Text(String(format: "P10 %@ · 中位 %@ · P90 %@ · 最高 %@ 亿",
                                plain(row.window.baselineP10Yi), plain(row.window.baselineP50Yi),
                                plain(row.window.baselineP90Yi), plain(row.window.baselineMaxYi)))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(row.window.ratio.map { String(format: "倍数 %.2f×", $0) } ?? "倍数 —")
                        .monospacedDigit()
                        .lineLimit(1)
                }
                .font(AppFont.detailSmall)
                .foregroundStyle(.tertiary)
            }
        }
    }

    // ④ 方向与累计
    private var directionBlock: some View {
        let imb = row.window.imbalance
        let pass = abs(imb ?? 0) >= settings.imbalance
        return block("方向与累计") {
            HStack(spacing: 9) {
                EtfMetricTile(label: "方向差额",
                              value: imb.map { String(format: "%+.0f%%", $0 * 100) } ?? "—",
                              hint: String(format: "门槛 %.0f%%", settings.imbalance * 100),
                              mark: imb == nil ? nil : pass)
                EtfMetricTile(label: "窗口净额",
                              value: row.window.netYi.map { String(format: "%+.2f 亿", $0) } ?? "—",
                              hint: "窗口内净额",
                              valueColor: (row.window.netYi ?? 0) >= 0 ? Sem.up : Sem.down)
                EtfMetricTile(label: "今日累计",
                              value: row.cumulativeRatio.map { String(format: "%.2f×", $0) } ?? "—",
                              hint: "对比同时段历史",
                              valueColor: (row.cumulativeRatio ?? 0) >= settings.volumeRatio ? Sem.warn : .primary)
            }
        }
    }

    // 收盘 / 暂停：窗口类指标不存在，改说当日与累计，不留空白
    private var closedBlock: some View {
        VStack(alignment: .leading, spacing: 0) {
            block("当日口径") {
                HStack(spacing: 9) {
                    EtfMetricTile(label: "当日成交额",
                                  value: row.quote.map { String(format: "%.1f 亿", $0.amountYuan / 1e8) } ?? "—",
                                  hint: "今日累计")
                    EtfMetricTile(label: "日内涨跌",
                                  value: row.quote.map { String(format: "%+.2f%%", $0.pct) } ?? "—",
                                  hint: "收盘价对比昨收",
                                  valueColor: (row.quote?.pct ?? 0) >= 0 ? Sem.up : Sem.down)
                    EtfMetricTile(label: "五档失衡",
                                  value: row.quote?.book?.imbalance.map { String(format: "%+.0f%%", $0 * 100) } ?? "—",
                                  hint: "盘口买卖挂单",
                                  valueColor: (row.quote?.book?.imbalance ?? 0) >= 0 ? Sem.up : Sem.down)
                }
            }
            block("累计与末窗") {
                HStack(spacing: 9) {
                    EtfMetricTile(label: "累计放量",
                                  value: row.cumulativeRatio.map { String(format: "%.2f×", $0) } ?? "—",
                                  hint: "对比同时段历史",
                                  valueColor: (row.cumulativeRatio ?? 0) >= settings.volumeRatio ? Sem.warn : .primary)
                    EtfMetricTile(label: "末窗涨跌",
                                  value: row.window.returnPct.map { String(format: "%+.3f%%", $0) } ?? "—",
                                  hint: "最后一个完整窗口",
                                  valueColor: (row.window.returnPct ?? 0) >= 0 ? Sem.up : Sem.down)
                    EtfMetricTile(label: "末窗成交额",
                                  value: row.window.amountYi.map { String(format: "%.2f 亿", $0) } ?? "—",
                                  hint: "最后一个完整窗口")
                }
            }
            Text("已收盘：窗口类指标（放量倍数、分位、逐分钟）在下一个连续交易时段重新判定，现在看当日累计口径。")
                .font(AppFont.detailSmall)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
        }
    }

    // ⑤ 靛青软底结论条
    private var verdictLine: some View {
        let parts = splitVerdict(verdict)
        return Text("\(Text(parts.0 + "：").fontWeight(.semibold).foregroundStyle(Color.primary))\(Text(parts.1).foregroundStyle(Color.secondary))")
            .font(AppFont.bodySmall)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Tok.tint(Sem.brand, .chip),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(.top, 12)
    }

    private func splitVerdict(_ s: String) -> (String, String) {
        if let r = s.range(of: "：") {
            return (String(s[..<r.lowerBound]), String(s[r.upperBound...]))
        }
        return ("结论", s)
    }

    private var expandButton: some View {
        Button(action: onExpand) {
            Text("展开完整详情")
                .font(AppFont.bodySmall)
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity)
                .frame(height: 32)
                .background(Tok.cardFill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Tok.hairline, lineWidth: 1)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 12)
        .help("更大的分布图与逐分钟图；双击清单行同样打开")
    }

    private func plain(_ v: Double?) -> String { v.map { String(format: "%.2f", $0) } ?? "—" }
}

// MARK: - 图元

/// 分析卡里的指标格（设计稿 `.metric`：浅底圆角 10、左标签 + 值 + 小字说明）
struct EtfMetricTile: View {
    let label: String
    let value: String
    var hint: String? = nil
    /// 门槛是否通过（画 ✓ / ✗）；nil = 不画
    var mark: Bool? = nil
    var valueColor: Color = .primary

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(label)
                    .font(AppFont.detailSmall)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let mark {
                    Image(systemName: mark ? "checkmark" : "xmark")
                        .font(AppFont.glyph(9).weight(.semibold))
                        .foregroundStyle(mark ? Sem.brand : Sem.warn)
                }
                Spacer(minLength: 0)
            }
            Text(value)
                .font(AppFont.numeric(AppFont.display(15, weight: .semibold)))
                .foregroundStyle(valueColor)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if let hint {
                Text(hint)
                    .font(AppFont.detailSmall)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tok.sunken, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// 同时段分位条（设计稿 `.qscale`：灰轨 + 靛青半填充 + 2pt 靛青针）
struct EtfPercentileScale: View {
    let value: Double?

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let p = min(max(value ?? 0, 0), 1)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(Tok.chipStrong)
                    .frame(width: w, height: 6)
                    .offset(y: 9)
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(Tok.tint(Sem.brand, .strong))
                    .frame(width: w * p, height: 6)
                    .offset(y: 9)
                if value != nil {
                    RoundedRectangle(cornerRadius: 1, style: .continuous)
                        .fill(Sem.brand)
                        .frame(width: 2, height: 16)
                        .offset(x: max(0, min(w - 2, w * p - 1)), y: 4)
                }
            }
            .frame(width: w, height: 26, alignment: .topLeading)
        }
        .frame(height: 26)
    }
}

/// 基线分布轴（设计稿 `.dist`：6pt 轴 + P10/中位/P90 刻度 + 今天靛青针与标签）
struct EtfBaselineScale: View {
    let p10: Double?
    let p50: Double?
    let p90: Double?
    let peak: Double?
    let today: Double?

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let lane = max(1, w - 3)
            let top = max(peak ?? 0, today ?? 0, 0.01)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(Tok.chipStrong)
                    .frame(width: w, height: 6)
                    .offset(y: 14)
                tick(p10, top: top, lane: lane)
                tick(p50, top: top, lane: lane)
                tick(p90, top: top, lane: lane)
                if let xm = pos(p50, top: top, lane: lane), (p50 ?? 0) > 0 {
                    Text("中位")
                        .font(AppFont.detailSmall)
                        .foregroundStyle(.tertiary)
                        .offset(x: clamp(xm, text: "中位", width: w), y: -1)
                }
                if let xt = pos(today, top: top, lane: lane) {
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(Sem.brand)
                        .frame(width: 3, height: 22)
                        .offset(x: xt, y: 6)
                    Text("今天")
                        .font(AppFont.detailSmall.weight(.semibold))
                        .foregroundStyle(Sem.brand)
                        .offset(x: clamp(xt, text: "今天", width: w), y: -1)
                }
            }
            .frame(width: w, height: 34, alignment: .topLeading)
        }
        .frame(height: 34)
    }

    @ViewBuilder
    private func tick(_ v: Double?, top: Double, lane: CGFloat) -> some View {
        if let x = pos(v, top: top, lane: lane) {
            RoundedRectangle(cornerRadius: 1, style: .continuous)
                .fill(Tok.dim)
                .frame(width: 2, height: 16)
                .offset(x: x, y: 9)
        }
    }

    private func pos(_ v: Double?, top: Double, lane: CGFloat) -> CGFloat? {
        guard let v, top > 0 else { return nil }
        return min(max(CGFloat(v / top) * lane, 0), lane)
    }

    /// 标签以刻度为中心，贴边时收进画布（避免「今天」被右缘裁掉）
    private func clamp(_ x: CGFloat, text: String, width: CGFloat) -> CGFloat {
        let half: CGFloat = text.count >= 2 ? 11 : 6
        return min(max(x - half, 0), max(0, width - half * 2))
    }
}

/// 逐分钟成交额柱（设计稿 `.minbars`：柱 3pt 圆角、最高/超基线用靛青，柱下给分钟）
struct EtfMinuteBars: View {
    let values: [Double]
    let height: CGFloat
    var labels: [String] = []
    /// 基线同时段中位：超过它的柱染靛青（nil = 只把最高一根染靛青）
    var highlight: Double? = nil

    /// 从窗口起点推出每根柱的分钟标签（"46" / "47"…）
    static func labels(from start: Date?, count: Int) -> [String] {
        guard count > 0, let start else { return [] }
        let cal = Calendar(identifier: .gregorian)
        return (0..<count).map { i in
            let d = cal.date(byAdding: .minute, value: i, to: start) ?? start
            let text = ChinaTime.hhmmss(d)
            return String(text.dropFirst(3).prefix(2))
        }
    }

    var body: some View {
        if values.count < 2 {
            Text("逐分钟额暂不可用：窗口内采样不足两分钟（断档或刚补齐窗口）")
                .font(AppFont.detailSmall)
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: height)
        } else {
            let peak = max(values.max() ?? 0.01, highlight ?? 0, 0.0001)
            let barArea = max(8, height - 16)
            HStack(alignment: .bottom, spacing: 5) {
                ForEach(Array(values.enumerated()), id: \.offset) { i, v in
                    VStack(spacing: 3) {
                        Spacer(minLength: 0)
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(isHigh(v) ? Sem.brand : Tok.tint(Sem.brand, .strong))
                            .frame(height: max(3, barArea * CGFloat(v / peak)))
                        if i < labels.count {
                            Text(labels[i])
                                .font(AppFont.detailSmall)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                                .monospacedDigit()
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: height, alignment: .bottom)
        }
    }

    private func isHigh(_ v: Double) -> Bool {
        if let h = highlight, h > 0 { return v >= h }
        return v == (values.max() ?? 0)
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
        rows.compactMap { EtfHitRule.ratio($0, isLive: isLive) }
    }

    private var hits: Int {
        rows.filter { EtfHitRule.isHit($0, settings: settings, isLive: isLive) }.count
    }

    private var ups: Int { rows.filter { ($0.quote?.pct ?? 0) > 0 }.count }
    private var downs: Int { rows.filter { ($0.quote?.pct ?? 0) < 0 }.count }
    private var totalYi: Double { rows.compactMap { $0.quote?.amountYuan }.reduce(0, +) / 1e8 }
    private var median: Double? { EtfMath.median(values) }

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

    private var badgeText: String {
        hits >= 2 ? "指数级共振" : (hits == 1 ? "单只放量" : "无放量")
    }

    private var badgeColor: Color {
        hits >= 2 ? Sem.brand : (hits == 1 ? Sem.warn : Sem.warn)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(hits) / \(rows.count) 只命中")
                        .font(AppFont.display(17, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(badgeText)
                        .font(AppFont.detailSmall.weight(.medium))
                        .foregroundStyle(badgeColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Tok.tint(badgeColor, .chip),
                                    in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    Spacer(minLength: 0)
                }
                Text(title == "全池"
                     ? "点指数卡缩小范围，或点左侧某只看它的分析"
                     : "该指数下所有基金的窗口汇总")
                    .font(AppFont.detail)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            .padding(.top, 8)
            .padding(.bottom, 2)

            block("命中分布") {
                HStack(spacing: 9) {
                    EtfMetricTile(label: "命中只数", value: "\(hits) / \(rows.count)",
                                  hint: isLive
                                    ? String(format: "≥%.1f× 且 ≥%.1f 亿", settings.volumeRatio, settings.minWindowYi)
                                    : String(format: "累计放量 ≥%.1f×", settings.volumeRatio),
                                  valueColor: hits > 0 ? Sem.brand : .primary)
                    EtfMetricTile(label: "中位倍数",
                                  value: median.map { String(format: "%.2f×", $0) } ?? "—",
                                  hint: "抗单只极值",
                                  valueColor: (median ?? 0) >= settings.volumeRatio ? Sem.warn : .primary)
                    EtfMetricTile(label: "当日合计", value: String(format: "%.0f 亿", totalYi),
                                  hint: "组内成交额")
                }
            }

            block("高低与涨跌") {
                HStack(spacing: 9) {
                    EtfMetricTile(label: "最高",
                                  value: values.max().map { String(format: "%.2f×", $0) } ?? "—",
                                  hint: "组内最大倍数",
                                  valueColor: (values.max() ?? 0) >= settings.volumeRatio ? Sem.warn : .primary)
                    EtfMetricTile(label: "最低",
                                  value: values.min().map { String(format: "%.2f×", $0) } ?? "—",
                                  hint: "组内最小倍数")
                    EtfMetricTile(label: "上涨 / 下跌", value: "\(ups) / \(downs)",
                                  hint: "按日内涨跌计",
                                  valueColor: ups >= downs ? Sem.up : Sem.down)
                }
            }

            block(isLive ? "倍数分布（窗口）" : "倍数分布（累计）") {
                VStack(spacing: 5) {
                    let peak = max(buckets.map { $0.count }.max() ?? 1, 1)
                    ForEach(Array(buckets.enumerated()), id: \.offset) { _, b in
                        HStack(spacing: 8) {
                            Text(b.label)
                                .font(AppFont.detailSmall)
                                .foregroundStyle(.secondary)
                                .frame(width: 52, alignment: .leading)
                                .monospacedDigit()
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Tok.chipStrong).frame(height: 6)
                                    Capsule()
                                        .fill(b.label == "<1×" ? Tok.dim : Sem.brand)
                                        .frame(width: b.count == 0 ? 0
                                                : max(3, geo.size.width * CGFloat(b.count) / CGFloat(peak)),
                                               height: 6)
                                }
                                .frame(height: 6)
                            }
                            .frame(height: 6)
                            Text("\(b.count)")
                                .font(AppFont.detailSmall)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                                .frame(width: 22, alignment: .trailing)
                        }
                    }
                }
            }
        }
    }

    private func block<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(AppFont.detailSmall.weight(.medium))
                .foregroundStyle(.tertiary)
                .kerning(0.6)
            content()
        }
        .padding(.top, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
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
            header

            HStack(spacing: 9) {
                EtfMetricTile(label: "现价",
                              value: row.quote.map { String(format: "%.3f", $0.price) } ?? "—",
                              hint: "最后成交价")
                EtfMetricTile(label: "日内涨跌",
                              value: row.quote.map { String(format: "%+.2f%%", $0.pct) } ?? "—",
                              hint: "对比昨收",
                              valueColor: (row.quote?.pct ?? 0) >= 0 ? Sem.up : Sem.down)
                EtfMetricTile(label: "窗口涨跌",
                              value: row.window.returnPct.map { String(format: "%+.3f%%", $0) } ?? "—",
                              hint: "窗口起止价差",
                              valueColor: (row.window.returnPct ?? 0) >= 0 ? Sem.up : Sem.down)
            }
            HStack(spacing: 9) {
                EtfMetricTile(label: "窗口成交额",
                              value: row.window.amountYi.map { String(format: "%.2f 亿", $0) } ?? "—",
                              hint: String(format: "窗口 %d 分钟", settings.windowMinutes))
                EtfMetricTile(label: "放量倍数",
                              value: row.window.ratio.map { String(format: "%.2f×", $0) } ?? "—",
                              hint: String(format: "门槛 %.1f×", settings.volumeRatio),
                              mark: row.window.ratio.map { $0 >= settings.volumeRatio },
                              valueColor: (row.window.ratio ?? 0) >= settings.volumeRatio ? Sem.warn : .primary)
                EtfMetricTile(label: "同时段分位",
                              value: row.window.percentile.map { String(format: "%.0f%%", $0 * 100) } ?? "—",
                              hint: "近 \(row.window.baselineDays) 日")
            }
            HStack(spacing: 9) {
                EtfMetricTile(label: "方向差额",
                              value: row.window.imbalance.map { String(format: "%+.0f%%", $0 * 100) } ?? "—",
                              hint: String(format: "门槛 %.0f%%", settings.imbalance * 100),
                              mark: row.window.imbalance.map { abs($0) >= settings.imbalance })
                EtfMetricTile(label: "窗口净额",
                              value: row.window.netYi.map { String(format: "%+.2f 亿", $0) } ?? "—",
                              hint: "窗口内净额",
                              valueColor: (row.window.netYi ?? 0) >= 0 ? Sem.up : Sem.down)
                EtfMetricTile(label: "今日累计",
                              value: row.cumulativeRatio.map { String(format: "%.2f×", $0) } ?? "—",
                              hint: "对比同时段历史")
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("基线分布 · \(row.window.baselineDays) 日同时段 · \(settings.baselineStat.title)")
                    .font(AppFont.detailSmall.weight(.medium))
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
                    .font(AppFont.detailSmall.weight(.medium))
                    .foregroundStyle(.tertiary)
                let mins = row.window.minuteAmountsYi ?? []
                EtfMinuteBars(values: mins, height: 56,
                              labels: EtfMinuteBars.labels(from: row.window.start, count: mins.count),
                              highlight: row.window.baselineP50Yi)
            }

            VStack(alignment: .leading, spacing: 5) {
                Text("今日信号")
                    .font(AppFont.detailSmall.weight(.medium))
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
                                    Circle()
                                        .fill(item.kind == "early" ? Sem.warn : Sem.brand)
                                        .frame(width: 6, height: 6)
                                    Text(item.kind == "early" ? "早期" : "确认")
                                        .font(AppFont.detailSmall.weight(.medium))
                                        .foregroundStyle(item.kind == "early" ? Sem.warn : Sem.brand)
                                        .frame(width: 30, alignment: .leading)
                                    Text(item.label)
                                        .font(AppFont.bodySmall)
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
                .font(AppFont.bodySmall.weight(.medium))
                .foregroundStyle(Color.primary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Tok.tint(Sem.brand, .chip),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .padding(20)
        .frame(width: 640)
        .task { loadTimeline() }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(row.fund.name)
                .font(AppFont.display(15, weight: .semibold))
            Text(row.fund.code)
                .font(AppFont.monoSmall)
                .foregroundStyle(.secondary)
            Text(row.fund.indexName)
                .font(AppFont.detail)
                .foregroundStyle(.tertiary)
            Spacer(minLength: 0)
            Text(row.window.direction.label)
                .font(AppFont.detail.weight(.medium))
                .foregroundStyle(row.window.direction.isActionable ? Sem.brand : .secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(Tok.tint(Sem.brand, .chip),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            Button { onClose() } label: {
                Image(systemName: "xmark")
                    .font(AppFont.glyph(10).weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .background(Tok.chip, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
        }
    }

    private func legend(_ label: String, _ value: Double?) -> some View {
        HStack(spacing: 3) {
            Text(label).font(AppFont.detailSmall).foregroundStyle(.tertiary)
            Text(value.map { String(format: "%.2f", $0) } ?? "—")
                .font(AppFont.detailSmall).foregroundStyle(.secondary).monospacedDigit()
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