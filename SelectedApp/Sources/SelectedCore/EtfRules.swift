import Foundation

// MARK: - ETF 异动监控：规则引擎（纯函数，可离线单测）
//
// 判据顺序与门控（照「集中成交观察」的规则思路移植）：
//   1. 新鲜度：行情必须是当日、且距评估时刻不超过 180 秒（未来不超过 30 秒）
//   2. 窗口：同源、无断档（相邻行情间隔 ≤ 100 秒）、累计字段不回退
//   3. 基线：≥ 5 个完整交易日、15 日内更新过、同源同时段均摊
//   4. 量价：放量倍数 + 价格形态 + 主动方向差额占比
//   5. 全池：覆盖 ≥ 80%、成交额门槛、两个以上指数类别共振
//
// ⚠ 规则强度不是概率；「疑似」不是身份认定。文案与类型命名都要守住这条。

public enum EtfDirection: String, Codable, Sendable, CaseIterable {
    case buy, support, sell, neutral, insufficient, warming, observing, paused, closed

    public var label: String {
        switch self {
        case .buy: return "疑似买入"
        case .support: return "疑似承接"
        case .sell: return "疑似卖出／撤退"
        case .neutral: return "未见明确方向信号"
        case .insufficient: return "数据不足"
        case .warming: return "正在积累分钟数据"
        case .observing: return "信号等待连续确认"
        case .paused: return "监测已暂停"
        case .closed: return "非连续交易时段"
        }
    }

    public var isActionable: Bool { self == .buy || self == .support || self == .sell }

    /// 表格里的短标签（列宽有限；完整口径看 label 与判定依据）
    public var shortLabel: String {
        switch self {
        case .buy: return "买入"
        case .support: return "承接"
        case .sell: return "卖出"
        case .neutral: return "—"
        case .insufficient: return "—"
        case .warming: return "积累"
        case .observing: return "待确认"
        case .paused: return "暂停"
        case .closed: return "已收盘"
        }
    }
}

/// 判定结果（单只、单个窗口）
public struct EtfWindowResult: Codable, Equatable, Sendable {
    public var direction: EtfDirection = .insufficient
    public var reason = ""
    public var amountYi: Double?
    public var returnPct: Double?
    public var start: Date?
    public var end: Date?
    public var ratio: Double?
    public var imbalance: Double?
    public var netYi: Double?
    /// 今天的窗口成交额在近 N 日同时段里的分位（0–1）。不依赖基线口径，横向可比
    public var percentile: Double?
    public var baselineDays = 0
    public var baselineEstimated = false
    public var interpolated = false
    /// "passive_absorption" = 主动卖盘占优但价格横稳（非挂单识别）
    public var evidence: String?
    /// 窗口内逐分钟成交额（亿元）：按时钟分钟聚合，末尾是当前进行中的分钟
    /// （每 5 秒只长高，下一分钟才出新柱）。只给「分析卡 / 详情」画柱用，不参与任何判据
    public var minuteAmountsYi: [Double]?
    /// 与 `minuteAmountsYi` 一一对应的分钟标签（"34" / "35"…）
    public var minuteLabels: [String]?
    /// 最后一根是否当前进行中的分钟（高度还在随采样变化）
    public var minutePartial = false
    /// 基线同时段的分位分布（亿元）：P10 / 中位 / P90 / 历史最高
    public var baselineP10Yi: Double?
    public var baselineP50Yi: Double?
    public var baselineP90Yi: Double?
    public var baselineMaxYi: Double?

    public init() {}

    public static func insufficient(_ reason: String) -> EtfWindowResult {
        var w = EtfWindowResult()
        w.reason = reason
        return w
    }
}

/// 早期预警 / 单只集中放量的一条观察。
public struct EtfObservation: Codable, Equatable, Sendable, Identifiable {
    public var id: String { "\(symbol)-\(tier)-\(candidate)-\(start.timeIntervalSince1970)" }
    public var symbol: String
    public var code: String
    public var name: String
    public var indexName: String
    public var tier: String            // "early" / "confirmation"
    public var candidate: String       // lift / rebound / hold / watch / pressure
    public var family: String          // entry / pressure
    public var label: String
    public var windowMinutes: Int
    public var amountYi: Double
    public var ratio: Double
    /// 窗口成交额在近 N 日同时段里的分位（0–1）；老事件没有这个字段 → nil
    public var percentile: Double?
    public var returnPct: Double
    public var reboundPct: Double
    public var imbalance: Double?
    public var directionNote: String
    public var bookSpanSeconds: Double = 0
    public var speedRatio: Double?
    public var start: Date
    public var end: Date
    public var baselineDays: Int
    public var estimated: Bool
    public var reason: String
    public var confirmCount: Int = 1
    public var confirmed: Bool = false

    public init(symbol: String, code: String, name: String, indexName: String, tier: String,
                candidate: String, family: String, label: String, windowMinutes: Int,
                amountYi: Double, ratio: Double, percentile: Double? = nil,
                returnPct: Double, reboundPct: Double,
                imbalance: Double?, directionNote: String, start: Date, end: Date,
                baselineDays: Int, estimated: Bool, reason: String) {
        self.symbol = symbol
        self.code = code
        self.name = name
        self.indexName = indexName
        self.tier = tier
        self.candidate = candidate
        self.family = family
        self.label = label
        self.windowMinutes = windowMinutes
        self.amountYi = amountYi
        self.ratio = ratio
        self.percentile = percentile
        self.returnPct = returnPct
        self.reboundPct = reboundPct
        self.imbalance = imbalance
        self.directionNote = directionNote
        self.start = start
        self.end = end
        self.baselineDays = baselineDays
        self.estimated = estimated
        self.reason = reason
    }
}

/// 表格里的一行（单只 ETF 的当前状态）
///
/// ⚠ `Equatable` 是清单行跳过未变更重绘的前提：行视图按值比对，选中切换时不整体重建。
public struct EtfRow: Sendable, Identifiable, Equatable {
    public var id: String { fund.code }
    public let fund: EtfFund
    public let quote: EtfQuote?
    public let window: EtfWindowResult
    public let activity: EtfObservation?
    public let early: EtfObservation?
    /// 当日累计成交额 / 同时段历史期望
    public let cumulativeRatio: Double?
    public let fresh: Bool
    public let earlyFresh: Bool
}

