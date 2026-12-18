import SwiftUI
import SelectedCore

// MARK: - P1 看板 · 大盘 Hero

extension DashboardView {

    var marketHero: some View {
        let liveFetchedToday = store.liveIndexFetchedAt.map {
            ChinaTime.day($0) == store.today
        } ?? false
        let live = (store.isDashboardToday && liveFetchedToday) ? store.liveIndex : nil
        let lv = store.realtimeLightLevel
        let lightText = lv.map(realtimeLightText) ?? ""
        let lightColor = Sem.light(lv)
        let trendDisplay = store.live3dTrend ?? "—"
        let statusDetail: String
        if !store.isDashboardToday {
            if store.historicalIndexQuotesFetching {
                statusDetail = "历史日 · 四指数获取中…"
            } else if let asOf = store.historicalIndexQuotesAsOf {
                statusDetail = asOf == store.viewDate
                    ? "历史日 · 指数为该日收盘"
                    : "历史日 · 指数为 \(asOf) 收盘"
            } else {
                statusDetail = "历史日 · 指数快照缺失"
            }
        } else if store.liveIndexFetching {
            statusDetail = "实时行情获取中…"
        } else {
            statusDetail = "盘中实时"
        }

        return Card(prominence: .hero) {
            VStack(alignment: .leading, spacing: 14) {
                // 四指数等宽横排：每个指数是**卡内嵌块**（半径 12 = 22 − 10 内边距，同心），
                // 不再用竖分隔线 —— 白卡上画竖线会把卡面切成四块碎面。
                HStack(alignment: .top, spacing: 10) {
                    let indices = DashboardPrefs.shared.displayed
                    ForEach(indices, id: \.symbol) { item in
                        indexTile(item)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Tok.sunken, in: RoundedRectangle(cornerRadius: Radius.tile, style: .continuous))
                    }
                }
                Divider()
                heroEnvStrip(lightText: lightText, lightColor: lightColor,
                             trendDisplay: trendDisplay,
                             statusDetail: statusDetail)
            }
            .environment(\.colorScheme, colorScheme)
        }
    }

    /// 单格指数。今天用实时批量行情；历史日不拿实时价冒充历史。
    private func indexTile(_ item: MarketIndex) -> some View {
        let q = indexQuote(item.symbol)
        let isHistorical = !store.isDashboardToday
        return VStack(alignment: .leading, spacing: 3) {
            Text(item.name)
                .font(.caption)
                .foregroundStyle(Tok.labelSecondary)
                .lineLimit(1)
            if let q {
                Text(StockFmt.price(q.currentPrice, code: q.code))
                    .font(AppFont.displayNumeric(30, weight: .bold))
                    .foregroundStyle(Tok.label)
                    .contentTransition(.numericText(value: q.currentPrice))
                    .motionAware(Mot.value, value: q.currentPrice)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    PnlText(value: q.changePercent)
                        .font(.callout.bold())
                    Text(StockFmt.signedPrice(q.change, code: q.code))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Sem.pnl(q.change))
                }
                let high = q.highPrice > 0 ? StockFmt.price(q.highPrice, code: q.code) : "—"
                Text(isHistorical
                     ? "收盘 \(store.historicalIndexQuotesAsOf ?? store.viewDate) · 高 \(high)"
                     : "成交 \(StockFmt.turnover(q.turnover)) · 高 \(high)")
                    .font(.caption2)
                    .foregroundStyle(Tok.labelSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            } else if (store.isDashboardToday && store.liveIndexFetching)
                        || (isHistorical && store.historicalIndexQuotesFetching) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Tok.skeleton)
                    .frame(width: 112, height: 30)
                Text(isHistorical ? "历史指数获取中…" : "实时获取中…")
                    .font(.caption2)
                    .foregroundStyle(Tok.labelSecondary)
            } else {
                Text("—")
                    .font(AppFont.display(26, weight: .bold))
                    .foregroundStyle(Tok.labelSecondary)
                Text(isHistorical ? "该日无指数快照" : "暂无实时指数")
                    .font(.caption2)
                    .foregroundStyle(Tok.labelSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 当前格子的指数：今天用实时（行情时间戳必须是今天），历史日用该日收盘回填。
    private func indexQuote(_ symbol: String) -> StockQuote? {
        if store.isDashboardToday {
            guard let at = store.liveIndexFetchedAt,
                  ChinaTime.day(at) == store.today else { return nil }
            return store.liveIndexQuotes[symbol]
        }
        guard store.historicalIndexQuotesDate == store.viewDate else { return nil }
        return store.historicalIndexQuotes[symbol]
    }

    /// Hero 底部环境条：灯级 + 3日趋势 + 状态。
    private func heroEnvStrip(lightText: String, lightColor: Color,
                              trendDisplay: String,
                              statusDetail: String) -> some View {
        let lead = HStack(spacing: 7) {
            if !lightText.isEmpty {
                Circle().fill(lightColor).frame(width: 8, height: 8)
                Text(lightText).font(.callout.bold()).foregroundStyle(lightColor)
            } else {
                Text("暂无实时灯").font(.callout.bold()).foregroundStyle(Tok.labelSecondary)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        let trend = HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("3日趋势（上证）").foregroundStyle(Tok.labelSecondary)
            if trendDisplay == "—" {
                Text("—").foregroundStyle(Tok.labelSecondary)
            } else {
                Text(trendDisplay)
                    .foregroundStyle(Tok.label)
                    .lineLimit(1)
            }
        }
        .font(.callout)
        .fixedSize(horizontal: true, vertical: false)
        let status = VStack(alignment: .trailing, spacing: 3) {
            Text(store.isDashboardToday
                 ? Self.beijingTodayLabel(Date())
                 : "查看日 \(store.viewDate)")
                .font(.caption).foregroundStyle(Tok.labelSecondary)
            Text(statusDetail)
                .font(.caption2).foregroundStyle(Tok.labelSecondary)
                .multilineTextAlignment(.trailing)
        }
        .fixedSize()

        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 18) {
                lead
                trend
                Spacer(minLength: 12)
                status
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 18) {
                    lead
                    Spacer(minLength: 0)
                    status
                }
                trend
            }
        }
        .environment(\.colorScheme, colorScheme)
    }

    /// 盘中实时灯的展示文案（与引擎正式灯区分，明确标注"实时"）
    private func realtimeLightText(_ level: MarketLightLevel) -> String {
        switch level {
        case .red: return "红灯 · 盘中连跌≥2日"
        case .yellow: return "黄灯 · 盘中偏弱或平盘"
        case .green: return "绿灯 · 盘中上涨"
        }
    }
}
