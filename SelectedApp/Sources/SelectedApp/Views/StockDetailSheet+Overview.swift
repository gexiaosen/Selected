import SwiftUI
import SelectedCore

// MARK: - 详情页：概览（对齐爱盯盘 overview：业绩脉搏 / 主营构成 / 行业对比 / 财务指标 / 分红 / 股东户数 / 股东 / 高管 / 概念分组 / 公告）

extension StockDetailSheet {

    private static let overviewShareholderColumns: [DataTableColumn] = [
        DataTableColumn("rank", "#", width: 24, alignment: .trailing, isNumeric: true),
        DataTableColumn("name", "股东名称"),
        DataTableColumn("shares", "持股数", width: 76, alignment: .trailing, isNumeric: true),
        DataTableColumn("ratio", "占比", width: 62, alignment: .trailing, isNumeric: true),
        DataTableColumn("change", "较上期", width: 68, alignment: .trailing, isNumeric: true),
    ]

    private static let overviewCountColumns: [DataTableColumn] = [
        DataTableColumn("date", "报告期", width: 92, alignment: .leading),
        DataTableColumn("count", "股东户数", alignment: .trailing, isNumeric: true),
        DataTableColumn("change", "较上期", width: 74, alignment: .trailing, isNumeric: true),
        DataTableColumn("avg", "户均市值", width: 85, alignment: .trailing, isNumeric: true),
    ]

    @ViewBuilder
    var overviewTab: some View {
        if overviewLoading && overview == nil {
            Card("公司概览", subtitle: "加载中") { researchSkeleton }
            Card("财务指标", subtitle: "加载中") { researchSkeleton }
        } else if overviewFailed && overview == nil {
            Card("公司概览", subtitle: "腾讯 jiankuang / gudong / finance 接口") {
                researchFailure("概览数据未取到", hint: "腾讯公司资料接口暂不可用或返回异常") {
                    Task { await loadOverview(force: true) }
                }
            }
        } else if let o = overview {
            overviewHeroCard(o)
            financialTrendCard
            if !o.mainBusiness.isEmpty { overviewMainBusinessCard(o) }
            if let cmp = o.industryCompare { overviewIndustryCompareCard(cmp) }
            overviewFinancialCard(o)
            if !o.dividends.isEmpty { overviewDividendCard(o) }
            if !o.shareholderCounts.isEmpty { overviewShareholderCountCard(o) }
            if !o.shareholderGroups.isEmpty { overviewShareholderGroupCard(o) }
            if !o.executives.isEmpty { overviewExecutiveCard(o) }
            if !o.conceptGroups.isEmpty { overviewConceptGroupCard(o) }
            metricsGrid
            fundamentalCard
            announcementsCard
        } else {
            Text("该股暂时没有可用的公司资料")
                .font(AppFont.detail)
                .foregroundStyle(Tok.labelSecondary)
        }
    }

    // MARK: - 公司概览 hero

