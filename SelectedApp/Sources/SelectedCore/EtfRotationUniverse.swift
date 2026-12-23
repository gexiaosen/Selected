import Foundation

/// 动态标的池中的一只 ETF（落库 `rot_universe`）。
///
/// 语义：
/// · `addedDate` = 入池日期（审计/展示；回测不拿它截断历史，历史资格由当时上市天数+流动性+指数去重判定）
/// · `removedDate` = 永久剔除日期（退市/分类不符）；非空且信号日 ≥ 该日时不再参与
/// · `source` = `seed`（初始快照）/ `auto`（全市场发现入池）/ `defense`（国债防守）
public struct EtfRotationUniverseItem: Codable, Sendable, Equatable {
    public let symbol: String
    public let name: String
    public let indexName: String
    public let listedDate: String
    public var addedDate: String
    public var removedDate: String?
    public let source: String

    public var code: String { String(symbol.dropFirst(2)) }
    public var isDefense: Bool { symbol == EtfRotationPool.defense.symbol }

    public init(symbol: String, name: String, indexName: String, listedDate: String,
                addedDate: String = "", removedDate: String? = nil, source: String = "auto") {
        self.symbol = symbol
        self.name = name
        self.indexName = indexName
        self.listedDate = listedDate
        self.addedDate = addedDate
        self.removedDate = removedDate
        self.source = source
    }

    /// 同一跟踪指数归并键（官方指数名优先，缺失时回落到基金名称归一化）
    public var indexKey: String {
        EtfRotationUniverseRules.indexKey(name: name, indexName: indexName, symbol: symbol)
    }

    public func isActive(on day: String) -> Bool {
        guard let removed = removedDate, !removed.isEmpty else { return true }
        return day < removed
    }
}

/// 动态池的入池/流动性/分类规则（回测与实盘共用同一套判定）。
public enum EtfRotationUniverseRules {
    /// 入池门槛：近 20 个交易日日均成交额（元）
    public static let minAvgAmount20 = 50_000_000.0
    /// 入池门槛：上市满 60 个交易日（与动量窗口同一要求）
    public static let minHistoryDays = EtfRotationRule.lookback

    /// 基金名称排除词：债券/货币/跨境/商品/增强/主动/联接等非目标品种
    static let excludedNameKeywords: [String] = [
        "债", "国债", "政金", "国开", "信用", "城投", "转债", "短融", "利率",
        "货币", "现金", "理财", "存单", "黄金", "白银", "原油", "豆粕", "商品", "能源化工",
        "恒生", "港股", "香港", "H股", "中概", "纳斯达克", "纳指", "标普", "道琼斯",
        "日经", "日本", "德国", "法国", "英国", "欧洲", "东南亚", "沙特", "亚太", "新兴",
        "海外", "全球", "美国", "美元", "美债", "REIT", "增强", "联接", "养老", "主动",
        "港", "国际", "越南", "印度", "新加坡", "韩国", "中韩", "中日", "中德", "中美",
        "金价", "金ETF",
    ]

    /// 跟踪指数排除词（二级校验，防止名称没写清但实际跟踪跨境/商品/债券指数）
    static let excludedIndexKeywords: [String] = [
        "恒生", "香港", "港股", "纳斯达克", "纽约", "标普500", "道琼斯", "日经",
        "德国", "法国", "英国", "欧洲", "日本", "美国", "全球", "海外",
        "越南", "印度", "新加坡", "韩国", "中韩", "中德", "中美",
        "黄金", "原油", "商品", "货币", "债券", "国债", "REIT",
    ]

    public static func isEligibleEquityName(_ name: String) -> Bool {
        guard name.contains("ETF") else { return false }
        return !excludedNameKeywords.contains { name.contains($0) }
    }

    public static func isEligibleTrackingIndex(_ index: String) -> Bool {
        let t = index.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return true }
        return !excludedIndexKeywords.contains { t.contains($0) }
    }

    /// 跟踪指数名去掉「(价格)/(全收益)」等口径后缀，按官方名归并同一指数。
    public static func normalizeIndex(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for suffix in ["(价格)", "（价格）", "(全收益)", "（全收益）", "(净价)", "（净价）", "(人民币)", "（人民币）"] {
            if s.hasSuffix(suffix) { s = String(s.dropLast(suffix.count)) }
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 基金名称归一化（缺跟踪指数时的兜底）：去 N/XD 前缀，截到 ETF 之前。
    public static func normalizedName(_ name: String) -> String {
        var s = name.trimmingCharacters(in: .whitespacesAndNewlines)
        while let first = s.first, ["N", "X", "D", "R"].contains(String(first)) {
            if s.hasPrefix("XD") || s.hasPrefix("XR") || s.hasPrefix("DR") || s.hasPrefix("N") {
                if s.hasPrefix("XD") || s.hasPrefix("XR") || s.hasPrefix("DR") {
                    s = String(s.dropFirst(2))
                } else {
                    s = String(s.dropFirst())
                }
            } else { break }
        }
        if let r = s.range(of: "ETF") { s = String(s[..<r.lowerBound]) }
        return s
    }

    public static func indexKey(name: String, indexName: String, symbol: String) -> String {
        let idx = normalizeIndex(indexName)
        if !idx.isEmpty { return "index:" + idx }
        let n = normalizedName(name)
        return "name:" + (n.isEmpty ? symbol : n)
    }

    /// 最近 20 个交易日均成交额（元）；数据不足或含缺失返回 nil。
    public static func avgAmount20(_ amounts: [Double?], at i: Int) -> Double? {
        let window = EtfRotationRule.volWindow
        guard i >= window - 1 else { return nil }
        var sum = 0.0
        for k in (i - window + 1)...i {
            guard let v = amounts[k] else { return nil }
            sum += v
        }
        return sum / Double(window)
    }

    /// 单个交易日按规则筛出合格候选：上市满 60 日 + 20 日均额≥5000 万 + 同一指数只留最流动的一只。
    /// 返回 symbol → 20 日均额（用于后续动量打分/权重）。
    static func eligibleByIndex(
        universe: [EtfRotationUniverseItem],
        aligned: [String: EtfRotation.AlignedSeries],
        at i: Int, day: String
    ) -> [String: Double] {
        var best: [String: (symbol: String, amount: Double)] = [:]
        for item in universe {
            if item.isDefense || !item.isActive(on: day) { continue }
            guard let a = aligned[item.symbol],
                  i >= EtfRotationRule.lookback,
                  let _ = a.close[i], let c0 = a.close[i - EtfRotationRule.lookback], c0 > 0 else { continue }
            guard let amt = avgAmount20(a.amount, at: i), amt >= minAvgAmount20 else { continue }
            let key = item.indexKey
            if let old = best[key] {
                if amt > old.amount || (amt == old.amount && item.symbol > old.symbol) {
                    best[key] = (item.symbol, amt)
                }
            } else {
                best[key] = (item.symbol, amt)
            }
        }
        var out: [String: Double] = [:]
        for (_, v) in best { out[v.symbol] = v.amount }
        return out
    }
}
