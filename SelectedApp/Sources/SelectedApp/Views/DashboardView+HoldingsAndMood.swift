import SwiftUI
import Charts
import SelectedCore

// MARK: - P1 看板 · 持仓盈亏、昨涨停情绪与领涨板块

extension DashboardView {

    // MARK: 持仓今日（当日浮动盈亏）

    @ViewBuilder
    var holdingsCard: some View {
        if store.viewDate != store.today {
            Card {
                HStack(spacing: 12) {
                    Text("历史日不展示实时持仓盈亏，避免把今天的价格混进历史视图。")
                        .font(.caption)
                        .foregroundStyle(Tok.labelSecondary)
                    Spacer(minLength: 8)
                    Button(store.dashboardDefaultDate == store.today ? "回到当日" : "回到最近交易日") {
                        store.backToDashboardToday()
                    }
                    .btnSecondary()
                    .controlSize(.small)
                }
            }
        } else if let pnl = store.holdingDayPnl {
            Card {
                VStack(alignment: .leading, spacing: 6) {
                    if pnl.hasAnyQuote {
                        // 左：市值/盈亏汇总（总市值在第一行） | 中：当日盈亏 | 右：今日贡献。
                        // 左右都吃 maxWidth ⇒ 两翼等宽，当日盈亏真正居中。
                        HStack(alignment: .center, spacing: 12) {
                            Button {
                                Page.select(.watch)
                            } label: {
                                HStack(alignment: .center, spacing: 12) {
                                    holdingsLeftMetrics(pnl)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Divider().frame(height: 54)
                                    holdingsDayPnl(pnl)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("查看自选持仓")
                            Divider().frame(height: 54)
                            holdingsContributions(pnl)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else {
                        Text("持仓行情获取中… 自选/持仓行情会在后台每 5~60 秒刷新。")
                            .font(.callout)
                            .foregroundStyle(Tok.labelSecondary)
                    }
                    if pnl.missingCount > 0 || pnl.missingPrevCloseCount > 0 {
                        Text(holdingMissingText(pnl))
                            .font(.caption2)
                            .foregroundStyle(Tok.labelSecondary)
                    }
                }
            }
        } else {
            Card {
                HStack(spacing: 12) {
                    Text("暂无持仓 · 在自选页右键「添加持仓」填写成本与数量")
                        .font(.callout)
                        .foregroundStyle(Tok.labelSecondary)
                    Spacer(minLength: 8)
                    Button("去自选") { Page.select(.watch) }
                        .btnSecondary()
                }
            }
        }
    }

    /// 左翼：一行三列（总市值 / 总盈亏 / 盈亏家数），标签与数值居中。
    private func holdingsLeftMetrics(_ pnl: HoldingDayPnl) -> some View {
        HStack(alignment: .top, spacing: 8) {
            holdingMetricColumn("总市值", StockFmt.money(pnl.totalValue), Tok.label)
            holdingMetricColumn("总盈亏", StockFmt.signedMoney(pnl.totalPnl),
                                Sem.pnl(pnl.totalPnl))
            holdingMetricColumn("盈亏家数",
                                "\(pnl.winners) 盈 · \(pnl.losers) 亏",
                                Tok.label)
        }
    }

    private func holdingMetricColumn(_ label: String, _ value: String,
                                     _ color: Color) -> some View {
        VStack(spacing: 1) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(Tok.labelSecondary)
            Text(value)
                .font(.callout.monospacedDigit())
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }

    /// 中翼：当日盈亏。标题、金额、百分比整体居中。
    private func holdingsDayPnl(_ pnl: HoldingDayPnl) -> some View {
        VStack(spacing: 1) {
            Text("当日盈亏")
                .font(.caption2).foregroundStyle(Tok.labelSecondary)
            Text(StockFmt.signedMoney(pnl.dayPnl))
                .font(AppFont.displayNumeric(25, weight: .bold))
                .foregroundStyle(Sem.pnl(pnl.dayPnl))
                .contentTransition(.numericText(value: pnl.dayPnl))
                .motionAware(Mot.value, value: pnl.dayPnl)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(String(format: "%+.2f%%", pnl.dayPnlPct))
                .font(.caption.bold())
                .foregroundStyle(Sem.pnl(pnl.dayPnl))
        }
        .multilineTextAlignment(.center)
        .frame(minWidth: 96)
    }

    /// 右翼：今日贡献（已去掉「查看持仓」按钮）。
    private func holdingsContributions(_ pnl: HoldingDayPnl) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("今日贡献")
                .font(.caption2).foregroundStyle(Tok.labelSecondary)
            if pnl.topMovers.isEmpty {
                Text("昨收缺失，暂无法计算当日盈亏")
                    .font(.caption2).foregroundStyle(Tok.labelSecondary)
            } else {
                ForEach(pnl.topMovers.prefix(3), id: \.code) { line in
                    HStack(spacing: 6) {
                        Text(line.name).font(.caption)
                            .foregroundStyle(Tok.label)
                            .lineLimit(1)
                        Text(line.code)
                            .font(.caption2).foregroundStyle(Tok.labelSecondary)
                        Spacer(minLength: 6)
                        PnlText(value: line.dayPct)
                            .font(.caption2.bold())
                        Text(line.dayPnl.map { StockFmt.signedMoney($0) } ?? "—")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(Sem.pnl(line.dayPnl))
                            .frame(width: 62, alignment: .trailing)
                    }
                    .contentShape(Rectangle())
                    .stockDetailTap(code: line.code, name: line.name)
                }
            }
        }
    }

    private func holdingMissingText(_ pnl: HoldingDayPnl) -> String {
        var parts: [String] = []
        if pnl.missingCount > 0 { parts.append("行情缺失 \(pnl.missingCount) 只未计") }
        if pnl.missingPrevCloseCount > 0 {
            parts.append("昨收缺失 \(pnl.missingPrevCloseCount) 只不计当日盈亏")
        }
        return parts.joined(separator: "｜")
    }

    // MARK: 昨涨停表现（功能 A · 市场情绪）

    var ztSentimentCard: some View {
        let live = store.ztSentimentLive.flatMap { snap -> ZtSentimentLiveSnapshot? in
            // 跨午夜后旧快照不能冒充今天
            snap.result.date == store.today ? snap : nil
        }
        // 今天已有落库行 = 15:15 收盘任务已定稿 → 优先 DB；否则用盘中快照
        let useLive = store.isDashboardToday && store.ztSentimentToday == nil && live != nil
        let s = useLive ? live?.result : store.ztSentimentToday
        // 副标题不放在卡头（会和右卡高度不一致导致上下错位），改为卡内状态文字
        let statusText: String = {
            if useLive, let live {
                let suffix = store.ztSentimentLiveError == nil ? "" : " · 刷新失败保留上一笔"
                return "盘中 \(Self.clockText(live.updatedAt)) 更新\(suffix)"
            }
            return "收盘定稿"
        }()
        return Card("昨涨停表现") {
            if let s, s.sample > 0 {
                let trend = ztTrend(useLive: useLive, live: live)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 18) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("平均").font(.caption2).foregroundStyle(Tok.labelSecondary)
                            RollingNumber(s.avgPct, format: "%+.2f%%",
                                          font: .title3, color: Sem.pnl(s.avgPct))
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("中位").font(.caption2).foregroundStyle(Tok.labelSecondary)
                            RollingNumber(s.medianPct, format: "%+.2f%%",
                                          font: .title3, color: Sem.pnl(s.medianPct))
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("晋级").font(.caption2).foregroundStyle(Tok.labelSecondary)
                            Text("\(s.promoted)/\(s.sample)")
                                .font(.title3.monospacedDigit())
                                .foregroundStyle(Tok.label)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("亏损面").font(.caption2).foregroundStyle(Tok.labelSecondary)
                            Text(String(format: "%.0f%%", s.lossRate * 100))
                                .font(.title3.monospacedDigit())
                                .foregroundStyle(s.lossRate > 0.5 ? Sem.down : Tok.labelSecondary)
                        }
                        Spacer(minLength: 0)
                        if useLive {
                            Text("盘中")
                                .font(.caption2.bold())
                                .foregroundStyle(Sem.warn)
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(Tok.tint(Sem.warn), in: Capsule())
                        }
                    }
                    // 近 N 日平均涨幅迷你趋势（盘中把今天实时点接在末尾）
                    if trend.count >= 2 {
                        Chart(trend, id: \.date) { p in
                            LineMark(x: .value("日期", String(p.date.suffix(5))),
                                      y: .value("均涨", p.avgPct))
                                .interpolationMethod(.monotone)
                            AreaMark(x: .value("日期", String(p.date.suffix(5))),
                                     y: .value("均涨", p.avgPct))
                                .interpolationMethod(.monotone)
                                .foregroundStyle(Tok.tint(Sem.brand, .chip))
                        }
                        .chartYAxis(.hidden).chartXAxis(.hidden)
                        .frame(height: 36)
                    }
                    Text("样本 \(s.sample) 只"
                         + (s.missing > 0 ? "｜停牌/缺价 \(s.missing) 只未计" : "")
                         + (useLive && live?.backfilledPool == true ? "｜已补昨日涨停池" : "")
                         + " · \(statusText)")
                        .font(.caption2).foregroundStyle(Tok.labelSecondary)
                }
            } else {
                let emptyHint: String = {
                    if store.isDashboardToday, let err = store.ztSentimentLiveError {
                        return "盘中 · \(err)"
                    }
                    return "开盘后自动生成（需库里有前一交易日的涨停池）；"
                        + "\(ScheduleTimes.shared.clock("limitup")) 收盘定稿"
                }()
                EmptyStateView(icon: "chart.bar.doc.horizontal",
                               title: "昨日涨停表现未生成",
                               hint: emptyHint,
                               compact: true)
            }
        }
    }

    /// 趋势序列：DB 历史 + 今日盘中实时点（同日只留一份）。
    private func ztTrend(useLive: Bool, live: ZtSentimentLiveSnapshot?) -> [ZtSentimentResult] {
        var trend = store.ztSentimentTrend.filter { $0.sample > 0 }
        if useLive, let r = live?.result,
           !trend.contains(where: { $0.date == r.date }) {
            trend.append(r)
        }
        return trend
    }

    // MARK: 领涨板块 Top5（功能 B）

    var topBoardsCard: some View {
        let liveRows = store.liveTopBoards.filter { $0.date == store.today }
        // 过了全量定稿时刻且库里已有今天 → 用 DB；盘中用 60 秒轻量 TopN。
        // ⚠ 下界取 15:10：用户把调度改到开盘前也不能让"盘中"直接切到空 DB
        let finalMinute = max(ScheduleTimes.shared.time(of: "boardheat")
            .map { $0.hour * 60 + $0.minute } ?? 910, 910)
        let dbToday = store.boardHeatRows.first?.date == store.today
        let afterFinal = ChinaTime.minutesOfDay() >= finalMinute
        let useDb = store.isDashboardToday && dbToday && afterFinal
        let useLive = store.isDashboardToday && !useDb && !liveRows.isEmpty
        let rows = useLive ? liveRows : store.boardHeatRows
        let subtitle: String? = {
            if useLive, let at = store.liveTopBoardsUpdatedAt {
                return "\(store.today) · 盘中 \(Self.clockText(at)) 更新"
            }
            return rows.first?.date
        }()
        return Card("领涨板块") {
            let top = Array(rows.prefix(5))
            if top.isEmpty {
                EmptyStateView(icon: "flame",
                               title: "领涨板块未抓到",
                               hint: "盘中每 60 秒抓取当日 Top5；收盘后 \(ScheduleTimes.shared.clock("boardheat")) 全量定稿",
                               compact: true)
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(top) { r in
                        Button {
                            BoardRoute.pendingCode = r.boardCode
                            Page.select(.board)
                        } label: {
                            HStack(spacing: 8) {
                                Text(r.boardName).font(.callout)
                                    .foregroundStyle(Tok.label)
                                    .lineLimit(1)
                                Spacer(minLength: 8)
                                Text(StockFmt.signedFlowYi(r.mainNet))
                                    .font(.caption.monospacedDigit()).foregroundStyle(Sem.pnl(r.mainNet))
                                Text(String(format: "%+.2f%%", r.changePct))
                                    .font(.callout.monospacedDigit()).foregroundStyle(Sem.pnl(r.changePct))
                                    .frame(width: 62, alignment: .trailing)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("在板块热度中查看")
                    }
                    if let subtitle {
                        Text(subtitle)
                            .font(.caption2)
                            .foregroundStyle(Tok.labelSecondary)
                    }
                }
            }
        }
    }

    // MARK: 看板下方指标：ETF 轮动目标 & 涨停梯队

    var etfRotationCard: some View {
        Card("ETF 轮动") {
            if let sig = store.rotationLatest {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text(sig.gateOn ? "闸门开" : "闸门关")
                            .font(.caption2.bold())
                            .foregroundStyle(sig.gateOn ? Sem.up : Sem.warn)
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Tok.tint(sig.gateOn ? Sem.up : Sem.warn), in: Capsule())
                        Text("调仓单 \(sig.date)")
                            .font(.caption2)
                            .foregroundStyle(Tok.labelSecondary)
                        Spacer(minLength: 8)
                        Button("查看") { Page.select(.rotation) }
                            .btnSecondary()
                            .controlSize(.mini)
                            .help("查看 ETF 轮动")
                    }
                    Text(rotationHeadline(sig))
                        .font(.title3.bold())
                        .foregroundStyle(Tok.label)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    HStack(spacing: 8) {
                        dashboardMetricCell("股票仓位", String(format: "%.0f%%", sig.equityWeight * 100))
                        dashboardMetricCell("国债仓位", String(format: "%.0f%%", sig.defenseWeight * 100))
                        dashboardMetricCell("波动 σ", sig.sigmaPct.map { String(format: "%.1f%%", $0) } ?? "—")
                        dashboardMetricCell("沪深300偏离",
                                            String(format: "%+.2f%%", sig.shGapPct),
                                            color: Sem.pnl(sig.shGapPct))
                    }
                    Text("每周最后交易日收盘出单 · 下一交易日开盘执行")
                        .font(.caption2)
                        .foregroundStyle(Tok.labelSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                EmptyStateView(icon: "arrow.triangle.2.circlepath",
                               title: "暂无周收盘调仓单",
                               hint: "到 ETF 轮动页查看或更新数据",
                               compact: true)
            }
        }
    }

    var limitUpBreadthCard: some View {
        Card("涨停梯队") {
            VStack(alignment: .leading, spacing: 8) {
                if let s = store.limitUpSummary {
                    Text("\(s.date) 涨停池")
                        .font(.caption2)
                        .foregroundStyle(Tok.labelSecondary)
                    HStack(spacing: 8) {
                        dashboardMetricCell("涨停家数", "\(s.count)")
                        dashboardMetricCell("连板家数", "\(s.consecutive)")
                        dashboardMetricCell("最高板", "\(s.maxBoards) 板",
                                            color: s.maxBoards >= 5 ? Sem.up : nil)
                        dashboardMetricCell("封单额", String(format: "%.1f亿", s.sealFundYi))
                    }
                    if !s.topIndustries.isEmpty {
                        Text("集中行业 " + s.topIndustries.map { "\($0.name) \($0.count)" }
                            .joined(separator: " · "))
                            .font(.caption2)
                            .foregroundStyle(Tok.labelSecondary)
                            .lineLimit(1)
                    }
                    if s.resealed > 0 {
                        Text("含回封 \(s.resealed) 只")
                            .font(.caption2)
                            .foregroundStyle(Tok.labelSecondary)
                    }
                } else {
                    EmptyStateView(icon: "chart.bar.doc.horizontal",
                                   title: "暂无涨停池",
                                   hint: "盘后自动生成",
                                   compact: true)
                }
                // 涨跌停榜入口（涨停 / 炸板 / 跌停三池）：无论库里有没有今日涨停池都放出来 ——
                // 炸板 / 跌停池是弹窗里按需现抓的，不依赖 `limit_up_pool`。
                HStack {
                    Spacer(minLength: 0)
                    Button("涨跌停榜") { Page.select(.limit) }
                        .btnSecondary()
                        .controlSize(.mini)
                        .help("打开涨跌停榜页（涨停 / 炸板 / 跌停三池与封板率）")
                }
            }
        }
    }

    // MARK: 市场宽度 · 左卡（涨跌家数 / 摘要 / 11 档分布 / 涨跌停概览）

    /// 左卡：沪深两市涨跌家数 + 摘要 6 格 + 上涨占比 + 11 档分布 + 涨停/炸板/跌停/封板率 + 两融脚注。
    ///
    /// ⚠ 卡头不再放标题 / 副标题：与右卡（成交额分时）左右等高，标题行省略，避免两卡上下错位。
    /// 口径：涨跌家数 + 成交额取东财指数快照（上证指数 = 沪市、深证成指 = 深市），
    /// 涨停 / 炸板 / 跌停取东财三个池子的总条数；缺的那项显示「—」而不是 0。
    var breadthLeftCard: some View {
        Card {
            if let s = store.marketBreadth, s.hasCounts {
                VStack(alignment: .leading, spacing: 9) {
                    BreadthSummaryGrid(snapshot: s, prevAmount: store.marketBreadthPrevAmount,
                                       includeAmounts: false)
                        .contentShape(Rectangle())
                        .onTapGesture { Page.select(.breadth) }
                        .clickableRow()
                        .help("点击查看涨跌分布页")
                    breadthRatioRow(s)
                    if store.isDashboardToday {
                        if let d = store.breadthDistribution {
                            breadthDistributionChart(d)
                        } else if store.breadthDistributionFetching {
                            RoundedRectangle(cornerRadius: 6)
                                .fill(Tok.skeleton)
                                .frame(height: 82)
                                .revealIn(0)
                        }
                    }
                    HStack(spacing: 8) {
                        breadthMetricCell("涨停", Double(s.limitUpCount ?? 0),
                                          text: s.limitUpCount.map { "\($0)" } ?? "—", color: Sem.up)
                        breadthMetricCell("炸板", Double(s.brokenCount ?? 0),
                                          text: s.brokenCount.map { "\($0)" } ?? "—", color: Sem.warn)
                        breadthMetricCell("跌停", Double(s.limitDownCount ?? 0),
                                          text: s.limitDownCount.map { "\($0)" } ?? "—", color: Sem.down)
                        breadthMetricCell("封板率", (s.sealRate ?? 0) * 100,
                                          text: s.sealRate.map { String(format: "%.1f%%", $0 * 100) } ?? "—")
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { Page.select(.limit) }
                    .clickableRow()
                    .help("点击查看涨跌停榜")
                    if let m = store.marginTradingRows.first {
                        marginTradingFootnote(m)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // 与右卡等高：EqualHeightRow 传入统一行高提案时铺满卡面
                .frame(maxHeight: .infinity, alignment: .top)
            } else if store.marketBreadthFetching {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("加载市场宽度…")
                        .font(AppFont.detail)
                        .foregroundStyle(Tok.labelSecondary)
                }
                .frame(maxWidth: .infinity, minHeight: 64)
            } else {
                EmptyStateView(icon: "chart.bar.xaxis",
                               title: "暂无市场宽度",
                               hint: "交易时段每 60 秒自动刷新；历史日读当日快照",
                               compact: true)
            }
        }
    }

    /// 涨跌分布条：上涨占比一条（红）+ 文字占比（数值变化按位滚动）
    private func breadthRatioRow(_ s: MarketBreadthSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("涨跌分布")
                    .font(AppFont.detailSmall)
                    .foregroundStyle(Tok.labelSecondary)
                Spacer(minLength: 8)
                Text("上涨占比")
                    .font(AppFont.detailSmall)
                    .foregroundStyle(Tok.labelSecondary)
                Text(String(format: "%.1f%%", s.upRatio * 100))
                    .font(AppFont.detailSmall.monospacedDigit())
                    .foregroundStyle(Tok.label)
                    .contentTransition(.numericText(value: s.upRatio))
                    .motionAware(Mot.value, value: s.upRatio)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Tok.sunken)
                    Capsule()
                        .fill(Sem.up)
                        .frame(width: max(4, geo.size.width * CGFloat(s.upRatio)))
                        .motionAware(Mot.value, value: s.upRatio)
                }
            }
            .frame(height: 6)
        }
    }

    /// 涨跌分布分段图（同花顺 11 档：跌幅 → 平盘 → 涨幅）。
    /// 柱高用幂次（0.32）压缩：最跌/最涨两侧常有大单边桶，线性刻度会把中间桶压成看不见。
    private func breadthDistributionChart(_ d: BreadthDistribution) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("涨跌分布 · 分段")
                    .font(AppFont.detailSmall)
                    .foregroundStyle(Tok.labelSecondary)
                Spacer(minLength: 8)
                Text(breadthDistributionSourceText(d))
                    .font(AppFont.detailSmall)
                    .foregroundStyle(Tok.labelSecondary)
                    .lineLimit(1)
            }
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(d.buckets) { b in
                    VStack(spacing: 2) {
                        Text("\(b.count)")
                            .font(AppFont.detailSmall.monospacedDigit())
                            .foregroundStyle(b.count == 0 ? Tok.labelSecondary : Tok.label)
                            .lineLimit(1)
                            .minimumScaleFactor(0.55)
                        GeometryReader { geo in
                            let ratio = Double(b.count) / Double(max(1, d.maxCount))
                            let h = max(3, geo.size.height * CGFloat(pow(ratio, 0.32)))
                            ZStack(alignment: .bottom) {
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(Tok.sunken)
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(breadthBucketColor(b))
                                    .frame(height: h)
                            }
                        }
                        .frame(height: 44)
                        Text(b.shortLabel)
                            .font(AppFont.detailSmall)
                            .foregroundStyle(Tok.labelSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.55)
                    }
                    .frame(maxWidth: .infinity)
                    .help("\(b.label)：\(b.count) 家")
                }
            }
            HStack(spacing: 8) {
                Text("跌 \(d.down)")
                    .foregroundStyle(Sem.down)
                Spacer(minLength: 4)
                Text("平 \(d.flat)")
                    .foregroundStyle(Tok.labelSecondary)
                Spacer(minLength: 4)
                Text("涨 \(d.up)")
                    .foregroundStyle(Sem.up)
            }
            .font(AppFont.detailSmall.monospacedDigit())
        }
        .padding(.vertical, 2)
        .revealIn(1)
        .help("全市场涨跌区间分布（同花顺实时口径）：跌 \(d.down) 家 / 平 \(d.flat) 家 / 涨 \(d.up) 家，涨停 \(d.limitUp) / 跌停 \(d.limitDown)。只展示、不进评分。")
    }

    private func breadthBucketColor(_ b: BreadthBucket) -> Color {
        switch b.direction {
        case .up: return Sem.up
        case .down: return Sem.down
        case .flat: return Tok.labelSecondary
        }
    }

    private func breadthDistributionSourceText(_ d: BreadthDistribution) -> String {
        let t = d.updatedTime.count >= 16 ? String(d.updatedTime.dropFirst(5).prefix(11)) : ""
        return t.isEmpty ? "同花顺 · 实时" : "同花顺 · \(t)"
    }

    /// 市场宽度格：数字走 `RollingNumber`（盘中值变化时按位滚动）
    private func breadthMetricCell(_ label: String, _ value: Double, text: String,
                                   color: Color? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            RollingNumber(value, text: text,
                          font: AppFont.numeric(AppFont.body.weight(.semibold)),
                          color: color ?? Tok.label)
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

    /// 两融余额脚注（沪深两市，T+1 披露）：只展示、不进评分 / 不进大盘灯。
    private func marginTradingFootnote(_ m: MarginTradingRow) -> some View {
        HStack(spacing: 6) {
            Text("两融余额")
                .foregroundStyle(Tok.labelSecondary)
            Text(String(m.date.suffix(5)))
                .foregroundStyle(Tok.labelSecondary)
            Text(String(format: "%.2f 万亿", m.balanceYi / 10000))
                .foregroundStyle(Tok.label)
            Text("融资净买入")
                .foregroundStyle(Tok.labelSecondary)
            Text(String(format: "%+.1f 亿", m.financingNetBuyYi))
                .foregroundStyle(Sem.pnl(m.financingNetBuy))
            Spacer(minLength: 0)
        }
        .font(AppFont.detailSmall.monospacedDigit())
        .lineLimit(1)
        .help("沪深两市融资融券余额（东财，T+1 披露）：余额 \(String(format: "%.2f", m.balanceYi)) 亿，融资净买入 \(String(format: "%+.1f", m.financingNetBuyYi)) 亿。只展示、不进评分。")
    }

    private func rotationHeadline(_ s: EtfRotationSignal) -> String {
        if !s.gateOn || s.picks.isEmpty { return "100% 国债ETF" }
        return s.picks.map(\.name).joined(separator: " · ")
    }

    private func dashboardMetricCell(_ label: String, _ value: String,
                                     color: Color? = nil) -> some View {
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
}

/// 看板领涨板块 → 板块热度页的一次性选中传递（视图层内共享）。
enum BoardRoute {
    static var pendingCode: String?
}
