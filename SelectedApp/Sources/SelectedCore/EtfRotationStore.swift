import Foundation
import SQLite3

/// ETF 轮动策略的落库与读取（Swift-only 运行期表）。
///
/// ## 表
/// · `rot_bars(symbol, day, open, high, low, close, volume, amount)` —— 动态池 ETF 的前复权日线缓存，
///   主键 `(symbol, day)`。策略信号与回测都从这张表离线重算，页面不依赖实时接口。
/// · `rot_signals(date, computed_at, payload)` —— 每期信号（JSON），主键日期。
/// · `rot_meta(key, value)` —— 运行状态（最近一次全量刷新日等）。
///
/// 建表挂 `DBBootstrap.ensureSwiftOnlySchema`（`CREATE TABLE IF NOT EXISTS` 幂等），
/// **不写进** `engine/params/db_schema_export.json`。
public enum EtfRotationStore {

    public static let createSQL = """
    CREATE TABLE IF NOT EXISTS rot_bars (
        symbol TEXT NOT NULL,
        day    TEXT NOT NULL,
        open   REAL NOT NULL DEFAULT 0,
        high   REAL NOT NULL DEFAULT 0,
        low    REAL NOT NULL DEFAULT 0,
        close  REAL NOT NULL DEFAULT 0,
        volume REAL NOT NULL DEFAULT 0,
        amount REAL NOT NULL DEFAULT 0,
        PRIMARY KEY (symbol, day)
    );
    CREATE TABLE IF NOT EXISTS rot_signals (
        date        TEXT PRIMARY KEY,
        computed_at TEXT NOT NULL DEFAULT '',
        payload     TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS rot_meta (
        key   TEXT PRIMARY KEY,
        value TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS rot_universe (
        symbol       TEXT PRIMARY KEY,
        name         TEXT NOT NULL DEFAULT '',
        index_name   TEXT NOT NULL DEFAULT '',
        listed_date  TEXT NOT NULL DEFAULT '',
        added_date   TEXT NOT NULL DEFAULT '',
        removed_date TEXT NOT NULL DEFAULT '',
        source       TEXT NOT NULL DEFAULT 'auto',
        updated_at   TEXT NOT NULL DEFAULT ''
    );
    CREATE TABLE IF NOT EXISTS rot_candidates (
        symbol       TEXT PRIMARY KEY,
        name         TEXT NOT NULL DEFAULT '',
        index_name   TEXT NOT NULL DEFAULT '',
        listed_date  TEXT NOT NULL DEFAULT '',
        status       TEXT NOT NULL DEFAULT 'pending',
        reason       TEXT NOT NULL DEFAULT '',
        first_seen   TEXT NOT NULL DEFAULT '',
        last_checked TEXT NOT NULL DEFAULT ''
    );
    """

    /// 单只标的的日线覆盖情况
    public struct Coverage: Sendable, Equatable {
        public let symbol: String
        public let count: Int
        public let first: String
        public let last: String

        public init(symbol: String, count: Int, first: String, last: String) {
            self.symbol = symbol
            self.count = count
            self.first = first
            self.last = last
        }
    }

    private static let reader = EtfRotationReader()

    /// 手动释放本 Store 的只读连接（换库时由 `DataConnections.closeAll()` 自动覆盖）
    public static func close() { reader.close() }

    // MARK: - 写

    /// 写入/覆盖一批日线（同一 `(symbol, day)` 以新值为准）
    @discardableResult
    public static func saveBars(symbol: String, bars: [EtfRotationBar]) throws -> Int {
        guard !symbol.isEmpty, !bars.isEmpty else { return 0 }
        return try SQLiteWriter.shared.write { tx in
            let rows: [[Any?]] = bars.map {
                [symbol, $0.day, $0.open, $0.high, $0.low, $0.close, $0.volume, $0.amount]
            }
            return try tx.executeBatch(
                "INSERT OR REPLACE INTO rot_bars(symbol, day, open, high, low, close, volume, amount)"
                + " VALUES(?,?,?,?,?,?,?,?)", rows: rows)
        }
    }

    /// 保存一期信号（同日期覆盖）
    public static func saveSignal(_ signal: EtfRotationSignal, at stamp: String) throws {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        let data = try enc.encode(signal)
        let payload = String(data: data, encoding: .utf8) ?? "{}"
        _ = try SQLiteWriter.shared.write { tx in
            try tx.execute(
                "INSERT OR REPLACE INTO rot_signals(date, computed_at, payload) VALUES(?,?,?)",
                [signal.date, stamp, payload])
        }
    }

