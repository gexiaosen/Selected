import Foundation

/// 指数 / ETF 成分股（对齐爱盯盘 constituents）。
///
/// - 指数：腾讯 `cgi/cgi-bin/rank/constituent_stock/getList`（按涨跌幅降序，`total` 分页）
/// - ETF：天天基金最新季报前十大重仓股（`FundHoldingsSource`），并批量补齐腾讯实时行情；
///   口径为「最新季报披露的重仓股，非全量成分」。
public struct StockConstituent: Identifiable, Equatable, Sendable {
    public let code: String
    public let name: String
    public let price: Double?
    public let changePct: Double?
    public let turnoverRate: Double?
    public let volume: Double?
    public let marketCap: Double?
    /// 权重 / 占净值比例（%）
    public let weightPct: Double?
    /// ETF 持仓较上期变动文字（指数为空）
    public let changeNote: String

    public var id: String { code }
    public init(code: String, name: String, price: Double?, changePct: Double?, turnoverRate: Double?,
                volume: Double?, marketCap: Double?, weightPct: Double?, changeNote: String = "") {
        self.code = code
        self.name = name
        self.price = price
        self.changePct = changePct
        self.turnoverRate = turnoverRate
        self.volume = volume
        self.marketCap = marketCap
        self.weightPct = weightPct
        self.changeNote = changeNote
    }
}

public struct StockConstituents: Equatable, Sendable {
    public let title: String
    public let sourceText: String
    public let items: [StockConstituent]
    /// true = ETF 季报重仓股（非全量成分）
    public let isQuarterHoldings: Bool

    public init(title: String, sourceText: String, items: [StockConstituent], isQuarterHoldings: Bool) {
        self.title = title
        self.sourceText = sourceText
        self.items = items
        self.isQuarterHoldings = isQuarterHoldings
    }
}

public enum StockConstituentsSource {

    static let referer = "https://gu.qq.com/"
    static let pageSize = 200
    static let maxPages = 6

    /// 指数：腾讯成份列表请求 URL
    public static func indexURL(symbol: String, offset: Int, count: Int = 200) -> String {
        var c = URLComponents(string: "https://proxy.finance.qq.com/cgi/cgi-bin/rank/constituent_stock/getList")
        c?.queryItems = [
            URLQueryItem(name: "code", value: symbol),
            URLQueryItem(name: "sort_type", value: "priceRatio"),
            URLQueryItem(name: "direct", value: "down"),
            URLQueryItem(name: "offset", value: String(offset)),
            URLQueryItem(name: "count", value: String(count)),
            URLQueryItem(name: "_appver", value: "11.42.0"),
        ]
        return c?.url?.absoluteString ?? ""
    }

    /// 指数代码 → 腾讯前缀代码（sh000300 / sz399001 / bj899050）。
    public static func tencentIndexSymbol(_ code: String) -> String? {
        let lower = code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let digits = StockQuotes.digits(lower)
        guard digits.count == 6, digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        if lower.hasPrefix("sh") || lower.hasPrefix("sz") || lower.hasPrefix("bj") { return lower }
        // 无前缀时：000xxx → sh，399xxx → sz，899xxx → bj
        if digits.hasPrefix("000") { return "sh" + digits }
        if digits.hasPrefix("399") { return "sz" + digits }
        if digits.hasPrefix("899") { return "bj" + digits }
        return nil
    }

    /// 抓取指数 / ETF 成分股。指数失败/无数据返回 nil；ETF 无持仓也返回 nil。
    public static func fetch(code: String, name: String, isIndex: Bool) -> StockConstituents? {
        if isIndex {
            return fetchIndex(code: code, name: name)
        }
        return fetchETF(code: code, name: name)
    }

    // MARK: - 指数成分

    static func fetchIndex(code: String, name: String) -> StockConstituents? {
        guard let symbol = tencentIndexSymbol(code) else { return nil }
        var collected: [StockConstituent] = []
        var seen = Set<String>()
        var expected = 0
        for page in 0..<maxPages {
            let offset = page * pageSize
            let url = indexURL(symbol: symbol, offset: offset)
            guard let text = DataSources.httpGet(url, timeout: 10, referer: referer) else {
                return collected.isEmpty ? nil : finishIndex(collected, name: name)
            }
            let parsed = parseIndexPage(text)
            if page == 0 { expected = parsed.total }
            if parsed.items.isEmpty { break }
            for item in parsed.items where seen.insert(item.code).inserted {
                collected.append(item)
            }
            if expected > 0 && collected.count >= expected { break }
            if parsed.items.count < pageSize { break }
        }
        guard !collected.isEmpty else { return nil }
        return finishIndex(collected, name: name)
    }

