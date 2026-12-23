import SwiftUI
import SelectedCore

/// 设置 › 显示 › 图表：详情页 K 线 / 分时下方的副图显示成交量还是成交额。
struct ChartSettingsCard: View {

    @AppStorage(ChartSubPlot.defaultsKey) private var subPlotRaw = ChartSubPlot.volume.rawValue

    var body: some View {
        Card("图表") {
            HStack(spacing: 8) {
                Text("副图")
                    .font(.callout.weight(.medium))
                Picker("", selection: $subPlotRaw) {
                    ForEach(ChartSubPlot.allCases) { p in
                        Text(p.title).tag(p.rawValue)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 180)
                Spacer(minLength: 0)
            }
        }
    }
}
