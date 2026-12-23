import Foundation

/// 市场宽度快照：**沪深两市**某一交易日的截面（涨跌家数 / 成交额 / 涨停·炸板·跌停家数）。
///
/// 口径（2026-12 实测确认，写进界面副标题）：
/// · 涨跌家数来自东财指数快照的 `f104/f105/f106`（上证指数 = 沪市全市场、深证成指 = 深市全市场）；
/// · 成交额来自同一回包的 `f6`（上证指数 6442 亿 + 深证成指 7898 亿 ≈ 两市 1.44 万亿，与盘面一致）；
/// · 涨停 / 炸板 / 跌停家数是东财 `push2ex` 三个池子的 `tc`（总条数）。
///
/// ⚠ 只做**展示**：不参与评分、不进大盘灯、不参与任何筛选。
public struct MarketBreadthSnapshot: Equatable, Sendable {

    /// 交易日 `yyyy-MM-dd`（由请求日期盖章 —— 与涨停池同一纪律：响应的 qdate 是服务器当天）
    public let date: String
    /// 上证指数涨跌幅（%）
    public let shChangePct: Double
    /// 深证成指涨跌幅（%）
    public let szChangePct: Double
    /// 沪市成交额（元）
    public let shAmount: Double
    /// 深市成交额（元）
    public let szAmount: Double
    /// 上涨家数（沪 + 深）
    public let upCount: Int
    /// 下跌家数（沪 + 深）
    public let downCount: Int
    /// 平盘家数（沪 + 深）
    public let flatCount: Int
    /// 涨停家数（`getTopicZTPool` 的 `tc`）。`nil` = 池计数这一轮没取到
    public let limitUpCount: Int?
    /// 炸板家数（`getTopicZBPool` 的 `tc`）
    public let brokenCount: Int?
    /// 跌停家数（`getTopicDTPool` 的 `tc`）
    public let limitDownCount: Int?
    /// 抓取时刻（`yyyy-MM-ddTHH:mm:ss`，北京时间）
    public let fetchedAt: String

    public init(date: String, shChangePct: Double, szChangePct: Double,
                shAmount: Double, szAmount: Double,
                upCount: Int, downCount: Int, flatCount: Int,
                limitUpCount: Int?, brokenCount: Int?, limitDownCount: Int?,
                fetchedAt: String) {
        self.date = date
        self.shChangePct = shChangePct
        self.szChangePct = szChangePct
        self.shAmount = shAmount
        self.szAmount = szAmount
        self.upCount = upCount
        self.downCount = downCount
        self.flatCount = flatCount
        self.limitUpCount = limitUpCount
        self.brokenCount = brokenCount
        self.limitDownCount = limitDownCount
        self.fetchedAt = fetchedAt
    }

    /// 两市成交额（元）
    public var totalAmount: Double { shAmount + szAmount }

    /// 有涨跌家数的股票总数
    public var totalStocks: Int { upCount + downCount + flatCount }

    /// 上涨占比 0...1（无家数 → 0）
    public var upRatio: Double {
        totalStocks > 0 ? Double(upCount) / Double(totalStocks) : 0
    }

    /// 封板率 = 涨停 /（涨停 + 炸板）；分母缺失或为 0 → `nil`
    public var sealRate: Double? {
        guard let up = limitUpCount, let broken = brokenCount else { return nil }
        let total = up + broken
        return total > 0 ? Double(up) / Double(total) : nil
    }

    /// 是否有涨跌家数（全为 0 说明源返回异常，判无效）
    public var hasCounts: Bool { totalStocks > 0 }
}

/// 东财指数快照解析出来的原始三元组（仅测试与合并用）。
struct MarketBreadthQuotePair: Equatable {
    let shChangePct: Double
    let szChangePct: Double
    let shAmount: Double
    let szAmount: Double
    let shUp: Int
    let shDown: Int
    let shFlat: Int
    let szUp: Int
    let szDown: Int
    let szFlat: Int
}

