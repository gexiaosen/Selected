import Foundation

/// 涨跌分布单档方向。
public enum BreadthBucketDirection: String, Sendable {
    case down, flat, up
}

/// 涨跌分布的一个跌幅/涨幅区间。
public struct BreadthBucket: Identifiable, Equatable, Sendable {
    public let id: Int
    /// 区间标签（从左到右：跌幅 → 平盘 → 涨幅）
    public let label: String
    /// 坐标轴用的短标签
    public let shortLabel: String
    public let count: Int
    public let direction: BreadthBucketDirection

    public init(id: Int, label: String, shortLabel: String, count: Int,
                direction: BreadthBucketDirection) {
        self.id = id
        self.label = label
        self.shortLabel = shortLabel
        self.count = count
        self.direction = direction
    }
}

/// 全市场涨跌分布（同花顺 `up_down_distribution` 实时口径）。
public struct BreadthDistribution: Equatable, Sendable {
    public let buckets: [BreadthBucket]
    public let up: Int
    public let down: Int
    public let flat: Int
    public let limitUp: Int
    public let limitDown: Int
    /// 源更新时间 `yyyy-MM-dd HH:mm:ss`
    public let updatedTime: String

    public init(buckets: [BreadthBucket], up: Int, down: Int, flat: Int,
                limitUp: Int, limitDown: Int, updatedTime: String) {
        self.buckets = buckets
        self.up = up
        self.down = down
        self.flat = flat
        self.limitUp = limitUp
        self.limitDown = limitDown
        self.updatedTime = updatedTime
    }

    public var maxCount: Int { buckets.map(\.count).max() ?? 0 }
    public var total: Int { up + down + flat }
}

/// 涨跌分布分段数据（同花顺 fuyao 实时接口，只展示、不落库）。
///
/// ## 口径
/// 源 `table` 按**从最跌到最涨**返回 11 档（两端的 `>10%` 分别是跌停侧 / 涨停侧），
/// 解析时按位置定向，不依赖两端重复的 key；家数汇总（up/down/flat/limit_up/limit_down）
/// 与东财市场宽度是两套口径，卡片上明确标注来源，不混用。
public enum BreadthDistributionSource {

    static let url = DataSourceEndpoints.thsUpDownDistribution

    static let bucketSpecs: [(label: String, short: String, dir: BreadthBucketDirection)] = [
        ("≤ -10%", "≤-10", .down),
        ("-10% ~ -7%", "-10~-7", .down),
        ("-7% ~ -5%", "-7~-5", .down),
        ("-5% ~ -3%", "-5~-3", .down),
        ("-3% ~ 0%", "-3~0", .down),
        ("平盘", "0", .flat),
        ("0% ~ 3%", "0~3", .up),
        ("3% ~ 5%", "3~5", .up),
        ("5% ~ 7%", "5~7", .up),
        ("7% ~ 10%", "7~10", .up),
        ("> +10%", "≥+10", .up),
    ]

    /// 抓实时涨跌分布；失败 / 结构不符 → nil（不折成 0）。
    public static func fetch() -> BreadthDistribution? {
        DataSourceRegistry.timed(.breadthDistribution) { fetchImpl() }
    }

    static func fetchImpl() -> BreadthDistribution? {
        guard let text = DataSources.httpGet(url, timeout: 10,
                                             referer: DataSourceEndpoints.thsDataReferer) else {
            DataSources.logDataSource("breadth_dist", "http_failed", url)
            return nil
        }
        defer { DataSources.throttleAfterNetwork() }
        guard let result = parse(text) else {
            DataSources.logDataSource("breadth_dist", "parse_failed", "响应结构不符合预期")
            return nil
        }
        return result
    }

    /// 纯解析：`status_code == 0` 且 `data.table` 恰为 11 档。
    public static func parse(_ text: String) -> BreadthDistribution? {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let code = json["status_code"] as? Int, code != 0 { return nil }
        guard let d = json["data"] as? [String: Any],
              let table = d["table"] as? [[String: Any]],
              table.count == bucketSpecs.count else { return nil }

        var buckets: [BreadthBucket] = []
        for (i, row) in table.enumerated() {
            guard let count = intValue(row["value"]) else { return nil }
            let spec = bucketSpecs[i]
            buckets.append(BreadthBucket(id: i, label: spec.label, shortLabel: spec.short,
                                         count: max(0, count), direction: spec.dir))
        }
        return BreadthDistribution(
            buckets: buckets,
            up: intValue(d["up"]) ?? buckets.filter { $0.direction == .up }.map(\.count).reduce(0, +),
            down: intValue(d["down"]) ?? buckets.filter { $0.direction == .down }.map(\.count).reduce(0, +),
            flat: intValue(d["flat"]) ?? (buckets.first { $0.direction == .flat }?.count ?? 0),
            limitUp: intValue(d["limit_up"]) ?? 0,
            limitDown: intValue(d["limit_down"]) ?? 0,
            updatedTime: stringValue(d["last_update_time"]))
    }

    private static func intValue(_ v: Any?) -> Int? {
        if let i = v as? Int { return i }
        if let d = v as? Double { return Int(d) }
        if let n = v as? NSNumber { return n.intValue }
        if let s = v as? String { return Int(s) }
        return nil
    }

    private static func stringValue(_ v: Any?) -> String {
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return ""
    }
}