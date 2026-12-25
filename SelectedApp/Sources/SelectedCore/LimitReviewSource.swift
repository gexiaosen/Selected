import Foundation

// MARK: - 炸板池 / 跌停池

/// 炸板池的一条记录（曾涨停、收盘未封住）。
///
/// 源：东财 `push2ex` 的 `getTopicZBPool`（与涨停池 `getTopicZTPool` 同一族、同一 token）。
public struct BrokenBoardRecord: Equatable, Sendable, Identifiable {
    public var id: String { code }
    /// 交易日 `yyyy-MM-dd`（由请求日期盖章，与涨停池同一纪律）
    public let date: String
    public let code: String
    public let name: String
    /// 现价（源字段 `p` 是 ×1000 的整数）
    public let price: Double
    /// 涨跌幅（%）
    public let changePct: Double
    /// 成交额（元）
    public let amount: Double
    /// 换手率（%）
    public let turnoverRate: Double
    /// 流通市值（元）
    public let floatCap: Double
    /// 总市值（元）
    public let totalCap: Double
    /// 首次封板时间 `HH:MM:SS`
    public let firstSeal: String
    /// 炸板次数（源字段 `zbc`）
    public let brokenCount: Int
    /// 涨停统计的 N 天 / M 板（源字段 `zttj.days` / `zttj.ct`）
    public let statDays: Int
    public let statBoards: Int
    /// 所属行业（源字段 `hybk`）
    public let industry: String

    /// 展示用「N 天 M 板」；源没给（0/0）→ `"—"`
    public var statText: String {
        guard statDays > 0, statBoards > 0 else { return "—" }
        return statDays > statBoards ? "\(statDays) 天 \(statBoards) 板" : "\(statBoards) 连板"
    }
}

/// 跌停池的一条记录。
///
/// 源：东财 `push2ex` 的 `getTopicDTPool`。字段口径（东财池字段名）：
/// `fund` 封单资金 · `fba` 板上成交额 · `lbt` 最后封板时间 · `days` 连续跌停 · `oc` 开板次数。
public struct LimitDownRecord: Equatable, Sendable, Identifiable {
    public var id: String { code }
    /// 交易日 `yyyy-MM-dd`（由请求日期盖章）
    public let date: String
    public let code: String
    public let name: String
    /// 现价（源字段 `p` 是 ×1000 的整数）
    public let price: Double
    /// 涨跌幅（%）
    public let changePct: Double
    /// 成交额（元）
    public let amount: Double
    /// 换手率（%）
    public let turnoverRate: Double
    /// 流通市值（元）
    public let floatCap: Double
    /// 总市值（元）
    public let totalCap: Double
    /// 动态市盈率（源字段 `pe`）
    public let pe: Double
    /// 封单资金（源字段 `fund`）
    public let sealFund: Double
    /// 板上成交额（源字段 `fba`）
    public let boardAmount: Double
    /// 最后封板时间 `HH:MM:SS`
    public let lastSeal: String
    /// 连续跌停天数（源字段 `days`）
    public let days: Int
    /// 开板次数（源字段 `oc`）
    public let openCount: Int
    /// 所属行业（源字段 `hybk`）
    public let industry: String

    /// 展示用「N 连跌停」/「首跌停」
    public var streakText: String {
        days <= 1 ? "首跌停" : "\(days) 连跌停"
    }
}

/// 涨停 / 炸板 / 跌停三池的合并读取（涨停复盘弹窗的数据层）。
///
/// ## 为什么与 `LimitUpPoolSource` 分文件
/// · 涨停池（`LimitUpPoolSource`）是**收盘后落库**的（`LimitUpPoolJob` 15:15 写 `limit_up_pool`），
///   有"只覆盖最近约 10 余个交易日"的硬约束与库里历史；
/// · 炸板 / 跌停池是**复盘时按需现抓**（源同样只覆盖最近约 10 余个交易日），不落库
///   —— 它们与涨停池共用同一份 `push2ex` 接口族，失败策略一致（宁可 nil 也不给半截）。
///
/// ## ⚠ 失败与完整性（与 `LimitUpPoolSource` 同一条纪律）
/// · `tc == 0` 不能当"这天没有炸板/跌停股"（交易日几乎总有）→ 视为没拿到（`nil`）；
/// · 翻页拿到的不够 `tc` → 整轮作废（半截名单会被误读成"就这几只"）。
public enum LimitReviewSource {