public struct EtfEvaluation: Sendable {
    public var at: Date
    public var session: EtfSession
    public var candidate: EtfDirection = .neutral
    public var strength = 0
    public var reasons: [String] = []
    public var rows: [EtfRow] = []
    public var activities: [EtfObservation] = []
    public var earlyWarnings: [EtfObservation] = []
    public var coverage = 0.0
    public var coreTotal = 0
    public var validCount = 0
    public var freshCount = 0
    public var windowAmountYi: Double?
    public var windowNetYi: Double?
    public var windowRatio: Double?
    public var imbalance: Double?
    public var windowReturnPct: Double?
    public var buyCount = 0
    public var sellCount = 0
    public var cumulativeAmountYi: Double?
    /// 命中「放量倍数门槛」的只数（全池主判据之一）
    public var hitCount = 0
    /// 命中标的的**中位倍数**（总额比值会被大票主导，这里用中位数）
    public var medianRatio: Double?
    /// 重点组的指数类别总数 / 命中的类别数（广度按类别去重，同指数多只基金只算一票）
    public var categoryTotal = 0
    public var hitCategoryCount = 0
    /// 有方向字段的窗口覆盖（行情源降级时只影响方向，不该把整池判成数据不足）
    public var directionCoverage = 0.0
}

public enum EtfRules {

    // MARK: - 时钟分钟聚合

    /// 某一时钟分钟的起点（秒归零）
    static func minuteStart(of d: Date) -> Date {
        let c = ChinaTime.calendar.dateComponents([.year, .month, .day, .hour, .minute], from: d)
        return ChinaTime.calendar.date(from: c) ?? d
    }

    /// 一个时钟分钟的成交额桶：该分钟最后一笔累计额 − 上一分钟最后一笔累计额
    struct MinuteBucket {
        var start: Date
        var amountYi: Double
        var partial: Bool
    }

    /// 把采样点按**时钟分钟**聚合（同一交易日、同一交易时段由调用方先筛好）。
    /// 只有与上一分钟紧邻、累计额不回退的分钟才出桶；断档 / 开盘第一分钟不编造。
    static func minuteBuckets(_ points: [EtfQuote], end: Date, maxGap: TimeInterval = 90) -> [Date: MinuteBucket] {
        var unique: [Date: EtfQuote] = [:]
        for p in points where p.ts <= end { unique[p.ts] = p }
        let sorted = unique.values.sorted { $0.ts < $1.ts }
        var order: [Date] = []
        var closeAmt: [Date: Double] = [:]
        var closeTs: [Date: Date] = [:]
        for p in sorted {
            let m = minuteStart(of: p.ts)
            if closeAmt[m] == nil { order.append(m) }
            closeAmt[m] = p.amountYuan
            closeTs[m] = p.ts
        }
        let endMinute = minuteStart(of: end)
        var out: [Date: MinuteBucket] = [:]
        for (i, m) in order.enumerated() where i > 0 {
            let prev = order[i - 1]
            guard m.timeIntervalSince(prev) == 60,
                  let a = closeAmt[prev], let b = closeAmt[m], b > a,
                  let pt = closeTs[prev], let ct = closeTs[m],
                  ct.timeIntervalSince(pt) <= maxGap + 60 else { continue }
            out[m] = MinuteBucket(start: m, amountYi: (b - a) / 1e8, partial: m == endMinute)
        }
        return out
    }

    /// 「截至 end 所在分钟」的最后 `slots` 个时钟分钟桶（含进行中的当前分钟）
    static func minuteSeries(_ points: [EtfQuote], end: Date, slots: Int)
        -> (values: [Double], labels: [String], partial: Bool) {
        guard slots > 0 else { return ([], [], false) }
        let endMinute = minuteStart(of: end)
        let buckets = minuteBuckets(points, end: end)
        var values: [Double] = []
        var labels: [String] = []
        var lastPartial = false
        for i in stride(from: slots - 1, through: 0, by: -1) {
            let slot = endMinute.addingTimeInterval(-Double(i) * 60)
            guard let b = buckets[slot] else { continue }
            values.append(b.amountYi)
            labels.append(String(ChinaTime.hhmmss(slot).dropFirst(3).prefix(2)))
            if i == 0 { lastPartial = b.partial }
        }
        return (values, labels, lastPartial)
    }

    // MARK: - 新鲜度

    /// 当日、`freshSeconds` 内（默认 180 秒，规则层按设置传 30 秒）、未来不超过 30 秒。
    public static func isFresh(_ q: EtfQuote?, now: Date, freshSeconds: Int = 180) -> Bool {
        guard let q, q.ts != .distantPast else { return false }
        let age = now.timeIntervalSince(q.ts)
        let limit = Double(max(5, freshSeconds))
        return ChinaTime.day(q.ts) == ChinaTime.day(now) && age >= -30 && age <= limit
    }

    /// 详情弹窗专用：截至 end 的最后 `slots` 个「有成交」分钟桶（允许跨午休等断档，只给展示）。
    /// 与窗口判定的差别：不要求分钟连续 —— 午休、刚开盘、重启后也能看到最近有交易的几分钟。
    public static func detailSeries(_ points: [EtfQuote], end: Date, slots: Int)
        -> (values: [Double], labels: [String], partial: Bool) {
        guard slots > 0, !points.isEmpty else { return ([], [], false) }
        let endMinute = minuteStart(of: end)
        // 每分钟取最后一笔；相邻分钟做差得桶。跨午休（间隔 > 1 分钟）后的第一笔
        // 以上一笔（午休前收盘）为基准，增量归到复牌后的第一分钟，不让整段变空。
        var closeAmt: [Date: Double] = [:]
        for p in points.sorted(by: { $0.ts < $1.ts }) where p.ts <= end {
            closeAmt[minuteStart(of: p.ts)] = p.amountYuan
        }
        let order = closeAmt.keys.sorted().filter { $0 <= endMinute }
        var loose: [Date: Double] = [:]
        for (i, m) in order.enumerated() where i > 0 {
            let prev = order[i - 1]
            guard let a = closeAmt[prev], let b = closeAmt[m], b > a else { continue }
            loose[m] = (b - a) / 1e8
        }
        let picked = order.filter { loose[$0] != nil }.suffix(slots)
        let values = picked.compactMap { loose[$0] }
        let labels = picked.map { String(ChinaTime.hhmmss($0).dropFirst(3).prefix(2)) }
        let partial = picked.last.map { $0 == endMinute } ?? false
        return (values, labels, partial)
    }

