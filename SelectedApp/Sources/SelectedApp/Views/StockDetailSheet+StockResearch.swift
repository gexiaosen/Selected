import SwiftUI
import SelectedCore

// MARK: - 详情页卡片（三）：个股资金分析 / 个股两融（第三轮吸收爱盯盘）

/// 基金资料卡三分段：概况 / 季报持仓 / 净值与估值
enum FundInfoTab: String, Hashable {
    case profile, holdings, estimate
}

extension StockDetailSheet {

    // MARK: 主力与散户（当日博弈 + 分时资金）

    @ViewBuilder
    var stockFundFlowCard: some View {
        if !stockFundFlowUnsupported {
            Card("主力与散户", subtitle: stockFundSubtitle) {
                if stockFundFlowLoading && stockFundFlow == nil {
                    researchSkeleton
                } else if stockFundFlowFailed && stockFundFlow == nil {
                    researchFailure("主力资金数据未取到", hint: "腾讯 hsfundtab 暂不可用或返回异常") {
                        Task { await loadStockFundAnalysis() }
                    }
                } else if let snap = stockFundFlow, let t = snap.today {
                    VStack(alignment: .leading, spacing: 10) {
                        stockFundHero(snap, t: t)
                        stockFundDonuts(t)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 106), spacing: 8)], spacing: 8) {
                            researchMetric("主力净流入", StockFmt.signedFlow(t.mainNetIn),
                                           color: t.mainNetIn.map { Sem.pnl($0) })
                            researchMetric("主力买入", StockFmt.compact(t.mainIn))
                            researchMetric("主力卖出", StockFmt.compact(t.mainOut))
                            researchMetric("散户净流入", StockFmt.signedFlow(t.retailNetIn),
                                           color: t.retailNetIn.map { Sem.pnl($0) })
                            researchMetric("超大单净额", StockFmt.signedFlow(t.superFlow),
                                           color: t.superFlow.map { Sem.pnl($0) })
                            researchMetric("大单净额", StockFmt.signedFlow(t.bigFlow),
                                           color: t.bigFlow.map { Sem.pnl($0) })
                            researchMetric("中单净额", StockFmt.signedFlow(t.normalFlow),
                                           color: t.normalFlow.map { Sem.pnl($0) })
                            researchMetric("小单净额", StockFmt.signedFlow(t.smallFlow),
                                           color: t.smallFlow.map { Sem.pnl($0) })
                        }
                        if !snap.intraday.isEmpty {
                            HStack(spacing: 8) {
                                Text("今日主力净流入与涨跌幅")
                                    .font(AppFont.detailSmall.weight(.semibold))
                                    .foregroundStyle(Tok.labelSecondary)
                                Spacer()
                                researchLegend("主力", color: intradayMainColor(snap.intraday))
                                researchLegend("散户", color: Tok.labelSecondary)
                                if snap.intraday.contains(where: { $0.price != nil }) {
                                    researchLegend("股价", color: Sem.info)
                                }
                            }
                            IntradayFlowChart(points: snap.intraday, showPrice: true)
                                .frame(height: 74)
                                .background(Tok.sunken, in: RoundedRectangle(cornerRadius: 8))
                            HStack {
                                Text(snap.intraday.first?.time ?? "")
                                Spacer()
                                Text(intradayPriceSummary(snap.intraday))
                                Spacer()
                                Text(snap.intraday.last?.time ?? "")
                            }
                            .font(AppFont.micro.monospacedDigit())
                            .foregroundStyle(Tok.labelSecondary)
                        }
                        if let rank = t.rank {
                            HStack(spacing: 6) {
                                Text("市场排名 \(rank)")
                                    .font(AppFont.detailSmall.weight(.medium))
                                    .foregroundStyle(Tok.label)
                                if let mc = t.marketCapRatio {
                                    Text("占流通市值 \(mc)%")
                                        .font(AppFont.detailSmall)
                                        .foregroundStyle(Tok.labelSecondary)
                                }
                                if let pct = t.mainInRate, let outp = t.mainOutRate {
                                    Text("主力买入占比 \(StockFmt.percent(pct)) · 卖出占比 \(StockFmt.percent(outp))")
                                        .font(AppFont.detailSmall)
                                        .foregroundStyle(Tok.labelSecondary)
                                }
                            }
                        } else if let pct = t.mainInRate, let outp = t.mainOutRate {
                            Text("主力买入占比 \(StockFmt.percent(pct)) · 卖出占比 \(StockFmt.percent(outp))")
                                .font(AppFont.detailSmall)
                                .foregroundStyle(Tok.labelSecondary)
                        }
                        if let s = t.summary {
                            Text(s)
                                .font(AppFont.detailSmall)
                                .foregroundStyle(Tok.labelSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        CaliberTip(text: stockFundCaliber, title: "主力资金口径")
                    }
                } else {
                    Text("该股暂无当日主力 / 散户统计")
                        .font(AppFont.detail)
                        .foregroundStyle(Tok.labelSecondary)
                }
            }
        }
    }

    // MARK: 资金分析 hero / 多日汇总 / 主力散户双环

    @ViewBuilder
    private func stockFundHero(_ snap: StockFundFlowSnapshot, t: StockFundFlowToday) -> some View {
        let three = fundDaySum(snap.days, 3)
        let five = snap.fiveDayMainNetIn ?? fundDaySum(snap.days, 5)
        let ten = fundDaySum(snap.days, 10)
        let twenty = fundDaySum(snap.days, 20)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("今日主力净流入")
                        .font(AppFont.detailSmall)
                        .foregroundStyle(Tok.labelSecondary)
                    Text(StockFmt.signedFlow(t.mainNetIn))
                        .font(AppFont.displayNumeric(20, weight: .bold))
                        .foregroundStyle(Sem.pnl(t.mainNetIn))
                }
                Spacer(minLength: 6)
                VStack(alignment: .trailing, spacing: 2) {
                    Text("市场排名 \(t.rank ?? "—")")
                        .font(AppFont.detailSmall.weight(.medium))
                        .foregroundStyle(Tok.label)
                    Text("占流通市值 \((t.marketCapRatio ?? "—"))\(t.marketCapRatio == nil ? "" : "%")")
                        .font(AppFont.micro)
                        .foregroundStyle(Tok.labelSecondary)
                }
            }
            if let streak = fundStreakText(t, days: snap.days) {
                Text(streak)
                    .font(AppFont.detailSmall.weight(.medium))
                    .foregroundStyle(streak.contains("流入") ? Sem.up : Sem.down)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 98), spacing: 8)], spacing: 8) {
                researchMetric("3日净流入", StockFmt.signedFlow(three), color: three.map { Sem.pnl($0) })
                researchMetric("5日净流入", StockFmt.signedFlow(five), color: five.map { Sem.pnl($0) })
                researchMetric("10日净流入", StockFmt.signedFlow(ten), color: ten.map { Sem.pnl($0) })
                researchMetric("20日净流入", StockFmt.signedFlow(twenty), color: twenty.map { Sem.pnl($0) })
            }
        }
    }

    private func fundDaySum(_ days: [StockFundFlowDay], _ n: Int) -> Double? {
        guard !days.isEmpty else { return nil }
        return Array(days.suffix(n)).reduce(0.0) { $0 + $1.mainNetIn }
    }

    private func fundStreakText(_ t: StockFundFlowToday, days: [StockFundFlowDay]) -> String? {
        if let s = t.summary,
           let r = s.range(of: "连续[0-9]+日净(?:流入|流出)", options: .regularExpression) {
            return String(s[r])
        }
        guard let last = days.last?.mainNetIn else { return nil }
        let positive = last >= 0
        var count = 0
        for d in days.reversed() where (d.mainNetIn >= 0) == positive { count += 1 }
        guard count > 0 else { return nil }
        return "连续 \(count) 日净\(positive ? "流入" : "流出")"
    }

    @ViewBuilder
    private func stockFundDonuts(_ t: StockFundFlowToday) -> some View {
        let hasMain = (t.mainIn ?? 0) + (t.mainOut ?? 0) > 0
        let hasRetail = (t.retailIn ?? 0) + (t.retailOut ?? 0) > 0
        if hasMain || hasRetail {
            VStack(alignment: .leading, spacing: 7) {
                Text("主力散户博弈 · 主力与散户资金流向占比")
                    .font(AppFont.detailSmall.weight(.semibold))
                    .foregroundStyle(Tok.labelSecondary)
                HStack(alignment: .top, spacing: 10) {
                    if hasMain {
                        FlowDonut(title: "主力", inflow: t.mainIn, outflow: t.mainOut,
                                  net: t.mainNetIn, accent: Sem.brand)
                    }
                    if hasRetail {
                        FlowDonut(title: "散户", inflow: t.retailIn, outflow: t.retailOut,
                                  net: t.retailNetIn, accent: Tok.labelSecondary)
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        if let inp = t.mainInRate, let outp = t.mainOutRate {
                            let total = inp + outp
                            Text("主力成交占比 \(StockFmt.percent(total))")
                                .font(AppFont.detailSmall.weight(.medium))
                                .foregroundStyle(Tok.label)
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Tok.chip)
                                    Capsule().fill(Tok.tint(Sem.brand, .strong))
                                        .frame(width: max(3, geo.size.width * min(1, total / 100)))
                                }
                            }
                            .frame(height: 7)
                        }
                        if let inp = t.retailInRate, let outp = t.retailOutRate {
                            Text("散户成交占比 \(StockFmt.percent(inp + outp))")
                                .font(AppFont.micro)
                                .foregroundStyle(Tok.labelSecondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(9)
                .background(Tok.sunken, in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private func intradayPriceSummary(_ points: [StockFundFlowIntradayPoint]) -> String {
        let prices = points.compactMap(\.price)
        guard let first = prices.first, let last = prices.last, first > 0 else { return "" }
        let pct = (last / first - 1) * 100
        return "股价 \(String(format: "%.2f", last))  \(String(format: "%+.2f%%", pct))"
    }

    private var stockFundSubtitle: String {
        guard let t = stockFundFlow?.today else { return stockFundFlowLoading ? "" : "当日统计" }
        if let rank = t.rank { return "主力净流入排名 \(rank)" }
        return "当日主力 / 散户买卖统计"
    }

    private var stockFundCaliber: String {
        "数据来自腾讯 hsfundtab（不落库）：主力 = 超大单 + 大单，散户 = 中单 + 小单；"
            + "源口径为单笔成交金额 ≥20 万元或 ≥6 万股判为主力资金；当日分时曲线为累计净流入。"
            + ""
    }

    private func intradayMainColor(_ points: [StockFundFlowIntradayPoint]) -> Color {
        let last = points.last?.mainNetIn ?? 0
        return last >= 0 ? Sem.up : Sem.down
    }

    private func researchLegend(_ text: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text)
                .font(AppFont.micro)
                .foregroundStyle(Tok.labelSecondary)
        }
    }

    // MARK: 近 20 日主力净流入与股价

    @ViewBuilder
    var fundFlowTrendCard: some View {
        if !stockFundFlowUnsupported {
            Card("近 20 日主力与股价", subtitle: fundFlowTrendSubtitle) {
                if stockFundFlowLoading && stockFundFlow == nil {
                    researchSkeleton
                } else if stockFundFlowFailed && stockFundFlow == nil {
                    researchFailure("近 20 日主力数据未取到", hint: "腾讯 hsfundtab 暂不可用或返回异常") {
                        Task { await loadStockFundAnalysis() }
                    }
                } else if let snap = stockFundFlow, !snap.days.isEmpty {
                    let days = Array(snap.days.suffix(20))
                    let sumNet = days.reduce(0.0) { $0 + $1.mainNetIn }
                    let inflowDays = days.filter { $0.mainNetIn > 0 }.count
                    let fiveDay = snap.fiveDayMainNetIn ?? days.suffix(5).reduce(0.0) { $0 + $1.mainNetIn }
                    let lastDate = days.last?.date ?? ""
                    VStack(alignment: .leading, spacing: 10) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 106), spacing: 8)], spacing: 8) {
                            researchMetric("近 20 日主力累计", StockFmt.signedFlow(sumNet),
                                           color: Sem.pnl(sumNet))
                            researchMetric("近 5 日主力累计", StockFmt.signedFlow(fiveDay),
                                           color: Sem.pnl(fiveDay))
                            researchMetric("净流入天数", "\(inflowDays) / \(days.count)")
                            researchMetric("最新收盘", StockFmt.price(days.last?.price, code: code))
                        }
                        HStack(spacing: 10) {
                            Text("近 20 日主力净流入与股价")
                                .font(AppFont.detailSmall.weight(.semibold))
                                .foregroundStyle(Tok.labelSecondary)
                            Spacer()
                            researchLegend("主力净流入", color: Sem.brand)
                            if days.compactMap(\.price).count >= 2 {
                                researchLegend("收盘价", color: Sem.info)
                            }
                        }
                        ComboBarsLineCanvas(bars: days.map(\.mainNetIn),
                                            line: days.map(\.price), lineColor: Sem.info)
                            .frame(height: 86)
                            .background(Tok.sunken, in: RoundedRectangle(cornerRadius: 8))
                        if let lo = days.map(\.mainNetIn).min(), let hi = days.map(\.mainNetIn).max() {
                            HStack {
                                Text("主力净额 低 \(StockFmt.signedFlow(lo)) / 高 \(StockFmt.signedFlow(hi))")
                                Spacer()
                                if let prices = days.compactMap(\.price).min(),
                                   let high = days.compactMap(\.price).max() {
                                    Text("股价 \(StockFmt.price(prices, code: code))–\(StockFmt.price(high, code: code))")
                                }
                            }
                            .font(AppFont.micro.monospacedDigit())
                            .foregroundStyle(Tok.labelSecondary)
                        }
                        HStack {
                            Text(days.first?.date ?? "")
                            Spacer()
                            Text(lastDate)
                        }
                        .font(AppFont.micro.monospacedDigit())
                        .foregroundStyle(Tok.labelSecondary)
                        CaliberTip(text: "近 20 个交易日数据来自腾讯 hsfundtab：柱 = 当日主力净流入（主力 = 超大单 + 大单），"
                                   + "线 = 当日收盘价；日期从左到右由早到晚。",
                                   title: "20 日主力口径")
                    }
                } else {
                    Text("该股暂无近 20 日主力资金数据")
                        .font(AppFont.detail)
                        .foregroundStyle(Tok.labelSecondary)
                }
            }
        }
    }

    private var fundFlowTrendSubtitle: String {
        guard let days = stockFundFlow?.days, !days.isEmpty else { return "" }
        return "截至 \(days.last?.date ?? "") · \(min(20, days.count)) 个交易日"
    }

    // MARK: 个股两融（融资余额 / 融资净买入）

    @ViewBuilder
    var stockMarginCard: some View {
        if !stockMarginUnsupported {
            Card("个股两融", subtitle: stockMarginSubtitle) {
                if stockMarginLoading && stockMarginPoints.isEmpty {
                    researchSkeleton
                } else if stockMarginFailed && stockMarginPoints.isEmpty {
                    researchFailure("个股两融未取到", hint: "腾讯 hspublic 暂不可用或该股暂无两融数据") {
                        Task { await loadStockMargin() }
                    }
                } else if let latest = stockMarginPoints.last {
                    let days = Array(stockMarginPoints.suffix(20))
                    let sumNet = days.compactMap(\.financingNetBuy).reduce(0.0, +)
                    let balanceChange: Double? = {
                        guard let first = days.first?.financingBalance,
                              let last = days.last?.financingBalance else { return nil }
                        return last - first
                    }()
                    VStack(alignment: .leading, spacing: 10) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 106), spacing: 8)], spacing: 8) {
                            researchMetric("融资余额", StockFmt.compact(latest.financingBalance))
                            researchMetric("融券余额", StockFmt.compact(latest.shortBalance))
                            researchMetric("融资净买入", StockFmt.signedFlow(latest.financingNetBuy),
                                           color: latest.financingNetBuy.map { Sem.pnl($0) })
                            researchMetric("近 20 日融资净买入", StockFmt.signedFlow(sumNet),
                                           color: Sem.pnl(sumNet))
                            researchMetric("近 20 日余额变化", StockFmt.signedFlow(balanceChange),
                                           color: balanceChange.map { Sem.pnl($0) })
                            if let streak = marginStreak(days) {
                                researchMetric("融资连续方向", streak,
                                               color: streak.contains("净买入") ? Sem.up : Sem.down)
                            }
                        }
                        HStack(spacing: 10) {
                            Text("融资净买入与融资余额")
                                .font(AppFont.detailSmall.weight(.semibold))
                                .foregroundStyle(Tok.labelSecondary)
                            Spacer()
                            researchLegend("融资净买入", color: Sem.brand)
                            researchLegend("融资余额", color: Sem.info)
                        }
                        ComboBarsLineCanvas(bars: days.map { $0.financingNetBuy ?? 0 },
                                            line: days.map(\.financingBalance), lineColor: Sem.info)
                            .frame(height: 78)
                            .background(Tok.sunken, in: RoundedRectangle(cornerRadius: 8))
                        HStack {
                            Text(days.first?.date ?? "")
                            Spacer()
                            Text(latest.date)
                        }
                        .font(AppFont.micro.monospacedDigit())
                        .foregroundStyle(Tok.labelSecondary)
                        CaliberTip(text: "个股两融来自腾讯 hspublic（rzrq）：融资余额 = 融资买入尚未偿还的金额，"
                                   + "融资净买入 = 当日融资买入额 - 融资偿还额（可负）；"
                                   + "源返回约 60 个交易日，此处展示最近 20 日。",
                                   title: "个股两融口径")
                    }
                } else {
                    Text("该股暂无两融数据")
                        .font(AppFont.detail)
                        .foregroundStyle(Tok.labelSecondary)
                }
            }
        }
    }

    private func marginStreak(_ days: [StockMarginPoint]) -> String? {
        guard let last = days.last?.financingNetBuy, last != 0 else { return nil }
        let positive = last > 0
        var count = 0
        for d in days.reversed() {
            guard let v = d.financingNetBuy, v != 0, (v > 0) == positive else { break }
            count += 1
        }
        guard count > 0 else { return nil }
        return "连续 \(count) 日净\(positive ? "买入" : "偿还")"
    }

    private var stockMarginSubtitle: String {
        guard let date = stockMarginPoints.last?.date else { return stockMarginLoading ? "" : "暂无数据" }
        return "截至 \(date) · 融资余额 / 融资净买入"
    }

    // MARK: 财务趋势 / 业绩脉搏

    @ViewBuilder
    var financialTrendCard: some View {
        if !stockFinancialsUnsupported {
            Card("财务趋势", subtitle: financialTrendSubtitle) {
                if stockFinancialsLoading && stockFinancials == nil {
                    researchSkeleton
                } else if stockFinancialsFailed && stockFinancials == nil {
                    researchFailure("财务趋势未取到", hint: "腾讯 finance 接口暂不可用或返回异常") {
                        Task { await loadStockFinancials() }
                    }
                } else if let trend = stockFinancials, let latest = trend.latest {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("业绩脉搏（\(latest.label) · 单季度同比）")
                            .font(AppFont.detailSmall.weight(.semibold))
                            .foregroundStyle(Tok.labelSecondary)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) {
                            researchMetric("营业收入", StockFmt.compact(latest.revenue))
                            researchMetric("营收同比", financialSignedPct(latest.revenueYoY),
                                           color: Sem.pnl(latest.revenueYoY))
                            researchMetric("归母净利", StockFmt.compact(latest.netProfit))
                            researchMetric("归母净利同比", financialSignedPct(latest.netProfitYoY),
                                           color: Sem.pnl(latest.netProfitYoY))
                            researchMetric("扣非净利", StockFmt.compact(latest.deductProfit))
                            researchMetric("经营现金流", StockFmt.compact(latest.operatingCashFlow))
                            researchMetric("每股收益", StockFmt.num(latest.eps, digits: 2) + " 元")
                            researchMetric("净资产收益率", StockFmt.percent(latest.roe))
                            researchMetric("净利率", StockFmt.percent(latest.netMargin))
                        }
                        GlassSegmented(selection: $financialMetric, options: StockFinancialMetric.allCases.map {
                            (value: $0, label: $0.title)
                        })
                        .frame(maxWidth: .infinity, alignment: .leading)
                        financialTrendBody(trend)
                        CaliberTip(text: "数据来自腾讯 finance（basic + main）：每个报告期取 single 单季度值，"
                                   + "同比为源 TBBD 字段；金额单位元，界面折为亿 / 万；"
                                   + "最新 \(trend.periods.count) 个报告期。",
                                   title: "财务趋势口径")
                    }
                } else {
                    Text("该股暂无财务趋势数据")
                        .font(AppFont.detail)
                        .foregroundStyle(Tok.labelSecondary)
                }
            }
        }
    }

    @ViewBuilder
    private func financialTrendBody(_ trend: StockFinancialTrend) -> some View {
        let metric = financialMetric
        let plotted: [(label: String, value: Double)] = trend.periods.compactMap { p in
            guard let v = p.value(for: metric) else { return nil }
            return (p.label, v)
        }
        let latest = trend.latest
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(metric.title)
                    .font(AppFont.detail.weight(.semibold))
                    .foregroundStyle(Tok.label)
                Text(financialValueText(latest?.value(for: metric), metric: metric))
                    .font(AppFont.numeric(AppFont.body.weight(.semibold)))
                    .foregroundStyle(Tok.label)
                if let y = latest?.yoy(for: metric) {
                    Text("同比 \(financialSignedPct(y))")
                        .font(AppFont.detail)
                        .foregroundStyle(Sem.pnl(y))
                }
                Spacer()
                Text("单位：\(financialUnit(metric)) · 单季度")
                    .font(AppFont.detailSmall)
                    .foregroundStyle(Tok.labelSecondary)
            }
            if plotted.count >= 2 {
                FinancialBarChart(
                    points: plotted,
                    valueText: { financialValueText($0, metric: metric) },
                    axisText: { financialAxisText($0, metric: metric) }
                )
            } else {
                Text("可用的单季度报告期不足两期，暂不画走势")
                    .font(AppFont.detailSmall)
                    .foregroundStyle(Tok.labelSecondary)
            }
        }
    }

    private var financialTrendSubtitle: String {
        guard let trend = stockFinancials, let latest = trend.latest else {
            return stockFinancialsLoading ? "" : "单季度趋势"
        }
        return "\(trend.periods.count) 个报告期 · 最新 \(latest.label)"
    }

    private func financialValueText(_ v: Double?, metric: StockFinancialMetric) -> String {
        guard let v else { return "—" }
        if metric.isMoney { return StockFmt.compact(v) }
        if metric == .eps { return StockFmt.num(v, digits: 2) + " 元" }
        return StockFmt.percent(v)
    }

    private func financialSignedPct(_ v: Double?) -> String {
        guard let v else { return "—" }
        return String(format: "%+.2f%%", v)
    }

    private func financialUnit(_ metric: StockFinancialMetric) -> String {
        if metric.isMoney { return "元" }
        if metric == .eps { return "元/股" }
        return "%"
    }

    /// 财务柱状图 Y 轴刻度文字：紧凑显示（500亿 / 25% / 20），避免轴标签占太多宽度。
    private func financialAxisText(_ v: Double, metric: StockFinancialMetric) -> String {
        guard abs(v) >= 0.0001 else { return "0" }
        let sign = v < 0 ? "-" : ""
        let a = abs(v)
        if metric.isMoney {
            if a >= 1_0000_0000 { return sign + trimmedAxisNumber(a / 1_0000_0000) + "亿" }
            if a >= 1_0000 { return sign + trimmedAxisNumber(a / 1_0000) + "万" }
            return sign + trimmedAxisNumber(a)
        }
        if metric == .eps { return sign + trimmedAxisNumber(a, digits: 2) }
        return sign + trimmedAxisNumber(a, digits: 1) + "%"
    }

    private func trimmedAxisNumber(_ value: Double, digits: Int = 1) -> String {
        var s = String(format: "%.\(digits)f", value)
        if s.contains(".") {
            while s.hasSuffix("0") { s.removeLast() }
            if s.hasSuffix(".") { s.removeLast() }
        }
        return s
    }

    // MARK: 公告

    @ViewBuilder
    var announcementsCard: some View {
        if !announcementsUnsupported {
            Card("公告", subtitle: announcementsSubtitle) {
                if announcementsLoading && announcements.isEmpty {
                    researchSkeleton
                } else if announcementsFailed && announcements.isEmpty {
                    researchFailure("公告未取到", hint: "东财公告中心暂不可用或返回异常") {
                        Task { await loadAnnouncements() }
                    }
                } else if announcements.isEmpty {
                    Text("该股近期暂无公告")
                        .font(AppFont.detail)
                        .foregroundStyle(Tok.labelSecondary)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        announcementTypeDistribution
                            .padding(.bottom, 8)
                        ForEach(Array(announcements.enumerated()), id: \.offset) { idx, a in
                            announcementRow(a)
                            if idx < announcements.count - 1 {
                                Rectangle().fill(Tok.hairline).frame(height: 0.5)
                            }
                        }
                        CaliberTip(text: "公告来自东方财富公告中心（最近 12 条，按披露时间倒序）；"
                                   + "点标题在浏览器打开东财公告详情页。",
                                   title: "公告口径")
                            .padding(.top, 8)
                    }
                }
            }
        }
    }

    private var announcementTypeRows: [(category: String, count: Int)] {
        var counts: [String: Int] = [:]
        for a in announcements {
            let key = a.category.trimmingCharacters(in: .whitespacesAndNewlines)
            counts[key.isEmpty ? "未分类" : key, default: 0] += 1
        }
        return counts.sorted { $0.value > $1.value || ($0.value == $1.value && $0.key < $1.key) }
            .map { (category: $0.key, count: $0.value) }
    }

    @ViewBuilder
    private var announcementTypeDistribution: some View {
        let rows = announcementTypeRows
        if rows.count > 1 {
            let top = max(1, rows.prefix(5).map(\.count).max() ?? 1)
            VStack(alignment: .leading, spacing: 5) {
                Text("公告类型分布")
                    .font(AppFont.micro.weight(.medium))
                    .foregroundStyle(Tok.labelSecondary)
                ForEach(Array(rows.prefix(5).enumerated()), id: \.offset) { _, row in
                    HStack(spacing: 6) {
                        Text(row.category)
                            .font(AppFont.micro)
                            .foregroundStyle(Tok.label)
                            .lineLimit(1)
                            .frame(width: 72, alignment: .leading)
                        ZStack(alignment: .leading) {
                            Capsule().fill(Tok.chip).frame(height: 6)
                            Capsule().fill(Tok.tint(Sem.info, .strong))
                                .frame(width: max(4, 150 * CGFloat(row.count) / CGFloat(top)), height: 6)
                        }
                        .frame(width: 150, alignment: .leading)
                        Text("\(row.count) 条")
                            .font(AppFont.micro.monospacedDigit())
                            .foregroundStyle(Tok.labelSecondary)
                    }
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Tok.sunken, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Tok.hairline, lineWidth: 0.6))
        }
    }

    private var announcementsSubtitle: String {
        guard !announcements.isEmpty else { return announcementsLoading ? "" : "近期公告" }
        return "最近 \(announcements.count) 条 · 最新 \(announcements.first?.date ?? "")"
    }

    @ViewBuilder
    private func announcementRow(_ a: StockAnnouncement) -> some View {
        let content = HStack(alignment: .top, spacing: 8) {
            Text(a.date)
                .font(AppFont.micro.monospacedDigit())
                .foregroundStyle(Tok.labelSecondary)
                .frame(width: 68, alignment: .leading)
            Text(a.title)
                .font(AppFont.detail)
                .foregroundStyle(Tok.label)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            if !a.category.isEmpty {
                Text(a.category)
                    .font(AppFont.micro)
                    .foregroundStyle(Sem.info)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Tok.tint(Sem.info, .chip), in: RoundedRectangle(cornerRadius: 4))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: "arrow.up.right.square")
                .font(.caption2)
                .foregroundStyle(Tok.labelSecondary)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        if let url = URL(string: a.url) {
            Link(destination: url) { content }
                .buttonStyle(.plain)
                .help("在东财公告详情页打开：\(a.title)")
        } else {
            content
        }
    }

    // MARK: 取数

    func loadStockFundAnalysis() async {
        stockFundFlowLoading = true
        guard FundFlowStore.isKnownStock(code) else {
            stockFundFlowUnsupported = true
            stockFundFlowLoading = false
            return
        }
        stockFundFlowUnsupported = false
        let target = code
        let fetched = await Task.detached(priority: .utility) {
            TencentFundFlowSource.fetch(code: target)
        }.value
        guard !Task.isCancelled else { return }
        stockFundFlowLoading = false
        if let fetched {
            stockFundFlow = fetched
            stockFundFlowFailed = false
        } else if stockFundFlow == nil {
            stockFundFlowFailed = true
        }
    }

    func loadStockMargin() async {
        stockMarginLoading = true
        guard FundFlowStore.isKnownStock(code) else {
            stockMarginUnsupported = true
            stockMarginLoading = false
            return
        }
        stockMarginUnsupported = false
        let target = code
        let fetched = await Task.detached(priority: .utility) {
            TencentMarginSource.fetch(code: target)
        }.value
        guard !Task.isCancelled else { return }
        stockMarginLoading = false
        if let rows = fetched, !rows.isEmpty {
            stockMarginPoints = rows
            stockMarginFailed = false
        } else if stockMarginPoints.isEmpty {
            stockMarginFailed = true
        }
    }

    func loadAnnouncements() async {
        announcementsLoading = true
        guard FundFlowStore.isKnownStock(code) else {
            announcementsUnsupported = true
            announcementsLoading = false
            return
        }
        announcementsUnsupported = false
        let target = code
        let fetched = await Task.detached(priority: .utility) {
            AnnouncementSource.fetch(code: target, pageSize: 12)
        }.value
        guard !Task.isCancelled else { return }
        announcementsLoading = false
        if let rows = fetched {
            announcements = rows
            announcementsFailed = false
        } else if announcements.isEmpty {
            announcementsFailed = true
        }
    }

    func loadStockFinancials() async {
        stockFinancialsLoading = true
        guard FundFlowStore.isKnownStock(code) else {
            stockFinancialsUnsupported = true
            stockFinancialsLoading = false
            return
        }
        stockFinancialsUnsupported = false
        let target = code
        let fetched = await Task.detached(priority: .utility) {
            StockFinancialSource.fetch(code: target)
        }.value
        guard !Task.isCancelled else { return }
        stockFinancialsLoading = false
        if let fetched {
            stockFinancials = fetched
            stockFinancialsFailed = false
        } else if stockFinancials == nil {
            stockFinancialsFailed = true
        }
    }

    // MARK: 通用小部件

    func researchMetric(_ label: String, _ value: String, color: Color? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(AppFont.numeric(AppFont.bodySmall.weight(.semibold)))
                .foregroundStyle(color ?? Tok.label)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(AppFont.detailSmall)
                .foregroundStyle(Tok.labelSecondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(Tok.chip, in: RoundedRectangle(cornerRadius: 6))
    }

    var researchSkeleton: some View {
        VStack(alignment: .leading, spacing: 8) {
            RoundedRectangle(cornerRadius: 4).fill(Tok.skeleton).frame(height: 34)
            RoundedRectangle(cornerRadius: 4).fill(Tok.skeleton).frame(height: 56)
        }
    }

    func researchFailure(_ title: String, hint: String, retry: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(AppFont.detail.weight(.medium))
                .foregroundStyle(Tok.label)
            Text(hint)
                .font(AppFont.detailSmall)
                .foregroundStyle(Tok.labelSecondary)
            HStack {
                Spacer()
                Button("重试", action: retry)
                    .btnSecondary()
                    .controlSize(.small)
            }
        }
    }

    // MARK: 基金 / ETF 资料（概况 / 季报持仓 / 净值与场外估值）

    @ViewBuilder
    var fundInfoCard: some View {
        if fundSupported {
            Card("基金资料", subtitle: fundInfoSubtitle) {
                VStack(alignment: .leading, spacing: 10) {
                    GlassSegmented(selection: $fundInfoTab, options: [
                        (value: .profile, label: "概况"),
                        (value: .holdings, label: "季报持仓"),
                        (value: .estimate, label: "净值 / 估值"),
                    ])
                    switch fundInfoTab {
                    case .profile: fundProfileContent
                    case .holdings: fundHoldingsContent
                    case .estimate: fundEstimateContent
                    }
                    CaliberTip(text: "基金概况 / 季报持仓 / 净值估值来自天天基金与东财基金公开接口，按需现抓、不落库；"
                               + "季报持仓为报告期末前十大重仓股，有滞后性；场外估值仅供参考，实际以基金公司披露净值为准。"
                               + "", title: "基金资料口径")
                }
            }
        }
    }

    private var fundInfoSubtitle: String {
        switch fundInfoTab {
        case .profile:
            if let p = fundProfile { return [p.type, p.company].filter { !$0.isEmpty }.joined(separator: " · ") }
            return "基金概况"
        case .holdings:
            if let h = fundHoldings, !h.deadline.isEmpty { return "报告期 \(h.deadline) · \(h.source)" }
            return "季报前十大重仓"
        case .estimate:
            return "最新净值 / 场内实时成交价为准 / 场外估值查询"
        }
    }

    @ViewBuilder
    private var fundProfileContent: some View {
        if fundProfileLoading && fundProfile == nil {
            researchSkeleton
        } else if let p = fundProfile {
            VStack(alignment: .leading, spacing: 8) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 106), spacing: 8)], spacing: 8) {
                    researchMetric("最新净值", p.netValue.map { StockFmt.price($0, code: code) } ?? "—")
                    researchMetric("净值日期", p.netValueDate.isEmpty ? "—" : p.netValueDate)
                    researchMetric("累计净值", p.accumulatedNetValue.map { StockFmt.price($0, code: code) } ?? "—")
                    researchMetric("基金规模", p.scale.map { StockFmt.marketAmount($0) } ?? "—")
                    researchMetric("成立日期", p.establishedDate.isEmpty ? "—" : p.establishedDate)
                    researchMetric("风险等级", p.riskLevel.isEmpty ? "—" : p.riskLevel)
                    researchMetric("基金公司", p.company.isEmpty ? "—" : p.company)
                    researchMetric("基金经理", p.manager.isEmpty ? "—" : p.manager)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 106), spacing: 8)], spacing: 8) {
                    fundReturnCell("近 1 月", p.monthReturn, rank: p.monthRank)
                    fundReturnCell("近 3 月", p.threeMonthReturn, rank: p.threeMonthRank)
                    fundReturnCell("近 6 月", p.sixMonthReturn, rank: p.sixMonthRank)
                    fundReturnCell("近 1 年", p.yearReturn, rank: p.yearRank)
                }
                HStack(spacing: 8) {
                    Text("申购 \(p.purchaseStatus.isEmpty ? "—" : p.purchaseStatus)")
                    Text("赎回 \(p.redeemStatus.isEmpty ? "—" : p.redeemStatus)")
                    Spacer(minLength: 4)
                    Text(p.type.isEmpty ? "—" : p.type)
                }
                .font(AppFont.detailSmall)
                .foregroundStyle(Tok.labelSecondary)
                if !p.topHoldingsSummary.isEmpty {
                    Text("重仓摘要：\(p.topHoldingsSummary)")
                        .font(AppFont.detailSmall)
                        .foregroundStyle(Tok.labelSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } else {
            researchFailure("基金概况未取到", hint: "天天基金 FundBaseTypeInformation 暂不可用",
                            retry: { Task { await loadFundInfo() } })
        }
    }

    private func fundReturnCell(_ label: String, _ value: Double?, rank: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value.map { String(format: "%+.2f%%", $0) } ?? "—")
                .font(AppFont.numeric(AppFont.bodySmall.weight(.semibold)))
                .foregroundStyle(Sem.pnl(value))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(rank.isEmpty ? label : "\(label) · \(rank)")
                .font(AppFont.detailSmall)
                .foregroundStyle(Tok.labelSecondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(Tok.chip, in: RoundedRectangle(cornerRadius: 6))
    }

    @ViewBuilder
    private var fundHoldingsContent: some View {
        if fundHoldingsLoading && fundHoldings == nil {
            researchSkeleton
        } else if let h = fundHoldings {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(h.deadline.isEmpty ? "报告期 —" : "报告期 \(h.deadline)")
                        .font(AppFont.detailSmall)
                        .foregroundStyle(Tok.labelSecondary)
                    Spacer(minLength: 4)
                    if !h.indexName.isEmpty {
                        Text(h.indexName)
                            .font(AppFont.detailSmall)
                            .foregroundStyle(Tok.labelSecondary)
                            .lineLimit(1)
                    }
                }
                ForEach(h.items) { item in
                    HStack(spacing: 8) {
                        Text(item.name)
                            .font(AppFont.detail)
                            .foregroundStyle(Tok.label)
                            .lineLimit(1)
                        Text(item.code)
                            .font(AppFont.detailSmall.monospacedDigit())
                            .foregroundStyle(Tok.labelSecondary)
                        Spacer(minLength: 6)
                        Text(item.changeText)
                            .font(AppFont.detailSmall)
                            .foregroundStyle(fundChangeColor(item.changeType))
                            .lineLimit(1)
                        Text(String(format: "%.2f%%", item.ratioPct))
                            .font(AppFont.detail.monospacedDigit())
                            .foregroundStyle(Tok.label)
                            .frame(width: 54, alignment: .trailing)
                    }
                    .padding(.vertical, 2)
                }
                Text("前十大重仓股 · 按占净值比例降序 · 数据来源：\(h.source)")
                    .font(AppFont.detailSmall)
                    .foregroundStyle(Tok.labelSecondary)
            }
        } else {
            researchFailure("季报持仓未取到", hint: "天天基金持仓接口 / 东财 fundf10 均暂不可用",
                            retry: { Task { await loadFundInfo() } })
        }
    }

    private func fundChangeColor(_ type: String) -> Color {
        if type == "增持" || type == "新增" { return Sem.up }
        if type == "减持" { return Sem.down }
        return Tok.labelSecondary
    }

    @ViewBuilder
    private var fundEstimateContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            if fundEstimateLoading && fundEstimate == nil {
                researchSkeleton
            } else if let e = fundEstimate {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 106), spacing: 8)], spacing: 8) {
                    researchMetric("最新净值", e.nav.map { StockFmt.price($0, code: code) } ?? "—")
                    researchMetric("净值日期", e.navDate.isEmpty ? "—" : e.navDate)
                    researchMetric("净值涨跌幅", e.navChangePct.map { String(format: "%+.2f%%", $0) } ?? "—",
                                   color: e.navChangePct.map { Sem.pnl($0) })
                    if e.hasEstimate {
                        researchMetric("估算净值", e.estimatedNav.map { StockFmt.price($0, code: code) } ?? "—")
                        researchMetric("估算涨跌幅",
                                       e.estimatedChangePct.map { String(format: "%+.2f%%", $0) } ?? "—",
                                       color: e.estimatedChangePct.map { Sem.pnl($0) })
                        researchMetric("估值时间", e.estimateTime.isEmpty ? "—" : e.estimateTime)
                    }
                }
                if !e.hasEstimate {
                    Text(StockQuotes.isFundCode(code)
                         ? "场内基金以实时成交价为准；当前无盘中估值，仅显示最新披露净值。"
                         : "当前无盘中估值（非交易时段或该基金不提供估值），仅显示最新披露净值。")
                        .font(AppFont.detailSmall)
                        .foregroundStyle(Tok.labelSecondary)
                }
            } else if fundEstimateFailed {
                researchFailure("基金净值未取到", hint: "天天基金 FundMNFInfo 暂不可用",
                                retry: { Task { await loadFundInfo() } })
            }

            Divider()

            Text("场外基金估值查询")
                .font(AppFont.detailSmall.weight(.semibold))
                .foregroundStyle(Tok.label)
            HStack(spacing: 8) {
                TextField("输入 6 位基金代码", text: $fundQueryCode)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 170)
                    .onSubmit { runFundQuery() }
                Button(fundQueryLoading ? "查询中…" : "查询") { runFundQuery() }
                    .btnSecondary()
                    .disabled(fundQueryLoading)
                if let q = fundQueryResult, !q.name.isEmpty {
                    Text(q.name)
                        .font(AppFont.detail)
                        .foregroundStyle(Tok.label)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            if fundQueryLoading {
                Text("查询中…")
                    .font(AppFont.detailSmall)
                    .foregroundStyle(Tok.labelSecondary)
            } else if fundQueryFailed {
                Text("未查到该基金的净值 / 估值，请确认 6 位基金代码")
                    .font(AppFont.detailSmall)
                    .foregroundStyle(Tok.labelSecondary)
            } else if let q = fundQueryResult {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 106), spacing: 8)], spacing: 8) {
                    researchMetric("最新净值", q.nav.map { StockFmt.price($0, code: q.code) } ?? "—")
                    researchMetric("净值日期", q.navDate.isEmpty ? "—" : q.navDate)
                    researchMetric("净值涨跌幅", q.navChangePct.map { String(format: "%+.2f%%", $0) } ?? "—",
                                   color: q.navChangePct.map { Sem.pnl($0) })
                    if q.hasEstimate {
                        researchMetric("估算净值", q.estimatedNav.map { StockFmt.price($0, code: q.code) } ?? "—")
                        researchMetric("估算涨跌幅",
                                       q.estimatedChangePct.map { String(format: "%+.2f%%", $0) } ?? "—",
                                       color: q.estimatedChangePct.map { Sem.pnl($0) })
                        researchMetric("估值时间", q.estimateTime.isEmpty ? "—" : q.estimateTime)
                    }
                }
                if !q.hasEstimate {
                    Text("该基金当前无盘中估值，仅显示最新披露净值（场外基金净值通常 T 日收盘后更新）。")
                        .font(AppFont.detailSmall)
                        .foregroundStyle(Tok.labelSecondary)
                }
            }
        }
    }

    private func runFundQuery() {
        let c = fundQueryCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard c.count == 6, c.allSatisfy({ $0.isASCII && $0.isNumber }) else {
            fundQueryResult = nil
            fundQueryFailed = true
            return
        }
        fundQueryLoading = true
        fundQueryFailed = false
        fundQueryResult = nil
        Task { @MainActor in
            let r = await Task.detached(priority: .utility) {
                FundEstimateSource.fetch(code: c)
            }.value
            fundQueryLoading = false
            if let r {
                fundQueryResult = r
            } else {
                fundQueryFailed = true
            }
        }
    }

    /// 基金资料三块一次取完（后台线程，不阻塞行情轮询）。
    func loadFundInfo() async {
        let target = code
        guard StockQuotes.isFundCode(target) else {
            fundSupported = false
            fundProfileLoading = false
            fundHoldingsLoading = false
            fundEstimateLoading = false
            return
        }
        fundSupported = true
        fundProfileLoading = true
        fundProfileFailed = false
        fundHoldingsLoading = true
        fundHoldingsFailed = false
        fundEstimateLoading = true
        fundEstimateFailed = false
        let result = await Task.detached(priority: .userInitiated) {
            (FundProfileSource.fetch(code: target),
             FundHoldingsSource.fetch(code: target),
             FundEstimateSource.fetch(code: target))
        }.value
        guard !Task.isCancelled, target == code else { return }
        fundProfile = result.0
        fundProfileLoading = false
        fundProfileFailed = result.0 == nil
        fundHoldings = result.1
        fundHoldingsLoading = false
        fundHoldingsFailed = result.1 == nil
        fundEstimate = result.2
        fundEstimateLoading = false
        fundEstimateFailed = result.2 == nil
    }
}

