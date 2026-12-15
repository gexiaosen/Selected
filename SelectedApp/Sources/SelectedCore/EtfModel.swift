import Foundation

// MARK: - ETF 异动监控：数据模型
//
// 口径来自「ETF 集中成交观察」类项目的规则思路（公开行情 + 规则观察）。
// ⚠ 本模块**不识别交易者身份**：所有输出都是"规则观察信号"，不是"某类资金已买入"的事实。
//   写文案时不得把 `疑似` 去掉，也不得把成交额说成净流入。

/// 监控清单里的一只 ETF。
public struct EtfFund: Codable, Equatable, Sendable, Identifiable {
    public let code: String          // 6 位数字代码
    public var name: String
    /// 跟踪标的（展示与「指数类别共振」判据用）
    public var indexName: String
    public var group: EtfGroup

    public init(code: String, name: String, indexName: String, group: EtfGroup) {
        self.code = code
        self.name = name
        self.indexName = indexName
        self.group = group
    }

    public var id: String { code }

    /// 带市场前缀的完整代码：5 开头 = 沪市，否则深市（场内基金口径）。
    public var symbol: String { (code.hasPrefix("5") ? "sh" : "sz") + code }

    /// 指数类别归一（同一指数不同基金算一类；空/无跟踪标的各自单列，不参与共振计数）
    public var indexCategory: String {
        let raw = indexName.trimmingCharacters(in: .whitespaces)
        if raw.isEmpty || raw == "无跟踪标的" { return "无跟踪标的:" + code }
        return raw
    }
}

public enum EtfGroup: String, Codable, Sendable, CaseIterable {
    case core    // 重点：参与全池方向与共振
    case watch   // 观察：只做单只观察

    public var title: String { self == .core ? "重点" : "观察" }
}

/// 基线的统计口径。
///
/// 同一时段的历史均额有三种取法，倍数高低差得很大：
/// - `mean`：老口径。前几天也放过量时均值被抬高 → 今天的真实异动被稀释。
/// - `median`：默认。抗异常值，倍数更接近"这一次比平时多多少"。
/// - `trimmed`：去掉最高/最低各一天后的均值，居中。
public enum EtfBaselineStat: String, Codable, Sendable, Hashable, CaseIterable {
    case mean, median, trimmed

    public var title: String {
        switch self {
        case .mean: return "均值"
        case .median: return "中位数"
        case .trimmed: return "截尾均值"
        }
    }

    public var note: String {
        switch self {
        case .mean: return "异常放量日会抬高分母，倍数偏低"
        case .median: return "抗异常值，倍数更接近真实异动（推荐）"
        case .trimmed: return "去掉最高、最低各一天再平均"
        }
    }
}

/// 监控参数（全部可调，默认值与规则口径一致）。
///
/// ⚠ **新增字段必须走 `init(from:)` 的 `decodeIfPresent`**：合成的 Codable 要求每个 key 都在，
///   老库里缺一个字段就整块解码失败 → `EtfStore.settings()` 静默回落到出厂值，
///   用户的参数看着"自己变回去了"却查不出原因（2026-12-15 修）。
public struct EtfSettings: Codable, Equatable, Hashable, Sendable {
    // MARK: 开关
    /// 总开关（关掉后不采样、不生成新信号；历史仍可查）
    public var enabled = true
    /// 单只集中放量观察（阈值与标准窗口一致，只多一道成交额门槛）
    public var activityEnabled = true
    /// 早期预警（1 / 3 分钟短窗口）。⚠ 与 `activityEnabled` **互不牵连**
    public var earlyEnabled = true
    /// 系统通知开关（关掉只影响通知，页面与落库照常）
    public var notifyEnabled = true

    // MARK: 采样
    /// 采样间隔（秒）。⚠ 与自选轮询同一节奏（5 秒），改这里要同步 `EtfMonitor.tickSeconds` 的注释
    public var sampleSeconds = 5