    static let host = DataSourceEndpoints.eastmoneyPush2Ex
    static let referer = DataSourceEndpoints.eastmoneyReferer
    static let ut = DataSourceEndpoints.eastmoneyUT
    static let dpt = "wz.ztzt"
    static let pageSize = 200
    static let maxPages = 5

    /// 炸板池 URL（`sort=zbc:desc` 炸板次数倒序）
    public static func brokenURL(date: String, page: Int) -> String {
        let d = date.replacingOccurrences(of: "-", with: "")
        return host + "/getTopicZBPool?ut=\(ut)&dpt=\(dpt)"
            + "&Pageindex=\(page)&pagesize=\(pageSize)&sort=zbc%3Adesc&date=\(d)"
    }

    /// 跌停池 URL（`sort=fund:asc` 封单资金升序 = 封单最大的靠前，东财默认序）
    public static func limitDownURL(date: String, page: Int) -> String {
        let d = date.replacingOccurrences(of: "-", with: "")
        return host + "/getTopicDTPool?ut=\(ut)&dpt=\(dpt)"
            + "&Pageindex=\(page)&pagesize=\(pageSize)&sort=fund%3Aasc&date=\(d)"
    }

    /// 封板率 = 涨停 /（涨停 + 炸板）；分母为 0 → `nil`
    public static func sealRate(limitUp: Int, broken: Int) -> Double? {
        let total = limitUp + broken
        return total > 0 ? Double(limitUp) / Double(total) : nil
    }

    // MARK: - 抓取

    /// 抓某一天的炸板池（翻页取全）。`nil` = 没拿到（源故障 / 超出窗口 / 非交易日）。
    public static func fetchBrokenDay(_ date: String) -> [BrokenBoardRecord]? {
        DataSourceRegistry.timed(.limitUpPool) { fetchBrokenDayImpl(date) }
    }

    /// 抓某一天的跌停池（翻页取全）。`nil` = 没拿到。
    public static func fetchLimitDownDay(_ date: String) -> [LimitDownRecord]? {
        DataSourceRegistry.timed(.limitUpPool) { fetchLimitDownDayImpl(date) }
    }

    static func fetchBrokenDayImpl(_ date: String) -> [BrokenBoardRecord]? {
        guard LimitUpPoolSource.isDate(date) else { return nil }
        var collected: [BrokenBoardRecord] = []
        var total = -1
        for page in 0..<maxPages {
            defer { DataSources.throttleAfterNetwork() }
            guard let text = DataSources.httpGet(brokenURL(date: date, page: page),
                                                  referer: referer) else {
                if page == 0 {
                    DataSources.logDataSource("limitreview", "broken_http_failed", date)
                    return nil
                }
                break
            }
            let (rows, tc) = parseBrokenPage(text, date: date)
            if page == 0 {
                total = tc
                if tc <= 0 {
                    DataSources.logDataSource("limitreview", "broken_empty",
                                              "\(date) 炸板池 tc=\(tc)（超出覆盖窗口或非交易日）")
                    return nil
                }
            }
            if rows.isEmpty { break }
            collected.append(contentsOf: rows)
            if collected.count >= total { break }
        }
        guard !collected.isEmpty else { return nil }
        if total > 0 && collected.count < total {
            DataSources.logDataSource("limitreview", "broken_incomplete",
                                      "\(date) 炸板池只取到 \(collected.count)/\(total) 条 → 丢弃")
            return nil
        }
        var seen = Set<String>()
        return collected.filter { seen.insert($0.code).inserted }
    }

    static func fetchLimitDownDayImpl(_ date: String) -> [LimitDownRecord]? {
        guard LimitUpPoolSource.isDate(date) else { return nil }
        var collected: [LimitDownRecord] = []
        var total = -1
        for page in 0..<maxPages {
            defer { DataSources.throttleAfterNetwork() }
            guard let text = DataSources.httpGet(limitDownURL(date: date, page: page),
                                                  referer: referer) else {
                if page == 0 {
                    DataSources.logDataSource("limitreview", "limitdown_http_failed", date)
                    return nil
                }
                break
            }
            let (rows, tc) = parseLimitDownPage(text, date: date)
            if page == 0 {
                total = tc
                if tc <= 0 {
                    DataSources.logDataSource("limitreview", "limitdown_empty",
                                              "\(date) 跌停池 tc=\(tc)（超出覆盖窗口或非交易日）")
                    return nil
                }
            }
            if rows.isEmpty { break }
            collected.append(contentsOf: rows)
            if collected.count >= total { break }
        }
        guard !collected.isEmpty else { return nil }
        if total > 0 && collected.count < total {
            DataSources.logDataSource("limitreview", "limitdown_incomplete",
                                      "\(date) 跌停池只取到 \(collected.count)/\(total) 条 → 丢弃")
            return nil
        }
        var seen = Set<String>()
        return collected.filter { seen.insert($0.code).inserted }
    }

