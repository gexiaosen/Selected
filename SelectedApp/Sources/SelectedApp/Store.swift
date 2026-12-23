import Foundation
import SwiftUI
import Observation
import SelectedCore

/// 初始状态常量（独立于 @Observable 宏，避免存储属性初始化器引用 Self 被拒）
enum InitialState {
    /// 默认查看日期：最近有数据的交易日（首启空库回退今天）
    ///
    /// ⚠ `@MainActor`：这个惰性初始化器读的是**主线程专用**共享连接（`SQLiteReader.shared`
    /// 已 `@MainActor`）—— 谁**第一次**碰它，初始化就跑在谁的线程上，
    /// 所以必须把"只在主线程初始化"写进类型，而不是留给"调用它的地方碰巧在主线程"。
    @MainActor static let viewDate: String = {
        let days = SQLiteReader.shared.availableDays()
        if let latest = days.keys.max() { return latest }
        let f = ChinaTime.dayFormatter
        return f.string(from: Date())
    }()
}

/// 全局状态（v2 架构）：
/// - 读操作：SQLiteReader 直读（毫秒级）
/// - 写操作：全部原生（后台线程执行，不阻塞 UI）；失败就直接报错，不静默换引擎
/// - 全局查看日期 viewDate：所有页面联动；历史模式（viewDate ≠ 今天）禁用写操作
@Observable
@MainActor
final class Store {
    static let shared = Store()

    // MARK: - 全局查看日期

    /// 当前查看日期（默认最近有数据的交易日，避免打开即满屏空态；
    /// 用户手动选历史日期后固定，回最新后恢复跟随）
    var viewDate: String = InitialState.viewDate
    /// 用户手动选过日期（未选过时跨午夜自动跟随最新交易日）
    var userPinnedDate = false
    /// 看板进入后置 true：未手动锁日期时，`refresh()` 的目标从"最近有数据日"
    /// 改成"当天"（周末回落到最近有数据日）。手动选日期 / 回到最新会清掉。
    var dashboardFollowsToday = false
    /// 有数据的日期集合（key = 交易日，value = 1）
    var dayMeta: [String: Int] = [:]

    /// 数据源新鲜度：每源最近**成功**取数日期 + 🟢🟡🔴。
    /// 判据全部来自本地（`data_source_logs` + `dayMeta`），不触网、不碰引擎输出。
    var sourceFreshness: [SourceFreshness] = []

    var today: String {
        let f = ChinaTime.dayFormatter
        return f.string(from: Date())
    }

    /// 最近有数据的交易日（dayMeta 最大 key；尚无数据时兜底今天）
    var latestDataDate: String { dayMeta.keys.max() ?? today }

    /// 看板默认目标：工作日 = 当天；周末 = 最近有数据日（避免周末看板全空）。
    /// ⚠ 节假日无法在 UI 线程同步确认，仍按当天；实时卡会显示最近一笔行情并标注。
    var dashboardDefaultDate: String {
        ChinaTime.isWeekend() ? latestDataDate : today
    }

    /// 历史模式：查看「既非今天、也非最新交易日」的日期。
    var isHistorical: Bool {
        guard let latest = dayMeta.keys.max() else { return false }
        return viewDate != today && viewDate != latest
    }

    /// **预览模式**：供 SwiftUI `#Preview` 使用 ——
    /// 视图照常读**真实开发库**（预览进程独立，不碰生产数据），但**抑制网络拉取**：
    /// 实时指数 / 实时灯 / 3 日趋势等 `.task` 副作用全部短路，
    /// 让 Preview 稳定渲染已落库数据（空库时正好看空态）。
    /// ⚠ 只应在 `#Preview` 闭包里置位；App 运行路径永不置位。
    var previewMode = false

    func setViewDate(_ date: String) {
        userPinnedDate = true
        dashboardFollowsToday = false
        guard date != viewDate else { return }
        viewDate = date
        refresh()
    }

    /// 回到最新交易日（默认跟随态；引擎写操作对最新交易日开放）
    func backToLatest() {
        userPinnedDate = false
        dashboardFollowsToday = false
        let target = latestDataDate
        guard viewDate != target else { return }
        viewDate = target
        refresh()
    }

    /// 页面空态「最近记录」跳转：固定到目标日期，与手动选日期等价
    func jump(toDate date: String) {
        setViewDate(date)
    }