    /// 详情弹窗专用的「展示窗口」：用当日已落库行情 + 基线，把窗口成交额 / 倍数 / 分位 /
    /// 方向差额 / 逐分钟 / 基线分布都算出来。**不做新鲜度与连续性把关，只供展示**，
    /// 不参与任何判据（午休、刚开盘、刚重启时判定窗口尚未就绪，但交易数据是有的）。
    public static func detailWindow(quotes: [EtfQuote], baseline: EtfBaseline?,
                                    settings: EtfSettings, end: Date) -> EtfWindowResult {
        guard let q = quotes.last(where: { $0.ts <= end }) else {
            return .insufficient("暂无当日行情")
        }
        var w = EtfWindowResult()
        w.end = q.ts
        let day = q.dayString
        let endMinute = q.minuteOfDay
        let sessionStart = EtfClock.sessionStart(forMinute: endMinute)
        let points = quotes.filter {
            $0.dayString == day && $0.ts <= q.ts && $0.minuteOfDay >= sessionStart
        }
        let series = detailSeries(points, end: q.ts, slots: settings.windowMinutes)
        if !series.values.isEmpty {
            w.minuteAmountsYi = series.values
            w.minuteLabels = series.labels
            w.minutePartial = series.partial
        }

        let windowSeconds = Double(settings.windowMinutes) * 60
        let target = q.ts.addingTimeInterval(-windowSeconds)
        // 窗口起点：同交易时段内离 end−窗口 最近的一笔（容差沿用设置）
        guard let old = points.min(by: {
            abs($0.ts.timeIntervalSince(target)) < abs($1.ts.timeIntervalSince(target))
        }), abs(q.ts.timeIntervalSince(old.ts) - windowSeconds) <= Double(settings.windowToleranceSeconds) else {
            // 窗口还没攒够：基线分布仍按「当前时刻对应的同时段」给出
            if let baseline {
                let startMin = max(sessionStart, endMinute - Double(settings.windowMinutes))
                let exp = baseline.expected(start: startMin, end: endMinute, beforeDate: day,
                                            stat: settings.baselineStat, days: settings.baselineDays)
                applyBaseline(exp, to: &w)
            }
            return w
        }

        w.start = old.ts
        let amount = q.amountYuan - old.amountYuan
        if amount >= 0 { w.amountYi = amount / 1e8 }
        w.returnPct = (q.price / old.price - 1) * 100
        let exp = baseline?.expected(start: old.minuteOfDay, end: endMinute, beforeDate: day,
                                     stat: settings.baselineStat, days: settings.baselineDays)
        if let exp { applyBaseline(exp, to: &w) }
        if amount > 0, let exp, exp.days >= settings.baselineMinDays, exp.yuan > 0 {
            w.ratio = amount / exp.yuan
            w.percentile = baseline?.percentile(of: amount, start: old.minuteOfDay, end: endMinute,
                                                 beforeDate: day, days: settings.baselineDays)
        }
        if let qo = q.outerLots, let qi = q.innerLots,
           let oo = old.outerLots, let oi = old.innerLots {
            let outer = qo - oo, inner = qi - oi
            if outer + inner > 0 {
                let imb = Double(outer - inner) / Double(outer + inner)
                w.imbalance = imb
                w.netYi = w.amountYi.map { $0 * imb }
            }
        }
        return w
    }

    private static func applyBaseline(_ exp: EtfExpectation?, to w: inout EtfWindowResult) {
        w.baselineDays = exp?.days ?? 0
        w.baselineEstimated = exp?.estimated ?? false
        w.interpolated = exp?.interpolated ?? false
        guard let samples = exp?.samples, !samples.isEmpty else { return }
        let yi = samples.sorted().map { $0 / 1e8 }
        w.baselineP10Yi = EtfMath.percentileValue(yi, 0.10)
        w.baselineP50Yi = EtfMath.median(yi)
        w.baselineP90Yi = EtfMath.percentileValue(yi, 0.90)
        w.baselineMaxYi = yi.last
    }

    /// 早期预警专用：30 秒内（5 秒采样下足够严；后台退避时自然失效）。
    static func isFastFresh(_ q: EtfQuote?, now: Date, sampleSeconds: Int) -> Bool {
        guard let q, q.ts != .distantPast else { return false }
        let age = now.timeIntervalSince(q.ts)
        let limit = Double(max(30, 2 * sampleSeconds))
        return ChinaTime.day(q.ts) == ChinaTime.day(now) && age >= -5 && age <= limit
    }

    // MARK: - 标准窗口

