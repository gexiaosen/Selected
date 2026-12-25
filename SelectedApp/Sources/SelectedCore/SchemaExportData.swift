import Foundation

// ⚠ 本文件是**自动生成的数据源**，但生成之后它就是**单一事实来源**：
//   · 改库结构 / 元数据 → 改这里 → 跑 `SelectedApp/Tools/export_schema.swift`
//     重新生成 `engine/params/db_schema_export.json`
//   · `swift test` 的 `SchemaExportTests` 会断言"重新生成的结果与仓内文件逐字节相同"
//
// ⚠ 键序 = 插入序（Python dict 保序）⇒ 必须用 `[(String, PyVal)]`，不能换成字典。

public enum SchemaExportData {

    /// `engine/params/db_schema_export.json`（建表脚本 + 增量迁移 + 版本水位）
    ///
    /// 仅保留当前仍在用的基础表；旧尾盘策略的遗留表（scan_rounds / picks / predicts /
    /// reviews / param_versions 等）不再建表，老库里的残留由 `DBBootstrap.dropLegacyStrategyTables`
    /// 在启动时清掉。
    public static let dbSchema: PyVal = .obj([
        ("schema_version", .int(16)),
        ("schema_sql", .str(
            "\n"
            + "CREATE TABLE IF NOT EXISTS meta(\n"
            + "  key TEXT PRIMARY KEY, value TEXT\n"
            + ");\n"
            + "\n"
            + "-- 交易日与大盘环境\n"
            + "CREATE TABLE IF NOT EXISTS trading_days(\n"
            + "  date TEXT PRIMARY KEY,\n"
            + "  is_trading INTEGER,\n"
            + "  sh_price REAL, sh_change_pct REAL, sh_amplitude REAL,\n"
            + "  up_count INTEGER, down_count INTEGER, flat_count INTEGER,\n"
            + "  sh_ok INTEGER, ratio_ok INTEGER,\n"
            + "  sh_3d_trend TEXT, sh_consecutive_decline INTEGER, sh_3d_decline_count INTEGER,\n"
            + "  sh_d1 REAL, sh_d2 REAL,\n"
            + "  updated_at TEXT\n"
            + ");\n"
            + "\n"
            + "-- 数据源事件日志（可观测）\n"
            + "CREATE TABLE IF NOT EXISTS data_source_logs(\n"
            + "  id INTEGER PRIMARY KEY AUTOINCREMENT,\n"
            + "  ts TEXT, source TEXT, event TEXT, detail TEXT\n"
            + ");\n"
            + "CREATE INDEX IF NOT EXISTS idx_dsl_ts ON data_source_logs(ts);\n"
            + "\n"
            + "-- 自选分组（watch 模块）；id=1 为默认组（首次初始化自动创建）\n"
            + "CREATE TABLE IF NOT EXISTS watch_groups(\n"
            + "  id INTEGER PRIMARY KEY AUTOINCREMENT,\n"
            + "  name TEXT NOT NULL UNIQUE,\n"
            + "  created_at TEXT NOT NULL\n"
            + ");\n"
            + "\n"
            + "-- 自选股列表（watch 模块）；is_holding/cost_price/shares 为用户手动持仓（仅 UI 盈亏显示）\n"
            + "CREATE TABLE IF NOT EXISTS watchlist(\n"
            + "  code TEXT PRIMARY KEY,\n"
            + "  name TEXT,\n"
            + "  added_at TEXT NOT NULL,\n"
            + "  group_id INTEGER DEFAULT 1,\n"
            + "  is_holding INTEGER DEFAULT 0,\n"
            + "  cost_price REAL,\n"
            + "  shares REAL\n"
            + ");\n"
            + "\n"
            + "-- 证券主列表缓存（A 股）；cache_date：整表替换式写入（刷新即 DELETE + INSERT），\n"
            + "-- 故同批行的日期必然一致。\n"
            + "CREATE TABLE IF NOT EXISTS securities(\n"
            + "  code TEXT PRIMARY KEY,\n"
            + "  name TEXT,\n"
            + "  market INTEGER,\n"
            + "  cache_date TEXT\n"
            + ");\n"
            + "\n"
            + "-- 场内基金列表缓存（ETF/LOF/封闭式；自选页「搜索添加」按名称模糊匹配用）\n"
            + "-- 为什么独立成表：`securities` 是 A 股主列表，混入场内基金会把不同品种混在一起；\n"
            + "-- 基金只用于自选页搜索/加自选，与 A 股主列表隔离。\n"
            + "-- kind：etf / lof / close（来源节点），便于按类型筛选与排障。\n"
            + "CREATE TABLE IF NOT EXISTS funds(\n"
            + "  code TEXT PRIMARY KEY,\n"
            + "  name TEXT,\n"
            + "  market INTEGER,\n"
            + "  kind TEXT,\n"
            + "  cache_date TEXT\n"
            + ");\n"
            + "\n"
            + "-- 港股列表缓存（自选页「搜索添加」按名称模糊匹配港股用；2026-09-20）\n"
            + "-- 为什么独立成表：港股是**另一个市场的股票**，与 A 股主列表、场内基金（market/kind 语义）\n"
            + "-- 都不同源；只服务自选页搜索/加自选（行情走腾讯 hk 前缀）。\n"
            + "CREATE TABLE IF NOT EXISTS hk_list(\n"
            + "  code TEXT PRIMARY KEY,\n"
            + "  name TEXT,\n"
            + "  cache_date TEXT\n"
            + ");\n"
            + "")),
        ("migration_sql", .arr([
            .str("ALTER TABLE watchlist ADD COLUMN group_id INTEGER DEFAULT 1"),
            .str("ALTER TABLE watchlist ADD COLUMN is_holding INTEGER DEFAULT 0"),
            .str("ALTER TABLE watchlist ADD COLUMN cost_price REAL"),
            .str("ALTER TABLE watchlist ADD COLUMN shares REAL"),
            .str("ALTER TABLE trading_days ADD COLUMN flat_count INTEGER DEFAULT 0"),
            // 个股参数覆盖已删除（2026-10-15）：个股调优已下线。DROP 幂等，老库启动即清。
            .str("DROP TABLE IF EXISTS stock_param_overrides")
        ]))
    ])

}