    /// 前后翻一天（不限有数据的日期）
    func stepDate(_ delta: Int) {
        guard let d = Self.shiftDate(viewDate, by: delta) else { return }
        setViewDate(d)
    }

    static func shiftDate(_ s: String, by days: Int) -> String? {
        let f = ChinaTime.dayFormatter
        guard let base = f.date(from: s) else { return nil }
        guard let shifted = ChinaTime.calendar.date(byAdding: .day, value: days, to: base) else { return nil }
        return f.string(from: shifted)
    }

    // MARK: - 直读数据

    var liveIndex: JSONValue?
    var liveIndexQuotes: [String: StockQuote] = [:]
    var liveIndexFetchedAt: Date?
    var historicalIndexQuotes: [String: StockQuote] = [:]
    var historicalIndexQuotesDate: String?
    var historicalIndexQuotesAsOf: String?
    var historicalIndexQuotesFetching = false
    @ObservationIgnored var pendingHistoricalIndexDate: String?
    // 板块热度排行 / 昨日涨停表现（按 viewDate 加载，见 `loadBoardHeat`）
    var boardHeatRows: [BoardHeatPoint] = []
    /// 盘中「领涨板块 TopN」（单页轻量请求，只进内存；收盘由 15:10 全量任务覆盖 DB）
    var liveTopBoards: [BoardHeatPoint] = []
    var liveTopBoardsUpdatedAt: Date?
    var boardHeatCoveredDays = 0
    /// 板块行情的**最近一次成功抓取时刻**（ISO 文本）——供"盘中快照 / 收盘定稿"标记。
    /// ⚠ 只读库、在 `loadBoardHeat()` 里一次性取（视图 body 不许 poke Store 查库）
    var boardHeatFetchedAt: String?
    // ETF 轮动（周频动量轮动 v1.0）：最新周收盘调仓单 / 最新观察 / 最近周信号 / 日线覆盖
    // 规则「少动」：rotationLatest 只放周收盘正式调仓单，每日盘中/收盘观察放 rotationObservation。
    var rotationLatest: EtfRotationSignal?
    var rotationObservation: EtfRotationSignal?
    var rotationRecent: [EtfRotationSignal] = []
    var rotationCoverage: [EtfRotationStore.Coverage] = []
    var rotationUniverse: [EtfRotationUniverseItem] = []
    var rotationSignalCount = 0
    var rotationLastRunAt: String?
    /// 各标的最近收盘价（symbol → close），持仓市值在实时行情缺失时兜底
    var rotationLastClose: [String: Double] = [:]
    /// 历史回测（后台从 `rot_bars` 现算；数据版本变了才重算）
    var rotationBacktest: EtfRotationBacktest?
    var rotationBacktestLoading = false
    /// 回测结果对应的数据版本键（空 = 尚未算过/已失效）
    var rotationBacktestKey = ""
    /// 当前交易费率摘要（回测副标题展示）
    var rotationFeeSummary = ""
    // 指标快照：库级新鲜度三件套（由 `loadIndicatorSnapshot` 取；
    // 具体某指标的排行留给页面按需查 —— 全市场排行不进全局状态，避免每次 refresh 都拖 36 列查询）
    var indicatorSnapshotLatestDay: String?
    /// `indicatorSnapshotPreviousDay(of:)` 的按日缓存（视图 body 不查库；见该方法注释）
    var indicatorSnapshotPrevDayFor: String?
    var indicatorSnapshotPrevDayCache: String?
    var indicatorSnapshotCoveredCount = 0

    /// 快照新鲜度每刷新一次就 +1（**含后台重算完成后的那次**）。
    ///
    /// ⚠ 为什么不能只观察 `indicatorSnapshotCoveredCount`：重算前后覆盖只数通常不变
    ///   （5217 → 5217），页面的计数/结果就不会重载 —— 周期改完却像没生效。
    var indicatorSnapshotRevision = 0

