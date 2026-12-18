import Foundation
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// SQLite 只读直读层 —— UI 读取为毫秒级。
/// 数据目录解析唯一实现见 `DataDirectory.resolve()`：
/// env SELECTED_DATA_DIR → 打包模式 ~/Library/Application Support/Selected → 开发模式 <工程>/data
///
/// ## ⚠ 连接纪律（编译期契约）
///
/// 每个实例持有一条 sqlite 连接，而 Apple 系统 libsqlite3 是 **multi-thread 模式
/// （非 serialized）** —— 同一条连接被多个线程并发使用**直接 SIGSEGV**。因此：
///
///   · **主线程**：用 `shared`（`@MainActor` 隔离）—— 后台代码**连拿都拿不到它**，
///     引用即编译失败，不依赖"记得别用"这句注释。
///   · **后台**：用 `makeIndependent()` 新建一条自己的连接（或调用自带连接的入口）。
///   · 内部 `NSLock` 只保护 `db` / `dirPath` **句柄本身**的读写，**不**代理整个语句执行。
///
/// ⚠ 本类**不标 `@unchecked Sendable`**：标了的话，`let r = SQLiteReader.shared`
///   再 `Task.detached { r.queryRaw(...) }` 就能编译过 —— 跨线程复用同一连接
///   （已知 SIGSEGV 形态）在编译期拦不住。不标之后：把实例传进 `Task.detached`
///   是编译错误；`makeIndependent()` 的实例不需要 Sendable（调用点是同一表达式内
///   创建 + 使用，不跨 `await`）；`shared` 是 `@MainActor` 隔离的静态属性，也不需要。
///
/// ⚠ 不采用"给实例读方法加 `@MainActor`"的修法：那会废掉后台路径 ——
///   `makeIndependent()` 的实例正是给 `Task.detached` 用的，方法不能 MainActor 隔离。
///   同一类型无法同时满足两侧 ⇒ 只能靠"不 Sendable"来分。
final public class SQLiteReader: DataConnection {

    /// 主线程专用的共享连接 —— `@MainActor` **就是这条契约本身**（见类注释）。
    @MainActor public static let shared = SQLiteReader("SQLiteReader.shared")

    /// 后台读库用：新建一条**独立连接**。
    ///
    /// 契约：返回的实例（及其连接）必须**只由一个执行域使用** —— 不要跨线程共享、
    /// 不要长期缓存后从多处并发调用；用完即释放最省心（开连接是毫秒级）。
    /// 需要在后台跑多次查询时，在**那个**后台域里建一个实例复用，而不是拿 `shared`。
    /// ⚠ 实例名不带编号：同一个后台域里可能先后造多条，日志靠**时刻**分辨即可，
    ///   带自增编号会让 `registeredNames` 这种诊断集合每次运行都不同（测试没法钉）。
    public nonisolated static func makeIndependent() -> SQLiteReader { SQLiteReader("SQLiteReader.independent") }

    private let lock = NSLock()
    private var db: OpaquePointer?
    private var dirPath: String?
    /// 实例名：`shared` 与每一条 `makeIndependent()` 造的短命连接在日志里要分得开
    private let instanceName: String

    private init(_ name: String) {
        self.instanceName = name
        // ⚠ 登记 ⇒ 换库时这条连接一定被放掉（含后台扫描临时造的独立连接）。
        DataConnections.register(self)
    }

    // MARK: - DataConnection

    /// 释放动作 = `invalidate()`（放连接 **且** 清掉 `dirPath` 缓存 ——
    /// 只放连接不清缓存的话，下次仍按**旧目录**重开，换库等于没换）。
    public func releaseConnection() { invalidate() }
    public var connectionName: String { instanceName }

    // MARK: - 库完整性自检

