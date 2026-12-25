import Foundation
import Observation
import SelectedCore

private struct EtfSignalPrevious: Sendable {
    let at: Date
    let rulesHash: String
    let activities: [EtfObservation]

    nonisolated init(_ value: EtfEvaluation, rulesHash: String) {
        at = value.at
        self.rulesHash = rulesHash
        activities = value.activities
    }

    nonisolated init(_ value: EtfStore.LastEvaluation) {
        at = value.at
        rulesHash = value.rulesHash
        activities = value.activities
    }
}

private struct EtfConfigSnapshot: Sendable {
    let settings: EtfSettings
    let pool: [EtfFund]
    let baselines: [String: EtfBaseline]
    let feed: EtfFeedSnapshot
    let evaluation: EtfEvaluation?
    let previous: EtfSignalPrevious?
    let rulesHash: String
}

private struct EtfFeedSnapshot: Sendable {
    let day: String
    let events: [EtfStore.Event]
    let early: Int
    let single: Int
    let pool: Int
    let error: String?
}

private struct EtfTickSnapshot: Sendable {
    let accepted: [EtfQuote]
    let history: [String: [EtfQuote]]
    let evaluation: EtfEvaluation
    let rulesHash: String
}

private struct EtfPendingEvent: Sendable {
    let kind: String
    let symbol: String
    let payload: String
    let at: Date
}

nonisolated private func loadEtfFeed(day: String) -> EtfFeedSnapshot {
    let result = EtfStore.eventsDetailed(day: day, limit: 300)
    let counts = EtfStore.dayCounts(day: day)
    return EtfFeedSnapshot(day: day, events: result.value,
                           early: counts.early, single: counts.single, pool: counts.pool,
                           error: result.error)
}

nonisolated private func loadEtfConfig(previous: EtfSignalPrevious?, currentEvaluation: EtfEvaluation?,
                           day: String) -> EtfConfigSnapshot {
    EtfStore.ensureTables()
    let settings = EtfStore.settings()
    let pool = EtfStore.pool()
    let baselines = EtfStore.baselines()
    let feed = loadEtfFeed(day: day)
    var evaluation = currentEvaluation
    if evaluation == nil {
        let latest = EtfStore.latestQuotes()
        if !latest.isEmpty {
            evaluation = EtfRules.evaluate(pool: pool, quotes: latest, histories: [:],
                                           baselines: baselines, settings: settings, now: Date())
        }
    }
    let restored = previous ?? EtfStore.lastEvaluation().map(EtfSignalPrevious.init)
    return EtfConfigSnapshot(settings: settings, pool: pool, baselines: baselines,
                             feed: feed, evaluation: evaluation, previous: restored,
                             rulesHash: EtfStore.rulesHash(settings: settings, pool: pool))
}

nonisolated private func computeEtfTick(funds: [EtfFund], quotes: [String: EtfQuote],
                            history: [String: [EtfQuote]], baselines: [String: EtfBaseline],
                            settings: EtfSettings, now: Date) -> EtfTickSnapshot {
    var nextHistory = history
    let accepted = quotes.values.filter { q in
        guard q.ts != .distantPast else { return false }
        if q.ts.timeIntervalSince(now) > 30 { return false }
        if let last = nextHistory[q.symbol]?.last, q.ts < last.ts { return false }
        return true
    }
    for q in accepted {
        var list = nextHistory[q.symbol] ?? []
        list.append(q)
        let cutoff = now.addingTimeInterval(-20 * 60)
        if let last = list.last {
            let sessionStart = EtfClock.sessionStart(forMinute: last.minuteOfDay)
            list = list.filter { $0.ts >= cutoff && $0.ts <= now && $0.minuteOfDay >= sessionStart }
        }
        nextHistory[q.symbol] = list
    }
    let current = Dictionary(uniqueKeysWithValues: accepted.map { ($0.symbol, $0) })
    let evaluation = EtfRules.evaluate(pool: funds, quotes: current, histories: nextHistory,
                                       baselines: baselines, settings: settings, now: now)
    return EtfTickSnapshot(accepted: accepted, history: nextHistory, evaluation: evaluation,
                           rulesHash: EtfStore.rulesHash(settings: settings, pool: funds))
}