    static func finishIndex(_ rows: [StockConstituent], name: String) -> StockConstituents {
        let sumCap = rows.reduce(0.0) { $0 + max(0, $1.marketCap ?? 0) }
        let items = rows.map { row -> StockConstituent in
            let weight: Double? = (sumCap > 0 && row.marketCap != nil)
                ? (row.marketCap ?? 0) / sumCap * 100 : nil
            return StockConstituent(
                code: row.code, name: row.name, price: row.price, changePct: row.changePct,
                turnoverRate: row.turnoverRate, volume: row.volume, marketCap: row.marketCap,
                weightPct: weight ?? row.weightPct, changeNote: row.changeNote)
        }
        return StockConstituents(title: name.isEmpty ? "指数成分股" : "\(name) 成分股",
                                 sourceText: "腾讯指数成份 · 已按涨跌幅降序 · 共 \(items.count) 只",
                                 items: items, isQuarterHoldings: false)
    }

    /// 纯解析：一页腾讯指数成份响应。
    public static func parseIndexPage(_ text: String) -> (items: [StockConstituent], total: Int) {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let d = json["data"] as? [String: Any] else { return ([], 0) }
        let total = (d["total"] as? NSNumber)?.intValue ?? 0
        let list = d["rank_list"] as? [[String: Any]] ?? []
        var out: [StockConstituent] = []
        for row in list {
            let rawCode = string(row["code"]).lowercased()
            let digits = StockQuotes.digits(rawCode)
            guard digits.count == 6, digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { continue }
            let name = string(row["name"])
            guard !name.isEmpty else { continue }
            let capYi = double(row["zsz"])
            out.append(StockConstituent(
                code: digits,
                name: name,
                price: double(row["zxj"]),
                changePct: double(row["zdf"]),
                turnoverRate: double(row["hsl"]),
                volume: double(row["volume"]),
                marketCap: capYi.map { $0 * 1e8 },
                weightPct: nil))
        }
        return (out, total)
    }

    // MARK: - ETF 季报重仓股

    static func fetchETF(code: String, name: String) -> StockConstituents? {
        guard let holdings = FundHoldingsSource.fetch(code: code), !holdings.items.isEmpty else { return nil }
        let quotes = fetchQuotes(codes: holdings.items.map(\.code))
        let items = holdings.items.map { h -> StockConstituent in
            let q = quotes[h.code]
            return StockConstituent(
                code: h.code,
                name: h.name,
                price: q?.currentPrice,
                changePct: q?.changePercent,
                turnoverRate: q?.turnoverRate,
                volume: q?.volume,
                marketCap: q?.marketCap,
                weightPct: h.ratioPct,
                changeNote: h.changeText)
        }
        let title = name.isEmpty ? "ETF 成分股" : "\(name) 成分股"
        let source = "最新季报披露的重仓股，非全量成分 · 截止 \(holdings.deadline)"
        return StockConstituents(title: title, sourceText: source, items: items, isQuarterHoldings: true)
    }

    static func fetchQuotes(codes: [String]) -> [String: StockQuote] {
        guard !codes.isEmpty else { return [:] }
        let symbols = codes.map { StockQuotes.fullCode($0) }.joined(separator: ",")
        let url = DataSourceEndpoints.tencentQuotes + symbols
        guard let text = DataSources.httpGet(url, timeout: 8, referer: referer, gbk: true) else { return [:] }
        return StockQuotes.parseBatch(text)
    }

    private static func string(_ v: Any?) -> String {
        if let s = v as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let n = v as? NSNumber { return n.stringValue }
        return ""
    }

    private static func double(_ v: Any?) -> Double? {
        if let n = v as? NSNumber { return n.doubleValue.isFinite ? n.doubleValue : nil }
        if let s = v as? String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty, t != "-", t != "--" else { return nil }
            return Double(t)
        }
        return nil
    }
}
