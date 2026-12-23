import Foundation

// MARK: - 财务趋势 / 业绩脉搏（腾讯 finance basic + main）

/// 财务趋势卡片可切换的指标。
public enum StockFinancialMetric: String, CaseIterable, Sendable {
    case revenue
    case netProfit
    case deductProfit
    case operatingCashFlow
    case eps
    case roe
    case netMargin

    public var title: String {
        switch self {
        case .revenue: return "营业收入"
        case .netProfit: return "归母净利"
        case .deductProfit: return "扣非净利"
        case .operatingCashFlow: return "经营现金流"
        case .eps: return "每股收益"
        case .roe: return "净资产收益率"
        case .netMargin: return "净利率"
        }
    }

    /// 金额类（元 → 界面按亿显示）；false = 每股 / 百分比类
    public var isMoney: Bool {
        switch self {
        case .revenue, .netProfit, .deductProfit, .operatingCashFlow: return true
        case .eps, .roe, .netMargin: return false
        }
    }
}

/// 一个报告期（**单季度口径**）。
public struct StockFinancialPeriod: Sendable, Hashable, Identifiable {
    public var id: String { label }
    /// 源标签，如 "2026Q3" / "2025Q4"
    public let label: String
    /// 报告期结束日 yyyyMMdd（用于排序）
    public let endDate: Int
    public let revenue: Double?
    public let revenueYoY: Double?
    public let netProfit: Double?
    public let netProfitYoY: Double?
    public let deductProfit: Double?
    public let deductProfitYoY: Double?
    public let operatingCashFlow: Double?
    public let operatingCashFlowYoY: Double?
    public let eps: Double?
    public let epsYoY: Double?
    public let roe: Double?
    public let roeYoY: Double?
    public let netMargin: Double?
    public let netMarginYoY: Double?

    public func value(for metric: StockFinancialMetric) -> Double? {
        switch metric {
        case .revenue: return revenue
        case .netProfit: return netProfit
        case .deductProfit: return deductProfit
        case .operatingCashFlow: return operatingCashFlow
        case .eps: return eps
        case .roe: return roe
        case .netMargin: return netMargin
        }
    }

    public func yoy(for metric: StockFinancialMetric) -> Double? {
        switch metric {
        case .revenue: return revenueYoY
        case .netProfit: return netProfitYoY
        case .deductProfit: return deductProfitYoY
        case .operatingCashFlow: return operatingCashFlowYoY
        case .eps: return epsYoY
        case .roe: return roeYoY
        case .netMargin: return netMarginYoY
        }
    }
}

/// 财务趋势快照：`periods` 按报告期**升序**（最早 → 最新）。
public struct StockFinancialTrend: Sendable, Equatable {
    public let periods: [StockFinancialPeriod]
    public let latestLabel: String

    public var latest: StockFinancialPeriod? { periods.last }
}

public enum StockFinancialSource {

    public static func basicURL(code: String) -> String? {
        financeURL(base: DataSourceEndpoints.tencentFinanceBasic, code: code)
    }

    public static func mainURL(code: String) -> String? {
        financeURL(base: DataSourceEndpoints.tencentFinanceMain, code: code)
    }

    private static func financeURL(base: String, code: String) -> String? {
        let full = StockQuotes.fullCode(code)
        guard full.count >= 8 else { return nil }
        var c = URLComponents(string: base)
        c?.queryItems = [URLQueryItem(name: "symbol", value: full)]
        return c?.url?.absoluteString
    }

    /// 拉取并合并 basic + main。basic 失败 → nil；main 失败 → 仍返回 basic 能给的指标。
    public static func fetch(code: String) -> StockFinancialTrend? {
        DataSourceRegistry.timed(.stockFinancial) { fetchImpl(code: code) }
    }

    static func fetchImpl(code: String) -> StockFinancialTrend? {
        guard let bu = basicURL(code: code),
              let basicText = DataSources.httpGet(bu, timeout: 12) else { return nil }
        var mainText: String?
        if let mu = mainURL(code: code) {
            mainText = DataSources.httpGet(mu, timeout: 12)
        }
        return parse(basicText: basicText, mainText: mainText)
    }