    var indicatorSnapshotFetchedAt: String?
    /// 当日涨停池**按行业名分组**（`limit_up_pool.industry` ↔ `board_heat.board_name` 同源）。
    /// 用途：板块页的「涨停家数徽章 / 强度第四因子」（详情页强势股走成份接口，见 `boardMembersByCode`）。
    /// ⚠ 按名称匹配（不是 id），且**只对上一部分**：涨停池 `hybk` 实测被截断到 4 个汉字、
    ///   又是申万二级口径，板块名混了 Ⅰ/Ⅱ/Ⅲ 三级（`BoardHeatSource` 的粒度警告）。
    ///   对不上的只是拿不到涨停加分，不会算错别的。
    var boardLimitUpByIndustry: [String: [LimitUpRecord]] = [:]
    /// 板块四因子强度（`boardCode → Breakdown`）。
    /// ⚠ 由 `loadBoardHeat()` **算好一次**存这里，视图只读 ——
    ///   不要在 `BoardView.content` 里现算（body 会随任何 store 变化与搜索框每次击键重渲染，
    ///   而强度分数与 `query` 无关；见 2026-10-16 审查 B3）。
    var boardStrength: [String: BoardStrength.Breakdown] = [:]

    /// 板块成份涨幅榜缓存（板块详情「强势股」）：`boardCode → 成份按涨幅降序`。
    /// 由 `loadBoardMembers(for:)` **按需现抓**（选中哪个板块抓哪个）；源只给实时行情，
    /// 历史口径不抓（视图回退涨停池列表）。
    var boardMembersByCode: [String: [BoardMemberPoint]] = [:]
    /// 成份缓存对应的日期（`yyyy-MM-dd`）。⚠ 只在**切日**时清空（同日的例行刷新/手动
    /// 「更新」不清 —— 清了之后 `.task(id:)` 不会重触发，详情会一直空到下次点板块）。
    var boardMembersDate: String?
    /// 正在抓取成份的板块代码集合（视图据此显示"加载中…"）。
    /// ⚠ 不进 `busy`：那是**写命令互斥**（调度器反向互斥看它），本抓取是只读展示数据。
    var boardMembersLoadingCodes: Set<String> = []
    var ztSentimentToday: ZtSentimentResult?
    /// 最新可用涨停池概览（看板「涨停梯队」；不晚于 viewDate）
    var limitUpSummary: LimitUpSummary?
    /// 市场宽度快照（**按 viewDate 读库**的那一份；`loadBoardHeat()` 一次性取）
    var marketBreadthStored: MarketBreadthSnapshot?
    /// 当日盘中市场宽度（60s 一轮，只进内存 + 落库 `market_breadth`；见 `DashboardLiveMonitor`）
    var marketBreadthLive: MarketBreadthSnapshot?
    /// 上一交易日成交额（看板「昨成交」）：优先库内上一交易日 market_breadth，缺失走指数日 K 兜底。
    var marketBreadthPrevDate: String?
    var marketBreadthPrevAmount: Double?
    var marketBreadthPrevAttemptKey = ""
    /// 按需抓当日市场宽度（看板 / 涨跌分布页进入时补一次，不依赖 60s 轮询时段）
    var marketBreadthFetching = false
    var marketBreadthAttemptDay = ""
    /// 看板展示用市场宽度：与 viewDate 同一天的盘中快照优先，否则读库
    /// （⚠ 跨日不认旧快照：周末/隔天 live 还停在上一交易日 → 走 stored）
    var marketBreadth: MarketBreadthSnapshot? {
        if let live = marketBreadthLive, live.date == viewDate { return live }
        return marketBreadthStored
    }
    /// 两融余额（沪深两市日频，东财 T+1 披露；按日期降序，最新在前）。
    /// ⚠ 只展示、不进评分 / 不进大盘灯；在 `loadMarginTradingIfNeeded()` 里按需抓一次。
    var marginTradingRows: [MarginTradingRow] = []
    var marginTradingFetching = false
    /// 最近一次两融抓取尝试的日期（北京时间 yyyy-MM-dd）—— 同一天不重复打
    var marginTradingAttemptDay = ""
    /// 全市场涨跌分布（同花顺实时 11 档；只展示、不落库）。
    /// ⚠ 仅代表抓取当时最近交易日，历史日看板不展示（避免把今天分布贴到过去）。
    var breadthDistribution: BreadthDistribution?
    var breadthDistributionFetching = false
    var breadthDistributionAttemptDay = ""
    /// 两市成交额分时（看板右卡；只展示、不落库）
    var breadthTurnover: BreadthTurnoverBundle?
    var breadthTurnoverFetching = false
    var breadthTurnoverAttemptKey = ""
    /// 盘中昨涨停快照（只进内存；15:15 收盘任务落 `zt_sentiment`）
    var ztSentimentLive: ZtSentimentLiveSnapshot?
    var ztSentimentLiveError: String?
    var ztSentimentTrend: [ZtSentimentResult] = []

