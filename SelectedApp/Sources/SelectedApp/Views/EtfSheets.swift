import SwiftUI
import SelectedCore

// MARK: - ETF 参数

/// 监控阈值编辑。保存后**立即**生效（重载进采样循环），不重启。
struct EtfSettingsSheet: View {
    let monitor: EtfMonitor
    @Binding var isPresented: Bool
    @State private var draft = EtfSettings()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("监控参数")
                .font(.title3.bold())
            Text("采样固定 5 秒（与自选提醒同一节奏）。阈值改动会重置连续确认计数 —— 旧确认不能沿用新规则。")
                .font(AppFont.detailSmall)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 18) {
                Toggle("开启盘中监测", isOn: $draft.enabled)
                    .toggleStyle(.switch)
                Toggle("命中时发系统通知", isOn: $draft.notifyEnabled)
                    .toggleStyle(.switch)
            }

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 9) {
                Group {
                    sectionTitle("标准窗口（\(draft.windowMinutes) 分钟）")
                    numberRow("窗口长度", "分钟", value: $draft.windowMinutes, format: .number, range: 1...15)
                    numberRow("放量门槛", "倍", value: $draft.volumeRatio, format: .number.precision(.fractionLength(2)))
                    numberRow("方向差额门槛", "%", value: percentBinding($draft.imbalance), format: .number.precision(.fractionLength(0)))
                    numberRow("窗口成交额门槛", "亿元", value: $draft.minWindowYi, format: .number.precision(.fractionLength(1)))
                    numberRow("有效覆盖门槛", "%", value: percentBinding($draft.minCoverage), format: .number.precision(.fractionLength(0)))
                    numberRow("共振广度门槛", "%", value: percentBinding($draft.minBreadth), format: .number.precision(.fractionLength(0)))
                    numberRow("连续确认", "个新分钟", value: $draft.confirmMinutes, format: .number, range: 1...5)
                    numberRow("同类冷却", "分钟", value: $draft.cooldownMinutes, format: .number, range: 1...120)
                }
                Group {
                    sectionTitle("单只集中放量")
                    Toggle("开启", isOn: $draft.activityEnabled).toggleStyle(.switch).gridCellColumns(2)
                    numberRow("放量门槛", "倍", value: $draft.activityVolumeRatio, format: .number.precision(.fractionLength(1)))
                    numberRow("成交额门槛", "亿元", value: $draft.activityMinYi, format: .number.precision(.fractionLength(1)))
                }
                Group {
                    sectionTitle("早期预警（1 / 3 分钟短窗口）")
                    Toggle("开启", isOn: $draft.earlyEnabled).toggleStyle(.switch).gridCellColumns(2)
                    numberRow("1 分钟成交额门槛", "亿元", value: $draft.earlyMinYi, format: .number.precision(.fractionLength(1)))
                    numberRow("放量门槛", "倍", value: $draft.earlyVolumeRatio, format: .number.precision(.fractionLength(1)))
                }
            }

            Text("「重点」ETF 参与全池方向与共振，「观察」只做单只观察。规则强度不是概率；所有结论都是规则观察，不构成身份认定。")
                .font(AppFont.detailSmall)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Button("恢复默认") {
                    draft = EtfSettings()
                }
                .btnSecondary()
                Spacer()
                Button("取消") { isPresented = false }
                    .btnSecondary()
                Button("保存") {
                    EtfStore.saveSettings(draft)
                    monitor.reloadConfig()
                    isPresented = false
                }
                .btnPrimary()
            }
        }
        .padding(20)
        .frame(width: 560)
        .onAppear { draft = monitor.settings }
    }

    /// 百分比口径：模型里存 0–1，界面显示 0–100（避免用户按 0.12 填成 0.0012）
    private func percentBinding(_ value: Binding<Double>) -> Binding<Double> {
        Binding(get: { value.wrappedValue * 100 },
                set: { value.wrappedValue = $0 / 100 })
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(AppFont.detail.weight(.semibold))
            .foregroundStyle(.secondary)
            .gridCellColumns(2)
            .padding(.top, 4)
    }

    private func numberRow(_ title: String, _ unit: String, value: Binding<Double>,
                           format: FloatingPointFormatStyle<Double>,
                           range: ClosedRange<Double>? = nil) -> some View {
        GridRow {
            Text(title).font(AppFont.bodySmall)
            HStack(spacing: 6) {
                TextField("", value: value, format: format)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 78)
                    .multilineTextAlignment(.trailing)
                Text(unit).font(AppFont.detailSmall).foregroundStyle(.secondary)
            }
        }
    }

    private func numberRow(_ title: String, _ unit: String, value: Binding<Int>,
                           format: IntegerFormatStyle<Int>,
                           range: ClosedRange<Int>? = nil) -> some View {
        GridRow {
            Text(title).font(AppFont.bodySmall)
            HStack(spacing: 6) {
                TextField("", value: value, format: format)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 78)
                    .multilineTextAlignment(.trailing)
                Text(unit).font(AppFont.detailSmall).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - 监控清单

struct EtfPoolSheet: View {
    let monitor: EtfMonitor
    @Binding var isPresented: Bool

    @State private var funds: [EtfFund] = []
    @State private var newCode = ""
    @State private var newName = ""
    @State private var newIndex = ""
    @State private var newGroup: EtfGroup = .watch
    @State private var message: String?
    @State private var adding = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("监控清单")
                .font(.title3.bold())
            Text("重点 \(funds.filter { $0.group == .core }.count) 只 · 观察 \(funds.filter { $0.group == .watch }.count) 只。"
                 + "同一跟踪指数可有多只基金，共振按指数类别去重。")
                .font(AppFont.detailSmall)
                .foregroundStyle(.secondary)

            ScrollView {
                VStack(spacing: 0) {
                    ForEach(funds.indices, id: \.self) { index in
                        let fund = funds[index]
                        HStack(spacing: 8) {
                            Text(fund.code).font(AppFont.mono).frame(width: 56, alignment: .leading)
                            Text(fund.name).font(AppFont.bodySmall).lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(fund.indexName).font(AppFont.detailSmall)
                                .foregroundStyle(.secondary).frame(width: 96, alignment: .leading)
                            Picker("", selection: bindingGroup(at: index)) {
                                ForEach(EtfGroup.allCases, id: \.self) { g in
                                    Text(g.title).tag(g)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .frame(width: 96)
                            Button {
                                funds.removeAll { $0.code == fund.code }
                                persist()
                            } label: {
                                Image(systemName: "minus.circle").foregroundStyle(Sem.up)
                            }
                            .buttonStyle(.plain)
                            .help("移出监控清单")
                        }
                        .frame(height: TableMetrics.rowHeight)
                        if fund.code != funds.last?.code { TableRule() }
                    }
                }
            }
            .frame(height: 300)
            .background(Tok.sunken, in: RoundedRectangle(cornerRadius: 8))

            Divider()

            HStack(spacing: 8) {
                TextField("6 位代码", text: $newCode)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 96)
                TextField("名称（留空自动取）", text: $newName)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 150)
                TextField("跟踪指数", text: $newIndex)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 110)
                Picker("", selection: $newGroup) {
                    ForEach(EtfGroup.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 96)
                Button(adding ? "添加中…" : "添加") { add() }
                    .btnSecondary()
                    .disabled(adding)
            }

            if let message {
                Text(message).font(AppFont.detailSmall).foregroundStyle(Sem.warn)
            }

            HStack {
                Button("恢复内置清单") {
                    funds = EtfPool.builtin
                    persist()
                    message = nil
                }
                .btnSecondary()
                Spacer()
                Button("完成") { isPresented = false }
                    .btnPrimary()
            }
        }
        .padding(20)
        .frame(width: 640)
        .onAppear { funds = monitor.pool }
    }

    private func bindingGroup(at index: Int) -> Binding<EtfGroup> {
        Binding(
            get: { funds.indices.contains(index) ? funds[index].group : .watch },
            set: { newValue in
                guard funds.indices.contains(index) else { return }
                funds[index].group = newValue
                persist()
            })
    }

    private func persist() {
        EtfStore.savePool(funds)
        monitor.reloadConfig()
        monitor.refreshBaselines(force: false)
    }

    private func add() {
        let code = newCode.trimmingCharacters(in: .whitespaces)
        guard EtfPool.isValidCode(code) else {
            message = "请输入 6 位场内 ETF 代码（沪市 5 开头、深市 15 开头）"
            return
        }
        guard !funds.contains(where: { $0.code == code }) else {
            message = "清单里已经有这只"
            return
        }
        adding = true
        message = nil
        let fund = EtfFund(code: code,
                           name: newName.isEmpty ? code : newName,
                           indexName: newIndex.isEmpty ? "无跟踪标的" : newIndex,
                           group: newGroup)
        if newName.isEmpty {
            // 名称留空：用一次行情把简称取回来（失败就先用代码占位，不挡添加）
            Task {
                let outcome = await EtfQuoteSource.fetch([fund])
                let fetched = outcome.quotes[fund.symbol]?.name
                await MainActor.run {
                    var f = fund
                    if let fetched, !fetched.isEmpty { f.name = fetched }
                    funds.append(f)
                    persist()
                    resetInputs()
                }
            }
        } else {
            funds.append(fund)
            persist()
            resetInputs()
        }
    }

    private func resetInputs() {
        adding = false
        newCode = ""
        newName = ""
        newIndex = ""
        newGroup = .watch
    }
}