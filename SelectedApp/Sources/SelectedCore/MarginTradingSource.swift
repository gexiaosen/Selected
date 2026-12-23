import Foundation

// MARK: - 两融余额（东财 data-center）

/// 沪深两市融资融券余额一行（日频）。
public struct MarginTradingRow: Sendable, Identifiable, Hashable {
    /// 数据日期 "yyyy-MM-dd"（东财为上一交易日，通常 T+1 披露）
    public let date: String
    /// 两融余额（元）
    public let balance: Double
    /// 融资净买入额（东财 `RZJME`，元；可负）。
    /// ⚠ 不是「两融余额较前日差额」—— 两者实测不相等（还受融券余额变动影响）。
    public let financingNetBuy: Double

    public var id: String { date }

    /// 两融余额单位：亿元
    public var balanceYi: Double { balance / 100_000_000 }
    /// 融资净买入：亿元
    public var financingNetBuyYi: Double { financingNetBuy / 100_000_000 }
}

public enum MarginTradingSource {

    /// 拉取最近若干交易日两融余额（按日期降序，首条为最新披露日）。失败 nil。
    public static func fetchRecent(pageSize: Int = 3) -> [MarginTradingRow]? {
        DataSourceRegistry.timed(.marginTrading) { fetchRecentImpl(pageSize: pageSize) }
    }

    static func fetchRecentImpl(pageSize: Int) -> [MarginTradingRow]? {
        var c = URLComponents(string: DataSourceEndpoints.eastmoneyMarginTrading)
        c?.queryItems = [
            URLQueryItem(name: "reportName", value: "RPTA_RZRQ_LSHJ"),
            URLQueryItem(name: "columns", value: "DIM_DATE,RZRQYE,RZJME"),
            URLQueryItem(name: "source", value: "WEB"),
            URLQueryItem(name: "sortColumns", value: "dim_date"),
            URLQueryItem(name: "sortTypes", value: "-1"),
            URLQueryItem(name: "pageNumber", value: "1"),
            URLQueryItem(name: "pageSize", value: String(pageSize)),
        ]
        guard let url = c?.url?.absoluteString,
              let text = DataSources.httpGet(url, timeout: 10) else { return nil }
        return parse(text)
    }

    /// 解析东财 data 响应。rows 按日期降序。
    static func parse(_ text: String) -> [MarginTradingRow]? {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        guard let result = json["result"] as? [String: Any],
              let list = result["data"] as? [[String: Any]] else { return nil }
        let rows = list.compactMap { raw -> MarginTradingRow? in
            let day = normalizeDate(stringValue(raw["DIM_DATE"]))
            guard !day.isEmpty else { return nil }
            return MarginTradingRow(
                date: day,
                balance: doubleValue(raw["RZRQYE"]) ?? 0,
                financingNetBuy: doubleValue(raw["RZJME"]) ?? 0
            )
        }
        return rows.sorted { $0.date > $1.date }
    }

    /// "2026-12-21 00:00:00" → "2026-12-21"
    static func normalizeDate(_ raw: String) -> String {
        if let space = raw.firstIndex(of: " ") {
            return String(raw[..<space])
        }
        return raw
    }

    private static func stringValue(_ v: Any?) -> String {
        if let s = v as? String { return s }
        return ""
    }

    private static func doubleValue(_ v: Any?) -> Double? {
        if let d = v as? Double { return d }
        if let i = v as? Int { return Double(i) }
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String { return Double(s) }
        return nil
    }
}