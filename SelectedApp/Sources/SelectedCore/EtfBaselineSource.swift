import Foundation

/// 历史同时段基线：新浪 5 分钟 K（`scale=5`，`datalen=1500` ≈ 最近 30 个交易日的 48 格）。
///
/// ## 为什么不用现有 `DataSources.fetch5minBars`
/// 那条路径 `datalen=240`（只够 5 个交易日），且为了尾盘分时结构把缺失当"整轮作废"。
/// 基线需要 **20 个完整交易日**、并且缺 `amount` 时按 `close × volume` 估算（如实标 `estimated`）。
public enum EtfBaselineSource {

    /// 抓取并构建某只 ETF 的基线。失败返回 nil（调用方保留旧基线，不覆盖成空）。
    public static func fetch(symbol: String, beforeDate: String) async -> EtfBaseline? {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .utility).async {
                cont.resume(returning: fetchSync(symbol: symbol, beforeDate: beforeDate))
            }
        }
    }

    static func fetchSync(symbol: String, beforeDate: String) -> EtfBaseline? {
        let url = DataSourceEndpoints.sinaKLine + "var%20_etf_\(symbol)_m5/"
            + "CN_MarketDataService.getKLineData?symbol=\(symbol)&scale=5&ma=no&datalen=1500"
        guard let text = DataSources.httpGet(url, timeout: 10,
                                             referer: DataSourceEndpoints.sinaFinanceReferer) else {
            return nil
        }
        return parse(text, symbol: symbol, beforeDate: beforeDate)
    }

    /// 纯解析（可离线单测）。
    public static func parse(_ text: String, symbol: String, beforeDate: String) -> EtfBaseline? {
        guard let inner = DataSources.jsonpBody(text),
              let rows = (try? JSONSerialization.jsonObject(with: Data(inner.utf8))) as? [[String: Any]] else {
            return nil
        }
        var bars: [Bar] = []
        for d in rows {
            guard let stamp = d["day"] as? String,
                  let close = Num.doubleOrNil(d["close"]), close > 0,
                  let volume = Num.doubleOrNil(d["volume"]), volume >= 0 else { continue }
            // "2026-12-11 14:55:00" → 日期 + 分钟
            guard let space = stamp.firstIndex(of: " ") else { continue }
            let date = String(stamp[..<space])
            let hm = stamp[stamp.index(after: space)...].split(separator: ":")
            guard hm.count >= 2, let h = Int(hm[0]), let m = Int(hm[1]) else { continue }
            let minute = h * 60 + m
            guard EtfBaseline.labels.contains(minute) else { continue }
            let amount = Num.doubleOrNil(d["amount"])
            bars.append(Bar(date: date, minute: minute, close: close, volume: volume, amount: amount))
        }
        return build(bars, symbol: symbol, beforeDate: beforeDate)
    }

    struct Bar: Equatable {
        let date: String
        let minute: Int
        let close: Double
        let volume: Double
        /// 新浪 5 分钟 K 通常**不给成交额** → nil 时按 close × volume 估算
        let amount: Double?
    }

    /// 按日聚合成 48 格。只收 `beforeDate` 之前、48 格齐全、总额 > 0 的交易日，保留最近 20 个。
    static func build(_ bars: [Bar], symbol: String, beforeDate: String) -> EtfBaseline? {
        var byDay: [String: [Int: (amount: Double, estimated: Bool)]] = [:]
        for bar in bars where bar.date < beforeDate {
            let amount = bar.amount ?? (bar.close * bar.volume)
            let estimated = bar.amount == nil
            byDay[bar.date, default: [:]][bar.minute] = (amount, estimated)
        }
        var days: [EtfBaselineDay] = []
        for date in byDay.keys.sorted() {
            guard let row = byDay[date] else { continue }
            guard row.count == EtfBaseline.labels.count else { continue }
            let amounts = EtfBaseline.labels.compactMap { row[$0]?.amount }
            guard amounts.count == EtfBaseline.labels.count,
                  amounts.reduce(0, +) > 0 else { continue }
            let estimated = EtfBaseline.labels.contains { row[$0]?.estimated == true }
            days.append(EtfBaselineDay(date: date, amounts: amounts, estimated: estimated))
        }
        guard !days.isEmpty else { return nil }
        return EtfBaseline(symbol: symbol, asOf: beforeDate, days: Array(days.suffix(20)))
    }
}