    var selftestReport: JSONValue?

    var busy: Set<String> = []

    /// 只读命令的 busy key（不写库，不参与「写操作互斥」判定）；其余 key 一律视为写命令
    /// ⚠ `selftest` 是纯网络探针（DataSelfTest.selftest 不落库）：误归类为写命令会让每小时
    ///   自检的约 2 分钟内到点调度任务拒启、超窗记 missed（2026-11-09 审查 #3）。
    private static let readOnlyBusyKeys: Set<String> = ["selftest"]

    /// 是否有**写命令**正在执行（供调度器做反向互斥）。
    /// 调度器与手动入口必须互见，否则同一动作被并发跑两条（同一 (date, slot) 落两条轮次记录）。
    var hasBusyWriteCommand: Bool { busy.contains { !Self.readOnlyBusyKeys.contains($0) } }

    /// 调度任务执行中则拒绝手动写操作（返回 true = 已拒绝并给出提示）
    func blockedByScheduler(_ action: String) -> Bool {
        guard let running = Scheduler.shared.runningTaskId else { return false }
        let msg = "调度任务（\(running)）正在执行，请等它结束后再\(action)"
        lastError = msg
        lastErrorKey = "scheduler"
        ToastCenter.shared.show(msg, style: .warning)
        return true
    }

    /// 最近一次失败的写操作 key —— 仅当**同一个**操作再次成功时才清除 lastError
    /// （无条件清会把"先失败、后随便成功一次"的失败提示抹掉，失败无感知）。
    var lastErrorKey: String?
    var lastError: String?
    /// 页顶横幅**唯一显示判据**：非空 + 白名单（`ToastPolicy.allowsBanner`，只有库级故障）。
    /// ⚠ `PageActionBar` 与 `SettingsView` 两处渲染**只许读这一个属性** —— 判据写两份必然漂。
    var bannerError: String? {
        // 建库/迁移失败：直接以 DBBootstrap.lastError 为准 —— 优先级最高，不被后续一次性错误覆盖；
        // 写路径自愈成功后 lastError 归 nil，横幅自动消失（`refresh()` 里同步清掉旧文案）。
        if let bootErr = DBBootstrap.lastError, !bootErr.isEmpty {
            return "数据库初始化失败：\(bootErr)"
        }
        guard let err = lastError, !err.isEmpty,
              ToastPolicy.allowsBanner(key: lastErrorKey) else { return nil }
        // dbBootstrap 是旧口径的落库文案；以 DBBootstrap.lastError 为准，避免残留
        if lastErrorKey == "dbBootstrap" { return nil }
        return err
    }
    /// 库完整性自检是否已跑过（只跑一次）
    var dbIntegrityChecked = false
    /// 最近一次数据刷新完成时间（页面“更新 HH:mm:ss”标识）
    var lastRefreshAt: Date?

    /// ⚠ `@ObservationIgnored`：`SQLiteReader.shared` 是**连接对象**（`@MainActor`），
    ///   Store 内部大量 `reader.query(...)` 调用，但**没有任何 View / body 读它**
    ///   ⇒ 标上可避免每次访问登记依赖。⚠ 代价：改动后**必须逐页验证** UI 仍会更新
    ///   （建议配合 `_printChanges()`）。
    @ObservationIgnored
    let reader = SQLiteReader.shared

    // MARK: - 盘中实时灯（今日未扫描时看板 hero 用）
    // 引擎正式灯以尾盘扫描为准；盘中实时上涨/下跌也应实时反映，故按
    // "今日实时涨跌 + 最近交易日日K" 实时判定灯级，供未扫描时段展示。

    /// 盘中实时灯级（`.green` / `.yellow` / `.red`；nil = 尚无实时数据）
    private(set) var realtimeLightLevel: MarketLightLevel?
    /// 实时连续下跌天数（含今日，从今往前连续为负的天数）
    private(set) var realtimeLightDecline = 0
    /// ⚠ `@ObservationIgnored`：这是**纯内部的 60 秒去重时间戳**，只被 `stale` 判定与赋值读写，
    ///   **没有任何 View / body 读它** ⇒ 标上避免每次刷新都登记 / 失效依赖。
    ///   ⚠ **不要**给上一行的 `realtimeLightDecline` 加 —— 它是公开的展示字段。
    @ObservationIgnored
    private var realtimeLightFetchedAt: Date?

