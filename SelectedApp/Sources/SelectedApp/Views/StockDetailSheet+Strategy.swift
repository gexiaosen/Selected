import SwiftUI
import SwiftTradingView
import SelectedCore

// MARK: - 个股详情：图表首帧遮罩

extension StockDetailSheet {
    /// 详情页各卡共用日K集：只剔"全零占位 bar"，不剔盘中那根未完成的。
    var dailyBars: [KLineItem] {
        KLinePatterns.dropUnformedTail(dailyKline)
    }

    /// 只读查询：原生取数 + 计算（与「次日区间」弹窗共用同一入口）。
    func loadForecast() async {
        fcLoading = true
        fcError = nil
        fc = nil
        let out = await ForecastEngine.fetchAndForecast(code: code, name: stockName)
        guard !Task.isCancelled else { return }
        guard let out else {
            fcLoading = false
            fcError = "\(code) 的日K线取数失败（数据源异常或代码无效）"
            return
        }
        fcLoading = false
        if out.status == "insufficient_data" {
            fcError = out.dataError.isEmpty ? "-" : out.dataError
            return
        }
        fc = out
    }

    // MARK: - 图表首帧遮罩（防「打开/切周期时画面整段跳」）

/// 图表**首帧遮住**：库的 `scrollViewProxy.didSet` 会 `scrollTo("chartEnd", anchor: .trailing)`，
/// 而那是**首帧之后**才生效的滚动 —— 若那一帧可见，画面会从"最早一根"整段跳到最新一根。
///
/// ## ⚠ 遮罩状态必须放在**这个子视图**里
///
/// 若状态挂在页面（`StockDetailSheet`）的 `@State` 上，会**跨图表重建存活**：
/// 切周期时 `.id(period)` 造出**新图表**，而旧状态仍是上一张图的 `true`
/// ⇒ 新图**第一帧就是可见的**（且此时库还没滚到最右）⇒ 用户看到跳动。
/// ⇒ 把状态搬进子视图、`.id(period)` 放在**它外面** ⇒ 每次重建自动从"隐藏"起步。
///
/// ⚠ 与"数据变化"无关：prepend 更早历史（`kline` 变长）**不会**重建本视图 ⇒ 不会重新遮罩
///   （若把 `id` 挂到 `kline.count` 上，加载更早历史时图表会闪一下 —— 那正是别这么写的原因）。
/// ⚠ 这是**遮盖**不是根治（根治要改 vendored 库，仓库明确不 fork 它）—— 用户可见效果等价。
private struct ChartFirstFrameMask<Content: View>: View {
    @ViewBuilder var content: Content
    @State private var painted = false

    var body: some View {
        content
            .opacity(painted ? 1 : 0)
            .task {
                painted = false
                // 让出一帧：等 ScrollView 完成首次布局、库的 onAppear 把 scrollTo 跑完。
                // 120ms ≈ 3~4 帧（实测库的滚动在图表出现后 ~30ms 落地），留够余量更稳。
                await Task.yield()
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled else { return }
                painted = true
            }
    }
}

    // ⚠ 初蜡烛宽度**写死 8**（`kLineInitialCandleWidth`），**别改成"正好铺满视口"** ——
    //   铺满 ⇒ 内容没有滚动空间 ⇒ ScrollView 的 `scrollOffset` 初始就是 0（最左）
    //   ⇒ 触发库里「拖到最左自动加载更早历史」（`scrollOffset <= step * 3`）⇒ 不断追加根数、
    //   蜡烛宽度被越压越小 ⇒ 画面明显跳。写死 8 让内容远宽于视口 ⇒ 有滚动空间 ⇒
    //   库的 `scrollTo("chartEnd")` 把偏移贴到最右（≠ 0），不会误触发；
    //   首帧那一下滚动位移由 `ChartFirstFrameMask` 的 opacity 遮罩处理。
    //   ⚠ 判据：**"让内容正好铺满"这类尺寸优化，会改变"有没有滚动空间"这个隐含前提** ——
    //     而依赖"滚动位置"的逻辑会因此被误触发。改任何"初始尺寸"之前，先问：有谁在读滚动偏移？

    /// 图表右上角的降级标注（数据源/口径差异必须让人看得见）
    private var chartSourceNote: String {
        if period == .fiveDay { return "五日分时 · 东方财富" }
        if period == .minute {
            if historyDate != nil { return "历史分时 · 腾讯" }
            return chartMinuteFallback ? "东财分时兜底" : ""
        }
        // 文案跟着**实际走的那条链路**：同花顺是前复权（只是根数少）、新浪是不复权（有除权跳空），
        // 两条共用一句"不复权"会把前者说错。
        switch chartKLineSource {
        case .ths: return "同花顺兜底·前复权"
        case .sina: return chartKLineAdjusted ? "" : "新浪兜底·不复权"
        case .tencent, .eastmoney, nil: return ""
        }
    }