// MARK: - 轻量图表（Canvas，无第三方依赖）

/// 分时主力 / 散户累计净流入双线。
private struct IntradayFlowChart: View {
    let points: [StockFundFlowIntradayPoint]
    var showPrice: Bool = false

    var body: some View {
        Canvas { context, size in
            guard points.count > 1, size.width > 0, size.height > 0 else { return }
            let all = points.map(\.mainNetIn) + points.map(\.retailNetIn) + [0]
            let lo = all.min() ?? 0
            let hi = all.max() ?? 1
            let span = max(hi - lo, 1e-9)
            func y(_ v: Double) -> CGFloat {
                size.height * (1 - CGFloat((v - lo) / span))
            }
            let prices = points.compactMap(\.price)
            let priceLo = prices.min() ?? 0
            let priceHi = prices.max() ?? 1
            let priceSpan = max(priceHi - priceLo, 1e-9)
            func py(_ v: Double) -> CGFloat {
                size.height * (1 - CGFloat((v - priceLo) / priceSpan))
            }
            var zero = Path()
            let zy = y(0)
            zero.move(to: CGPoint(x: 0, y: zy))
            zero.addLine(to: CGPoint(x: size.width, y: zy))
            context.stroke(zero, with: .color(Tok.hairline), lineWidth: 0.5)

            var mainPath = Path()
            var retailPath = Path()
            for (i, p) in points.enumerated() {
                let x = size.width * CGFloat(i) / CGFloat(points.count - 1)
                let mp = CGPoint(x: x, y: y(p.mainNetIn))
                let rp = CGPoint(x: x, y: y(p.retailNetIn))
                if i == 0 {
                    mainPath.move(to: mp)
                    retailPath.move(to: rp)
                } else {
                    mainPath.addLine(to: mp)
                    retailPath.addLine(to: rp)
                }
            }
            let mainColor = (points.last?.mainNetIn ?? 0) >= 0 ? Sem.up : Sem.down
            context.stroke(mainPath, with: .color(mainColor), lineWidth: 1.4)
            context.stroke(retailPath, with: .color(Tok.labelSecondary),
                           style: StrokeStyle(lineWidth: 1.1, dash: [3, 3]))
            if showPrice && prices.count > 1 {
                var pricePath = Path()
                var started = false
                for (i, p) in points.enumerated() {
                    guard let price = p.price else { started = false; continue }
                    let x = size.width * CGFloat(i) / CGFloat(points.count - 1)
                    let point = CGPoint(x: x, y: py(price))
                    if !started {
                        pricePath.move(to: point)
                        started = true
                    } else {
                        pricePath.addLine(to: point)
                    }
                }
                context.stroke(pricePath, with: .color(Sem.info), lineWidth: 1.1)
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 3)
    }
}

/// 带正负方向的柱状图（主力净流入 / 融资净买入 / 单季财务指标通用）。
/// 财务趋势单季度柱状图：带 Y 轴刻度 / 网格线、每根柱子上方数值、按槽位对齐的 X 轴标签。
/// 柱子使用图形档实色（`Sem.upGraph / downGraph`），比浅色 tint 在浅/深底上都更清楚。
private struct FinancialBarChart: View {
    let points: [(label: String, value: Double)]
    let valueText: (Double) -> String
    let axisText: (Double) -> String

