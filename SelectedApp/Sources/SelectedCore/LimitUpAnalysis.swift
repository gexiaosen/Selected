import Foundation

/// 涨停强度图的一个点（按交易日升序）。
public struct LimitUpStrengthPoint: Identifiable, Equatable, Sendable {
    /// 交易日 `yyyy-MM-dd`
    public let date: String
    /// 连板数（首板 = 1）
    public let boards: Int
    /// 封板资金（元）
    public let sealFund: Double

    public var id: String { date }
}

/// 个股涨停分析（基于库内涨停池历史，只展示、不参与评分）。
public struct LimitUpAnalysis: Equatable, Sendable {
    /// 全部涨停记录（按交易日升序）
    public let records: [LimitUpRecord]
    /// 涨停次数
    public let count: Int
    /// 最高连板
    public let maxBoards: Int
    /// 最近一次涨停
    public let latest: LimitUpRecord?
    /// 涨停强度序列（最近 16 次，按日期升序）
    public let strength: [LimitUpStrengthPoint]

    public init(records: [LimitUpRecord]) {
        let sorted = records.sorted { $0.date < $1.date }
        self.records = sorted
        self.count = sorted.count
        self.maxBoards = sorted.map(\.boards).max() ?? 0
        self.latest = sorted.last
        self.strength = sorted.suffix(16).map {
            LimitUpStrengthPoint(date: $0.date, boards: max(1, $0.boards), sealFund: $0.sealFund)
        }
    }
}

/// 涨停天梯的一组（同一连板高度）。
public struct LimitUpLadderGroup: Identifiable, Equatable, Sendable {
    /// 连板数（首板 = 1）
    public let boards: Int
    /// 分组标题：首板 / 2 板 / 3 板 …
    public let title: String
    /// 该高度总只数
    public let total: Int
    /// 组内行（封单额降序）
    public let rows: [LimitUpRecord]

    public var id: Int { boards }
}

/// 涨停天梯：按连板高度从高到低分组，组内按封单额降序（与爱盯盘同口径）。
public enum LimitUpLadder {

    public static func groups(from rows: [LimitUpRecord]) -> [LimitUpLadderGroup] {
        var map: [Int: [LimitUpRecord]] = [:]
        for r in rows {
            let b = max(1, r.boards)
            map[b, default: []].append(r)
        }
        return map.keys.sorted(by: >).map { boards in
            let list = (map[boards] ?? []).sorted { a, b in
                if a.sealFund != b.sealFund { return a.sealFund > b.sealFund }
                if a.firstSeal != b.firstSeal { return a.firstSeal < b.firstSeal }
                return a.code < b.code
            }
            return LimitUpLadderGroup(boards: boards,
                                      title: boards <= 1 ? "首板" : "\(boards) 板",
                                      total: list.count,
                                      rows: list)
        }
    }
}