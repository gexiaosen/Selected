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
    public var baselineDays = 0
    public var baselineEstimated = false
    public var interpolated = false
    /// "passive_absorption" = 主动卖盘占优但价格横稳（非挂单识别）
    public var evidence: String?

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
                amountYi: Double, ratio: Double, returnPct: Double, reboundPct: Double,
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
public struct EtfRow: Sendable, Identifiable {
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
}

public enum EtfRules {

    // MARK: - 新鲜度

    /// 当日、180 秒内、未来不超过 30 秒。
    public static func isFresh(_ q: EtfQuote?, now: Date) -> Bool {
        guard let q, q.ts != .distantPast else { return false }
        let age = now.timeIntervalSince(q.ts)
        return ChinaTime.day(q.ts) == ChinaTime.day(now) && age >= -30 && age <= 180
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
        guard isFresh(q, now: now) else {
            return .insufficient("行情日期不符或延迟超过 180 秒")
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
        let points = unique.values.sorted { $0.ts < $1.ts }
        guard let old = points.min(by: {
            abs(end.timeIntervalSince($0.ts) - windowSeconds) < abs(end.timeIntervalSince($1.ts) - windowSeconds)
        }), abs(end.timeIntervalSince(old.ts) - windowSeconds) <= 45 else {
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
        for (a, b) in zip(trimmed, trimmed.dropFirst()) where b.ts.timeIntervalSince(a.ts) > 100 {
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
                                            beforeDate: q.dayString)

        var w = EtfWindowResult()
        w.amountYi = amount / 1e8
        w.returnPct = priceReturn
        w.start = old.ts
        w.end = q.ts
        w.baselineDays = expectation?.days ?? 0
        w.baselineEstimated = expectation?.estimated ?? false
        w.interpolated = expectation?.interpolated ?? false

        if amount <= 0 { return with(w, .insufficient, "窗口无新增成交，不以零成交推断撤退") }
        guard let exp = expectation, exp.days >= 5, exp.yuan > 0 else {
            return with(w, .insufficient, "完整历史基线少于 5 个交易日，暂停放量判定")
        }
        // 基线超过 10 个自然日未更新 → 停
        if let last = ChinaTime.parseDay(exp.lastDate),
           let today = ChinaTime.parseDay(q.dayString),
           let gap = Calendar(identifier: .gregorian).dateComponents([.day], from: last, to: today).day,
           gap > 10 {
            return with(w, .insufficient, "历史基线超过 10 个自然日未更新")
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
        guard settings.enabled, settings.activityEnabled, settings.earlyEnabled else { return [] }
        guard EtfClock.session(now: now, holidays: settings.holidays).isContinuousTrading else { return [] }
        guard let q = quote, isFastFresh(q, now: now, sampleSeconds: settings.sampleSeconds) else { return [] }

        let end = q.ts
        let endMinute = q.minuteOfDay
        let sessionStart = EtfClock.sessionStart(forMinute: endMinute)
        let all = (history + [q])
            .filter { $0.dayString == q.dayString && $0.ts <= end && $0.minuteOfDay >= sessionStart }
        var unique: [Date: EtfQuote] = [:]
        for p in all { unique[p.ts] = p }
        let points = unique.values.sorted { $0.ts < $1.ts }

        let interval = Double(settings.sampleSeconds)
        let maxGap = max(25, interval * 2.5)
        var hits: [EtfObservation] = []

        let windows: [(Int, Double, Double)] = [
            (1, settings.earlyMinYi, settings.earlyVolumeRatio),
            (3, settings.activityMinYi, settings.activityVolumeRatio),
        ]
        for (minutes, floorYi, ratioFloor) in windows {
            let tolerance = min(Double(minutes) * 60 * 0.2, max(8, interval * 1.2))
            if endMinute < sessionStart + Double(minutes) { continue }
            let targets = points.filter { abs(end.timeIntervalSince($0.ts) - Double(minutes) * 60) <= tolerance }
            guard let old = targets.min(by: {
                abs(end.timeIntervalSince($0.ts) - Double(minutes) * 60)
                    < abs(end.timeIntervalSince($1.ts) - Double(minutes) * 60)
            }) else { continue }
            let seq = points.filter { $0.ts >= old.ts }
            let need = max(2, Int(ceil(Double(minutes) * 60 / (interval * 1.6))))
            guard seq.count >= need, validSequence(seq, source: q.source, maxGap: maxGap) else { continue }
            guard let exp = baseline?.expected(start: old.minuteOfDay, end: endMinute, beforeDate: q.dayString),
                  exp.days >= 5, exp.yuan > 0 else { continue }
            if let last = ChinaTime.parseDay(exp.lastDate), let today = ChinaTime.parseDay(q.dayString),
               let gap = Calendar(identifier: .gregorian).dateComponents([.day], from: last, to: today).day,
               gap > 10 { continue }

            let amountYi = (q.amountYuan - old.amountYuan) / 1e8
            let ratio = amountYi * 1e8 / exp.yuan
            guard amountYi >= floorYi, ratio >= ratioFloor else { continue }

            let change = (q.price / old.price - 1) * 100
            let low = seq.min(by: { $0.price < $1.price }) ?? q
            let rebound = (q.price / low.price - 1) * 100
            let lowAge = end.timeIntervalSince(low.ts)
            let twoTicksPct = 0.002 / q.price * 100
            let pressureFloor = -max(0.08, twoTicksPct * 2)

            var imbalance: Double?
            if seq.allSatisfy({ $0.outerLots != nil && $0.innerLots != nil }),
               let qo = q.outerLots, let qi = q.innerLots,
               let oo = old.outerLots, let oi = old.innerLots {
                let outer = qo - oo, inner = qi - oi
                if outer + inner > 0 { imbalance = (outer - inner) / (outer + inner) }
            }
            let book = bookSupport(points: seq)

            let candidate: String
            if rebound >= max(0.08, twoTicksPct), lowAge >= min(10, interval),
               let prev = seq.dropLast().last, q.price > prev.price, change < 0.03 {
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
                windowMinutes: minutes, amountYi: amountYi, ratio: ratio, returnPct: change,
                reboundPct: rebound, imbalance: imbalance, directionNote: note,
                start: old.ts, end: q.ts, baselineDays: exp.days,
                estimated: exp.estimated || exp.interpolated,
                reason: String(format: "%d 分钟成交 %.2f 亿元、约同时段 %.2f 倍、价格 %+.3f%%、快照低点回升 %.3f%%；%@",
                               minutes, amountYi, ratio, change, rebound, note)))
        }

        // 每只 ETF 每轮只报一条：明确的介入线索优先于模糊观察；1 分钟抛压若价格仍在跌则优先
        if let pressure = hits.first(where: { $0.windowMinutes == 1 && $0.family == "pressure" }),
           points.count >= 2, q.price < (points.dropLast().last?.price ?? q.price) {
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
        var validRows: [EtfRow] = []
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
            var activity: EtfObservation?
            if settings.enabled, session.isContinuousTrading {
                activity = concentration(fund: fund, window: w, settings: settings)
                if let activity { activities.append(activity) }
            }
            if let q, let reference, abs(q.ts.timeIntervalSince(reference)) > 60 {
                w = .insufficient("行情与本轮多数标的相差超过 60 秒，暂停共振判定")
                activity = nil
            }
            if settings.enabled == false {
                early = []
            }
            warnings.append(contentsOf: early)

            let fresh = isFresh(q, now: now)
            let earlyFresh = isFastFresh(q, now: now, sampleSeconds: settings.sampleSeconds)
            if fresh { freshCoreCount += 1 }

            var cumulativeRatio: Double?
            if let q, let baseline {
                let exp = baseline.expected(start: 570, end: min(q.minuteOfDay, 900), beforeDate: q.dayString)
                if let exp, exp.days >= 5, exp.yuan > 0 { cumulativeRatio = q.amountYuan / exp.yuan }
            }
            ev.rows.append(EtfRow(fund: fund, quote: q, window: w, activity: activity,
                                  early: early.first, cumulativeRatio: cumulativeRatio,
                                  fresh: fresh, earlyFresh: earlyFresh))
            if fund.group == .core, w.imbalance != nil, w.ratio != nil {
                validRows.append(EtfRow(fund: fund, quote: q, window: w, activity: activity,
                                        early: early.first, cumulativeRatio: cumulativeRatio,
                                        fresh: fresh, earlyFresh: earlyFresh))
            }
            if fund.group == .core, fresh, let q { cumulativeAmount += q.amountYuan }
        }

        ev.activities = activities
        ev.earlyWarnings = warnings
        ev.coreTotal = core.count
        ev.validCount = validRows.count
        ev.freshCount = freshCoreCount
        ev.coverage = core.isEmpty ? 0 : Double(validRows.count) / Double(core.count)

        let amount = validRows.reduce(0.0) { $0 + ($1.window.amountYi ?? 0) }
        let expected = validRows.reduce(0.0) { sum, row in
            guard let ratio = row.window.ratio, ratio > 0, let a = row.window.amountYi else { return sum }
            return sum + a / ratio
        }
        let net = validRows.reduce(0.0) { $0 + ($1.window.netYi ?? 0) }
        ev.windowAmountYi = validRows.isEmpty ? nil : amount
        ev.windowNetYi = validRows.isEmpty ? nil : net
        ev.windowRatio = expected > 0 ? amount / expected : nil
        ev.imbalance = amount > 0 ? net / amount : nil
        ev.windowReturnPct = amount > 0
            ? validRows.reduce(0.0) { $0 + ($1.window.returnPct ?? 0) * ($1.window.amountYi ?? 0) } / amount
            : nil
        ev.cumulativeAmountYi = freshCoreCount > 0 ? cumulativeAmount / 1e8 : nil

        let buyers = validRows.filter { $0.window.direction == .buy || $0.window.direction == .support }
        let sellers = validRows.filter { $0.window.direction == .sell }
        let absorbers = validRows.filter { $0.window.evidence == "passive_absorption" }
        ev.buyCount = buyers.count
        ev.sellCount = sellers.count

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
            reasons = ["有效方向窗口覆盖 \(validRows.count)/\(core.count)，要求至少 \(need) 只"]
        } else if amount < settings.minWindowYi {
            reasons = [String(format: "窗口成交额低于 %.1f 亿元门槛，不据此推断撤退", settings.minWindowYi)]
        } else if let ratio = ev.windowRatio, ratio >= settings.volumeRatio, let imbalance = ev.imbalance {
            let buyBreadth = Double(buyers.count) / Double(core.count)
            let sellBreadth = Double(sellers.count) / Double(core.count)
            if imbalance >= settings.imbalance,
               buyBreadth >= settings.minBreadth,
               indexCategoryCount(buyers) >= 2 {
                let supportShare = Double(buyers.filter { $0.window.direction == .support }.count)
                    / Double(max(buyers.count, 1))
                if let ret = ev.windowReturnPct, ret >= -0.05 {
                    candidate = supportShare >= 0.5 ? .support : .buy
                }
            } else if imbalance <= -settings.imbalance {
                let absorbBreadth = Double(absorbers.count) / Double(core.count)
                if absorbBreadth >= settings.minBreadth, indexCategoryCount(absorbers) >= 2,
                   let ret = ev.windowReturnPct, abs(ret) <= 0.02,
                   sellBreadth < settings.minBreadth {
                    candidate = .support
                    reasons.append("主动卖盘占优但多个指数 ETF 的窗口价格横稳，符合疑似被动承接规则")
                } else if sellBreadth >= settings.minBreadth, indexCategoryCount(sellers) >= 2,
                          let ret = ev.windowReturnPct, ret <= -0.03 {
                    candidate = .sell
                }
            }
            reasons.append(String(format: "窗口放量 %.2f×，方向差额占比 %+.1f%%", ratio, imbalance * 100))
            reasons.append("买入／承接共振 \(buyers.count) 只，卖出共振 \(sellers.count) 只；至少需要两个指数类别")
        }
        if reasons.isEmpty {
            reasons = ["成交放量、主动方向与价格／广度尚未形成共振；不能据此断言特定资金未参与"]
        }

        if candidate.isActionable {
            let ratioBonus = min(25.0, (max(ev.windowRatio ?? 1, 1) - 1) * 12)
            let imbBonus = min(20.0, abs(ev.imbalance ?? 0) * 50)
            let breadth = max(Double(buyers.count), Double(sellers.count)) / Double(max(core.count, 1))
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