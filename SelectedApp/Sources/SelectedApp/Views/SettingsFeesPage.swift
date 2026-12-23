import SwiftUI
import SelectedCore

/// 设置 › 费率：股票 / 场内基金（ETF）佣金、最低佣金与基金持有费。
///
/// 股票与基金分开配置；最低佣金支持 免5 / 1 / 2 / 5 元。
/// 「基金持有费」默认 0：场内 ETF 的管理费、托管费按日从基金净值扣除，
/// 前复权价格已包含这部分成本，只有做额外压测时才填。
struct SettingsFeesPage: View {
    @State private var draft = TradingFeeSettings.load()
    @State private var saved = false

    private let columns = [
        GridItem(.flexible(minimum: 180), spacing: 16, alignment: .leading),
        GridItem(.flexible(minimum: 180), spacing: 16, alignment: .leading),
    ]

    var body: some View {
        VStack(spacing: 14) {
            feeCard
            saveBar
        }
        .onAppear {
            draft = TradingFeeSettings.load()
            saved = false
        }
    }

    private var feeCard: some View {
        Card("交易费率", subtitle: "单边佣金") {
            VStack(alignment: .leading, spacing: 12) {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                    ruleGroup("股票", rule: $draft.stock)
                    ruleGroup("基金 / ETF", rule: $draft.fund)
                }
                Divider()
                LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
                    field("回测本金", "元", value: $draft.backtestCapital, digits: 0)
                    field("基金持有费", "%/年", value: $draft.fundHoldingAnnualPct, digits: 2)
                }
                Text("免5 无下限；ETF 持有费一般填 0。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func ruleGroup(_ title: String, rule: Binding<TradingFeeRule>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            field("佣金", "万分之", value: rule.rateWan, digits: 2)
            HStack(spacing: 4) {
                Text("最低佣金")
                    .font(AppFont.bodySmall)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 4)
                Picker("", selection: rule.minFee) {
                    Text("免5").tag(0.0)
                    Text("1元").tag(1.0)
                    Text("2元").tag(2.0)
                    Text("5元").tag(5.0)
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 82)
            }
        }
        .padding(10)
        .background(Tok.sunken, in: RoundedRectangle(cornerRadius: 8))
    }

    private var saveBar: some View {
        HStack(spacing: 10) {
            Button("恢复默认") {
                draft = TradingFeeSettings()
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
        let v = draft.validated()
        TradingFeeSettings.save(v)
        draft = TradingFeeSettings.load()
        saved = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            saved = false
        }
    }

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
}
