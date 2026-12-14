import SwiftUI
import AppKit
import SelectedCore

// MARK: - ETF 异动

/// 盘中 ETF 集中成交观察页。
///
/// ## 口径（不许改写成"资金已买入"）
/// 公开行情不披露交易者身份：页面上的每一句结论都带「疑似」，规则强度不是概率，
/// 成交额不是净流入。界面上保留一句固定免责说明（页脚），不要为了版面删掉。
///
/// ## 版面
/// ```
/// ① 四张 KPI：全池方向 / 有效覆盖 / 窗口放量 / 今日事件
/// ② 左：ETF 表（重点在前、观察在后）
///    右：选中标的的判定依据
/// ③ 信号流：当日早期预警 / 单只确认 / 全池信号（可切历史交易日、导出 CSV）
/// ```
struct EtfView: View {
    private let monitor = EtfMonitor.shared

    @State private var selected: String?
    @State private var showSettings = false
    @State private var showPool = false
    @State private var reviewDay = ""            // 空 = 跟随今天
    @State private var exportError: String?

    var body: some View {
        VStack(spacing: 0) {
            PageActionBar {
                statusChips
                ActionBarButton(title: "刷新", isBusy: monitor.refreshing,
                                helpText: "立即补采一轮（非交易时段也可手动核对）") {
                    monitor.refreshNow()
                }
                ActionBarButton(title: "清单", icon: "list.bullet.rectangle", secondary: true,
                                helpText: "管理监控清单与分组") { showPool = true }
                ActionBarButton(title: "参数", icon: "slider.horizontal.3", secondary: true,
                                helpText: "监控阈值与采样口径") { showSettings = true }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    kpiRow
                    tableCard
                    detailCard
                    feedCard
                    Text("公开行情不披露交易者身份。以上为监控清单内 ETF 的规则观察信号，不确认任何特定机构的操作；"
                         + "规则强度不是概率，成交额不是净流入。")
                        .font(AppFont.detailSmall)
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 2)
                }
                .padding(.horizontal, 18)
                .padding(.top, 4)
                .padding(.bottom, 18)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .sheet(isPresented: $showSettings) {
            EtfSettingsSheet(monitor: monitor, isPresented: $showSettings)
        }
        .sheet(isPresented: $showPool) {
            EtfPoolSheet(monitor: monitor, isPresented: $showPool)
        }
        .onAppear {
            monitor.reloadConfig()
            if selected == nil { selected = monitor.pool.first?.code }
        }
    }

    // MARK: - 状态条

