import Foundation

/// 涨停池概览（看板「涨停梯队」卡）：纯计算，不触网、不碰库。
public struct LimitUpSummary: Equatable, Sendable {
    public struct IndustryCount: Equatable, Sendable {
        public let name: String
        public let count: Int
        public init(name: String, count: Int) {
            self.name = name
            self.count = count
        }
    }

    public let date: String
    public let count: Int
    public let consecutive: Int
    public let maxBoards: Int
    public let sealFundYi: Double
    public let resealed: Int
    public let topIndustries: [IndustryCount]

    public init(date: String, count: Int, consecutive: Int, maxBoards: Int,
                sealFundYi: Double, resealed: Int, topIndustries: [IndustryCount]) {
        self.date = date
        self.count = count
        self.consecutive = consecutive
        self.maxBoards = maxBoards
        self.sealFundYi = sealFundYi
        self.resealed = resealed
        self.topIndustries = topIndustries
    }

    public static func compute(date: String, records: [LimitUpRecord]) -> LimitUpSummary {
        guard !records.isEmpty else {
            return LimitUpSummary(date: date, count: 0, consecutive: 0, maxBoards: 0,
                                  sealFundYi: 0, resealed: 0, topIndustries: [])
        }
        let consecutive = records.filter { $0.boards >= 2 }.count
        let maxBoards = records.map(\.boards).max() ?? 0
        let seal = records.reduce(0.0) { $0 + $1.sealFund }
        let resealed = records.filter { $0.brokenCount > 0 }.count
        let byIndustry = Dictionary(grouping: records.filter { !$0.industry.isEmpty },
                                    by: \.industry)
        let top = byIndustry.map { IndustryCount(name: $0.key, count: $0.value.count) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }
        return LimitUpSummary(date: date, count: records.count, consecutive: consecutive,
                              maxBoards: maxBoards, sealFundYi: seal / 100_000_000,
                              resealed: resealed, topIndustries: Array(top.prefix(3)))
    }
}
