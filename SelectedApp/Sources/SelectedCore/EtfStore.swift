import Foundation

// MARK: - ETF 异动监控：持久化
//
// 表**自建**（与 `AlertStore` 同款口径）：不并入 `engine/params/db_schema_export.json` ——
// 那份 schema 由导出脚本生成，加表要连带改导出源与迁移测试；这组表是自包含功能，
// `CREATE TABLE IF NOT EXISTS` 幂等建表就够。
//
// 归档策略（与采样频率挂钩，必须显式）：
//   · `etf_ticks` 只留最近 20 分钟（每次采样顺手清理）
//   · `etf_quotes` 按分钟唯一，长期保留（按日复盘与 CSV 导出依赖它）
//   · `etf_events` 只存**新**信号状态变化，长期保留
//   · `etf_baselines` 每只一行（放最新一份）

public enum EtfStore {

    /// 关键读取的统一结果：正常零行与读取失败不再共用一个空数组。
    public struct ReadResult<Value: Sendable>: Sendable {
        public let value: Value
        public let error: String?

        public init(value: Value, error: String?) {
            self.value = value
            self.error = error
        }
    }

    public static let settingsKey = "etf_settings"
    /// ⚠ 带版本：2026-12-16 清理掉不可用标的（153 → 86），旧清单不再生效
    public static let poolKey = "etf_pool_v3"
    public static let lastEvaluationKey = "etf_last_evaluation"

    public static let createSQL = """
    CREATE TABLE IF NOT EXISTS etf_quotes (
        symbol TEXT NOT NULL,
        minute TEXT NOT NULL,
        ts     REAL NOT NULL,
        payload TEXT NOT NULL,
        PRIMARY KEY(symbol, minute)
    );
    CREATE INDEX IF NOT EXISTS etf_quotes_ts ON etf_quotes(ts);
    CREATE TABLE IF NOT EXISTS etf_ticks (
        symbol TEXT NOT NULL,
        ts     REAL NOT NULL,
        payload TEXT NOT NULL,
        PRIMARY KEY(symbol, ts)
    );
    CREATE INDEX IF NOT EXISTS etf_ticks_ts ON etf_ticks(ts);
    CREATE TABLE IF NOT EXISTS etf_baselines (
        symbol  TEXT PRIMARY KEY,
        payload TEXT NOT NULL,
        updated_at TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS etf_events (
        id      INTEGER PRIMARY KEY AUTOINCREMENT,
        ts      REAL NOT NULL,
        day     TEXT NOT NULL,
        kind    TEXT NOT NULL,
        symbol  TEXT NOT NULL,
        payload TEXT NOT NULL
    );
    CREATE INDEX IF NOT EXISTS etf_events_day ON etf_events(day, ts);
    CREATE TABLE IF NOT EXISTS etf_meta (
        key   TEXT PRIMARY KEY,
        value TEXT NOT NULL
    );
    """

    private nonisolated(unsafe) static var tablesReady = false
    private static let tableLock = NSLock()
    private static let reader = EtfReader()

    /// 幂等建表。失败**不抛给界面**：记一条数据源日志，下次启动再试。
    public static func ensureTables() {
        tableLock.lock()
        defer { tableLock.unlock() }
        guard !tablesReady else { return }
        do {
            try SQLiteWriter.shared.write { tx in
                for stmt in createSQL.components(separatedBy: ";") {
                    let sql = stmt.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !sql.isEmpty else { continue }
                    try tx.execute(sql)
                }
            }
            tablesReady = true
        } catch {
            DataSources.logDataSource("etf_store", "create_failed", "\(error)")
        }
    }

    public static func close() { reader.close() }

    // MARK: - 元数据

    public static func meta(_ key: String) -> String? {
        reader.query("SELECT value FROM etf_meta WHERE key=?", [key]).first?["value"] as? String
    }

    public static func putMeta(_ key: String, _ value: String) {
        ensureTables()
        do {
            try SQLiteWriter.shared.write { tx in
                try tx.execute("INSERT OR REPLACE INTO etf_meta(key, value) VALUES(?,?)", [key, value])
            }
        } catch {
            DataSources.logDataSource("etf_store", "meta_failed", "\(key)：\(error)")
        }
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = []
        return e
    }()
    private static let decoder = JSONDecoder()

    // MARK: - 设置 / 清单

    public static func settings() -> EtfSettings {
        ensureTables()
        guard let raw = meta(settingsKey), let data = raw.data(using: .utf8),
              let decoded = try? decoder.decode(EtfSettings.self, from: data) else {
            return EtfSettings()
        }
        return decoded.validated()
    }

