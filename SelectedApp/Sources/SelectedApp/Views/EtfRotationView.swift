import SwiftUI
import SelectedCore

// MARK: - ETF 轮动（周频动量轮动 v1.0）

/// 主线策略页。数据全部来自主库 `rot_bars` / `rot_signals`（`EtfRotationJob` 每个交易日 15:12 落库）。
/// 持仓与自选持仓共用 `watchlist` 表：本页「建仓 / 清仓 / 同步到持仓」直接写自选持仓，
/// 在自选页编辑成本、股数或清仓也会实时反映到本页。
struct EtfRotationView: View {
    private let store = Store.shared
    /// 可用资金（元），把目标权重换算成参考份数与金额
    @AppStorage("etfrot.capital") private var capitalText = ""
    /// 上一次通过「同步到持仓」写入的信号日（用于区分“持仓一致”与“已按信号日同步”）。
    @AppStorage("etfrot.syncedSignalDay") private var syncedSignalDay = ""
    @FocusState private var capitalFocused: Bool
    @State private var pendingPlan: SyncPlan?

    // MARK: 表格列宽（表头与行共用，保证上下左右对齐）

    private enum Col {
        static let spacing: CGFloat = 8
        static let momentum: CGFloat = 62
        static let weight: CGFloat = 52
        static let price: CGFloat = 54
        static let targetAmount: CGFloat = 82
        static let targetShares: CGFloat = 60
        static let heldShares: CGFloat = 62
        static let heldValue: CGFloat = 84
        static let action: CGFloat = 50
    }

    private var capital: Double {
        let cleaned = capitalText.replacingOccurrences(of: ",", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return max(0, Double(cleaned) ?? 0)
    }

    var body: some View {
        VStack(spacing: 0) {
            PageActionBar {
                RefreshButton(isBusy: store.busy.contains("etfrot"),
                              helpText: "拉取最新 ETF 日线并重算轮动信号") {
                    store.refreshEtfRotation()
                }
            }
            FitScrollView {
                content.padding(16)
            }
        }
        .task {
            store.loadWatch()
            store.loadEtfRotation()
            store.loadEtfRotationBacktestIfNeeded()
            if store.rotationCoverage.isEmpty && !store.busy.contains("etfrot") && !store.previewMode {
                store.refreshEtfRotation(auto: true)
            }
        }
        .onChange(of: store.rotationBacktestKey) { _, _ in
            store.loadEtfRotationBacktestIfNeeded()
        }
        .onReceive(NotificationCenter.default.publisher(for: .tradingFeeSettingsDidChange)) { _ in
            store.loadEtfRotation()
            store.loadEtfRotationBacktestIfNeeded()
        }
        .confirmationDialog("同步到自选持仓", isPresented: syncConfirmBinding, titleVisibility: .visible) {
            if let p = pendingPlan {
                Button("同步：清仓 \(p.clears.count) 只", role: .destructive) {
                    apply(p)
                    pendingPlan = nil
                }
            }
            Button("取消", role: .cancel) { pendingPlan = nil }
        } message: {
            if let p = pendingPlan {
                Text("将更新 \(p.upserts.count) 只持仓股数；\(p.clears.count) 只非目标持仓会移出自选持仓（自选列表保留）。")
            }
        }
    }

    private var syncConfirmBinding: Binding<Bool> {
        Binding(get: { pendingPlan != nil }, set: { if !$0 { pendingPlan = nil } })
    }

    // MARK: - 内容

    @ViewBuilder
    private var content: some View {
        if let sig = store.rotationLatest {
            VStack(spacing: 12) {
                heroCard(sig)
                marketCard(sig)
                backtestCard
                recentCard
            }
        } else {
            emptyCard
        }
    }

    private var emptyCard: some View {
        let busy = store.busy.contains("etfrot")
        let have = store.rotationCoverage.count
        let clock = ScheduleTimes.shared.clock("etfrot")
        let hint: String = {
            if let obs = store.rotationObservation {
                return "最新观察 \(obs.date)：\(targetSummary(obs))（不调仓）；每周最后一个交易日收盘后生成正式调仓单"
            }
            return have == 0 ? "首次拉取约 1–2 分钟" : "每周最后一个交易日收盘后生成正式调仓单"
        }()
        return Card("ETF 轮动", subtitle: "周频调仓 · 每交易日 \(clock) 更新数据") {
            if busy {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(have == 0 ? "正在拉取 ETF 日线…" : "正在更新观察数据…")
                        .font(AppFont.body)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 6)
            } else {
                EmptyStateView(icon: "arrow.triangle.2.circlepath",
                               title: "暂无周收盘调仓单",
                               hint: hint,
                               compact: true,
                               actionTitle: "立即更新",
                               actionDisabled: busy) {
                    store.refreshEtfRotation()
                }
            }
        }
    }