    /// 计算/刷新盘中实时灯：结合今日实时涨跌与最近交易日日K判定连续下跌。
    /// 规则镜像引擎 predict/classify_market_light：
    /// 连续跌≥2日→红灯；今日跌或平盘（sh_change_pct ≤ 0）→黄灯；今日涨→绿灯。
    /// 平盘归黄灯而非绿灯：引擎侧 sh_ok = (change_pct > threshold)，threshold 默认 0，
    /// 平盘 0 > 0 = False → sh_ok=False → 黄灯，App 实时灯须对齐此口径。
    /// 实时灯是否正在拉取中（**在飞去重**标志）。
    ///
    /// ⚠ 需要去重：`realtimeLightFetchedAt` 在任务**开始前**已写入，同一秒内多次进入
    ///   （看板 .task + 手动刷新 + 指数拉取完成回调同时触发）若不去重会并发发多个重复请求。
    ///   ⚠ 不改 async 的取舍：调用方 `refresh()` 是**同步**入口（全 App 几十处），改成 async
    ///     要一路传播；而 Store 是进程级单例，"随视图取消"本身无意义，真正的风险（重复请求）
    ///     由本标志 + 60s stale 守卫闭合。
    /// ⚠ `@ObservationIgnored`：纯内部"飞去重"标记，**没有任何 View / body 读它**
    ///   ⇒ 避免每次状态翻转都登记 / 失效依赖（与 `selftestTimer` 同理由）。
    @ObservationIgnored
    private var realtimeLightFetching = false

    func computeRealtimeLight(force: Bool = false) {
        // ⚠ 预览模式抑制网络拉取（#Preview 只渲染已落库数据）
        guard !previewMode else { return }
        guard !isHistorical else { realtimeLightLevel = nil; return }
        guard let todayPct = liveIndex?["change_pct"].double else { return }
        let stale = realtimeLightFetchedAt.map { Date().timeIntervalSince($0) > 60 } ?? true
        guard force || stale else { return }
        guard !realtimeLightFetching else { return }
        realtimeLightFetching = true
        realtimeLightFetchedAt = Date()
        Task { [weak self] in
            defer { self?.realtimeLightFetching = false }
            guard let diffs = await LiveQuotes.fetchRecentDiffs() else { return }
            let seq = [todayPct] + diffs
            var streak = 0
            for d in seq {
                if d < 0 { streak += 1 }
                else { break }
            }
            let level: MarketLightLevel
            if streak >= 2 { level = .red }
            else if todayPct <= 0 { level = .yellow }
            else { level = .green }
            await MainActor.run {
                guard let self else { return }
                self.realtimeLightLevel = level
                self.realtimeLightDecline = streak
            }
        }
    }

    /// 实时 3 日趋势（腾讯日K回填）：按交易日缓存——同一天内反复进看板不重拉
    private(set) var live3dTrend: String?
    /// ⚠ `@ObservationIgnored`：纯内部缓存日期，**没有任何 View / body 读它** ⇒ 避免登记依赖。
    @ObservationIgnored
    private var live3dTrendDate: String?
    /// 3 日趋势是否正在拉取中（在飞去重；取舍同 `realtimeLightFetching`）
    /// ⚠ `@ObservationIgnored`：纯内部"飞去重"标记，**没有任何 View / body 读它** ⇒ 避免每次状态翻转登记 / 失效依赖。
    @ObservationIgnored
    private var live3dTrendFetching = false

    /// 拉取（或复用当日缓存）3 日趋势；看板 .task 调用
    func loadLive3dTrendIfNeeded(force: Bool = false) {
        // ⚠ 预览模式抑制网络拉取（#Preview 只渲染已落库数据）
        guard !previewMode else { return }
        let key = today
        if !force, live3dTrendDate == key, live3dTrend != nil { return }
        // ⚠ 在飞去重：两处进入（手动刷新按钮 + .task）同时触发时，缓存键在任务完成前仍是旧的，
        //   不去重会并发重复请求。
        guard !live3dTrendFetching else { return }
        live3dTrendFetching = true
        Task { [weak self] in
            defer { self?.live3dTrendFetching = false }
            if let t = await LiveQuotes.fetch3DayTrend() {
                await MainActor.run {
                    self?.live3dTrend = t
                    self?.live3dTrendDate = key
                }
            }
        }
    }