    // MARK: 基线
    /// 取最近多少个完整交易日做同时段基线（5–20）
    public var baselineDays = 20
    /// 基线就绪门槛（少于这个天数一律「数据不足」）
    public var baselineMinDays = 5
    /// 基线过期天数（最后一个基线日距今天超过这个自然日数就停判）
    public var baselineStaleDays = 10
    /// 统计口径（均值 / 中位数 / 截尾均值）
    public var baselineStat: EtfBaselineStat = .median

    // MARK: 数据质量
    /// 行情新鲜度（秒）。默认 = max(30, 6×采样间隔)，5 秒采样即 30 秒
    public var freshSeconds = 30
    /// 滚动窗口端点容差（秒）：找不到这个容差内的点时窗口作废
    public var windowToleranceSeconds = 45
    /// 分钟序列断档阈值（秒）：相邻两点间隔超过它就视为断档
    public var holeSeconds = 100

    // MARK: 窗口与方向
    /// 标准窗口长度（分钟）
    public var windowMinutes = 5
    /// 标准窗口的放量倍数门槛
    public var volumeRatio = 2.5
    /// 主动方向差额占比门槛（|外盘−内盘| / 合计）
    public var imbalance = 0.12
    /// 单只确认的放量倍数门槛（与 `volumeRatio` 默认对齐，避免两套口径打架）
    public var activityVolumeRatio = 2.5
    /// 单只确认的窗口成交额门槛（亿元）——绝对额，只能当"够大才算数"的下限
    public var activityMinYi = 3.0

    // MARK: 早期预警
    /// 1 分钟窗口的**下限保护**（亿元）：小 ETF 的日常成交也有几百万，低于它不报
    public var earlyMinYi = 0.3
    /// 1 分钟窗口的放量倍数门槛（同时段基线比例为主判据）
    public var earlyVolumeRatio = 3.0
    /// 3 分钟窗口的下限保护（亿元）
    public var early3MinYi = 1.0
    /// 3 分钟窗口的放量倍数门槛
    public var early3VolumeRatio = 2.5
    /// 同一标的早期预警的去重窗口（分钟，同一分钟只报一次）
    public var earlyDedupMinutes = 60

    // MARK: 全池
    /// 全池窗口成交额的兜底下限（亿元）：只挡"全体没成交"的异常，不是主判据
    public var minWindowYi = 0.5
    /// 全池命中放量的**只数**门槛
    public var minHitCount = 8
    /// 全池有效覆盖门槛（0–1）
    public var minCoverage = 0.8
    /// 共振广度门槛（0–1，按**指数类别**去重）
    public var minBreadth = 0.30
    /// 连续确认所需的**新行情分钟**数
    public var confirmMinutes = 2
    /// 同类信号的冷却时长（分钟）
    public var cooldownMinutes = 10

    // MARK: 通知
    /// 每轮最多推几条早期预警
    public var notifyMaxEarly = 3
    /// 每轮最多推几条单只确认
    public var notifyMaxSingle = 2

