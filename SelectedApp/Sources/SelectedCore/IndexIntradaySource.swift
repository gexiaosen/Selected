import Foundation

/// 指数单日分时（1 分钟）。
public struct IndexIntradayDay: Sendable {
    /// 交易日 `yyyy-MM-dd`
    public let date: String
    /// 该日昨收（用于分时基准线 / 涨跌幅）；最早一天源未给时可能为 nil
    public let previousClose: Double?
    /// 交易时段 09:30–11:30 / 13:00–15:00 的逐分钟点（累计量 / 累计额）
    public let points: [MinutePoint]

    public init(date: String, previousClose: Double?, points: [MinutePoint]) {
        self.date = date
        self.previousClose = previousClose
        self.points = points
    }

    /// 最新价（最后一点的收盘价）
    public var lastPrice: Double? { points.last?.price }
    public var openPrice: Double? { points.first?.price }
    public var highPrice: Double? { points.map(\.price).max() }
    public var lowPrice: Double? { points.map(\.price).min() }
    /// 当日成交额（元，最后一点累计额）
    public var amount: Double? { points.last?.amount }
    public var change: Double? {
        guard let p = lastPrice, let pre = previousClose, pre > 0 else { return nil }
        return p - pre
    }
    public var changePct: Double? {
        guard let c = change, let pre = previousClose, pre > 0 else { return nil }
        return c / pre * 100
    }
}

/// 大盘指数历史分时（东财 trends2 `ndays=5`，一次返回最近 5 个交易日逐分钟）。
///
/// ## 口径
/// · 腾讯 history/minute 对指数只返回当日；指数历史分时改走东财 `trends2` 的 `ndays=5`；
/// · 每行 `yyyy-MM-dd HH:mm,open,close,high,low,volume,amount,avgPrice`：
///   `volume/amount` 是**逐分钟增量** → 解析时按日累加成累计值（与个股分时同槽位口径）；
/// · `data.preClose` 只对应最新一天；更早交易的昨收用前一日最后一点收盘价补齐，
///   最早一天没有昨收（nil，不猜）；
/// · 只展示、不落库、不参与评分 / 不进大盘灯。
public enum IndexIntradaySource {

    /// 支持的最大回看交易日数（东财 `ndays` 上限实测为 5）。
    public static let maxDays = 5

    /// `sh000001 → 1.000001`，`sz399001 → 0.399001`。
    public static func secid(for fullCode: String) -> String? {
        let lower = fullCode.lowercased()
        let digits = lower.filter { $0.isASCII && $0.isNumber }
        guard digits.count == 6 else { return nil }
        if lower.hasPrefix("sh") { return "1.\(digits)" }
        if lower.hasPrefix("sz") || lower.hasPrefix("bj") { return "0.\(digits)" }
        return nil
    }

    /// 拼 URL（`ndays` 限制在 1…maxDays）。
    static func url(fullCode: String, ndays: Int) -> String? {
        guard let secid = secid(for: fullCode) else { return nil }
        let n = max(1, min(maxDays, ndays))
        return DataSourceEndpoints.eastmoneyMinute
            + "?secid=\(secid)&ndays=\(n)&iscr=0"
            + "&fields1=f1,f2,f3,f4,f5,f6,f7,f8,f9,f10,f11,f12,f13,f14"
            + "&fields2=f51,f52,f53,f54,f55,f56,f57,f58"
    }

    /// 取最近 `ndays` 个交易日分时（日期升序）。
    public static func fetch(fullCode: String, ndays: Int = maxDays) async -> [IndexIntradayDay]? {
        await DataSourceRegistry.timedAsync(.indexIntraday) {
            await fetchImpl(fullCode: fullCode, ndays: ndays)
        }
    }

    static func fetchImpl(fullCode: String, ndays: Int) async -> [IndexIntradayDay]? {
        guard let urlString = url(fullCode: fullCode, ndays: ndays),
              let url = URL(string: urlString) else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 12)
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        req.setValue(DataSourceEndpoints.eastmoneyReferer, forHTTPHeaderField: "Referer")
        do {
            let data = try await HTTPFetch.get(req)
            await DataSources.throttleAfterNetworkAsync()
            guard let days = parse(data), !days.isEmpty else {
                DataSources.recordFetchFailure(DataSourceEndpoints.eastmoneyMinute,
                                               "指数历史分时返回空/解析失败")
                return nil
            }
            return days
        } catch {
            await DataSources.throttleAfterNetworkAsync()
            DataSources.recordFetchFailure(DataSourceEndpoints.eastmoneyMinute,
                                           "指数历史分时请求失败：\(String(describing: error))")
            return nil
        }
    }

    /// 纯解析：`data.trends[]` → 按交易日分组（升序）。
    public static func parse(_ data: Data) -> [IndexIntradayDay]? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dict = json["data"] as? [String: Any],
              let trends = dict["trends"] as? [String], !trends.isEmpty else { return nil }
        let latestPreClose = Num.doubleOrNil(dict["preClose"]).flatMap { $0 > 0 ? $0 : nil }

        struct DayBuilder {
            var date: String
            var points: [MinutePoint]
            var cumVolume: Double
            var cumAmount: Double
        }
        var builders: [DayBuilder] = []
        for line in trends {
            let fields = line.split(separator: ",", omittingEmptySubsequences: false)
            guard fields.count >= 7 else { continue }
            let stamp = fields[0].split(separator: " ")
            guard stamp.count >= 2 else { continue }
            let date = String(stamp[0])
            guard date.count == 10 else { continue }
            let hhmm = String(stamp[1].prefix(5))
            guard hhmm.count == 5, let hm = Int(hhmm.replacingOccurrences(of: ":", with: "")),
                  isTradingMinute(hm) else { continue }
            guard let price = Double(fields[2]), price > 0 else { continue }
            let vol = Double(fields[5]) ?? 0
            let amt = Double(fields[6]) ?? 0
            if builders.last?.date != date {
                builders.append(DayBuilder(date: date, points: [], cumVolume: 0, cumAmount: 0))
            }
            builders[builders.count - 1].cumVolume += max(0, vol)
            builders[builders.count - 1].cumAmount += max(0, amt)
            let point = MinutePoint(time: hhmm, price: price,
                                    volume: builders[builders.count - 1].cumVolume,
                                    amount: builders[builders.count - 1].cumAmount)
            builders[builders.count - 1].points.append(point)
        }
        let valid = builders.filter { !$0.points.isEmpty }
        guard !valid.isEmpty else { return nil }

        // 昨收：最新一天用源给的 preClose；更早的交易日用前一日最后收盘价。
        var days: [IndexIntradayDay] = []
        for (i, b) in valid.enumerated() {
            let isLatest = i == valid.count - 1
            let prev: Double?
            if isLatest {
                prev = latestPreClose ?? (i > 0 ? valid[i - 1].points.last?.price : nil)
            } else {
                prev = i > 0 ? valid[i - 1].points.last?.price : nil
            }
            days.append(IndexIntradayDay(date: b.date, previousClose: prev, points: b.points))
        }
        return days
    }

    /// A 股交易时段 09:30–11:30 / 13:00–15:00（含端点）。
    static func isTradingMinute(_ hm: Int) -> Bool {
        (hm >= 930 && hm <= 1130) || (hm >= 1300 && hm <= 1500)
    }
}