    // MARK: - ① 本期操作

    private struct RotationRow: Identifiable {
        let symbol: String
        let code: String
        let name: String
        let momentumPct: Double?
        let weight: Double
        let refClose: Double
        let isDefense: Bool
        let isTarget: Bool
        let holding: WatchItemRow?
        var id: String { code }
        var heldShares: Double { holding?.shares ?? 0 }
        var heldCost: Double { holding?.costPrice ?? 0 }
    }

    private struct SyncPlan {
        let upserts: [WatchStore.HoldingUpsert]
        let clears: [String]
        let added: Int
        let updated: Int
        var isEmpty: Bool { upserts.isEmpty && clears.isEmpty }
    }

    private func holdingsByCode() -> [String: WatchItemRow] {
        var out: [String: WatchItemRow] = [:]
        for item in store.watchItems where item.isHolding && item.shares > 0 {
            out[item.code] = item
        }
        return out
    }

    private func buildRows(_ sig: EtfRotationSignal) -> [RotationRow] {
        let held = holdingsByCode()
        var targetCodes = Set<String>()
        var rows: [RotationRow] = []
        for p in sig.picks {
            let code = String(p.symbol.dropFirst(2))
            targetCodes.insert(code)
            rows.append(RotationRow(symbol: p.symbol, code: code, name: p.name,
                                    momentumPct: p.momentumPct, weight: p.weight,
                                    refClose: p.close, isDefense: false, isTarget: true,
                                    holding: held[code]))
        }
        if sig.defenseWeight > 0 {
            let d = EtfRotationPool.defense
            targetCodes.insert(d.code)
            rows.append(RotationRow(symbol: d.symbol, code: d.code, name: d.name,
                                    momentumPct: nil, weight: sig.defenseWeight,
                                    refClose: sig.defenseClose, isDefense: true, isTarget: true,
                                    holding: held[d.code]))
        }
        // 池内已持仓但不在本期目标里 → 列出供清仓
        let extras = held.values.compactMap { h -> (WatchItemRow, EtfRotationPoolItem)? in
            guard !targetCodes.contains(h.code) else { return nil }
            if let u = store.rotationUniverse.first(where: { $0.code == h.code }) {
                return (h, EtfRotationPoolItem(symbol: u.symbol, name: u.name))
            }
            guard let item = EtfRotationPool.item(code: h.code) else { return nil }
            return (h, item)
        }.sorted { $0.0.code < $1.0.code }
        for (h, item) in extras {
            let px = store.liveQuotes[h.code]?.currentPrice
                ?? store.rotationLastClose[item.symbol] ?? 0
            rows.append(RotationRow(symbol: item.symbol, code: item.code, name: item.name,
                                    momentumPct: nil, weight: 0, refClose: px,
                                    isDefense: false, isTarget: false, holding: h))
        }
        return rows
    }

    private func targetShares(weight: Double, price: Double, capital: Double) -> Int {
        guard capital > 0, price > 0, weight > 0 else { return 0 }
        // 预算内扣掉按设置计算的佣金（含最低佣金）后再取整手
        return TradingFeeSettings.load().affordableShares(budget: capital * weight, price: price)
    }

