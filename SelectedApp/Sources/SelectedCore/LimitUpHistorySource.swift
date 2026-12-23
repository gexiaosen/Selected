import Foundation

/// 个股涨停分析的一条（对齐爱盯盘 limit 页签：按交易日回看同花顺涨停池）。
public struct LimitUpHistoryPoint: Identifiable, Equatable, Sendable {
    public let date: String
    public let boards: Int
    public let boardsText: String
    public let reason: String
    public let firstLimitTime: String
    public let lastLimitTime: String
    public let sealMoney: Double
    public let limitType: String
    public let price: Double?
    public let pct: Double?
    public let turnoverRate: Double?
    public let marketValue: Double?

    public var id: String { date }

    public init(date: String, boards: Int, boardsText: String, reason: String,
                firstLimitTime: String, lastLimitTime: String, sealMoney: Double,
                limitType: String, price: Double?, pct: Double?,
                turnoverRate: Double?, marketValue: Double?) {
        self.date = date
        self.boards = boards
        self.boardsText = boardsText
        self.reason = reason
        self.firstLimitTime = firstLimitTime
        self.lastLimitTime = lastLimitTime
        self.sealMoney = sealMoney
        self.limitType = limitType
        self.price = price
        self.pct = pct
        self.turnoverRate = turnoverRate
        self.marketValue = marketValue
    }
}

/// 同花顺涨停分析：交易日列表 + 每个交易日涨停池按代码筛选（最近 20/40/60 日）。
public enum LimitUpHistorySource {

    /// 交易日列表（同花顺 `dataapi/transaction/market/v1/trade_day`）
    public static let tradeDayURL = "https://data.10jqka.com.cn/dataapi/transaction/market/v1/trade_day"

    /// 纯解析：交易日列表响应 → 升序 `yyyy-MM-dd`；失败返回 nil。
    public static func parseTradeDays(_ text: String) -> [String]? {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let code = json["status_code"] as? Int, code != 0 { return nil }
        guard let d = json["data"] as? [String: Any],
              let list = d["trade_day_list"] as? [String] else { return nil }
        let days = list.filter { $0.count == 10 && $0[$0.index($0.startIndex, offsetBy: 4)] == "-" }
        return days.sorted()
    }

    /// 抓取某只股票最近 `limit` 个交易日的涨停记录（新 → 旧）。
    ///
    /// - Returns: `nil` = 交易日列表没取到（失败）；`[]` = 成功但近期没有涨停记录。
    public static func fetch(code: String, limit: Int = 20) -> [LimitUpHistoryPoint]? {
        guard let text = DataSources.httpGet(tradeDayURL, timeout: 10,
                                             referer: DataSourceEndpoints.thsDataReferer),
              let days = parseTradeDays(text) else { return nil }
        let digits = StockQuotes.digits(code)
        guard digits.count == 6 else { return nil }
        let picked = Array(days.suffix(max(1, limit))).reversed().map { String($0) }
        guard !picked.isEmpty else { return [] }

        let lock = NSLock()
        var results = [LimitUpHistoryPoint?](repeating: nil, count: picked.count)
        let sem = DispatchSemaphore(value: 3)
        let group = DispatchGroup()
        for (idx, day) in picked.enumerated() {
            sem.wait()
            group.enter()
            DispatchQueue.global(qos: .utility).async {
                let reason = LimitUpReasonSource.fetch(date: day)?[digits]
                lock.lock()
                if let r = reason {
                    results[idx] = LimitUpHistoryPoint(
                        date: day,
                        boards: r.boards,
                        boardsText: r.boardsText,
                        reason: r.reason.isEmpty ? "涨停池未给出原因" : r.reason,
                        firstLimitTime: r.firstSeal,
                        lastLimitTime: r.lastSeal,
                        sealMoney: r.orderAmount,
                        limitType: r.form,
                        price: r.price,
                        pct: r.changePct,
                        turnoverRate: r.turnoverRate,
                        marketValue: r.marketValue)
                }
                lock.unlock()
                sem.signal()
                group.leave()
            }
        }
        group.wait()
        return results.compactMap { $0 }
    }
}