    /// 生产库完整性自检（`PRAGMA quick_check`）。
    ///
    /// 为什么要有：`~/Library/Application Support/Selected/selected.sqlite3`
    /// 是**唯一不可再生资产**（每次打包只做 tar.gz 滚动归档）。若库损坏，UI 侧表现为
    /// "页面全空"，很容易被误读成"今天还没扫描"，而不是"库坏了"。这里主动探测并
    /// 给出可操作提示（去哪个目录找归档），把"静默空"变成"明确故障"。
    ///
    /// ⚠ **实现契约（改前必读）**：
    ///   1. 本方法会被**后台线程**调用（Store.refresh 启动时 detached），**绝不能复用
    ///      共享连接 `db`** —— 单个连接跨线程并发使用直接 SIGSEGV。共享连接仅限主线程。
    ///      此处开**一次性独立连接**：WAL 支持多连接并发，与主线程读、引擎写互不干扰。
    ///      ⚠ 后台调用写法：`SQLiteReader.makeIndependent().integrityIssue()`
    ///      —— 不能写 `SQLiteReader.shared.integrityIssue()`（后台引用不过编译）。
    ///   2. 也绝不能在方法内先拿 `lock` 再调 `open()`：NSLock 不可重入，open() 内部
    ///      拿同一把锁 → 主线程自我死锁（"App 打开一直转圈"）。
    public func integrityIssue() -> String? {
        guard let dir = dataDirPath(),
              FileManager.default.fileExists(atPath: dir + "/selected.sqlite3") else {
            return nil   // 无库（首装/未扫描）不是损坏，不误报
        }
        var handle: OpaquePointer?
        guard sqlite3_open_v2(dir + "/selected.sqlite3", &handle, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK,
              let db = handle else {
            // ⚠ 打开失败也必须关（2026-10-16 审查 B2）：`sqlite3_open_v2` 失败时**仍可能已分配
            //   句柄**（"文件存在但无法打开"一类尤其如此），原写法直接 return 就是每次自检
            //   泄漏一个 `sqlite3*` + 一个 fd。同项目其他四处打开点都遵循"失败即关"。
            if let h = handle { sqlite3_close(h) }
            return "数据库无法打开（可能被占用或文件损坏）"
        }

        defer { sqlite3_close(db) }
        // 与 open() 同理由用 READWRITE：WAL 残留 shm 需要写权限恢复，query_only 保证不产生任何写入
        sqlite3_busy_timeout(db, 30_000)   // 自检不该因为一次撞锁就误报"库损坏"
        sqlite3_exec(db, "PRAGMA query_only = ON", nil, nil, nil)
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA quick_check(1)", -1, &stmt, nil) == SQLITE_OK else {
            return "数据库自检失败（无法执行完整性检查）"
        }
        defer { sqlite3_finalize(stmt) }
        if sqlite3_step(stmt) == SQLITE_ROW,
           let c = sqlite3_column_text(stmt, 0) {
            let msg = String(cString: c)
            if msg.lowercased() != "ok" {
                return "数据库完整性异常：\(msg)"
            }
        }
        return nil
    }

    /// 数据目录（供"打开归档目录"等提示使用）
    public var dataDir: String {
        lock.lock(); defer { lock.unlock() }
        return dirPath ?? resolveDirUnlocked()
    }

    // MARK: - 路径解析

    /// 无锁路径解析（绝不在持锁状态下调用任何会拿锁的方法）。
    /// 数据目录解析 —— 唯一实现见 `DataDirectory.resolve()`
    private func resolveDirUnlocked() -> String { DataDirectory.resolve() }

    public func dataDirPath() -> String? {
        lock.lock(); defer { lock.unlock() }
        if let d = dirPath { return d }
        let resolved = resolveDirUnlocked()
        dirPath = resolved
        return resolved
    }

    /// 关闭并清空缓存的连接与数据目录 —— 导入/迁移换了库、或改了 SELECTED_DATA_DIR 后调用。
    /// 不这样做的话，缓存的连接会一直读旧 inode 直到重启。
    /// 沿用本类既有锁策略（共享连接仅主线程用，调用方在主线程回调里）。
    public func invalidate() {
        lock.lock(); defer { lock.unlock() }
        if let handle = db { sqlite3_close(handle) }
        db = nil
        dirPath = nil
    }

    public func dataDirURL() -> URL? {
        dataDirPath().map { URL(fileURLWithPath: $0) }
    }

