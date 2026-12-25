import SwiftUI
import SelectedCore

/// 新手引导的 UserDefaults 键（唯一来源）。
/// ⚠ 键名只出现一次：读写各写一份字面量，改名/拼错漂移不会让任何测试变红
///   （与 `AlertPause.defaultsKey` 同款）。
enum OnboardingFlag {
    static let defaultsKey = "onboardingCompleted"
}

// MARK: - 首次启动新手引导
// 触发：AppShellView 首次出现且 UserDefaults 无 onboardingCompleted 标记；
// 重看：设置页「关于」卡片入口。内容与 README/引擎口径一致，改口径时同步。

struct OnboardingSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0

    /// 共 4 步（TabView 索引 0~3）
    private static let pageCount = 4

    var body: some View {
        VStack(spacing: 0) {
            // 内容区：手动翻页（switch 而非 TabView —— macOS 下 TabView 对无标签页的布局行为不可控）；
            // 每页内容由 onboardingPage 内部 ScrollView 包裹，内容再多也只在页内滚动，
            // 绝不把底部圆点/按钮挤出窗口
            ZStack {
                switch page {
                case 0: welcomePage
                case 1: schedulePage
                case 2: rulesPage
                default: startPage
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // 底部：小圆点居中 + 按钮右侧（ZStack 叠放，圆点不受按钮有无影响真正居中）
            ZStack {
                HStack(spacing: 6) {
                    ForEach(0..<Self.pageCount, id: \.self) { i in
                        Circle()
                            .fill(i == page ? Sem.brand : Tok.stroke)
                            .frame(width: 7, height: 7)
                    }
                }
                HStack(spacing: 10) {
                    // ⚠ 「跳过」+ Escape（2026-10-16 审查 B6）：原先引导 4 页**只能一路点到底**，
                    //   连 `.cancelAction` 都没有 ⇒ 按 Escape 毫无反应。老手第一次打开就被锁在
                    //   一个必须点 4 次才能关掉的模态里，而它可能正开在 14:00 的盘中共。
                    if page < Self.pageCount - 1 {
                        Button("跳过引导") {
                            UserDefaults.standard.set(true, forKey: OnboardingFlag.defaultsKey)
                            dismiss()
                        }
                        .keyboardShortcut(.cancelAction)
                        .btnSecondary()
                    }
                    if page > 0 {
                        Button("上一步") { page -= 1 }
                            .btnSecondary()
                    }
                    Button(page == Self.pageCount - 1 ? "开始使用" : "下一步") {
                        if page == Self.pageCount - 1 {
                            UserDefaults.standard.set(true, forKey: OnboardingFlag.defaultsKey)
                            dismiss()
                        } else {
                            page += 1
                        }
                    }
                    .keyboardShortcut(.defaultAction)
                    .btnPrimary()
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .frame(width: 600, height: 520)
    }

    // MARK: 第 1 页 · 欢迎

    private var welcomePage: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "chart.line.uptrend.xyaxis")
                .font(AppFont.glyph(52))
                .foregroundStyle(Sem.brand)
            VStack(spacing: 8) {
                Text("Selected · 市场观察与 ETF 轮动").font(.title2.bold())
                Text("ETF 轮动、自选持仓、指标筛选与板块热度，集中在一个本地工作台")
                    .font(.callout).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 12) {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("周频 ETF 动量轮动").font(.callout.bold())
                        Text("每周按收盘信号给出目标持仓，核对后再按可用资金同步到自选持仓")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "clock.badge.checkmark").foregroundStyle(Sem.brand).frame(width: 24)
                }
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("本地存储 · 无云端账号").font(.callout.bold())
                        Text("行情直连公开数据源，数据保存在本机，无云端依赖")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "lock.shield").foregroundStyle(Sem.brand).frame(width: 24)
                }
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("菜单栏常驻 · 不值守").font(.callout.bold())
                        Text("到点自动抓取行情与信号，完成弹通知；关窗口不影响调度")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "menubar.rectangle").foregroundStyle(Sem.brand).frame(width: 24)
                }
            }
            .padding(.horizontal, 36)
            Spacer()
        }
        .padding(.top, 24)
    }

    // MARK: 第 2 页 · 每日节奏

    private var schedulePage: some View {
        onboardingPage("每天自动做什么", subtitle: "全部由调度器到点执行，生效时刻以侧栏「调度任务」为准") {
            VStack(alignment: .leading, spacing: 10) {
               ForEach(Array(Self.timeline.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .top, spacing: 12) {
                        Text(ScheduleTimes.shared.clock(item.key))
                            .font(.callout.bold().monospacedDigit())
                            .foregroundStyle(Sem.brand)
                            .frame(width: 52, alignment: .trailing)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).font(.callout.bold())
                            Text(item.detail).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(.vertical, 2)
                }
            }
            .padding(.horizontal, 8)
        }
    }

    /// 时刻不写死：只存任务 key + 文案，时刻在渲染时从 `ScheduleTimes.shared.clock(key)` 取。
    private static let timeline: [(key: String, title: String, detail: String)] = [
        ("boardheat", "板块热度", "汇总当日领涨板块与涨跌幅排名"),
        ("etfrot", "ETF 轮动", "每日更新数据，每周最后交易日收盘生成调仓单"),
        ("limitup", "涨停池", "记录涨停个股与连板高度"),
        ("indsnap", "指标快照", "落库全市场技术指标快照，供指标筛选使用"),
    ]

    // MARK: 第 3 页 · 轮动规则

    private var rulesPage: some View {
        onboardingPage("ETF 轮动怎么读", subtitle: "固定规则、不开放调参；每期只给一份目标持仓") {
            VStack(alignment: .leading, spacing: 12) {
                ruleRow("市场闸门", "沪深300ETF 收盘在 MA120 上方才开闸；否则 100% 国债ETF")
                Divider()
                ruleRow("动量排序", "动态股票 ETF 池按 60 日动量排名，取前 3 名等权")
                Divider()
                ruleRow("波动控仓", "股票仓位 = min(100%, 20% ÷ 近 20 日年化波动)，其余配国债ETF")
                Divider()
                ruleRow("执行口径", "每周最后一个交易日收盘出信号，下一交易日执行；其他日期只观察不调仓")
            }
            .padding(.horizontal, 8)
        }
    }

    private func ruleRow(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.callout.bold())
            Text(detail).font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: 第 4 页 · 开始使用

    private var startPage: some View {
        onboardingPage("开始之前", subtitle: "两件小事让体验完整") {
            VStack(alignment: .leading, spacing: 14) {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("允许通知").font(.callout.bold())
                        Text("定时任务完成、自选提醒都走系统通知；若刚才弹出的授权窗口点了拒绝，可到 系统设置 → 通知 中重新开启")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "bell.badge").foregroundStyle(Sem.brand).frame(width: 24)
                }
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("添加几只自选股").font(.callout.bold())
                        Text("自选页支持分组、手动持仓（成本/数量）与价格提醒，ETF 轮动目标持仓会自动同步到持仓列表")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "star.circle").foregroundStyle(Sem.brand).frame(width: 24)
                }
                Divider()
                Text("看板页每张卡片与右上角按钮都有悬停说明；侧栏可切换看板、自选、ETF 轮动、ETF 异动、指标筛选与板块热度。遇到问题先看「设置 → 数据 → 数据源自检」。")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 8)
        }
    }

    // MARK: 页面骨架

    private func onboardingPage<Content: View>(_ title: String, subtitle: String,
                                               @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title3.bold())
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 24)
            .padding(.top, 24)
            .padding(.bottom, 12)
            // 页内滚动：内容超出高度时在页内滚动，底部控件永远在窗口内
            ScrollView {
                content()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 8)
            }
        }
    }
}
