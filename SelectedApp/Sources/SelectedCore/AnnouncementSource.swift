import Foundation

// MARK: - 个股公告（东财公告中心）

/// 一条个股公告。
public struct StockAnnouncement: Sendable, Hashable, Identifiable {
    public var id: String { artCode }
    public let artCode: String
    public let title: String
    /// 公告日期 "yyyy-MM-dd"（东财 `notice_date`）
    public let date: String
    /// 披露时间 "yyyy-MM-dd HH:mm"（东财 `display_time` 截到分钟；可能为空）
    public let displayTime: String
    /// 公告分类（`columns[0].column_name`，如 "其他" / "半年报"）
    public let category: String
    /// 东财公告详情页链接
    public let url: String
}

public enum AnnouncementSource {

    public static func url(code: String, pageSize: Int = 12, pageIndex: Int = 1) -> String? {
        let digits = StockQuotes.digits(code)
        guard digits.count >= 6 else { return nil }
        var c = URLComponents(string: DataSourceEndpoints.eastmoneyAnnouncement)
        c?.queryItems = [
            URLQueryItem(name: "sr", value: "-1"),
            URLQueryItem(name: "page_size", value: String(pageSize)),
            URLQueryItem(name: "page_index", value: String(pageIndex)),
            URLQueryItem(name: "ann_type", value: "A"),
            URLQueryItem(name: "stock_list", value: digits),
        ]
        return c?.url?.absoluteString
    }

    /// 拉取某只股票最新公告。失败 nil；成功但无公告返回空数组。
    public static func fetch(code: String, pageSize: Int = 12) -> [StockAnnouncement]? {
        DataSourceRegistry.timed(.announcement) { fetchImpl(code: code, pageSize: pageSize) }
    }

    static func fetchImpl(code: String, pageSize: Int) -> [StockAnnouncement]? {
        let digits = StockQuotes.digits(code)
        guard let url = url(code: digits, pageSize: pageSize),
              let text = DataSources.httpGet(url, timeout: 12,
                                             referer: DataSourceEndpoints.eastmoneyDataCenterReferer) else { return nil }
        return parse(text, stockCode: digits)
    }

    public static func parse(_ text: String, stockCode: String = "") -> [StockAnnouncement]? {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let success = json["success"] as? Bool, !success { return nil }
        guard let d = json["data"] as? [String: Any],
              let list = d["list"] as? [[String: Any]] else { return nil }
        var seen = Set<String>()
        var out: [StockAnnouncement] = []
        for raw in list {
            guard let item = parseItem(raw, stockCode: stockCode),
                  seen.insert(item.artCode).inserted else { continue }
            out.append(item)
        }
        return out
    }

    static func parseItem(_ raw: [String: Any], stockCode: String) -> StockAnnouncement? {
        let artCode = stringValue(raw["art_code"])
        let title = stringValue(raw["title_ch"])
        let fallbackTitle = stringValue(raw["title"])
        let finalTitle = title.isEmpty ? fallbackTitle : title
        guard !artCode.isEmpty, !finalTitle.isEmpty else { return nil }
        let noticeDate = stringValue(raw["notice_date"])
        let displayRaw = stringValue(raw["display_time"])
        let displayTime = String(displayRaw.prefix(16))
        let dateFromNotice = String(noticeDate.prefix(10))
        let dateFromDisplay = String(displayRaw.prefix(10))
        let date = dateFromNotice.isEmpty ? dateFromDisplay : dateFromNotice
        guard !date.isEmpty else { return nil }
        let columns = raw["columns"] as? [[String: Any]] ?? []
        let category = columns.map { stringValue($0["column_name"]) }.first { !$0.isEmpty } ?? ""
        let code = stockCode.isEmpty ? firstCode(raw) : stockCode
        let link = "https://data.eastmoney.com/notices/detail/\(code)/\(artCode).html"
        return StockAnnouncement(
            artCode: artCode,
            title: finalTitle,
            date: date,
            displayTime: displayTime,
            category: category,
            url: link
        )
    }

    private static func firstCode(_ raw: [String: Any]) -> String {
        let codes = raw["codes"] as? [[String: Any]] ?? []
        for c in codes {
            let s = stringValue(c["stock_code"])
            if !s.isEmpty { return s }
        }
        return ""
    }

    private static func stringValue(_ v: Any?) -> String {
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return ""
    }
}