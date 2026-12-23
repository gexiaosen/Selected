import Foundation
import SQLite3

/// 市场宽度快照的落库与读取。
///
/// ## 为什么是主库里的 Swift-only 表
/// 与 `board_heat` / `limit_up_pool` 同一条路：建表挂 `DBBootstrap.ensureSwiftOnlySchema`，
/// **不写进** `engine/params/db_schema_export.json`。
///
/// ## 为什么必须落库
/// 涨跌家数 / 成交额 / 涨停跌停家数是**当日时点数据** —— 今天不记下来，周末或之后回看
/// 这一天就永久取不回同一份截面（源没有历史涨跌家数）。
/// 盘中的每一轮抓取都 `INSERT OR REPLACE` 覆盖当日这一行（盘中值 → 收盘定稿值），
/// 历史日只读不再写。
public enum MarketBreadthStore {

    public static let table = "market_breadth"

    /// 建表 DDL（`IF NOT EXISTS` 天然幂等，每次打开都跑一遍）。主键 `trade_date`：一天一行。
    public static let createSQL = """
    CREATE TABLE IF NOT EXISTS market_breadth (
        trade_date    TEXT PRIMARY KEY,
        sh_change_pct REAL NOT NULL DEFAULT 0,
        sz_change_pct REAL NOT NULL DEFAULT 0,
        sh_amount     REAL NOT NULL DEFAULT 0,
        sz_amount     REAL NOT NULL DEFAULT 0,
        up_count      INTEGER NOT NULL DEFAULT 0,
        down_count    INTEGER NOT NULL DEFAULT 0,
        flat_count    INTEGER NOT NULL DEFAULT 0,
        limit_up      INTEGER,
        broken        INTEGER,
        limit_down    INTEGER,
        fetched_at    TEXT NOT NULL DEFAULT ''
    );
    """

    private static let reader = MarketBreadthReader()

    /// 手动释放本 Store 的只读连接（换库时由 `DataConnections.closeAll()` 自动覆盖）。
    public static func close() {
        reader.close()
    }

    // MARK: - 写

    /// 写入 / 覆盖某一天的市场宽度快照（主键冲突即替换 —— 盘中反复抓只留最后一笔）。
    public static func save(_ s: MarketBreadthSnapshot) throws {
        guard !s.date.isEmpty else { return }
        try SQLiteWriter.shared.write { tx in
            try tx.execute(
                "INSERT OR REPLACE INTO market_breadth("
                + "trade_date, sh_change_pct, sz_change_pct, sh_amount, sz_amount,"
                + " up_count, down_count, flat_count, limit_up, broken, limit_down, fetched_at)"
                + " VALUES(?,?,?,?,?,?,?,?,?,?,?,?)",
                [s.date, s.shChangePct, s.szChangePct, s.shAmount, s.szAmount,
                 s.upCount, s.downCount, s.flatCount, s.limitUpCount, s.brokenCount,
                 s.limitDownCount, s.fetchedAt])
        }
    }

    /// 清空（测试 / 换库自检用）
    public static func deleteAll() throws {
        _ = try SQLiteWriter.shared.write { tx in
            try tx.execute("DELETE FROM \(table)")
        }
    }

    // MARK: - 读（自持只读连接，可从任意线程调）

    /// 某一天的快照（无 → nil）
    public static func day(_ date: String) -> MarketBreadthSnapshot? {
        guard !date.isEmpty else { return nil }
        return reader.query("SELECT * FROM \(table) WHERE trade_date=? LIMIT 1", [date])
            .first.flatMap(snapshot)
    }

    /// 库里有的交易日（降序）
    public static func days() -> [String] {
        reader.query("SELECT trade_date FROM \(table) ORDER BY trade_date DESC", [])
            .compactMap { $0["trade_date"] as? String }
    }

    // MARK: - 内部

    private static func snapshot(_ row: [String: Any]) -> MarketBreadthSnapshot? {
        guard let date = row["trade_date"] as? String, !date.isEmpty else { return nil }
        func i(_ k: String) -> Int {
            if let n = row[k] as? Int { return n }
            if let n = row[k] as? NSNumber { return n.intValue }
            return 0
        }
        /// 可空整数列：SQLite NULL → `NSNull`；有值 → NSNumber（含 0）
        func oi(_ k: String) -> Int? {
            if row[k] is NSNull { return nil }
            if let n = row[k] as? Int { return n }
            if let n = row[k] as? NSNumber { return n.intValue }
            return nil
        }
        func d(_ k: String) -> Double { Num.doubleOrZero(row[k]) }
        return MarketBreadthSnapshot(
            date: date,
            shChangePct: d("sh_change_pct"), szChangePct: d("sz_change_pct"),
            shAmount: d("sh_amount"), szAmount: d("sz_amount"),
            upCount: i("up_count"), downCount: i("down_count"), flatCount: i("flat_count"),
            limitUpCount: oi("limit_up"), brokenCount: oi("broken"),
            limitDownCount: oi("limit_down"),
            fetchedAt: (row["fetched_at"] as? String) ?? "")
    }
}

/// 市场宽度的私有只读连接（同 `BoardHeatReader`：避免跨线程复用 `SQLiteReader.shared`）。
private final class MarketBreadthReader: @unchecked Sendable {

    private let conn = ReadOnlyConnection(label: "MarketBreadthStore",
                                          pathProvider: DataDirectory.resolve)

    func close() {
        conn.close()
    }

    func query(_ sql: String, _ params: [Any?] = []) -> [[String: Any]] {
        conn.queryRows(sql, params)
    }
}