    /// 手工维护的休市日（yyyy-MM-dd，除周末外）
    public var holidays: [String] = []

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case enabled, activityEnabled, earlyEnabled, notifyEnabled, sampleSeconds
        case baselineDays, baselineMinDays, baselineStaleDays, baselineStat
        case freshSeconds, windowToleranceSeconds, holeSeconds
        case windowMinutes, volumeRatio, imbalance, activityVolumeRatio, activityMinYi
        case earlyMinYi, earlyVolumeRatio, early3MinYi, early3VolumeRatio, earlyDedupMinutes
        case minWindowYi, minHitCount, minCoverage, minBreadth, confirmMinutes, cooldownMinutes
        case notifyMaxEarly, notifyMaxSingle, holidays
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = EtfSettings()
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? d.enabled
        activityEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .activityEnabled)) ?? d.activityEnabled
        earlyEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .earlyEnabled)) ?? d.earlyEnabled
        notifyEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .notifyEnabled)) ?? d.notifyEnabled
        sampleSeconds = (try? c.decodeIfPresent(Int.self, forKey: .sampleSeconds)) ?? d.sampleSeconds

        baselineDays = (try? c.decodeIfPresent(Int.self, forKey: .baselineDays)) ?? d.baselineDays
        baselineMinDays = (try? c.decodeIfPresent(Int.self, forKey: .baselineMinDays)) ?? d.baselineMinDays
        baselineStaleDays = (try? c.decodeIfPresent(Int.self, forKey: .baselineStaleDays)) ?? d.baselineStaleDays
        baselineStat = (try? c.decodeIfPresent(EtfBaselineStat.self, forKey: .baselineStat)) ?? d.baselineStat

        freshSeconds = (try? c.decodeIfPresent(Int.self, forKey: .freshSeconds)) ?? d.freshSeconds
        windowToleranceSeconds = (try? c.decodeIfPresent(Int.self, forKey: .windowToleranceSeconds)) ?? d.windowToleranceSeconds
        holeSeconds = (try? c.decodeIfPresent(Int.self, forKey: .holeSeconds)) ?? d.holeSeconds

        windowMinutes = (try? c.decodeIfPresent(Int.self, forKey: .windowMinutes)) ?? d.windowMinutes
        volumeRatio = (try? c.decodeIfPresent(Double.self, forKey: .volumeRatio)) ?? d.volumeRatio
        imbalance = (try? c.decodeIfPresent(Double.self, forKey: .imbalance)) ?? d.imbalance
        activityVolumeRatio = (try? c.decodeIfPresent(Double.self, forKey: .activityVolumeRatio)) ?? d.activityVolumeRatio
        activityMinYi = (try? c.decodeIfPresent(Double.self, forKey: .activityMinYi)) ?? d.activityMinYi

        earlyMinYi = (try? c.decodeIfPresent(Double.self, forKey: .earlyMinYi)) ?? d.earlyMinYi
        earlyVolumeRatio = (try? c.decodeIfPresent(Double.self, forKey: .earlyVolumeRatio)) ?? d.earlyVolumeRatio
        early3MinYi = (try? c.decodeIfPresent(Double.self, forKey: .early3MinYi)) ?? d.early3MinYi
        early3VolumeRatio = (try? c.decodeIfPresent(Double.self, forKey: .early3VolumeRatio)) ?? d.early3VolumeRatio
        earlyDedupMinutes = (try? c.decodeIfPresent(Int.self, forKey: .earlyDedupMinutes)) ?? d.earlyDedupMinutes

        minWindowYi = (try? c.decodeIfPresent(Double.self, forKey: .minWindowYi)) ?? d.minWindowYi
        minHitCount = (try? c.decodeIfPresent(Int.self, forKey: .minHitCount)) ?? d.minHitCount
        minCoverage = (try? c.decodeIfPresent(Double.self, forKey: .minCoverage)) ?? d.minCoverage
        minBreadth = (try? c.decodeIfPresent(Double.self, forKey: .minBreadth)) ?? d.minBreadth
        confirmMinutes = (try? c.decodeIfPresent(Int.self, forKey: .confirmMinutes)) ?? d.confirmMinutes
        cooldownMinutes = (try? c.decodeIfPresent(Int.self, forKey: .cooldownMinutes)) ?? d.cooldownMinutes

        notifyMaxEarly = (try? c.decodeIfPresent(Int.self, forKey: .notifyMaxEarly)) ?? d.notifyMaxEarly
        notifyMaxSingle = (try? c.decodeIfPresent(Int.self, forKey: .notifyMaxSingle)) ?? d.notifyMaxSingle
        holidays = (try? c.decodeIfPresent([String].self, forKey: .holidays)) ?? d.holidays
    }

    /// 逐项夹取到可用区间。⚠ 越界值**静默修正**而不是拒绝保存：这里没有"用户能填坏"的通道，
    /// 只有历史版本 / 手改数据库进来的脏值。
    public func validated() -> EtfSettings {
        var v = self
        v.sampleSeconds = clamp(sampleSeconds, 3, 60)
        v.baselineDays = clamp(baselineDays, 5, 20)
        v.baselineMinDays = clamp(baselineMinDays, 3, 20)
        v.baselineStaleDays = clamp(baselineStaleDays, 3, 60)
        v.freshSeconds = clamp(freshSeconds, 10, 600)
        v.windowToleranceSeconds = clamp(windowToleranceSeconds, 15, 180)
        v.holeSeconds = clamp(holeSeconds, 30, 300)
        v.windowMinutes = clamp(windowMinutes, 1, 15)
        v.volumeRatio = clamp(volumeRatio, 1.0, 10.0)
        v.imbalance = clamp(imbalance, 0.0, 0.9)
        v.minWindowYi = clamp(minWindowYi, 0.05, 100.0)
        v.minHitCount = clamp(minHitCount, 1, 30)
        v.minCoverage = clamp(minCoverage, 0.1, 1.0)
        v.minBreadth = clamp(minBreadth, 0.0, 1.0)
        v.confirmMinutes = clamp(confirmMinutes, 1, 5)
        v.cooldownMinutes = clamp(cooldownMinutes, 1, 120)
        v.activityVolumeRatio = clamp(activityVolumeRatio, 1.0, 10.0)
        v.activityMinYi = clamp(activityMinYi, 0.1, 100.0)
        v.earlyMinYi = clamp(earlyMinYi, 0.05, 100.0)
        v.earlyVolumeRatio = clamp(earlyVolumeRatio, 1.0, 10.0)
        v.early3MinYi = clamp(early3MinYi, 0.05, 100.0)
        v.early3VolumeRatio = clamp(early3VolumeRatio, 1.0, 10.0)
        v.earlyDedupMinutes = clamp(earlyDedupMinutes, 5, 240)
        v.notifyMaxEarly = clamp(notifyMaxEarly, 0, 10)
        v.notifyMaxSingle = clamp(notifyMaxSingle, 0, 10)
        v.holidays = holidays.filter { $0.count == 10 }
        return v
    }

    private func clamp(_ x: Double, _ lo: Double, _ hi: Double) -> Double {
        Swift.min(Swift.max(x, lo), hi)
    }
    private func clamp(_ x: Int, _ lo: Int, _ hi: Int) -> Int {
        Swift.min(Swift.max(x, lo), hi)
    }
}