    private static let axisWidth: CGFloat = 46
    private static let plotGap: CGFloat = 6
    private static let chartHeight: CGFloat = 96

    var body: some View {
        let values = points.map(\.value)
        let rawMax = max(values.max() ?? 0, 0)
        let rawMin = min(values.min() ?? 0, 0)
        let topBound = Self.niceBound(rawMax)
        let bottom = -Self.niceBound(-rawMin)
        let top = topBound == bottom ? bottom + 1 : topBound
        let span = max(top - bottom, 1e-9)
        let hasPos = rawMax > 0
        let hasNeg = rawMin < 0
        let ticks = Self.axisTicks(top: top, bottom: bottom)

        VStack(alignment: .leading, spacing: 3) {
            GeometryReader { geo in
                let totalH = Self.chartHeight
                let axisW = Self.axisWidth
                let topReserve: CGFloat = hasPos ? 16 : 6
                let bottomReserve: CGFloat = max(hasNeg ? 16 : 0, 8)
                let plotX = axisW + Self.plotGap
                let plotW = max(geo.size.width - plotX, 1)
                let plotH = max(totalH - topReserve - bottomReserve, 1)
                let plotRect = CGRect(x: plotX, y: topReserve, width: plotW, height: plotH)
                let slot = plotW / CGFloat(max(points.count, 1))
                let yFor: (Double) -> CGFloat = { v in
                    plotRect.maxY - CGFloat((v - bottom) / span) * plotRect.height
                }
                let yZero = yFor(0)

                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Tok.sunken)
                        .frame(width: plotRect.width, height: plotRect.height)
                        .position(x: plotRect.midX, y: plotRect.midY)

                    Canvas { context, _ in
                        // 横向刻度线
                        for t in ticks {
                            let y = min(max(yFor(t), plotRect.minY), plotRect.maxY)
                            var line = Path()
                            line.move(to: CGPoint(x: plotRect.minX, y: y))
                            line.addLine(to: CGPoint(x: plotRect.maxX, y: y))
                            let isZero = abs(t) < 0.0001
                            context.stroke(line,
                                           with: .color(isZero ? Tok.stroke : Tok.hairline),
                                           lineWidth: isZero ? 0.7 : 0.5)
                        }
                        // 柱子
                        let barW = min(28, max(10, slot * 0.32))
                        for (i, p) in points.enumerated() {
                            let yV = yFor(p.value)
                            let topY = min(yV, yZero)
                            let h = abs(yV - yZero)
                            guard h >= 0.5 else { continue }
                            let cx = plotRect.minX + slot * (CGFloat(i) + 0.5)
                            let rect = CGRect(x: cx - barW / 2, y: topY, width: barW, height: h)
                            let color: Color = p.value > 0 ? Sem.upGraph
                                : (p.value < 0 ? Sem.downGraph : Tok.stroke)
                            context.fill(Path(roundedRect: rect, cornerRadius: 3, style: .continuous),
                                         with: .color(color))
                        }
                    }
                    .frame(width: geo.size.width, height: totalH)

                    // Y 轴刻度
                    ForEach(Array(ticks.enumerated()), id: \.offset) { _, t in
                        Text(axisText(t))
                            .font(AppFont.micro.monospacedDigit())
                            .foregroundStyle(Tok.labelSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(width: axisW, alignment: .trailing)
                            .position(x: axisW / 2, y: min(max(yFor(t), 8), totalH - 8))
                    }

                    // 每根柱子上方数值
                    ForEach(Array(points.enumerated()), id: \.offset) { idx, p in
                        let yV = yFor(p.value)
                        let rawY = p.value >= 0 ? min(yV, yZero) - 9 : max(yV, yZero) + 9
                        Text(valueText(p.value))
                            .font(AppFont.micro.monospacedDigit()
                                .weight(idx == points.count - 1 ? .semibold : .regular))
                            .foregroundStyle(Tok.label)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(width: max(slot - 4, 24))
                            .position(x: plotRect.minX + slot * (CGFloat(idx) + 0.5),
                                      y: min(max(rawY, 8), totalH - 8))
                    }
                }
                .frame(width: geo.size.width, height: totalH, alignment: .topLeading)
            }
            .frame(height: Self.chartHeight)

            // X 轴：每个报告期一个标签，与上方柱槽严格对齐
            HStack(spacing: 0) {
                Color.clear.frame(width: Self.axisWidth + Self.plotGap)
                ForEach(Array(points.enumerated()), id: \.offset) { _, p in
                    Text(p.label)
                        .font(AppFont.micro.monospacedDigit())
                        .foregroundStyle(Tok.labelSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            }
        }
    }

    /// 把最大值向上取到 1 / 2 / 2.5 / 5 / 10 × 10^n，保证刻度是整数好读的。
    private static func niceBound(_ v: Double) -> Double {
        guard v > 0, v.isFinite else { return 0 }
        let exp = floor(log10(v))
        let base = pow(10, exp)
        let frac = v / base
        let nice: Double
        if frac <= 1 { nice = 1 }
        else if frac <= 2 { nice = 2 }
        else if frac <= 2.5 { nice = 2.5 }
        else if frac <= 5 { nice = 5 }
        else { nice = 10 }
        return nice * base
    }

    private static func axisTicks(top: Double, bottom: Double) -> [Double] {
        if bottom >= 0 { return top > 0 ? [top, top / 2, 0] : [0] }
        if top <= 0 { return [0, bottom / 2, bottom] }
        return [top, 0, bottom]
    }
}

/// 单一序列折线（收盘价 / 融资余额 / 财务指标走势通用）。`values` 里的 nil 断开。
private struct TrendLineCanvas: View {
    let values: [Double?]
    let color: Color

