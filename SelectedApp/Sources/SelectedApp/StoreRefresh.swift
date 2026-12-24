import Foundation
import SwiftUI
import Observation
import SelectedCore

/// 全局状态（v2 架构）：
/// - 读操作：SQLiteReader 直读（毫秒级）
/// - 写操作：全部原生（后台线程执行，不阻塞 UI）；失败就直接报错，不静默换引擎
/// - 全局查看日期 viewDate：所有页面联动；历史模式（viewDate ≠ 今天）禁用写操作
extension Store {
    // MARK: - 直读刷新（同步，毫秒级）
    //
    // ⚠ 实测维持现状：按本函数的同一顺序逐条计时（生产库量级），全部读**稳态合计 < 一帧预算**，
    //   且本函数只在启动/落库后/看板出现时调，不是每帧或定时跑
    //   ⇒ **不做后台化**（那需要 Core Store 全面 Sendable 化，风险大于收益）。

    /// 按 viewDate 刷新全部页面数据
    func refresh() {
        lastRefreshAt = Date()
        // 建库/迁移错误对账（每次 refresh 都做，不只首次）：
        //   · DBBootstrap.lastError 非空 → 页顶横幅（dbBootstrap），库不可用/结构不完整必须显式报错
        //   · 之后写路径自愈成功（权限恢复/目录可写）→ lastError 归 nil，横幅自动撤下
        if let bootErr = DBBootstrap.lastError {
            let msg = "数据库初始化失败：\(bootErr)"
            if self.lastError != msg || self.lastErrorKey != "dbBootstrap" {
                self.lastError = msg
                self.lastErrorKey = "dbBootstrap"
            }
        } else if self.lastErrorKey == "dbBootstrap" {
            self.lastError = nil
            self.lastErrorKey = nil
        }
        // 库完整性自检：只做一次（quick_check 只读）。**后台线程跑**：
        // 生产库是唯一不可再生资产 —— 损坏时 UI 表现为"页面全空"，极易被误读成
        // "今天还没扫描"，故主动探测并给出恢复线索。
        // 不放主线程：quick_check 随库增长可能变慢，主线程只承担毫秒级直读，启动必须秒开。
        if !dbIntegrityChecked {
            dbIntegrityChecked = true
            Task.detached(priority: .utility) { [weak self] in
                // ⚠ 后台用**独立连接**：`SQLiteReader.shared` 已 `@MainActor` 隔离，
                // 后台引用不过编译 —— 这正是那条契约的编译期形态。
                let issue = SQLiteReader.makeIndependent().integrityIssue()
                await MainActor.run {
                    guard let self, let issue else { return }
                    self.lastError = "\(issue)｜请用项目备份目录下的 Selected-backups/data-*.tar.gz 恢复"
                    self.lastErrorKey = "dbIntegrity"
                }
            }
        }
        // 先刷新数据日期集合，供跨午夜跟随与状态条使用
        dayMeta = reader.availableDays()
        // 数据源新鲜度（⑲）：参照系取 `dayMeta` 观察到的交易日，**必须在 dayMeta 之后**算
        refreshSourceFreshness()
        // 未手动选日期：看板进入过 → 跟随当天（周末回落最近数据日），否则跟随最新交易日
        if !userPinnedDate {
            viewDate = dashboardFollowsToday ? dashboardDefaultDate : latestDataDate
        }
        let d = viewDate

        // 板块热度 / 昨涨停表现（同为按日直读，毫秒级）
        loadBoardHeat()
        // ETF 轮动：只读摘要（rot_signals 小表）；覆盖统计 / 最新收盘会扫 32 万行 rot_bars，
        // 留给 ETF 轮动页按需调 loadEtfRotationDetails()，不进全局 refresh 主线程路径。
        loadEtfRotationSummary()
        // 指标快照：库级新鲜度三件套（毫秒级，只读不抓）
        loadIndicatorSnapshot()

        // 实时指数：首次拉取或距上次超过 60s 则刷新
        let needRefresh = liveIndex == nil
            || (liveIndexFetchedAt.map { Date().timeIntervalSince($0) > 60 } ?? true)
        if needRefresh {
            fetchLiveIndexInBackground()
        }
        // 实时灯：已有实时涨跌时刷新（未拉取完成时由 fetch 成功后兜底）
        computeRealtimeLight()
    }

    /// 只重算数据源新鲜度（盘中行情池写入成功心跳后调用，轻量直读）。
    func refreshSourceFreshness() {
        let observedDays = DataFreshness.observedDays(dayMeta)
        let ref = DataFreshness.reference(observedDays)
        sourceFreshness = DataFreshness.derive(rows: reader.dataSourceLogs(),
                                               latest: ref.latest, previous: ref.previous)
    }

    /// 后台拉取看板四指数（一次腾讯批量请求）。拉到才覆盖，失败保留旧值不闪空。
    ///
    /// ⚠ 始终额外带上 `sh000001`：盘中实时灯 / 3 日趋势仍以上证为口径，
    ///   用户把上证取消勾选后这两块不能失去数据源。
    func fetchLiveIndexInBackground() {
        // ⚠ 预览模式抑制网络拉取（#Preview 只渲染已落库数据）
        guard !previewMode else { return }
        guard !isHistorical else { return }
        guard !liveIndexFetching else { return }
        var symbols = DashboardPrefs.shared.displayedSymbols
        if !symbols.contains("sh000001") { symbols.insert("sh000001", at: 0) }
        liveIndexFetching = true
        Task { [weak self] in
            let quotes = await QuoteAPI.indexes(symbols)
            await MainActor.run {
                guard let self else { return }
                self.liveIndexFetching = false
                guard !quotes.isEmpty else { return }
                // 只覆盖本批拿到的 symbol；失败的那只保留旧值（不闪空）
                for (symbol, q) in quotes { self.liveIndexQuotes[symbol] = q }
                if let sh = quotes["sh000001"] ?? quotes["sh000001".lowercased()] {
                    self.liveIndex = JSONValue([
                        "price": sh.currentPrice,
                        "pre_close": sh.previousClose,
                        "change_pct": sh.changePercent,
                        "high": sh.highPrice,
                        "low": sh.lowPrice,
                    ])
                }
                self.liveIndexFetchedAt = Date()
                self.refreshSourceFreshness()
                self.computeRealtimeLight(force: true)
            }
        }
    }

    /// 强制刷新实时指数（绕过 60s 缓存；看板页每次出现时调用，保证打开即最新）
    func forceRefreshLiveIndex() {
        guard !isHistorical else { return }
        fetchLiveIndexInBackground()
    }

}
