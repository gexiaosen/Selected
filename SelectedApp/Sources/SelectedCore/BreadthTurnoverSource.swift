import Foundation

/// 两市累计成交额分时（看板右卡）。
///
/// ## 口径
/// · 沪市 = 上证指数 `1.000001`，深市 = 深证成指 `0.399001`；两条指数逐分钟累计成交额相加，
///   即沪深两市累计成交额曲线（与 `MarketBreadthSource` 的指数快照口径同源）；
/// · 数据源复用 `IndexIntradaySource`（东财 `trends2` `ndays=5`，逐分钟增量已累加成累计值），
///   一次请求同时拿到今天与前一交易日的曲线做对比；
/// · 只展示、不落库、不参与评分 / 不进大盘灯。

/// 单个分钟点：累计成交额（元，沪 + 深）。
public struct BreadthTurnoverPoint: Sendable, Equatable {
    /// "HH:mm"（北京时间，交易时段内）
    public let time: String
    /// 截至该分钟的累计成交额（元）
    public let amount: Double

    public init(time: String, amount: Double) {
        self.time = time
        self.amount = amount
    }
}

/// 某一交易日的两市累计成交额曲线。
public struct BreadthTurnoverDay: Sendable, Equatable {
    /// 交易日 `yyyy-MM-dd`
    public let date: String
    /// 逐分钟点（累计额，时间升序）
    public let points: [BreadthTurnoverPoint]

    public init(date: String, points: [BreadthTurnoverPoint]) {
        self.date = date
        self.points = points
    }

    /// 全天成交额（元，最后一点累计额）；无点 → nil
    public var amount: Double? { points.last?.amount }
}

/// 预计全天成交额的推算口径。
public enum BreadthTurnoverEstimateBasis: Sendable, Equatable {
    /// 首选：当前累计额 / 昨日同一时刻累计额 × 昨日全天额。
    /// 盘中成交额呈"早盘放量、尾盘回流"的时段分布，用昨日同期比例比线性时间进度更贴近实际。
    case prevDayRatio
    /// 兜底：当前累计额 × 240 / 已交易分钟数（昨日曲线或同期点缺失时使用）。
    case timeProgress
}

/// 预计全天成交额推算结果（纯值，便于单测）。
public struct BreadthTurnoverEstimate: Sendable, Equatable {
    /// 当前累计成交额（元）
    public let currentAmount: Double
    /// 预计全天成交额（元）；开盘前 / 收盘后 / 无法推算时为 nil
    public let fullDayEstimate: Double?
    /// 推算口径；nil = 未推算（开盘前或收盘后）
    public let basis: BreadthTurnoverEstimateBasis?
    /// 昨日全天成交额（元）；无昨日曲线时为 nil
    public let prevDayFullDay: Double?
    /// 昨日同一时刻累计成交额（元）；时间进度兜底时为 nil
    public let prevDayAmountAtSameTime: Double?
    /// 已交易分钟数（0…240）
    public let elapsedMinutes: Int

    /// A 股全天交易分钟数：上午 09:30–11:30（120）+ 下午 13:00–15:00（120）。
    public static let totalTradingMinutes = 240

    public init(currentAmount: Double, fullDayEstimate: Double?,
                basis: BreadthTurnoverEstimateBasis?,
                prevDayFullDay: Double?, prevDayAmountAtSameTime: Double?,
                elapsedMinutes: Int) {
        self.currentAmount = currentAmount
        self.fullDayEstimate = fullDayEstimate
        self.basis = basis
        self.prevDayFullDay = prevDayFullDay
        self.prevDayAmountAtSameTime = prevDayAmountAtSameTime
        self.elapsedMinutes = elapsedMinutes
    }
}

public enum BreadthTurnoverSource {
    /// 上证指数（沪市）
    public static let shCode = "sh000001"
    /// 深证成指（深市）
    public static let szCode = "sz399001"

    /// 拉取最近 `ndays` 个交易日的两市累计成交额曲线（日期升序）。
    ///
    /// - Returns: `nil` = 两条指数分时任一获取失败 / 合并后无有效点（不返回空壳曲线）。
    public static func fetch(ndays: Int = 5) async -> [BreadthTurnoverDay]? {
        await DataSourceRegistry.timedAsync(.breadthTurnover) {
            await fetchImpl(ndays: ndays)
        }
    }

    static func fetchImpl(ndays: Int) async -> [BreadthTurnoverDay]? {
        async let shDays = IndexIntradaySource.fetch(fullCode: shCode, ndays: ndays)
        async let szDays = IndexIntradaySource.fetch(fullCode: szCode, ndays: ndays)
        guard let sh = await shDays, let sz = await szDays else { return nil }

        let szByDate = Dictionary(uniqueKeysWithValues: sz.map { ($0.date, $0) })
        var out: [BreadthTurnoverDay] = []
        for shDay in sh {
            guard let szDay = szByDate[shDay.date] else { continue }
            out.append(merge(sh: shDay, sz: szDay))
        }
        guard !out.isEmpty else { return nil }
        return out
    }