    @ViewBuilder
    private func overviewHeroCard(_ o: StockOverview) -> some View {
        Card("公司概览", subtitle: overviewHeroSubtitle(o)) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    if !o.industryChain.isEmpty {
                        overviewTag(o.industryChain.joined(separator: " / "), color: Sem.brand)
                    }
                    if !o.headquarters.isEmpty {
                        overviewTag(o.headquarters, color: Sem.info)
                    }
                    if !o.totalMarketCapText.isEmpty {
                        overviewTag("总市值 " + o.totalMarketCapText, color: Sem.warn)
                    }
                    Spacer(minLength: 0)
                }
                if !o.businessText.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("主营业务")
                            .font(AppFont.micro)
                            .foregroundStyle(Tok.labelSecondary)
                        Text(o.businessText)
                            .font(AppFont.detail)
                            .foregroundStyle(Tok.label)
                            .lineLimit(overviewExpanded ? nil : 4)
                            .fixedSize(horizontal: false, vertical: true)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { businessVisibleHeight = $0 }
                            .background {
                                // 同宽隐藏副本量完整高度：只有完整高度 > 折叠 4 行高度才需要「展开全文」，
                                // 不再按字数猜（恒瑞这段 4 行就放得下，之前误显示按钮且点了没变化）。
                                Text(o.businessText)
                                    .font(AppFont.detail)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .hidden()
                                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { businessFullHeight = $0 }
                            }
                        if overviewExpanded || businessFullHeight > businessVisibleHeight + 0.5 {
                            Button(overviewExpanded ? "收起" : "展开全文") {
                                overviewExpanded.toggle()
                            }
                            .buttonStyle(.plain)
                            .font(AppFont.detailSmall.weight(.medium))
                            .foregroundStyle(Sem.brand)
                        }
                    }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), spacing: 8)], spacing: 8) {
                    ForEach(o.metrics) { m in overviewMetricCell(m) }
                }
                if !o.shareStructure.isEmpty {
                    Divider().overlay(Tok.hairline)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 8)], alignment: .leading, spacing: 8) {
                        ForEach(o.shareStructure) { m in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(m.label)
                                    .font(AppFont.micro)
                                    .foregroundStyle(Tok.labelSecondary)
                                    .lineLimit(1)
                                Text(m.value)
                                    .font(AppFont.detailSmall.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(Tok.label)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                                if !m.sub.isEmpty {
                                    Text(m.sub)
                                        .font(AppFont.micro)
                                        .foregroundStyle(Tok.labelSecondary)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
        }
    }

    private func overviewHeroSubtitle(_ o: StockOverview) -> String {
        let report = o.reportDate.isEmpty ? "最新披露" : "最新报告期 \(o.reportDate)"
        let company = (o.name.isEmpty || o.name == stockName) ? "" : o.name + " · "
        return "\(company)\(report) · 概念 \(o.concepts.count) 个"
    }

    private func overviewTag(_ text: String, color: Color) -> some View {
        Text(text)
            .font(AppFont.micro.weight(.medium))
            .foregroundStyle(color)
            .lineLimit(1)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(Tok.tint(color, .chip), in: RoundedRectangle(cornerRadius: 5))
    }

    @ViewBuilder
    private func overviewMetricCell(_ m: StockOverviewMetric) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(m.label)
                .font(AppFont.micro)
                .foregroundStyle(Tok.labelSecondary)
                .lineLimit(1)
            Text(m.value)
                .font(AppFont.displayNumeric(15, weight: .semibold))
                .foregroundStyle(Tok.label)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .help(m.label + "：" + m.value)
            if !m.sub.isEmpty {
                Text(m.sub)
                    .font(AppFont.micro)
                    .foregroundStyle(overviewSubColor(m.subPositive))
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(Tok.sunken, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Tok.hairline, lineWidth: 0.6))
    }

    private func overviewSubColor(_ positive: Bool?) -> Color {
        guard let positive else { return Tok.labelSecondary }
        return positive ? Sem.up : Sem.down
    }

    // MARK: - 主营构成

    @ViewBuilder
    private func overviewMainBusinessCard(_ o: StockOverview) -> some View {
        let idx = min(max(overviewMainPeriodIndex, 0), max(0, o.mainBusiness.count - 1))
        let period = o.mainBusiness[idx]
        let group = period.groups.first { $0.kind == overviewMainGroupKind } ?? period.groups.first
        Card("主营构成", subtitle: "\(period.date) · 按营收占比降序") {
            VStack(alignment: .leading, spacing: 9) {
                if o.mainBusiness.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(Array(o.mainBusiness.enumerated()), id: \.offset) { i, p in
                                Button {
                                    overviewMainPeriodIndex = i
                                    if !p.groups.contains(where: { $0.kind == overviewMainGroupKind }),
                                       let first = p.groups.first {
                                        overviewMainGroupKind = first.kind
                                    }
                                } label: {
                                    Text(p.date)
                                        .font(AppFont.detailSmall.weight(.medium))
                                        .padding(.horizontal, 9).padding(.vertical, 4)
                                        .background(i == idx ? AnyShapeStyle(Sem.brand) : AnyShapeStyle(Tok.chip),
                                                    in: RoundedRectangle(cornerRadius: 6))
                                        .foregroundStyle(i == idx ? Tok.onAccent : .secondary)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                if period.groups.count > 1, let g = group {
                    HStack(spacing: 4) {
                        ForEach(period.groups) { item in
                            Button {
                                overviewMainGroupKind = item.kind
                            } label: {
                                Text(item.title)
                                    .font(AppFont.detailSmall.weight(.medium))
                                    .padding(.horizontal, 9).padding(.vertical, 4)
                                    .background(item.kind == g.kind ? AnyShapeStyle(Tok.tint(Sem.brand, .strong))
                                                : AnyShapeStyle(Tok.chip),
                                                in: RoundedRectangle(cornerRadius: 6))
                                    .foregroundStyle(item.kind == g.kind ? Tok.onAccent : .secondary)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer()
                    }
                }
                if let g = group {
                    VStack(spacing: 6) {
                        ForEach(g.items) { item in overviewMainBusinessRow(item, maxPercent: g.items.first?.percent ?? 100) }
                    }
                } else {
                    Text("暂无主营构成数据")
                        .font(AppFont.detailSmall)
                        .foregroundStyle(Tok.labelSecondary)
                }
            }
        }
    }

    @ViewBuilder
    private func overviewMainBusinessRow(_ item: StockMainBusinessItem, maxPercent: Double) -> some View {
        let ratio = maxPercent > 0 ? min(1, max(0, item.percent / maxPercent)) : 0
        HStack(spacing: 8) {
            Text(item.name)
                .font(AppFont.detailSmall)
                .foregroundStyle(Tok.label)
                .lineLimit(1)
                .frame(width: 104, alignment: .leading)
                .help(item.name)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4).fill(Tok.chip)
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Tok.tint(Sem.brand, .strong))
                        .frame(width: max(4, geo.size.width * ratio))
                }
            }
            .frame(height: 12)
            Text(item.incomeText)
                .font(AppFont.detailSmall.monospacedDigit())
                .foregroundStyle(Tok.labelSecondary)
                .frame(width: 84, alignment: .trailing)
                .lineLimit(1)
            Text(String(format: "%.2f%%", item.percent))
                .font(AppFont.detailSmall.monospacedDigit().weight(.medium))
                .foregroundStyle(Tok.label)
                .frame(width: 54, alignment: .trailing)
        }
    }

    // MARK: - 行业对比

    @ViewBuilder
    private func overviewIndustryCompareCard(_ cmp: StockIndustryCompare) -> some View {
        Card("公司与行业平均", subtitle: "\(cmp.industryName) · \(cmp.reportDate)") {
            VStack(alignment: .leading, spacing: 8) {
                Text("横条为公司在「行业最低 — 最高」区间中的位置，灰色短条为行业均值。")
                    .font(AppFont.detailSmall)
                    .foregroundStyle(Tok.labelSecondary)
                ForEach(cmp.metrics) { m in overviewIndustryRow(m) }
            }
        }
    }

    @ViewBuilder
    private func overviewIndustryRow(_ m: StockIndustryMetric) -> some View {
        let vals = [m.companyValue, m.averageValue, m.maxValue, m.minValue].compactMap { $0 }
        let lo = vals.min() ?? 0
        let hi = vals.max() ?? 1
        let span = max(hi - lo, 0.0001)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(m.label)
                    .font(AppFont.detailSmall.weight(.medium))
                    .foregroundStyle(Tok.label)
                    .frame(width: 86, alignment: .leading)
                Text(m.companyText)
                    .font(AppFont.detailSmall.monospacedDigit().weight(.semibold))
                    .foregroundStyle(Sem.brand)
                Text("均值 " + m.averageText)
                    .font(AppFont.micro.monospacedDigit())
                    .foregroundStyle(Tok.labelSecondary)
                Spacer(minLength: 0)
            }
            GeometryReader { geo in
                let w = max(1, geo.size.width)
                ZStack(alignment: .topLeading) {
                    Capsule()
                        .fill(Tok.chip)
                        .frame(width: w, height: 6)
                        .offset(y: 6)
                    if let mn = m.minValue, let mx = m.maxValue {
                        let x1 = CGFloat((mn - lo) / span) * w
                        let x2 = CGFloat((mx - lo) / span) * w
                        Capsule()
                            .fill(Tok.tint(Sem.brand, .strong))
                            .frame(width: max(4, x2 - x1), height: 6)
                            .offset(x: x1, y: 6)
                    }
                    if let avg = m.averageValue {
                        let x = CGFloat((avg - lo) / span) * w
                        Rectangle()
                            .fill(Tok.labelSecondary)
                            .frame(width: 2, height: 15)
                            .offset(x: min(max(0, x - 1), max(0, w - 2)), y: 1.5)
                    }
                    if let c = m.companyValue {
                        let x = CGFloat((c - lo) / span) * w
                        Circle()
                            .fill(Sem.brand)
                            .frame(width: 10, height: 10)
                            .overlay(Circle().stroke(Tok.cardFill, lineWidth: 1.5))
                            .offset(x: min(max(0, x - 5), max(0, w - 10)), y: 4)
                    }
                }
            }
            .frame(height: 18)
            HStack {
                Text("最低 " + m.minText)
                Spacer()
                Text("最高 " + m.maxText)
            }
            .font(AppFont.micro.monospacedDigit())
            .foregroundStyle(Tok.labelSecondary)
        }
        .padding(.vertical, 2)
    }

    // MARK: - 财务指标

    @ViewBuilder
    private func overviewFinancialCard(_ o: StockOverview) -> some View {
        Card("财务指标", subtitle: "最新报告期 \(o.financials.reportDate.isEmpty ? o.reportDate : o.financials.reportDate)") {
            VStack(alignment: .leading, spacing: 10) {
                Text("盈利能力")
                    .font(AppFont.detailSmall.weight(.semibold))
                    .foregroundStyle(Tok.labelSecondary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 116), spacing: 8)], spacing: 8) {
                    ForEach(o.financials.profitability) { item in
                        researchMetric(item.label, item.value)
                    }
                }
                Text("偿债 / 运营")
                    .font(AppFont.detailSmall.weight(.semibold))
                    .foregroundStyle(Tok.labelSecondary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 116), spacing: 8)], spacing: 8) {
                    ForEach(o.financials.operations) { item in
                        researchMetric(item.label, item.value)
                    }
                }
                CaliberTip(text: "来自腾讯 finance/main（ylnl / cwfx / yynl）与 jiankuang 财务摘要；"
                           + "ROE / ROA / 净利率 / 周转率取 single 口径最新报告期，流动/速动/产权比率取最新报告期期末值。"
                           + "", title: "财务指标口径")
            }
        }
    }

    // MARK: - 分红送配

    @ViewBuilder
    private func overviewDividendCard(_ o: StockOverview) -> some View {
        Card("分红送配", subtitle: "最近 \(o.dividends.count) 次") {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(o.dividends.enumerated()), id: \.offset) { idx, d in
                    HStack(alignment: .top, spacing: 8) {
                        Text(d.date)
                            .font(AppFont.detailSmall.monospacedDigit())
                            .foregroundStyle(Tok.labelSecondary)
                            .frame(width: 76, alignment: .leading)
                        Text(d.content)
                            .font(AppFont.detail)
                            .foregroundStyle(Tok.label)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        if !d.nd.isEmpty {
                            Text(d.nd + " 年度")
                                .font(AppFont.micro)
                                .foregroundStyle(Tok.labelSecondary)
                        }
                    }
                    .padding(.vertical, 6)
                    if idx < o.dividends.count - 1 {
                        Rectangle().fill(Tok.hairline).frame(height: 0.5)
                    }
                }
            }
        }
    }

    // MARK: - 股东户数

    private func shareholderChangeText(_ pct: Double) -> String {
        if pct > 0 { return String(format: "增加 %.2f%%", pct) }
        if pct < 0 { return String(format: "减少 %.2f%%", abs(pct)) }
        return "持平"
    }

    @ViewBuilder
    private func overviewShareholderCountCard(_ o: StockOverview) -> some View {
        let rows = o.shareholderCounts
        let latest = rows.last
        Card("股东户数", subtitle: "户数越少通常筹码越集中 · 最近 \(rows.count) 期") {
            VStack(alignment: .leading, spacing: 9) {
                if let latest {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("最新")
                                .font(AppFont.micro)
                                .foregroundStyle(Tok.labelSecondary)
                            Text(latest.countText)
                                .font(AppFont.displayNumeric(17, weight: .semibold))
                                .foregroundStyle(Tok.label)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("较上期")
                                .font(AppFont.micro)
                                .foregroundStyle(Tok.labelSecondary)
                            Text(latest.changePct.map(shareholderChangeText) ?? "—")
                                .font(AppFont.detailSmall.monospacedDigit().weight(.medium))
                                .foregroundStyle(Sem.pnl(latest.changePct))
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("户均市值")
                                .font(AppFont.micro)
                                .foregroundStyle(Tok.labelSecondary)
                            Text(latest.avgMarketCapText)
                                .font(AppFont.detailSmall.monospacedDigit().weight(.medium))
                                .foregroundStyle(Tok.label)
                        }
                        Spacer()
                    }
                }
                if rows.count >= 2 {
                    ShareholderCountChart(rows: rows)
                        .frame(height: 78)
                    HStack {
                        ForEach(rows) { r in
                            Text(shortDate(r.date))
                                .font(AppFont.micro.monospacedDigit())
                                .foregroundStyle(Tok.labelSecondary)
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
                let newest = Array(rows.reversed())
                SharedDataTable(columns: Self.overviewCountColumns, rows: newest) { row, col in
                    switch col.id {
                    case "date": Text(row.date).monospacedDigit()
                    case "count": Text(row.countText).monospacedDigit()
                    case "change":
                        if let c = row.changePct {
                            Text(String(format: "%+.2f%%", c))
                                .foregroundStyle(Sem.pnl(c))
                                .monospacedDigit()
                        } else {
                            Text("—").foregroundStyle(Tok.labelSecondary)
                        }
                    case "avg": Text(row.avgMarketCapText).monospacedDigit()
                    default: Text("—").foregroundStyle(Tok.labelSecondary)
                    }
                }
            }
        }
    }

    private func shortDate(_ d: String) -> String {
        if d.count >= 7 { return String(d.dropFirst(2)) }
        return d
    }

    // MARK: - 股东

    @ViewBuilder
    private func overviewShareholderGroupCard(_ o: StockOverview) -> some View {
        let selected = o.shareholderGroups.first { $0.kind == overviewHolderGroupKind } ?? o.shareholderGroups.first
        Card("股东", subtitle: selected.map { "\($0.title) · \($0.date)" } ?? "股东持股") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 4) {
                    ForEach(o.shareholderGroups) { g in
                        Button {
                            overviewHolderGroupKind = g.kind
                        } label: {
                            Text(g.title)
                                .font(AppFont.detailSmall.weight(.medium))
                                .padding(.horizontal, 9).padding(.vertical, 4)
                                .background(g.kind == selected?.kind ? AnyShapeStyle(Sem.brand) : AnyShapeStyle(Tok.chip),
                                            in: RoundedRectangle(cornerRadius: 6))
                                .foregroundStyle(g.kind == selected?.kind ? Tok.onAccent : .secondary)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
                if let g = selected {
                    SharedDataTable(columns: Self.overviewShareholderColumns, rows: g.items) { item, col in
                        switch col.id {
                        case "rank": Text("\(item.rank)")
                        case "name":
                            Text(item.name).lineLimit(1).help(item.name)
                        case "shares": Text(item.sharesText).monospacedDigit()
                        case "ratio":
                            if let r = item.ratioPct {
                                Text(String(format: "%.2f%%", r)).monospacedDigit()
                            } else { Text("—").foregroundStyle(Tok.labelSecondary) }
                        case "change":
                            if item.changeText == "—" {
                                Text("—").foregroundStyle(Tok.labelSecondary)
                            } else {
                                Text(item.changeText)
                                    .monospacedDigit()
                                    .foregroundStyle(item.changeText.hasPrefix("-") ? Sem.down
                                                     : item.changeText.hasPrefix("+") ? Sem.up : Tok.labelSecondary)
                            }
                        default: Text("—").foregroundStyle(Tok.labelSecondary)
                        }
                    }
                }
                CaliberTip(text: "股东数据来自腾讯 stockinfo/gudong：十大股东 / 十大流通股东 / 基金持仓均取最新披露期前 10；"
                           + "基金持仓口径为最新季报披露的重仓基金（非全量）。",
                           title: "股东口径")
            }
        }
    }

    // MARK: - 高管

    @ViewBuilder
    private func overviewExecutiveCard(_ o: StockOverview) -> some View {
        Card("高管", subtitle: "前 \(o.executives.count) 位") {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(o.executives.enumerated()), id: \.offset) { idx, e in
                    HStack(alignment: .top, spacing: 8) {
                        Text(e.name)
                            .font(AppFont.detail.weight(.medium))
                            .foregroundStyle(Tok.label)
                            .frame(width: 70, alignment: .leading)
                        Text(e.role)
                            .font(AppFont.detailSmall)
                            .foregroundStyle(Tok.labelSecondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        if e.salaryText != "--" {
                            Text("年薪 " + e.salaryText)
                                .font(AppFont.micro.monospacedDigit())
                                .foregroundStyle(Tok.labelSecondary)
                        }
                    }
                    .padding(.vertical, 6)
                    if idx < o.executives.count - 1 {
                        Rectangle().fill(Tok.hairline).frame(height: 0.5)
                    }
                }
            }
        }
    }

    // MARK: - 概念标签分组

    @ViewBuilder
    private func overviewConceptGroupCard(_ o: StockOverview) -> some View {
        let groups = o.conceptGroups
        let maxCount = max(1, groups.map(\.count).max() ?? 1)
        Card("概念标签分组", subtitle: "\(o.concepts.count) 个概念 · \(groups.count) 组") {
            VStack(alignment: .leading, spacing: 9) {
                ForEach(groups) { g in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(g.label)
                                .font(AppFont.detailSmall.weight(.medium))
                                .foregroundStyle(Tok.label)
                            Text("\(g.count) 个")
                                .font(AppFont.micro)
                                .foregroundStyle(Tok.labelSecondary)
                            Spacer()
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 3).fill(Tok.chip)
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(Tok.tint(Sem.brand, .strong))
                                    .frame(width: max(4, geo.size.width * CGFloat(g.count) / CGFloat(maxCount)))
                            }
                        }
                        .frame(height: 8)
                        Text(g.names.joined(separator: "、"))
                            .font(AppFont.micro)
                            .foregroundStyle(Tok.labelSecondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    // MARK: - 取数

    /// 概览页签按需加载；已加载则直接复用。
    func loadOverview(force: Bool = false) async {
        guard !overviewLoading else { return }
        if overview != nil && !force { return }
        overviewLoading = true
        overviewFailed = false
        let target = code
        let fetched = await Task.detached(priority: .utility) {
            StockOverviewSource.fetch(code: target)
        }.value
        guard !Task.isCancelled, target == code else {
            overviewLoading = false
            return
        }
        overview = fetched
        overviewFailed = fetched == nil
        overviewLoading = false
        if let o = fetched {
            overviewExpanded = false
            overviewMainPeriodIndex = 0
            if let first = o.mainBusiness.first {
                overviewMainGroupKind = first.groups.first(where: { $0.kind == "product" })?.kind
                    ?? first.groups.first?.kind ?? "product"
            }
            overviewHolderGroupKind = o.shareholderGroups.first?.kind ?? "top"
        }
    }
}

// MARK: - 股东户数走势（柱 = 股东户数，线 = 户均市值）

private struct ShareholderCountChart: View {
    let rows: [StockShareholderCount]

    var body: some View {
        GeometryReader { geo in
            Canvas { context, size in
                let data = Array(rows.suffix(6))
                guard !data.isEmpty else { return }
                let countMax = data.compactMap(\.countValue).max() ?? 0
                let avgMax = data.compactMap(\.avgValue).max() ?? 0
                let slot = size.width / CGFloat(max(1, data.count))
                let barW = min(20, slot * 0.42)
                let chartH = size.height - 6
                // 网格
                var grid = Path()
                for i in 0..<3 {
                    let y = 2 + chartH * CGFloat(i) / 2
                    grid.move(to: CGPoint(x: 0, y: y))
                    grid.addLine(to: CGPoint(x: size.width, y: y))
                }
                context.stroke(grid, with: .color(Tok.hairline), lineWidth: 0.6)
                var line = Path()
                var hasLine = false
                for (idx, r) in data.enumerated() {
                    let cx = slot * (CGFloat(idx) + 0.5)
                    if let v = r.countValue, countMax > 0 {
                        let h = max(2, chartH * CGFloat(v / countMax) * 0.82)
                        let rect = CGRect(x: cx - barW / 2, y: size.height - h, width: barW, height: h)
                        context.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(Sem.brand))
                    }
                    if let a = r.avgValue, avgMax > 0 {
                        let y = 2 + chartH * (1 - CGFloat(a / avgMax))
                        let p = CGPoint(x: cx, y: y)
                        if !hasLine {
                            line.move(to: p); hasLine = true
                        } else {
                            line.addLine(to: p)
                        }
                        let dot = Path(ellipseIn: CGRect(x: p.x - 2.5, y: p.y - 2.5, width: 5, height: 5))
                        context.fill(dot, with: .color(Sem.warn))
                    }
                }
                if hasLine {
                    context.stroke(line, with: .color(Sem.warn), style: StrokeStyle(lineWidth: 1.4, lineJoin: .round))
                }
            }
        }
    }
}