    /// 兼容入口：引擎任务完成 / 手动刷新今天
    func refreshToday() { refresh() }

    /// 个股搜索数据源（securities 表缓存，本地读取）
    private(set) var stockList: [JSONValue] = []

    func loadStockList() {
        guard stockList.isEmpty else { return }
        stockList = reader.stockList()
        if stockList.isEmpty {
            // 表为空（升级后首次取数前 / 全新安装未取数）→ 回落**随包基线**（纯本地、不触网）。
            // 不兜底的话 `addWatch` 会因 code→name 解析不到而直接拒绝加自选。
            stockList = DataSources.baselineStockList().map {
                JSONValue(["code": $0["code"] ?? "", "name": $0["name"] ?? ""])
            }
        }
    }

    // MARK: 基金列表（F15：自选页搜索按名称匹配场内基金）

    /// 场内基金 [{code,name,market,kind}]（懒加载；与扫描池 securities 完全隔离）
    private(set) var fundList: [JSONValue] = []
    /// 是否正在抓取基金列表（UI 显示"正在加载基金列表…"）
    private(set) var fundListLoading = false
    /// ⚠ `@ObservationIgnored`：纯内部"已加载"标记，**没有任何 View / body 读它** ⇒ 避免状态翻转登记依赖。
    @ObservationIgnored
    private var fundListLoaded = false

    /// 懒加载基金列表：先读缓存（毫秒级），缓存为空/过期时**后台**抓主源（约 10s，不阻塞 UI）。
    /// 搜索框获得焦点时调用；重复调用无副作用。
    func loadFundList() {
        guard !fundListLoaded, !fundListLoading else { return }
        let (cacheDate, cached) = FundCache.shared.load()
        fundList = cached.map { JSONValue($0) }
        fundListLoaded = true
        // 缓存新鲜 → 直接用（免网络）；否则后台抓一次（约 10s，不阻塞 UI）
        guard cached.isEmpty || !DataSources.isFundCacheFresh(cacheDate) else { return }

        fundListLoading = true
        Task.detached(priority: .utility) { [weak self] in
            let list = DataSources.fetchFundList()          // 同步阻塞，跑在后台
            await MainActor.run {
                guard let self else { return }
                self.fundList = list.map { JSONValue($0) }
                self.fundListLoading = false
                if list.isEmpty {
                    self.lastError = "基金列表获取失败（可稍后在搜索框重试）"
                    self.lastErrorKey = "fundList"
                    // 横幅已门控到库级故障 → 这里不补 toast 就静默了（非关键列表，中性提醒档）
                    ToastCenter.shared.show("基金列表获取失败（可稍后在搜索框重试）", style: .warning)
                }
            }
        }
    }

    /// 手动刷新基金列表（搜索框内的刷新按钮；绕过 7 天 TTL 强制抓一次）
    func refreshFundList() {
        guard !fundListLoading else { return }
        fundListLoading = true
        Task.detached(priority: .utility) { [weak self] in
            let list = DataSources.fetchFundList(refresh: true)
            await MainActor.run {
                guard let self else { return }
                self.fundList = list.map { JSONValue($0) }
                self.fundListLoaded = true
                self.fundListLoading = false
                // ⚠ 失败与成功**必须分档**：走默认 `.success` 会让"获取失败"是**绿色**的（看着像成功）。
                if list.isEmpty {
                    ToastCenter.shared.show("基金列表获取失败", style: .error)
                } else {
                    ToastCenter.shared.show("基金列表已更新（\(list.count) 只）")
                }
            }
        }
    }

    // MARK: 港股列表（自选页搜索按名称匹配港股）

    /// 港股 [{code,name}]（懒加载；只服务自选搜索，不进扫描池也不进基金池）
    private(set) var hkList: [JSONValue] = []
    /// 是否正在抓取港股列表（UI 显示"正在加载港股列表…"）
    private(set) var hkListLoading = false
    /// ⚠ `@ObservationIgnored`：纯内部"已加载"标记，**没有任何 View / body 读它** ⇒ 避免状态翻转登记依赖。
    @ObservationIgnored
    private var hkListLoaded = false