/// 一次采样的 ETF 行情快照。
public struct EtfQuote: Codable, Equatable, Sendable {
    public let symbol: String        // sh510300
    public let code: String
    public let name: String
    public let ts: Date              // 源侧行情时间
    public let price: Double
    public let prevClose: Double
    public let pct: Double           // 当日涨跌幅（%）
    public let amountYuan: Double    // 当日累计成交额（元）
    public let volumeLots: Double    // 当日累计成交量（手）
    /// 外盘 / 内盘（手）。成对出现；nil = 该源没有主动方向字段
    public let outerLots: Double?
    public let innerLots: Double?
    public let source: String
    /// 近价五档（仅腾讯；辅助证据，不单独触发信号）
    public let book: EtfBook?

    public init(symbol: String, code: String, name: String, ts: Date, price: Double,
                prevClose: Double, pct: Double, amountYuan: Double, volumeLots: Double,
                outerLots: Double?, innerLots: Double?, source: String, book: EtfBook?) {
        self.symbol = symbol
        self.code = code
        self.name = name
        self.ts = ts
        self.price = price
        self.prevClose = prevClose
        self.pct = pct
        self.amountYuan = amountYuan
        self.volumeLots = volumeLots
        self.outerLots = outerLots
        self.innerLots = innerLots
        self.source = source
        self.book = book
    }

    /// 源侧时间在当日的分钟数（含秒的小数）
    public var minuteOfDay: Double {
        let c = ChinaTime.calendar.dateComponents([.hour, .minute, .second], from: ts)
        return Double((c.hour ?? 0) * 60 + (c.minute ?? 0)) + Double(c.second ?? 0) / 60
    }

    public var dayString: String { ChinaTime.day(ts) }
}