/// 东财市场宽度取数：**指数快照（涨跌家数/成交额）+ 三个池子的家数**。
///
/// ## 为什么拼这两条链路
/// · 涨跌家数 + 成交额：`push2` 的 `ulist.np/get` 一次请求拿两个指数（上证 + 深证成指）
///   就覆盖沪深两市 —— 不用翻 50 页全市场列表；
/// · 涨停 / 炸板 / 跌停家数：`push2ex` 三个池子的 `tc`（每池 1 个轻量请求，pagesize=1）。
/// 两条链路任一条失败都**不静默造数**：指数快照失败 → 整次 `nil`；
/// 池计数失败 → 三个家数记 `nil`（界面显示「—」而不是 0）。
public enum MarketBreadthSource {

    static let host = DataSourceEndpoints.eastmoneyPush2Delay2
    static let poolHost = DataSourceEndpoints.eastmoneyPush2Ex
    static let referer = DataSourceEndpoints.eastmoneyReferer
    static let ut = DataSourceEndpoints.eastmoneyUT

    /// 上证指数 + 深证成指（`f104/105/106` 分别是该市场的 上涨/下跌/平盘家数，`f6` 成交额）
    static let quotesURL = host + "/api/qt/ulist.np/get?fltt=2&invt=2"
        + "&secids=1.000001,0.399001"
        + "&fields=f2,f3,f4,f6,f12,f14,f104,f105,f106"

    /// 合法日期（`yyyy-MM-dd`）。复用涨停池的判定，避免两套写法。
    static func isDate(_ s: String) -> Bool { LimitUpPoolSource.isDate(s) }

    /// 抓某一天的市场宽度快照（盘中可反复抓：当日截面 + 池计数）。
    ///
    /// - Returns: `nil` = 指数快照没拿到 / 解析不出（**不返回空壳快照**）。
    public static func fetch(date: String) -> MarketBreadthSnapshot? {
        DataSourceRegistry.timed(.marketBreadth) { fetchImpl(date: date) }
    }

    static func fetchImpl(date: String) -> MarketBreadthSnapshot? {
        guard isDate(date) else {
            DataSources.logDataSource("breadth", "bad_date", "非法交易日：\(date)")
            return nil
        }
        guard let text = DataSources.httpGet(quotesURL, referer: referer) else {
            DataSources.logDataSource("breadth", "http_failed", "\(date) 指数快照取数失败")
            return nil
        }
        DataSources.throttleAfterNetwork()
        guard let q = parseQuotes(text) else {
            DataSources.logDataSource("breadth", "parse_failed", "\(date) 指数快照解析失败")
            return nil
        }
        let counts = fetchPoolCounts(date: date)
        return MarketBreadthSnapshot(
            date: date,
            shChangePct: q.shChangePct, szChangePct: q.szChangePct,
            shAmount: q.shAmount, szAmount: q.szAmount,
            upCount: q.shUp + q.szUp, downCount: q.shDown + q.szDown,
            flatCount: q.shFlat + q.szFlat,
            limitUpCount: counts?.limitUp,
            brokenCount: counts?.broken,
            limitDownCount: counts?.limitDown,
            fetchedAt: ChinaTime.stamp())
    }

    // MARK: - 指数快照解析（纯函数）

