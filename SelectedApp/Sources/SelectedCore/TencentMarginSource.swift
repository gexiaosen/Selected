import Foundation

// MARK: - 个股两融（腾讯 hspublic rzrq）

/// 个股某个交易日的两融数据（金额单位：元）。
public struct StockMarginPoint: Sendable, Hashable, Identifiable {
    public var id: String { date }
    /// "yyyy-MM-dd"
    public let date: String
    /// 融资余额（rzye）
    public let financingBalance: Double?
    /// 融券余额（rqye）
    public let shortBalance: Double?
    /// 融资融券余额（rzrqce）
    public let totalBalance: Double?
    /// 融资买入额（rzmr）
    public let financingBuy: Double?
    /// 融资净买入（rzjmr，可为负）
    public let financingNetBuy: Double?
}

public enum TencentMarginSource {

    public static func url(code: String) -> String? {
        let full = StockQuotes.fullCode(code)
        guard full.count >= 8 else { return nil }
        var c = URLComponents(string: DataSourceEndpoints.tencentStockMargin)
        c?.queryItems = [
            URLQueryItem(name: "code", value: full),
            URLQueryItem(name: "plate", value: "rzrq"),
            URLQueryItem(name: "app", value: "mini_h5"),
        ]
        return c?.url?.absoluteString
    }

    public static func fetch(code: String) -> [StockMarginPoint]? {
        DataSourceRegistry.timed(.stockMargin) { fetchImpl(code: code) }
    }

    static func fetchImpl(code: String) -> [StockMarginPoint]? {
        guard let url = url(code: code),
              let text = DataSources.httpGet(url, timeout: 12) else { return nil }
        return parse(text)
    }

    /// 解析并按日期升序返回（源为降序）。空数组 / 缺字段 → nil（不当成"没有两融"）。
    public static func parse(_ text: String) -> [StockMarginPoint]? {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let code = intValue(json["code"]), code != 0 { return nil }
        guard let d = json["data"] as? [String: Any],
              let rzrq = d["rzrq"] as? [String: Any] else { return nil }
        if let code = intValue(rzrq["code"]), code != 0 { return nil }
        let list = rzrq["data"] as? [[String: Any]] ?? []
        var seen = Set<String>()
        var out: [StockMarginPoint] = []
        for raw in list {
            guard let p = parsePoint(raw), seen.insert(p.date).inserted else { continue }
            out.append(p)
        }
        guard !out.isEmpty else { return nil }
        return out.sorted { $0.date < $1.date }
    }

    static func parsePoint(_ raw: [String: Any]) -> StockMarginPoint? {
        let rawDate = stringValue(raw["date"])
        let date = formattedDate(rawDate)
        guard !date.isEmpty else { return nil }
        let financingNet = doubleValue(raw["rzjmr"])
        let balance = doubleValue(raw["rzye"])
        guard financingNet != nil || balance != nil else { return nil }
        return StockMarginPoint(
            date: date,
            financingBalance: balance,
            shortBalance: doubleValue(raw["rqye"]),
            totalBalance: doubleValue(raw["rzrqce"]),
            financingBuy: doubleValue(raw["rzmr"]),
            financingNetBuy: financingNet
        )
    }

    static func formattedDate(_ raw: String) -> String {
        if raw.count == 8, raw.allSatisfy(\.isNumber) {
            return "\(raw.prefix(4))-\(raw.dropFirst(4).prefix(2))-\(raw.suffix(2))"
        }
        return raw
    }

    // MARK: JSON 标量容错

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