    public static func window(quote q: EtfQuote?, history: [EtfQuote],
                              baseline: EtfBaseline?, settings: EtfSettings,
                              now: Date) -> EtfWindowResult {
        guard let q else { return .insufficient("本轮行情缺失") }
        guard isFresh(q, now: now, freshSeconds: settings.freshSeconds) else {
            return .insufficient("行情日期不符或延迟超过 \(settings.freshSeconds) 秒")
        }
        let end = q.ts
        let endMinute = q.minuteOfDay
        let sessionStart = EtfClock.sessionStart(forMinute: endMinute)
        let windowSeconds = Double(settings.windowMinutes) * 60
        if endMinute < sessionStart + Double(settings.windowMinutes) {
            var w = EtfWindowResult.insufficient("本交易时段尚未积累完整观察窗口")
            w.direction = .warming
            return w
        }

        // 当日、同交易时段、窗口附近的点
        var unique: [Date: EtfQuote] = [:]
        for old in history + [q] {
            guard old.dayString == q.dayString, old.ts <= end else { continue }
            guard old.minuteOfDay >= sessionStart else { continue }
            guard end.timeIntervalSince(old.ts) <= windowSeconds + 45 else { continue }
            // 同一时间戳多份快照：后写入的覆盖先写入的（与落库口径一致）
            unique[old.ts] = old
        }
        let tolerance = Double(settings.windowToleranceSeconds)
        let points = unique.values.sorted { $0.ts < $1.ts }
        guard let old = points.min(by: {
            abs(end.timeIntervalSince($0.ts) - windowSeconds) < abs(end.timeIntervalSince($1.ts) - windowSeconds)
        }), abs(end.timeIntervalSince(old.ts) - windowSeconds) <= tolerance else {
            var w = EtfWindowResult.insufficient("正在积累完整滚动窗口，断线后的窗口会重新计时")
            w.direction = .warming
            return w
        }
        let trimmed = points.filter { $0.ts >= old.ts }
        if trimmed.count < settings.windowMinutes {
            var w = EtfWindowResult.insufficient("分钟序列存在断档，等待连续采样恢复")
            w.direction = .warming
            return w
        }
        for (a, b) in zip(trimmed, trimmed.dropFirst()) where b.ts.timeIntervalSince(a.ts) > Double(settings.holeSeconds) {
            var w = EtfWindowResult.insufficient("分钟序列存在断档，等待连续采样恢复")
            w.direction = .warming
            return w
        }
        if trimmed.contains(where: { $0.source != q.source }) {
            return .insufficient("行情源发生切换，等待同源窗口，防止累计口径跳变")
        }
        for (a, b) in zip(trimmed, trimmed.dropFirst()) {
            if b.amountYuan < a.amountYuan || b.volumeLots < a.volumeLots { return .insufficient("累计字段回退／重置，暂停方向判定") }
            if let ao = a.outerLots, let bo = b.outerLots, bo < ao { return .insufficient("累计字段回退／重置，暂停方向判定") }
            if let ai = a.innerLots, let bi = b.innerLots, bi < ai { return .insufficient("累计字段回退／重置，暂停方向判定") }
        }

        let amount = q.amountYuan - old.amountYuan
        let priceReturn = (q.price / old.price - 1) * 100
        let expectation = baseline?.expected(start: old.minuteOfDay, end: endMinute,
                                             beforeDate: q.dayString,
                                             stat: settings.baselineStat,
                                             days: settings.baselineDays)

        var w = EtfWindowResult()
        w.amountYi = amount / 1e8
        w.returnPct = priceReturn
        // 逐分钟额：按时钟分钟聚合（一根柱 = 某一整分钟的成交额；当前分钟那根每 5 秒只长高）
        let sessionPoints = [q] + history.filter {
            $0.dayString == q.dayString && $0.ts <= end && $0.minuteOfDay >= sessionStart
        }
        let series = Self.minuteSeries(sessionPoints, end: end, slots: settings.windowMinutes)
        if !series.values.isEmpty {
            w.minuteAmountsYi = series.values
            w.minuteLabels = series.labels
            w.minutePartial = series.partial
        }
        if let samples = expectation?.samples, !samples.isEmpty {
            let sorted = samples.sorted()
            let yi = sorted.map { $0 / 1e8 }
            w.baselineP10Yi = EtfMath.percentileValue(yi, 0.10)
            w.baselineP50Yi = EtfMath.median(yi)
            w.baselineP90Yi = EtfMath.percentileValue(yi, 0.90)
            w.baselineMaxYi = yi.last
        }
        w.start = old.ts
        w.end = q.ts
        w.baselineDays = expectation?.days ?? 0
        w.baselineEstimated = expectation?.estimated ?? false
        w.interpolated = expectation?.interpolated ?? false
        w.percentile = baseline?.percentile(of: amount, start: old.minuteOfDay, end: endMinute,
                                            beforeDate: q.dayString, days: settings.baselineDays)

        if amount <= 0 { return with(w, .insufficient, "窗口无新增成交，不以零成交推断撤退") }
        guard let exp = expectation, exp.days >= settings.baselineMinDays, exp.yuan > 0 else {
            return with(w, .insufficient, "完整历史基线少于 \(settings.baselineMinDays) 个交易日，暂停放量判定")
        }
        // 基线超过 N 个自然日未更新 → 停
        if let last = ChinaTime.parseDay(exp.lastDate),
           let today = ChinaTime.parseDay(q.dayString),
           let gap = Calendar(identifier: .gregorian).dateComponents([.day], from: last, to: today).day,
           gap > settings.baselineStaleDays {
            return with(w, .insufficient, "历史基线超过 \(settings.baselineStaleDays) 个自然日未更新")
        }
        w.ratio = amount / exp.yuan

        guard let qOuter = q.outerLots, let qInner = q.innerLots,
              let oOuter = old.outerLots, let oInner = old.innerLots else {
            return with(w, .insufficient, "当前行情源缺少主动买卖方向，不能用零值代替")
        }
        let outer = qOuter - oOuter
        let inner = qInner - oInner
        guard outer + inner > 0 else { return with(w, .insufficient, "窗口主动买卖方向无新增值") }
        let imbalance = (outer - inner) / (outer + inner)
        w.imbalance = imbalance
        w.netYi = w.amountYi.map { $0 * imbalance }
        w.direction = .neutral
        w.reason = "未出现量价与主动方向共同触发"

        guard let ratio = w.ratio, ratio >= settings.volumeRatio else { return w }

        if imbalance >= settings.imbalance {
            if q.pct < 0, priceReturn >= -0.05 {
                w.direction = .support
                w.reason = "放量＋买方占优＋日内下跌中窗口价格企稳"
            } else if priceReturn >= 0.03 {
                w.direction = .buy
                w.reason = "放量＋买方占优＋窗口价格抬升"
            }
        } else if imbalance <= -settings.imbalance {
            if q.pct < 0, abs(priceReturn) <= 0.02 {
                w.direction = .support
                w.evidence = "passive_absorption"
                w.reason = "放量＋主动卖盘占优但窗口价格横稳，疑似被动承接；非挂单身份识别"
            } else if priceReturn <= -0.03 {
                w.direction = .sell
                w.reason = "放量＋卖方占优＋窗口价格回落"
            }
        }
        return w
    }

    private static func with(_ w: EtfWindowResult, _ d: EtfDirection, _ reason: String) -> EtfWindowResult {
        var out = w
        out.direction = d
        out.reason = reason
        return out
    }

    // MARK: - 近价五档持续性

    struct BookSupport {
        var bidYi: Double?
        var askYi: Double?
        var imbalance: Double?
        var spanSeconds: Double = 0
        var persistent = false
    }

