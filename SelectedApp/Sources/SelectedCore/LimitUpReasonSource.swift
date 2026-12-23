import Foundation

/// 涨停池补齐字段（同花顺涨停池）：涨停原因 / 涨停形态 / 高板 / 封单额 / 开板次数 / 首封·末封。
///
/// ## 口径
/// - 东财 push2ex 涨停池仍是**主口径**（家数 / 连板 / 封单 / 行业已落库）；
/// - 这里只按**代码**补齐东财池没有的字段（尤其是「涨停原因」），**不替换家数**；
/// - 按需现抓、不落库（与炸板 / 跌停池同一姿势）。
public struct LimitUpReason: Sendable, Hashable {
    public let code: String
    /// 涨停原因（同花顺 `reason_type`，如「机器人视觉+无人机光学+...」）
    public let reason: String
    /// 涨停形态（首板 / T字板 / 一字板 等，同花顺 `limit_up_type`）
    public let form: String
    /// 高板（如「2天2板」，同花顺 `high_days`）
    public let highDays: String
    /// 封单额（元）
    public let orderAmount: Double
    /// 开板次数
    public let openNum: Int
    /// 首次封板时刻（"HH:mm:ss"；取不到为空串）
    public let firstSeal: String
    /// 最后封板时刻（"HH:mm:ss"；取不到为空串）
    public let lastSeal: String
    /// 连板数（由 `high_days_value / 65536` 解出，最小 1）
    public let boards: Int
    /// 连板展示文案（同花顺 `high_days`，如「首板」「2天2板」）
    public let boardsText: String
    /// 收盘价
    public let price: Double?
    /// 涨跌幅（%）
    public let changePct: Double?
    /// 换手率（%）
    public let turnoverRate: Double?
    /// 流通市值（元，源 `currency_value`）
    public let marketValue: Double?

    public init(code: String, reason: String, form: String, highDays: String,
                orderAmount: Double, openNum: Int, firstSeal: String, lastSeal: String,
                boards: Int = 1, boardsText: String = "", price: Double? = nil,
                changePct: Double? = nil, turnoverRate: Double? = nil, marketValue: Double? = nil) {
        self.code = code
        self.reason = reason
        self.form = form
        self.highDays = highDays
        self.orderAmount = orderAmount
        self.openNum = openNum
        self.firstSeal = firstSeal
        self.lastSeal = lastSeal
        self.boards = boards
        self.boardsText = boardsText
        self.price = price
        self.changePct = changePct
        self.turnoverRate = turnoverRate
        self.marketValue = marketValue
    }
}

public enum LimitUpReasonSource {

    /// 拉取某交易日同花顺涨停池的补齐字段（按代码索引）。失败返回 nil；当天无涨停返回空字典。
    public static func fetch(date: String) -> [String: LimitUpReason]? {
        DataSourceRegistry.timed(.limitUpReason) { fetchImpl(date: date) }
    }

    static func fetchImpl(date: String) -> [String: LimitUpReason]? {
        let day = date.replacingOccurrences(of: "-", with: "")
        guard day.count == 8, Int(day) != nil else { return nil }
        var collected: [LimitUpReason] = []
        var total = -1
        var page = 1
        while page <= 5 {
            guard let url = pageURL(date: day, page: page),
                  let text = DataSources.httpGet(url, timeout: 10,
                                                 referer: DataSourceEndpoints.thsDataReferer),
                  let (rows, pageTotal) = parsePage(text, page: page) else { return nil }
            total = pageTotal
            collected.append(contentsOf: rows)
            if collected.count >= pageTotal || rows.isEmpty { break }
            page += 1
        }
        guard total >= 0, collected.count >= total else { return nil }
        var map: [String: LimitUpReason] = [:]
        for r in collected where !r.code.isEmpty { map[r.code] = r }
        return map
    }

    static func pageURL(date: String, page: Int) -> String? {
        var c = URLComponents(string: DataSourceEndpoints.thsLimitUpPool)
        c?.queryItems = [
            URLQueryItem(name: "page", value: String(page)),
            URLQueryItem(name: "limit", value: "200"),
            URLQueryItem(name: "field", value: "199112,10,9001,330323,330324,330325,9002,330329,133971,133970,1968584,3475914,9003,9004"),
            URLQueryItem(name: "order_field", value: "330324"),
            URLQueryItem(name: "order_type", value: "0"),
            URLQueryItem(name: "date", value: date),
            URLQueryItem(name: "filter", value: "HS,GEM2STAR"),
        ]
        return c?.url?.absoluteString
    }

    /// 解析一页响应：返回（行, page.total）。`status_code != 0` 或结构缺失 → nil。
    static func parsePage(_ text: String, page: Int) -> ([LimitUpReason], Int)? {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let code = json["status_code"] as? Int, code != 0 { return nil }
        guard let d = json["data"] as? [String: Any] else { return nil }
        let pageObj = d["page"] as? [String: Any]
        let total = intValue(pageObj?["total"]) ?? 0
        let info = d["info"] as? [[String: Any]] ?? []
        let rows = info.compactMap(parseItem)
        return (rows, total)
    }

    static func parseItem(_ item: [String: Any]) -> LimitUpReason? {
        let code = stringValue(item["code"])
        guard !code.isEmpty else { return nil }
        let highDays = stringValue(item["high_days"])
        let rawValue = doubleValue(item["high_days_value"])
        let boards: Int
        if let rawValue, rawValue > 0 {
            boards = max(1, Int(rawValue) / 65536)
        } else {
            boards = 1
        }
        return LimitUpReason(
            code: code,
            reason: stringValue(item["reason_type"]).trimmingCharacters(in: .whitespacesAndNewlines),
            form: stringValue(item["limit_up_type"]),
            highDays: highDays,
            orderAmount: doubleValue(item["order_amount"]) ?? 0,
            openNum: intValue(item["open_num"]) ?? 0,
            firstSeal: hms(item["first_limit_up_time"]),
            lastSeal: hms(item["last_limit_up_time"]),
            boards: boards,
            boardsText: highDays.isEmpty ? "\(boards)板" : highDays,
            price: doubleValue(item["latest"]),
            changePct: doubleValue(item["change_rate"]),
            turnoverRate: doubleValue(item["turnover_rate"]),
            marketValue: doubleValue(item["currency_value"])
        )
    }

    /// 同花顺涨停池的时间是 Unix 秒（字符串或数字）→ 北京时间 "HH:mm:ss"。
    static func hms(_ raw: Any?) -> String {
        guard let sec = doubleValue(raw), sec > 0 else { return "" }
        let date = Date(timeIntervalSince1970: sec)
        return ChinaTime.hhmmss(date)
    }

    // MARK: JSON 标量容错（同花顺混用字符串 / 数字 / null）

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