    private func open() -> OpaquePointer? {
        lock.lock(); defer { lock.unlock() }
        if db != nil { return db }
        // 锁内直接用缓存/无锁解析，绝不调用 dataDirPath()（NSLock 不可重入）
        let dir = dirPath ?? {
            let r = resolveDirUnlocked()
            dirPath = r
            return r
        }()
        guard FileManager.default.fileExists(atPath: dir + "/selected.sqlite3") else { return nil }
        var handle: OpaquePointer?
        // 必须以 READWRITE 打开（再用 query_only 禁写）：
        // 引擎写 WAL、主文件是旧快照；若 shm 索引失效（引擎服务被 SIGTERM 后残留），
        // READONLY 连接无权重建 shm → 静默回退只读主文件 → 读到旧数据（打开看板全空的根因）。
        // READWRITE 可创建/恢复 shm 正常读 WAL；query_only 确保连接不产生任何写入
        if sqlite3_open_v2(dir + "/selected.sqlite3", &handle, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK,
           let h = handle {
            // 撞锁时等待而非立刻失败：不设 busy_timeout 时，WAL 恢复或 checkpoint
            // 期间 prepare/step 会立刻返回 SQLITE_BUSY，而 `query` 对失败是
            // `return []` → 界面静默空页，且没有任何报错可查。
            sqlite3_busy_timeout(h, 30_000)
            sqlite3_exec(h, "PRAGMA query_only = ON", nil, nil, nil)
            db = h
            return db
        }
        // ⚠ 必须先关掉 RW 那次尝试留下的句柄（2026-10-16 审查 B2）：
        //   `sqlite3_open_v2` **失败时也可能已分配句柄**，而原写法把同一个 `&handle`
        //   直接交给下一次 READONLY 尝试 —— 指针被覆写，上一个连接与它的 fd
        //   就**永远关不掉**（只读卷/权限异常环境下每次取数都泄漏一个）。
        if let h = handle { sqlite3_close(h) }
        handle = nil
        // 兜底：文件只读权限时退回 READONLY（老行为）
        if sqlite3_open_v2(dir + "/selected.sqlite3", &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
           let h = handle {
            sqlite3_busy_timeout(h, 30_000)   // 同上：撞锁等待，不静默返回空
            db = h
            return db
        }
        sqlite3_close(handle)
        return nil
    }

    // MARK: - 查询基础

    /// 只读查询入口（内部/诊断/测试用）。
    /// 用途之一：验证写连接（SQLiteWriter）提交的数据对只读层**立即可见**
    /// —— WAL 模式下每个语句都是新读事务，不需要 invalidate 连接。
    public func queryRaw(_ sql: String, _ params: [Any] = []) -> [[String: Any]] {
        query(sql, params)
    }

    /// 最近的数据源日志（新鲜度徽章用）：按 `ts` 倒序取最近 `limit` 条。
    ///
    /// ⚠ 只取 3 列（`ts` / `source` / `event`）—— `detail` 最长 500 字符，
    /// 徽章用不到它，取回来只是白白搬运。
    /// `ts` 是 ISO 文本（`yyyy-MM-dd'T'HH:mm:ss`，上海时区），字典序即时序，
    /// 故 `ORDER BY ts DESC` 与 `idx_dsl_ts` 索引一致，不需要额外排序。
    public func dataSourceLogs(limit: Int = 400) -> [[String: Any]] {
        query("SELECT ts, source, event FROM data_source_logs ORDER BY ts DESC LIMIT ?",
              [max(1, limit)])
    }

    /// 表是否存在。
    ///
    /// ⚠ 为什么需要：`query` 在「表不存在」时返回**空数组**，与「表存在但没数据」
    ///   **完全无法区分** —— 诊断界面要给出「老库未迁移，去跑数据迁移」这种**可操作**提示，
    ///   就必须能分辨这两种空。
    /// ⚠ 只查 `sqlite_master` 的表名，不开事务、不缓存（每次调用一次 `sqlite_master` 查询，
    ///   开销可忽略；这个接口只在「打开诊断页」时用）。
    public func hasTable(_ name: String) -> Bool {
        guard let db = open() else { return false }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db,
              "SELECT 1 FROM sqlite_master WHERE type='table' AND name=? LIMIT 1",
              -1, &stmt, nil) == SQLITE_OK, let stmt else { return false }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, name, -1, SQLITE_TRANSIENT)
        return sqlite3_step(stmt) == SQLITE_ROW
    }

    /// 数据源日志的**带明细**版本（诊断界面用）。
    ///
    /// ⚠ 与上面 `dataSourceLogs(limit:)` 的区别：那处**只取 3 列**（给新鲜度徽章，
    ///   刻意不搬 `detail` 免得白搬 500 字 × 400 行）；这里**要 `detail`**，
    ///   因为诊断的全部价值就在那一行字。
    /// ⇒ 两条查询**故意并存**，不改既有那条（改它会让徽章白白搬 20 万字）。
    public func dataSourceLogDetails(limit: Int = 200) -> [[String: Any]] {
        query("""
            SELECT id, ts, source, event, substr(detail, 1, 500) AS detail
            FROM data_source_logs ORDER BY id DESC LIMIT ?
            """, [max(1, limit)])
    }

