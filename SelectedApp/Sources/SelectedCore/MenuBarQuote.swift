import Foundation

// MARK: - 菜单栏行情展示（纯格式化，无 UI 依赖）
//
// 原「极简常驻悬浮条」的能力搬到 macOS 菜单栏：
//   · 菜单栏文字可选字段、轮播来源（自选 / 持仓 / 看板指数）与轮播间隔；
//   · 本文件只负责把「一条标的 + 一份行情 + 勾选字段」拼成菜单栏文本，
//     配置持久化与计时轮播留在 App 层（`MenuBarPrefs` / `MenuBarRotation`）。

/// 菜单栏可显示的行情字段（声明顺序 = 实际拼接顺序，也是设置页勾选顺序）
public enum MenuBarField: String, CaseIterable, Identifiable, Sendable {
    case name
    case code
    case price
    case change
    case changePercent
    case high
    case low
    case turnover
    case volume

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .name: return "名称"
        case .code: return "代码"
        case .price: return "价格"
        case .change: return "涨跌额"
        case .changePercent: return "涨跌幅"
        case .high: return "最高价"
        case .low: return "最低价"
        case .turnover: return "成交额"
        case .volume: return "成交量"
        }
    }
}

/// 菜单栏轮播来源
public enum MenuBarSource: String, CaseIterable, Identifiable, Sendable {
    case watchlist
    case holdings
    case indices

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .watchlist: return "自选列表"
        case .holdings: return "持仓列表"
        case .indices: return "看板指数"
        }
    }
}

public enum MenuBarFormatter {
    /// 默认启用的字段：与旧悬浮条的信息密度接近（名称 + 价格 + 涨跌幅）
    public static let defaultFields: [MenuBarField] = [.name, .price, .changePercent]

    /// 把字段配置归一成合法有序列表：未知/重复忽略、按声明顺序排列、空则回落默认。
    public static func normalize(_ raw: [String]) -> [MenuBarField] {
        let picked = Set(raw.compactMap(MenuBarField.init(rawValue:)))
        let ordered = MenuBarField.allCases.filter { picked.contains($0) }
        return ordered.isEmpty ? defaultFields : ordered
    }

    /// 单个字段的展示文本（缺失行情统一 `—`，名称缺失回落代码）
    public static func value(for field: MenuBarField,
                             name: String,
                             code: String,
                             quote: StockQuote?) -> String {
        switch field {
        case .name:
            return name.isEmpty ? code : name
        case .code:
            return code
        case .price:
            return quote.map { StockFmt.price($0.currentPrice, code: $0.code) } ?? "—"
        case .change:
            return quote.map { StockFmt.signedPrice($0.change, code: $0.code) } ?? "—"
        case .changePercent:
            guard let quote else { return "—" }
            return String(format: "%+.2f%%", quote.changePercent)
        case .high:
            return quote.map { StockFmt.price($0.highPrice, code: $0.code) } ?? "—"
        case .low:
            return quote.map { StockFmt.price($0.lowPrice, code: $0.code) } ?? "—"
        case .turnover:
            return quote.map { StockFmt.turnover($0.turnover) } ?? "—"
        case .volume:
            return quote.map { StockFmt.volume($0.volume) } ?? "—"
        }
    }

    /// 拼出一条完整的菜单栏文本（字段间单空格，紧凑不占菜单栏）
    public static func text(fields: [MenuBarField],
                            name: String,
                            code: String,
                            quote: StockQuote?) -> String {
        let ordered = MenuBarField.allCases.filter { fields.contains($0) }
        let use = ordered.isEmpty ? defaultFields : ordered
        return use.map { value(for: $0, name: name, code: code, quote: quote) }
            .joined(separator: " ")
    }
}