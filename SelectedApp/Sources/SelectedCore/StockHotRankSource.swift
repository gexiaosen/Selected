import Foundation

// MARK: - 个股热度排名（东财人气榜 + 同花顺热榜兜底，对齐爱盯盘）

/// 区间档位：近 30 天 / 近 90 天 / 全部（东财约 120 天，取最近 180 个交易日）
public enum StockHotRankRange: Int, CaseIterable, Sendable, Identifiable {
    case d30 = 30
    case d90 = 90
    case all = 180

    public var id: Int { rawValue }
    public var title: String {
        switch self {
        case .d30: return "近30天"
        case .d90: return "近90天"
        case .all: return "全部"
        }
    }
}

public enum StockHotRankSourceKind: String, Sendable, Equatable {
    case eastmoney
    case ths
    case none
}

public struct StockHotRankCurrent: Equatable, Sendable {
    public let rank: Int
    /// 正 = 排名上升（名次变小）；负 = 下降；nil = 源未给
    public let rankChange: Int?
    public let marketAllCount: Int?
    public let calcTime: String
}

public struct StockHotRankDay: Equatable, Sendable, Hashable, Identifiable {
    public var id: String { date }
    public let date: String
    public let rank: Int
}

public struct StockHotRankSnapshot: Equatable, Sendable {
    public let current: StockHotRankCurrent?
    /// 日期升序，约 120 个交易日
    public let history: [StockHotRankDay]
    public let source: StockHotRankSourceKind
    /// 同花顺兜底时的热度值与标签（东财源为 nil）
    public let fallbackHotValue: Double?
    public let fallbackTag: String?

    /// 按区间取最近 N 个交易日；「全部」取最近 180 条。
    public func history(for range: StockHotRankRange) -> [StockHotRankDay] {
        let n = max(0, range.rawValue)
        return n >= history.count ? history : Array(history.suffix(n))
    }
}

public enum StockHotRankSource {

    static let host = "https://emappdata.eastmoney.com"
    static let referer = "https://emappdata.eastmoney.com/"
    static let appId = "appId01"
    static let globalId = "786e4c21-70dc-435a-93bb-38"

    public static func currentURL() -> URL? { URL(string: host + "/stockrank/getCurrentLatest") }
    public static func historyURL() -> URL? { URL(string: host + "/stockrank/getHisList") }

    /// 6 位代码 → 东财人气榜代码（SH600519 / SZ000001 / BJ430047）
    public static func securityCode(_ code: String) -> String? {
        StockBoardSource.f10Code(code)
    }

    static func requestBody(code: String) -> [String: Any]? {
        guard let sec = securityCode(code) else { return nil }
        return ["appId": appId, "globalId": globalId, "srcSecurityCode": sec]
    }

    /// 拉取个股热度排名：东财人气榜当前 + 历史；当前失败时回退同花顺 1 小时热榜。
    public static func fetch(code: String) async -> StockHotRankSnapshot? {
        await DataSourceRegistry.timedAsync(.hotRank) {
            await fetchImpl(code: code)
        }
    }

    static func fetchImpl(code: String) async -> StockHotRankSnapshot? {
        guard let body = requestBody(code: code),
              let curURL = currentURL(), let hisURL = historyURL() else { return nil }
        var current: StockHotRankCurrent?
        var history: [StockHotRankDay] = []
        do {
            let data = try await HTTPFetch.postJSON(curURL, body: body, referer: referer)
            current = parseCurrent(data)
        } catch {
            current = nil
        }
        if current != nil {
            do {
                let data = try await HTTPFetch.postJSON(hisURL, body: body, referer: referer)
                history = parseHistory(data)
            } catch {
                history = []
            }
            return StockHotRankSnapshot(current: current, history: history, source: .eastmoney,
                                        fallbackHotValue: nil, fallbackTag: nil)
        }
        // 东财当前接口不可用 → 同花顺热榜兜底（仅当前排名，无历史曲线）
        let thsCode = code.filter { $0.isASCII && $0.isNumber }
        if let list = HotRankSource.fetchStocks(period: .hour) {
            let hit = list.first { item -> Bool in
                let c = item.code.filter { $0.isASCII && $0.isNumber }
                return c == thsCode || c.hasSuffix(thsCode) || thsCode.hasSuffix(c)
            }
            if let hit {
                let cur = StockHotRankCurrent(rank: hit.rank, rankChange: hit.rankChange,
                                              marketAllCount: nil, calcTime: "")
                return StockHotRankSnapshot(current: cur, history: [], source: .ths,
                                            fallbackHotValue: hit.hotValue,
                                            fallbackTag: hit.popularityTag)
            }
        }
        return nil
    }

    // MARK: - 解析（纯函数）

    public static func parseCurrent(_ data: Data) -> StockHotRankCurrent? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = json["data"] as? [String: Any],
              let rank = intValue(payload["rank"]), rank > 0 else { return nil }
        return StockHotRankCurrent(
            rank: rank,
            rankChange: intValue(payload["rankChange"]),
            marketAllCount: intValue(payload["marketAllCount"]),
            calcTime: stringValue(payload["calcTime"])
        )
    }

    public static func parseHistory(_ data: Data) -> [StockHotRankDay] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = json["data"] as? [[String: Any]] else { return [] }
        var seen = Set<String>()
        var out: [StockHotRankDay] = []
        for r in rows {
            let rawDate = stringValue(r["calcTime"])
            let date = rawDate.count >= 10 ? String(rawDate.prefix(10)) : rawDate
            guard date.count == 10, let rank = intValue(r["rank"]), rank > 0 else { continue }
            guard seen.insert(date).inserted else { continue }
            out.append(StockHotRankDay(date: date, rank: rank))
        }
        return out.sorted { $0.date < $1.date }
    }

    private static func stringValue(_ v: Any?) -> String {
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return ""
    }

    private static func intValue(_ v: Any?) -> Int? {
        if let i = v as? Int { return i }
        if let n = v as? NSNumber { return n.intValue }
        if let s = v as? String { return Int(s) }
        return nil
    }
}
