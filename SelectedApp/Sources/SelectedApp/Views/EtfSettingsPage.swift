import SwiftUI
import SelectedCore

/// 设置 › ETF 异动：参数的唯一编辑入口。
///
/// 页面只保留开关与最常调的 4 个阈值；其余细项折叠在「高级参数」里。
/// 布局固定两列，避免设置窗口默认宽度下多列数字输入框互相挤压或截断标签。
struct EtfSettingsPage: View {
    /// 展开状态由 `SettingsView` 持有：切换设置分类后返回仍保留现场；
    /// `FitScrollView` 的单视图树会随展开状态重新查询自然高度。
    @Binding var showAdvanced: Bool
    @State private var draft = EtfSettings()
    @State private var holidayText = ""
    @State private var saved = false

    private let columns = [
        GridItem(.flexible(minimum: 160), spacing: 20, alignment: .leading),
        GridItem(.flexible(minimum: 160), spacing: 20, alignment: .leading),
    ]

    var body: some View {
        VStack(spacing: 14) {
            switchCard
            coreCard
            advancedCard
            saveBar
        }
        .onAppear { load() }
    }

    private func load() {
        Task {
            let value = await Task.detached(priority: .userInitiated) {
                EtfStore.settings()
            }.value
            guard !Task.isCancelled else { return }
            draft = value
            holidayText = value.holidays.joined(separator: ", ")
            saved = false
        }
    }

    // MARK: - 开关

    private var switchCard: some View {
        Card("开关") {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
                Toggle("盘中监测", isOn: $draft.enabled)
                    .toggleStyle(.switch)
                Toggle("系统通知", isOn: $draft.notifyEnabled)
                    .toggleStyle(.switch)
                Toggle("早期预警", isOn: $draft.earlyEnabled)
                    .toggleStyle(.switch)
                    .help("1 / 3 分钟短窗口先行提示")
                Toggle("单只集中放量", isOn: $draft.activityEnabled)
                    .toggleStyle(.switch)
                    .help("标准窗口内单只 ETF 明显放量并确认方向")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - 核心阈值

    private var coreCard: some View {
        Card("核心阈值") {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
                field("放量门槛", "倍", value: $draft.volumeRatio, digits: 2)
                field("方向差额", "%", value: percentBinding($draft.imbalance), digits: 0)
                field("1 分钟倍数", "倍", value: $draft.earlyVolumeRatio, digits: 1)
                field("3 分钟倍数", "倍", value: $draft.early3VolumeRatio, digits: 1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - 高级参数

    private var advancedCard: some View {
        Card("高级参数") {
            DisclosureGroup(isExpanded: $showAdvanced) {
                VStack(alignment: .leading, spacing: 14) {
                    advancedGroup("基线") {
                        LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
                            field("基线天数", "交易日", value: intBinding($draft.baselineDays), digits: 0)
                            field("窗口长度", "分钟", value: intBinding($draft.windowMinutes), digits: 0)
                        }
                        HStack(spacing: 10) {
                            Text("统计口径")
                                .font(AppFont.bodySmall)
                                .foregroundStyle(.secondary)
                            Picker("", selection: $draft.baselineStat) {
                                ForEach(EtfBaselineStat.allCases, id: \.self) { s in
                                    Text(s.title).tag(s)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .frame(maxWidth: 240)
                            Spacer(minLength: 0)
                        }
                    }
                    Divider()
                    advancedGroup("确认与冷却") {
                        LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
                            field("单只确认倍数", "倍", value: $draft.activityVolumeRatio, digits: 2)
                            field("单只成交额", "亿元", value: $draft.activityMinYi, digits: 1)
                            field("连续确认", "分钟", value: intBinding($draft.confirmMinutes), digits: 0)
                            field("同类冷却", "分钟", value: intBinding($draft.cooldownMinutes), digits: 0)
                        }
                    }
                    Divider()
                    advancedGroup("全池共振") {
                        LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
                            field("命中只数", "只", value: intBinding($draft.minHitCount), digits: 0)
                            field("广度门槛", "%", value: percentBinding($draft.minBreadth), digits: 0)
                        }
                    }
                    Divider()
                    advancedGroup("休市日") {
                        TextField("2026-10-01, 2026-10-02", text: $holidayText)
                            .textFieldStyle(.roundedBorder)
                            .font(AppFont.bodySmall)
                    }
                }
                .padding(.top, 10)
            } label: {
                Text("基线 · 窗口 · 全池 · 休市日")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func advancedGroup<Content: View>(_ title: String,
                                              @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            content()
        }
    }

    // MARK: - 保存

    private var saveBar: some View {
        HStack(spacing: 10) {
            Button("恢复默认") {
                draft = EtfSettings()
                holidayText = ""
                saved = false
            }
            .btnSecondary()
            Spacer()
            if saved {
                Label("已保存", systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(Sem.info)
            }
            Button("保存") { save() }
                .btnPrimary()
        }
        .padding(.horizontal, 2)
        .padding(.top, 2)
    }

    private func save() {
        draft.holidays = holidayText
            .split(whereSeparator: { $0 == "," || $0 == "，" || $0 == " " })
            .map(String.init)
            .filter { $0.count == 10 }
        let value = draft
        saved = false
        Task {
            await Task.detached(priority: .userInitiated) {
                EtfStore.saveSettings(value)
            }.value
            guard !Task.isCancelled else { return }
            draft = value.validated()
            holidayText = draft.holidays.joined(separator: ", ")
            saved = true
            await EtfMonitor.shared.reloadConfig()
            try? await Task.sleep(for: .seconds(2))
            saved = false
        }
    }

    // MARK: - 输入控件

    /// 两列网格里的「标签 + 数值 + 单位」；标签与单位宽度受控，窗口变窄也不会被挤没。
    private func field(_ title: String, _ unit: String, value: Binding<Double>,
                       digits: Int) -> some View {
        HStack(spacing: 4) {
            Text(title)
                .font(AppFont.bodySmall)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 4)
            TextField("", value: value, format: .number.precision(.fractionLength(digits)))
                .textFieldStyle(.roundedBorder)
                .font(AppFont.monoSmall)
                .multilineTextAlignment(.trailing)
                .frame(width: 58)
            Text(unit)
                .font(AppFont.detailSmall)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: 42, alignment: .leading)
        }
        .frame(maxWidth: .infinity)
    }

    /// 百分比口径：模型里存 0–1，界面显示 0–100。
    private func percentBinding(_ value: Binding<Double>) -> Binding<Double> {
        Binding(get: { value.wrappedValue * 100 },
                set: { value.wrappedValue = $0 / 100 })
    }

    private func intBinding(_ value: Binding<Int>) -> Binding<Double> {
        Binding(get: { Double(value.wrappedValue) },
                set: { value.wrappedValue = Int($0.rounded()) })
    }
}