    static func bookSupport(points: [EtfQuote]) -> BookSupport {
        guard let last = points.last, let book = last.book else { return BookSupport() }
        var result = BookSupport(bidYi: book.bidYi, askYi: book.askYi, imbalance: book.imbalance)
        guard book.bidYi >= 1, let imb = book.imbalance, imb >= 0.6 else { return result }
        let end = last.ts
        var oldest = last.ts
        for point in points.dropLast().reversed() {
            guard let b = point.book else { break }
            let gap = oldest.timeIntervalSince(point.ts)
            guard gap <= 25, b.bidYi >= 1, let i = b.imbalance, i >= 0.6 else { break }
            oldest = point.ts
        }
        result.spanSeconds = end.timeIntervalSince(oldest)
        result.persistent = result.spanSeconds >= 20
        return result
    }

    // MARK: - 早期预警（1 / 3 分钟）

    public static func earlyWarnings(fund: EtfFund, quote: EtfQuote?, history: [EtfQuote],
                                     baseline: EtfBaseline?, settings: EtfSettings,
                                     now: Date) -> [EtfObservation] {
        // ⚠ 只看 `earlyEnabled`：早先这里同时要求 `activityEnabled`，用户在设置里关掉
        //   「单只集中放量」会把早期预警一起静默关掉，界面完全看不出来（2026-12-15 解耦）。
        guard settings.enabled, settings.earlyEnabled else { return [] }
        guard EtfClock.session(now: now, holidays: settings.holidays).isContinuousTrading else { return [] }
        guard let q = quote, isFastFresh(q, now: now, sampleSeconds: settings.sampleSeconds) else { return [] }

        let end = q.ts
        let sessionStart = EtfClock.sessionStart(forMinute: q.minuteOfDay)
        let all = (history + [q])
            .filter { $0.dayString == q.dayString && $0.ts <= end && $0.minuteOfDay >= sessionStart }
        var unique: [Date: EtfQuote] = [:]
        for p in all { unique[p.ts] = p }
        let points = unique.values.sorted { $0.ts < $1.ts }

        // 分钟口径（2026-12-16 老板：「按分钟的窗口要聚合某一分钟，不是每 5 秒变一次」）：
        // 只聚合**已经走完的整分钟**，当前分钟还在走、下一分钟才参与判定
        // ⇒ 同一分钟内结果不变，一只标的每分钟最多判一次，不会每 5 秒闪一次。
        let currentMinute = minuteStart(of: end)
        let lastComplete = currentMinute.addingTimeInterval(-60)
        let endBoundaryMinute = Double(ChinaTime.minutesOfDay(currentMinute))

        var byMinute: [Date: [EtfQuote]] = [:]
        for p in points { byMinute[minuteStart(of: p.ts), default: []].append(p) }
        func close(_ m: Date) -> EtfQuote? { byMinute[m]?.last }

        let interval = Double(settings.sampleSeconds)
        let maxGap = Swift.max(25, interval * 2.5)
        var hits: [EtfObservation] = []

        // 1 分钟与 3 分钟各自一套门槛（早先 3 分钟复用「单只集中放量」的参数，语义错位）
        let windows: [(Int, Double, Double)] = [
            (1, settings.earlyMinYi, settings.earlyVolumeRatio),
            (3, settings.early3MinYi, settings.early3VolumeRatio),
        ]
        for (minutes, floorYi, ratioFloor) in windows {
            let windowStart = lastComplete.addingTimeInterval(-Double(minutes - 1) * 60)
            let startMinute = Double(ChinaTime.minutesOfDay(windowStart))
            if startMinute < sessionStart + Double(minutes) { continue }
            // 窗口前一分钟的最后一笔 = 窗口起点累计额（没有它就没有这一分钟的量）
            guard let old = close(windowStart.addingTimeInterval(-60)),
                  let q2 = close(lastComplete) else { continue }

            // 窗口内每一分钟都要有采样、与上一分钟首尾相接、累计额不回退
            var ok = true
            var prevAmt = old.amountYuan
            for i in 0..<minutes {
                let m = windowStart.addingTimeInterval(Double(i) * 60)
                guard let c = close(m), c.amountYuan >= prevAmt,
                      let cts = byMinute[m]?.last?.ts,
                      cts.timeIntervalSince(m) >= 25 else { ok = false; break }
                prevAmt = c.amountYuan
            }
            guard ok else { continue }

            let seq = points.filter { $0.ts >= old.ts && $0.ts <= q2.ts }
            let need = max(2, Int(ceil(Double(minutes) * 60 / (interval * 1.6))))
            guard seq.count >= need, validSequence(seq, source: q.source, maxGap: maxGap) else { continue }
            guard let exp = baseline?.expected(start: startMinute, end: endBoundaryMinute,
                                               beforeDate: q.dayString,
                                               stat: settings.baselineStat,
                                               days: settings.baselineDays),
                  exp.days >= settings.baselineMinDays, exp.yuan > 0 else { continue }
            if let last = ChinaTime.parseDay(exp.lastDate), let today = ChinaTime.parseDay(q.dayString),
               let gap = Calendar(identifier: .gregorian).dateComponents([.day], from: last, to: today).day,
               gap > settings.baselineStaleDays { continue }

            let amountYi = (q2.amountYuan - old.amountYuan) / 1e8
            let ratio = amountYi * 1e8 / exp.yuan
            // 比例是主判据，绝对额只做"别把几百万当异动"的下限保护
            guard amountYi >= floorYi, ratio >= ratioFloor else { continue }

            let change = (q2.price / old.price - 1) * 100
            let low = seq.min(by: { $0.price < $1.price }) ?? q2
            let rebound = (q2.price / low.price - 1) * 100
            let lowAge = q2.ts.timeIntervalSince(low.ts)
            let twoTicksPct = 0.002 / q2.price * 100
            let pressureFloor = -max(0.08, twoTicksPct * 2)

            var imbalance: Double?
            if seq.allSatisfy({ $0.outerLots != nil && $0.innerLots != nil }),
               let qo = q2.outerLots, let qi = q2.innerLots,
               let oo = old.outerLots, let oi = old.innerLots {
                let outer = qo - oo, inner = qi - oi
                if outer + inner > 0 { imbalance = (outer - inner) / (outer + inner) }
            }
            let book = bookSupport(points: seq)

            let candidate: String
            if rebound >= max(0.08, twoTicksPct), lowAge >= min(10, interval),
               let prev = seq.dropLast().last, q2.price > prev.price, change < 0.03 {
                candidate = "rebound"
            } else if change >= max(0.03, twoTicksPct) {
                candidate = "lift"
            } else if change >= -0.05,
                      (imbalance.map { abs($0) >= settings.imbalance } ?? false) || book.persistent {
                candidate = "hold"
            } else if change < pressureFloor {
                candidate = "pressure"
            } else {
                candidate = "watch"
            }
            let family = candidate == "pressure" ? "pressure" : (candidate == "watch" ? "watch" : "entry")
            var note = imbalance == nil ? "主动方向缺失，仅量价推断"
                : String(format: "窗口方向差额占比 %+.1f%%，仅方向估算", (imbalance ?? 0) * 100)
            if book.persistent {
                note += String(format: "；近价买档连续快照跨度 %.0f 秒，非同一委托识别", book.spanSeconds)
            }

            hits.append(EtfObservation(
                symbol: fund.symbol, code: fund.code, name: fund.name, indexName: fund.indexName,
                tier: "early", candidate: candidate, family: family,
                label: EtfLabels.early[candidate] ?? "早期预警",
                windowMinutes: minutes, amountYi: amountYi, ratio: ratio,
                percentile: baseline?.percentile(of: amountYi * 1e8, start: startMinute,
                                                  end: endBoundaryMinute, beforeDate: q.dayString,
                                                  days: settings.baselineDays),
                returnPct: change,
                reboundPct: rebound, imbalance: imbalance, directionNote: note,
                start: windowStart, end: q2.ts, baselineDays: exp.days,
                estimated: exp.estimated || exp.interpolated,
                reason: String(format: "%d 分钟成交 %.2f 亿元、约同时段 %.2f 倍、价格 %+.3f%%、窗口低点回升 %.3f%%；%@",
                               minutes, amountYi, ratio, change, rebound, note)))
        }

        // 每只 ETF 每轮只报一条：明确的介入线索优先于模糊观察；1 分钟抛压若价格仍在跌则优先
        if let pressure = hits.first(where: { $0.windowMinutes == 1 && $0.family == "pressure" }),
           let c = close(lastComplete), let prev = points.last(where: { $0.ts < c.ts }),
           c.price < prev.price {
            return [pressure]
        }
        let sorted = hits.sorted {
            if ($0.family == "entry") != ($1.family == "entry") { return $0.family == "entry" }
            if ($0.family == "pressure") != ($1.family == "pressure") { return $0.family == "pressure" }
            return $0.ratio > $1.ratio
        }
        return Array(sorted.prefix(1))
    }