    /// 懒加载港股列表：先读缓存（毫秒级），缓存为空/过期时**后台**抓主源
    /// （~2600 只约 44 页、约 10s，不阻塞 UI）。重复调用无副作用。
    func loadHkList() {
        guard !hkListLoaded, !hkListLoading else { return }
        let (cacheDate, cached) = HkCache.shared.load()
        hkList = cached.map { JSONValue($0) }
        hkListLoaded = true
        guard cached.isEmpty || !DataSources.isHkCacheFresh(cacheDate) else { return }

        hkListLoading = true
        Task.detached(priority: .utility) { [weak self] in
            let list = DataSources.fetchHkList()            // 同步阻塞，跑在后台
            await MainActor.run {
                guard let self else { return }
                self.hkList = list.map { JSONValue($0) }
                self.hkListLoading = false
                if list.isEmpty {
                    self.lastError = "港股列表获取失败（可稍后在搜索框重试）"
                    self.lastErrorKey = "hkList"
                    ToastCenter.shared.show("港股列表获取失败（可稍后在搜索框重试）", style: .warning)
                }
            }
        }
    }

    /// 手动刷新港股列表（搜索框内的重试入口；绕过 7 天 TTL 强制抓一次）
    func refreshHkList() {
        guard !hkListLoading else { return }
        hkListLoading = true
        Task.detached(priority: .utility) { [weak self] in
            let list = DataSources.fetchHkList(refresh: true)
            await MainActor.run {
                guard let self else { return }
                self.hkList = list.map { JSONValue($0) }
                self.hkListLoaded = true
                self.hkListLoading = false
                // ⚠ 同上（基金列表那处的注释）：失败不许走默认的成功样式
                if list.isEmpty {
                    ToastCenter.shared.show("港股列表获取失败", style: .error)
                } else {
                    ToastCenter.shared.show("港股列表已更新（\(list.count) 只）")
                }
            }
        }
    }

    // MARK: - 跨文件 extension 共享的存储属性
    //
    // ⚠ Swift 的存储属性**不能声明在 extension 里**，而它们的读写方拆在
    // StoreWatch / StoreRefresh / StoreTune / StoreRounds 等文件，故集中到这里；
    // 同时从 `private(set)` / `private` 放宽到 module-internal ——
    // 跨文件的 extension 访问不到另一个文件里的 private 成员。
    var stockDetail: StockDetailTarget?
    /// 自选分组（库行实体）
    var watchGroups: [WatchGroupRow] = []
    /// 自选列表（含分组与手动持仓信息；库行实体）
    var watchItems: [WatchItemRow] = []
    /// **分组归属**（`code → 该股所属的全部分组 id`）。
    ///
    /// ⚠ 为什么不能只看 `WatchItemRow.groupId`：那一列是**主分组**
    ///   （`watchlist.group_id`，同步为归属里**最小**的那个）。
    ///   **列表按分组过滤**必须用本字段，否则"复制到分组"出来的票在目标分组里看不见。
    /// ⚠ 消费方**只有自选列表的过滤**；持仓视图 / 判定 / 提醒仍按 `watchItems`（一只一次）。
    var watchMemberships: [String: Set<Int>] = [:]
    /// 自选扩展状态（置顶 / 备注），code → WatchExtra。与 `watchItems` 一起加载，视图只读。
    var watchExtras: [String: WatchStore.WatchExtra] = [:]
    /// 自选实时行情（code → quote）。
    ///
    /// ⚠ **由 `AlertMonitor` 轮询并写入，视图只读**。"显示"与"告警"共用**同一批**行情，
    /// 不会出现两路各拉一次拿到同一时刻两个价的情况（轮询也不能挂视图 `.task` —— 切页即取消）。
    var liveQuotes: [String: StockQuote] = [:]
    /// 自选/持仓行情最近一次成功写入时刻（看板持仓卡显示"实时 HH:mm:ss"用）
    var liveQuotesUpdatedAt: Date?
    /// 配了提醒的代码 → 规则（铃铛图标"已设置 / 未设置"的判据）。
    ///
    /// ⚠ 这里**只放规则，不放触发状态**（`last_fired_*`）—— 触发状态每次评估都在变，
    /// 写进 `@Observable` 会让整页 body 每 5 秒重算一次（设置页卡顿的同一类成因）。
    var alertRulesByCode: [String: [AlertRule]] = [:]
    /// 配了提醒的代码 → 提醒时间窗。
    ///
    /// ⚠ 与 `alertRulesByCode` **同一个理由**必须上到 Store：设置页的「提醒一览」要逐行显示
    ///   时间窗，而在 `body` 里逐行调 `AlertStore.window(code:)` 就是**主线程同步 I/O**（每行一次 SQLite 查询）。
    var alertWindowsByCode: [String: AlertWindow] = [:]
    /// 实时指数是否拉取中（看板 hero 占位用：首次无数据时显示骨架而非"—"）
    var liveIndexFetching = false
    /// 自检报告最近一次成功时间
    var lastSelftestAt: Date?
    /// 1 小时定时自检（设置页常驻数据源健康）。
    /// ⚠ `@ObservationIgnored`：AppKit 句柄不参与 UI 渲染 ——
    ///   UI 依赖的是派生属性 `lastSelftestAt/selftestReport`，此属性被观察纯属浪费。
    @ObservationIgnored var selftestTimer: Timer?