    private func query(_ sql: String, _ params: [Any] = []) -> [[String: Any]] {
        guard let db = open() else { return [] }
        var stmt: OpaquePointer?
        // ⚠ prepare 失败不能静默 `return []`（2026-10-16 审查 B2）：
        //   `[]` 与"今天确实没有数据"在界面上**完全同形**（页面显示空态、零报错），
        //   而最常见的触发原因是 Swift-only 列/表没建成（`DBBootstrap` 的补建
        //   按设计不阻断启动）。同族的另外三处实现
        //   （`ReadOnlyConnection` / `HistoryBarStore` / `SQLiteWriter`）都会记错误原因，
        //   这里补齐 —— 失败可见才有得可查。
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) != SQLITE_OK {
            let msg = sqlite3_errmsg(db).map { String(cString: $0) } ?? "?"
            NSLog("[ERROR] DB prepare 失败: %@ | SQL: %@", msg, String(sql.prefix(120)))
            return []
        }
        defer { sqlite3_finalize(stmt) }

        for (i, p) in params.enumerated() {
            let idx = Int32(i + 1)
            // ⚠ 分支顺序**刻意保持**：`Int` 会桥接到 `NSNumber`、`Bool` 也会，
            //   调换顺序会改变已有类型的绑定路径（例如大整数被当 Double 丢精度）。
            //   未识别的类型**不能静默不绑定**（占位符保持 NULL → 查询返回空却不报错，
            //   极难排查），也不能用 `assertionFailure`（Release 下是空操作）——
            //   兜底必须留可检索日志。
            if let s = p as? String {
                sqlite3_bind_text(stmt, idx, s, -1, SQLITE_TRANSIENT)
            } else if let n = p as? Int {
                sqlite3_bind_int64(stmt, idx, Int64(n))
            } else if let d = p as? Double {
                sqlite3_bind_double(stmt, idx, d)
            } else if let b = p as? Bool {
                sqlite3_bind_int64(stmt, idx, b ? 1 : 0)
            } else if let n = p as? Int64 {
                sqlite3_bind_int64(stmt, idx, n)
            } else if let n = p as? Int32 {
                sqlite3_bind_int64(stmt, idx, Int64(n))
            } else if let f = p as? Float {
                sqlite3_bind_double(stmt, idx, Double(f))
            } else {
                NSLog("[NOTICE] SQLiteReader.query 不支持的参数类型 %@"
                      + "（占位符 %d 保持 NULL，查询结果可能为空）",
                      String(describing: type(of: p)), idx)
            }
        }
        var rows: [[String: Any]] = []
        var rc = SQLITE_OK
        while true {
            rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { break }        // 正常结束（没有更多行）
            if rc != SQLITE_ROW {
                // ⚠ step 中途失败 → **丢弃已取到的部分行**：
                //   把"出错"当"正常结尾"、返回半截结果且无报错是危险的，丢弃 = 安全方向。
                NSLog("[ERROR] SQLiteReader.query step 失败 rc=%d → 丢弃已取的 %d 行（不回半截）",
                      rc, rows.count)
                return []
            }
            var row: [String: Any] = [:]
            let colCount = sqlite3_column_count(stmt)
            for i in 0..<colCount {
                let name = String(cString: sqlite3_column_name(stmt, i))
                switch sqlite3_column_type(stmt, i) {
                case SQLITE_INTEGER: row[name] = Int(sqlite3_column_int64(stmt, i))
                case SQLITE_FLOAT: row[name] = Double(sqlite3_column_double(stmt, i))
                case SQLITE_TEXT:
                    // ⚠ 判 nil：TEXT 列在 OOM 等边界下可能返回 NULL 指针，
                    // 裸解引用会崩（而这一层崩了表现是"整个 App 挂掉"，极难归因到某次查询）。
                    row[name] = sqlite3_column_text(stmt, i).map { String(cString: $0) } ?? ""
                case SQLITE_NULL: continue   // 不塞 NSNull：NSNull 非 nil，会让 `?? 0`
                                             // 与 `as? Int` 双双失效 → 该字段在 UI 上空白、
                                             // 甚至整只标的被静默过滤掉
                default: continue
                }
            }
            rows.append(row)
        }
        return rows
    }

    private func parseJSON(_ raw: Any?) -> Any? {
        guard let s = raw as? String, !s.isEmpty else { return nil }
        guard let data = s.data(using: .utf8) else { return nil }
        // ⚠ 解析失败要留痕（2026-10-16 审查 B2）：原先是裸 `try?` → nil →
        //   上层 `jdict()/jarray()` 折成 `[:]`/`[]` —— 于是"整列 payload 坏了"
        //   与"这行本来没有明细"在界面上同形（分数正常显示、深度信息卡空白、零日志）。
        //   最常见成因是列里写进了非法 JSON（如 `inf`/`nan`），已在上游堵住，
        //   这里补最后一道可见性。只记前 80 字符，避免把整份持仓明细灌进系统日志。
        guard let obj = try? JSONSerialization.jsonObject(with: data) else {
            NSLog("[ERROR] DB *_json 列解析失败（前 80 字符）: %@", String(s.prefix(80)))
            return nil
        }
        return obj
    }

    private func jarray(_ raw: Any?) -> Any { parseJSON(raw) ?? [] }
    private func jdict(_ raw: Any?) -> Any { parseJSON(raw) ?? [:] }

    // MARK: - 有数据的日期（供级联选择器）

    /// 有数据的日期 → 标记（供级联日期选择器使用）。
    /// 合并剩余功能各自的数据日期：板块热度 / 涨停统计 / 情绪 / 指标快照 / ETF 轮动。
    public func availableDays() -> [String: Int] {
        var days: [String: Int] = [:]
        func mark(_ sql: String) {
            for r in query(sql) {
                if let d = r["d"] as? String, d.count == 10 { days[d] = 1 }
            }
        }
        mark("SELECT DISTINCT trade_date AS d FROM board_heat")
        mark("SELECT DISTINCT trade_date AS d FROM limit_up_pool")
        mark("SELECT DISTINCT trade_date AS d FROM zt_sentiment")
        mark("SELECT DISTINCT trade_date AS d FROM indicator_snapshots")
        mark("SELECT DISTINCT date AS d FROM rot_signals")
        return days
    }

    // MARK: - 自选股（watch 模块）

    /// 自选列表（含分组与手动持仓信息）
    public func watchlist() -> [JSONValue] {
        let rows = query(
            "SELECT code, name, added_at, group_id, is_holding, cost_price, shares "
            + "FROM watchlist ORDER BY added_at")
        return rows.map { JSONValue([
            "code": $0["code"] ?? "", "name": $0["name"] ?? "",
            "added_at": $0["added_at"] ?? "",
            "group_id": $0["group_id"] ?? 1,
            "is_holding": $0["is_holding"] ?? 0,
            "cost_price": $0["cost_price"] ?? 0, "shares": $0["shares"] ?? 0,
        ]) }
    }

    /// 自选分组列表（含每组股票数/持仓数；默认组排最前）
    ///
    /// ⚠ **默认组（id=1）= 「所有分组的去重总量」视图**：
    ///   计数直接取 `watchlist` 全表（一只票一行 ⇒ 天然去重），**不数归属表里 `group_id=1` 的行**。
    ///   这样"从默认组复制到/移动到别的组"都不会让默认组的数掉下来。
    public func watchGroups() -> [JSONValue] {
        // ⚠ 非默认组计数按**归属表**：一只股票可以同时在多个分组，
        //   而 `watchlist.group_id` 只存**主分组**（归属里最小的那个）。
        //   若仍按 `group_id` 统计，"复制到分组"出来的票在目标分组里
        //   会**列表有它、胶囊计数却是 0**。
        let byMembership =
            "SELECT g.id, g.name, "
            + "(CASE WHEN g.id=1 THEN (SELECT COUNT(*) FROM watchlist) "
            + "        ELSE (SELECT COUNT(*) FROM watch_group_members m WHERE m.group_id=g.id) END) AS stock_count, "
            + "(CASE WHEN g.id=1 THEN (SELECT COUNT(*) FROM watchlist WHERE is_holding=1) "
            + "        ELSE (SELECT COUNT(*) FROM watch_group_members m JOIN watchlist w ON w.code=m.code "
            + "              WHERE m.group_id=g.id AND w.is_holding=1) END) AS holding_count "
            + "FROM watch_groups g ORDER BY (g.id=1) DESC, g.id ASC"
        // ⚠ 降级：归属表由 `DBBootstrap.ensureSwiftOnlySchema` 建好并灌数据，
        //   但那条路径失败时**只 NSLog**（不改 `ensureReady` 的返回值）。
        //   真出现那种情况，上面那条 SQL 会报错 → `query` 返回 `[]` → **整排胶囊全空**
        //   （看起来像"自选全丢了"）。宁可计数少算，也要回落到旧口径把分组显示出来。
        let legacy =
            "SELECT g.id, g.name, "
            + "(CASE WHEN g.id=1 THEN (SELECT COUNT(*) FROM watchlist) "
            + "        ELSE (SELECT COUNT(*) FROM watchlist w WHERE w.group_id=g.id) END) AS stock_count, "
            + "(CASE WHEN g.id=1 THEN (SELECT COUNT(*) FROM watchlist WHERE is_holding=1) "
            + "        ELSE (SELECT COUNT(*) FROM watchlist w WHERE w.group_id=g.id AND w.is_holding=1) END) AS holding_count "
            + "FROM watch_groups g ORDER BY (g.id=1) DESC, g.id ASC"
        var rows = query(byMembership)
        if rows.isEmpty { rows = query(legacy) }
        return rows.map { JSONValue([
            "id": $0["id"] ?? 0, "name": $0["name"] ?? "",
            "stock_count": $0["stock_count"] ?? 0,
            "holding_count": $0["holding_count"] ?? 0,
        ]) }
    }

    /// 证券列表（securities 表缓存，个股搜索用）。
    ///
    /// 与取数层共用 `securities` 表（写入见 SecuritiesCache，写入前必经 clean_name，
    /// 故这里不再清洗 NUL 名称）。表不存在（老库未建库/迁移）或表为空时返回 []。
    public func stockList() -> [JSONValue] {
        query("SELECT code, name FROM securities ORDER BY code").map { row in
            JSONValue(["code": row["code"] ?? "", "name": row["name"] ?? ""])
        }
    }
}

