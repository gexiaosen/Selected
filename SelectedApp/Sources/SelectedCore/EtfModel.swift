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

/// 监控参数（全部可调，默认值与规则口径一致）。
public struct EtfSettings: Codable, Equatable, Hashable, Sendable {
    /// 总开关（关掉后不采样、不生成新信号；历史仍可查）
    public var enabled = true
    /// 单只集中放量观察
    public var activityEnabled = true
    /// 单只集中放量的放量倍数门槛
    public var activityVolumeRatio = 2.0
    /// 单只集中放量的窗口成交额门槛（亿元）
    public var activityMinYi = 3.0
    /// 采样间隔（秒）。⚠ 与自选轮询同一节奏（5 秒），改这里要同步 `EtfMonitor.tickSeconds` 的注释
    public var sampleSeconds = 5
    /// 早期预警（1 / 3 分钟短窗口）
    public var earlyEnabled = true
    /// 早期预警 1 分钟窗口的成交额门槛（亿元）
    public var earlyMinYi = 1.0
    /// 早期预警的放量倍数门槛
    public var earlyVolumeRatio = 3.0
    /// 标准窗口长度（分钟）
    public var windowMinutes = 5
    /// 标准窗口的放量倍数门槛
    public var volumeRatio = 1.8
    /// 主动方向差额占比门槛（|外盘−内盘| / 合计）
    public var imbalance = 0.12
    /// 标准窗口的成交额门槛（亿元）
    public var minWindowYi = 2.0
    /// 全池有效覆盖门槛（0–1）
    public var minCoverage = 0.8
    /// 共振广度门槛（0–1）
    public var minBreadth = 0.30
    /// 连续确认所需的**新行情分钟**数
    public var confirmMinutes = 2
    /// 同类信号的冷却时长（分钟）
    public var cooldownMinutes = 10
    /// 系统通知开关（关掉只影响通知，页面与落库照常）
    public var notifyEnabled = true
    /// 手工维护的休市日（yyyy-MM-dd，除周末外）
    public var holidays: [String] = []

    public init() {}

    /// 逐项夹取到可用区间。⚠ 越界值**静默修正**而不是拒绝保存：这里没有"用户能填坏"的通道，
    /// 只有历史版本 / 手改数据库进来的脏值。
    public func validated() -> EtfSettings {
        var v = self
        v.sampleSeconds = clamp(sampleSeconds, 3, 60)
        v.windowMinutes = clamp(windowMinutes, 1, 15)
        v.volumeRatio = clamp(volumeRatio, 1.0, 10.0)
        v.imbalance = clamp(imbalance, 0.0, 0.9)
        v.minWindowYi = clamp(minWindowYi, 0.1, 100.0)
        v.minCoverage = clamp(minCoverage, 0.1, 1.0)
        v.minBreadth = clamp(minBreadth, 0.0, 1.0)
        v.confirmMinutes = clamp(confirmMinutes, 1, 5)
        v.cooldownMinutes = clamp(cooldownMinutes, 1, 120)
        v.activityVolumeRatio = clamp(activityVolumeRatio, 1.0, 10.0)
        v.activityMinYi = clamp(activityMinYi, 0.1, 100.0)
        v.earlyMinYi = clamp(earlyMinYi, 0.1, 100.0)
        v.earlyVolumeRatio = clamp(earlyVolumeRatio, 1.0, 10.0)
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

    public var isReady: Bool { days.count >= 5 }
}

/// 同时段历史期望值。
public struct EtfExpectation: Equatable, Sendable {
    public let yuan: Double
    public let days: Int
    public let estimated: Bool
    /// 窗口边界不在 5 分钟整点上 → 按比例均摊（是估算，不是真实逐分钟额）
    public let interpolated: Bool
    public let lastDate: String
}

extension EtfBaseline {
    /// 同日同时段的历史均额（元）。窗口内的五分钟 bar 按重合分钟比例均摊。
    ///
    /// - Parameters:
    ///   - start: 窗口起点（分钟数，含小数）
    ///   - end: 窗口终点
    ///   - beforeDate: 只用这一天**之前**的完整交易日（当日数据不能进分母）
    public func expected(start: Double, end: Double, beforeDate: String) -> EtfExpectation? {
        let usable = days.filter { $0.date < beforeDate }.suffix(20)
        guard !usable.isEmpty else { return nil }
        var total = 0.0
        for day in usable {
            guard day.amounts.count == EtfBaseline.labels.count else { continue }
            var dayAmount = 0.0
            for (label, amount) in zip(EtfBaseline.labels, day.amounts) {
                let overlap = Swift.max(0, Swift.min(end, Double(label)) - Swift.max(start, Double(label - 5)))
                dayAmount += amount * overlap / 5
            }
            total += dayAmount
        }
        guard usable.count > 0 else { return nil }
        let interpolated = (start.truncatingRemainder(dividingBy: 5) != 0)
            || (end.truncatingRemainder(dividingBy: 5) != 0)
        return EtfExpectation(yuan: total / Double(usable.count),
                              days: usable.count,
                              estimated: usable.contains { $0.estimated },
                              interpolated: interpolated,
                              lastDate: usable.map(\.date).max() ?? "")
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