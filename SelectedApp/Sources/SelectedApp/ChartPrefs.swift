import SwiftUI
import Foundation

/// 详情页副图显示什么：成交量（手）/ 成交额（元）。
///
/// ⚠ 键名只在这里定义一次 —— 设置页与图表读同一个常量，写成两个字面量会漂。
enum ChartSubPlot: String, CaseIterable, Identifiable {
    case volume
    case amount

    var id: String { rawValue }

    var title: String {
        switch self {
        case .volume: return "成交量"
        case .amount: return "成交额"
        }
    }

    static let defaultsKey = "chart.subplot"
}


// MARK: - K 线均线选择（市面常用周期，勾选显示 / 取消隐藏）

/// A 股看盘软件常用均线：MA5 / MA10 / MA20 / MA60 / MA120 / MA250。
///
/// 旧版写死 7 / 25 / 99 三根「非主流」均线且无法关闭；现改成常用周期 + 按需勾选：
/// 默认勾选 MA5 / MA10 / MA20 / MA60，偏好持久化到 `chart.maPeriods`。
enum KLineMA: Int, CaseIterable, Identifiable {
    case ma5 = 5
    case ma10 = 10
    case ma20 = 20
    case ma60 = 60
    case ma120 = 120
    case ma250 = 250

    var id: Int { rawValue }
    var title: String { "MA\(rawValue)" }

    static let defaultsKey = "chart.maPeriods"
    static let defaultSelection: [KLineMA] = [.ma5, .ma10, .ma20, .ma60]

    /// 颜色（低饱和同族梯度；涨跌红绿之外可区分）
    var color: Color {
        switch self {
        case .ma5: return Tok.maFast
        case .ma10: return Tok.maShort
        case .ma20: return Tok.maMid
        case .ma60: return Tok.maLong
        case .ma120: return Tok.ma120
        case .ma250: return Tok.ma250
        }
    }

    /// 读取偏好：无记录 → 默认四根；显式清空（[]）→ 一根都不显示。
    static func loadSelection(defaults: UserDefaults = .standard) -> [KLineMA] {
        guard let raw = defaults.array(forKey: defaultsKey) as? [Int] else {
            return defaultSelection
        }
        return normalize(raw)
    }

    static func normalize(_ raw: [Int]) -> [KLineMA] {
        let picked = Set(raw.compactMap(KLineMA.init(rawValue:)))
        return allCases.filter { picked.contains($0) }
    }
}
