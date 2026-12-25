import SwiftUI
import SelectedCore

// MARK: - 监控清单

struct EtfPoolSheet: View {
    let monitor: EtfMonitor
    @Binding var isPresented: Bool

    // ⚠ 首帧就要有数据：早先用 `@State = []` + `.onAppear { funds = monitor.pool }` 填，
    //   而 onAppear 跑在 sheet 的出场动画事务里 —— 空列表 → 20 行是在**动画中途**发生的，
    //   系统会把它当成尺寸变化再补一次弹簧，底部那一排（恢复内置清单/完成）就被顶一下。
    @State private var funds: [EtfFund]
    @State private var newCode = ""
    @State private var newName = ""
    @State private var newIndex = ""
    @State private var newGroup: EtfGroup = .watch
    @State private var message: String?
    @State private var adding = false

    init(monitor: EtfMonitor, isPresented: Binding<Bool>) {
        self.monitor = monitor
        self._isPresented = isPresented
        self._funds = State(initialValue: monitor.pool)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("监控清单")
                .font(.title3.bold())
            Text("重点 \(funds.filter { $0.group == .core }.count) 只 · 观察 \(funds.filter { $0.group == .watch }.count) 只。"
                 + "同一跟踪指数可有多只基金，共振按指数类别去重。")
                .font(AppFont.detailSmall)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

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

            // ⚠ 固定占位：`if let message` 会在校验失败时把整张 sheet 撑高一格，
            //   底部按钮跟着上跳 —— 同一类"弹一下"。这里永远占 15pt，只换文字。
            Text(message ?? " ")
                .font(AppFont.detailSmall)
                .foregroundStyle(message == nil ? Color.clear : Sem.warn)
                .lineLimit(1)
                .frame(height: 15, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)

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
        .onAppear {
            if funds.map(\.code) != monitor.pool.map(\.code) {
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) { funds = monitor.pool }
            }
        }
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
        let snapshot = funds
        Task {
            await Task.detached(priority: .userInitiated) {
                EtfStore.savePool(snapshot)
            }.value
            guard !Task.isCancelled else { return }
            await monitor.reloadConfig()
            monitor.refreshBaselines(force: false)
        }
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