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
/// ## 版面（2026-12-15 改版）
/// ```
/// ① 结论条：全池方向 / 有效覆盖 / 中位倍数 / 今日事件（一张卡，不再占四张）
/// ② 左右并排：左 = 监控清单（内部滚动，列头可排序）
///              右 = 判定依据（每条门槛打勾，直接说"差多少"）
/// ③ 信号流：按 全池 / 确认 / 早期 三段分组；同分钟同方向合并成一行；
///    可切「时间线 / 按标的」，可筛阶段、方向族、只看强信号、搜索标的
/// ```
/// ## 设置
/// 参数统一在「设置 › ETF 异动」；本页右上只留「刷新」与「清单」（清单是数据不是参数）。
struct EtfView: View {
    private let monitor = EtfMonitor.shared

    @State private var selected: String?
    @State private var showPool = false
    @State private var reviewDay = ""            // 空 = 跟随今天
    @State private var exportError: String?
    @State private var sortKey: EtfSortKey = .none
    @State private var showDayMenu = false
    @State private var dayRows: [EtfDayRow] = []

    // 信号流
    @State private var stage: EtfFeedStage = .all
    @State private var family: EtfFeedFamily = .all
    @State private var mode: EtfFeedMode = .timeline
    @State private var strongOnly = false
    @State private var search = ""
    @State private var feedLimit = 300
    @State private var feedEvents: [EtfStore.Event] = []
    @State private var expanded: Set<String> = []
    @State private var earlyExpanded = false

