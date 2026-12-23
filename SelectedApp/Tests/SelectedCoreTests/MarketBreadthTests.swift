import XCTest
import SQLite3
@testable import SelectedCore

/// 市场宽度（指数快照解析 / 池计数解析 / 派生指标 / 建表 DDL）。
final class MarketBreadthTests: XCTestCase {

    /// 真实抓取片段（2026-12-22 盘后，字段原样）
    private let quotesSample = """
    {"rc":0,"rt":11,"svr":183641739,"lt":1,"full":1,"dlmkts":"","dsc":"0","data":{"total":2,"diff":[
    {"f2":3603.06,"f3":-0.58,"f4":-21.2,"f6":644187405311.5,"f12":"000001","f14":"上证指数","f104":520,"f105":1788,"f106":45},
    {"f2":10621.37,"f3":1.12,"f4":119.0,"f6":789826335060.7917,"f12":"399001","f14":"深证成指","f104":2640,"f105":244,"f106":55}]}}
    """

    // MARK: - 指数快照解析

    func testParseQuotesRealResponse() throws {
        let q = try XCTUnwrap(MarketBreadthSource.parseQuotes(quotesSample))
        XCTAssertEqual(q.shChangePct, -0.58, accuracy: 1e-9)
        XCTAssertEqual(q.szChangePct, 1.12, accuracy: 1e-9)
        XCTAssertEqual(q.shAmount, 644187405311.5, accuracy: 1e-3, "f6 单位是元（6442 亿）")
        XCTAssertEqual(q.szAmount, 789826335060.7917, accuracy: 1e-3)
        XCTAssertEqual(q.shUp, 520)
        XCTAssertEqual(q.shDown, 1788)
        XCTAssertEqual(q.shFlat, 45)
        XCTAssertEqual(q.szUp, 2640)
        XCTAssertEqual(q.szDown, 244)
        XCTAssertEqual(q.szFlat, 55)
    }

    /// 缺深证成指 / 缺家数字段 / 家数异常偏小 → 整份判无效（不折成 0）
    func testParseQuotesRejectsIncomplete() {
        // 只有上证
        let onlySh = #"{"data":{"diff":[{"f3":-0.58,"f6":100,"f12":"000001","f104":520,"f105":1788,"f106":45}]}}"#
        XCTAssertNil(MarketBreadthSource.parseQuotes(onlySh))
        // 缺 f104
        let noUp = #"{"data":{"diff":[{"f3":-0.58,"f6":100,"f12":"000001","f105":1788,"f106":45},{"f3":1.12,"f6":100,"f12":"399001","f104":2640,"f105":244,"f106":55}]}}"#
        XCTAssertNil(MarketBreadthSource.parseQuotes(noUp))
        // 家数 "-" 哨兵
        let sentinel = #"{"data":{"diff":[{"f3":-0.58,"f6":100,"f12":"000001","f104":"-","f105":1788,"f106":45},{"f3":1.12,"f6":100,"f12":"399001","f104":2640,"f105":244,"f106":55}]}}"#
        XCTAssertNil(MarketBreadthSource.parseQuotes(sentinel))
        // 家数合计 < 1000（明显不完整）
        let tiny = #"{"data":{"diff":[{"f3":-0.58,"f6":100,"f12":"000001","f104":5,"f105":8,"f106":1},{"f3":1.12,"f6":100,"f12":"399001","f104":26,"f105":24,"f106":5}]}}"#
        XCTAssertNil(MarketBreadthSource.parseQuotes(tiny))
        // 非 JSON
        XCTAssertNil(MarketBreadthSource.parseQuotes("<html>"))
    }

    /// `np=1` 给数组、不带 np 给字典（键为序号）—— 两种都认
    func testParseQuotesAcceptsDictShape() throws {
        let dict = """
        {"data":{"diff":{
        "0":{"f3":-0.58,"f6":644187405311.5,"f12":"000001","f104":520,"f105":1788,"f106":45},
        "1":{"f3":1.12,"f6":789826335060.7917,"f12":"399001","f104":2640,"f105":244,"f106":55}
        }}}
        """
        let q = try XCTUnwrap(MarketBreadthSource.parseQuotes(dict))
        XCTAssertEqual(q.shUp, 520)
        XCTAssertEqual(q.szUp, 2640)
    }

    // MARK: - 池计数