/// ETF 异动监控的**采样与判定循环**（App 层，常驻）。
///
/// ## 节奏
/// | 情形 | 行为 |
/// |------|------|
/// | 连续交易时段（09:30–11:30 / 13:00–15:00） | 每 **5 秒**采一轮（与自选轮询同节奏，量很小：30 只一个批次） |
/// | 盘前 / 午休 / 收盘 / 周末 / 休市日 | 不采样，30 秒看一次门（零请求） |
/// | 手动「刷新」 | 立刻补采一轮（非交易时段也照请求，用于收盘后核对） |
///
/// ## 为什么独立于 `AlertMonitor`
/// `AlertMonitor` 的节奏是"自选 5 秒 / 失焦 60 秒"，它的语义是**提醒**；ETF 监控需要
/// 早期预警的 1 分钟窗口（60 秒一发就没有窗了）。两路各自 5 秒、共两个请求/5 秒，
/// 仍在公开接口的常规承受范围内；错误重试与退避各自独立，不会互相拖死。
///
/// ## 线程
/// 本类 `@MainActor`（界面直接读状态）；网络在 async 里让出，落库走 `Task.detached`。
@MainActor
@Observable
final class EtfMonitor {
    static let shared = EtfMonitor()
    private init() {}

    // MARK: - 对外状态

    var settings: EtfSettings = EtfSettings()
    var pool: [EtfFund] = []
    var evaluation: EtfEvaluation?
    var baselines: [String: EtfBaseline] = [:]
    var lastQuoteAt: Date?
    var warnings: [String] = []
    /// 事件库读取失败；正常零行时保持 nil。
    var readError: String?
    var baselineLoading = false
    var dayEvents: [EtfStore.Event] = []
    var dayCounts: (early: Int, single: Int, pool: Int) = (0, 0, 0)
    var loaded = false
    /// 手动刷新在跑（按钮转圈）
    var refreshing = false

    // MARK: - 内部状态

    private var loop: Task<Void, Never>?
    private var ticking = false
    private var forceOnce = false
    /// 最近 20 分钟的逐笔（按 symbol），窗口计算的数据源
    private var history: [String: [EtfQuote]] = [:]
    private var lastFetchAt: Date?
    private var lastTickPrune: Date?
    private var eventsDay = ChinaTime.day()
    private var eventsRefreshedAt: Date?
    private var lastSignal: EtfDirection = .neutral
    private var lastSignalMinute = ""
    private var poolConfirm = 0
    private var poolRecorded = false
    private var lastBaselineAttempt: Date?
    private var persistedPrevious: EtfSignalPrevious?
    private var lastEvaluationHash = ""
    private var feedLoading = false
    private var reloadTask: Task<Void, Never>?
    private var signalWriteTask: Task<Void, Never>?
    private var configGeneration = 0
    /// 采样间隔：与自选轮询同一节奏（老板 2026-12-14 拍板 5 秒）。
    static let tickSeconds: TimeInterval = 5

    // MARK: - 生命周期

