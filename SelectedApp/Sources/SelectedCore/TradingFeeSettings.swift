import Foundation

/// 单边佣金规则：费率按「万分之几」填写，最低佣金 0 = 免5。
public struct TradingFeeRule: Codable, Equatable, Sendable {
    /// 佣金费率（万分之几）：万0.8 即 0.8
    public var rateWan: Double
    /// 单笔最低佣金（元）：0 = 免5，常见 1 / 2 / 5
    public var minFee: Double

    public init(rateWan: Double, minFee: Double) {
        self.rateWan = rateWan
        self.minFee = minFee
    }

    /// 按成交金额计算单笔佣金
    public func fee(forAmount amount: Double) -> Double {
        guard amount > 0, amount.isFinite else { return 0 }
        let raw = amount * max(0, rateWan) / 10_000
        let floor = max(0, minFee)
        return floor > 0 ? max(raw, floor) : raw
    }

    public var rateLabel: String {
        let v = max(0, rateWan)
        if abs(v - v.rounded()) < 1e-9 { return String(format: "%.0f", v) }
        return String(format: "%.2f", v)
            .replacingOccurrences(of: #"0+$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\.$"#, with: "", options: .regularExpression)
    }

    public var minFeeLabel: String {
        if minFee <= 0 { return "免5" }
        if abs(minFee - minFee.rounded()) < 1e-9 { return String(format: "最低%.0f元", minFee) }
        return String(format: "最低%.2f元", minFee)
    }

    public var summary: String { "万\(rateLabel)（\(minFee <= 0 ? "免5" : minFeeLabel)）" }

    func validated() -> TradingFeeRule {
        TradingFeeRule(rateWan: min(max(rateWan.isFinite ? rateWan : 0.8, 0), 100),
                       minFee: min(max(minFee.isFinite ? minFee : 0, 0), 100))
    }
}

/// 交易费率设置（设置 › 费率）。
///
/// · 股票与场内基金分开配置佣金率与最低佣金（免5 / 1元 / 2元 / 5元）；
/// · `fundHoldingAnnualPct` 仅作额外压测用：场内 ETF 的管理费/托管费已按日从净值扣除，
///   前复权价格已包含这部分成本，所以默认 0，避免重复扣费；
/// · `backtestCapital` 用于把最低佣金折算成百分比成本（按回测本金计算每笔成交金额）。
public struct TradingFeeSettings: Codable, Equatable, Sendable {
    public var stock: TradingFeeRule
    public var fund: TradingFeeRule
    /// 基金持有费（年化 %）；0 = 不再额外扣（管理费/托管费已含在 ETF 净值中）
    public var fundHoldingAnnualPct: Double
    /// 回测本金（元）：用于按每笔成交金额套用最低佣金
    public var backtestCapital: Double

    public init() {
        self.stock = TradingFeeRule(rateWan: 2.5, minFee: 5)
        self.fund = TradingFeeRule(rateWan: 0.8, minFee: 0)
        self.fundHoldingAnnualPct = 0
        self.backtestCapital = 100_000
    }

    public init(stock: TradingFeeRule, fund: TradingFeeRule,
                fundHoldingAnnualPct: Double = 0, backtestCapital: Double = 100_000) {
        self.stock = stock
        self.fund = fund
        self.fundHoldingAnnualPct = fundHoldingAnnualPct
        self.backtestCapital = backtestCapital
    }

    public func validated() -> TradingFeeSettings {
        var s = self
        s.stock = stock.validated()
        s.fund = fund.validated()
        s.fundHoldingAnnualPct = min(max(fundHoldingAnnualPct.isFinite ? fundHoldingAnnualPct : 0, 0), 20)
        s.backtestCapital = max(1_000,
                                min(backtestCapital.isFinite ? backtestCapital : 100_000, 1_000_000_000))
        return s
    }

    /// 按基金佣金规则，在预算内能买到的最大整手份数（含佣金；免5 时与仅算成交额一致）
    public func affordableShares(budget: Double, price: Double, lot: Int = 100) -> Int {
        guard budget > 0, price > 0, lot > 0 else { return 0 }
        var shares = Int(budget / (price * Double(lot))) * lot
        while shares >= lot {
            let amount = Double(shares) * price
            if amount + fund.fee(forAmount: amount) <= budget + 1e-9 { return shares }
            shares -= lot
        }
        return 0
    }

    /// 回测副标题的简短费率摘要
    public var summaryText: String {
        let f = fund.validated()
        var parts = ["基金 \(f.summary)"]
        if f.minFee > 0 {
            let cap = backtestCapital
            let capText: String
            if cap >= 10_000 {
                let w = cap / 10_000
                capText = abs(w - w.rounded()) < 1e-9 ? String(format: "%.0f万", w) : String(format: "%.1f万", w)
            } else {
                capText = String(format: "%.0f元", cap)
            }
            parts.append("本金\(capText)")
        }
        if fundHoldingAnnualPct > 0 {
            let v = fundHoldingAnnualPct
            let text = abs(v - v.rounded()) < 1e-9 ? String(format: "%.0f", v)
                : String(format: "%.2f", v)
                .replacingOccurrences(of: #"0+$"#, with: "", options: .regularExpression)
            parts.append("持有费\(text)%/年")
        }
        return parts.joined(separator: " · ")
    }

    public var cacheKey: String {
        "\(stock.rateWan):\(stock.minFee)|\(fund.rateWan):\(fund.minFee)|\(fundHoldingAnnualPct)|\(backtestCapital)"
    }

    // MARK: - 持久化

    public static let defaultsKey = "selected.tradingFee.v1"

    public static func load(from defaults: UserDefaults = .standard) -> TradingFeeSettings {
        guard let data = defaults.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode(TradingFeeSettings.self, from: data) else {
            return TradingFeeSettings()
        }
        return decoded.validated()
    }

    public static func save(_ value: TradingFeeSettings, to defaults: UserDefaults = .standard) {
        let v = value.validated()
        if let data = try? JSONEncoder().encode(v) {
            defaults.set(data, forKey: defaultsKey)
        }
        NotificationCenter.default.post(name: .tradingFeeSettingsDidChange, object: nil)
    }
}

public extension Notification.Name {
    static let tradingFeeSettingsDidChange = Notification.Name("selected.tradingFeeSettingsDidChange")
}
