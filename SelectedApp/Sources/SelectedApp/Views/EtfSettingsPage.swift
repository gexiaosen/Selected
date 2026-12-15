import SwiftUI
import SelectedCore

/// 设置 › ETF 异动：参数的唯一编辑入口。
///
/// 页面上的「参数」按钮已撤（2026-12-15）：同一份阈值不留两处编辑 UI。
/// 监控清单仍留在 ETF 异动页（那是数据不是参数），本页只做开关与阈值。
struct EtfSettingsPage: View {
    @State private var draft = EtfSettings()
    @State private var holidayText = ""
    @State private var saved = false

    var body: some View {
        VStack(spacing: 14) {
            switchCard
            baselineCard
            volumeCard
            earlyCard
            poolCard
            footerCard
        }
        .onAppear { load() }
    }

    private func load() {
        draft = EtfStore.settings()
        holidayText = draft.holidays.joined(separator: ", ")
        saved = false
    }

    // MARK: - 开关

    private var switchCard: some View {
        Card("开关与通知", subtitle: "关掉总开关后不再采样、不生成新信号；历史仍可查") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 22) {
                    Toggle("开启盘中监测", isOn: $draft.enabled).toggleStyle(.switch)
                    Toggle("早期预警", isOn: $draft.earlyEnabled).toggleStyle(.switch)
                        .help("1 / 3 分钟短窗口先行报警；与「单只集中放量」互不牵连")
                    Toggle("单只集中放量", isOn: $draft.activityEnabled).toggleStyle(.switch)
                    Toggle("命中时发系统通知", isOn: $draft.notifyEnabled).toggleStyle(.switch)
                    Spacer(minLength: 0)
                }
                HStack(spacing: 24) {
                    numRow("每轮最多推早期预警", "条", value: intBinding($draft.notifyMaxEarly), digits: 0,
                           range: 0...10, help: "一次放量可能命中十几只，超过上限的不推通知（页面照常落库）")
                    numRow("每轮最多推单只确认", "条", value: intBinding($draft.notifyMaxSingle), digits: 0,
                           range: 0...10)
                }
                Text("采样固定 \(draft.sampleSeconds) 秒（与自选提醒同一节奏，放开会打穿公开接口的常规承受范围）。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    // MARK: - 基线

    private var baselineCard: some View {
        Card("基线", subtitle: "放量倍数的分母：同一时段、哪几天、怎么取代表值") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 24) {
                    numRow("基线天数", "交易日", value: intBinding($draft.baselineDays), digits: 0,
                           range: 5...20, help: "取最近多少个完整交易日做同时段基线；天数越少越灵敏、越易误报")
                    numRow("就绪门槛", "日", value: intBinding($draft.baselineMinDays), digits: 0,
                           range: 3...20, help: "少于这个天数一律显示「数据不足」，不硬判方向")
                    numRow("过期天数", "自然日", value: intBinding($draft.baselineStaleDays), digits: 0,
                           range: 3...60, help: "最后一个基线日距今天超过这个天数就停判")
                }
                HStack(spacing: 10) {
                    Text("统计口径").font(AppFont.bodySmall).foregroundStyle(.secondary)
                    Picker("", selection: $draft.baselineStat) {
                        ForEach(EtfBaselineStat.allCases, id: \.self) { s in
                            Text(s.title).tag(s)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 210)
                    Text(draft.baselineStat.note)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                Text("中位数会忽略「前几天也放过量」的那一天；换成均值时倍数整体变小，门槛要相应下调。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    // MARK: - 量价

    private var volumeCard: some View {
        Card("量与方向", subtitle: "标准窗口 \(draft.windowMinutes) 分钟；倍数 = 窗口成交额 ÷ 同时段历史代表值") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 24) {
                    numRow("窗口长度", "分钟", value: intBinding($draft.windowMinutes), digits: 0, range: 1...15)
                    numRow("放量门槛", "倍", value: $draft.volumeRatio, digits: 2,
                           help: "中位数基线下建议 2.5 倍起；改回均值口径时下调到 1.8 左右")
                    numRow("方向差额门槛", "%", value: percentBinding($draft.imbalance), digits: 0,
                           help: "|外盘−内盘| ÷ 合计；低于它视为方向不明")
                }
                HStack(spacing: 24) {
                    numRow("单只确认倍数", "倍", value: $draft.activityVolumeRatio, digits: 2,
                           help: "与上面的放量门槛默认对齐，避免两套口径打架")
                    numRow("单只确认成交额", "亿元", value: $draft.activityMinYi, digits: 1,
                           help: "绝对额，只能当「够大才算数」的下限")
                    numRow("连续确认", "个新分钟", value: intBinding($draft.confirmMinutes), digits: 0, range: 1...5)
                }
                HStack(spacing: 24) {
                    numRow("同类冷却", "分钟", value: intBinding($draft.cooldownMinutes), digits: 0, range: 1...120,
                           help: "同一标的同方向族在这个窗口内只记一次")
                    numRow("行情新鲜度", "秒", value: intBinding($draft.freshSeconds), digits: 0, range: 10...600,
                           help: "默认 30 秒（5 秒采样的 6 倍）；超过它窗口不判定")
                    numRow("窗口容差", "秒", value: intBinding($draft.windowToleranceSeconds), digits: 0, range: 15...180,
                           help: "找不到这个容差内的窗口起点时，本轮窗口作废")
                }
                HStack(spacing: 24) {
                    numRow("断档阈值", "秒", value: intBinding($draft.holeSeconds), digits: 0, range: 30...300,
                           help: "相邻两笔间隔超过它就视为断档，窗口重新计时")
                    Spacer(minLength: 0)
                    Spacer(minLength: 0)
                }
            }
        }
    }

    // MARK: - 早期

    private var earlyCard: some View {
        Card("早期预警", subtitle: "比例是主判据，绝对金额只做「别把几百万当异动」的下限保护") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 24) {
                    numRow("1 分钟 · 倍数", "倍", value: $draft.earlyVolumeRatio, digits: 1,
                           help: "相对同时段基线；小 ETF 也能按自己的常态放大来判")
                    numRow("1 分钟 · 金额下限", "亿元", value: $draft.earlyMinYi, digits: 2)
                    numRow("去重窗口", "分钟", value: intBinding($draft.earlyDedupMinutes), digits: 0, range: 5...240,
                           help: "同一标的同一分钟只报一次")
                }
                HStack(spacing: 24) {
                    numRow("3 分钟 · 倍数", "倍", value: $draft.early3VolumeRatio, digits: 1)
                    numRow("3 分钟 · 金额下限", "亿元", value: $draft.early3MinYi, digits: 2)
                    Spacer(minLength: 0)
                }
            }
        }
    }

    // MARK: - 全池

    private var poolCard: some View {
        Card("全池共振", subtitle: "广度按指数类别去重：同一指数三只基金只算一票") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 24) {
                    numRow("命中只数门槛", "只", value: intBinding($draft.minHitCount), digits: 0, range: 1...30,
                           help: "全池里至少多少只突破放量门槛；池子小于这个数时按池子规模收敛")
                    numRow("有效覆盖门槛", "%", value: percentBinding($draft.minCoverage), digits: 0,
                           help: "有完整量价窗口的重点 ETF 占比")
                    numRow("共振广度门槛", "%", value: percentBinding($draft.minBreadth), digits: 0,
                           help: "命中放量的「指数类别」占比")
                }
                HStack(spacing: 24) {
                    numRow("命中金额下限", "亿元", value: $draft.minWindowYi, digits: 2,
                           help: "低于它的标的即使倍数达标也不算「命中放量」；同时作全池总额兜底")
                    Spacer(minLength: 0)
                    Spacer(minLength: 0)
                }
            }
        }
    }

    // MARK: - 休市日与保存

    private var footerCard: some View {
        Card("休市日与保存") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Text("休市日").font(AppFont.bodySmall).foregroundStyle(.secondary)
                    TextField("2026-10-01, 2026-10-02", text: $holidayText)
                        .textFieldStyle(.roundedBorder)
                        .font(AppFont.bodySmall)
                    Text("除周末外的手工休市日，逗号分隔")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                HStack(spacing: 10) {
                    Button("恢复出厂参数") {
                        draft = EtfSettings()
                        holidayText = ""
                        saved = false
                    }
                    .btnSecondary()
                    .help("只改这一页的草稿，点「保存」才生效")
                    Text("监控清单在「ETF 异动」页右上角「清单」里管理。")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    Spacer()
                    if saved {
                        Label("已保存，立即生效", systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(Sem.info)
                    }
                    Button("保存") { save() }
                        .btnPrimary()
                }
            }
        }
    }

    private func save() {
        draft.holidays = holidayText
            .split(whereSeparator: { $0 == "," || $0 == "，" || $0 == " " })
            .map(String.init)
            .filter { $0.count == 10 }
        EtfStore.saveSettings(draft)
        EtfMonitor.shared.reloadConfig()
        draft = EtfStore.settings()
        holidayText = draft.holidays.joined(separator: ", ")
        saved = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            saved = false
        }
    }

    // MARK: - 控件

    private func numRow(_ title: String, _ unit: String, value: Binding<Double>,
                        digits: Int, range: ClosedRange<Int>? = nil,
                        help: String = "") -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(AppFont.bodySmall)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .help(help)
            Spacer(minLength: 6)
            TextField("", value: value, format: .number.precision(.fractionLength(digits)))
                .textFieldStyle(.roundedBorder)
                .frame(width: 66)
                .multilineTextAlignment(.trailing)
            Text(unit)
                .font(AppFont.detailSmall)
                .foregroundStyle(.secondary)
                .frame(width: 40, alignment: .leading)
        }
        .frame(maxWidth: .infinity)
    }

    /// 百分比口径：模型里存 0–1，界面显示 0–100（避免用户按 0.12 填成 0.0012）
    private func percentBinding(_ value: Binding<Double>) -> Binding<Double> {
        Binding(get: { value.wrappedValue * 100 },
                set: { value.wrappedValue = $0 / 100 })
    }

    private func intBinding(_ value: Binding<Int>) -> Binding<Double> {
        Binding(get: { Double(value.wrappedValue) },
                set: { value.wrappedValue = Int($0.rounded()) })
    }
}