    func start() {
        guard loop == nil else { return }
        // 基线抓取推迟 15 秒：启动瞬间已有自选/板块/看板三路请求，30 只 ETF 的
        // 5 分钟 K（10 批 × 3 并发）挤在一起会互相拖慢首屏。
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            self?.refreshBaselines(force: false)
        }
        loop = Task { [weak self] in
            await self?.reloadConfig()
            guard !Task.isCancelled else { return }
            self?.loaded = true
            while !Task.isCancelled {
                await self?.tick()
                guard !Task.isCancelled else { break }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
        reloadTask?.cancel()
        reloadTask = nil
        signalWriteTask?.cancel()
        signalWriteTask = nil
    }

    /// 从库重载设置与清单。数据库读取、JSON 解码和首次评估都在后台完成。
    func reloadConfig() async {
        configGeneration += 1
        let generation = configGeneration
        let day = eventsDay
        let previous = persistedPrevious ?? evaluation.map {
            EtfSignalPrevious($0, rulesHash: lastEvaluationHash)
        }
        let current = evaluation
        let snapshot = await Task.detached(priority: .userInitiated) {
            loadEtfConfig(previous: previous, currentEvaluation: current, day: day)
        }.value
        guard generation == configGeneration, !Task.isCancelled else { return }
        settings = snapshot.settings
        pool = snapshot.pool
        baselines = snapshot.baselines
        evaluation = snapshot.evaluation
        persistedPrevious = snapshot.previous
        lastEvaluationHash = snapshot.rulesHash
        applyFeed(snapshot.feed)
    }

    /// 非 async 页面入口；快速连续保存只保留最后一次重载。
    func scheduleReload() {
        reloadTask?.cancel()
        reloadTask = Task { [weak self] in
            await self?.reloadConfig()
        }
    }

    /// 手动补采一轮（按钮入口）
    func refreshNow() {
        forceOnce = true
        refreshing = true
        Task { await tick() }
    }

    // MARK: - 一轮

    private func tick() async {
        guard !ticking else { return }
        ticking = true
        defer { ticking = false }

        let now = Date()
        let generation = configGeneration
        let session = EtfClock.session(now: now, holidays: settings.holidays)
        let force = forceOnce
        forceOnce = false

        // 非交易时段：30 秒看一次门，不发任何请求
        if !settings.enabled {
            refreshing = false
            return
        }
        if !session.isContinuousTrading, !force {
            refreshing = false
            // 收盘后仍把当日事件刷一次（页面停在这一页时能看到定稿数据）
            if eventsRefreshedAt == nil || now.timeIntervalSince(eventsRefreshedAt!) > 30 {
                refreshEventFeed(now: now)
            }
            return
        }
        // 5 秒节流（手动刷新不受限）
        if !force, let last = lastFetchAt, now.timeIntervalSince(last) < Self.tickSeconds { return }

        lastFetchAt = now
        let funds = pool
        guard !funds.isEmpty else { refreshing = false; return }
        let outcome = await EtfQuoteSource.fetch(funds)
        warnings = outcome.warnings

        // 逐笔校验、窗口整理和规则评估统一在后台执行；主 Actor 只发布结果。
        let historySnapshot = history
        let baselineSnapshot = baselines
        let settingsSnapshot = settings
        let quotesSnapshot = outcome.quotes
        let computed = await Task.detached(priority: .userInitiated) {
            computeEtfTick(funds: funds, quotes: quotesSnapshot, history: historySnapshot,
                           baselines: baselineSnapshot, settings: settingsSnapshot, now: now)
        }.value
        guard generation == configGeneration, !Task.isCancelled else {
            refreshing = false
            return
        }
        let accepted = computed.accepted
        history = computed.history
        if !accepted.isEmpty {
            lastQuoteAt = accepted.map(\.ts).max()
            // 落库（后台串行；不挡界面）
            let snapshot = Array(accepted)
            Task.detached(priority: .utility) {
                EtfStore.saveQuotes(snapshot)
            }
            // 明细表按分钟清理：只留最近 20 分钟
            if lastTickPrune == nil || now.timeIntervalSince(lastTickPrune!) > 60 {
                lastTickPrune = now
                Task.detached(priority: .utility) {
                    EtfStore.pruneTicks(before: now.addingTimeInterval(-20 * 60))
                }
            }
        }

        let ev = computed.evaluation
        let previous = persistedPrevious ?? evaluation.map {
            EtfSignalPrevious($0, rulesHash: lastEvaluationHash)
        }
        persistedPrevious = nil
        evaluation = ev
        lastEvaluationHash = computed.rulesHash
        refreshing = false

        handleSignal(ev, previous: previous, hash: computed.rulesHash, now: now)
        refreshEventFeed(now: now)
        maybeRefreshBaselines(now: now)
    }

    // MARK: - 信号落库与通知

    private func handleSignal(_ ev: EtfEvaluation, previous: EtfSignalPrevious?,
                              hash: String, now: Date) {
        var pendingEvents: [EtfPendingEvent] = []
        let sameRules = previous?.rulesHash == hash
            && (previous.map { now.timeIntervalSince($0.at) < 120 } ?? false)

        // ① 单只集中放量：连续确认
        let confirmedActivities = EtfConfirm.step(ev.activities,
                                                  previous: previous?.activities ?? [],
                                                  settings: settings,
                                                  sameRules: sameRules)
        let priorKeys = Set((previous?.activities ?? []).filter { $0.confirmed }
            .map { "\($0.symbol)|\($0.family)|\(minuteKey($0.end))" })
        // 当日事件只在**本轮开头读一次**：早期预警可能一次命中 10 只以上，
        // 逐条回库查冷却会把一次 tick 变成几十次小查询。
        let today = ChinaTime.day(now)
        let todayEvents = eventsDay == today ? dayEvents : []
        var notifiedSingles = 0
        for hit in confirmedActivities where hit.confirmed {
            guard notifiedSingles < settings.notifyMaxSingle else { break }
            let key = "\(hit.symbol)|\(hit.family)|\(minuteKey(hit.end))"
            guard !priorKeys.contains(key) else { continue }
            // 冷却：同标的同方向族 10 分钟内只报一次
            guard !hasRecent(todayEvents, kind: "single", symbol: hit.symbol,
                             family: hit.family, minutes: settings.cooldownMinutes, now: now) else { continue }
            if let event = makeJSONEvent(kind: "single", symbol: hit.symbol, value: hit, at: hit.end) {
                pendingEvents.append(event)
            }
            notifiedSingles += 1
            notify(title: "ETF 异动 · \(hit.name)",
                   body: "\(hit.label)：\(String(format: "窗口 %.2f 亿、同时段 %.2f 倍、价格 %+.2f%%", hit.amountYi, hit.ratio, hit.returnPct))",
                   id: "etf-single-\(hit.symbol)-\(minuteKey(hit.end))")
        }

        // ② 早期预警：按「标的 + 分钟」去重（5 秒一轮，同一分钟会反复命中）
        // 早期预警一批可能命中十几只：落库不设限，通知每轮最多 3 条（介入线索优先、倍数高的优先），
        // 否则一次放量会把通知中心刷满。
        let ranked = ev.earlyWarnings.sorted {
            if ($0.family == "entry") != ($1.family == "entry") { return $0.family == "entry" }
            return $0.ratio > $1.ratio
        }
        var notifiedEarly = 0
        for hit in ranked {
            guard notifiedEarly < settings.notifyMaxEarly else { break }
            guard !hasRecent(todayEvents, kind: "early", symbol: hit.symbol,
                             family: nil, minutes: settings.earlyDedupMinutes, minuteStamp: minuteKey(hit.end),
                             now: now) else { continue }
            if let event = makeJSONEvent(kind: "early", symbol: hit.symbol, value: hit, at: hit.end) {
                pendingEvents.append(event)
            }
            notifiedEarly += 1
            notify(title: "ETF 早期预警 · \(hit.name)",
                   body: "\(hit.label)：\(String(format: "%.2f 亿、同时段 %.2f 倍、价格 %+.2f%%", hit.amountYi, hit.ratio, hit.returnPct))",
                   id: "etf-early-\(hit.symbol)-\(minuteKey(hit.end))")
        }

        // ③ 全池方向：连续两个新行情分钟确认后才算一次"状态变化"
        if ev.candidate.isActionable {
            if ev.candidate == lastSignal, sameRules {
                if lastSignalMinute != minuteKey(ev.at) {
                    poolConfirm += 1
                    lastSignalMinute = minuteKey(ev.at)
                }
            } else {
                poolConfirm = 1
                lastSignalMinute = minuteKey(ev.at)
                poolRecorded = false
            }
            lastSignal = ev.candidate
            if poolConfirm >= settings.confirmMinutes, !poolRecorded {
                poolRecorded = true
                let payload = poolPayload(ev)
                pendingEvents.append(EtfPendingEvent(kind: "pool", symbol: "", payload: payload, at: ev.at))
                notify(title: "ETF 全池 · \(ev.candidate.label)",
                       body: ev.reasons.prefix(2).joined(separator: "；"),
                       id: "etf-pool-\(ev.candidate.rawValue)-\(minuteKey(ev.at))")
            }
        } else {
            if ev.candidate != .observing { poolConfirm = 0 }
            lastSignal = ev.candidate
            poolRecorded = false
        }

        persistSignal(events: pendingEvents, at: now, candidate: ev.candidate,
                      rulesHash: hash, activities: confirmedActivities, feedDay: today)
        // 页面拿到的是确认后的计数
        evaluation?.activities = confirmedActivities
    }

    private func minuteKey(_ date: Date) -> String {
        String(ChinaTime.stamp(date).prefix(16))
    }

    private func makeJSONEvent<T: Encodable>(kind: String, symbol: String,
                                             value: T, at date: Date) -> EtfPendingEvent? {
        guard let data = try? JSONEncoder().encode(value),
              let text = String(data: data, encoding: .utf8) else { return nil }
        return EtfPendingEvent(kind: kind, symbol: symbol, payload: text, at: date)
    }

    private func persistSignal(events: [EtfPendingEvent], at: Date, candidate: EtfDirection,
                               rulesHash: String, activities: [EtfObservation], feedDay: String) {
        let previous = signalWriteTask
        signalWriteTask = Task { [weak self] in
            await previous?.value
            let feed = await Task.detached(priority: .utility) { () -> EtfFeedSnapshot? in
                EtfStore.saveLastEvaluation(at: at, candidate: candidate,
                                            rulesHash: rulesHash, activities: activities)
                for event in events {
                    EtfStore.recordEvent(kind: event.kind, symbol: event.symbol,
                                         payload: event.payload, at: event.at)
                }
                return events.isEmpty ? nil : loadEtfFeed(day: feedDay)
            }.value
            guard !Task.isCancelled else { return }
            if let feed {
                self?.applyFeed(feed)
            }
        }
    }

    private func poolPayload(_ ev: EtfEvaluation) -> String {
        let obj: [String: Any] = [
            "signal": ev.candidate.rawValue,
            "label": ev.candidate.label,
            "coverage": ev.coverage,
            "amount": ev.windowAmountYi ?? 0,
            "ratio": ev.windowRatio ?? 0,
            "imbalance": ev.imbalance ?? 0,
            "returnPct": ev.windowReturnPct ?? 0,
            "buyCount": ev.buyCount,
            "sellCount": ev.sellCount,
            "strength": ev.strength,
            "reasons": ev.reasons,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: obj),
              let text = String(data: data, encoding: .utf8) else { return "{}" }
        return text
    }

    /// 冷却查询：在**本轮已取到的当日事件**上过滤（不再回库）。
    private func hasRecent(_ dayList: [EtfStore.Event], kind: String, symbol: String,
                           family: String?, minutes: Int, minuteStamp: String? = nil,
                           now: Date) -> Bool {
        let since = now.addingTimeInterval(-Double(minutes) * 60)
        let events = dayList.filter { $0.kind == kind && $0.symbol == symbol && $0.ts >= since }
        if let minuteStamp {
            return events.contains { minuteKey($0.ts) == minuteStamp }
        }
        guard let family else { return !events.isEmpty }
        return events.contains { e in
            guard let data = e.payload.data(using: .utf8),
                  let o = try? JSONDecoder().decode(EtfObservation.self, from: data) else { return false }
            return o.family == family
        }
    }

    private func notify(title: String, body: String, id: String) {
        guard settings.notifyEnabled, !AlertPause.isPaused else { return }
        Notifier.shared.send(title: title, body: body, identifier: id)
    }

    // MARK: - 事件流

    private func refreshEventFeed(now: Date) {
        let day = ChinaTime.day(now)
        if day != eventsDay {
            eventsDay = day
            dayEvents = []
            readError = nil
        }
        guard !feedLoading else { return }
        feedLoading = true
        Task { [weak self] in
            let feed = await Task.detached(priority: .utility) {
                loadEtfFeed(day: day)
            }.value
            self?.feedLoading = false
            self?.applyFeed(feed)
        }
    }

    private func applyFeed(_ feed: EtfFeedSnapshot) {
        guard feed.day == eventsDay else { return }
        readError = feed.error
        // 读取失败时保留上一份快照，绝不把故障画成「今日无信号」。
        if feed.error == nil {
            dayEvents = feed.events
            dayCounts = (feed.early, feed.single, feed.pool)
        }
        eventsRefreshedAt = Date()
    }

    // MARK: - 基线维护

    private func maybeRefreshBaselines(now: Date) {
        guard lastBaselineAttempt == nil || now.timeIntervalSince(lastBaselineAttempt!) > 600 else { return }
        refreshBaselines(force: false)
    }

    /// 抓取缺失的基线（每只每天最多一次）。非阻塞，不参与采样循环的节拍。
    func refreshBaselines(force: Bool) {
        guard !baselineLoading else { return }
        baselineLoading = true
        lastBaselineAttempt = Date()
        let today = ChinaTime.day()
        let pending = pool.filter { force || baselines[$0.symbol]?.asOf != today }
        guard !pending.isEmpty else {
            baselineLoading = false
            return
        }
        Task { [weak self] in
            var errors: [String] = []
            for chunk in stride(from: 0, to: pending.count, by: 3).map({ Array(pending[$0..<Swift.min($0 + 3, pending.count)]) }) {
                await withTaskGroup(of: (String, EtfBaseline?).self) { group in
                    for fund in chunk {
                        group.addTask {
                            (fund.symbol, await EtfBaselineSource.fetch(symbol: fund.symbol, beforeDate: today))
                        }
                    }
                    for await (symbol, baseline) in group {
                        if let baseline {
                            await Task.detached(priority: .utility) {
                                EtfStore.saveBaseline(baseline)
                            }.value
                            await MainActor.run { self?.baselines[symbol] = baseline }
                        } else {
                            errors.append(symbol)
                        }
                    }
                }
            }
            await MainActor.run {
                self?.baselineLoading = false
                // 2026-12-16 老板：顶栏不再弹「N 只 ETF 的基线未取到」提示（不可用标的已从清单删除），
                // 偶发失败只记日志，下一轮（10 分钟后 / 次日）自动重试
                if !errors.isEmpty {
                    DataSources.logDataSource("etf_baseline", "miss", "未取到 \(errors.count) 只：\(errors.prefix(8).joined(separator: ","))")
                }
            }
        }
    }

    /// 基线就绪数量（页面状态条）：门槛跟随设置里的「基线就绪天数」
    var baselineReadyCount: Int {
        baselines.values.filter { $0.isReady(minDays: settings.baselineMinDays) }.count
    }
}