    public static func saveSettings(_ value: EtfSettings) {
        ensureTables()
        let v = value.validated()
        guard let data = try? encoder.encode(v), let text = String(data: data, encoding: .utf8) else { return }
        putMeta(settingsKey, text)
    }

    public static func pool() -> [EtfFund] {
        ensureTables()
        guard let raw = meta(poolKey), let data = raw.data(using: .utf8),
              let decoded = try? decoder.decode([EtfFund].self, from: data), !decoded.isEmpty else {
            return EtfPool.builtin
        }
        return decoded
    }

    public static func savePool(_ funds: [EtfFund]) {
        ensureTables()
        guard let data = try? encoder.encode(funds), let text = String(data: data, encoding: .utf8) else { return }
        putMeta(poolKey, text)
    }

    /// 参数 + 清单的指纹：变了就不允许继承连续确认计数（防"改了阈值还沿用旧确认"）。
    ///
    /// ⚠ 用**确定性拼接**而不是 `Hasher`：`Hasher` 每次进程启动的种子不同，
    ///   落库的指纹换个进程就对不上，等于每次重启都静默重置确认 —— 排查时看不出来。
    public static func rulesHash(settings: EtfSettings, pool: [EtfFund]) -> String {
        let codes = pool.map { "\($0.code):\($0.group.rawValue)" }.joined(separator: ",")
        return [
            codes,
            String(settings.windowMinutes),
            String(format: "%.3f", settings.volumeRatio),
            String(format: "%.3f", settings.imbalance),
            String(format: "%.3f", settings.minWindowYi),
            String(settings.minHitCount),
            String(format: "%.3f", settings.minCoverage),
            String(format: "%.3f", settings.minBreadth),
            String(settings.confirmMinutes),
            String(settings.cooldownMinutes),
            String(format: "%.3f", settings.activityVolumeRatio),
            String(format: "%.3f", settings.activityMinYi),
            String(format: "%.3f", settings.earlyVolumeRatio),
            String(format: "%.3f", settings.earlyMinYi),
            String(format: "%.3f", settings.early3VolumeRatio),
            String(format: "%.3f", settings.early3MinYi),
            String(settings.baselineDays),
            String(settings.baselineMinDays),
            String(settings.baselineStaleDays),
            settings.baselineStat.rawValue,
            String(settings.freshSeconds),
            String(settings.windowToleranceSeconds),
            String(settings.holeSeconds),
            String(settings.sampleSeconds),
            settings.holidays.joined(separator: "|"),
        ].joined(separator: "#")
    }

    // MARK: - 行情

    /// 落一份采样：分钟表按 `symbol + 分钟` 唯一（保留该分钟最后一笔），明细表按秒唯一。
    public static func saveQuotes(_ quotes: [EtfQuote]) {
        guard !quotes.isEmpty else { return }
        ensureTables()
        do {
            try SQLiteWriter.shared.write { tx in
                for q in quotes {
                    guard let data = try? encoder.encode(q), let text = String(data: data, encoding: .utf8) else { continue }
                    let minute = String(ChinaTime.stamp(q.ts).prefix(16))
                    try tx.execute(
                        "INSERT OR REPLACE INTO etf_quotes(symbol, minute, ts, payload) VALUES(?,?,?,?)",
                        [q.symbol, minute, q.ts.timeIntervalSince1970, text])
                    try tx.execute(
                        "INSERT OR REPLACE INTO etf_ticks(symbol, ts, payload) VALUES(?,?,?)",
                        [q.symbol, q.ts.timeIntervalSince1970, text])
                }
            }
        } catch {
            DataSources.logDataSource("etf_store", "quotes_failed", "\(error)")
        }
    }

    /// 最近 N 分钟的逐笔快照（供窗口计算，按 symbol 分组、升序）。
    public static func recentQuotes(since: Date) -> [String: [EtfQuote]] {
        ensureTables()
        let rows = reader.query("SELECT payload FROM etf_ticks WHERE ts >= ? ORDER BY ts",
                                [since.timeIntervalSince1970])
        var out: [String: [EtfQuote]] = [:]
        for row in rows {
            guard let text = row["payload"] as? String, let data = text.data(using: .utf8),
                  let q = try? decoder.decode(EtfQuote.self, from: data) else { continue }
            out[q.symbol, default: []].append(q)
        }
        return out
    }

    /// 某只标的某个交易日的分钟报价（按分钟升序；详情弹窗画逐分钟柱用）
    public static func dayQuotes(symbol: String, day: String) -> [EtfQuote] {
        dayQuotesDetailed(symbol: symbol, day: day).value
    }