// MARK: - 实时行情（URLSession 直连）

public enum LiveQuotes {
    private static let gbk: String.Encoding = {
        let cf = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        return String.Encoding(rawValue: cf)
    }()

    /// ⚠ 失败重试 1 次再放弃：偶发限流/超时会让看板「3 日趋势 / 连跌检测」整块缺失
    ///   且界面无提示（腾讯这类瞬时故障多为"立即重试即成功"）；两次之间稍停，避免踩限流窗口。
    private static func retryOnce<T>(_ work: () async -> T?) async -> T? {
        for attempt in 0..<2 {
            if let r = await work() { return r }
            if attempt == 0 { try? await Task.sleep(for: .milliseconds(300)) }
        }
        return nil
    }

    /// 上证指数实时行情
    public static func fetchIndex(symbol: String = "sh000001") async -> JSONValue? {
        await Self.retryOnce {
            guard let url = URL(string: DataSourceEndpoints.tencentQuotes + symbol) else { return nil }
            var req = URLRequest(url: url, timeoutInterval: 8)
            req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36", forHTTPHeaderField: "User-Agent")
            do {
                let data = try await HTTPFetch.get(req)
                guard let text = String(data: data, encoding: gbk),
                      let payload = text.components(separatedBy: "=\"").last?
                        .trimmingCharacters(in: CharacterSet(charactersIn: "\";\n\r"))
                else { return nil }
                let f = payload.split(separator: "~", omittingEmptySubsequences: false).map(String.init)
                guard f.count > 40, let price = Double(f[3]), price > 0 else { return nil }
                return JSONValue([
                    "price": price,
                    "pre_close": Double(f[4]) ?? 0,
                    "change_pct": Double(f[32]) ?? 0,
                    "high": Double(f[33]) ?? 0,
                    "low": Double(f[34]) ?? 0,
                ])
            } catch {
                // ⚠ 失败不能无痕（"指数一直不动"要能排障），但只 NSLog：
                //   **不写 `data_source_logs`** —— 本函数 60s 轮询一次，写库会淹掉诊断页。
                //   UI 上不提示是有意的：顶栏有时间戳可看出"多久没更新"，
                //   60s 一次的抖动提示只会变噪声。
                NSLog("[NOTICE] 实时指数抓取失败（保留旧值，60s 后重试）：%@", String(describing: error))
                return nil
            }
        }
    }

