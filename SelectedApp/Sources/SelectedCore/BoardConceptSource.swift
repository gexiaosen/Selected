import Foundation

/// 概念板块全量排行（东财 clist `fs=m:90+t:3`，与行业板块同字段口径）。
///
/// 复用 `BoardHeatSource.parse`，保证行结构与既有板块热度页一致；
/// 概念板块约 570+ 个，按 `fid=f12` 稳定分页（每页 100，最多 12 页）并走全局限速。
public enum BoardConceptSource {

    static let host = DataSourceEndpoints.eastmoneyPush2Delay2
    static let referer = DataSourceEndpoints.eastmoneyReferer
    static let fs = "m:90+t:3"
    static let fields = "f12,f14,f2,f3,f6,f8,f20,f62,f104,f105,f106,f128,f140,f141"
    static let pageSize = 100
    static let maxPages = 12
    static let pageAttempts = 3
    /// 概念板块数下界（实测 576 左右；拦住筛选条件写错 / 整批异常）
    public static let minBoards = 300

    public static let failureScope = host + "/api/qt/clist/get?fs=" + fs

    public static func url(page: Int) -> String {
        host + "/api/qt/clist/get?pn=\(page)&pz=\(pageSize)&po=1&np=1&fltt=2&invt=2"
            + "&fid=f12&fs=\(fs)&fields=\(fields)"
    }

    static func fetchPage(_ page: Int, expected: Int, collected: Int)
        -> (rows: [BoardHeatPoint], total: Int)? {
        for attempt in 0..<pageAttempts {
            if let text = DataSources.httpGet(url(page: page), referer: referer) {
                let r = BoardHeatSource.parse(text, date: DataSources.runDate())
                let suspiciousEmpty = r.rows.isEmpty && expected > 0 && collected < expected
                if !suspiciousEmpty { return r }
            }
            if attempt < pageAttempts - 1 {
                Thread.sleep(forTimeInterval: 0.8 * Double(attempt + 1))
            }
        }
        return nil
    }

    /// 抓取全部概念板块；`nil` = 失败（首页无数据 / 条数不足 / 分页被截断）。
    public static func fetchAll() -> [BoardHeatPoint]? {
        DataSourceRegistry.timed(.boardHeat) { fetchAllImpl() }
    }

    static func fetchAllImpl() -> [BoardHeatPoint]? {
        var collected: [BoardHeatPoint] = []
        var seen = Set<String>()
        var expected = -1
        for page in 1...maxPages {
            guard let (rows, total) = fetchPage(page, expected: expected,
                                                collected: collected.count) else {
                if page == 1 {
                    DataSources.logDataSource("boardconcept", "http_failed",
                                              "首页无数据（已重试 \(pageAttempts) 次）")
                    return nil
                }
                break
            }
            DataSources.throttleAfterNetwork()
            if page == 1 {
                expected = total
                if total <= 0 {
                    DataSources.logDataSource("boardconcept", "empty", "首页 total=\(total)")
                    return nil
                }
            }
            if rows.isEmpty { break }
            for r in rows where seen.insert(r.boardCode).inserted { collected.append(r) }
            if collected.count >= expected { break }
        }
        guard !collected.isEmpty else { return nil }
        if collected.count < minBoards {
            let why = "只取到 \(collected.count) 个概念板块（下界 \(minBoards)）"
            DataSources.logDataSource("boardconcept", "below_min", "\(why) → 丢弃")
            DataSources.recordFetchFailure(url(page: 1), why)
            return nil
        }
        if expected > 0 && collected.count < expected {
            let why = "只取到 \(collected.count)/\(expected) 个概念板块（源返回被截断）"
            DataSources.logDataSource("boardconcept", "incomplete", "\(why) → 丢弃")
            DataSources.recordFetchFailure(url(page: 1), why)
            return nil
        }
        return collected
    }
}
