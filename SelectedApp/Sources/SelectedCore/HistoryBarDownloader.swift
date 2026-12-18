import Foundation

/// 历史日K缓存下载（供指标快照计算使用）。
///
/// 只负责批量下载个股日K与指数日K到 `history.sqlite3`（可断点续传、可取消），
/// 不再包含历史回放/策略重算逻辑。
public enum HistoryBarDownloader {

    /// 下载起始日。东财最早只给到约 2022-01-04，给个更早的日期让它自己截断。
    public static let defaultBeg = "2020-01-01"

    /// 指数符号（交易日历的唯一来源）。必须下载它，否则指标快照无法判断历史库新鲜度。
    public static let indexSymbols = ["sh000001"]

    /// 默认并发。
    public static let defaultConcurrency = 6

    /// 失败码最多记多少个（诊断用，不无限增长）。
    public static let maxRecordedFailures = 20

    public struct DownloadReport: Equatable, Sendable {
        /// 本次**实际发出请求**的票数（已覆盖的已剔除）
        public var requested = 0
        /// 已按该窗口请求过 → 跳过（断点续传省下的）
        public var skipped = 0
        public var succeeded = 0
        /// 请求成功但**一根 bar 都没有**（退市 / 停牌 / 代码无效 / 网络失败 —— 这两种无法区分）
        public var noData = 0
        /// 落库抛错的
        public var failed = 0
        /// 实际写入的行数
        public var bars = 0
        /// 被 `shouldStop` 提前中断（**批粒度**）
        public var stopped = false
        public var elapsedSec: Double = 0
        /// 前 `maxRecordedFailures` 个问题代码
        public var problems: [String] = []

        public var summary: String {
            let head = "请求 \(requested) 只（跳过已缓存 \(skipped)）→ 成功 \(succeeded)"
                + " / 无数据 \(noData) / 失败 \(failed)，写入 \(bars) 行"
            let t = String(format: "耗时 %.1fs", elapsedSec)
            return stopped ? "\(head)，\(t)｜「已中断」（可重跑续传）" : "\(head)，\(t)"
        }
    }

    /// 批量下载个股日K（**可断点续传**）。
    ///
    /// 续传判据：`bar_coverage[code].covers(beg:end:)` —— 已按同一窗口请求过的票直接跳过。
    /// 返回 0 根的票不记 `bar_coverage`（下次会重试）。
    /// `shouldStop` 只在**批**粒度生效。
    /// - Parameter onProgress: `(已完成, 总数)`，**可能从多个线程并发调用**。
    @discardableResult
    public static func downloadBars(codes: [String], beg: String, end: String,
                                    concurrency: Int = defaultConcurrency,
                                    shouldStop: (@Sendable () -> Bool)? = nil,
                                    onProgress: (@Sendable (Int, Int) -> Void)? = nil) -> DownloadReport {
        let t0 = Date().timeIntervalSince1970

        let cov = HistoryBarStore.coverage()
        var seen = Set<String>()
        var picked: [String] = []
        var skipped = 0
        for c in codes where !c.isEmpty {
            guard seen.insert(c).inserted else { continue }
            if let k = cov[c], k.covers(beg: beg, end: end) {
                skipped += 1
                continue
            }
            picked.append(c)
        }
        let todo = picked
        let total = todo.count
        guard total > 0 else {
            var r = DownloadReport()
            r.skipped = skipped
            r.elapsedSec = Date().timeIntervalSince1970 - t0
            return r
        }

        let stamp = ChinaTime.stamp()
        let batchCount = max(1, min(max(1, concurrency), total))
        let per = (total + batchCount - 1) / batchCount
        let acc = DownloadAccumulator()
        acc.seed(skipped: skipped, requested: total)

        DispatchQueue.concurrentPerform(iterations: batchCount) { bi in
            let lo = bi * per
            let hi = min(total, lo + per)
            guard lo < hi else { return }
            for i in lo..<hi {
                if shouldStop?() == true {
                    acc.markStopped()
                    return
                }
                let code = todo[i]
                let bars = HistoryBarsSource.fetch(code, beg: beg, end: end)
                var saved = 0
                var problem: String?
                do {
                    saved = try HistoryBarStore.save(bars)
                    if saved > 0 {
                        try HistoryBarStore.markCoverage(code: code, reqBeg: beg, reqEnd: end,
                                                         bars: saved, at: stamp)
                    }
                } catch {
                    problem = "\(code): \(error)"
                }
                let d = acc.record(code: code, saved: saved, problem: problem)
                onProgress?(d, total)
                if acc.trippedEmpty {
                    acc.markStopped()
                    return
                }
            }
        }

        var report = acc.snapshot
        report.elapsedSec = Date().timeIntervalSince1970 - t0
        return report
    }

    /// 下载指数日K（**串行**，只有一两个符号）。
    @discardableResult
    public static func downloadIndex(symbols: [String] = indexSymbols,
                                     beg: String, end: String) -> DownloadReport {
        let t0 = Date().timeIntervalSince1970
        var report = DownloadReport()
        let cov = HistoryBarStore.coverage()
        let stamp = ChinaTime.stamp()
        for sym in symbols where !sym.isEmpty {
            if let k = cov[sym], k.covers(beg: beg, end: end) {
                report.skipped += 1
                continue
            }
            report.requested += 1
            let bars = HistoryBarsSource.fetchIndex(sym, beg: beg, end: end)
            do {
                let saved = try HistoryBarStore.saveIndex(bars)
                if saved > 0 {
                    try HistoryBarStore.markCoverage(code: sym, reqBeg: beg, reqEnd: end,
                                                     bars: saved, at: stamp)
                    report.succeeded += 1
                    report.bars += saved
                } else {
                    report.noData += 1
                    record(&report, sym)
                }
            } catch {
                report.failed += 1
                record(&report, "\(sym): \(error)")
            }
        }
        report.elapsedSec = Date().timeIntervalSince1970 - t0
        return report
    }

    private static func record(_ report: inout DownloadReport, _ item: String) {
        if report.problems.count < maxRecordedFailures { report.problems.append(item) }
    }

    private final class DownloadAccumulator: @unchecked Sendable {
        private let lock = NSLock()
        private var report = DownloadReport()
        private var done = 0

        func seed(skipped: Int, requested: Int) {
            lock.lock(); defer { lock.unlock() }
            report.skipped = skipped
            report.requested = requested
        }

        func markStopped() {
            lock.lock(); defer { lock.unlock() }
            report.stopped = true
        }

        func record(code: String, saved: Int, problem: String?) -> Int {
            lock.lock(); defer { lock.unlock() }
            if let p = problem {
                report.failed += 1
                append(p)
            } else if saved == 0 {
                report.noData += 1
                append(code)
            } else {
                report.succeeded += 1
                report.bars += saved
            }
            if saved == 0 {
                consecutiveEmpty += 1
                if consecutiveEmpty >= Self.emptyStreakLimit {
                    trippedEmpty = true
                    append("连续 \(Self.emptyStreakLimit) 只都取不到任何 bar ⇒ 判定数据源整体不可用，"
                           + "提前收工（继续打下去会把出口 IP 打进限流名单）")
                }
            } else {
                consecutiveEmpty = 0
            }
            done += 1
            return done
        }

        static let emptyStreakLimit = 60
        private var consecutiveEmpty = 0
        private(set) var trippedEmpty = false

        private func append(_ item: String) {
            if report.problems.count < maxRecordedFailures { report.problems.append(item) }
        }

        var snapshot: DownloadReport {
            lock.lock(); defer { lock.unlock() }
            return report
        }
    }
}