    private func buildSyncPlan(rows: [RotationRow], capital: Double) -> SyncPlan {
        var upserts: [WatchStore.HoldingUpsert] = []
        var clears: [String] = []
        var added = 0
        var updated = 0
        for r in rows {
            if r.isTarget {
                let shares = targetShares(weight: r.weight, price: r.refClose, capital: capital)
                guard shares > 0, r.refClose > 0 else { continue }
                let cost = r.heldCost > 0 ? r.heldCost : r.refClose
                upserts.append(.init(code: r.code, name: r.name, cost: cost, shares: Double(shares)))
                if r.holding != nil { updated += 1 } else { added += 1 }
            } else if r.holding != nil {
                clears.append(r.code)
            }
        }
        return SyncPlan(upserts: upserts, clears: clears, added: added, updated: updated)
    }

    /// 当前持仓 vs 本期目标股数：一致返回 ok，否则给出未同步只数。
    private func syncStatus(rows: [RotationRow], capital: Double) -> (ok: Bool, text: String) {
        guard capital > 0 else { return (false, "未同步 · 输入可用资金") }
        var diff = 0
        for r in rows {
            let target = r.isTarget ? targetShares(weight: r.weight, price: r.refClose, capital: capital) : 0
            let held = r.heldShares
            if target > 0 || held > 0 {
                if abs(held - Double(target)) > 0.5 { diff += 1 }
            }
        }
        return diff == 0 ? (true, "已一致") : (false, "还差 \(diff) 只未同步")
    }

    private func apply(_ plan: SyncPlan) {
        // 少动兜底：只有周收盘调仓单才允许写入持仓；每日观察信号不执行。
        guard let sig = store.rotationLatest, sig.isWeeklyClose else {
            ToastCenter.shared.show("非周收盘调仓单，不执行调仓", style: .info)
            return
        }
        var parts: [String] = []
        if plan.added > 0 { parts.append("建仓 \(plan.added) 只") }
        if plan.updated > 0 { parts.append("调整 \(plan.updated) 只") }
        if plan.clears.count > 0 { parts.append("清仓 \(plan.clears.count) 只") }
        let detail = parts.isEmpty ? "无变化" : parts.joined(separator: "，")
        store.applyRotationHoldings(upserts: plan.upserts, clears: plan.clears,
                                    successMessage: "已同步持仓：\(detail)")
        syncedSignalDay = sig.date
    }