    static func validSequence(_ points: [EtfQuote], source: String, maxGap: Double) -> Bool {
        guard points.count >= 2, points.allSatisfy({ $0.source == source }) else { return false }
        for (a, b) in zip(points, points.dropFirst()) {
            let gap = b.ts.timeIntervalSince(a.ts)
            guard gap > 0, gap <= maxGap else { return false }
            if b.amountYuan < a.amountYuan || b.volumeLots < a.volumeLots { return false }
            if let ao = a.outerLots, let bo = b.outerLots, bo < ao { return false }
            if let ai = a.innerLots, let bi = b.innerLots, bi < ai { return false }
        }
        return true
    }

    // MARK: - 单只集中放量（标准窗口）

    public static func concentration(fund: EtfFund, window w: EtfWindowResult,
                                     settings: EtfSettings) -> EtfObservation? {
        guard settings.activityEnabled,
              let amount = w.amountYi, let ratio = w.ratio, let change = w.returnPct,
              let start = w.start, let end = w.end else { return nil }
        guard amount >= settings.activityMinYi, ratio >= settings.activityVolumeRatio else { return nil }
        let candidate = change >= 0.03 ? "lift" : (change >= -0.05 ? "hold" : "pressure")
        let family = candidate == "pressure" ? "pressure" : "entry"
        let note: String
        if let imbalance = w.imbalance {
            if imbalance >= settings.imbalance { note = "窗口买方占优，方向估算佐证" }
            else if imbalance <= -settings.imbalance { note = "窗口卖方占优，需结合价格承接观察" }
            else { note = "主动方向未明显占优，仅量价推断" }
        } else {
            note = "主动方向缺失，仅量价推断"
        }
        return EtfObservation(
            symbol: fund.symbol, code: fund.code, name: fund.name, indexName: fund.indexName,
            tier: "confirmation", candidate: candidate, family: family,
            label: EtfLabels.activity[candidate] ?? "集中放量",
            windowMinutes: settings.windowMinutes, amountYi: amount, ratio: ratio,
            percentile: w.percentile,
            returnPct: change, reboundPct: 0, imbalance: w.imbalance, directionNote: note,
            start: start, end: end, baselineDays: w.baselineDays,
            estimated: w.baselineEstimated || w.interpolated,
            reason: String(format: "窗口成交 %.2f 亿元、同时段 %.2f 倍、价格 %+.3f%%；%@",
                           amount, ratio, change, note))
    }

    // MARK: - 全池