    func testParsePoolCountReadsTC() {
        XCTAssertEqual(MarketBreadthSource.parsePoolCount(#"{"data":{"tc":31,"pool":[]}}"#), 31)
        XCTAssertEqual(MarketBreadthSource.parsePoolCount(#"{"data":{"tc":0}}"#), 0,
                       "非交易日 tc=0 是合法数字（0 = 该池为空）")
        XCTAssertNil(MarketBreadthSource.parsePoolCount(#"{"data":null}"#),
                     "data 为 null = 没拿到，不能当 0")
        XCTAssertNil(MarketBreadthSource.parsePoolCount("<html>"))
        XCTAssertNil(MarketBreadthSource.parsePoolCount(#"{"data":{"tc":-1}}"#))
    }

    func testPoolCountURLsCoverThreePools() {
        let zt = MarketBreadthSource.poolCountURL(.limitUp, date: "2026-12-22")
        XCTAssertTrue(zt.contains("/getTopicZTPool?"))
        XCTAssertTrue(zt.contains("pagesize=1"), "只要 tc，回包压到最小")
        XCTAssertTrue(zt.contains("date=20261222"), "日期去横线")
        XCTAssertTrue(zt.contains("ut="))
        XCTAssertTrue(MarketBreadthSource.poolCountURL(.broken, date: "2026-12-22")
            .contains("/getTopicZBPool?"))
        XCTAssertTrue(MarketBreadthSource.poolCountURL(.limitDown, date: "2026-12-22")
            .contains("/getTopicDTPool?"))
    }

    func testQuotesURLShape() {
        let u = MarketBreadthSource.quotesURL
        XCTAssertTrue(u.contains("secids=1.000001,0.399001"))
        for f in ["f3", "f6", "f104", "f105", "f106"] { XCTAssertTrue(u.contains(f)) }
        XCTAssertTrue(u.contains("ulist.np/get"))
    }

    // MARK: - 派生指标

    private func snap(up: Int, down: Int, flat: Int,
                      zt: Int?, broken: Int?, dt: Int?) -> MarketBreadthSnapshot {
        MarketBreadthSnapshot(
            date: "2026-12-22", shChangePct: -0.58, szChangePct: 1.12,
            shAmount: 644_187_405_311.5, szAmount: 789_826_335_060.79,
            upCount: up, downCount: down, flatCount: flat,
            limitUpCount: zt, brokenCount: broken, limitDownCount: dt,
            fetchedAt: "2026-12-22T15:45:00")
    }

    func testDerivedValues() {
        let s = snap(up: 3160, down: 2032, flat: 100, zt: 31, broken: 29, dt: 23)
        XCTAssertEqual(s.totalAmount, 1_434_013_740_372.29, accuracy: 1e-2)
        XCTAssertEqual(s.totalStocks, 5292)
        XCTAssertEqual(s.upRatio, 3160.0 / 5292.0, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(s.sealRate), 31.0 / 60.0, accuracy: 1e-9)
        XCTAssertTrue(s.hasCounts)
    }

    func testSealRateAndRatioDegenerate() {
        // 池计数缺失 → 封板率 nil（不是 0）
        let s = snap(up: 0, down: 0, flat: 0, zt: nil, broken: nil, dt: nil)
        XCTAssertNil(s.sealRate)
        XCTAssertEqual(s.upRatio, 0)
        XCTAssertFalse(s.hasCounts)
        // 分母为 0 → nil
        let z = snap(up: 1, down: 1, flat: 0, zt: 0, broken: 0, dt: 0)
        XCTAssertNil(z.sealRate)
    }

    // MARK: - 建表 DDL（真的执行一遍）

    func testCreateSQLActuallyBuildsTheTable() throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(":memory:", &db), SQLITE_OK)
        let handle = try XCTUnwrap(db)
        defer { sqlite3_close(handle) }

        var errmsg: UnsafeMutablePointer<CChar>?
        XCTAssertEqual(sqlite3_exec(handle, MarketBreadthStore.createSQL, nil, nil, &errmsg), SQLITE_OK,
                       "createSQL 执行失败：\(errmsg.map { String(cString: $0) } ?? "?")")
        sqlite3_free(errmsg)

        var stmt: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(handle, "PRAGMA table_info(market_breadth)", -1, &stmt, nil),
                       SQLITE_OK)
        defer { sqlite3_finalize(stmt) }
        var cols: [String] = []
        var pkCols: [String] = []
        var notNull: Set<String> = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let name = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""
            cols.append(name)
            if sqlite3_column_int(stmt, 5) > 0 { pkCols.append(name) }
            if sqlite3_column_int(stmt, 3) > 0 { notNull.insert(name) }
        }
        XCTAssertEqual(cols, ["trade_date", "sh_change_pct", "sz_change_pct",
                              "sh_amount", "sz_amount", "up_count", "down_count", "flat_count",
                              "limit_up", "broken", "limit_down", "fetched_at"],
                       "列清单必须与 MarketBreadthStore 的读写键逐字对上")
        XCTAssertEqual(pkCols, ["trade_date"], "主键必须是交易日（一天一行，盘中覆盖）")
        // 三池家数允许 NULL（取不到 → nil，不折 0）
        XCTAssertFalse(notNull.contains("limit_up"))
        XCTAssertFalse(notNull.contains("broken"))
        XCTAssertFalse(notNull.contains("limit_down"))
        // 幂等
        XCTAssertEqual(sqlite3_exec(handle, MarketBreadthStore.createSQL, nil, nil, nil), SQLITE_OK)
    }
}