    // MARK: - 纯解析（可离线单测）

    /// 炸板池一页响应 →（记录, 总条数 tc）。**全有或全无**：形状不对 → `([], 0)`。
    public static func parseBrokenPage(_ text: String, date: String)
        -> (rows: [BrokenBoardRecord], total: Int) {
        guard let data = text.data(using: .utf8),
              let any = try? JSONSerialization.jsonObject(with: data),
              let obj = any as? [String: Any],
              let d = obj["data"] as? [String: Any] else { return ([], 0) }
        let total = (d["tc"] as? NSNumber)?.intValue ?? 0
        guard let pool = d["pool"] as? [[String: Any]] else { return ([], total) }
        var out: [BrokenBoardRecord] = []
        out.reserveCapacity(pool.count)
        for row in pool {
            guard let code = row["c"] as? String,
                  DataSourceEndpoints.isSixDigitCode(code) else { continue }
            let price = ((row["p"] as? NSNumber)?.doubleValue ?? 0) / 1000
            let stat = row["zttj"] as? [String: Any] ?? [:]
            out.append(BrokenBoardRecord(
                date: date,
                code: code,
                name: DataSources.pyStr(row["n"]),
                price: price,
                changePct: num(row["zdp"]),
                amount: num(row["amount"]),
                turnoverRate: num(row["hs"]),
                floatCap: num(row["ltsz"]),
                totalCap: num(row["tshare"]),
                firstSeal: LimitUpPoolSource.sealTime(row["fbt"]),
                brokenCount: (row["zbc"] as? NSNumber)?.intValue ?? 0,
                statDays: (stat["days"] as? NSNumber)?.intValue ?? 0,
                statBoards: (stat["ct"] as? NSNumber)?.intValue ?? 0,
                industry: DataSources.pyStr(row["hybk"])))
        }
        return (out, total)
    }

    /// 跌停池一页响应 →（记录, 总条数 tc）。**全有或全无**。
    public static func parseLimitDownPage(_ text: String, date: String)
        -> (rows: [LimitDownRecord], total: Int) {
        guard let data = text.data(using: .utf8),
              let any = try? JSONSerialization.jsonObject(with: data),
              let obj = any as? [String: Any],
              let d = obj["data"] as? [String: Any] else { return ([], 0) }
        let total = (d["tc"] as? NSNumber)?.intValue ?? 0
        guard let pool = d["pool"] as? [[String: Any]] else { return ([], total) }
        var out: [LimitDownRecord] = []
        out.reserveCapacity(pool.count)
        for row in pool {
            guard let code = row["c"] as? String,
                  DataSourceEndpoints.isSixDigitCode(code) else { continue }
            let price = ((row["p"] as? NSNumber)?.doubleValue ?? 0) / 1000
            out.append(LimitDownRecord(
                date: date,
                code: code,
                name: DataSources.pyStr(row["n"]),
                price: price,
                changePct: num(row["zdp"]),
                amount: num(row["amount"]),
                turnoverRate: num(row["hs"]),
                floatCap: num(row["ltsz"]),
                totalCap: num(row["tshare"]),
                pe: num(row["pe"]),
                sealFund: num(row["fund"]),
                boardAmount: num(row["fba"]),
                lastSeal: LimitUpPoolSource.sealTime(row["lbt"]),
                days: (row["days"] as? NSNumber)?.intValue ?? 0,
                openCount: (row["oc"] as? NSNumber)?.intValue ?? 0,
                industry: DataSources.pyStr(row["hybk"])))
        }
        return (out, total)
    }

    static func num(_ v: Any?) -> Double { Num.doubleOrZero(v) }
}