    public static func evaluate(pool: [EtfFund], quotes: [String: EtfQuote],
                                histories: [String: [EtfQuote]],
                                baselines: [String: EtfBaseline],
                                settings: EtfSettings, now: Date) -> EtfEvaluation {
        let session = EtfClock.session(now: now, holidays: settings.holidays)
        let core = pool.filter { $0.group == .core }
        var ev = EtfEvaluation(at: now, session: session)

        // 全池参考时刻：重点组行情时间的中位数；与本轮多数标的相差 > 60 秒的不参与共振
        let coreStamps = core.compactMap { quotes[$0.symbol] }.filter { isFresh($0, now: now) }.map(\.ts)
        let reference = medianDate(coreStamps)

        var activities: [EtfObservation] = []
        var warnings: [EtfObservation] = []
        /// 有放量倍数的行（窗口成立）——覆盖与命中的分母
        var volumeRows: [EtfRow] = []
        /// 同时有主动方向的行 —— 只用于方向判据
        var directionRows: [EtfRow] = []
        var cumulativeAmount = 0.0
        var freshCoreCount = 0

        for fund in pool {
            let q = quotes[fund.symbol]
            let history = histories[fund.symbol] ?? []
            let baseline = baselines[fund.symbol]
            var early = earlyWarnings(fund: fund, quote: q, history: history,
                                      baseline: baseline, settings: settings, now: now)
            var w = q.map { window(quote: $0, history: history, baseline: baseline,
                                   settings: settings, now: now) }
                ?? .insufficient("本轮行情缺失")

            // ⚠ 与本轮参考时刻相差 > 60 秒的标的不参与共振 —— 必须在**并入 activities 之前**过滤。
            //   早先是先 append 再置 nil，事件流与通知里仍会出现被排除的标的（2026-12-15 修）。
            if let q, let reference, abs(q.ts.timeIntervalSince(reference)) > 60 {
                w = .insufficient("行情与本轮多数标的相差超过 60 秒，暂停共振判定")
                early = []
            }
            if !settings.enabled { early = [] }

            var activity: EtfObservation?
            if settings.enabled, session.isContinuousTrading {
                activity = concentration(fund: fund, window: w, settings: settings)
                if let activity { activities.append(activity) }
            }
            warnings.append(contentsOf: early)

            let fresh = isFresh(q, now: now, freshSeconds: settings.freshSeconds)
            let earlyFresh = isFastFresh(q, now: now, sampleSeconds: settings.sampleSeconds)
            if fresh { freshCoreCount += 1 }

            var cumulativeRatio: Double?
            if let q, let baseline {
                let exp = baseline.expected(start: 570, end: min(q.minuteOfDay, 900),
                                            beforeDate: q.dayString,
                                            stat: settings.baselineStat,
                                            days: settings.baselineDays)
                if let exp, exp.days >= settings.baselineMinDays, exp.yuan > 0 {
                    cumulativeRatio = q.amountYuan / exp.yuan
                }
            }
            let row = EtfRow(fund: fund, quote: q, window: w, activity: activity,
                             early: early.first, cumulativeRatio: cumulativeRatio,
                             fresh: fresh, earlyFresh: earlyFresh)
            ev.rows.append(row)
            if fund.group == .core {
                if w.ratio != nil { volumeRows.append(row) }
                if w.ratio != nil, w.imbalance != nil { directionRows.append(row) }
            }
            if fund.group == .core, fresh, let q { cumulativeAmount += q.amountYuan }
        }

        ev.activities = activities
        ev.earlyWarnings = warnings
        ev.coreTotal = core.count
        ev.validCount = volumeRows.count
        ev.freshCount = freshCoreCount
        ev.coverage = core.isEmpty ? 0 : Double(volumeRows.count) / Double(core.count)
        ev.directionCoverage = core.isEmpty ? 0 : Double(directionRows.count) / Double(core.count)

        // 全池成交额只统计"有方向"的行：净额需要方向，总额跟着同一批走，避免两张皮
        let amount = directionRows.reduce(0.0) { $0 + ($1.window.amountYi ?? 0) }
        let expected = directionRows.reduce(0.0) { sum, row in
            guard let ratio = row.window.ratio, ratio > 0, let a = row.window.amountYi else { return sum }
            return sum + a / ratio
        }
        let net = directionRows.reduce(0.0) { $0 + ($1.window.netYi ?? 0) }
        ev.windowAmountYi = directionRows.isEmpty ? nil : amount
        ev.windowNetYi = directionRows.isEmpty ? nil : net
        ev.windowRatio = expected > 0 ? amount / expected : nil
        ev.imbalance = amount > 0 ? net / amount : nil
        ev.windowReturnPct = amount > 0
            ? directionRows.reduce(0.0) { $0 + ($1.window.returnPct ?? 0) * ($1.window.amountYi ?? 0) } / amount
            : nil
        ev.cumulativeAmountYi = freshCoreCount > 0 ? cumulativeAmount / 1e8 : nil

        // 广度按**指数类别**去重：同一波行情里三只科创50 ETF 只算一票
        let coreCategories = Set(core.map(\.indexCategory)).count
        // 命中 = 倍数达标「且」成交额不低于兜底下限：只有 300 万成交的标的不该算「放量共振」
        let hits = volumeRows.filter { row in
            guard let ratio = row.window.ratio, let amount = row.window.amountYi else { return false }
            return ratio >= settings.volumeRatio && amount >= settings.minWindowYi
        }
        // 方向只在"有方向字段"的命中里加权：缺方向的标的若把成交额一起算进分母，
        // 会把真实的方向差额稀释到门槛以下（行情源降级时尤其明显）
        let hitDirection = hits.filter { $0.window.imbalance != nil }
        let hitAmount = hitDirection.reduce(0.0) { $0 + ($1.window.amountYi ?? 0) }
        let hitNet = hitDirection.reduce(0.0) { $0 + ($1.window.netYi ?? 0) }
        let hitImbalance = hitAmount > 0 ? hitNet / hitAmount : nil
        let hitReturn = hitAmount > 0
            ? hits.reduce(0.0) { $0 + ($1.window.returnPct ?? 0) * ($1.window.amountYi ?? 0) } / hitAmount
            : nil
        ev.hitCount = hits.count
        ev.medianRatio = EtfMath.median(hits.compactMap { $0.window.ratio })
        ev.categoryTotal = coreCategories
        ev.hitCategoryCount = Set(hits.map(\.fund.indexCategory)).count

        let buyers = directionRows.filter { $0.window.direction == .buy || $0.window.direction == .support }
        let sellers = directionRows.filter { $0.window.direction == .sell }
        let absorbers = directionRows.filter { $0.window.evidence == "passive_absorption" }
        ev.buyCount = buyers.count
        ev.sellCount = sellers.count

        func categoryBreadth(_ rows: [EtfRow]) -> Double {
            guard coreCategories > 0 else { return 0 }
            return Double(Set(rows.map(\.fund.indexCategory)).count) / Double(coreCategories)
        }

        // 候选方向
        var candidate = EtfDirection.neutral
        var reasons: [String] = []
        if !settings.enabled {
            candidate = .paused
            reasons = ["后台仍运行，行情采集与新信号生成已暂停"]
        } else if !session.isContinuousTrading {
            candidate = .closed
            reasons = ["盘前、午休、收盘及休市日不生成盘中操作信号"]
        } else if core.isEmpty {
            candidate = .insufficient
            reasons = ["将 ETF 设为重点后可生成全池方向参考"]
        } else if ev.coverage < settings.minCoverage {
            let warming = ev.rows.filter { $0.fund.group == .core && $0.window.direction == .warming }.count
            candidate = Double(warming) >= Double(core.count) * settings.minCoverage && warming > 0
                ? .warming : .insufficient
            let need = Int(ceil(Double(core.count) * settings.minCoverage))
            reasons = ["有效窗口覆盖 \(volumeRows.count)/\(core.count)，要求至少 \(need) 只"]
        } else {
            // 主判据：命中只数 + 类别广度。总额比值只做展示（会被一两只大票主导）
            let needHits = Swift.max(2, Swift.min(settings.minHitCount, core.count))
            let hitShare = coreCategories > 0
                ? Double(ev.hitCategoryCount) / Double(coreCategories) : 0
            let amountPass = (ev.windowAmountYi ?? 0) >= settings.minWindowYi
            if hits.count < needHits || hitShare < settings.minBreadth || !amountPass {
                reasons = [String(format: "放量命中 %d 只（门槛 %d 只）、覆盖 %d/%d 个指数类别（门槛 %.0f%%）",
                                  hits.count, needHits, ev.hitCategoryCount, coreCategories,
                                  settings.minBreadth * 100)]
                if !amountPass {
                    reasons.append(String(format: "窗口成交额 %.2f 亿低于兜底下限 %.2f 亿",
                                          ev.windowAmountYi ?? 0, settings.minWindowYi))
                }
            } else if let medRatio = ev.medianRatio, medRatio >= settings.volumeRatio,
                      let imbalance = hitImbalance {
                let buyBreadth = categoryBreadth(buyers)
                let sellBreadth = categoryBreadth(sellers)
                if imbalance >= settings.imbalance,
                   buyBreadth >= settings.minBreadth,
                   indexCategoryCount(buyers) >= 2 {
                    let supportShare = Double(buyers.filter { $0.window.direction == .support }.count)
                        / Double(max(buyers.count, 1))
                    if let ret = hitReturn, ret >= -0.05 {
                        candidate = supportShare >= 0.5 ? .support : .buy
                    }
                } else if imbalance <= -settings.imbalance {
                    let absorbBreadth = categoryBreadth(absorbers)
                    if absorbBreadth >= settings.minBreadth, indexCategoryCount(absorbers) >= 2,
                       let ret = hitReturn, abs(ret) <= 0.02,
                       sellBreadth < settings.minBreadth {
                        candidate = .support
                        reasons.append("主动卖盘占优但多个指数 ETF 的窗口价格横稳，符合疑似被动承接规则")
                    } else if sellBreadth >= settings.minBreadth, indexCategoryCount(sellers) >= 2,
                              let ret = hitReturn, ret <= -0.03 {
                        candidate = .sell
                    }
                }
                reasons.append(String(format: "命中 %d 只、中位 %.2f×、方向差额 %+.1f%%、类别广度 %.0f%%",
                                      hits.count, medRatio, imbalance * 100, hitShare * 100))
                reasons.append("买入／承接 \(buyers.count) 只、卖出 \(sellers.count) 只；至少两个指数类别")
            } else if ev.medianRatio == nil {
                reasons = ["窗口倍数不可用（基线或窗口未就绪），不据此推断方向"]
            } else {
                reasons = ["命中标的的主动方向字段缺失，方向判据暂停"]
            }
        }
        if reasons.isEmpty {
            reasons = ["成交放量、主动方向与价格／广度尚未形成共振；不能据此断言特定资金未参与"]
        }

        if candidate.isActionable {
            let ratioBonus = min(25.0, (max(ev.medianRatio ?? 1, 1) - 1) * 12)
            let imbBonus = min(20.0, abs(hitImbalance ?? 0) * 50)
            let breadth = max(categoryBreadth(buyers), categoryBreadth(sellers))
            ev.strength = Int(min(100, 35 + ratioBonus + imbBonus + breadth * 20).rounded())
        }
        ev.candidate = candidate
        ev.reasons = reasons
        return ev
    }