    /// 纯解析：合并两份响应里的 `single`（单季度）序列，按 EndDate 升序。
    public static func parse(basicText: String, mainText: String?) -> StockFinancialTrend? {
        guard let data = basicText.data(using: .utf8),
              let basicJson = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let code = intValue(basicJson["code"]), code != 0 { return nil }
        guard let basic = basicJson["data"] as? [String: Any] else { return nil }
        let lrb = basic["lrb"] as? [String: Any] ?? [:]
        let xjll = basic["xjll"] as? [String: Any] ?? [:]

        var mainYlnl: [String: Any] = [:]
        if let mainText,
           let mdata = mainText.data(using: .utf8),
           let mjson = try? JSONSerialization.jsonObject(with: mdata) as? [String: Any],
           (intValue(mjson["code"]) ?? 0) == 0,
           let md = mjson["data"] as? [String: Any],
           let inner = md["data"] as? [String: Any],
           let ylnl = inner["ylnl"] as? [String: Any] {
            mainYlnl = ylnl
        }

        let revenueSeries = singleMap(lrb["OperatingRevenue"])
        let profitSeries = singleMap(lrb["NPParentCompanyOwners"])
        let deductSeries = singleMap(lrb["NPDeductNonRecurringPL"])
        let cashSeries = singleMap(xjll["NetOperateCashFlow"])
        let epsSeries = singleMap(mainYlnl["EPS"])
        let roeSeries = singleMap(mainYlnl["ROE"])
        let marginSeries = singleMap(mainYlnl["NetProfitRatio"])

        let allSeries = [revenueSeries, profitSeries, deductSeries, cashSeries, epsSeries, roeSeries, marginSeries]
        var labelByDate: [Int: String] = [:]
        for series in allSeries {
            for (date, row) in series where labelByDate[date] == nil {
                let label = stringValue(row["EndStr"])
                if !label.isEmpty { labelByDate[date] = label }
            }
        }
        let dates = labelByDate.keys.filter { date in
            [revenueSeries, profitSeries, deductSeries, cashSeries, epsSeries, roeSeries, marginSeries]
                .contains { $0[date] != nil }
        }.sorted()
        guard !dates.isEmpty else { return nil }

        let periods = dates.suffix(8).map { date -> StockFinancialPeriod in
            let r = revenueSeries[date] ?? [:]
            let p = profitSeries[date] ?? [:]
            let d = deductSeries[date] ?? [:]
            let c = cashSeries[date] ?? [:]
            let e = epsSeries[date] ?? [:]
            let ro = roeSeries[date] ?? [:]
            let nm = marginSeries[date] ?? [:]
            return StockFinancialPeriod(
                label: labelByDate[date] ?? String(date),
                endDate: date,
                revenue: doubleValue(r["value"]),
                revenueYoY: doubleValue(r["TBBD"]),
                netProfit: doubleValue(p["value"]),
                netProfitYoY: doubleValue(p["TBBD"]),
                deductProfit: doubleValue(d["value"]),
                deductProfitYoY: doubleValue(d["TBBD"]),
                operatingCashFlow: doubleValue(c["value"]),
                operatingCashFlowYoY: doubleValue(c["TBBD"]),
                eps: doubleValue(e["value"]),
                epsYoY: doubleValue(e["TBBD"]),
                roe: doubleValue(ro["value"]),
                roeYoY: doubleValue(ro["TBBD"]),
                netMargin: doubleValue(nm["value"]),
                netMarginYoY: doubleValue(nm["TBBD"])
            )
        }
        return StockFinancialTrend(periods: periods, latestLabel: periods.last?.label ?? "")
    }

    /// 源结构：`{ "Q3": [...], "single": [{EndDate, EndStr, ReportType, TBBD, value}, ...] }`
    /// → 以 EndDate 为键的字典（只取 `single` 单季度序列）。
    private static func singleMap(_ raw: Any?) -> [Int: [String: Any]] {
        guard let dict = raw as? [String: Any],
              let rows = dict["single"] as? [[String: Any]] else { return [:] }
        var out: [Int: [String: Any]] = [:]
        for row in rows {
            guard let date = intValue(row["EndDate"]) else { continue }
            out[date] = row
        }
        return out
    }

    private static func stringValue(_ v: Any?) -> String {
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return ""
    }

    private static func doubleValue(_ v: Any?) -> Double? {
        if let d = v as? Double { return d }
        if let i = v as? Int { return Double(i) }
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String { return Double(s) }
        return nil
    }

    private static func intValue(_ v: Any?) -> Int? {
        if let i = v as? Int { return i }
        if let d = v as? Double { return Int(d) }
        if let n = v as? NSNumber { return n.intValue }
        if let s = v as? String { return Int(s) }
        return nil
    }
}