    private func heroCard(_ s: EtfRotationSignal) -> some View {
        let rows = buildRows(s)
        let cap = capital
        let plan = buildSyncPlan(rows: rows, capital: cap)
        let targetRows = rows.filter(\.isTarget)
        let extraRows = rows.filter { !$0.isTarget }
        let headline = headlineText(s)
        let pending = store.busy.contains("etfrot-holdings")
        let status = syncStatus(rows: rows, capital: cap)
        let syncedDay = syncedSignalDay == s.date
        let actionable = s.isWeeklyClose
        let observation = store.rotationObservation
        return Card("本期操作", subtitle: "周收盘调仓单 · 下一交易日开盘执行") {
            VStack(alignment: .leading, spacing: 10) {
                // 顶行：状态 + 可用资金 + 同步
                HStack(spacing: 8) {
                    pill(s.gateOn ? "闸门开" : "闸门关", color: s.gateOn ? Sem.up : Sem.warn)
                    pill("周收盘调仓单", color: Sem.brand)
                    pill(status.text, color: status.ok ? Sem.up : Sem.warn)
                    Spacer(minLength: 8)
                    capitalField
                    Button("同步到持仓") {
                        if plan.clears.isEmpty {
                            apply(plan)
                        } else {
                            pendingPlan = plan
                        }
                    }
                    .btnPrimary()
                    .controlSize(.small)
                    .disabled(plan.isEmpty || pending || !actionable)
                    .help(cap <= 0 ? "先输入可用资金" : "按本期周收盘调仓单写入自选持仓，并清仓非目标持仓")
                }
                .frame(minHeight: 26)

                // 周频「少动」口径 + 最新每日观察（只读，不改变调仓单）
                HStack(spacing: 8) {
                    Text("仅周收盘调仓单可执行 · 其他日期只更新观察，不调仓")
                        .font(AppFont.detailSmall)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Spacer(minLength: 8)
                    if let obs = observation, obs.date != s.date {
                        Text("最新观察 \(obs.date)：\(targetSummary(obs))（不调仓）")
                            .font(AppFont.detailSmall)
                            .foregroundStyle(Sem.info)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }

                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(headline)
                        .font(AppFont.display(20))
                        .foregroundStyle(Tok.label)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Spacer(minLength: 8)
                    Text(syncedDay ? "已同步调仓单 \(s.date)" : "调仓单 \(s.date) 未同步")
                        .font(AppFont.detailSmall)
                        .foregroundStyle(syncedDay ? Sem.up : .secondary)
                }

                VStack(spacing: 0) {
                    HStack(spacing: Col.spacing) {
                        Text("标的").frame(maxWidth: .infinity, alignment: .leading)
                        Text("60日动量").frame(width: Col.momentum, alignment: .trailing)
                        Text("权重").frame(width: Col.weight, alignment: .trailing)
                        Text("参考价").frame(width: Col.price, alignment: .trailing)
                        Text("目标金额").frame(width: Col.targetAmount, alignment: .trailing)
                        Text("目标份数").frame(width: Col.targetShares, alignment: .trailing)
                        Text("持仓").frame(width: Col.heldShares, alignment: .trailing)
                        Text("持仓市值").frame(width: Col.heldValue, alignment: .trailing)
                        Text("操作").frame(width: Col.action, alignment: .center)
                    }
                    .font(TableMetrics.headerFont)
                    .foregroundStyle(TableMetrics.headerColor)
                    .frame(height: TableMetrics.headerHeight)
                    TableRule()

                    ForEach(Array(targetRows.enumerated()), id: \.offset) { idx, r in
                        rowView(r, capital: cap, pending: pending, enabled: actionable)
                        if idx < targetRows.count - 1 || !extraRows.isEmpty { TableRule() }
                    }
                    if !extraRows.isEmpty {
                        HStack {
                            Text("非目标持仓")
                                .font(AppFont.detailSmall)
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 0)
                        }
                        .frame(height: 24)
                        TableRule()
                        ForEach(Array(extraRows.enumerated()), id: \.offset) { idx, r in
                            rowView(r, capital: cap, pending: pending, enabled: actionable)
                            if idx < extraRows.count - 1 { TableRule() }
                        }
                    }
                }

                if cap > 0 && !plan.isEmpty {
                    let used = targetRows.reduce(0.0) { sum, r in
                        let sh = targetShares(weight: r.weight, price: r.refClose, capital: cap)
                        return sum + Double(sh) * r.refClose
                    }
                    HStack {
                        Spacer(minLength: 0)
                        Text("目标合计 ¥\(StockFmt.money(used)) · 余 ¥\(StockFmt.money(max(cap - used, 0)))")
                            .font(AppFont.detailSmall)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var capitalField: some View {
        HStack(spacing: 6) {
            Text("可用资金")
                .font(AppFont.detail)
                .foregroundStyle(.secondary)
                .fixedSize()
            HStack(spacing: 4) {
                Text("¥")
                    .font(AppFont.detail)
                    .foregroundStyle(.secondary)
                    .fixedSize()
                TextField("输入金额", text: $capitalText)
                    .textFieldStyle(.plain)
                    .font(AppFont.monoSmall)
                    .multilineTextAlignment(.trailing)
                    .focused($capitalFocused)
                    .frame(width: 84)
            }
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(Tok.sunken, in: RoundedRectangle(cornerRadius: 6))
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(capitalFocused ? Sem.accent : Tok.hairline, lineWidth: 1)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .layoutPriority(1)
    }

    private func headlineText(_ s: EtfRotationSignal) -> String {
        if !s.gateOn || s.picks.isEmpty { return "100% 国债ETF" }
        return s.picks.map(\.name).joined(separator: " · ")
    }

    @ViewBuilder
    private func rowView(_ r: RotationRow, capital: Double, pending: Bool, enabled: Bool) -> some View {
        let shares = r.isTarget ? targetShares(weight: r.weight, price: r.refClose, capital: capital) : 0
        let cost = Double(shares) * r.refClose
        let price = store.liveQuotes[r.code]?.currentPrice ?? r.refClose
        let marketValue = price * r.heldShares
        HStack(spacing: Col.spacing) {
            HStack(spacing: 6) {
                Text(r.code)
                    .font(AppFont.monoSmall)
                    .foregroundStyle(Tok.labelSecondary)
                Text(r.name)
                    .font(TableMetrics.rowFont)
                    .foregroundStyle(Tok.label)
                    .lineLimit(1)
                if r.isDefense {
                    Text("防守")
                        .font(AppFont.micro.weight(.semibold))
                        .foregroundStyle(Sem.info)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Tok.tint(Sem.info, .chip), in: Capsule())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(r.momentumPct.map { RotationFmt.pct($0) } ?? "—")
                .font(TableMetrics.rowNumericFont)
                .foregroundStyle(momentumColor(r.momentumPct))
                .frame(width: Col.momentum, alignment: .trailing)

            Text(r.isTarget ? RotationFmt.weight(r.weight) : "—")
                .font(TableMetrics.rowNumericFont)
                .foregroundStyle(Tok.label)
                .frame(width: Col.weight, alignment: .trailing)

            Text(r.refClose > 0 ? StockFmt.price(price, code: r.code) : "—")
                .font(TableMetrics.rowNumericFont)
                .foregroundStyle(.secondary)
                .frame(width: Col.price, alignment: .trailing)

            Text(r.isTarget && shares > 0 ? "¥\(StockFmt.money(cost))" : "—")
                .font(TableMetrics.rowNumericFont)
                .foregroundStyle(Tok.label)
                .frame(width: Col.targetAmount, alignment: .trailing)

            Text(shares > 0 ? "\(shares)" : "—")
                .font(TableMetrics.rowNumericFont)
                .foregroundStyle(Tok.label)
                .frame(width: Col.targetShares, alignment: .trailing)

            Text(r.holding != nil ? RotationFmt.shares(r.heldShares) : "—")
                .font(TableMetrics.rowNumericFont)
                .foregroundStyle(r.holding != nil ? Tok.label : Color.secondary)
                .frame(width: Col.heldShares, alignment: .trailing)

            Text(r.holding != nil ? "¥\(StockFmt.money(marketValue))" : "—")
                .font(TableMetrics.rowNumericFont)
                .foregroundStyle(.secondary)
                .frame(width: Col.heldValue, alignment: .trailing)
                .help(r.holding != nil ? "成本 ¥\(StockFmt.money(r.heldCost * r.heldShares))" : "")

            rowAction(r, shares: shares, price: r.refClose, pending: pending, enabled: enabled)
                .frame(width: Col.action, alignment: .center)
        }
        .frame(height: TableMetrics.rowHeight)
    }

    private func momentumColor(_ m: Double?) -> Color {
        guard let m else { return Color.secondary }
        return m >= 0 ? Sem.up : Sem.down
    }

    @ViewBuilder
    private func rowAction(_ r: RotationRow, shares: Int, price: Double,
                           pending: Bool, enabled: Bool) -> some View {
        if r.holding != nil {
            Button("清仓") {
                guard enabled, let sig = store.rotationLatest, sig.isWeeklyClose else { return }
                store.applyRotationHoldings(upserts: [], clears: [r.code],
                                            successMessage: "已清仓 \(r.name)")
            }
            .btnDanger()
            .controlSize(.mini)
            .disabled(pending || !enabled)
            .help(enabled ? "清仓并同步到自选持仓" : "仅周收盘调仓单可执行")
        } else {
            Button("建仓") {
                guard enabled, shares > 0, price > 0,
                      let sig = store.rotationLatest, sig.isWeeklyClose else { return }
                let u = WatchStore.HoldingUpsert(code: r.code, name: r.name,
                                                 cost: price, shares: Double(shares))
                store.applyRotationHoldings(upserts: [u], clears: [],
                                            successMessage: "已建仓 \(r.name) \(shares) 份")
            }
            .btnSecondary()
            .controlSize(.mini)
            .disabled(shares <= 0 || price <= 0 || pending || !enabled)
            .help(!enabled ? "仅周收盘调仓单可执行"
                  : (shares > 0 ? "按目标份数 \(shares) 写入自选持仓" : "输入可用资金后按目标份数建仓"))
        }
    }

    // MARK: - ② 市场状态

    private func marketCard(_ s: EtfRotationSignal) -> some View {
        let sigmaText: String = {
            guard let sigma = s.sigmaPct else { return "—" }
            return String(format: "%.1f%%", sigma)
        }()
        return Card("市场状态") {
            HStack(spacing: 8) {
                statusCell("闸门", s.gateOn ? "开" : "关", color: s.gateOn ? Sem.up : Sem.warn)
                statusCell("沪深300ETF", StockFmt.price(s.shClose, code: EtfRotationPool.benchmark.code))
                statusCell("MA120", StockFmt.price(s.shMA, code: EtfRotationPool.benchmark.code))
                statusCell("偏离", RotationFmt.pct(s.shGapPct, digits: 2),
                           color: s.shGapPct >= 0 ? Sem.up : Sem.down)
                statusCell("波动 σ", sigmaText)
                statusCell("股票仓位", RotationFmt.weight(s.equityWeight))
                statusCell("国债仓位", RotationFmt.weight(s.defenseWeight))
            }
        }
    }

    private func statusCell(_ label: String, _ value: String, color: Color? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value)
                .font(AppFont.numeric(AppFont.body.weight(.semibold)))
                .foregroundStyle(color ?? Tok.label)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(AppFont.detailSmall)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Tok.sunken, in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - ③ 历史回测

    private var backtestCard: some View {
        let feeText = store.rotationFeeSummary.isEmpty
            ? TradingFeeSettings.load().summaryText : store.rotationFeeSummary
        return Card("历史回测", subtitle: "2018-01-02 起 · 动态池 · \(feeText)") {
            if let bt = store.rotationBacktest {
                let m = bt.metrics
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        statusCell("年化收益", RotationFmt.pct(m.cagrPct),
                                   color: m.cagrPct >= 0 ? Sem.up : Sem.down)
                        statusCell("最大回撤", RotationFmt.pct(m.mddPct), color: Sem.down)
                        statusCell("年化波动", String(format: "%.1f%%", m.volPct))
                        statusCell("夏普", String(format: "%.2f", m.sharpe))
                        statusCell("换手/年", String(format: "%.1f", m.turnoverPerYear))
                        statusCell("累计收益", RotationFmt.pct(m.totalReturnPct),
                                   color: m.totalReturnPct >= 0 ? Sem.up : Sem.down)
                    }
                    RotationSparkline(points: bt.curve)
                        .frame(height: 92)
                    HStack(spacing: 8) {
                        Text("净值 1 → \(String(format: "%.2f", bt.curve.last?.nav ?? 1))")
                            .font(AppFont.detailSmall)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Text("\(m.totalWeeks) 周 · 闸门关闭 \(m.gateClosedWeeks) 周")
                            .font(AppFont.detailSmall)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Text("沪深300ETF：年化 \(RotationFmt.pct(m.benchmarkCagrPct)) · 回撤 \(RotationFmt.pct(m.benchmarkMddPct))")
                            .font(AppFont.detailSmall)
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 4) {
                        ForEach(m.yearly, id: \.year) { y in
                            VStack(spacing: 2) {
                                Text(y.year)
                                    .font(AppFont.micro)
                                    .foregroundStyle(.secondary)
                                Text(RotationFmt.pct(y.pct))
                                    .font(AppFont.detailSmall.weight(.semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(y.pct >= 0 ? Sem.up : Sem.down)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .background(Tok.sunken, in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                }
            } else if store.rotationBacktestLoading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("计算回测…")
                        .font(AppFont.body)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            } else {
                Text("暂无回测")
                    .font(AppFont.body)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - ④ 最近信号

    private var recentCard: some View {
        Card("最近周收盘信号") {
            if store.rotationRecent.isEmpty {
                Text("暂无")
                    .font(AppFont.body)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Text("信号日").frame(width: 82, alignment: .leading)
                        Text("闸门").frame(width: 40, alignment: .leading)
                        Text("目标持仓").frame(maxWidth: .infinity, alignment: .leading)
                        Text("股票仓位").frame(width: 62, alignment: .trailing)
                    }
                    .font(TableMetrics.headerFont)
                    .foregroundStyle(TableMetrics.headerColor)
                    .frame(height: TableMetrics.headerHeight)
                    TableRule()
                    ForEach(Array(store.rotationRecent.enumerated()), id: \.offset) { idx, item in
                        HStack(spacing: 8) {
                            Text(item.date)
                                .font(AppFont.monoSmall)
                                .foregroundStyle(Tok.labelSecondary)
                                .frame(width: 82, alignment: .leading)
                            Text(item.gateOn ? "开" : "关")
                                .font(AppFont.detail.weight(.semibold))
                                .foregroundStyle(item.gateOn ? Sem.up : Sem.warn)
                                .frame(width: 40, alignment: .leading)
                            Text(targetSummary(item))
                                .font(TableMetrics.rowFont)
                                .foregroundStyle(Tok.label)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(RotationFmt.weight(item.equityWeight))
                                .font(TableMetrics.rowNumericFont)
                                .foregroundStyle(Tok.label)
                                .frame(width: 62, alignment: .trailing)
                        }
                        .frame(height: TableMetrics.rowHeight)
                        if idx < store.rotationRecent.count - 1 { TableRule() }
                    }
                }
            }
        }
    }

    private func targetSummary(_ s: EtfRotationSignal) -> String {
        if !s.gateOn || s.picks.isEmpty { return "国债ETF 100%" }
        let names = s.picks.map { "\($0.name) \(RotationFmt.weight($0.weight))" }
            .joined(separator: " · ")
        if s.defenseWeight > 0 {
            return names + " · 国债ETF \(RotationFmt.weight(s.defenseWeight))"
        }
        return names
    }

    private func pill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(AppFont.detail.weight(.medium))
            .foregroundStyle(color)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Tok.tint(color, .chip), in: Capsule())
    }
}

// MARK: - 净值曲线

private struct RotationSparkline: View {
    let points: [EtfRotationBacktest.Point]

    var body: some View {
        Canvas { context, size in
            guard points.count > 1 else { return }
            let vals = points.map(\.nav)
            let lo = vals.min() ?? 0
            let hi = vals.max() ?? 1
            let span = max(hi - lo, 1e-9)
            var path = Path()
            for (i, p) in points.enumerated() {
                let x = size.width * CGFloat(i) / CGFloat(points.count - 1)
                let y = size.height * (1 - CGFloat((p.nav - lo) / span))
                if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
                else { path.addLine(to: CGPoint(x: x, y: y)) }
            }
            context.stroke(path, with: .color(Sem.brand), lineWidth: 1.5)
        }
        .padding(.horizontal, 2)
        .padding(.vertical, 4)
        .background(Tok.sunken, in: RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - 数字格式

private enum RotationFmt {
    /// 带符号百分数（涨跌方向靠 +/- 表达，颜色只是辅助）
    static func pct(_ v: Double, digits: Int = 1) -> String {
        String(format: "%+.\(digits)f%%", v)
    }

    static func weight(_ w: Double) -> String {
        let p = w * 100
        if p <= 0 { return "0%" }
        return p >= 10 ? String(format: "%.0f%%", p) : String(format: "%.1f%%", p)
    }

    static func shares(_ v: Double) -> String {
        if v == v.rounded() && abs(v) < 1e15 {
            return Int(v).formatted()
        }
        return StockFmt.exact(v)
    }
}

// MARK: - 预览

#Preview("ETF 轮动（真实库 · 禁网络）") {
    Store.shared.previewMode = true
    return EtfRotationView()
        .frame(width: 900, height: 680)
}