    public static func setMeta(_ key: String, value: String) throws {
        _ = try SQLiteWriter.shared.write { tx in
            try tx.execute("INSERT OR REPLACE INTO rot_meta(key, value) VALUES(?,?)", [key, value])
        }
    }

    // MARK: - 动态标的池

    /// 动态池里的候选淘汰记录（全市场发现用）
    public struct DiscoveryCandidate: Sendable, Equatable {
        public let symbol: String
        public let name: String
        public let indexName: String
        public let listedDate: String
        public let status: String
        public let reason: String
        public let firstSeen: String
        public let lastChecked: String
    }

    /// 首次运行把内置动态池快照写入 `rot_universe`（幂等，已有数据不动）
    public static func seedUniverseIfNeeded() {
        guard universeCount() == 0 else { return }
        let stamp = ChinaTime.stamp()
        let rows: [[Any?]] = EtfRotationUniverseSeed.items.map { it in
            [it.symbol, it.name, it.indexName, it.listedDate, it.addedDate, "", it.source, stamp]
        }
        do {
            _ = try SQLiteWriter.shared.write { tx in
                try tx.executeBatch(
                    "INSERT OR IGNORE INTO rot_universe"
                    + "(symbol,name,index_name,listed_date,added_date,removed_date,source,updated_at)"
                    + " VALUES(?,?,?,?,?,?,?,?)", rows: rows)
                try tx.execute("INSERT OR REPLACE INTO rot_meta(key,value) VALUES('universe_seeded_at',?)", [stamp])
            }
        } catch {
            NSLog("[ERROR] rot_universe 种子写入失败：%@", String(describing: error))
        }
    }

    public static func universeCount() -> Int {
        let r = reader.query("SELECT COUNT(*) AS n FROM rot_universe", []).first
        return (r?["n"] as? Int) ?? (r?["n"] as? NSNumber)?.intValue ?? 0
    }

    /// 全量动态池（含已永久剔除项；回测按 removed_date 保留历史时段）
    public static func allUniverse() -> [EtfRotationUniverseItem] {
        let rows = reader.query(
            "SELECT symbol,name,index_name,listed_date,added_date,removed_date,source"
            + " FROM rot_universe ORDER BY symbol", [])
        return rows.compactMap { r in
            guard let symbol = r["symbol"] as? String, !symbol.isEmpty else { return nil }
            let removed = (r["removed_date"] as? String) ?? ""
            return EtfRotationUniverseItem(
                symbol: symbol,
                name: (r["name"] as? String) ?? symbol,
                indexName: (r["index_name"] as? String) ?? "",
                listedDate: (r["listed_date"] as? String) ?? "",
                addedDate: (r["added_date"] as? String) ?? "",
                removedDate: removed.isEmpty ? nil : removed,
                source: (r["source"] as? String) ?? "seed")
        }
    }

    public static func activeUniverse() -> [EtfRotationUniverseItem] {
        allUniverse().filter { ($0.removedDate ?? "").isEmpty }
    }

    /// 新发现入池：已有代码只刷新名称/指数/上市日，不覆盖入池日、来源、剔除状态
    public static func addUniverseItem(_ item: EtfRotationUniverseItem) {
        let stamp = ChinaTime.stamp()
        do {
            _ = try SQLiteWriter.shared.write { tx in
                try tx.execute("""
                INSERT INTO rot_universe(symbol,name,index_name,listed_date,added_date,removed_date,source,updated_at)
                VALUES(?,?,?,?,?,?,?,?)
                ON CONFLICT(symbol) DO UPDATE SET
                    name=excluded.name,
                    index_name=CASE WHEN rot_universe.index_name='' THEN excluded.index_name ELSE rot_universe.index_name END,
                    listed_date=CASE WHEN rot_universe.listed_date='' THEN excluded.listed_date ELSE rot_universe.listed_date END,
                    updated_at=excluded.updated_at
                """, [item.symbol, item.name, item.indexName, item.listedDate,
                      item.addedDate.isEmpty ? String(stamp.prefix(10)) : item.addedDate,
                      item.removedDate ?? "", item.source, stamp])
            }
        } catch {
            NSLog("[ERROR] rot_universe 入池失败：%@", String(describing: error))
        }
    }