    public static func dayQuotesDetailed(symbol: String, day: String) -> ReadResult<[EtfQuote]> {
        ensureTables()
        let result = reader.queryDetailed(
            "SELECT payload FROM etf_quotes WHERE symbol=? AND minute LIKE ? ORDER BY minute",
            [symbol, day + "%"])
        guard result.error == nil else {
            return ReadResult(value: [], error: result.error)
        }
        var out: [EtfQuote] = []
        for row in result.rows {
            guard let text = row["payload"] as? String, let data = text.data(using: .utf8),
                  let q = try? decoder.decode(EtfQuote.self, from: data) else { continue }
            out.append(q)
        }
        return ReadResult(value: out, error: nil)
    }

    public static func baseline(symbol: String) -> EtfBaseline? {
        ensureTables()
        let rows = reader.query("SELECT payload FROM etf_baselines WHERE symbol=?", [symbol])
        guard let text = rows.first?["payload"] as? String, let data = text.data(using: .utf8) else { return nil }
        return try? decoder.decode(EtfBaseline.self, from: data)
    }

    public static func latestQuotes() -> [String: EtfQuote] {
        ensureTables()
        let rows = reader.query("""
        SELECT payload FROM etf_quotes q1
        WHERE minute = (SELECT MAX(minute) FROM etf_quotes q2 WHERE q2.symbol = q1.symbol)
        """, [])
        var out: [String: EtfQuote] = [:]
        for row in rows {
            guard let text = row["payload"] as? String, let data = text.data(using: .utf8),
                  let q = try? decoder.decode(EtfQuote.self, from: data) else { continue }
            out[q.symbol] = q
        }
        return out
    }

    public static func pruneTicks(before: Date) {
        ensureTables()
        do {
            try SQLiteWriter.shared.write { tx in
                try tx.execute("DELETE FROM etf_ticks WHERE ts < ?", [before.timeIntervalSince1970])
            }
        } catch {
            DataSources.logDataSource("etf_store", "prune_failed", "\(error)")
        }
    }

    // MARK: - 基线

    public static func baselines() -> [String: EtfBaseline] {
        ensureTables()
        let rows = reader.query("SELECT payload FROM etf_baselines", [])
        var out: [String: EtfBaseline] = [:]
        for row in rows {
            guard let text = row["payload"] as? String, let data = text.data(using: .utf8),
                  let b = try? decoder.decode(EtfBaseline.self, from: data) else { continue }
            out[b.symbol] = b
        }
        return out
    }

    public static func saveBaseline(_ baseline: EtfBaseline) {
        ensureTables()
        guard let data = try? encoder.encode(baseline), let text = String(data: data, encoding: .utf8) else { return }
        do {
            try SQLiteWriter.shared.write { tx in
                try tx.execute(
                    "INSERT OR REPLACE INTO etf_baselines(symbol, payload, updated_at) VALUES(?,?,?)",
                    [baseline.symbol, text, ChinaTime.stamp()])
            }
        } catch {
            DataSources.logDataSource("etf_store", "baseline_failed", "\(error)")
        }
    }

    // MARK: - 事件

    public struct Event: Sendable, Identifiable, Equatable {
        public let id: Int
        public let ts: Date
        public let day: String
        public let kind: String      // early / single / pool
        public let symbol: String
        public let payload: String
    }

    /// 记一条**新**事件（同一秒同标的同类型不重复写）。
    public static func recordEvent(kind: String, symbol: String, payload: String, at date: Date) {
        ensureTables()
        let day = ChinaTime.day(date)
        do {
            try SQLiteWriter.shared.write { tx in
                let existing = try tx.query(
                    "SELECT id FROM etf_events WHERE kind=? AND symbol=? AND ts=?",
                    [kind, symbol, date.timeIntervalSince1970])
                guard existing.isEmpty else { return }
                try tx.execute(
                    "INSERT INTO etf_events(ts, day, kind, symbol, payload) VALUES(?,?,?,?,?)",
                    [date.timeIntervalSince1970, day, kind, symbol, payload])
            }
        } catch {
            DataSources.logDataSource("etf_store", "event_failed", "\(error)")
        }
    }

    public static func events(day: String, limit: Int = 200, offset: Int = 0) -> [Event] {
        eventsDetailed(day: day, limit: limit, offset: offset).value
    }

    public static func eventsDetailed(day: String, limit: Int = 200, offset: Int = 0) -> ReadResult<[Event]> {
        ensureTables()
        let result = reader.queryDetailed(
            "SELECT id, ts, day, kind, symbol, payload FROM etf_events WHERE day=? ORDER BY ts DESC LIMIT ? OFFSET ?",
            [day, limit, offset])
        guard result.error == nil else {
            return ReadResult(value: [], error: result.error)
        }
        let events = result.rows.compactMap { row -> Event? in
            guard let id = row["id"] as? Int, let ts = row["ts"] as? Double,
                  let day = row["day"] as? String, let kind = row["kind"] as? String,
                  let symbol = row["symbol"] as? String, let payload = row["payload"] as? String else { return nil }
            return Event(id: id, ts: Date(timeIntervalSince1970: ts), day: day,
                         kind: kind, symbol: symbol, payload: payload)
        }
        return ReadResult(value: events, error: nil)
    }

