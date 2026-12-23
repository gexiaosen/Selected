import SwiftUI
import SelectedCore

// MARK: - 详情页：龙虎榜完整面板（对齐爱盯盘：历史日期翻页 / 榜单周期切换 / 营业部下钻）

enum LhbSeatSide: String, CaseIterable, Hashable {
    case buy, sell
    var title: String { self == .buy ? "买入前五" : "卖出前五" }
}

enum LhbSeatFlowFilter: Int, CaseIterable, Identifiable {
    case all = 0
    case w500 = 5_000_000
    case w3000 = 30_000_000
    case w5000 = 50_000_000
    case w10000 = 100_000_000

    var id: Int { rawValue }
    var title: String {
        switch self {
        case .all: return "全部"
        case .w500: return ">500万"
        case .w3000: return ">3000万"
        case .w5000: return ">5000万"
        case .w10000: return ">1亿"
        }
    }
    var threshold: Double { Double(rawValue) }
}

extension StockDetailSheet {

    private static let lhbSeatColumns: [DataTableColumn] = [
        DataTableColumn("rank", "#", width: 24, alignment: .trailing, isNumeric: true),
        DataTableColumn("seat", "席位名称"),
        DataTableColumn("buy", "买入", width: 74, alignment: .trailing, isNumeric: true),
        DataTableColumn("sell", "卖出", width: 74, alignment: .trailing, isNumeric: true),
        DataTableColumn("net", "净额", width: 70, alignment: .trailing, isNumeric: true),
        DataTableColumn("tag", "游资", width: 50, alignment: .leading),
    ]

    private static let lhbBranchOpColumns: [DataTableColumn] = [
        DataTableColumn("date", "上榜日", width: 82, alignment: .leading),
        DataTableColumn("stock", "股票"),
        DataTableColumn("pct", "涨跌幅", width: 72, alignment: .trailing, isNumeric: true),
        DataTableColumn("net", "净买入额", width: 82, alignment: .trailing, isNumeric: true),
    ]

    @ViewBuilder
    var lhbCard: some View {
        Card("龙虎榜", subtitle: lhbPanelSubtitle) {
            if let branchID = lhbSeatBranchID {
                lhbSeatBranchPanel(branchID)
            } else if lhbLoading && !lhbHistoryLoaded {
                researchSkeleton
            } else if lhbHistoryFailed && lhbHistory.isEmpty {
                researchFailure("龙虎榜加载失败", hint: "同花顺 dataapi 暂不可用或返回异常") {
                    Task { await loadLongHuBang() }
                }
            } else if lhbHistoryLoaded && lhbHistoryDates.isEmpty {
                Text("该股票目前没有可展示的龙虎榜历史")
                    .font(AppFont.detail)
                    .foregroundStyle(Tok.labelSecondary)
            } else {
                lhbMainPanel
            }
        }
    }

    private var lhbPanelSubtitle: String {
        if lhbSeatBranchID != nil { return "营业部详情" }
        guard let date = lhbSelectedDate, let r = lhbActiveRange else {
            return lhbLoading ? "加载中" : "历史上榜记录"
        }
        let span = r.startDate == r.endDate ? "" : "\(r.startDate) ~ \(r.endDate) · "
        return "上榜 \(date) · \(span)\(r.rangeTitle)"
    }

    // MARK: - 上榜记录主面板