    /// 从全市场清单里消失的权益 ETF → 标记永久剔除（国债防守不动）
    public static func markUniverseRemoved(symbols: [String], date: String) {
        guard !symbols.isEmpty else { return }
        let stamp = ChinaTime.stamp()
        do {
            _ = try SQLiteWriter.shared.write { tx in
                for sym in symbols {
                    try tx.execute(
                        "UPDATE rot_universe SET removed_date=?, updated_at=? "
                        + "WHERE symbol=? AND removed_date='' AND source<>'defense'",
                        [date, stamp, sym])
                }
            }
        } catch {
            NSLog("[ERROR] rot_universe 剔除标记失败：%@", String(describing: error))
        }
    }

    public static func candidates() -> [String: DiscoveryCandidate] {
        let rows = reader.query(
            "SELECT symbol,name,index_name,listed_date,status,reason,first_seen,last_checked FROM rot_candidates", [])
        var out: [String: DiscoveryCandidate] = [:]
        for r in rows {
            guard let s = r["symbol"] as? String, !s.isEmpty else { continue }
            out[s] = DiscoveryCandidate(
                symbol: s,
                name: (r["name"] as? String) ?? "",
                indexName: (r["index_name"] as? String) ?? "",
                listedDate: (r["listed_date"] as? String) ?? "",
                status: (r["status"] as? String) ?? "pending",
                reason: (r["reason"] as? String) ?? "",
                firstSeen: (r["first_seen"] as? String) ?? "",
                lastChecked: (r["last_checked"] as? String) ?? "")
        }
        return out
    }

    public static func saveCandidate(_ c: DiscoveryCandidate, today: String) {
        let stamp = ChinaTime.stamp()
        let first = c.firstSeen.isEmpty ? today : c.firstSeen
        do {
            _ = try SQLiteWriter.shared.write { tx in
                try tx.execute("""
                INSERT INTO rot_candidates(symbol,name,index_name,listed_date,status,reason,first_seen,last_checked)
                VALUES(?,?,?,?,?,?,?,?)
                ON CONFLICT(symbol) DO UPDATE SET
                    name=excluded.name, index_name=excluded.index_name, listed_date=excluded.listed_date,
                    status=excluded.status, reason=excluded.reason, last_checked=excluded.last_checked
                """, [c.symbol, c.name, c.indexName, c.listedDate, c.status, c.reason, first, stamp])
            }
        } catch {
            NSLog("[ERROR] rot_candidates 写入失败：%@", String(describing: error))
        }
    }

    public static func removeCandidate(symbol: String) {
        do {
            _ = try SQLiteWriter.shared.write { tx in
                try tx.execute("DELETE FROM rot_candidates WHERE symbol=?", [symbol])
            }
        } catch {
            NSLog("[ERROR] rot_candidates 删除失败：%@", String(describing: error))
        }
    }

    // MARK: - 读（自持只读连接，可从任意线程调）

    public static func meta(_ key: String) -> String? {
        reader.query("SELECT value FROM rot_meta WHERE key=?", [key]).first?["value"] as? String
    }

    /// 全部标的的覆盖情况（按标的池顺序；无数据的标的不返回）
    public static func coverage() -> [Coverage] {
        let rows = reader.query(
            "SELECT symbol, COUNT(*) AS n, MIN(day) AS first, MAX(day) AS last"
            + " FROM rot_bars GROUP BY symbol", [])
        var bySymbol: [String: Coverage] = [:]
        for r in rows {
            guard let s = r["symbol"] as? String, !s.isEmpty else { continue }
            let n = (r["n"] as? Int) ?? (r["n"] as? NSNumber)?.intValue ?? 0
            bySymbol[s] = Coverage(symbol: s, count: n,
                                   first: (r["first"] as? String) ?? "",
                                   last: (r["last"] as? String) ?? "")
        }
        let universe = allUniverse().map(\.symbol)
        let ordered = universe.isEmpty ? EtfRotationPool.all.map(\.symbol) : universe
        return ordered.compactMap { bySymbol[$0] }
    }

    /// 单只标的的全部日线（升序）
    public static func bars(symbol: String) -> [EtfRotationBar] {
        guard !symbol.isEmpty else { return [] }
        return reader.query(
            "SELECT day, open, high, low, close, volume, amount FROM rot_bars"
            + " WHERE symbol=? ORDER BY day ASC", [symbol]).compactMap(bar)
    }