    public static func dates() -> [String] {
        ensureTables()
        let rows = reader.query("SELECT DISTINCT day FROM etf_events ORDER BY day DESC LIMIT 60", [])
        return rows.compactMap { $0["day"] as? String }
    }

    /// 当日各类事件计数（页面状态条用）
    public static func dayCounts(day: String) -> (early: Int, single: Int, pool: Int) {
        ensureTables()
        let rows = reader.query(
            "SELECT kind, COUNT(*) AS n FROM etf_events WHERE day=? GROUP BY kind", [day])
        var early = 0, single = 0, pool = 0
        for row in rows {
            let n = (row["n"] as? Int) ?? 0
            switch row["kind"] as? String {
            case "early": early = n
            case "single": single = n
            case "pool": pool = n
            default: break
            }
        }
        return (early, single, pool)
    }

    // MARK: - 上一轮评估（连续确认的载体）

    public struct LastEvaluation: Codable {
        public var at: Date
        public var candidate: String
        public var rulesHash: String
        public var activities: [EtfObservation]
    }

    public static func lastEvaluation() -> LastEvaluation? {
        guard let raw = meta(lastEvaluationKey), let data = raw.data(using: .utf8) else { return nil }
        return try? decoder.decode(LastEvaluation.self, from: data)
    }

    public static func saveLastEvaluation(at: Date, candidate: EtfDirection,
                                         rulesHash: String, activities: [EtfObservation]) {
        let value = LastEvaluation(at: at, candidate: candidate.rawValue,
                                   rulesHash: rulesHash, activities: activities)
        guard let data = try? encoder.encode(value), let text = String(data: data, encoding: .utf8) else { return }
        putMeta(lastEvaluationKey, text)
    }

    // MARK: - CSV

    /// 当日事件导出（页面「导出 CSV」用）。
    public static func exportCSV(day: String) -> String {
        let header = "时间,类型,代码,名称,窗口,成交额(亿元),放量倍数,分位,窗口涨跌%,方向差额,判定,确认数"
        var lines = [header]
        for e in events(day: day, limit: 5000).reversed() {
            let time = ChinaTimeStamp.hhmmss(e.ts)
            if e.kind == "pool" {
                lines.append("\(time),全池,,,\(payloadField(e.payload, "label") ?? ""),,,,,\(payloadField(e.payload, "imbalance") ?? ""),\(payloadField(e.payload, "signal") ?? ""),")
                continue
            }
            guard let data = e.payload.data(using: .utf8),
                  let o = try? decoder.decode(EtfObservation.self, from: data) else { continue }
            let cells = [time, e.kind == "early" ? "早期预警" : "单只确认", o.code, o.name,
                         "\(o.windowMinutes)分钟",
                         String(format: "%.2f", o.amountYi),
                         String(format: "%.2f", o.ratio),
                         o.percentile.map { String(format: "%.0f%%", $0 * 100) } ?? "",
                         String(format: "%+.3f", o.returnPct),
                         o.imbalance.map { String(format: "%+.1f%%", $0 * 100) } ?? "",
                         o.label, "\(o.confirmCount)"]
            lines.append(cells.joined(separator: ","))
        }
        return lines.joined(separator: "\n")
    }

    private static func payloadField(_ payload: String, _ key: String) -> String? {
        guard let data = payload.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        if let d = obj[key] as? Double { return String(format: "%.1f%%", d * 100) }
        return obj[key] as? String
    }
}

/// `Date → HH:mm:ss`（CSV 用；`ChinaTime.stamp` 是完整时间戳，这里只要时分秒）
enum ChinaTimeStamp {
    static func hhmmss(_ date: Date) -> String {
        let c = ChinaTime.calendar.dateComponents([.hour, .minute, .second], from: date)
        return String(format: "%02d:%02d:%02d", c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
    }
}

private final class EtfReader: @unchecked Sendable {
    private let conn = ReadOnlyConnection(label: "EtfStore", pathProvider: DataDirectory.resolve)

    func close() { conn.close() }

    func query(_ sql: String, _ params: [Any?] = []) -> [[String: Any]] {
        conn.queryRows(sql, params)
    }

    func queryDetailed(_ sql: String, _ params: [Any?] = []) -> ReadOnlyQueryResult {
        conn.queryRowsDetailed(sql, params)
    }
}