    /// 腾讯日K**单行**解析：取出「非今日」那一行的收盘价；不适用返回 `nil`。
    ///
    /// `day` 行的形态是 `[date, open, close, high, low, volume]`。
    ///
    /// ⚠ **必须先校验行长度**：任一行字段数 < 3（接口改版 / 半截响应 / 空行）即越界
    ///   trap，而 Swift 数组越界**不可 catch**（用户只能重启）；本函数被看板与大盘灯
    ///   调用，崩溃点在解析外部数据处。
    /// ⚠ 抽成**纯函数**是为了能被 `swift test` 覆盖（「短行不崩」用例）：
    ///   内联在 `for` 循环里的话，把守卫删掉**没有任何测试会变红**。
    static func klineRowClose(_ row: [Any], today: String) -> Double? {
        guard row.count >= 3,
              let date = row[0] as? String, date != today,
              let close = Double(String(describing: row[2])), close > 0 else { return nil }
        return close
    }

    /// 最近 3 个完成交易日的上证涨跌幅（腾讯日K，天然排除周末/节假日；不含今天）
    /// 返回 "前日+0.20% 昨日+0.28%"（与引擎 sh_3d_trend 文案同格式）
    public static func fetch3DayTrend() async -> String? {
        // ⚠ 失败重试 1 次再放弃（同 `retryOnce`，看板路径不可静默缺失）
        await Self.retryOnce {
            guard let url = URL(string: DataSourceEndpoints.tencentKLine + "?param=sh000001,day,,,7,qfq") else { return nil }
            var req = URLRequest(url: url, timeoutInterval: 8)
            req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36", forHTTPHeaderField: "User-Agent")
            do {
                let data = try await HTTPFetch.get(req)
                guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let d = json["data"] as? [String: Any],
                      let idx = d["sh000001"] as? [String: Any],
                      let day = idx["day"] as? [[Any]] else { return nil }
                let f = ChinaTime.dayFormatter
                let today = f.string(from: Date())
                // day 行: [date, open, close, high, low, volume]
                var closes: [Double] = []
                for row in day {
                    // 解析走纯函数 `klineRowClose`（行长度校验在那里，被「短行不崩」测试钉住）。
                    if let close = Self.klineRowClose(row, today: today) { closes.append(close) }
                }
                guard closes.count >= 4 else { return nil }
                let t = Array(closes.suffix(4))   // t0 基准 + 最近 3 个完成交易日
                let c2 = (t[2] / t[1] - 1) * 100   // 前日
                let c3 = (t[3] / t[2] - 1) * 100   // 昨日
                return String(format: "前日%+.2f%% 昨日%+.2f%%", c2, c3)
            } catch {
                return nil
            }
        }
    }

