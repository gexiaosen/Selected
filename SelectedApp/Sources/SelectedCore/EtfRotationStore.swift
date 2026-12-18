import Foundation
import SQLite3

/// ETF 轮动策略的落库与读取（Swift-only 运行期表）。
///
/// ## 表
/// · `rot_bars(symbol, day, open, high, low, close, volume, amount)` —— 40 只 ETF 的前复权日线缓存，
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
        return EtfRotationPool.all.compactMap { bySymbol[$0.symbol] }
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

    /// 最新一期信号
    public static func latestSignal() -> EtfRotationSignal? {
        reader.query("SELECT payload FROM rot_signals ORDER BY date DESC LIMIT 1", [])
            .first.flatMap(decode)
    }

    /// 最近若干期信号（日期降序）
    public static func recentSignals(limit: Int = 12) -> [EtfRotationSignal] {
        guard limit > 0 else { return [] }
        return reader.query("SELECT payload FROM rot_signals ORDER BY date DESC LIMIT ?", [limit])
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