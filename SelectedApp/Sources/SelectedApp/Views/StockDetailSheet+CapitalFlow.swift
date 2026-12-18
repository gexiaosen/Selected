import SwiftUI
import SwiftTradingView
import SelectedCore

// MARK: - 详情页卡片（二）：资金流向

extension StockDetailSheet {
    // MARK: 资金流向

    /// 资金流向：**主力资金最近在进还是在出**。
    ///
    /// ⚠ **只展示、不参与评分**（见 `FundFlowSource` 文件头与
    /// `docs/specs/README.md`）。
    /// 与筹码分布的区别：筹码是纯计算的派生量（可随时从日K重算，故不落库），
    /// 资金流是**外部时点数据**（今天不记下来就永久取不回）→ 必须落库。
    ///
    /// ## 口径（必须写在界面上）
    ///
    /// 展示的是 **`r0_net`（主力净额 = 超大单 + 大单）**，**不是** `netamount`（总净流入）。
    /// 两个字段实测都存在且含义不同，混用会让"主力"二字失去意义。
    ///
    /// ## 数据从哪来
    ///
    /// 先读库（收盘后调度任务每天写一行），库里不足 `defaultHistoryDays` 天时
    /// **回源一次并落库**。所以首次打开某只票会等一次网络（约 1MB，见 `loadFundFlow`），
    /// 之后都走库（毫秒级）。
    @ViewBuilder
    var fundFlowCard: some View {
        // 非 `securities` 里的标的（ETF / 指数 / 搜索到的冷门代码）不显示这张卡：
        // `stock_fund_flows` 的口径是「A 股个股」，见 `FundFlowStore.isKnownStock`。
        // 用 `EmptyView` 而不是"显示一张空卡"—— 后者会让用户以为"这只票没有资金流"，
        // 而真相是"这张表不装这类标的"。
        if !fundFlowUnsupported { fundFlowCardBody }
    }

    private var fundFlowCardBody: some View {
        Card("资金流向", subtitle: fundFlowSubtitle) {
            if let s = FundFlowStats.summarize(fundFlow) {
                VStack(alignment: .leading, spacing: 9) {
                    fundFlowBars(fundFlow)
                    HStack(spacing: 14) {
                        flowCell("最近一日", StockFmt.signedFlow(s.latestMainNet),
                                 (s.latestMainNet ?? 0) >= 0)
                        flowCell("近 \(s.days) 日累计", StockFmt.signedFlow(s.sumMainNet), s.isNetInflow)
                        flowCell("净流入天数", "\(s.inflowDays) / \(s.days)", s.inflowRatio >= 0.5)
                        flowCell("最近连续流入",
                                 s.consecutiveInflow > 0 ? "\(s.consecutiveInflow) 天" : "—",
                                 s.consecutiveInflow > 0)
                    }
                    CaliberTip(text: "主力净额 = 超大单 + 大单（新浪 r0_net），单位元 · 只展示，不参与评分",
                               title: "资金流口径")
                }
            } else if fundFlowLoading {
                // 骨架用与数字块**逐行等高**的占位，避免加载完成时跳动（与 chipCard 同款）
                VStack(alignment: .leading, spacing: 9) {
                    RoundedRectangle(cornerRadius: 4).fill(Tok.skeleton).frame(height: 32)
                    RoundedRectangle(cornerRadius: 4).fill(Tok.skeleton).frame(height: 30)
                }
            } else {
                Text("暂无资金流数据 · 收盘后自动抓取（每只票需先有至少一个交易日的记录）")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// 逐日主力净额迷你柱：红 = 净流入、绿 = 净流出（A股惯例），高度按绝对值归一。
    private func fundFlowBars(_ pts: [FundFlowPoint]) -> some View {
        // ⚠ 归一化基准取**绝对值最大值**而不是最大值：全为流出时用最大值（负数）做分母
        //   会让所有柱子高度变负 → 画面空白，而且不报错。
        let peak = max(pts.map { abs($0.mainNet) }.max() ?? 0, 1)
        return HStack(alignment: .bottom, spacing: 2) {
            ForEach(pts, id: \.date) { p in
                Capsule()
                    .fill(p.mainNet >= 0 ? Tok.tint(Sem.up, .strong) : Tok.tint(Sem.down, .strong))
                    .frame(width: 5, height: max(2, 30 * abs(p.mainNet) / peak))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 32, alignment: .bottom)
        .help("从左到右：由早到晚")
    }

    /// ⚠ 收敛到 `MetricCell`：`positive` 就是它的 `valueColor`。
    func flowCell(_ label: String, _ value: String, _ positive: Bool) -> some View {
        MetricCell(label: label, value: value, valueColor: positive ? Sem.up : Sem.down)
    }

    private var fundFlowSubtitle: String {
        guard let s = FundFlowStats.summarize(fundFlow) else { return "" }
        return "近 \(s.days) 个交易日 · 截至 \(s.latestDate ?? "—")"
    }

    /// 读资金流：**库优先**，不足则回源一次并落库。
    ///
    /// ⚠ 回源必须在后台：新浪这个端点**忽略 `num`**（实测 `num=1`/`5`/`20` 都返回
    /// 4017 行 / 1,092,141 字节 ≈ 全部历史），一次就是 1MB，放主线程会卡住整个窗口。
    ///
    /// ⚠ 落库失败**不影响展示**（只是下次还要再下一次），所以 catch 后仍用 `fetched` ——
    /// 用户看得到数据，比"因为写库失败所以什么都不显示"合理。
    func loadFundFlow() async {
        fundFlowLoading = true
        // 口径闸门：只有 `securities` 里的 A 股个股才进这张表（详情页对任何代码都能打开，
        // 但 ETF / 指数不该被写进「个股资金流」）。与 `FundFlowJob` 用同一个全集。
        guard FundFlowStore.isKnownStock(code) else {
            fundFlowUnsupported = true
            fundFlow = []
            fundFlowLoading = false
            return
        }
        fundFlowUnsupported = false
        let days = FundFlowSource.defaultHistoryDays
        let cached = FundFlowStore.history(code: code, days: days)
        if cached.count >= days {
            fundFlow = cached
            fundFlowLoading = false
            return
        }
        let fetched = await Task.detached(priority: .utility) {
            FundFlowSource.fetchHistory(code: code, days: days)
        }.value
        guard !Task.isCancelled else { return }
        if !fetched.isEmpty {
            do { try FundFlowStore.save(fetched) }
            catch { NSLog("[ERROR] 资金流回填落库失败（%@）：%@", code, String(describing: error)) }
            fundFlow = Array(fetched.suffix(days))
        } else {
            fundFlow = cached
        }
        fundFlowLoading = false
    }

    func miniBadge(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(AppFont.micro.weight(.semibold))
            .padding(.horizontal, 4).padding(.vertical, 1)
            .background(Tok.tint(color), in: RoundedRectangle(cornerRadius: 4))
            .foregroundStyle(color)
    }
}
