import SwiftUI
import AppKit
import SelectedCore

private struct EtfDaySummary: Sendable {
    let day: String
    let early: Int
    let single: Int
    let pool: Int
}

// MARK: - ETF 异动

/// 盘中 ETF 集中成交观察页。
///
/// ## 口径（不许改写成"资金已买入"）
/// 公开行情不披露交易者身份：页面上的每一句结论都带「疑似」，规则强度不是概率，
/// 成交额不是净流入。界面上保留一句固定免责说明（页脚），不要为了版面删掉。
///
/// ## 版面（2026-12-15 改版）
/// ```
/// ① 指数卡行：全部指数 + 各指数（按权威顺序），点卡筛清单与分析
/// ② 左右并排：左 = 监控清单（内部滚动，列头可排序）
///              右 = 分析卡
/// ③ 信号流：卡头一行（日期 | 时间线/按标的 | 全部/确认/早期 | 全池/只看当前 … 数量 · 搜索），
///    列表限高卡内滚动（带触底停顿）；同分钟同方向合并成一行
/// ```
/// ## 设置
/// 参数统一在「设置 › ETF 异动」；本页右上只放状态徽章（采样全自动，不放「更新 hh:mm:ss」与「刷新」）。
struct EtfView: View {
    private let monitor = EtfMonitor.shared

    @State private var selected: String?
    /// 指数筛选：nil = 全池；取值 = `EtfFund.indexCategory`
    @State private var indexFilter: String?
    /// 详情弹窗（nil = 不显示）
    @State private var detailCode: String?
    /// 信号流只看当前选中（指数/单只）
    @State private var onlyCurrent = false
    @State private var reviewDay = ""            // 空 = 跟随今天
    @State private var sortKey: EtfSortKey = .none
    @State private var showDayMenu = false
    @State private var dayRows: [EtfDayRow] = []
    /// 分析卡内容的自然高度（分析卡直接完整展示，不截断、不在卡内滚动）
    @State private var detailHeight: CGFloat = 0

    // 信号流
    @State private var stage: EtfFeedStage = .all
    @State private var family: EtfFeedFamily = .all
    @State private var mode: EtfFeedMode = .timeline
    @State private var strongOnly = false
    @State private var search = ""
    @State private var feedLimit = 300
    @State private var feedEvents: [EtfStore.Event] = []
    @State private var feedError: String?
    @State private var expanded: Set<String> = []
    /// 单击时刻（按 code 记）：双击判定不再走 SwiftUI 单/双手势互等，避免单击被双击延迟卡住
    @State private var lastTapAt: [String: Date] = [:]
    /// 信号流解码缓存：选中切换不重跑 JSON 解码，只在事件集变化时刷新
    @State private var feedEntries: [FeedEntry] = []