    /// 解析 `ulist.np/get` 回包 → 上证 + 深证成指两行。
    ///
    /// **全有或全无**：任一指数缺失 / 字段不是数字 → `nil`（半截数据比没有更危险）。
    static func parseQuotes(_ text: String) -> MarketBreadthQuotePair? {
        guard let data = text.data(using: .utf8),
              let any = try? JSONSerialization.jsonObject(with: data),
              let obj = any as? [String: Any],
              let d = obj["data"] as? [String: Any] else { return nil }
        // `diff` 形态：`np=1` 时是数组，不带 np 时是字典（键为序号）—— 两种都认（同 BoardHeatSource）
        let raw: [[String: Any]]
        if let arr = d["diff"] as? [[String: Any]] {
            raw = arr
        } else if let dict = d["diff"] as? [String: [String: Any]] {
            raw = dict.keys.sorted { (Int($0) ?? 0) < (Int($1) ?? 0) }.compactMap { dict[$0] }
        } else {
            return nil
        }
        func row(_ code: String) -> [String: Any]? {
            raw.first { ($0["f12"] as? String) == code }
        }
        guard let sh = row("000001"), let sz = row("399001") else { return nil }
        // ⚠ 家数必须显式存在且为数字：缺字段（如 "-" 哨兵）直接判失败，不折成 0
        guard let shUp = intNum(sh["f104"]), let shDown = intNum(sh["f105"]),
              let shFlat = intNum(sh["f106"]),
              let szUp = intNum(sz["f104"]), let szDown = intNum(sz["f105"]),
              let szFlat = intNum(sz["f106"]),
              let shPct = num(sh["f3"]), let szPct = num(sz["f3"]),
              let shAmt = num(sh["f6"]), let szAmt = num(sz["f6"]) else { return nil }
        let pair = MarketBreadthQuotePair(
            shChangePct: shPct, szChangePct: szPct,
            shAmount: shAmt, szAmount: szAmt,
            shUp: shUp, shDown: shDown, shFlat: shFlat,
            szUp: szUp, szDown: szDown, szFlat: szFlat)
        // ⚠ 下界：沪深两市合计家数不可能少于 1000 只（A股 5000+ 家）→ 明显异常判失败
        guard pair.shUp + pair.shDown + pair.shFlat + pair.szUp + pair.szDown + pair.szFlat > 1000
        else { return nil }
        return pair
    }

    // MARK: - 池计数（东财 push2ex 的 tc）

    struct PoolCounts: Equatable {
        let limitUp: Int?
        let broken: Int?
        let limitDown: Int?
    }

    enum PoolKind {
        case limitUp, broken, limitDown

        var path: String {
            switch self {
            case .limitUp: return "/getTopicZTPool"
            case .broken: return "/getTopicZBPool"
            case .limitDown: return "/getTopicDTPool"
            }
        }
        var sort: String {
            switch self {
            case .limitUp: return "fbt%3Aasc"
            case .broken: return "zbc%3Adesc"
            case .limitDown: return "fund%3Aasc"
            }
        }
    }

    /// 轻量计数 URL：只要 `tc`，`pagesize=1` 把回包压到最小。
    static func poolCountURL(_ kind: PoolKind, date: String) -> String {
        let d = date.replacingOccurrences(of: "-", with: "")
        return poolHost + kind.path + "?ut=\(ut)&dpt=wz.ztzt"
            + "&Pageindex=0&pagesize=1&sort=\(kind.sort)&date=\(d)"
    }

    /// 拉三个池子的家数。任一池失败 → 该字段 `nil`（不折 0）。
    /// 全部失败 → `nil`。
    static func fetchPoolCounts(date: String) -> PoolCounts? {
        func one(_ kind: PoolKind) -> Int? {
            guard let text = DataSources.httpGet(poolCountURL(kind, date: date), referer: referer)
            else { return nil }
            DataSources.throttleAfterNetwork()
            return parsePoolCount(text)
        }
        let up = one(.limitUp)
        let broken = one(.broken)
        let down = one(.limitDown)
        guard up != nil || broken != nil || down != nil else { return nil }
        return PoolCounts(limitUp: up, broken: broken, limitDown: down)
    }

    /// 纯解析：池回包的 `data.tc`（总条数）。`data` 为 null / 形状不对 → `nil`。
    static func parsePoolCount(_ text: String) -> Int? {
        guard let data = text.data(using: .utf8),
              let any = try? JSONSerialization.jsonObject(with: data),
              let obj = any as? [String: Any],
              let d = obj["data"] as? [String: Any],
              let tc = d["tc"] as? NSNumber else { return nil }
        let n = tc.intValue
        return n >= 0 ? n : nil
    }

    // MARK: - 数字收敛

    static func num(_ v: Any?) -> Double? {
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String, let d = Double(s) { return d }
        return nil
    }

    static func intNum(_ v: Any?) -> Int? {
        if let n = v as? NSNumber { return n.intValue }
        if let s = v as? String, let i = Int(s) { return i }
        return nil
    }
}