import XCTest
@testable import SelectedCore

/// `DBBootstrap` / 写路径自愈的回归测试（2026-12-16）
///
/// 背景：其他机器全新下载使用时报「自选写入失败：数据库不存在（…/selected.sqlite3）—— 尚未初始化」。
/// 锁定三条契约：
/// ① 库文件不在时，**任意写操作**先走 `DBBootstrap.ensureReady()` 自愈建库，再写入成功；
/// ② 建库失败（目录不可写）必须带出真实原因，不能只剩一句"尚未初始化"；
/// ③ 失败**不缓存**：权限恢复后同一进程的下一次写直接成功（不能自锁到 `close()`）；
/// ④ `ReadOnlyConnection` 也不再把「数据库不存在」当永久失败，库建好后同一连接可自愈。
///
/// ⚠ 用 XCTest（与 `HistoryReplayJobTests` 同）：用例串行跑，避免与 Swift Testing
///    并发改 `SELECTED_DATA_DIR` + 共享单例 `SQLiteWriter.shared` 互踩。
final class DBBootstrapTests: XCTestCase {

    private var savedDataDir: String?
    private var tempRoot: String = ""

    override func setUp() {
        super.setUp()
        savedDataDir = ProcessInfo.processInfo.environment["SELECTED_DATA_DIR"]
        tempRoot = NSTemporaryDirectory() + "SelectedDBBootstrapTests-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: tempRoot, withIntermediateDirectories: true)
        SQLiteWriter.shared.close()
        DataConnections.closeAll()
    }

    override func tearDown() {
        SQLiteWriter.shared.close()
        DataConnections.closeAll()
        if let old = savedDataDir { setenv("SELECTED_DATA_DIR", old, 1) } else { unsetenv("SELECTED_DATA_DIR") }
        // 用例可能改过目录权限（模拟不可写）
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tempRoot)
        if !tempRoot.isEmpty { try? FileManager.default.removeItem(atPath: tempRoot) }
        super.tearDown()
    }

    /// ① 全新目录（库与目录都不存在）不显式调 ensureReady，直接写 → 自动建库并写入成功
    func testWriterSelfHealsMissingDatabase() throws {
        let dir = tempRoot + "/Selected"
        setenv("SELECTED_DATA_DIR", dir, 1)
        let dbPath = dir + "/selected.sqlite3"
        XCTAssertFalse(FileManager.default.fileExists(atPath: dbPath))

        try SQLiteWriter.shared.write { tx in
            try tx.execute("INSERT INTO meta(key, value) VALUES(?, ?)", ["bootstrap_probe", "ok"])
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: dbPath), "写路径应先自愈建库")
        XCTAssertNil(DBBootstrap.lastError, "自愈成功不应残留 lastError")
        let rows = try SQLiteWriter.shared.write { tx in
            try tx.query("SELECT value FROM meta WHERE key = ?", ["bootstrap_probe"])
        }
        XCTAssertEqual(rows.first?["value"] as? String, "ok")
    }

    /// ②③ 目录不可写 → 报错带真实原因；权限恢复后同一进程（不 close）再写直接成功
    func testBootstrapFailureSurfacesCauseAndRecoversAfterPermissionRestored() throws {
        let dir = tempRoot + "/Selected"
        setenv("SELECTED_DATA_DIR", dir, 1)
        // 父目录对当前用户只读 → 建子目录必失败
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: tempRoot)

        XCTAssertThrowsError(try SQLiteWriter.shared.write { tx in
            try tx.execute("INSERT INTO meta(key, value) VALUES(?, ?)", ["probe", "x"])
        }) { error in
            let msg = error.localizedDescription
            XCTAssertTrue(msg.contains("自动建库失败"), "应提示自动建库失败：\(msg)")
            XCTAssertTrue(msg.contains("数据目录不可写"), "应带出建库的真实原因：\(msg)")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir + "/selected.sqlite3"))

        // 权限恢复 → 不调 close()，下一次写必须直接成功（失败不缓存）
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tempRoot)
        try SQLiteWriter.shared.write { tx in
            try tx.execute("INSERT INTO meta(key, value) VALUES(?, ?)", ["probe", "x"])
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir + "/selected.sqlite3"))
        XCTAssertNil(DBBootstrap.lastError, "自愈成功后 lastError 应归 nil")
    }

    /// ④ 只读连接在库不存在后，库建好即可自愈（不再永久 latch「数据库不存在」）
    func testReadOnlyConnectionRetriesAfterDatabaseAppears() throws {
        let dir = tempRoot + "/Selected"
        setenv("SELECTED_DATA_DIR", dir, 1)
        let conn = ReadOnlyConnection(label: "DBBootstrapTests-RO", pathProvider: { dir })
        XCTAssertTrue(conn.queryRows("SELECT 1 AS v").isEmpty)
        XCTAssertFalse(conn.isOpen, "库不存在时应返回空且未打开")

        XCTAssertNil(DBBootstrap.ensureReady(), "建库应成功")
        let rows = conn.queryRows("SELECT 1 AS v")
        XCTAssertEqual(rows.first?["v"] as? Int, 1, "建库后同一连接应能重试连上")
        XCTAssertTrue(conn.isOpen)
        conn.close()
    }
}