    @ViewBuilder
    private var lhbMainPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            lhbHistoryHeader
            if lhbDetailLoading && lhbDetail == nil {
                researchSkeleton
            } else if lhbDetailFailed && lhbDetail == nil {
                researchFailure("上榜明细未取到", hint: "同花顺席位明细暂不可用，可重试") {
                    if let d = lhbSelectedDate { Task { await loadLhbDetailForSelected(date: d) } }
                }
            } else if let d = lhbDetail, let r = lhbActiveRange {
                lhbRangeTabs(d, active: r)
                lhbOverview(d, r: r)
                lhbSeatTabs(r)
                CaliberTip(text: "龙虎榜来自同花顺 dataapi：上榜历史按交易日逐日查询，席位明细含单日 / 3 日 / 10 日 / 30 日区间；"
                           + "机构专用席位与游资别名按同花顺标注；点席位名称在本页进入营业部详情。"
                           + "", title: "龙虎榜口径")
            } else {
                Text("该股票目前没有可展示的龙虎榜历史")
                    .font(AppFont.detail)
                    .foregroundStyle(Tok.labelSecondary)
            }
        }
    }

    private var lhbHistoryHeader: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("上榜记录")
                    .font(AppFont.detail.weight(.semibold))
                    .foregroundStyle(Tok.label)
                Spacer()
                if let idx = lhbCurrentIndex {
                    Text("第 \(idx + 1) / \(lhbHistoryDates.count) 次")
                        .font(AppFont.detailSmall.monospacedDigit())
                        .foregroundStyle(Tok.labelSecondary)
                    if idx > 0 {
                        Button("回到最新") {
                            if let latest = lhbHistoryDates.first { selectLhbDate(latest) }
                        }
                        .btnSecondary()
                        .controlSize(.mini)
                        .disabled(lhbDetailLoading)
                        .help("回到最新上榜记录 \(lhbHistoryDates.first ?? "")")
                    }
                }
            }
            if lhbHistoryDates.isEmpty {
                Text("上榜日期加载中…")
                    .font(AppFont.detailSmall)
                    .foregroundStyle(Tok.labelSecondary)
            } else if let idx = lhbCurrentIndex {
                HStack(spacing: 6) {
                    Button {
                        if idx + 1 < lhbHistoryDates.count { selectLhbDate(lhbHistoryDates[idx + 1]) }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "chevron.left").font(.caption2)
                            Text("上一日")
                        }
                    }
                    .btnSecondary()
                    .controlSize(.mini)
                    .disabled(lhbDetailLoading || idx + 1 >= lhbHistoryDates.count)
                    .help(idx + 1 < lhbHistoryDates.count
                          ? "查看较早的上榜记录 \(lhbHistoryDates[idx + 1])"
                          : "暂无可查看的较早记录")

                    Menu {
                        ForEach(lhbHistoryDates, id: \.self) { date in
                            Button(date) { selectLhbDate(date) }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(lhbSelectedDate ?? "选择日期")
                                .font(AppFont.detailSmall.monospacedDigit())
                                .foregroundStyle(Tok.label)
                            Image(systemName: "chevron.down")
                                .font(.caption2)
                                .foregroundStyle(Tok.labelSecondary)
                        }
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(Tok.chip, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .disabled(lhbDetailLoading)
                    .help("跳转到任一上榜日期")

                    Button {
                        if idx > 0 { selectLhbDate(lhbHistoryDates[idx - 1]) }
                    } label: {
                        HStack(spacing: 3) {
                            Text("下一日")
                            Image(systemName: "chevron.right").font(.caption2)
                        }
                    }
                    .btnSecondary()
                    .controlSize(.mini)
                    .disabled(lhbDetailLoading || idx <= 0)
                    .help(idx > 0 ? "查看较新的上榜记录 \(lhbHistoryDates[idx - 1])" : "已经是最近一次上榜")
                    Spacer(minLength: 0)
                }
            }
        }
    }

    @ViewBuilder
    private func lhbRangeTabs(_ d: LhbDetail, active: LhbRangeDetail) -> some View {
        if d.ranges.count > 1 {
            HStack(spacing: 8) {
                Text("榜单周期")
                    .font(AppFont.detailSmall)
                    .foregroundStyle(Tok.labelSecondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(d.ranges) { r in
                            Button {
                                lhbSelectedRangeDays = r.rangeDays
                            } label: {
                                Text(r.rangeTitle)
                                    .font(AppFont.detailSmall.weight(.medium))
                                    .padding(.horizontal, 10).padding(.vertical, 4)
                                    .background(lhbSelectedRangeDays == r.rangeDays || active.rangeDays == r.rangeDays
                                                ? AnyShapeStyle(Sem.brand) : AnyShapeStyle(Tok.chip),
                                                in: RoundedRectangle(cornerRadius: 6))
                                    .foregroundStyle(lhbSelectedRangeDays == r.rangeDays || active.rangeDays == r.rangeDays
                                                     ? Tok.onAccent : .secondary)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        } else {
            HStack(spacing: 6) {
                Text(active.rangeTitle)
                    .font(AppFont.micro.weight(.semibold))
                    .foregroundStyle(Tok.labelSecondary)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Tok.chip, in: RoundedRectangle(cornerRadius: 5))
                if !active.startDate.isEmpty {
                    Text(active.endDate.isEmpty || active.startDate == active.endDate
                         ? active.startDate : "\(active.startDate) ~ \(active.endDate)")
                        .font(AppFont.detailSmall.monospacedDigit())
                        .foregroundStyle(Tok.labelSecondary)
                }
                Spacer()
            }
        }
    }

    @ViewBuilder
    private func lhbOverview(_ d: LhbDetail, r: LhbRangeDetail) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("净买额")
                        .font(AppFont.detailSmall)
                        .foregroundStyle(Tok.labelSecondary)
                    Text(StockFmt.signedFlow(r.netValue))
                        .font(AppFont.displayNumeric(20, weight: .bold))
                        .foregroundStyle(Sem.pnl(r.netValue))
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 3) {
                    Text("买入 \(StockFmt.compact(r.buyValue))")
                        .font(AppFont.detailSmall)
                        .foregroundStyle(Sem.up)
                    Text("卖出 \(StockFmt.compact(r.sellValue))")
                        .font(AppFont.detailSmall)
                        .foregroundStyle(Sem.down)
                    if let pct = r.changePct {
                        Text(String(format: "%+.2f%%", pct))
                            .font(AppFont.micro)
                            .foregroundStyle(Sem.pnl(pct))
                    }
                }
            }
            lhbBuySellRatio(r)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 102), spacing: 8)], spacing: 8) {
                researchMetric("机构净额", StockFmt.signedFlow(r.orgNet),
                               color: r.orgNet.map { Sem.pnl($0) })
                researchMetric("游资净额", StockFmt.signedFlow(r.hotMoneyNet),
                               color: r.hotMoneyNet.map { Sem.pnl($0) })
                researchMetric("净占比", r.netRate.map { String(format: "%+.2f%%", $0) } ?? "—")
                researchMetric("换手率", r.turnoverRate.map { StockFmt.percent($0) } ?? "—")
                researchMetric("成交额", StockFmt.compact(r.amount))
            }
            if !r.reasons.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text("上榜原因")
                        .font(AppFont.detailSmall.weight(.semibold))
                        .foregroundStyle(Tok.labelSecondary)
                    Text(r.reasonText)
                        .font(AppFont.detail)
                        .foregroundStyle(Tok.label)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !d.concepts.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(Array(d.concepts.prefix(10)), id: \.self) { concept in
                            Text(concept)
                                .font(AppFont.micro)
                                .foregroundStyle(Tok.labelSecondary)
                                .padding(.horizontal, 7).padding(.vertical, 3)
                                .background(Tok.chip, in: Capsule())
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func lhbBuySellRatio(_ r: LhbRangeDetail) -> some View {
        let total = max(r.buyValue + r.sellValue, 1)
        let buyRatio = min(1, max(0, r.buyValue / total))
        VStack(spacing: 4) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Tok.tint(Sem.up, .strong))
                        .frame(width: max(3, (geo.size.width - 2) * CGFloat(buyRatio)))
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Tok.tint(Sem.down, .strong))
                }
            }
            .frame(height: 9)
            HStack {
                Text("买入占比 \(String(format: "%.1f%%", buyRatio * 100))")
                    .font(AppFont.micro)
                    .foregroundStyle(Sem.up)
                Spacer()
                Text("卖出占比 \(String(format: "%.1f%%", (1 - buyRatio) * 100))")
                    .font(AppFont.micro)
                    .foregroundStyle(Sem.down)
            }
        }
    }

    @ViewBuilder
    private func lhbSeatTabs(_ r: LhbRangeDetail) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                ForEach(LhbSeatSide.allCases, id: \.rawValue) { side in
                    let count = side == .buy ? r.buyItems.count : r.sellItems.count
                    Button {
                        lhbSeatSide = side
                    } label: {
                        HStack(spacing: 4) {
                            Text(side.title)
                            Text("\(count)")
                                .font(AppFont.micro)
                                .foregroundStyle(lhbSeatSide == side ? Tok.onAccent : Tok.labelSecondary)
                        }
                        .font(AppFont.detailSmall.weight(.medium))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(lhbSeatSide == side ? AnyShapeStyle(Sem.brand) : AnyShapeStyle(Tok.chip),
                                    in: RoundedRectangle(cornerRadius: 6))
                        .foregroundStyle(lhbSeatSide == side ? Tok.onAccent : .secondary)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                Text(lhbSeatSide == .buy ? "买入金额降序 (前五)" : "卖出金额降序 (前五)")
                    .font(AppFont.micro)
                    .foregroundStyle(Tok.labelSecondary)
            }
            let seats = lhbSeatSide == .buy ? r.buyItems : r.sellItems
            if seats.isEmpty {
                Text("无席位明细")
                    .font(AppFont.detailSmall)
                    .foregroundStyle(Tok.labelSecondary)
            } else {
                SharedDataTable(columns: Self.lhbSeatColumns, rows: seats) { seat, col in
                    lhbSeatCell(seat, col)
                }
            }
        }
    }

    @ViewBuilder
    private func lhbSeatCell(_ s: LhbSeat, _ c: DataTableColumn) -> some View {
        switch c.id {
        case "rank": Text("\(s.rank)")
        case "seat":
            if s.isInstitution || s.branchID.isEmpty {
                HStack(spacing: 4) {
                    Text(s.name).foregroundStyle(Tok.label).lineLimit(1).help(s.name)
                    if s.isInstitution { lhbInstitutionBadge }
                }
            } else {
                Button {
                    openLhbSeatBranch(s)
                } label: {
                    HStack(spacing: 4) {
                        Text(s.name)
                            .foregroundStyle(Tok.label)
                            .lineLimit(1)
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                            .foregroundStyle(Tok.labelSecondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("查看营业部详情：\(s.fullName.isEmpty ? s.name : s.fullName)")
            }
        case "buy": Text(StockFmt.compact(s.buyValue))
        case "sell": Text(StockFmt.compact(s.sellValue))
        case "net":
            Text(StockFmt.signedFlow(s.netValue))
                .foregroundStyle(Sem.pnl(s.netValue))
        case "tag":
            if s.tagText.isEmpty {
                Text("—").foregroundStyle(Tok.labelSecondary)
            } else {
                Text(s.tagText)
                    .font(AppFont.detailSmall.weight(.medium))
                    .foregroundStyle(Sem.warn)
                    .lineLimit(1)
                    .help(s.tagText)
            }
        default: Text("—").foregroundStyle(Tok.labelSecondary)
        }
    }

    private var lhbInstitutionBadge: some View {
        Text("机构")
            .font(AppFont.micro.weight(.semibold))
            .foregroundStyle(Sem.info)
            .padding(.horizontal, 4).padding(.vertical, 1)
            .background(Tok.tint(Sem.info, .chip), in: RoundedRectangle(cornerRadius: 4))
    }

    // MARK: - 营业部详情（内联下钻，不叠 sheet）

    @ViewBuilder
    private func lhbSeatBranchPanel(_ branchID: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button {
                    closeLhbSeatBranch()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left").font(.caption2)
                        Text("返回上榜记录")
                    }
                }
                .btnSecondary()
                .controlSize(.mini)
                Spacer()
                Button {
                    toggleLhbBranchFollow(id: branchID, name: lhbSeatBranchName)
                } label: {
                    Label(isLhbBranchFollowed(branchID) ? "已关注" : "关注",
                          systemImage: isLhbBranchFollowed(branchID) ? "star.fill" : "star")
                }
                .btnSecondary()
                .controlSize(.mini)
                .help(isLhbBranchFollowed(branchID) ? "取消关注该营业部" : "关注后可在龙虎榜营业部查询页快速进入")
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(lhbSeatInfo?.displayName ?? (lhbSeatBranchName.isEmpty ? "营业部详情" : lhbSeatBranchName))
                    .font(AppFont.detail.weight(.semibold))
                    .foregroundStyle(Tok.label)
                    .fixedSize(horizontal: false, vertical: true)
                if let info = lhbSeatInfo {
                    if !info.shortName.isEmpty, info.shortName != info.displayName {
                        Text(info.shortName)
                            .font(AppFont.detailSmall)
                            .foregroundStyle(Tok.labelSecondary)
                    }
                    if !info.orgId.isEmpty {
                        Text("机构编号 \(info.orgId)")
                            .font(AppFont.micro.monospacedDigit())
                            .foregroundStyle(Tok.labelSecondary)
                    }
                }
            }
            if lhbSeatInfoLoading {
                HStack(spacing: 8) {
                    ForEach(0..<3, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 6).fill(Tok.skeleton).frame(height: 44)
                    }
                }
            } else if lhbSeatInfoFailed {
                HStack(spacing: 8) {
                    Text("营业部基本信息未取到")
                        .font(AppFont.detail)
                        .foregroundStyle(Tok.labelSecondary)
                    Spacer()
                    Button("重试") { Task { await loadLhbSeatData(id: branchID) } }
                        .btnSecondary()
                        .controlSize(.mini)
                }
            } else if let info = lhbSeatInfo {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) {
                    researchMetric("上榜成交额", StockFmt.compact(info.tradeAmount))
                    researchMetric("净额", info.netAmount.map { StockFmt.signedFlow($0) } ?? "—",
                                   color: info.netAmount.map { Sem.pnl($0) })
                    researchMetric("上榜次数", info.deptCount.map { "\($0) 次" } ?? "—")
                    if let stock = info.stockName {
                        researchMetric("近期操作", stock + (info.stockBoards.map { " · \($0)" } ?? ""))
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("操作记录")
                        .font(AppFont.detailSmall.weight(.semibold))
                        .foregroundStyle(Tok.labelSecondary)
                    if lhbSeatOpsTotal > 0 {
                        Text("共 \(lhbSeatOpsTotal) 条")
                            .font(AppFont.micro)
                            .foregroundStyle(Tok.labelSecondary)
                    }
                    Spacer()
                    if !lhbSeatOps.isEmpty {
                        Text("已加载 \(lhbSeatOps.count) 条")
                            .font(AppFont.micro)
                            .foregroundStyle(Tok.labelSecondary)
                    }
                }
                HStack(spacing: 4) {
                    ForEach(LhbSeatFlowFilter.allCases) { f in
                        Button {
                            lhbSeatFilter = f
                            fillLhbSeatFilterIfNeeded(id: branchID)
                        } label: {
                            Text(f.title)
                                .font(AppFont.micro.weight(.medium))
                                .padding(.horizontal, 7).padding(.vertical, 4)
                                .background(lhbSeatFilter == f ? AnyShapeStyle(Sem.brand) : AnyShapeStyle(Tok.chip),
                                            in: RoundedRectangle(cornerRadius: 5))
                                .foregroundStyle(lhbSeatFilter == f ? Tok.onAccent : .secondary)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
                let filtered = lhbFilteredSeatOps
                if lhbSeatOpsLoading {
                    researchSkeleton
                } else if lhbSeatOpsFailed && lhbSeatOps.isEmpty {
                    researchFailure("营业部操作记录未取到", hint: "同花顺营业部接口暂不可用，可重试") {
                        Task { await loadLhbSeatData(id: branchID) }
                    }
                } else if filtered.isEmpty {
                    Text(lhbSeatFilter == .all ? "该营业部暂无上榜操作记录" : "当前档位下暂无符合条件的记录")
                        .font(AppFont.detailSmall)
                        .foregroundStyle(Tok.labelSecondary)
                } else {
                    SharedDataTable(columns: Self.lhbBranchOpColumns, rows: filtered) { op, col in
                        lhbBranchOpCell(op, col)
                    }
                }
                if lhbSeatOps.count < lhbSeatOpsTotal && !lhbSeatOpsLoading {
                    HStack {
                        if lhbSeatOpsMoreFailed {
                            Text("加载更多失败")
                                .font(AppFont.micro)
                                .foregroundStyle(Tok.labelSecondary)
                        }
                        Spacer()
                        Button(lhbSeatOpsMoreLoading ? "加载中…" : "加载更多") {
                            loadMoreLhbSeatOps(id: branchID)
                        }
                        .btnSecondary()
                        .controlSize(.mini)
                        .disabled(lhbSeatOpsMoreLoading)
                    }
                }
            }
            CaliberTip(text: "营业部基本信息与操作记录来自同花顺 fuyao 龙虎榜接口；"
                       + "净买入额为龙虎榜口径；同一股票同一天出现多条记录时只保留净额绝对值更大的一条；"
                       + "档位按净买入额绝对值过滤。",
                       title: "营业部口径")
        }
    }

    @ViewBuilder
    private func lhbBranchOpCell(_ op: BranchOperation, _ c: DataTableColumn) -> some View {
        switch c.id {
        case "date":
            Text(op.tradeDate).font(AppFont.detailSmall.monospacedDigit())
        case "stock":
            Text(op.name).lineLimit(1).help(op.name)
        case "pct":
            if let pct = op.changePct {
                Text(String(format: "%+.2f%%", pct))
                    .foregroundStyle(Sem.pnl(pct))
            } else {
                Text("—").foregroundStyle(Tok.labelSecondary)
            }
        case "net":
            Text(StockFmt.signedFlow(op.netBuy))
                .foregroundStyle(Sem.pnl(op.netBuy))
        default:
            Text("—").foregroundStyle(Tok.labelSecondary)
        }
    }

    // MARK: - 派生数据

    private var lhbHistoryDates: [String] {
        Self.uniqueLhbDates(lhbHistory)
    }

    private var lhbCurrentIndex: Int? {
        guard let date = lhbSelectedDate else { return nil }
        return lhbHistoryDates.firstIndex(of: date)
    }

    private var lhbActiveRange: LhbRangeDetail? {
        guard let d = lhbDetail else { return nil }
        if let days = lhbSelectedRangeDays,
           let r = d.ranges.first(where: { $0.rangeDays == days }) { return r }
        return d.primary
    }

    private var lhbFilteredSeatOps: [BranchOperation] {
        let threshold = lhbSeatFilter.threshold
        if threshold <= 0 { return lhbSeatOps }
        return lhbSeatOps.filter { abs($0.netBuy) >= threshold }
    }

    private static func uniqueLhbDates(_ items: [LhbHistoryItem]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for item in items.sorted(by: { $0.date > $1.date }) where seen.insert(item.date).inserted {
            out.append(item.date)
        }
        return out
    }

    // MARK: - 取数与交互

    /// 打开详情时按需加载：历史上榜日期 → 最新一日席位明细；失败可重试。
    func loadLongHuBang() async {
        lhbLoading = true
        lhbDetail = nil
        lhbHistory = []
        lhbHistoryLoaded = false
        lhbHistoryFailed = false
        lhbDetailFailed = false
        lhbSelectedDate = nil
        lhbSelectedRangeDays = nil
        lhbDetailCache = [:]
        closeLhbSeatBranch()
        let target = code
        let fetched = await Task.detached(priority: .utility) {
            LhbSource.fetchHistoryDates(code: target)
        }.value
        guard !Task.isCancelled, target == code else { return }
        let history = fetched ?? []
        lhbHistory = history
        lhbHistoryLoaded = true
        lhbHistoryFailed = fetched == nil
        guard let latest = Self.uniqueLhbDates(history).first else {
            lhbLoading = false
            return
        }
        lhbSelectedDate = latest
        await loadLhbDetailForSelected(date: latest)
        guard !Task.isCancelled, target == code else { return }
        lhbLoading = false
    }

    private func selectLhbDate(_ date: String) {
        guard date != lhbSelectedDate else { return }
        closeLhbSeatBranch()
        lhbSelectedDate = date
        lhbSelectedRangeDays = nil
        lhbDetail = nil
        lhbDetailFailed = false
        lhbSeatSide = .buy
        Task { await loadLhbDetailForSelected(date: date) }
    }

    private func loadLhbDetailForSelected(date: String) async {
        lhbDetailLoading = true
        lhbDetailFailed = false
        if let cached = lhbDetailCache[date] {
            lhbDetail = cached
            if lhbSelectedRangeDays == nil
                || !cached.ranges.contains(where: { $0.rangeDays == lhbSelectedRangeDays }) {
                lhbSelectedRangeDays = cached.primary?.rangeDays
            }
            lhbDetailLoading = false
            return
        }
        let targetCode = code
        let fetched = await Task.detached(priority: .utility) {
            LhbSource.fetchDetail(code: targetCode, date: date)
        }.value
        guard !Task.isCancelled, targetCode == code, lhbSelectedDate == date else { return }
        if let fetched {
            lhbDetailCache[date] = fetched
            lhbDetail = fetched
            if lhbSelectedRangeDays == nil
                || !fetched.ranges.contains(where: { $0.rangeDays == lhbSelectedRangeDays }) {
                lhbSelectedRangeDays = fetched.primary?.rangeDays
            }
            lhbDetailFailed = false
        } else {
            lhbDetail = nil
            lhbDetailFailed = true
        }
        lhbDetailLoading = false
    }

    private func openLhbSeatBranch(_ seat: LhbSeat) {
        guard !seat.isInstitution, !seat.branchID.isEmpty else { return }
        lhbSeatBranchID = seat.branchID
        lhbSeatBranchName = seat.fullName.isEmpty ? seat.name : seat.fullName
        lhbSeatFilter = .all
        lhbSeatInfo = nil
        lhbSeatOps = []
        lhbSeatOpsTotal = 0
        lhbSeatInfoFailed = false
        lhbSeatOpsFailed = false
        lhbSeatInfoLoading = true
        lhbSeatOpsLoading = true
        Task { await loadLhbSeatData(id: seat.branchID) }
    }

    private func closeLhbSeatBranch() {
        lhbSeatBranchID = nil
        lhbSeatBranchName = ""
        lhbSeatInfo = nil
        lhbSeatInfoLoading = false
        lhbSeatInfoFailed = false
        lhbSeatOps = []
        lhbSeatOpsTotal = 0
        lhbSeatOpsLoading = false
        lhbSeatOpsMoreLoading = false
        lhbSeatOpsFailed = false
        lhbSeatOpsMoreFailed = false
        lhbSeatFilter = .all
    }

    private func loadLhbSeatData(id: String) async {
        lhbSeatInfoLoading = true
        lhbSeatInfoFailed = false
        lhbSeatOpsLoading = true
        lhbSeatOpsFailed = false
        lhbSeatOpsMoreLoading = false
        lhbSeatOpsMoreFailed = false
        let info = await Task.detached(priority: .utility) {
            BranchSeatSource.fetchInfo(id: id)
        }.value
        guard lhbSeatBranchID == id else { return }
        lhbSeatInfo = info
        lhbSeatInfoFailed = info == nil
        lhbSeatInfoLoading = false
        let page = await Task.detached(priority: .utility) {
            BranchSeatSource.fetchOperations(id: id, page: 1, pageSize: 30)
        }.value
        guard lhbSeatBranchID == id else { return }
        if let page {
            lhbSeatOps = page.rows
            lhbSeatOpsTotal = max(page.total, page.rows.count)
            lhbSeatOpsFailed = false
        } else {
            lhbSeatOps = []
            lhbSeatOpsTotal = 0
            lhbSeatOpsFailed = true
        }
        lhbSeatOpsLoading = false
        fillLhbSeatFilterIfNeeded(id: id)
    }

    private func loadMoreLhbSeatOps(id: String) {
        Task { _ = await fetchNextLhbSeatOpsPage(id: id) }
    }

    /// 拉取营业部操作记录下一页；返回本次是否有新记录追加（用于档位筛选自动补页）。
    @discardableResult
    private func fetchNextLhbSeatOpsPage(id: String) async -> Bool {
        guard !lhbSeatOpsMoreLoading, lhbSeatOps.count < lhbSeatOpsTotal else { return false }
        lhbSeatOpsMoreLoading = true
        lhbSeatOpsMoreFailed = false
        let nextPage = lhbSeatOps.count / 30 + 1
        let page = await Task.detached(priority: .utility) {
            BranchSeatSource.fetchOperations(id: id, page: nextPage, pageSize: 30)
        }.value
        guard lhbSeatBranchID == id else { return false }
        lhbSeatOpsMoreLoading = false
        guard let page else {
            lhbSeatOpsMoreFailed = true
            return false
        }
        let before = lhbSeatOps.count
        var seen = Set(lhbSeatOps.map(\.id))
        for row in page.rows where seen.insert(row.id).inserted {
            lhbSeatOps.append(row)
        }
        lhbSeatOpsTotal = max(lhbSeatOpsTotal, page.total)
        return lhbSeatOps.count > before
    }

    /// 切到金额档位后若当前页命中不足 8 条，自动继续翻页补齐（无更多或取数失败即停）。
    private func fillLhbSeatFilterIfNeeded(id: String) {
        guard lhbSeatFilter.threshold > 0, lhbSeatBranchID == id else { return }
        Task {
            while lhbSeatBranchID == id, lhbSeatFilter.threshold > 0,
                  lhbFilteredSeatOps.count < 8,
                  lhbSeatOps.count < lhbSeatOpsTotal {
                let progressed = await fetchNextLhbSeatOpsPage(id: id)
                if !progressed { break }
            }
        }
    }

    private func isLhbBranchFollowed(_ id: String) -> Bool {
        followedBranches.contains { $0.id == id }
    }

    private func toggleLhbBranchFollow(id: String, name: String) {
        if let idx = followedBranches.firstIndex(where: { $0.id == id }) {
            followedBranches.remove(at: idx)
        } else {
            followedBranches.append(FollowedBranch(id: id, name: name.isEmpty ? id : name))
        }
        FollowedBranch.save(followedBranches)
    }
}