    // MARK: - 历史回放（动作在 StoreReplay.swift）

    /// 日K缓存概况（codes / bars / 首尾日）
    var replayCache: HistoryBarStore.Stats?
    /// 正在读取缓存概况的任务数（>0 = 读取中）。
    ///
    /// ⚠ 用**计数**而不是 `Bool`：快速连点「刷新」会有多个读取在飞，
    /// 用 Bool 会被先完成的那个提前清掉 → 界面在还有读取没回来时就显示"缓存为空"。
    var replayCacheLoadsInFlight = 0
    /// 已记录"请求过哪个窗口"的代码数（含指数符号）
    var replayCoveredCodes = 0
    /// 指数缓存里的交易日数
    var replayIndexDayCount = 0
    /// 下载进度：已完成 / 总数（`total == 0` = 没在下载）
    var replayDownloadDone = 0
    var replayDownloadTotal = 0
    /// 结果摘要（一行）
    var replaySummary: String?
    /// 下载的取消标志。
    ///
    /// ⚠ 必须是**跨线程可读**的独立对象：它由后台线程轮询、由主 actor 写，
    /// 而 `@Observable` 的属性只能在主 actor 上安全访问（直接读会数据竞争）。
    /// ⚠ `@ObservationIgnored`：UI 从不直接读它（UI 依赖的是 `replayDownloadDone/Total` 等转发值）——
    ///   每次赋值都触发 observation 通知，下载全市场约 5000 只时构成数千次无效 diff。
    @ObservationIgnored var replayCancel = ReplayCancelFlag()
    /// 下载进度中转（后台线程 → 主 actor）。理由同上。
    @ObservationIgnored var replayProgressRelay = ReplayProgressRelay()

    /// 窗口的 `UndoManager`（由 `AppShellView` 在 `.task` 里注入）——「移出自选 / 清仓」的撤销入口。
    ///
    /// ## 为什么放 Store 而不是在各视图里注册
    /// 移出自选有 **3 个入口**（自选行右键 / 悬停按钮 / 个股详情页的"去掉自选"），
    /// 写操作全部经 Store ⇒ 撤销注册也在**同一层**，否则"每个视图各写一份"必然漏一处（两套入口两套标准）。
    /// ⚠ `weak`：`UndoManager` 归窗口所有，而 Store 是与 App 同命的单例 ——
    ///   强引用会把窗口的生命周期绑到单例上（窗口关了还被句柄持有）。
    /// ⚠ 标 `@ObservationIgnored`：它不是 UI 状态，标了才不会让每次注入触发一次全量重绘。
    @ObservationIgnored weak var undoManager: UndoManager?

    // MARK: - 指数成份（动作在 StoreProfile.swift）

    /// 各指数的成份数（`index_code → 只数`）
    var indexMemberCounts: [String: Int] = [:]
    /// 各指数最近一次刷新时间
    var indexMembersFetchedAt: [String: String] = [:]
    /// 正在刷新
    var indexMembersRefreshing = false

    // MARK: - 基本面（动作在 StoreProfile.swift）

    /// 基本面表覆盖的只数（0 = 还没抓过 → 详情页卡片不显示）
    var fundamentalStockCount = 0
    /// 其中**至少一项有值**的只数（⚠ 与总数分开 —— 退市/停牌票会全 `-`）
    var fundamentalWithData = 0
    var fundamentalRefreshing = false
    /// 最近一次**成功**刷新的时间（`yyyy-MM-dd HH:mm:ss`）—— 卡上只显示它，不显示结果摘要
    /// （摘要只由 toast 说一处；卡上留时间当参考）
    var fundamentalLastFetched: String?

}