    private var statusChips: some View {
        HStack(spacing: 6) {
            Label(sessionLabel, systemImage: "dot.radiowaves.left.and.right")
                .font(.caption.bold())
                .foregroundStyle(monitor.settings.enabled ? Sem.info : .secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Tok.chip, in: Capsule())
                .help("连续交易时段内每 5 秒采样一轮；其余时段不请求行情")
            if let at = monitor.lastQuoteAt {
                Text("行情 \(ChinaTime.hhmmss(at))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help("本轮行情快照的源侧时间")
            }
            Text("基线 \(monitor.baselineReadyCount)/\(monitor.pool.count)")
                .font(.caption)
                .foregroundStyle(monitor.baselineReadyCount >= monitor.pool.count ? .secondary : Sem.warn)
                .help("达到 5 个完整历史交易日才能做放量判定；未就绪的标的一律显示「数据不足」")
            if let err = monitor.lastBaselineError {
                InfoTip(text: err)
            }
        }
    }

    private var sessionLabel: String {
        guard monitor.settings.enabled else { return "已暂停" }
        // ⚠ 时段按**当前时间**算，不跟 `evaluation.session`：收盘后评估会停在上一个状态，
        //   跟着它走会把「已收盘」显示成「下午盘」。
        switch EtfClock.session(now: Date(), holidays: monitor.settings.holidays) {
        case .pre: return "盘前"
        case .am: return "上午盘"
        case .lunch: return "午间休市"
        case .pm: return "下午盘"
        case .after: return "已收盘"
        case .closed: return "休市"
        }
    }

    // MARK: - KPI

    private var kpiRow: some View {
        let ev = monitor.evaluation
        return HStack(spacing: 12) {
            KpiCard(
                title: "全池方向",
                value: ev?.candidate.label ?? "等待采样",
                detail: (ev?.strength ?? 0) > 0 ? "规则强度 \(ev?.strength ?? 0)" : nil,
                tint: ev?.candidate == .buy ? Sem.up : (ev?.candidate == .sell ? Sem.down : .secondary)
            )
            KpiCard(
                title: "有效覆盖",
                value: ev.map { String(format: "%.0f%%", $0.coverage * 100) } ?? "—",
                detail: ev.map { "\($0.validCount)/\($0.coreTotal) 只重点" },
                tint: (ev?.coverage ?? 0) >= monitor.settings.minCoverage ? Sem.info : Sem.warn
            )
            KpiCard(
                title: "窗口放量",
                value: ev?.windowRatio.map { String(format: "%.2f×", $0) } ?? "—",
                detail: ev?.windowAmountYi.map { String(format: "成交 %.1f 亿", $0) },
                tint: (ev?.windowRatio ?? 0) >= monitor.settings.volumeRatio ? Sem.warn : .secondary
            )
            KpiCard(
                title: "今日事件",
                value: "\(monitor.dayCounts.early + monitor.dayCounts.single) 条",
                detail: "早期 \(monitor.dayCounts.early) · 确认 \(monitor.dayCounts.single) · 全池 \(monitor.dayCounts.pool)",
                tint: Sem.info
            )
        }
    }

    // MARK: - 表

    private var tableCard: some View {
        Card("监控清单", subtitle: "窗口 = 最近 \(monitor.settings.windowMinutes) 分钟滚动；倍数相对历史同时段均额") {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    header("名称", width: 150, align: .leading)
                    header("代码", width: 50, align: .leading)
                    header("现价", width: 56, align: .trailing)
                    header("涨跌", width: 56, align: .trailing)
                    header("放量", width: 48, align: .trailing)
                    header("窗口成交", width: 62, align: .trailing)
                    header("窗口涨跌", width: 62, align: .trailing)
                    header("累计放量", width: 56, align: .trailing)
                    header("信号", width: 86, align: .leading)
                }
                .padding(.horizontal, 8)
                .frame(height: TableMetrics.headerHeight)
                TableRule()

                ForEach(monitor.evaluation?.rows ?? [], id: \.fund.code) { row in
                    rowView(row)
                    TableRule()
                }
                if (monitor.evaluation?.rows ?? []).isEmpty {
                    Text(monitor.settings.enabled
                         ? "等待采样：连续交易时段每 5 秒一轮，首轮行情与基线就绪后出数"
                         : "监测已暂停（参数里可重新开启）")
                        .font(AppFont.bodySmall)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 28)
                }
            }
        }
    }

    private func header(_ title: String, width: CGFloat, align: Alignment) -> some View {
        Text(title)
            .font(TableMetrics.headerFont)
            .foregroundStyle(TableMetrics.headerColor)
            .lineLimit(1)
            .frame(width: width, alignment: align)
    }

    private func rowView(_ row: EtfRow) -> some View {
        let q = row.quote
        let isSelected = selected == row.fund.code
        return HStack(spacing: 8) {
            HStack(spacing: 5) {
                Text(row.fund.group == .core ? "重" : "观")
                    .font(AppFont.micro)
                    .foregroundStyle(.secondary)
                    .frame(width: 14)
                    .help(row.fund.group == .core ? "重点：参与全池方向与共振" : "观察：只做单只观察")
                Text(row.fund.name)
                    .font(TableMetrics.rowFont)
                    .lineLimit(1)
            }
            .frame(width: 150, alignment: .leading)

            Text(row.fund.code)
                .font(AppFont.mono)
                .foregroundStyle(.secondary)
                .frame(width: 50, alignment: .leading)

            numeric(q?.price, format: "%.3f", width: 56)
            numeric(q?.pct, format: "%+.2f%%", width: 56,
                    color: (q?.pct ?? 0) >= 0 ? Sem.up : Sem.down)
            numeric(row.window.ratio, format: "%.2f×", width: 48,
                    color: (row.window.ratio ?? 0) >= monitor.settings.volumeRatio ? Sem.warn : .secondary)
            numeric(row.window.amountYi, format: "%.2f 亿", width: 62)
            numeric(row.window.returnPct, format: "%+.2f%%", width: 62,
                    color: (row.window.returnPct ?? 0) >= 0 ? Sem.up : Sem.down)
            numeric(row.cumulativeRatio, format: "%.2f×", width: 56)

            HStack(spacing: 4) {
                Circle()
                    .fill(directionColor(row.window.direction))
                    .frame(width: 5, height: 5)
                Text(row.early?.label ?? row.window.direction.label)
                    .font(AppFont.detailSmall)
                    .foregroundStyle(row.early != nil ? Sem.warn : .secondary)
                    .lineLimit(1)
            }
            .frame(width: 86, alignment: .leading)
        }
        .frame(minHeight: TableMetrics.rowHeight)
        .padding(.horizontal, 8)
        .background(isSelected ? Tok.row : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture { selected = row.fund.code }
        .clickableRow()
        .help(row.window.reason)
    }

    private func numeric(_ value: Double?, format: String, width: CGFloat,
                         color: Color = .primary) -> some View {
        Text(value.map { String(format: format, $0) } ?? "—")
            .font(TableMetrics.rowNumericFont)
            .foregroundStyle(value == nil ? .secondary : color)
            .lineLimit(1)
            .frame(width: width, alignment: .trailing)
    }

    private func directionColor(_ d: EtfDirection) -> Color {
        switch d {
        case .buy: return Sem.up
        case .support: return Sem.warn
        case .sell: return Sem.down
        case .neutral: return .secondary
        default: return Tok.dim
        }
    }

    // MARK: - 详情

    private var detailCard: some View {
        let row = (monitor.evaluation?.rows ?? []).first { $0.fund.code == selected }
        return Card("判定依据", subtitle: row.map { "\($0.fund.name) · \($0.fund.indexName)" }) {
            VStack(alignment: .leading, spacing: 10) {
                if let row {
                    HStack(spacing: 10) {
                        Text(row.window.direction.label)
                            .font(AppFont.body.weight(.semibold))
                            .foregroundStyle(directionColor(row.window.direction))
                        Text(row.window.reason.isEmpty ? "—" : row.window.reason)
                            .font(AppFont.bodySmall)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                        Spacer()
                    }
                    HStack(spacing: 26) {
                        MetricCell(label: "窗口成交额",
                                   value: row.window.amountYi.map { String(format: "%.2f 亿", $0) } ?? "—",
                                   boxed: true)
                        MetricCell(label: "放量倍数",
                                   value: row.window.ratio.map { String(format: "%.2f×", $0) } ?? "—",
                                   boxed: true)
                        MetricCell(label: "方向差额",
                                   value: row.window.imbalance.map { String(format: "%+.1f%%", $0 * 100) } ?? "—",
                                   valueColor: (row.window.imbalance ?? 0) >= 0 ? Sem.up : Sem.down,
                                   boxed: true)
                        MetricCell(label: "窗口涨跌",
                                   value: row.window.returnPct.map { String(format: "%+.3f%%", $0) } ?? "—",
                                   valueColor: (row.window.returnPct ?? 0) >= 0 ? Sem.up : Sem.down,
                                   boxed: true)
                        MetricCell(label: "基线天数",
                                   value: "\(row.window.baselineDays) 日" + (row.window.baselineEstimated ? " · 含估算" : ""),
                                   boxed: true)
                        MetricCell(label: "今日累计放量",
                                   value: row.cumulativeRatio.map { String(format: "%.2f×", $0) } ?? "—",
                                   boxed: true)
                        Spacer(minLength: 0)
                    }
                    if let early = row.early {
                        Text("\(early.label)：\(early.reason)")
                            .font(AppFont.detailSmall)
                            .foregroundStyle(Sem.warn)
                            .lineLimit(2)
                    }
                } else {
                    Text("点击左侧任一行查看窗口、方向与基线依据")
                        .font(AppFont.bodySmall)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - 信号流

    private var feedCard: some View {
        Card("信号流", subtitle: "早期预警按分钟去重；单只确认需连续 \(monitor.settings.confirmMinutes) 个新行情分钟") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Menu(reviewDay.isEmpty ? "今日" : reviewDay) {
                        Button("今日") { reviewDay = "" }
                        ForEach(EtfStore.dates(), id: \.self) { d in
                            Button(d) { reviewDay = d }
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("查看任一有记录的交易日")

                    Text("早期 \(dayStats.early) · 确认 \(dayStats.single) · 全池 \(dayStats.pool)")
                        .font(AppFont.detailSmall)
                        .foregroundStyle(.secondary)

                    Spacer()

                    Button("导出 CSV") { exportCSV() }
                        .btnSecondary()
                        .help("把该交易日的早期预警与确认记录导出为 CSV")
                    if let exportError {
                        Text(exportError).font(AppFont.detailSmall).foregroundStyle(Sem.warn)
                    }
                }

                let events = currentEvents
                if events.isEmpty {
                    Text("该交易日尚无记录。开盘后每 5 秒一轮采样，命中门控的观察才会写入。")
                        .font(AppFont.bodySmall)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 12)
                } else {
                    ForEach(events, id: \.id) { event in
                        eventRow(event)
                        if event.id != events.last?.id { TableRule() }
                    }
                }
            }
        }
    }

    private var dayStats: (early: Int, single: Int, pool: Int) {
        if reviewDay.isEmpty || reviewDay == ChinaTime.day() { return monitor.dayCounts }
        let list = EtfStore.events(day: reviewDay, limit: 5000)
        return (list.filter { $0.kind == "early" }.count,
                list.filter { $0.kind == "single" }.count,
                list.filter { $0.kind == "pool" }.count)
    }

    private var currentEvents: [EtfStore.Event] {
        reviewDay.isEmpty || reviewDay == ChinaTime.day()
            ? monitor.dayEvents
            : EtfStore.events(day: reviewDay, limit: 200)
    }

    @ViewBuilder
    private func eventRow(_ event: EtfStore.Event) -> some View {
        if event.kind == "pool" {
            let fields = poolFields(event.payload)
            HStack(spacing: 8) {
                Text(ChinaTime.hhmmss(event.ts)).font(AppFont.monoSmall).foregroundStyle(.secondary)
                Text(fields.label).font(AppFont.detail.weight(.semibold))
                    .foregroundStyle(fields.signal == "buy" ? Sem.up : (fields.signal == "sell" ? Sem.down : Sem.warn))
                Text(fields.detail).font(AppFont.detailSmall).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.vertical, 3)
        } else if let o = decodeObservation(event.payload) {
            HStack(spacing: 8) {
                Text(ChinaTime.hhmmss(event.ts)).font(AppFont.monoSmall).foregroundStyle(.secondary)
                Text(event.kind == "early" ? "早期" : "确认")
                    .font(AppFont.micro)
                    .foregroundStyle(.secondary)
                    .frame(width: 26)
                Text(o.name).font(TableMetrics.rowFont).lineLimit(1)
                    .frame(width: 150, alignment: .leading)
                Text(o.label).font(AppFont.detailSmall)
                    .foregroundStyle(o.family == "pressure" ? Sem.down : Sem.warn)
                    .lineLimit(1)
                Spacer()
                Text(String(format: "%.2f 亿 · %.2f× · %+.2f%%", o.amountYi, o.ratio, o.returnPct))
                    .font(AppFont.numeric(AppFont.detailSmall))
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 3)
            .help(o.reason)
        }
    }

    private func decodeObservation(_ payload: String) -> EtfObservation? {
        guard let data = payload.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(EtfObservation.self, from: data)
    }

    private func poolFields(_ payload: String) -> (label: String, signal: String, detail: String) {
        guard let data = payload.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ("全池信号", "", "")
        }
        let label = (obj["label"] as? String) ?? "全池信号"
        let signal = (obj["signal"] as? String) ?? ""
        let coverage = (obj["coverage"] as? Double) ?? 0
        let amount = (obj["amount"] as? Double) ?? 0
        let ratio = (obj["ratio"] as? Double) ?? 0
        let detail = String(format: "覆盖 %.0f%% · 窗口 %.1f 亿 · %.2f× · 买入 %d / 卖出 %d",
                            coverage * 100, amount, ratio,
                            (obj["buyCount"] as? Int) ?? 0, (obj["sellCount"] as? Int) ?? 0)
        return (label, signal, detail)
    }

    private func exportCSV() {
        let day = reviewDay.isEmpty ? ChinaTime.day() : reviewDay
        let csv = EtfStore.exportCSV(day: day)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "ETF异动-\(day).csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try csv.write(to: url, atomically: true, encoding: .utf8)
            exportError = nil
        } catch {
            exportError = "导出失败：\(error.localizedDescription)"
        }
    }
}

// MARK: - KPI 卡

private struct KpiCard: View {
    let title: String
    let value: String
    let detail: String?
    var tint: Color = .secondary

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(AppFont.detail)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(AppFont.displayNumeric(19, weight: .semibold))
                    .foregroundStyle(tint)
                    .lineLimit(1)
                Text(detail ?? " ")
                    .font(AppFont.detailSmall)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}