    init(values: [Double?], color: Color) {
        self.values = values
        self.color = color
    }

    init(values: [Double], color: Color) {
        self.values = values.map { Optional($0) }
        self.color = color
    }

    var body: some View {
        Canvas { context, size in
            let valid = values.compactMap { $0 }
            guard valid.count > 1, size.width > 0, size.height > 0 else { return }
            let lo = valid.min() ?? 0
            let hi = valid.max() ?? 1
            let span = max(hi - lo, 1e-9)
            var path = Path()
            var started = false
            for (i, v) in values.enumerated() {
                guard let v else { started = false; continue }
                let x = size.width * CGFloat(i) / CGFloat(max(values.count - 1, 1))
                let y = size.height * (1 - CGFloat((v - lo) / span))
                if !started {
                    path.move(to: CGPoint(x: x, y: y))
                    started = true
                } else {
                    path.addLine(to: CGPoint(x: x, y: y))
                }
            }
            context.stroke(path, with: .color(color), lineWidth: 1.5)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 4)
    }
}

// MARK: - 资金双环（主力 / 散户 流入流出占比）

private struct FlowDonut: View {
    let title: String
    let inflow: Double?
    let outflow: Double?
    let net: Double?
    let accent: Color

    var body: some View {
        let inV = max(inflow ?? 0, 0)
        let outV = max(outflow ?? 0, 0)
        let total = max(inV + outV, 1)
        let ratio = CGFloat(inV / total)
        VStack(spacing: 5) {
            ZStack {
                Circle().stroke(Tok.chip, lineWidth: 8)
                Circle()
                    .trim(from: 0, to: ratio)
                    .stroke(Sem.up, style: StrokeStyle(lineWidth: 8, lineCap: .butt))
                    .rotationEffect(.degrees(-90))
                Circle()
                    .trim(from: ratio, to: 1)
                    .stroke(Sem.down, style: StrokeStyle(lineWidth: 8, lineCap: .butt))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 1) {
                    Text(title)
                        .font(AppFont.micro.weight(.semibold))
                        .foregroundStyle(accent)
                    Text(StockFmt.signedFlow(net))
                        .font(AppFont.micro.weight(.bold))
                        .foregroundStyle(Sem.pnl(net))
                        .lineLimit(1)
                }
            }
            .frame(width: 76, height: 76)
            HStack(spacing: 6) {
                Text("流入 \(StockFmt.compact(inflow))")
                    .font(AppFont.micro)
                    .foregroundStyle(Sem.up)
                Text("流出 \(StockFmt.compact(outflow))")
                    .font(AppFont.micro)
                    .foregroundStyle(Sem.down)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - 柱线组合图（主力净流入 + 股价 / 融资净买入 + 融资余额）

private struct ComboBarsLineCanvas: View {
    let bars: [Double]
    let line: [Double?]
    let lineColor: Color

    var body: some View {
        Canvas { context, size in
            guard !bars.isEmpty, size.width > 0, size.height > 0 else { return }
            let maxAbs = max(bars.map { abs($0) }.max() ?? 1, 1)
            let hasNegative = bars.contains { $0 < 0 }
            let mid: CGFloat = hasNegative ? size.height / 2 : size.height - 0.5
            let half: CGFloat = hasNegative ? size.height / 2 : size.height - 2
            let slot = size.width / CGFloat(bars.count)
            let barW = max(2, min(9, slot * 0.56))
            for (i, v) in bars.enumerated() {
                let h = max(1, CGFloat(abs(v) / maxAbs) * (half - 1))
                let x = slot * CGFloat(i) + (slot - barW) / 2
                let rect = v >= 0
                    ? CGRect(x: x, y: mid - h, width: barW, height: h)
                    : CGRect(x: x, y: mid, width: barW, height: h)
                let color = v >= 0 ? Tok.tint(Sem.up, .strong) : Tok.tint(Sem.down, .strong)
                context.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(color))
            }
            var zero = Path()
            zero.move(to: CGPoint(x: 0, y: mid))
            zero.addLine(to: CGPoint(x: size.width, y: mid))
            context.stroke(zero, with: .color(Tok.hairline), lineWidth: 0.5)
            let vals = line.compactMap { $0 }
            guard vals.count > 1 else { return }
            let lo = vals.min() ?? 0
            let hi = vals.max() ?? 1
            let span = max(hi - lo, 1e-9)
            var path = Path()
            var started = false
            for (i, v) in line.enumerated() {
                guard let v else { started = false; continue }
                let x = size.width * CGFloat(i) / CGFloat(max(line.count - 1, 1))
                let y = size.height * (1 - CGFloat((v - lo) / span))
                let p = CGPoint(x: x, y: y)
                if !started {
                    path.move(to: p)
                    started = true
                } else {
                    path.addLine(to: p)
                }
            }
            context.stroke(path, with: .color(lineColor), lineWidth: 1.4)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 4)
    }
}