/// 近价五档汇总（亿元）——只取距现价 0.3% 以内的档位。
public struct EtfBook: Codable, Equatable, Sendable {
    public let bidYi: Double
    public let askYi: Double

    public init(bidYi: Double, askYi: Double) {
        self.bidYi = bidYi
        self.askYi = askYi
    }

    public var imbalance: Double? {
        let total = bidYi + askYi
        return total > 0 ? (bidYi - askYi) / total : nil
    }
}

/// 一个完整历史交易日的 48 格五分钟成交额（元）。
public struct EtfBaselineDay: Codable, Equatable, Sendable {
    public let date: String
    /// 与 `EtfBaseline.labels` 一一对应
    public let amounts: [Double]
    public let estimated: Bool

    public init(date: String, amounts: [Double], estimated: Bool) {
        self.date = date
        self.amounts = amounts
        self.estimated = estimated
    }
}

/// 某只 ETF 的历史同时段基线。
public struct EtfBaseline: Codable, Equatable, Sendable {
    public var symbol: String
    /// 抓取日期（每个交易日最多重抓一次）
    public var asOf: String
    /// 最近的完整交易日（升序，最多保留 20 个）
    public var days: [EtfBaselineDay]

    public init(symbol: String, asOf: String, days: [EtfBaselineDay]) {
        self.symbol = symbol
        self.asOf = asOf
        self.days = days
    }

    /// 五分钟时点标签：上午 09:35…11:30（24 格）+ 下午 13:05…15:00（24 格）。
    /// ⚠ 必须与新浪 `scale=5` 的 bar 收盘时点一致，否则基线永远建不起来。
    public static let labels: [Int] = Array(stride(from: 575, through: 690, by: 5))
        + Array(stride(from: 785, through: 900, by: 5))

    public var isReady: Bool { isReady(minDays: 5) }

    public func isReady(minDays: Int) -> Bool { days.count >= Swift.max(1, minDays) }
}

/// 同时段历史期望值。
public struct EtfExpectation: Equatable, Sendable {
    public let yuan: Double
    public let days: Int
    public let estimated: Bool
    /// 窗口边界不在 5 分钟整点上 → 按比例均摊（是估算，不是真实逐分钟额）
    public let interpolated: Bool
    public let lastDate: String
    /// 每日本身的窗口额（用于中位数、截尾与分位）
    public var samples: [Double] = []
}

/// 小样本统计（纯函数，规则层与单测共用）。
public enum EtfMath {
    /// 中位数（空数组 → nil；偶数个取中间两个的平均）
    public static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        if sorted.count % 2 == 0 { return (sorted[mid - 1] + sorted[mid]) / 2 }
        return sorted[mid]
    }

    /// 去掉一个最大、一个最小后的均值（样本 < 5 时退化为均值，去掉一头不够稳）
    public static func trimmedMean(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        guard values.count >= 5 else {
            return values.reduce(0, +) / Double(values.count)
        }
        let sorted = values.sorted().dropFirst().dropLast()
        guard !sorted.isEmpty else { return nil }
        return sorted.reduce(0, +) / Double(sorted.count)
    }

    /// `value` 在样本里的分位（0–1）：≤ value 的样本占比。
    /// ⚠ 不是插值分位，只回答"今天这个数在过去 20 天里排第几成"，口径不依赖分母。
    public static func percentile(of value: Double, in values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let below = values.filter { $0 <= value }.count
        return Double(below) / Double(values.count)
    }

    /// 线性插值分位值（画基线 P10/P50/P90 用）：q ∈ 0…1
    public static func percentileValue(_ values: [Double], _ q: Double) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        guard sorted.count > 1 else { return sorted[0] }
        let pos = Swift.min(Swift.max(q, 0), 1) * Double(sorted.count - 1)
        let lo = Int(pos.rounded(.down)), hi = Swift.min(lo + 1, sorted.count - 1)
        let frac = pos - Double(lo)
        return sorted[lo] * (1 - frac) + sorted[hi] * frac
    }

    /// 按口径取一个代表值
    public static func stat(_ values: [Double], _ kind: EtfBaselineStat) -> Double? {
        guard !values.isEmpty else { return nil }
        switch kind {
        case .mean: return values.reduce(0, +) / Double(values.count)
        case .median: return median(values)
        case .trimmed: return trimmedMean(values)
        }
    }
}

