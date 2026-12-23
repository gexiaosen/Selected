import Foundation

/// 「昨成交」的取数：
/// 1. 优先读库内上一交易日 `market_breadth` 快照的沪深成交额；
/// 2. 库里没有（比如首次安装 / 历史缺口）→ 用上证 + 深证上一交易日日 K 成交额之和兜底。
public enum MarketBreadthPrevious {

    public static func stored(before date: String) -> MarketBreadthSnapshot? {
        guard !date.isEmpty else { return nil }
        for day in MarketBreadthStore.days() where day < date {
            if let snap = MarketBreadthStore.day(day), snap.totalAmount > 0 { return snap }
        }
        return nil
    }

    /// 兜底：取 `date` 之前最近一个交易日的上证 + 深证日 K 成交额之和（元）；任一缺失返回 nil。
    public static func fallbackAmount(before date: String) -> Double? {
        guard !date.isEmpty, let beg = ChinaTime.shiftDays(date, -35) else { return nil }
        let sh = HistoryBarsSource.fetchIndex("sh000001", beg: beg, end: date)
        let sz = HistoryBarsSource.fetchIndex("sz399001", beg: beg, end: date)
        guard let shBar = sh.last(where: { $0.day < date }),
              let szBar = sz.last(where: { $0.day < date }),
              shBar.amount > 0, szBar.amount > 0 else { return nil }
        return shBar.amount + szBar.amount
    }
}