    /// 最近完成交易日的上证涨跌幅序列（不含今日，从最近到最远），如 [昨日, 前日, 大前日, …]
    /// 供看板"实时灯"判定：结合今日实时涨跌推算盘中连续下跌天数
    public static func fetchRecentDiffs() async -> [Double]? {
        // ⚠ 失败重试 1 次再放弃（同 `retryOnce`，连跌检测不可静默缺失）
        await Self.retryOnce {
            guard let url = URL(string: DataSourceEndpoints.tencentKLine + "?param=sh000001,day,,,8,qfq") else { return nil }
            var req = URLRequest(url: url, timeoutInterval: 8)
            req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36", forHTTPHeaderField: "User-Agent")
            do {
                let data = try await HTTPFetch.get(req)
                guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let d = json["data"] as? [String: Any],
                      let idx = d["sh000001"] as? [String: Any],
                      let day = idx["day"] as? [[Any]] else { return nil }
                let f = ChinaTime.dayFormatter
                let today = f.string(from: Date())
                var closes: [Double] = []
                for row in day {
                    if let close = Self.klineRowClose(row, today: today) { closes.append(close) }
                }
                guard closes.count >= 5 else { return nil }
                let t = Array(closes.suffix(5))          // t0 基准 + 最近 4 个完成交易日
                var diffs: [Double] = []
                for i in stride(from: t.count - 1, through: 1, by: -1) {
                    diffs.append((t[i] / t[i - 1] - 1) * 100)
                }
                return diffs                            // [昨日, 前日, …]
            } catch {
                return nil
            }
        }
    }
}