    /// 一组标的的全部日线（symbol → 升序日线）；供信号计算与回测
    public static func allBars(symbols: [String]) -> [String: [EtfRotationBar]] {
        var out: [String: [EtfRotationBar]] = [:]
        for s in symbols {
            let rows = bars(symbol: s)
            if !rows.isEmpty { out[s] = rows }
        }
        return out
    }

    /// 最新一期信号（含非周收盘日的观察信号）
    public static func latestSignal() -> EtfRotationSignal? {
        reader.query("SELECT payload FROM rot_signals ORDER BY date DESC LIMIT 1", [])
            .first.flatMap(decode)
    }

    /// 从按日期降序排列的信号里取最新一张周收盘正式调仓单（纯函数，便于单测）。
    /// 规则是周频「少动」：非周末工作日算出的信号只作观察，不能取代周收盘调仓单。
    public static func latestWeekly(fromNewestFirst signals: [EtfRotationSignal]) -> EtfRotationSignal? {
        signals.first(where: \.isWeeklyClose)
    }

    /// 最新一张**周收盘正式调仓单**（`isWeeklyClose == true`）；没有则 nil。
    public static func latestWeeklySignal() -> EtfRotationSignal? {
        latestWeekly(fromNewestFirst: allSignalsDescending())
    }

    /// 最近若干期信号（日期降序，包含每日观察）
    public static func recentSignals(limit: Int = 12) -> [EtfRotationSignal] {
        guard limit > 0 else { return [] }
        return reader.query("SELECT payload FROM rot_signals ORDER BY date DESC LIMIT ?", [limit])
            .compactMap(decode)
    }

    /// 最近若干期**周收盘正式调仓单**（日期降序；最近信号页只展示这些）。
    public static func recentWeeklySignals(limit: Int = 12) -> [EtfRotationSignal] {
        guard limit > 0 else { return [] }
        return Array(allSignalsDescending().filter(\.isWeeklyClose).prefix(limit))
    }

    private static func allSignalsDescending() -> [EtfRotationSignal] {
        reader.query("SELECT payload FROM rot_signals ORDER BY date DESC", [])
            .compactMap(decode)
    }

    public static func signalCount() -> Int {
        let r = reader.query("SELECT COUNT(*) AS n FROM rot_signals", []).first
        return (r?["n"] as? Int) ?? (r?["n"] as? NSNumber)?.intValue ?? 0
    }

    /// 各标的最近一个交易日的收盘价（symbol → close）；持仓市值在实时行情缺失时用它折算
    public static func lastCloses() -> [String: Double] {
        let rows = reader.query(
            "SELECT b.symbol AS symbol, b.close AS close FROM rot_bars b"
            + " JOIN (SELECT symbol, MAX(day) AS m FROM rot_bars GROUP BY symbol) x"
            + " ON b.symbol = x.symbol AND b.day = x.m", [])
        var out: [String: Double] = [:]
        for r in rows {
            guard let s = r["symbol"] as? String, !s.isEmpty else { continue }
            out[s] = Num.doubleOrZero(r["close"])
        }
        return out
    }

    // MARK: - 内部

    private static func decode(_ row: [String: Any]) -> EtfRotationSignal? {
        guard let payload = row["payload"] as? String,
              let data = payload.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(EtfRotationSignal.self, from: data)
    }

    private static func bar(_ row: [String: Any]) -> EtfRotationBar? {
        guard let day = row["day"] as? String, !day.isEmpty else { return nil }
        func d(_ k: String) -> Double { Num.doubleOrZero(row[k]) }
        return EtfRotationBar(day: day, open: d("open"), high: d("high"), low: d("low"),
                              close: d("close"), volume: d("volume"), amount: d("amount"))
    }
}

/// ETF 轮动的私有只读连接（后台回测/读取用；不复用 `@MainActor` 的 `SQLiteReader.shared`）
private final class EtfRotationReader: @unchecked Sendable {
    private let conn = ReadOnlyConnection(label: "EtfRotationStore", pathProvider: DataDirectory.resolve)

    func close() { conn.close() }

    func query(_ sql: String, _ params: [Any?] = []) -> [[String: Any]] {
        conn.queryRows(sql, params)
    }
}