extension EtfBaseline {
    /// 每个完整交易日在该窗口里的成交额（元）。窗口内的五分钟 bar 按重合分钟比例均摊。
    ///
    /// - Parameters:
    ///   - start: 窗口起点（分钟数，含小数）
    ///   - end: 窗口终点
    ///   - beforeDate: 只用这一天**之前**的完整交易日（当日数据不能进分母）
    ///   - days: 取最近几个交易日（默认 20）
    public func dailyAmounts(start: Double, end: Double, beforeDate: String,
                             days limit: Int = 20) -> [Double] {
        let usable = days.filter { $0.date < beforeDate }.suffix(Swift.max(1, limit))
        var out: [Double] = []
        for day in usable {
            guard day.amounts.count == EtfBaseline.labels.count else { continue }
            var dayAmount = 0.0
            for (label, amount) in zip(EtfBaseline.labels, day.amounts) {
                let overlap = Swift.max(0, Swift.min(end, Double(label)) - Swift.max(start, Double(label - 5)))
                dayAmount += amount * overlap / 5
            }
            out.append(dayAmount)
        }
        return out
    }

    /// 同日同时段的历史代表值（元）。窗口内的五分钟 bar 按重合分钟比例均摊。
    ///
    /// ⚠ 默认 `stat` 是**均值**只为兼容老调用点；设置里的出厂口径是中位数。
    public func expected(start: Double, end: Double, beforeDate: String,
                         stat: EtfBaselineStat = .mean,
                         days limit: Int = 20) -> EtfExpectation? {
        let usable = days.filter { $0.date < beforeDate }.suffix(Swift.max(1, limit))
        guard !usable.isEmpty else { return nil }
        let samples = dailyAmounts(start: start, end: end, beforeDate: beforeDate, days: limit)
        guard !samples.isEmpty, let value = EtfMath.stat(samples, stat) else { return nil }
        let interpolated = (start.truncatingRemainder(dividingBy: 5) != 0)
            || (end.truncatingRemainder(dividingBy: 5) != 0)
        return EtfExpectation(yuan: value,
                              days: samples.count,
                              estimated: usable.contains { $0.estimated },
                              interpolated: interpolated,
                              lastDate: usable.map(\.date).max() ?? "",
                              samples: samples)
    }

    /// 今天的窗口额在近 N 日同时段里的分位（0–1）。
    public func percentile(of amount: Double, start: Double, end: Double,
                           beforeDate: String, days limit: Int = 20) -> Double? {
        let samples = dailyAmounts(start: start, end: end, beforeDate: beforeDate, days: limit)
        return EtfMath.percentile(of: amount, in: samples)
    }
}

// MARK: - 时段

/// ETF 监控的时段判定（与 `AlertWindow.sessionRanges` 同一口径，另外暴露 pre/lunch/after）。
public enum EtfSession: String, Sendable {
    case pre, am, lunch, pm, after, closed

    public var isContinuousTrading: Bool { self == .am || self == .pm }
}

public enum EtfClock {
    /// 上海时区、周末与手工休市日一律 closed。
    public static func session(now: Date, holidays: [String]) -> EtfSession {
        if ChinaTime.isWeekend(now) { return .closed }
        if holidays.contains(ChinaTime.day(now)) { return .closed }
        let minute = ChinaTime.minutesOfDay(now)
        if minute < 570 { return .pre }
        if minute < 690 { return .am }
        if minute < 780 { return .lunch }
        if minute < 900 { return .pm }
        return .after
    }

    /// 当前时段的起点（分钟数）：上午 09:30、下午 13:00。
    public static func sessionStart(forMinute minute: Double) -> Double {
        minute <= 690 ? 570 : 780
    }
}