    /// 按时刻对齐合并上证 + 深证成指两条曲线；缺该时刻深证点时只取上证额（不折 0 补点）。
    static func merge(sh: IndexIntradayDay, sz: IndexIntradayDay) -> BreadthTurnoverDay {
        let szByTime = Dictionary(uniqueKeysWithValues: sz.points.map { ($0.time, $0.amount) })
        var points: [BreadthTurnoverPoint] = []
        for p in sh.points {
            let amount = p.amount + (szByTime[p.time] ?? 0)
            points.append(BreadthTurnoverPoint(time: p.time, amount: amount))
        }
        return BreadthTurnoverDay(date: sh.date, points: points)
    }

    /// 昨日曲线中最接近 `time`、且不晚于该时刻的累计额；无吻合点 → nil。
    static func amount(at time: String, in day: BreadthTurnoverDay) -> Double? {
        day.points.last(where: { $0.time <= time })?.amount
    }

    /// 已交易分钟数（0…240）：上午 09:30–11:30 + 下午 13:00–15:00，午休不计入。
    static func elapsedMinutes(minute: Int) -> Int {
        let morning = min(max(minute, 570), 690) - 570
        let afternoon = min(max(minute - 780, 0), 120)
        return min(morning + afternoon, BreadthTurnoverEstimate.totalTradingMinutes)
    }

    /// 计算预计全天成交额（纯函数，便于单测）。
    ///
    /// 口径：
    /// 1. 盘中（09:30 ≤ 时刻 < 15:00）且昨日曲线可用：**昨日同期占比外推**
    ///    `预计全天 = 当前累计额 / 昨日同一时刻累计额 × 昨日全天额`；
    /// 2. 昨日曲线 / 同期点缺失：回退**交易时间进度外推**
    ///    `预计全天 = 当前累计额 × 240 / 已交易分钟数`；
    /// 3. 开盘前（< 09:30）：无预计值；收盘后（≥ 15:00）：`fullDayEstimate = nil`，
    ///    界面直接展示实际全天额，不再给估算值。
    public static func estimate(day: BreadthTurnoverDay, prevDay: BreadthTurnoverDay?,
                                now: Date) -> BreadthTurnoverEstimate {
        let minute = ChinaTime.minutesOfDay(now)
        let elapsed = elapsedMinutes(minute: minute)
        let current = day.amount ?? 0

        // 开盘前：无成交、无预计值。
        guard minute >= 570 else {
            return BreadthTurnoverEstimate(currentAmount: current, fullDayEstimate: nil, basis: nil,
                                           prevDayFullDay: prevDay?.amount, prevDayAmountAtSameTime: nil,
                                           elapsedMinutes: 0)
        }
        // 收盘后：不给预计值，界面展示实际全天额。
        guard minute < 900 else {
            return BreadthTurnoverEstimate(currentAmount: current, fullDayEstimate: nil, basis: nil,
                                           prevDayFullDay: prevDay?.amount, prevDayAmountAtSameTime: nil,
                                           elapsedMinutes: BreadthTurnoverEstimate.totalTradingMinutes)
        }

        // 首选：昨日同期占比外推。
        if let prevDay,
           let prevAt = amount(at: day.points.last?.time ?? "", in: prevDay), prevAt > 0,
           let prevFull = prevDay.amount, prevFull > 0 {
            let estimate = (current / prevAt) * prevFull
            return BreadthTurnoverEstimate(currentAmount: current, fullDayEstimate: estimate,
                                           basis: .prevDayRatio,
                                           prevDayFullDay: prevFull, prevDayAmountAtSameTime: prevAt,
                                           elapsedMinutes: elapsed)
        }

        // 兜底：交易时间进度外推。
        if elapsed > 0 {
            let estimate = current * Double(BreadthTurnoverEstimate.totalTradingMinutes) / Double(elapsed)
            return BreadthTurnoverEstimate(currentAmount: current, fullDayEstimate: estimate,
                                           basis: .timeProgress,
                                           prevDayFullDay: prevDay?.amount, prevDayAmountAtSameTime: nil,
                                           elapsedMinutes: elapsed)
        }

        return BreadthTurnoverEstimate(currentAmount: current, fullDayEstimate: nil, basis: nil,
                                       prevDayFullDay: prevDay?.amount, prevDayAmountAtSameTime: nil,
                                       elapsedMinutes: 0)
    }
}
