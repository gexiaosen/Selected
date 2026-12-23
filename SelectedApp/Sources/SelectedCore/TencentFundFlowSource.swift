import Foundation

// MARK: - 个股资金分析（腾讯 hsfundtab）

/// 当日主力 / 散户买卖统计。
public struct StockFundFlowToday: Sendable, Equatable {
    /// 主力 = 超大单 + 大单
    public let mainNetIn: Double?
    public let mainIn: Double?
    public let mainOut: Double?
    public let mainInRate: Double?
    public let mainOutRate: Double?
    public let retailNetIn: Double?
    public let retailIn: Double?
    public let retailOut: Double?
    public let retailInRate: Double?
    public let retailOutRate: Double?
    public let superFlow: Double?
    public let bigFlow: Double?
    public let normalFlow: Double?
    public let smallFlow: Double?
    /// 主力净流入额市场排名，如 "5501/5583"
    public let rank: String?
    /// 主力净流入占流通市值比例（源 summary.mcRatio，字符串如 "0.08"）
    public let marketCapRatio: String?
    /// 源给出的文字摘要（含连续净流入/净流出天数等）
    public let summary: String?
}

/// 当日分时资金点（主力 / 散户累计净流入）。
public struct StockFundFlowIntradayPoint: Sendable, Hashable, Identifiable {
    public var id: String { time }
    /// "HH:mm"
    public let time: String
    public let price: Double?
    public let mainNetIn: Double
    public let retailNetIn: Double
}

/// 近 20 日主力净流入与收盘价。
public struct StockFundFlowDay: Sendable, Hashable, Identifiable {
    public var id: String { date }
    public let date: String
    public let mainNetIn: Double
    public let price: Double?
}

public struct StockFundFlowSnapshot: Sendable, Equatable {
    public let today: StockFundFlowToday?
    public let intraday: [StockFundFlowIntradayPoint]
    /// 日期升序
    public let days: [StockFundFlowDay]
    public let fiveDayMainNetIn: Double?
}

public enum TencentFundFlowSource {

    public static func url(code: String) -> String? {
        let full = StockQuotes.fullCode(code)
        guard full.count >= 8 else { return nil }
        var c = URLComponents(string: DataSourceEndpoints.tencentStockFundFlow)
        c?.queryItems = [
            URLQueryItem(name: "code", value: full),
            URLQueryItem(name: "type", value: "historyFundFlow,fiveDayFundFlow,todayFundTrend,todayFundFlow"),
            URLQueryItem(name: "stockType", value: "GP-A"),
            URLQueryItem(name: "app", value: "mini_h5"),
        ]
        return c?.url?.absoluteString
    }

    public static func fetch(code: String) -> StockFundFlowSnapshot? {
        DataSourceRegistry.timed(.stockFundFlow) { fetchImpl(code: code) }
    }

    static func fetchImpl(code: String) -> StockFundFlowSnapshot? {
        guard let url = url(code: code),
              let text = DataSources.httpGet(url, timeout: 12) else { return nil }
        return parse(text)
    }

    public static func parse(_ text: String) -> StockFundFlowSnapshot? {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let code = intValue(json["code"]), code != 0 { return nil }
        guard let d = json["data"] as? [String: Any] else { return nil }
        let today = (d["todayFundFlow"] as? [String: Any]).flatMap(parseToday)
        let intraday = ((d["todayFundTrend"] as? [String: Any])?["minList"] as? [[String: Any]] ?? [])
            .compactMap(parseIntradayPoint)
        let days = ((d["historyFundFlow"] as? [String: Any])?["oneDayKlineList"] as? [[String: Any]] ?? [])
            .compactMap(parseDay)
            .sorted { $0.date < $1.date }
        let five = (d["fiveDayFundFlow"] as? [String: Any]).flatMap { doubleValue($0["fiveDayMainNetIn"]) }
        guard today != nil || !intraday.isEmpty || !days.isEmpty else { return nil }
        return StockFundFlowSnapshot(today: today, intraday: intraday, days: days, fiveDayMainNetIn: five)
    }

    static func parseToday(_ raw: [String: Any]) -> StockFundFlowToday? {
        let summary = raw["summary"] as? [String: Any] ?? [:]
        let rank = stringValue(summary["rank"])
        let mcRatio = stringValue(summary["mcRatio"])
        let summaryText = stringValue(summary["s0"])
        var mainNet = doubleValue(raw["mainNetIn"])
        let superFlow = doubleValue(raw["superFlow"])
        let bigFlow = doubleValue(raw["bigFlow"])
        if mainNet == nil, let s = superFlow, let b = bigFlow { mainNet = s + b }
        let retailIn = doubleValue(raw["retailIn"])
        let retailOut = doubleValue(raw["retailOut"])
        var retailNet = doubleValue(raw["retailNetIn"])
        if retailNet == nil, let i = retailIn, let o = retailOut { retailNet = i - o }
        let hasAny = mainNet != nil || retailNet != nil || doubleValue(raw["superFlow"]) != nil
        guard hasAny else { return nil }
        return StockFundFlowToday(
            mainNetIn: mainNet,
            mainIn: doubleValue(raw["mainIn"]),
            mainOut: doubleValue(raw["mainOut"]),
            mainInRate: doubleValue(raw["mainInRate"]),
            mainOutRate: doubleValue(raw["mainOutRate"]),
            retailNetIn: retailNet,
            retailIn: retailIn,
            retailOut: retailOut,
            retailInRate: doubleValue(raw["retailInRate"]),
            retailOutRate: doubleValue(raw["retailOutRate"]),
            superFlow: superFlow,
            bigFlow: bigFlow,
            normalFlow: doubleValue(raw["normalFlow"]),
            smallFlow: doubleValue(raw["smallFlow"]),
            rank: rank.isEmpty ? nil : rank,
            marketCapRatio: mcRatio.isEmpty ? nil : mcRatio,
            summary: summaryText.isEmpty ? nil : summaryText
        )
    }

    static func parseIntradayPoint(_ raw: [String: Any]) -> StockFundFlowIntradayPoint? {
        let stamp = stringValue(raw["time"])
        guard stamp.count >= 12 else { return nil }
        let hh = stamp.dropFirst(8).prefix(2)
        let mm = stamp.dropFirst(10).prefix(2)
        let time = "\(hh):\(mm)"
        guard let main = doubleValue(raw["MainNetInflow"]) else { return nil }
        let retail = doubleValue(raw["RetailNetInflow"]) ?? -main
        return StockFundFlowIntradayPoint(
            time: time,
            price: doubleValue(raw["Price"]),
            mainNetIn: main,
            retailNetIn: retail
        )
    }

    static func parseDay(_ raw: [String: Any]) -> StockFundFlowDay? {
        let date = stringValue(raw["date"])
        guard !date.isEmpty, let net = doubleValue(raw["mainNetIn"]) else { return nil }
        return StockFundFlowDay(date: date, mainNetIn: net, price: doubleValue(raw["price"]))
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