    var chartCard: some View {
        // 用主页面同款 Card 承载（tab 承担标题职责，故不再重复标题）
        Card {
        VStack(spacing: 10) {
            // 周期切换：分时/五日/日K/周K/月K/年K/120/60/30/15/5/1 分全量（横向滚动，640 宽可全选）
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(KLinePeriod.allCases, id: \.rawValue) { p in
                        Button {
                            period = p
                            // ⚠ 切周期会重建图表（`.id(period)`），库随即在首帧报一次「偏移≈0」
                            //   → 必须**同步上锁**（`rearmLoadEarlier` 把 `allowLoadEarlier` 置 false）。
                            //   ⚠ 别只靠 `.onChange(of: period)`：那个 handler 在重建那一帧之后才跑，
                            //     库的回调可能抢在前面 ⇒ 白拉一页。
                            rearmLoadEarlier()
                        } label: {
                            // ⚠ padding / background 必须挂在 **label 里面**：挂到 Button 外面时
                            //   胶囊的色块只是"画在按钮外面"，命中区仍只有文字 ⇒ 要点正中才生效
                            //   （2026-11-02 他实测反馈"可点击范围只有文字"）。
                            //   收口写法与 `ParamsCenterView` 的域导航一致：内容 → padding → 底色 → contentShape。
                            Text(p.displayName)
                                .font(AppFont.detail.weight(.medium))
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(
                                    period == p ? AnyShapeStyle(Sem.brand) : AnyShapeStyle(Tok.chip),
                                    in: RoundedRectangle(cornerRadius: 6)
                                )
                                .foregroundStyle(period == p ? Tok.onAccent : .secondary)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            HStack(spacing: 8) {
                if !period.isTrend {
                    Picker("复权", selection: $klineAdjust) {
                        ForEach(KLineAdjust.allCases) { a in
                            Text(a.displayName).tag(a)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(width: 92)
                    .help("复权口径：不复权 / 前复权 / 后复权")

                    Button {
                        showBoll.toggle()
                    } label: {
                        Text("BOLL")
                            .font(AppFont.detail.weight(.medium))
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(showBoll ? AnyShapeStyle(Sem.brand) : AnyShapeStyle(Tok.chip),
                                        in: RoundedRectangle(cornerRadius: 6))
                            .foregroundStyle(showBoll ? Tok.onAccent : .secondary)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(showBoll ? "关闭 BOLL(20,2) 布林带" : "叠加 BOLL(20,2) 布林带")
                }
                Spacer(minLength: 0)
                // 分时历史切换：‹ › 逐交易日翻（跳过周末 / 非交易日），可回今日；历史日可逐点回放。
                // 只在分时周期出现（K 线周期有自己的分页历史）。
                if period == .minute {
                    Divider().frame(height: 14)
                        .padding(.horizontal, 4)
                    Button {
                        beginHistoryStep(-1)
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .btnIcon()
                    .disabled(chartLoading)
                    .help("上一交易日分时")

                    Text(historyDate ?? "今日实时")
                        .font(AppFont.detail.monospacedDigit())
                        .foregroundStyle(historyDate == nil ? Tok.labelSecondary : Tok.label)
                        .frame(minWidth: 72, alignment: .center)

                    Button {
                        beginHistoryStep(1)
                    } label: {
                        Image(systemName: "chevron.right")
                    }
                    .btnIcon()
                    .disabled(chartLoading || historyDate == nil)
                    .help("下一交易日（到今日则回到实时）")

                    if historyDate != nil {
                        Button("回今日") { backToTodayMinute() }
                            .btnSecondary()
                            .controlSize(.mini)
                            .disabled(chartLoading)
                            .help("回到当日实时分时")
                        Button(historyReplayPlaying ? "停止" : "回放") {
                            toggleHistoryReplay()
                        }
                        .btnSecondary()
                        .controlSize(.mini)
                        .disabled(chartLoading)
                        .help(historyReplayPlaying ? "停止回放并显示全天" : "从 09:30 起逐分钟回放该日分时")
                    }
                }
                // 数据源降级如实标注（口径差异必须让人看得见）：
                // · 分时 → 东财兜底 / 历史分时；· K 线 → 新浪不复权兜底
                if !chartSourceNote.isEmpty || chartLoading {
                    Text(chartLoading ? "加载中…" : chartSourceNote)
                        .font(.caption2).foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            // 均线选择：市面常用 MA5 / MA10 / MA20 / MA60 / MA120 / MA250，勾选显示、取消隐藏。
            // 只影响 K 线周期（分时/五日不画均线）；偏好持久化到 `chart.maPeriods`。
            if !period.isTrend {
                HStack(spacing: 6) {
                    Text("均线")
                        .font(AppFont.detail)
                        .foregroundStyle(.secondary)
                    ForEach(KLineMA.allCases) { ma in
                        let on = selectedMAs.contains(ma)
                        Button {
                            toggleMA(ma)
                        } label: {
                            Text(ma.title)
                                .font(AppFont.detail.weight(.medium))
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(on ? AnyShapeStyle(Sem.brand) : AnyShapeStyle(Tok.chip),
                                            in: RoundedRectangle(cornerRadius: 6))
                                .foregroundStyle(on ? Tok.onAccent : .secondary)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(on ? "点击隐藏 \(ma.title) 均线" : "点击显示 \(ma.title) 均线")
                    }
                    Spacer(minLength: 0)
                }
            }

            // 图表 + 右侧盘口列。⚠ `chartWidth` 量的是**图表那一侧**：
            //   加了 168pt 的右列之后，整行宽度与图表可视宽度不再相等，
            //   所以测量点必须留在 `chartBody` 上（移到外层会让首帧按错的宽度画一版）。
            HStack(alignment: .top, spacing: 12) {
                chartBody
                    .frame(maxWidth: .infinity)
                    // ⚠ 测量点跟着图表那一侧走：`chartWidth == 0` 前不渲染图表（见 `chartBody`），
                    //   挂到整行会让"右列宽度"混进图表宽度里。
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { chartWidth = $0 }
                if bookColumnVisible { orderBookColumn }
            }
        }
        }
    }

    /// 切换一根均线的显示状态并持久化（取消全部也允许：只显示蜡烛）。
    func toggleMA(_ ma: KLineMA) {
        if let idx = selectedMAs.firstIndex(of: ma) {
            selectedMAs.remove(at: idx)
        } else {
            selectedMAs = KLineMA.normalize(selectedMAs.map(\.rawValue) + [ma.rawValue])
        }
        UserDefaults.standard.set(selectedMAs.map(\.rawValue), forKey: KLineMA.defaultsKey)
    }

    /// 图表本体（骨架 / 错误 / 图表三态，高度一律 340，互切不位移）
    @ViewBuilder
    private var chartBody: some View {
        // ⚠ `chartWidth == 0` 也走骨架屏：宽度还没量到就渲染图表，库会先按错的宽度画一版、
        //   布局完成后才被修正 → 视觉跳一下。多等一帧换"一次画对、不跳"。
        if chartLoading || chartWidth == 0 {
            // 骨架屏占位（项目约定不用全屏 spinner：它会让整块区域"消失"而不是"即将出现"）
            // ⚠ 高度必须与下方图表的 `.frame(height: 340)` **一致** ——
            //   不一致时切到图表整块内容会位移，看起来也是"跳一下"
            RoundedRectangle(cornerRadius: 8)
                .fill(Tok.skeleton)
                .frame(maxWidth: .infinity, minHeight: 340)
                .overlay(ProgressView().controlSize(.small))
        } else if let msg = chartError {
            VStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.title2).foregroundStyle(Sem.warn)
                Text(msg).font(.caption).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("重试") { reloadToken += 1 }
                    .btnSecondary()
            }
            // ⚠ 高度与骨架屏 / 图表保持一致（340），避免三种状态互切时内容位移
            .frame(maxWidth: .infinity, minHeight: 340)
        } else {
            ChartFirstFrameMask {
                StockKLineChart(items: kline, minute: minute, period: period, code: code,
                            previousClose: chartPreviousClose,
                            hasMoreEarlier: hasMoreHistory,
                            // 分时的 240 槽要按实测图表宽铺满（右侧盘口列会把它挤窄）
                            chartWidth: chartWidth,
                            showBoll: !period.isTrend && showBoll,
                            selectedMAs: selectedMAs,
                            // ⚠ 必须挡住首帧的误触发（首帧 `scrollOffset` 必然是 0，
                            //   完整原因见 `allowLoadEarlier` 的注释）
                            onLoadEarlier: {
                                guard allowLoadEarlier else { return }
                                // ⚠ 句柄收口，详情页消失时取消（onDisappear 里 cancel；`loadEarlierHistory` 内也有取消检查）
                                loadEarlierTask = Task { await loadEarlierHistory() }
                            })
                    .frame(height: 340)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            // 切换周期 / 复权口径时重建图表：缩放级别回到首屏口径、画面停在最新一段
            // （否则库内滚动偏移会沿用上一周期的位置，可能出现"停在历史中段"）
            // ⚠ `.id` 只含「数据口径」(`period|adjust`)，**绝不含 showBoll / selectedMAs**：
            //   叠加层开关只改 primaryContent，应该原地重绘；若把 showBoll 放进 id，
            //   点 BOLL 会重建整张图，ScrollViewReader 首帧贴右可能落空 → 画面跳回最左（2024 年）。
            // ⚠ `.id` 必须放在 `ChartFirstFrameMask` **外面** ——
            //   遮罩状态在子视图里，靠这次重建归位（见该类型注释）。
            .id("\(period.rawValue)|\(klineAdjust.rawValue)")
        }
    }
}