    var body: some View {
        VStack(spacing: 0) {
            // 2026-12-16 老板：左侧「更新 10:00:00」是别的页的刷新时间、在本页从不动，
            // 右上「刷新」也不需要 —— 采样全自动（连续交易时段每 5 秒一轮）⇒ 两个都不显示。
            PageActionBar(showsUpdateStamp: false) {
                statusChips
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
                // 2026-12-15 老板定版：**左清单 / 右分析，永远并排**（默认全池，点指数两边一起收窄）。
                // 2026-12-16 老板：默认窗口下右栏被窗口切掉 ⇒ 列宽**不许再靠清单自测反推**
                //   （卡片内容按 760 兜底列宽撑出最小宽，量回来仍是 760，永远压不下去）。
                //   清单宽 = 可用宽 − 分析栏 − 间距，由外层一次算死；清单卡片定宽，12 列按这个宽自适应。
                let contentWidth = max(360, geo.size.width - Layout.pageInset * 2)
                let panelWidth = min(Layout.detailWidth, max(340, geo.size.width * 0.30))
                let tableWidth = max(320, contentWidth - Layout.stackGap - panelWidth)
                // 2026-12-16 老板：默认窗口 1120×692 下要一眼看全（指数卡 / 清单+分析 / 信号流）。
                //   信号流给固定卡高（超出在卡内滚），清单行吃掉剩下的高度；窗口拉高时两边一起长。
                let feedHeight = min(Layout.feedMaxHeight, max(Layout.feedMinHeight, geo.size.height * 0.28))
                let rowHeight = max(Layout.rowMinHeight, geo.size.height - Layout.chromeHeight - feedHeight)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        // 设计稿 `.sec-title`：一行「指数视角 + 操作提示」
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("指数视角")
                                .font(AppFont.body.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text("点指数卡筛基金 → 点行看分析 → 双击行（或「展开完整详情」）看弹窗")
                                .font(AppFont.detail)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 2)
                        .padding(.bottom, 10)

                        EtfIndexCards(rows: rows, settings: monitor.settings, isLive: isLive, selection: indexFilter) { picked in
                            applyIndex(picked)
                        }
                        .padding(.bottom, Layout.stackGap)
                        HStack(alignment: .top, spacing: Layout.stackGap) {
                            tableCard(width: tableWidth)
                            detailCard(width: panelWidth)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(height: max(rowHeight, Layout.analysisMinHeight, detailHeight))
                        feedCard(height: feedHeight)
                            .padding(.top, Layout.stackGap)
                            .help("公开行情不披露交易者身份。以上为监控清单内 ETF 的规则观察信号，"
                                  + "不确认任何特定机构的操作；规则强度不是概率，成交额不是净流入。")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Layout.pageInset)
                    .padding(.top, 4)
                    .padding(.bottom, 18)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .sheet(isPresented: Binding(get: { detailCode != nil },
                                    set: { if !$0 { detailCode = nil } })) {
            if let code = detailCode, let row = rows.first(where: { $0.fund.code == code }) {
                EtfFundSheetView(row: row, settings: monitor.settings, verdict: verdict(row)) {
                    detailCode = nil
                }
                .presentationSizing(.fitted)
            }
        }
        .onAppear {
            monitor.scheduleReload()
            ensureSelection()
        }
        .onChange(of: monitor.pool) { _, _ in ensureSelection() }
        .task(id: feedTaskKey) { await reloadFeed() }
        .onChange(of: monitor.dayEvents.count) { _, _ in
            if activeDay == today { Task { await reloadFeed() } }
        }
        .onChange(of: feedEvents) { _, events in
            feedEntries = events.compactMap(makeFeedEntry)
        }
    }

    // MARK: - 状态条

    private var statusChips: some View {
        // 2026-12-16 老板：顶栏只留时段。「基线 87/153」「窗口 5 分钟·中位数口径」
        // 「全池 正在积累分钟数据 · 覆盖 0%」这些口径/进度提示都是冗余，删掉。
        HStack(spacing: 8) {
            chip(sessionLabel, dot: true,
                 dotColor: monitor.settings.enabled ? Sem.brand : Tok.dim,
                 help: "连续交易时段内每 \(monitor.settings.sampleSeconds) 秒采样一轮；其余时段不请求行情"
                    + (monitor.lastQuoteAt.map { " · 最近行情 \(ChinaTime.hhmmss($0))" } ?? ""))
            if let readError = monitor.readError {
                chip("存储读取失败", dot: true, dotColor: Sem.down, textColor: Sem.down,
                     help: readError)
            }
        }
    }

    private func chip(_ text: String, dot: Bool, dotColor: Color = Sem.brand,
                      textColor: Color? = nil, help: String) -> some View {
        HStack(spacing: 6) {
            if dot {
                Circle().fill(dotColor).frame(width: 6, height: 6)
            }
            Text(text)
                .font(AppFont.detail)
                .foregroundStyle(textColor ?? Color.primary)
                .lineLimit(1)
        }
        .padding(.horizontal, 11)
        .frame(height: 26)
        .background(Tok.cardFill, in: Capsule())
        .overlay(Capsule().strokeBorder(Tok.hairline, lineWidth: 1))
        .help(help)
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

    // MARK: - 版面常量

    /// 版面尺寸的唯一出口。**任何固定宽都必须落在这里**，否则窄窗口会横向溢出
    /// （ScrollView 不裁剪 ⇒ 画到侧栏底下）。
    private enum Layout {
        static let pageInset: CGFloat = 18
        static let stackGap: CGFloat = 14
        static let detailWidth: CGFloat = 430
        /// 除「清单行 + 信号流卡」之外，页面固定占掉的高度：
        /// 标题 26 + 指数卡 106 + 页内边距 22 + 卡间距 14（汇总条与页脚免责声明已删）
        static let chromeHeight: CGFloat = 168
        static let feedMinHeight: CGFloat = 190
        /// 右侧分析卡的固定最小高度：点指数（组面板）与点个股（单只面板）切换时卡片高度一致，不跳动
        static let analysisMinHeight: CGFloat = 480
        static let feedMaxHeight: CGFloat = 300
        static let rowMinHeight: CGFloat = 210
    }

    private var rows: [EtfRow] { monitor.evaluation?.rows ?? [] }
    /// 当前指数筛选下的行（nil = 全池）。清单与详情都只在这个集合里取。
    private var visibleRows: [EtfRow] {
        guard let indexFilter else { return rows }
        return rows.filter { $0.fund.indexCategory == indexFilter }
    }
    /// 不再分「重点 / 观察」：一张清单、一套门槛
    private var allRows: [EtfRow] { sorted(visibleRows) }

    /// 当前选中的行：整页 body 只查一次，详情卡与面包屑共用
    private var selectedRow: EtfRow? { rows.first { $0.fund.code == selected } }

    private func ensureSelection() {
        if selected == nil || !monitor.pool.contains(where: { $0.code == selected }) {
            selected = (monitor.pool.first { $0.group == .core } ?? monitor.pool.first)?.code
        }
    }

    /// 点指数卡：选中 → 清单只留该指数并把选中行切到组内第一只；再点同一张 → 回全池。
    private func applyIndex(_ picked: String?) {
        let next = (picked == indexFilter) ? nil : picked
        indexFilter = next
        selected = nil   // 右边回到「这一组在干什么」，具体某只由清单点选
    }

    private func openDetail(_ code: String) {
        selected = code
        detailCode = code
    }

    /// 行点击：单击即时选中；系统双击间隔内的第二次点击 = 双击，弹完整详情。
    /// 不再挂 `.onTapGesture(count: 2)`：SwiftUI 单/双手势共存时单击要等双击超时才判定，
    /// 表现为"点一下顿一下"。这里改成按点击时间戳计数，单击高亮不被阻塞。
    private func rowTapped(_ code: String) {
        let now = Date()
        if let last = lastTapAt[code], now.timeIntervalSince(last) <= NSEvent.doubleClickInterval {
            lastTapAt[code] = nil
            openDetail(code)
        } else {
            lastTapAt[code] = now
            selected = code
        }
    }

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

    private func tableCard(width: CGFloat) -> some View {
        let w = Cols(fit: width)
        // 设计稿 `.card` + `.card-head`：标题与只数都坐在卡内第一行
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("监控清单")
                    .font(AppFont.body.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
                Text(listSubtitle)
                    .font(AppFont.detail)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .help(sortHelp)
            }
            .padding(.horizontal, 16)
            .padding(.top, 13)
            .padding(.bottom, 10)

            if !isLive {
                HStack(spacing: 6) {
                    Image(systemName: "moon.zzz")
                    Text(monitor.settings.enabled
                         ? "已收盘：窗口放量只在连续交易时段判定，现在看「累计放量」与当日成交额"
                         : "监测已暂停：到「设置 › ETF 异动」重新开启")
                    Spacer(minLength: 0)
                }
                .font(AppFont.detail)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }
            if rows.isEmpty {
                tableHeader(w: w)
                TableRule()
                Text(monitor.settings.enabled
                     ? "等待采样：连续交易时段每 \(monitor.settings.sampleSeconds) 秒一轮，首轮行情与基线就绪后出数"
                     : "监测已暂停（设置 › ETF 异动 里可重新开启）")
                    .font(AppFont.bodySmall)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 28)
                Spacer(minLength: 0)
            } else {
                // 表头固定、行在卡内纵向滚动（带触底停顿：滚到底先顶住再放行给整页）
                VStack(spacing: 0) {
                    tableHeader(w: w)
                    TableRule()
                    HoldScrollView(axes: .vertical, holdDistance: 44) {
                        VStack(spacing: 0) {
                            ForEach(allRows) { row in
                                EtfRowView(row: row, cols: w,
                                           isSelected: selected == row.fund.code,
                                           settings: monitor.settings, isLive: isLive,
                                           onTap: rowTapped)
                                TableRule()
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: .infinity)
                }
                .frame(maxHeight: .infinity)
            }

            TableRule()
            Text("单击选中并看右侧分析卡 · 双击弹出完整详情 · Esc 逐级退回")
                .font(AppFont.detail)
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 12)
        }
        .frame(width: width, alignment: .topLeading)
        .frame(maxHeight: .infinity, alignment: .top)
        .etfCard()
    }

    private var listSubtitle: String {
        "\(visibleRows.count) 只 · \(indexFilter ?? "全部指数")"
    }

    private var sortHelp: String {
        "窗口 \(monitor.settings.windowMinutes) 分钟，倍数相对 \(monitor.settings.baselineDays) 日同时段"
            + "\(monitor.settings.baselineStat.title) · 点列头排序，再点恢复默认 · 当前：\(sortKey.title)"
    }

    private func tableHeader(w: Cols) -> some View {
        HStack(spacing: 0) {
            cellHeader("名称", width: w.name, align: .leading)
            cellHeader("现价", width: w.price, align: .trailing)
            cellHeader("涨跌", width: w.pct, align: .trailing)
            cellHeader("当日额", width: w.turnover, align: .trailing, key: .amount)
            cellHeader("放量", width: w.ratio, align: .trailing, key: .ratio)
            cellHeader("分位", width: w.percentile, align: .trailing, key: .percentile)
            cellHeader("窗涨跌", width: w.ret, align: .trailing)
            cellHeader("差额", width: w.imbalance, align: .trailing, key: .imbalance)
            cellHeader("净额", width: w.net, align: .trailing)
            cellHeader("累计", width: w.cumulative, align: .trailing)
            cellHeader("五档", width: w.book, align: .trailing)
            cellHeader("信号", width: w.signal, align: .trailing)
        }
        .padding(.horizontal, Col.inset)
        .frame(height: TableMetrics.headerHeight)
        .background(Tok.sunken)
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
                .foregroundStyle(sortKey == key ? Sem.brand : TableMetrics.headerColor)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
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
                .minimumScaleFactor(0.8)
                .padding(.horizontal, Col.gap)
                .frame(width: width, alignment: align)
        }
    }

    // MARK: - 判定依据

    /// - Parameter width: 并排时的定宽；`nil` = 上下排时吃满整行
    private func detailCard(width: CGFloat?) -> some View {
        let row = selectedRow
        let headSub = row?.fund.code ?? (indexFilter ?? "全池")
        return VStack(alignment: .leading, spacing: 0) {
            // 设计稿 `.card-head`：标题左、代码（或范围）右
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("分析")
                    .font(AppFont.body.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
                Text(headSub)
                    .font(AppFont.detail)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            .padding(.horizontal, 16)
            .padding(.top, 13)
            .padding(.bottom, 2)

            // 2026-12-16 老板：分析卡直接完整展示所有内容（不截断、不在卡内滚动）。
            // 内容多高卡片就多高，整行跟着撑开（清单卡同时长高，整页滚动交给外层）。
            VStack(alignment: .leading, spacing: 0) {
                breadcrumb  // 全部 › 指数 › 这只
                if let row {
                    if isLive {
                        EtfAnalysisPanel(row: row, settings: monitor.settings, isLive: isLive,
                                         verdict: verdict(row)) { openDetail(row.fund.code) }
                    } else {
                        closedDetail(row)
                    }
                } else {
                    // 没选具体基金：这里给这一组（或全池）的整体画像（只给指标，不列清单）
                    EtfGroupPanel(title: indexFilter ?? "全池", rows: visibleRows,
                                  settings: monitor.settings, isLive: isLive)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in
            // 只记历史最大值（高水位）：切换指数/个股时卡片高度不回缩，不产生跳动
            if h > 1, h > detailHeight + 0.5 { detailHeight = h }
        }
        .frame(width: width, alignment: .topLeading)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .etfCard()
    }

    /// 全部 › 当前指数 › 当前这只；每一段都能点回去（设计稿 `.crumb`）
    private var breadcrumb: some View {
        let row = selectedRow
        return HStack(spacing: 6) {
            if indexFilter == nil {
                Text("全部")
                    .foregroundStyle(.primary)
                    .fontWeight(.semibold)
            } else {
                Button("全部") {
                    indexFilter = nil
                    selected = nil
                }
                .buttonStyle(.plain)
                .foregroundStyle(Sem.brand)
                Text("›").foregroundStyle(.tertiary)
                if row != nil {
                    Button(indexFilter ?? "全部") { selected = nil }
                        .buttonStyle(.plain)
                        .foregroundStyle(Sem.brand)
                } else {
                    Text(indexFilter ?? "")
                        .foregroundStyle(.primary)
                        .fontWeight(.semibold)
                }
            }
            if let row {
                Text("›").foregroundStyle(.tertiary)
                Text(row.fund.name)
                    .foregroundStyle(.primary)
                    .fontWeight(.semibold)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            if let row {
                Button("完整详情") { openDetail(row.fund.code) }
                    .buttonStyle(.plain)
                    .foregroundStyle(Sem.brand)
                    .help("更大的分布图与逐分钟图；双击清单行同样打开")
            }
        }
        .font(AppFont.detail)
        .padding(.top, 8)
    }

    private func closedDetail(_ row: EtfRow) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(monitor.settings.enabled
                 ? "已收盘：下面是当日累计口径，窗口类指标在下一个连续交易时段重新判定"
                 : "监测已暂停：行情仍在，窗口不判定")
                .font(AppFont.bodySmall)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
            HStack(spacing: 9) {
                EtfMetricTile(label: "现价",
                              value: row.quote.map { String(format: "%.3f", $0.price) } ?? "—",
                              hint: "最后成交价")
                EtfMetricTile(label: "当日涨跌",
                              value: row.quote.map { String(format: "%+.2f%%", $0.pct) } ?? "—",
                              hint: "对比昨收",
                              valueColor: Sem.pnl(row.quote?.pct))
                EtfMetricTile(label: "当日成交额",
                              value: row.quote.map { String(format: "%.1f 亿", $0.amountYuan / 1e8) } ?? "—",
                              hint: "今日累计")
                EtfMetricTile(label: "累计放量",
                              value: row.cumulativeRatio.map { String(format: "%.2f×", $0) } ?? "—",
                              hint: "对比同时段历史",
                              valueColor: (row.cumulativeRatio ?? 0) >= monitor.settings.volumeRatio ? Sem.warn : .primary)
            }
            .padding(.top, 14)
            Text("基线 \(row.window.baselineDays) 日 · \(monitor.settings.baselineStat.title)")
                .font(AppFont.detail)
                .foregroundStyle(.tertiary)
                .padding(.top, 12)
        }
    }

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

    private func reloadFeed() async {
        let day = activeDay
        let limit = feedLimit
        let result = await Task.detached(priority: .userInitiated) {
            EtfStore.eventsDetailed(day: day, limit: limit)
        }.value
        guard !Task.isCancelled, day == activeDay, limit == feedLimit else { return }
        feedError = result.error
        if result.error == nil {
            feedEvents = result.value
        }
    }

    private func feedCard(height: CGFloat) -> some View {
        // 2026-12-16 老板：卡头压成一行 —— 日期 | 时间线/按标的 | 细竖线 | 全部/确认/早期 | 全池/只看当前
        //   … 数量 · 搜索（最右）；不要「信号流」标题、不要「导出 CSV」。
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                dayPicker
                GlassSegmented(selection: $mode, options: [
                    (value: .timeline, label: "时间线"), (value: .symbol, label: "按标的"),
                ])
                .fixedSize()
                Rectangle()
                    .fill(Tok.hairline)
                    .frame(width: 1, height: 20)
                    .padding(.horizontal, 1)
                GlassSegmented(selection: $stage, options: [
                    (value: .all, label: "全部"), (value: .single, label: "确认"), (value: .early, label: "早期"),
                ])
                .fixedSize()
                GlassSegmented(selection: $onlyCurrent, options: [
                    (value: false, label: "全池"), (value: true, label: "当前"),
                ])
                .fixedSize()
                Spacer(minLength: 6)
                Text("\(activeDayStat.early) 早期 · \(activeDayStat.single) 确认 · \(activeDayStat.pool) 全池")
                    .font(AppFont.detail)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
                searchField
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 10)

            // 2026-12-16 老板：信号流卡片限高，超出部分在卡内滚动（带触底停顿）
            HoldScrollView(axes: .vertical, holdDistance: 44) {
                VStack(alignment: .leading, spacing: 0) {
                if let feedError {
                    Label("信号流读取失败，当前保留上次成功结果", systemImage: "exclamationmark.triangle.fill")
                        .font(AppFont.detail)
                        .foregroundStyle(Sem.down)
                        .help(feedError)
                        .padding(.vertical, 8)
                }
                if filteredEntries.isEmpty {
                    Text(feedError != nil
                         ? "暂无可用历史快照，请稍后重试。"
                         : feedEvents.isEmpty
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
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: height, alignment: .top)
        .etfCard()
    }

    private var searchField: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass").font(AppFont.detailSmall).foregroundStyle(.tertiary)
            TextField("代码或名称", text: $search)
                .textFieldStyle(.plain)
                .font(AppFont.bodySmall)
                .frame(width: 84)
        }
        .padding(.horizontal, 9)
        .frame(height: 26)
        .background(Tok.cardFill, in: Capsule())
        .overlay(Capsule().strokeBorder(Tok.hairline, lineWidth: 1))
    }

    private var dayPicker: some View {
        Button {
            loadDayRows()
            showDayMenu = true
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "calendar")
                Text(dayTitle(activeDay))
                    .font(AppFont.detail.weight(.medium))
                    .monospacedDigit()
                Image(systemName: "chevron.down")
                    .font(AppFont.micro.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 11)
            .frame(height: 28)
            .background(activeDay == today ? Tok.cardFill : Tok.tint(Sem.brand, .chip), in: Capsule())
            .overlay(Capsule().strokeBorder(activeDay == today ? Tok.hairline : Sem.brand, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        // 日期胶囊在页面下方：弹层朝上开，不再被窗口下沿挤掉 / 难触发
        .popover(isPresented: $showDayMenu, arrowEdge: .top) {
            dayMenu
        }
        .help("切换交易日：查看其它有记录的交易日（按日对比早期 / 确认 / 全池）")
    }

    /// 日期下拉：实底面板 + 单行对齐（左日期、右计数、最右选中勾），不再透出底下的字
    private var dayMenu: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("有记录的交易日")
                    .font(AppFont.detail.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text("早期 · 确认 · 全池")
                    .font(AppFont.detail)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 7)
            Divider()
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(dayRows) { row in
                        let on = row.day == activeDay
                        Button {
                            reviewDay = row.day == today ? "" : row.day
                            showDayMenu = false
                        } label: {
                            HStack(spacing: 8) {
                                Text(row.title)
                                    .font(AppFont.bodySmall.weight(on ? .semibold : .regular))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .fixedSize()
                                Spacer(minLength: 8)
                                Text(row.detail)
                                    .font(AppFont.detail)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                                    .lineLimit(1)
                                Image(systemName: "checkmark")
                                    .font(AppFont.detailSmall.weight(.semibold))
                                    .foregroundStyle(Sem.brand)
                                    .frame(width: 12)
                                    .opacity(on ? 1 : 0)
                            }
                            .padding(.horizontal, 10)
                            .frame(height: 36)
                            .contentShape(Rectangle())
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(on ? Tok.tint(Sem.brand, .chip) : Color.clear)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 6)
            }
            .frame(height: min(CGFloat(max(dayRows.count, 1)) * 38 + 12, 304))
        }
        .frame(width: 300)
        .background(Tok.cardFill)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func loadDayRows() {
        let currentDay = today
        Task {
            let summaries = await Task.detached(priority: .userInitiated) { () -> [EtfDaySummary] in
                var days = EtfStore.dates()
                if !days.contains(currentDay) { days.insert(currentDay, at: 0) }
                var out: [EtfDaySummary] = []
                for day in days.prefix(60) {
                    let counts = EtfStore.dayCounts(day: day)
                    let total = counts.early + counts.single + counts.pool
                    if total == 0, day != currentDay { continue }
                    out.append(EtfDaySummary(day: day, early: counts.early,
                                             single: counts.single, pool: counts.pool))
                }
                return out
            }.value
            guard !Task.isCancelled else { return }
            dayRows = summaries.map {
                EtfDayRow(day: $0.day, title: dayTitle($0.day),
                          detail: "\($0.early) / \($0.single) / \($0.pool)")
            }
        }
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

    private func makeFeedEntry(_ event: EtfStore.Event) -> FeedEntry? {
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

    private var filteredEntries: [FeedEntry] {
        feedEntries.filter { e in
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
            if onlyCurrent {
                // 跟着上面的层级走：指数优先（看这一组），否则看当前选中的单只
                if let index = indexFilter {
                    if !rows.contains(where: { $0.fund.code == e.code && $0.fund.indexCategory == index }) {
                        return false
                    }
                } else if let code = selected, e.code != code {
                    return false
                }
            }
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
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text("\(minuteKey(first))–\(minuteKey(last))")
                    .font(AppFont.monoSmall)
                    .foregroundStyle(.secondary)
                Text("\(chain.entries.count) 条")
                    .font(AppFont.detailSmall)
                    .foregroundStyle(.tertiary)
            }
            .frame(width: 82, alignment: .leading)

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(chain.name).font(AppFont.bodySmall).lineLimit(1)
                Text(chain.id).font(AppFont.detailSmall).foregroundStyle(.tertiary)
            }
            .frame(width: 180, alignment: .leading)

            HStack(spacing: 4) {
                if hasSingle { feedPill("确认", color: Sem.brand) }
                if hasEarly { feedPill("早期预警", color: Sem.warn) }
                ForEach(Array(families).sorted(), id: \.self) { f in
                    Text(bucketLabel(f))
                        .font(AppFont.detailSmall)
                        .foregroundStyle(familyColor(f))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            HStack(spacing: 4) {
                Text(String(format: "%.2f×", lead.ratio))
                    .font(AppFont.numeric(AppFont.detailSmall).weight(.semibold))
                    .foregroundStyle(Sem.warn)
                Text(String(format: "· %.2f 亿%@", lead.amountYi,
                            lead.percentile.map { String(format: " · 分位 %.0f%%", $0 * 100) } ?? ""))
                    .font(AppFont.detailSmall)
                    .foregroundStyle(.secondary)
            }
            .monospacedDigit()
            .lineLimit(1)
            Image(systemName: "arrow.up.right").font(AppFont.glyph(9)).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 6)
        .contentShape(Rectangle())
        .onTapGesture { selected = chain.id }
        .clickableRow()
        .help("点击在左侧表格选中这只 ETF；\(lead.reason)")
    }

    /// 设计稿 `.pill`：确认=靛青软底、早期预警=琥珀软底
    private func feedPill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(AppFont.detailSmall.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Tok.tint(color, .chip),
                        in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .lineLimit(1)
    }

    // MARK: - 信号流：渲染

    @ViewBuilder
    private func sectionView(_ stage: EtfFeedStage, buckets: [FeedBucket]) -> some View {
        // 不做展开/折叠（老板 2026-12-16）：全部列出，靠滑动看
        let count = buckets.reduce(0) { $0 + $1.entries.count }
        VStack(alignment: .leading, spacing: 0) {
            // 设计稿 `.grp .gt`：「确认 1 条」
            HStack(spacing: 6) {
                Text(stageFeedTitle(stage))
                    .font(AppFont.bodySmall.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("\(count) 条")
                    .font(AppFont.detailSmall)
                    .foregroundStyle(.tertiary)
                if let span = spanText(buckets) {
                    Text(span).font(AppFont.detailSmall).foregroundStyle(.tertiary)
                }
                Spacer()
            }
            .padding(.horizontal, 2)
            .padding(.top, 10)
            .padding(.bottom, 4)

            ForEach(buckets) { bucket in
                bucketRow(bucket)
                if bucket.id != buckets.last?.id { TableRule() }
            }
        }
    }

    private func stageFeedTitle(_ stage: EtfFeedStage) -> String {
        switch stage {
        case .all: return "全部"
        case .pool: return "全池信号"
        case .single: return "确认"
        case .early: return "早期预警"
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
        VStack(alignment: .leading, spacing: 0) {
            // 设计稿 `.fitem`：时间 44 · 胶囊+名称+代码 · 右侧倍数（琥珀加粗）· 金额 · 说明
            HStack(spacing: 10) {
                Text(minuteKey(bucket.ts))
                    .font(AppFont.monoSmall)
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .leading)
                if bucket.kind == "pool" {
                    feedPill(lead.label, color: poolColor(bucket.family))
                    Text(lead.reason)
                        .font(AppFont.bodySmall)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    feedPill(bucket.kind == "early" ? "早期预警" : "确认",
                             color: bucket.kind == "early" ? Sem.warn : Sem.brand)
                    if multi {
                        Text("\(bucket.entries.count) 只")
                            .font(AppFont.detailSmall.weight(.semibold))
                            .foregroundStyle(familyColor(bucket.family))
                            .monospacedDigit()
                        Text(namesText(bucket.entries))
                            .font(AppFont.bodySmall)
                            .lineLimit(1)
                    } else {
                        Text(lead.name)
                            .font(AppFont.bodySmall)
                            .lineLimit(1)
                        Text(lead.code)
                            .font(AppFont.detailSmall)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 6)
                if bucket.kind != "pool" {
                    HStack(spacing: 4) {
                        Text(String(format: "%.2f×", lead.ratio))
                            .font(AppFont.numeric(AppFont.detailSmall).weight(.semibold))
                            .foregroundStyle(Sem.warn)
                        Text("·")
                            .font(AppFont.detailSmall)
                            .foregroundStyle(.tertiary)
                        Text(String(format: "%.2f 亿", lead.amountYi))
                            .font(AppFont.detailSmall)
                            .foregroundStyle(.secondary)
                        if let p = lead.percentile {
                            Text(String(format: "· 分位 %.0f%%", p * 100))
                                .font(AppFont.detailSmall)
                                .foregroundStyle(.secondary)
                        }
                        Text(feedNote(bucket, lead))
                            .font(AppFont.detailSmall)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    .monospacedDigit()
                    .lineLimit(1)
                }
                if multi {
                    Button {
                        if open { expanded.remove(bucket.id) } else { expanded.insert(bucket.id) }
                    } label: {
                        Image(systemName: open ? "chevron.up" : "chevron.down")
                            .font(AppFont.glyph(9))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 7)
            .padding(.horizontal, 6)
            .contentShape(Rectangle())
            .help(lead.reason)

            if open {
                ForEach(bucket.entries) { entry in
                    HStack(spacing: 10) {
                        Text(ChinaTime.hhmmss(entry.ts))
                            .font(AppFont.monoSmall)
                            .foregroundStyle(.tertiary)
                            .frame(width: 44, alignment: .leading)
                        Text(entry.name)
                            .font(AppFont.detailSmall)
                            .lineLimit(1)
                            .frame(width: 150, alignment: .leading)
                        Text(entry.label)
                            .font(AppFont.detailSmall)
                            .foregroundStyle(familyColor(entry.family))
                            .lineLimit(1)
                        Spacer()
                        Text(String(format: "%.2f 亿 · %.2f× · %+.2f%% · 确认 %d",
                                    entry.amountYi, entry.ratio, entry.returnPct, entry.confirmCount))
                            .font(AppFont.numeric(AppFont.detailSmall))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.leading, 54)
                    .padding(.vertical, 4)
                }
            }
        }
    }

    private func feedNote(_ bucket: FeedBucket, _ lead: FeedEntry) -> String {
        if bucket.kind == "early" { return "\(lead.windowMinutes) 分钟先放量" }
        switch lead.family {
        case "entry": return "放量确认"
        case "pressure": return "放量抛压"
        default: return "放量待辨"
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

}

// MARK: - 清单行（独立 Equatable 子视图）

/// 表格列宽的基准值（唯一出口：表头与数据行必须同源，否则列会错位）。
/// 列宽：去掉「代码」（和名称重复、且列表里作用不大），把省下的空间给
/// 「当日额 / 净额 / 五档」——这三列是收盘态也仍然有效、能直接读的字段。
private enum Col {
    static let price: CGFloat = 62
    static let pct: CGFloat = 64
    static let turnover: CGFloat = 74
    static let ratio: CGFloat = 60
    static let percentile: CGFloat = 48
    static let ret: CGFloat = 66
    static let imbalance: CGFloat = 60
    static let net: CGFloat = 68
    static let cumulative: CGFloat = 56
    static let book: CGFloat = 56
    static let signal: CGFloat = 64
    static let inset: CGFloat = 12
    static let gap: CGFloat = 3
    /// 名称列最小宽（长名字如「沪深300ETF华泰柏瑞」不许被裁掉）
    static let nameMin: CGFloat = 128
    /// 数值列压缩下限
    static let minCell: CGFloat = 36
}

/// 按可用宽度算出来的实际列宽（2026-12-16 老板：清单有很多内容没展示出来 ⇒
/// 12 列永远整屏显示，宽窗口把余量加给数值列与名称，窄窗口同比压缩，不再靠横向滚动）。
private struct Cols: Equatable {
    let name: CGFloat
    let price: CGFloat
    let pct: CGFloat
    let turnover: CGFloat
    let ratio: CGFloat
    let percentile: CGFloat
    let ret: CGFloat
    let imbalance: CGFloat
    let net: CGFloat
    let cumulative: CGFloat
    let book: CGFloat
    let signal: CGFloat

    init(fit width: CGFloat) {
        let room = max(360, width) - Col.inset * 2
        let base: [CGFloat] = [Col.price, Col.pct, Col.turnover, Col.ratio, Col.percentile,
                               Col.ret, Col.imbalance, Col.net, Col.cumulative, Col.book, Col.signal]
        let sum = base.reduce(0, +)
        let k = min(1.22, max(0.52, (room - Col.nameMin) / sum))
        let w = base.map { max(Col.minCell, ($0 * k).rounded(.down)) }
        let used = w.reduce(0, +)
        name = max(Col.nameMin, room - used)
        price = w[0]; pct = w[1]; turnover = w[2]; ratio = w[3]; percentile = w[4]
        ret = w[5]; imbalance = w[6]; net = w[7]; cumulative = w[8]; book = w[9]; signal = w[10]
    }
}

/// 清单一行：独立 Equatable 子视图。
///
/// 选中切换时 SwiftUI 按值比对各字段，未变更的行跳过重建，避免整表 86 行跟着重绘。
/// 点击由父级 `rowTapped` 统一处理：单击即时选中、双击开详情；本视图不挂双手势，
/// 避免 SwiftUI 单/双手势共存时单击要等双击超时才判定的迟滞。
private struct EtfRowView: View, Equatable {
    let row: EtfRow
    let cols: Cols
    let isSelected: Bool
    let settings: EtfSettings
    let isLive: Bool
    let onTap: (String) -> Void

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.row == rhs.row && lhs.cols == rhs.cols
            && lhs.isSelected == rhs.isSelected
            && lhs.settings == rhs.settings
            && lhs.isLive == rhs.isLive
        // 闭包不参与比对：onTap 捕获的是父级稳定的选中 / 详情动作
    }

    private var q: EtfQuote? { row.quote }

    var body: some View {
        let ratioPass = (row.window.ratio ?? 0) >= settings.volumeRatio
        let hit = EtfHitRule.isHit(row, settings: settings, isLive: isLive)
        let pctHigh = (row.window.percentile ?? 0) >= 0.9
        HStack(spacing: 0) {
            HStack(spacing: 4) {
                // 名称点开**通用个股详情**（分时、日 K、盘口），与自选、筛选结果同一入口
                Text(row.fund.name)
                    .font(TableMetrics.rowFont.weight(isSelected ? .medium : .regular))
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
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
            .frame(width: cols.name, alignment: .leading)

            numeric(q?.price, format: "%.3f", width: cols.price)
            numeric(q?.pct, format: "%+.2f%%", width: cols.pct,
                    color: Sem.pnl(q?.pct))
            numeric(q.map { $0.amountYuan / 1e8 }, format: "%.1f 亿", width: cols.turnover)
            numeric(row.window.ratio, format: "%.2f×", width: cols.ratio,
                    color: ratioPass ? Sem.warn : .primary, bold: hit)
            numeric(row.window.percentile.map { $0 * 100 }, format: "%.0f%%", width: cols.percentile,
                    color: pctHigh ? .primary : .secondary, bold: pctHigh)
            numeric(row.window.returnPct, format: "%+.2f%%", width: cols.ret,
                    color: Sem.pnl(row.window.returnPct))
            numeric(row.window.imbalance.map { $0 * 100 }, format: "%+.0f%%", width: cols.imbalance,
                    color: Sem.pnl(row.window.imbalance))
            numeric(row.window.netYi, format: "%+.2f 亿", width: cols.net,
                    color: Sem.pnl(row.window.netYi))
            numeric(row.cumulativeRatio, format: "%.2f×", width: cols.cumulative,
                    color: (row.cumulativeRatio ?? 0) >= settings.volumeRatio ? Sem.warn : .primary)
            // 五档买卖失衡：收盘后盘口为空，显示「—」
            numeric(q?.book?.imbalance.map { $0 * 100 }, format: "%+.0f%%", width: cols.book,
                    color: Sem.pnl(q?.book?.imbalance))

            signalCell
                .frame(width: cols.signal, alignment: .trailing)
        }
        .frame(minHeight: TableMetrics.rowHeight)
        .padding(.horizontal, Col.inset)
        .background(isSelected ? Tok.tint(Sem.brand, .chip) : Color.clear)
        .overlay(alignment: .leading) {
            if isSelected {
                Rectangle()
                    .fill(Sem.brand)
                    .frame(width: 3)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { onTap(row.fund.code) }
        .clickableRow()
        .help(row.window.reason.isEmpty ? row.fund.name : row.window.reason)
    }

    /// 信号列：只在**连续交易时段**给出方向；收盘/预热/数据不足一律「—」，
    /// 不把「没判」写成「数据不足」重复三十行 —— 那是状态条和判定依据该说的话。
    @ViewBuilder
    private var signalCell: some View {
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
                         color: Color = .primary, bold: Bool = false) -> some View {
        Text(value.map { String(format: format, $0) } ?? "—")
            .font(bold ? TableMetrics.rowNumericFont.weight(.semibold) : TableMetrics.rowNumericFont)
            .foregroundStyle(value == nil ? Tok.dim : color)
            .lineLimit(1)
            .minimumScaleFactor(0.72)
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