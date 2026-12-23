import SwiftUI
import SelectedCore

/// 市场摘要统计格（单格）：数字走 `RollingNumber`（盘中值变化时按位滚动）+ 下方标签。
struct BreadthStat: Identifiable {
    let label: String
    let text: String
    let numericValue: Double?
    let color: Color
    let help: String
    var id: String { label }
}

/// 单格视图：市场宽度左卡（上涨 / 平盘 / 下跌）与成交额折线卡顶部（成交额 / 量能 / 昨成交）共用，
/// 保证两卡顶部三格同高、同宽、同风格。
struct BreadthStatCell: View {
    let stat: BreadthStat

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Group {
                if let value = stat.numericValue {
                    RollingNumber(value, text: stat.text,
                                  font: AppFont.numeric(AppFont.body.weight(.semibold)),
                                  color: stat.color)
                } else {
                    Text(stat.text)
                        .font(AppFont.numeric(AppFont.body.weight(.semibold)))
                        .foregroundStyle(stat.color)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.62)
            Text(stat.label)
                .font(AppFont.detailSmall)
                .foregroundStyle(Tok.labelSecondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Tok.sunken, in: RoundedRectangle(cornerRadius: 6))
        .help(stat.help)
    }
}

enum BreadthStats {
    /// 涨跌家数三格：上涨 / 平盘 / 下跌。
    static func breadth(_ s: MarketBreadthSnapshot) -> [BreadthStat] {
        [
            BreadthStat(label: "上涨", text: "\(s.upCount)", numericValue: Double(s.upCount),
                        color: Sem.up, help: "全市场上涨家数"),
            BreadthStat(label: "平盘", text: "\(s.flatCount)", numericValue: Double(s.flatCount),
                        color: Tok.labelSecondary, help: "全市场平盘家数"),
            BreadthStat(label: "下跌", text: "\(s.downCount)", numericValue: Double(s.downCount),
                        color: Sem.down, help: "全市场下跌家数"),
        ]
    }

    /// 成交额三格：成交额 / 量能（放量·缩量·持平）/ 昨成交。
    static func amounts(_ s: MarketBreadthSnapshot, prevAmount: Double?) -> [BreadthStat] {
        var out: [BreadthStat] = [
            BreadthStat(label: "成交额", text: StockFmt.marketAmount(s.totalAmount),
                        numericValue: s.totalAmount, color: Tok.label,
                        help: "沪深两市成交额"),
        ]
        if let prev = prevAmount, prev > 0 {
            let diff = s.totalAmount - prev
            let flatEps = max(prev * 0.0005, 1)
            let (label, color): (String, Color)
            if abs(diff) <= flatEps {
                label = "持平"
                color = Tok.labelSecondary
            } else if diff > 0 {
                label = "放量"
                color = Sem.up
            } else {
                label = "缩量"
                color = Sem.down
            }
            let text = label == "持平"
                ? "持平"
                : "\(label) \(StockFmt.marketAmount(abs(diff)))"
            out.append(BreadthStat(label: "量能", text: text, numericValue: nil, color: color,
                                   help: "较上一交易日成交额：\(label) \(StockFmt.marketAmount(abs(diff)))"))
            out.append(BreadthStat(label: "昨成交", text: StockFmt.marketAmount(prev),
                                   numericValue: prev, color: Tok.label,
                                   help: "上一交易日沪深两市成交额"))
        } else {
            out.append(BreadthStat(label: "量能", text: "—", numericValue: nil,
                                   color: Tok.labelSecondary, help: "上一交易日成交额缺失，量能暂不可比"))
            out.append(BreadthStat(label: "昨成交", text: "—", numericValue: nil,
                                   color: Tok.labelSecondary, help: "上一交易日成交额缺失"))
        }
        return out
    }
}

/// 市场摘要 6 格（涨跌分布页用）：上涨 / 平盘 / 下跌 + 成交额 / 量能 / 昨成交。
/// 宽屏 6 格横排；宽度不足时 `ViewThatFits` 自动折成两行（每行 3 格）。
/// 看板左卡传 `includeAmounts: false`，只保留涨跌家数三格（成交额三格移到右侧折线卡顶部）。
struct BreadthSummaryGrid: View {
    let snapshot: MarketBreadthSnapshot
    let prevAmount: Double?
    var includeAmounts: Bool = true

    private var stats: [BreadthStat] {
        var out = BreadthStats.breadth(snapshot)
        if includeAmounts {
            out += BreadthStats.amounts(snapshot, prevAmount: prevAmount)
        }
        return out
    }

    var body: some View {
        if includeAmounts {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    ForEach(stats) { stat in BreadthStatCell(stat: stat) }
                }
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        ForEach(Array(stats.prefix(3))) { stat in
                            BreadthStatCell(stat: stat)
                        }
                    }
                    HStack(spacing: 8) {
                        ForEach(Array(stats.dropFirst(3))) { stat in
                            BreadthStatCell(stat: stat)
                        }
                    }
                }
            }
        } else {
            HStack(spacing: 8) {
                ForEach(stats) { stat in BreadthStatCell(stat: stat) }
            }
        }
    }
}

/// 成交额三格（看板右侧成交额折线卡顶部）：成交额 / 量能 / 昨成交。
struct BreadthAmountsGrid: View {
    let snapshot: MarketBreadthSnapshot
    let prevAmount: Double?

    var body: some View {
        HStack(spacing: 8) {
            ForEach(BreadthStats.amounts(snapshot, prevAmount: prevAmount)) { stat in
                BreadthStatCell(stat: stat)
            }
        }
    }
}