    var body: some View {
        VStack(spacing: 0) {
            PageActionBar {
                statusChips
                ActionBarButton(title: "刷新", isBusy: monitor.refreshing,
                                helpText: "立即补采一轮（非交易时段也可手动核对）") {
                    monitor.refreshNow()
                }
                ActionBarButton(title: "清单", icon: "list.bullet.rectangle", secondary: true,
                                helpText: "管理监控清单与分组（参数在「设置 › ETF 异动」）") { showPool = true }
            }
            // ⚠ 本页的状态徽章比别的页多（时段 / 行情时刻 / 基线就绪），整条顶栏本来就比
            //   单颗按钮高，落在 -37 提上来的带区里会更贴窗口上沿（2026-12-15 老板：
            //   「中午休市的提示太靠边」）⇒ 只在本页补 8pt，别的页保持原样。
            .padding(.top, 8)
            // ⚠ 版面必须按**可用宽度**选排布，不能写死并排（2026-12-15 实机事故）：
            //   11 列清单的固定列宽合计 ≈ 850，右侧判定依据 470，并排至少要 1340 才装得下。
            //   在 1120 最小窗口里（详情区 976）硬并排 ⇒ 内容比视口宽，而 macOS 的
            //   ScrollView **不裁剪溢出**、把超宽内容居中绘制 ⇒ 卡片被画到侧栏底下、
            //   右缘被窗口切掉。窄窗口一律上下排，宽窗口才并排。
            GeometryReader { geo in
                let wide = geo.size.width >= Layout.sideBySideMin
                ScrollView {
                    VStack(alignment: .leading, spacing: Layout.stackGap) {
                        kpiStrip
                        if wide {
                            HStack(alignment: .top, spacing: Layout.stackGap) {
                                tableCard
                                detailCard(width: Layout.detailWidth)
                            }
                            .frame(height: Layout.monitorRowHeight)
                        } else {
                            VStack(spacing: Layout.stackGap) {
                                tableCard.frame(height: Layout.stackedTableHeight)
                                detailCard(width: nil)
                            }
                        }
                        feedCard
                        Text("公开行情不披露交易者身份。以上为监控清单内 ETF 的规则观察信号，不确认任何特定机构的操作；"
                             + "规则强度不是概率，成交额不是净流入。")
                            .font(AppFont.detailSmall)
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Layout.pageInset)
                    .padding(.top, 4)
                    .padding(.bottom, 18)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .sheet(isPresented: $showPool) {
            EtfPoolSheet(monitor: monitor, isPresented: $showPool)
                .presentationSizing(.fitted)
        }
        .onAppear {
            monitor.reloadConfig()
            if selected == nil || !monitor.pool.contains(where: { $0.code == selected }) {
                selected = (monitor.pool.first { $0.group == .core } ?? monitor.pool.first)?.code
            }
        }
        .task(id: feedTaskKey) { reloadFeed() }
        .onChange(of: monitor.dayEvents.count) { _, _ in
            if activeDay == today { reloadFeed() }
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
                .help("连续交易时段内每 \(monitor.settings.sampleSeconds) 秒采样一轮；其余时段不请求行情")
            if let at = monitor.lastQuoteAt {
                Text("行情 \(ChinaTime.hhmmss(at))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help("本轮行情快照的源侧时间；超过 \(monitor.settings.freshSeconds) 秒即视为过期")
            }
            Text("基线 \(monitor.baselineReadyCount)/\(monitor.pool.count)")
                .font(.caption)
                .foregroundStyle(monitor.baselineReadyCount >= monitor.pool.count ? .secondary : Sem.warn)
                .help("达到 \(monitor.settings.baselineMinDays) 个完整历史交易日才能做放量判定；未就绪的标的一律显示「数据不足」")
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

    // MARK: - 结论条

    private var kpiStrip: some View {
        let ev = monitor.evaluation
        let dir = ev?.candidate
        return Card {
            HStack(spacing: 0) {
                MetricCell(label: "全池方向",
                           value: ev?.candidate.label ?? "等待采样",
                           valueColor: dir == .buy ? Sem.up : (dir == .sell ? Sem.down : .secondary),
                           trailing: (ev?.strength ?? 0) > 0 ? "强度 \(ev?.strength ?? 0)" : nil)
                    .help((ev?.reasons ?? []).joined(separator: "；"))
                stripDivider
                MetricCell(label: "有效覆盖",
                           value: isLive ? (ev.map { String(format: "%.0f%%", $0.coverage * 100) } ?? "—") : "—",
                           valueColor: isLive && (ev?.coverage ?? 0) >= monitor.settings.minCoverage ? Sem.info : .secondary,
                           trailing: isLive ? ev.map { "\($0.validCount)/\($0.coreTotal) 只" } : "收盘不判窗口")
                    .help("有完整量价窗口的重点 ETF 占比；方向字段另外统计，源降级时只影响方向判据")
                stripDivider
                MetricCell(label: "窗口放量",
                           value: isLive ? (ev?.medianRatio.map { String(format: "%.2f×", $0) } ?? "—") : "—",
                           valueColor: isLive && (ev?.medianRatio ?? 0) >= monitor.settings.volumeRatio ? Sem.warn : .secondary,
                           trailing: isLive ? "中位 · 命中 \(ev?.hitCount ?? 0) 只" : "收盘不判窗口")
                    .help("命中放量门槛的标的中位倍数（不是总额比值：总额会被一两只大票主导）")
                stripDivider
                MetricCell(label: "今日事件",
                           value: "\(monitor.dayCounts.early + monitor.dayCounts.single) 条",
                           trailing: "早期 \(monitor.dayCounts.early) · 确认 \(monitor.dayCounts.single) · 全池 \(monitor.dayCounts.pool)")
                    .help("今日落库的早期预警与单只确认条数（全池信号单列）")
            }
        }
    }

    private var stripDivider: some View {
        Rectangle().fill(Tok.hairline).frame(width: 1, height: 34).padding(.horizontal, 14)
    }

    // MARK: - 版面常量

    /// 版面尺寸的唯一出口。**任何固定宽都必须落在这里**，否则窄窗口会横向溢出
    /// （ScrollView 不裁剪 ⇒ 画到侧栏底下）。
    private enum Layout {
        static let pageInset: CGFloat = 18
        static let stackGap: CGFloat = 14
        /// 并排下限：清单最小宽 + 判定依据 + 间距 + 两侧留白（见 `tableMinWidth`）
        static let sideBySideMin: CGFloat = 1360
        static let detailWidth: CGFloat = 430
        /// 清单内容的真实最小宽：10 列固定宽 674 + 名称列 150 + 左右 inset 24
        static let tableMinWidth: CGFloat = 848
        static let monitorRowHeight: CGFloat = 430
        static let stackedTableHeight: CGFloat = 380
    }

    // MARK: - 表

    /// 表格列宽的唯一出口（表头与数据行必须同源，否则列会错位）
    private enum Col {
        static let code: CGFloat = 58
        static let price: CGFloat = 66
        static let pct: CGFloat = 70
        static let ratio: CGFloat = 66
        static let percentile: CGFloat = 52
        static let amount: CGFloat = 82
        static let ret: CGFloat = 74
        static let imbalance: CGFloat = 70
        static let cumulative: CGFloat = 64
        static let signal: CGFloat = 72
        static let inset: CGFloat = 12
        static let gap: CGFloat = 4
    }

    private var rows: [EtfRow] { monitor.evaluation?.rows ?? [] }
    private var coreRows: [EtfRow] { sorted(rows.filter { $0.fund.group == .core }) }
    private var watchRows: [EtfRow] { sorted(rows.filter { $0.fund.group == .watch }) }

    private func sorted(_ list: [EtfRow]) -> [EtfRow] {
        switch sortKey {
        case .none: return list
        case .ratio: return list.sorted { ($0.window.ratio ?? -1) > ($1.window.ratio ?? -1) }
        case .percentile: return list.sorted { ($0.window.percentile ?? -1) > ($1.window.percentile ?? -1) }
        case .imbalance: return list.sorted { abs($0.window.imbalance ?? 0) > abs($1.window.imbalance ?? 0) }
        case .amount: return list.sorted { ($0.window.amountYi ?? -1) > ($1.window.amountYi ?? -1) }
        }
    }

    /// 连续交易时段：盘前、午休、收盘都不判窗口（只展示当日累计口径）
    private var isLive: Bool {
        guard monitor.settings.enabled else { return false }
        let session = EtfClock.session(now: Date(), holidays: monitor.settings.holidays)
        return session == .am || session == .pm
    }

    private var tableCard: some View {
        Card("监控清单", subtitle: subtitleText) {
            VStack(alignment: .leading, spacing: 0) {
                if !isLive {
                    HStack(spacing: 6) {
                        Image(systemName: "moon.zzz")
                        Text(monitor.settings.enabled
                             ? "已收盘：窗口放量只在连续交易时段判定，现在看「累计放量」与当日成交额"
                             : "监测已暂停：到「设置 › ETF 异动」重新开启")
                        Spacer()
                    }
                    .font(AppFont.detailSmall)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, Col.inset)
                    .padding(.top, 8)
                    .padding(.bottom, 6)
                }
                if rows.isEmpty {
                    // 空态自己带表头（此时没有横向滚动容器，表头得留在这儿）
                    tableHeader
                    TableRule()
                    Text(monitor.settings.enabled
                         ? "等待采样：连续交易时段每 \(monitor.settings.sampleSeconds) 秒一轮，首轮行情与基线就绪后出数"
                         : "监测已暂停（设置 › ETF 异动 里可重新开启）")
                        .font(AppFont.bodySmall)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 28)
                } else {
                    // 表头与行一起横向滚动：列宽固定，绝不压缩、也绝不把外层布局撑宽。
                    // 可用宽度不足时（窗口被拖窄 / 侧栏定宽吃掉空间）出横向滚动条，
                    // 而不是像以前那样把整张卡画到侧栏底下。
                    ScrollView(.horizontal, showsIndicators: false) {
                        VStack(spacing: 0) {
                            tableHeader
                            TableRule()
                            ScrollView {
                                LazyVStack(spacing: 0) {
                                    if !coreRows.isEmpty {
                                        groupHeader("重点", detail: "参与全池方向与共振", count: coreRows.count)
                                        ForEach(coreRows) { row in
                                            rowView(row)
                                            TableRule()
                                        }
                                    }
                                    if !watchRows.isEmpty {
                                        groupHeader("观察", detail: "只做单只观察", count: watchRows.count)
                                        ForEach(watchRows) { row in
                                            rowView(row)
                                            TableRule()
                                        }
                                    }
                                }
                            }
                            .frame(maxHeight: .infinity)
                        }
                        .frame(minWidth: Layout.tableMinWidth, alignment: .leading)
                    }
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            // 表格区下沉一层：行与背景分层，避免半透明卡面把上层内容的颜色透上来
            .background(Tok.sunken, in: RoundedRectangle(cornerRadius: 8))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var subtitleText: String {
        let core = monitor.pool.filter { $0.group == .core }.count
        let watch = monitor.pool.count - core
        let sortName = sortKey.title
        return "\(monitor.pool.count) 只 · 重点 \(core) / 观察 \(watch)；窗口 \(monitor.settings.windowMinutes) 分钟，"
            + "倍数相对 \(monitor.settings.baselineDays) 日同时段\(monitor.settings.baselineStat.title) · 排序：\(sortName)"
    }

    private var tableHeader: some View {
        HStack(spacing: 0) {
            cellHeader("名称", align: .leading).frame(maxWidth: .infinity)
            cellHeader("代码", width: Col.code, align: .leading)
            cellHeader("现价", width: Col.price, align: .trailing)
            cellHeader("涨跌", width: Col.pct, align: .trailing)
            cellHeader("放量", width: Col.ratio, align: .trailing, key: .ratio)
            cellHeader("分位", width: Col.percentile, align: .trailing, key: .percentile)
            cellHeader("成交", width: Col.amount, align: .trailing, key: .amount)
            cellHeader("窗涨跌", width: Col.ret, align: .trailing)
            cellHeader("差额", width: Col.imbalance, align: .trailing, key: .imbalance)
            cellHeader("累计", width: Col.cumulative, align: .trailing)
            cellHeader("信号", width: Col.signal, align: .trailing)
        }
        .padding(.horizontal, Col.inset)
        .frame(height: TableMetrics.headerHeight)
    }

    @ViewBuilder
    private func cellHeader(_ title: String, width: CGFloat? = nil, align: Alignment,
                            key: EtfSortKey? = nil) -> some View {
        if let key {
            Button {
                sortKey = sortKey == key ? .none : key
            } label: {
                HStack(spacing: 2) {
                    Text(title)
                    if sortKey == key {
                        Image(systemName: "chevron.down").font(AppFont.micro)
                    }
                }
                .font(TableMetrics.headerFont)
                .foregroundStyle(sortKey == key ? Sem.info : TableMetrics.headerColor)
                .lineLimit(1)
                .padding(.horizontal, Col.gap)
                .frame(width: width, alignment: align)
            }
            .buttonStyle(.plain)
            .help("按「\(key.title)」排序，再点一次恢复默认")
        } else {
            Text(title)
                .font(TableMetrics.headerFont)
                .foregroundStyle(TableMetrics.headerColor)
                .lineLimit(1)
                .padding(.horizontal, Col.gap)
                .frame(width: width, alignment: align)
        }
    }

    private func groupHeader(_ title: String, detail: String, count: Int) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(AppFont.micro.weight(.semibold))
                .foregroundStyle(.secondary)
            Text("\(count)")
                .font(AppFont.monoSmall)
                .foregroundStyle(.tertiary)
            Text(detail)
                .font(AppFont.micro)
                .foregroundStyle(.tertiary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Col.inset)
        .frame(height: 22)
    }

    private func rowView(_ row: EtfRow) -> some View {
        let q = row.quote
        let isSelected = selected == row.fund.code
        return HStack(spacing: 0) {
            HStack(spacing: 6) {
                Text(row.fund.group == .core ? "重" : "观")
                    .font(AppFont.micro)
                    .foregroundStyle(.tertiary)
                    .frame(width: 12)
                    .help(row.fund.group == .core ? "重点：参与全池方向与共振" : "观察：只做单只观察")
                // 名称 / 代码点开**通用个股详情**（分时、日 K、盘口），与自选、筛选结果同一入口
                Text(row.fund.name)
                    .font(TableMetrics.rowFont)
                    .lineLimit(1)
                    .stockDetailTap(code: row.fund.code, name: row.fund.name)
                if row.early != nil, isLive {
                    Image(systemName: "bolt.fill")
                        .font(AppFont.micro)
                        .foregroundStyle(Sem.warn)
                        .help("本轮命中早期预警，依据见右侧判定依据")
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Col.gap)
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(row.fund.code)
                .font(AppFont.mono)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .stockDetailTap(code: row.fund.code, name: row.fund.name)
                .padding(.horizontal, Col.gap)
                .frame(width: Col.code, alignment: .leading)

            numeric(q?.price, format: "%.3f", width: Col.price)
            numeric(q?.pct, format: "%+.2f%%", width: Col.pct,
                    color: (q?.pct ?? 0) >= 0 ? Sem.up : Sem.down)
            numeric(row.window.ratio, format: "%.2f×", width: Col.ratio,
                    color: (row.window.ratio ?? 0) >= monitor.settings.volumeRatio ? Sem.warn : .secondary)
            numeric(row.window.percentile.map { $0 * 100 }, format: "%.0f%%", width: Col.percentile,
                    color: (row.window.percentile ?? 0) >= 0.9 ? Sem.warn : .secondary)
            numeric(row.window.amountYi, format: "%.2f 亿", width: Col.amount)
            numeric(row.window.returnPct, format: "%+.2f%%", width: Col.ret,
                    color: (row.window.returnPct ?? 0) >= 0 ? Sem.up : Sem.down)
            numeric(row.window.imbalance.map { $0 * 100 }, format: "%+.0f%%", width: Col.imbalance,
                    color: (row.window.imbalance ?? 0) >= 0 ? Sem.up : Sem.down)
            numeric(row.cumulativeRatio, format: "%.2f×", width: Col.cumulative)

            signalCell(row)
                .frame(width: Col.signal, alignment: .trailing)
        }
        .frame(minHeight: TableMetrics.rowHeight)
        .padding(.horizontal, Col.inset)
        .background(isSelected ? Tok.row : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture { selected = row.fund.code }
        .clickableRow()
        .help(row.window.reason.isEmpty ? row.fund.name : row.window.reason)
    }

    /// 信号列：只在**连续交易时段**给出方向；收盘/预热/数据不足一律「—」，
    /// 不把「没判」写成「数据不足」重复三十行 —— 那是状态条和判定依据该说的话。
    @ViewBuilder
    private func signalCell(_ row: EtfRow) -> some View {
        if isLive, row.window.direction.isActionable {
            HStack(spacing: 4) {
                Spacer(minLength: 0)
                Circle()
                    .fill(directionColor(row.window.direction))
                    .frame(width: 5, height: 5)
                Text(row.window.direction.shortLabel)
                    .font(AppFont.detailSmall)
                    .foregroundStyle(directionColor(row.window.direction))
                    .lineLimit(1)
            }
            .padding(.horizontal, Col.gap)
        } else {
            Text("—")
                .font(TableMetrics.rowNumericFont)
                .foregroundStyle(.tertiary)
                .padding(.horizontal, Col.gap)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private func numeric(_ value: Double?, format: String, width: CGFloat,
                         color: Color = .primary) -> some View {
        Text(value.map { String(format: format, $0) } ?? "—")
            .font(TableMetrics.rowNumericFont)
            .foregroundStyle(value == nil ? Tok.dim : color)
            .lineLimit(1)
            .padding(.horizontal, Col.gap)
            .frame(width: width, alignment: .trailing)
    }

    private func directionColor(_ d: EtfDirection) -> Color {
        switch d {
        case .buy: return Sem.up
        case .support: return Sem.warn
        case .sell: return Sem.down
        default: return .secondary
        }
    }

    // MARK: - 判定依据

    /// - Parameter width: 并排时的定宽；`nil` = 上下排时吃满整行
    private func detailCard(width: CGFloat?) -> some View {
        let row = rows.first { $0.fund.code == selected }
        return Card("判定依据", subtitle: row.map { "\($0.fund.name) · \($0.fund.indexName) · \($0.fund.code)" }) {
            VStack(alignment: .leading, spacing: 12) {
                if let row {
                    if isLive {
                        liveDetail(row)
                    } else {
                        closedDetail(row)
                    }
                } else {
                    Text("点击左侧任一行查看窗口、方向与基线依据")
                        .font(AppFont.bodySmall)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // 上下排时整行很宽：把证据栅格限制在易读宽度，别让三个数值被拉到屏幕两端
            .frame(maxWidth: width == nil ? 820 : .infinity, alignment: .leading)
        }
        .frame(width: width)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private func liveDetail(_ row: EtfRow) -> some View {
        let s = monitor.settings
        let ratioPass = (row.window.ratio ?? 0) >= s.volumeRatio
        let amountPass = (row.window.amountYi ?? 0) >= s.activityMinYi
        let imbPass = abs(row.window.imbalance ?? 0) >= s.imbalance

        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(row.window.direction.label)
                .font(AppFont.body.weight(.semibold))
                .foregroundStyle(directionColor(row.window.direction))
            Spacer(minLength: 0)
            if let p = row.window.percentile {
                Text(String(format: "同时段分位 %.0f%%", p * 100))
                    .font(AppFont.detailSmall)
                    .foregroundStyle(p >= 0.9 ? Sem.warn : .secondary)
                    .help("今天的窗口成交额在近 \(s.baselineDays) 个交易日同一时段里的排名（不依赖基线的统计口径）")
            }
        }

        // ① 量：每条门槛打勾，未达直接给差值
        evidenceRow("量", [
            GateItem(label: "放量倍数",
                     value: row.window.ratio.map { String(format: "%.2f×", $0) } ?? "—",
                     threshold: String(format: "门槛 %.2f×", s.volumeRatio),
                     pass: ratioPass),
            GateItem(label: "窗口成交额",
                     value: row.window.amountYi.map { String(format: "%.2f 亿", $0) } ?? "—",
                     threshold: String(format: "确认线 %.2f 亿", s.activityMinYi),
                     pass: amountPass),
            GateItem(label: "今日累计",
                     value: row.cumulativeRatio.map { String(format: "%.2f×", $0) } ?? "—",
                     threshold: "相对同时段历史",
                     pass: nil),
        ])

        // ② 价
        evidenceRow("价", [
            GateItem(label: "窗口涨跌",
                     value: row.window.returnPct.map { String(format: "%+.3f%%", $0) } ?? "—",
                     threshold: "买入 ≥ +0.03%",
                     pass: (row.window.returnPct ?? 0) >= 0.03 ? true : nil),
            GateItem(label: "日内涨跌",
                     value: row.quote.map { String(format: "%+.2f%%", $0.pct) } ?? "—",
                     threshold: "下跌中的企稳才算承接",
                     pass: nil),
            GateItem(label: "现价",
                     value: row.quote.map { String(format: "%.3f", $0.price) } ?? "—",
                     threshold: (row.quote?.book?.imbalance).map {
                         String(format: "近价五档 %+.0f%%", $0 * 100)
                     } ?? "五档缺失",
                     pass: nil),
        ])

        // ③ 方向
        evidenceRow("方向", [
            GateItem(label: "方向差额",
                     value: row.window.imbalance.map { String(format: "%+.1f%%", $0 * 100) } ?? "—",
                     threshold: String(format: "门槛 %.0f%%", s.imbalance * 100),
                     pass: imbPass),
            GateItem(label: "窗口净额",
                     value: row.window.netYi.map { String(format: "%+.2f 亿", $0) } ?? "—",
                     threshold: "成交额 × 差额占比（估算）",
                     pass: nil),
            GateItem(label: "基线",
                     value: "\(row.window.baselineDays) 日",
                     threshold: row.window.baselineEstimated
                         ? "含估算 · \(s.baselineStat.title)"
                         : s.baselineStat.title,
                     pass: row.window.baselineDays >= s.baselineMinDays),
        ])

        VStack(alignment: .leading, spacing: 4) {
            Text(verdict(row))
                .font(AppFont.bodySmall)
                .foregroundStyle(row.window.direction.isActionable ? directionColor(row.window.direction) : .secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let early = row.early {
                Text("\(early.label)：\(early.reason)")
                    .font(AppFont.detailSmall)
                    .foregroundStyle(Sem.warn)
                    .lineLimit(2)
            }
            HStack(spacing: 10) {
                confidenceChip(row.window.baselineDays >= s.baselineMinDays,
                               "基线 \(row.window.baselineDays)/\(s.baselineDays) 日")
                confidenceChip(!row.window.baselineEstimated, row.window.baselineEstimated ? "含估算额" : "真实成交额")
                confidenceChip(row.fresh, row.fresh ? "行情新鲜" : "行情延迟")
            }
        }
    }

    private func closedDetail(_ row: EtfRow) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(monitor.settings.enabled
                 ? "已收盘：下面是当日累计口径，窗口类指标在下一个连续交易时段重新判定"
                 : "监测已暂停：行情仍在，窗口不判定")
                .font(AppFont.bodySmall)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 22) {
                MetricCell(label: "现价", value: row.quote.map { String(format: "%.3f", $0.price) } ?? "—", boxed: true)
                MetricCell(label: "当日涨跌",
                           value: row.quote.map { String(format: "%+.2f%%", $0.pct) } ?? "—",
                           valueColor: (row.quote?.pct ?? 0) >= 0 ? Sem.up : Sem.down,
                           boxed: true)
                MetricCell(label: "当日成交额",
                           value: row.quote.map { String(format: "%.1f 亿", $0.amountYuan / 1e8) } ?? "—",
                           boxed: true)
                MetricCell(label: "累计放量",
                           value: row.cumulativeRatio.map { String(format: "%.2f×", $0) } ?? "—",
                           boxed: true)
            }
            HStack(spacing: 8) {
                Text("基线 \(row.window.baselineDays) 日 · \(monitor.settings.baselineStat.title)")
                    .font(AppFont.detailSmall)
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 0)
            }
        }
    }

    private struct GateItem {
        let label: String
        let value: String
        let threshold: String
        let pass: Bool?
    }

    private func evidenceRow(_ title: String, _ items: [GateItem]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(AppFont.micro.weight(.semibold))
                .foregroundStyle(.tertiary)
            HStack(alignment: .top, spacing: 10) {
                ForEach(items.indices, id: \.self) { i in
                    let item = items[i]
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 3) {
                            Text(item.label)
                                .font(AppFont.detailSmall)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            if let pass = item.pass {
                                Image(systemName: pass ? "checkmark.circle.fill" : "xmark.circle.fill")
                                    .font(AppFont.micro)
                                    .foregroundStyle(pass ? Sem.info : Sem.warn)
                            }
                        }
                        Text(item.value)
                            .font(AppFont.mono.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Text(item.threshold)
                            .font(AppFont.micro)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func confidenceChip(_ ok: Bool, _ text: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(ok ? Sem.info : Sem.warn).frame(width: 5, height: 5)
            Text(text).font(AppFont.micro).foregroundStyle(.secondary)
        }
    }

    /// 一句话说清"为什么没触发"：把没过的门槛按判断顺序列出来，带差值
    private func verdict(_ row: EtfRow) -> String {
        let s = monitor.settings
        let d = row.window.direction
        if d.isActionable { return "已触发：\(d.label) —— \(row.window.reason)" }
        if d == .warming || d == .insufficient {
            return "未触发：\(row.window.reason)"
        }
        var miss: [String] = []
        if let r = row.window.ratio {
            if r < s.volumeRatio { miss.append(String(format: "倍数 %.2f× < %.2f×", r, s.volumeRatio)) }
        } else {
            miss.append("倍数不可用（基线或窗口未就绪）")
        }
        if let a = row.window.amountYi, a < s.activityMinYi {
            miss.append(String(format: "窗口额 %.2f 亿 < 确认线 %.2f 亿", a, s.activityMinYi))
        }
        if let imb = row.window.imbalance, abs(imb) < s.imbalance {
            miss.append(String(format: "方向差额 %.0f%% < %.0f%%", abs(imb) * 100, s.imbalance * 100))
        }
        if miss.isEmpty {
            miss.append(String(format: "价格 %+.3f%% 未配合（买入需 ≥ +0.03%%，承接需下跌中企稳）",
                               row.window.returnPct ?? 0))
        }
        return "未触发：" + miss.joined(separator: "；")
    }

    // MARK: - 信号流

    private var activeDay: String { reviewDay.isEmpty ? today : reviewDay }
    private var today: String { ChinaTime.day() }
    private var feedTaskKey: String { "\(activeDay)-\(feedLimit)" }

    private func reloadFeed() {
        feedEvents = EtfStore.events(day: activeDay, limit: feedLimit)
    }

    private var feedCard: some View {
        Card("信号流", subtitle: "全池 / 确认 / 早期 三段分组；同一分钟同方向合并成一行；单只确认需连续 \(monitor.settings.confirmMinutes) 个新行情分钟") {
            VStack(alignment: .leading, spacing: 8) {
                toolbar
                filterRow
                if filteredEntries.isEmpty {
                    Text(feedEvents.isEmpty
                         ? "该交易日尚无记录。开盘后每 \(monitor.settings.sampleSeconds) 秒一轮采样，命中门控的观察才会写入。"
                         : "当前筛选下没有信号。放宽阶段或方向族再试。")
                        .font(AppFont.bodySmall)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 12)
                } else if mode == .timeline {
                    let sections = feedSections
                    ForEach(sections.indices, id: \.self) { i in
                        sectionView(sections[i].0, buckets: sections[i].1)
                    }
                    loadMore
                } else {
                    let chains = symbolChains
                    if chains.isEmpty {
                        Text("「按标的」只聚合单只信号；全池信号请切到「时间线」，或把阶段选到「全部」。")
                            .font(AppFont.bodySmall)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 12)
                    } else {
                        ForEach(chains) { chain in
                            symbolRow(chain)
                            if chain.id != chains.last?.id { TableRule() }
                        }
                        loadMore
                    }
                }
            }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            dayPicker
            Text("\(activeDayStat.early) 早期 · \(activeDayStat.single) 确认 · \(activeDayStat.pool) 全池")
                .font(AppFont.detailSmall)
                .foregroundStyle(.secondary)
            if activeDay == today, monitor.dayCounts.early + monitor.dayCounts.single + monitor.dayCounts.pool == 0 {
                Text("今日无记录，可选左侧历史交易日")
                    .font(AppFont.detailSmall)
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            Button("导出 CSV") { exportCSV() }
                .btnSecondary()
                .help("把该交易日的早期预警与确认记录导出为 CSV")
            if let exportError {
                Text(exportError).font(AppFont.detailSmall).foregroundStyle(Sem.warn)
            }
        }
    }

    private var dayPicker: some View {
        Button {
            loadDayRows()
            showDayMenu = true
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "calendar")
                Text(dayTitle(activeDay))
                Image(systemName: "chevron.down").font(AppFont.micro)
            }
            .font(AppFont.detail)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Tok.chip, in: Capsule())
        .popover(isPresented: $showDayMenu, arrowEdge: .bottom) {
            dayMenu
        }
        .help("查看任一有记录的交易日；今天只出现一次")
    }

    private var dayMenu: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(dayRows) { row in
                    Button {
                        reviewDay = row.day == today ? "" : row.day
                        showDayMenu = false
                    } label: {
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(row.title)
                                    .font(AppFont.bodySmall)
                                Text(row.detail)
                                    .font(AppFont.micro)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            if row.day == activeDay {
                                Image(systemName: "checkmark").font(AppFont.detailSmall).foregroundStyle(Sem.info)
                            }
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 34)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .background(row.day == activeDay ? Tok.row : Color.clear)
                    if row.id != dayRows.last?.id { TableRule() }
                }
            }
        }
        .frame(width: 220, height: min(CGFloat(max(dayRows.count, 1)) * 35 + 8, 320))
    }

    private func loadDayRows() {
        var days = EtfStore.dates()
        if !days.contains(today) { days.insert(today, at: 0) }
        var out: [EtfDayRow] = []
        for d in days.prefix(60) {
            let c = EtfStore.dayCounts(day: d)
            let total = c.early + c.single + c.pool
            if total == 0, d != today { continue }
            out.append(EtfDayRow(day: d, title: dayTitle(d),
                                 detail: "早期 \(c.early) · 确认 \(c.single) · 全池 \(c.pool)"))
        }
        dayRows = out
    }

    private func dayTitle(_ day: String) -> String {
        guard day.count == 10 else { return day }
        let mmdd = String(day.suffix(5))
        let weekday = ChinaTime.parseDay(day).map { d -> String in
            let names = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
            let n = ChinaTime.calendar.component(.weekday, from: d)
            return names[max(0, min(6, n - 1))]
        } ?? ""
        if day == today { return "今日 · \(mmdd) \(weekday)" }
        return "\(mmdd) \(weekday)"
    }

    private var activeDayStat: (early: Int, single: Int, pool: Int) {
        if activeDay == today { return monitor.dayCounts }
        let list = feedEvents
        return (list.filter { $0.kind == "early" }.count,
                list.filter { $0.kind == "single" }.count,
                list.filter { $0.kind == "pool" }.count)
    }

    private var filterRow: some View {
        HStack(spacing: 10) {
            GlassSegmented(selection: $stage, options: [
                (value: .all, label: "全部"), (value: .pool, label: "全池"),
                (value: .single, label: "确认"), (value: .early, label: "早期"),
            ])
            GlassSegmented(selection: $family, options: [
                (value: .all, label: "全部方向"), (value: .entry, label: "介入"),
                (value: .pressure, label: "抛压"), (value: .watch, label: "待辨"),
            ])
            GlassSegmented(selection: $mode, options: [
                (value: .timeline, label: "时间线"), (value: .symbol, label: "按标的"),
            ])
            Toggle("只看强信号", isOn: $strongOnly)
                .toggleStyle(.checkbox)
                .font(AppFont.detailSmall)
                .help("倍数 ≥ 门槛 ×2 的条目")
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass").font(AppFont.detailSmall).foregroundStyle(.tertiary)
                TextField("代码或名称", text: $search)
                    .textFieldStyle(.plain)
                    .font(AppFont.detailSmall)
                    .frame(width: 96)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Tok.chip, in: Capsule())
            Spacer(minLength: 0)
        }
    }

    // MARK: - 信号流：数据整形

    private struct FeedEntry: Identifiable {
        let id: String
        let ts: Date
        let kind: String          // early / single / pool
        let family: String        // entry / pressure / watch / pool
        let name: String
        let code: String
        let label: String
        let amountYi: Double
        let ratio: Double
        let percentile: Double?
        let returnPct: Double
        let windowMinutes: Int
        let confirmCount: Int
        let reason: String
    }

    private struct FeedBucket: Identifiable {
        let id: String
        let ts: Date
        let kind: String
        let family: String
        let entries: [FeedEntry]
    }

    private var allEntries: [FeedEntry] {
        feedEvents.compactMap { event in
            if event.kind == "pool" {
                let fields = poolFields(event.payload)
                return FeedEntry(id: "p\(event.id)", ts: event.ts, kind: "pool", family: fields.signal,
                                 name: "全池", code: "", label: fields.label,
                                 amountYi: 0, ratio: 0, percentile: nil, returnPct: 0,
                                 windowMinutes: 0, confirmCount: 0, reason: fields.detail)
            }
            guard let o = decodeObservation(event.payload) else { return nil }
            return FeedEntry(id: "e\(event.id)", ts: event.ts, kind: event.kind, family: o.family,
                             name: o.name, code: o.code, label: o.label,
                             amountYi: o.amountYi, ratio: o.ratio, percentile: o.percentile,
                             returnPct: o.returnPct, windowMinutes: o.windowMinutes,
                             confirmCount: o.confirmCount, reason: o.reason)
        }
    }

    private var filteredEntries: [FeedEntry] {
        allEntries.filter { e in
            switch stage {
            case .all: break
            case .pool: if e.kind != "pool" { return false }
            case .single: if e.kind != "single" { return false }
            case .early: if e.kind != "early" { return false }
            }
            switch family {
            case .all: break
            case .entry: if e.family != "entry" { return false }
            case .pressure: if e.family != "pressure" { return false }
            case .watch: if e.family != "watch" { return false }
            }
            if strongOnly, e.kind != "pool",
               e.ratio < monitor.settings.volumeRatio * 2 { return false }
            if !search.isEmpty,
               !e.name.contains(search), !e.code.contains(search) { return false }
            return true
        }
    }

    private func buckets(for stage: EtfFeedStage) -> [FeedBucket] {
        let kind: String? = stage == .pool ? "pool" : (stage == .single ? "single" : (stage == .early ? "early" : nil))
        var groups: [String: [FeedEntry]] = [:]
        var stamps: [String: Date] = [:]
        for e in filteredEntries {
            if let kind, e.kind != kind { continue }
            if kind == nil, stage == .all, e.kind == "pool" { continue }   // .all 在 section 里分三段渲染
            // 全池信号不合并：每条本身就是一个事件
            let key = e.kind == "pool" ? "p\(e.id)" : "\(minuteKey(e.ts))|\(e.kind)|\(e.family)"
            groups[key, default: []].append(e)
            stamps[key] = stamps[key] ?? e.ts
        }
        return groups.map { key, list in
            FeedBucket(id: key, ts: stamps[key] ?? Date(), kind: list.first?.kind ?? "",
                       family: list.first?.family ?? "", entries: list.sorted { $0.ts < $1.ts })
        }
        .sorted { $0.ts > $1.ts }
    }

    private var feedSections: [(EtfFeedStage, [FeedBucket])] {
        let order: [EtfFeedStage] = stage == .all ? [.pool, .single, .early] : [stage]
        var out: [(EtfFeedStage, [FeedBucket])] = []
        for s in order {
            let list = buckets(for: s)
            if !list.isEmpty { out.append((s, list)) }
        }
        return out
    }

    private func minuteKey(_ date: Date) -> String {
        String(ChinaTime.hhmmss(date).prefix(5))
    }

    @ViewBuilder
    private var loadMore: some View {
        if feedEvents.count >= feedLimit {
            Button("加载更早的 300 条") { feedLimit += 300 }
                .btnSecondary()
                .frame(maxWidth: .infinity)
                .padding(.top, 4)
        }
    }

    // MARK: - 信号流：按标的（一只 ETF 当日的信号链）

    private struct SymbolChain: Identifiable {
        let id: String
        let name: String
        let entries: [FeedEntry]
    }

    private var symbolChains: [SymbolChain] {
        var groups: [String: [FeedEntry]] = [:]
        for e in filteredEntries where e.kind != "pool" {
            groups[e.code, default: []].append(e)
        }
        return groups.map { code, list in
            SymbolChain(id: code, name: list.first?.name ?? code,
                        entries: list.sorted { $0.ts < $1.ts })
        }
        .sorted { ($0.entries.last?.ts ?? .distantPast) > ($1.entries.last?.ts ?? .distantPast) }
    }

    @ViewBuilder
    private func symbolRow(_ chain: SymbolChain) -> some View {
        let lead = chain.entries.max { $0.ratio < $1.ratio } ?? chain.entries[0]
        let first = chain.entries.first?.ts ?? lead.ts
        let last = chain.entries.last?.ts ?? lead.ts
        let hasEarly = chain.entries.contains { $0.kind == "early" }
        let hasSingle = chain.entries.contains { $0.kind == "single" }
        let families = Set(chain.entries.map(\.family))
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text("\(minuteKey(first))–\(minuteKey(last))")
                    .font(AppFont.monoSmall)
                    .foregroundStyle(.secondary)
                Text("\(chain.entries.count) 条")
                    .font(AppFont.micro)
                    .foregroundStyle(.tertiary)
            }
            .frame(width: 82, alignment: .leading)

            VStack(alignment: .leading, spacing: 1) {
                Text(chain.name).font(TableMetrics.rowFont).lineLimit(1)
                Text(chain.id).font(AppFont.micro).foregroundStyle(.tertiary)
            }
            .frame(width: 160, alignment: .leading)

            HStack(spacing: 4) {
                if hasEarly { stagePill("早", Sem.warn) }
                if hasSingle { stagePill("确", Sem.info) }
                ForEach(Array(families).sorted(), id: \.self) { f in
                    Text(bucketLabel(f))
                        .font(AppFont.micro)
                        .foregroundStyle(familyColor(f))
                }
            }
            Spacer(minLength: 6)
            Text(String(format: "最强 %.2f 亿 · %.2f×%@",
                        lead.amountYi, lead.ratio,
                        lead.percentile.map { String(format: " · 分位 %.0f%%", $0 * 100) } ?? ""))
                .font(AppFont.numeric(AppFont.detailSmall))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Image(systemName: "arrow.up.right").font(AppFont.micro).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture { selected = chain.id }
        .help("点击在左侧表格选中这只 ETF；\(lead.reason)")
    }

    private func stagePill(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(AppFont.micro.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(Tok.chip, in: Capsule())
    }

    // MARK: - 信号流：渲染

    @ViewBuilder
    private func sectionView(_ stage: EtfFeedStage, buckets: [FeedBucket]) -> some View {
        let collapsed = stage == .early && !earlyExpanded
        let shown = collapsed ? Array(buckets.prefix(5)) : buckets
        let count = buckets.reduce(0) { $0 + $1.entries.count }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(stage.title)
                    .font(AppFont.micro.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text("\(count)")
                    .font(AppFont.monoSmall)
                    .foregroundStyle(.tertiary)
                if let span = spanText(buckets) {
                    Text(span).font(AppFont.micro).foregroundStyle(.tertiary)
                }
                Spacer()
                if stage == .early, buckets.count > 5 {
                    Button(earlyExpanded ? "收起" : "展开全部 \(buckets.count) 组") {
                        earlyExpanded.toggle()
                    }
                    .buttonStyle(.plain)
                    .font(AppFont.micro)
                    .foregroundStyle(Sem.info)
                }
            }
            .padding(.horizontal, 2)
            .frame(height: 24)

            ForEach(shown) { bucket in
                bucketRow(bucket)
                if bucket.id != shown.last?.id { TableRule() }
            }
            if collapsed, buckets.count > 5 {
                Text("还有 \(buckets.count - 5) 组早期预警（按分钟合并），点「展开全部」查看")
                    .font(AppFont.micro)
                    .foregroundStyle(.tertiary)
                    .padding(.vertical, 4)
            }
            if stage != .early { Divider().padding(.vertical, 6) }
        }
    }

    private func spanText(_ buckets: [FeedBucket]) -> String? {
        guard let newest = buckets.first?.ts, let oldest = buckets.last?.ts, newest != oldest else { return nil }
        return "\(ChinaTime.hhmmss(newest))–\(ChinaTime.hhmmss(oldest))"
    }

    @ViewBuilder
    private func bucketRow(_ bucket: FeedBucket) -> some View {
        let multi = bucket.entries.count > 1
        let open = expanded.contains(bucket.id)
        let lead = bucket.entries.max { $0.ratio < $1.ratio } ?? bucket.entries[0]
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(minuteKey(bucket.ts))
                    .font(AppFont.monoSmall)
                    .foregroundStyle(.secondary)
                    .frame(width: 38, alignment: .leading)
                if bucket.kind == "pool" {
                    Text(lead.label)
                        .font(AppFont.detail.weight(.semibold))
                        .foregroundStyle(poolColor(bucket.family))
                        .lineLimit(1)
                    Text(lead.reason)
                        .font(AppFont.detailSmall)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text(bucket.kind == "early" ? "早期" : "确认")
                        .font(AppFont.micro)
                        .foregroundStyle(.secondary)
                        .frame(width: 26, alignment: .leading)
                    if multi {
                        Text("\(bucket.entries.count) 只")
                            .font(AppFont.micro.weight(.semibold))
                            .foregroundStyle(familyColor(bucket.family))
                            .frame(width: 34, alignment: .leading)
                        Text(namesText(bucket.entries))
                            .font(AppFont.detail)
                            .lineLimit(1)
                        Text(bucketLabel(bucket.family))
                            .font(AppFont.detailSmall)
                            .foregroundStyle(familyColor(bucket.family))
                            .lineLimit(1)
                    } else {
                        Text(lead.name)
                            .font(TableMetrics.rowFont)
                            .lineLimit(1)
                            .frame(width: 138, alignment: .leading)
                        Text(lead.label)
                            .font(AppFont.detailSmall)
                            .foregroundStyle(familyColor(bucket.family))
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 6)
                Text(String(format: "最强 %.2f 亿 · %.2f×%@", lead.amountYi, lead.ratio,
                            lead.percentile.map { String(format: " · 分位 %.0f%%", $0 * 100) } ?? ""))
                    .font(AppFont.numeric(AppFont.detailSmall))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if multi {
                    Button {
                        if open { expanded.remove(bucket.id) } else { expanded.insert(bucket.id) }
                    } label: {
                        Image(systemName: open ? "chevron.up" : "chevron.down")
                            .font(AppFont.micro)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
            .help(lead.reason)

            if open {
                ForEach(bucket.entries) { entry in
                    HStack(spacing: 8) {
                        Text(ChinaTime.hhmmss(entry.ts))
                            .font(AppFont.monoSmall)
                            .foregroundStyle(.tertiary)
                            .frame(width: 62, alignment: .leading)
                        Text(entry.name)
                            .font(AppFont.detailSmall)
                            .lineLimit(1)
                            .frame(width: 150, alignment: .leading)
                        Text(entry.label)
                            .font(AppFont.micro)
                            .foregroundStyle(familyColor(entry.family))
                            .lineLimit(1)
                        Spacer()
                        Text(String(format: "%.2f 亿 · %.2f× · %+.2f%% · 确认 %d",
                                    entry.amountYi, entry.ratio, entry.returnPct, entry.confirmCount))
                            .font(AppFont.numeric(AppFont.micro))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.leading, 46)
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private func namesText(_ entries: [FeedEntry]) -> String {
        let names = entries.map(\.name)
        let head = names.prefix(3).joined(separator: "、")
        return names.count > 3 ? "\(head) 等" : head
    }

    private func bucketLabel(_ family: String) -> String {
        switch family {
        case "entry": return "放量介入"
        case "pressure": return "放量抛压"
        default: return "放量待辨"
        }
    }

    private func familyColor(_ family: String) -> Color {
        switch family {
        case "pressure": return Sem.down
        case "entry": return Sem.warn
        default: return .secondary
        }
    }

    private func poolColor(_ family: String) -> Color {
        family == "sell" ? Sem.down : (family == "buy" ? Sem.up : Sem.warn)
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
        let detail = String(format: "覆盖 %.0f%% · 窗口 %.1f 亿 · 中位 %.2f× · 买入 %d / 卖出 %d",
                            coverage * 100, amount, ratio,
                            (obj["buyCount"] as? Int) ?? 0, (obj["sellCount"] as? Int) ?? 0)
        return (label, signal, detail)
    }

    private func exportCSV() {
        let day = activeDay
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

// MARK: - 局部类型

private enum EtfSortKey: String {
    case none, ratio, percentile, imbalance, amount

    var title: String {
        switch self {
        case .none: return "默认"
        case .ratio: return "放量倍数"
        case .percentile: return "分位"
        case .imbalance: return "方向差额"
        case .amount: return "窗口成交额"
        }
    }
}

private enum EtfFeedStage: Hashable {
    case all, pool, single, early

    var title: String {
        switch self {
        case .all: return "全部"
        case .pool: return "全池信号"
        case .single: return "单只确认"
        case .early: return "早期预警"
        }
    }
}

private enum EtfFeedFamily: Hashable {
    case all, entry, pressure, watch
}

private enum EtfFeedMode: Hashable {
    case timeline, symbol
}

private struct EtfDayRow: Identifiable {
    let day: String
    let title: String
    let detail: String
    var id: String { day }
}