    static func medianDate(_ dates: [Date]) -> Date? {
        guard !dates.isEmpty else { return nil }
        let sorted = dates.sorted()
        return sorted[sorted.count / 2]
    }

    static func indexCategoryCount(_ rows: [EtfRow]) -> Int {
        Set(rows.map { $0.fund.indexCategory }).count
    }
}

public enum EtfLabels {
    public static let early: [String: String] = [
        "lift": "早期预警 · 突发放量抬升",
        "rebound": "早期预警 · 放量低位回拉",
        "hold": "早期预警 · 放量企稳承接",
        "watch": "早期预警 · 放量方向待辨",
        "pressure": "早期预警 · 放量回落抛压",
    ]
    public static let activity: [String: String] = [
        "lift": "集中放量 · 价格抬升",
        "hold": "集中放量 · 承接迹象",
        "pressure": "集中放量回落 · 抛压观察",
    ]
}

// MARK: - 连续确认与冷却

public enum EtfConfirm {
    /// 按**新行情分钟**累计确认数；抬升 ↔ 横稳之间切换可持续累计，其余情况重新计数。
    /// - Parameter sameRules: 参数/清单哈希未变时才允许继承上一轮计数
    public static func step(_ candidates: [EtfObservation], previous: [EtfObservation],
                            settings: EtfSettings, sameRules: Bool) -> [EtfObservation] {
        var old: [String: EtfObservation] = [:]
        if sameRules { for p in previous { old[p.symbol] = p } }
        return candidates.map { candidate in
            var hit = candidate
            var count = 1
            if let prior = old[hit.symbol], prior.family == hit.family {
                let gap = hit.end.timeIntervalSince(prior.end)
                if sameMinute(hit.end, prior.end), gap >= 0 {
                    count = prior.confirmCount
                } else if hit.end > prior.end, gap > 0, gap <= 90 {
                    count = prior.confirmCount + 1
                }
            }
            hit.confirmCount = count
            hit.confirmed = count >= settings.confirmMinutes
            return hit
        }
    }

    static func sameMinute(_ a: Date, _ b: Date) -> Bool {
        let ca = ChinaTime.calendar.dateComponents([.year, .month, .day, .hour, .minute], from: a)
        let cb = ChinaTime.calendar.dateComponents([.year, .month, .day, .hour, .minute], from: b)
        return ca == cb
    }
}