import Foundation

// MARK: - 龙虎榜（同花顺 dataapi）

/// 龙虎榜当日一条个股记录（可能同股多条：单日 / 3 日等不同上榜区间各一条）。
public struct LhbStock: Sendable, Identifiable, Hashable {
    public var id: String { "\(code)|\(rangeDays)|\(date)" }
    /// 上榜交易日 "yyyy-MM-dd"
    public let date: String
    public let code: String
    public let name: String
    /// 涨跌幅（%，如 -9.98）
    public let changePct: Double
    /// 龙虎榜买入额 / 卖出额 / 净额（元）
    public let buyValue: Double
    public let sellValue: Double
    public let netValue: Double
    /// 龙虎榜净额占成交额比（%）
    public let netRate: Double?
    /// 上榜区间（1 = 单日，3 = 3 日 …）
    public let rangeDays: Int
    /// 机构净额（元；源为 null = 未披露）
    public let orgNet: Double?
    /// 游资净额（元；源为 null = 未披露）
    public let hotMoneyNet: Double?
    /// 关联概念（最多取前几个展示）
    public let concepts: [String]
    /// 游资标签（同花顺 hot_money tag，如「T王买」「低位挖掘T」）
    public let tags: [String]
    /// 涨停原因（若同花顺在该记录上给出）
    public let limitReason: String?
    /// 人气排名（同花顺 hot_rank）
    public let hotRank: Int?

    /// 游资标签摘要（去重、保留顺序）
    public var tagText: String {
        var seen = Set<String>()
        return tags.filter { seen.insert($0).inserted }.joined(separator: " · ")
    }
}

/// 龙虎榜买卖席位（前五买入 / 前五卖出）。
public struct LhbSeat: Sendable, Hashable, Identifiable {
    /// 业务身份跟席位走，不跟名次或数组下标走；买卖额刷新时仍是同一行。
    public var id: String { branchID.isEmpty ? (fullName.isEmpty ? name : fullName) : branchID }
    public let rank: Int
    /// 展示名（优先同花顺简称）
    public let name: String
    /// 营业部全称（源 `name`，用于营业部查询联动；机构席位为空）
    public let fullName: String
    public let buyValue: Double
    public let sellValue: Double
    public let netValue: Double
    /// 游资别名（同花顺 hot_money，如「T王」「低位挖掘」）
    public let hotMoney: [String]
    /// 机构专用席位
    public let isInstitution: Bool
    /// 同花顺席位 id（用于营业部详情下钻）
    public let seatID: String
    /// 同花顺机构 id（营业部详情接口接受 org_id 或 id；机构席位可为空）
    public let orgID: String

    public var tagText: String { hotMoney.joined(separator: " · ") }
    /// 可用于营业部下钻的 id（优先机构 id）
    public var branchID: String { orgID.isEmpty ? seatID : orgID }
}

/// 龙虎榜某一档上榜区间（单日 / 3 日 / 10 日 / 30 日）的完整明细。
public struct LhbRangeDetail: Sendable, Identifiable, Hashable {
    public var id: String { "\(rangeDays)|\(startDate)|\(endDate)" }
    public let rangeDays: Int
    public let startDate: String
    public let endDate: String
    public let reasons: [String]
    public let buyValue: Double
    public let sellValue: Double
    public let netValue: Double
    public let netRate: Double?
    public let orgNet: Double?
    public let orgBuy: Double?
    public let orgSell: Double?
    public let hotMoneyNet: Double?
    public let changePct: Double?
    public let turnoverRate: Double?
    public let amount: Double?
    public let buyItems: [LhbSeat]
    public let sellItems: [LhbSeat]

    /// 档位名：单日 / 3日 / 10日 / 30日
    public var rangeTitle: String { rangeDays <= 1 ? "单日" : "\(rangeDays) 日" }
    /// 上榜原因摘要
    public var reasonText: String { reasons.isEmpty ? "—" : reasons.joined(separator: "；") }
}

/// 个股龙虎榜详情（某一天的全部上榜区间）。
public struct LhbDetail: Sendable {
    public let code: String
    public let name: String
    public let date: String
    public let concepts: [String]
    /// 按区间天数升序（单日优先）
    public let ranges: [LhbRangeDetail]

    /// 主展示档：最短区间（通常为单日；没有单日时为 3 日…）
    public var primary: LhbRangeDetail? { ranges.first }
}

/// 个股历史上榜日期（用于找最近一次上榜）。
public struct LhbHistoryItem: Sendable, Hashable {
    public let date: String
    public let rangeDays: Int
    public let type: String
    public let buyValue: Double
    public let sellValue: Double
}

public enum LhbSource {

    // MARK: 当日榜单

    /// 拉取某交易日龙虎榜列表（全部上榜记录）。空数组 = 当日无上榜（如尚未发布）；失败 nil。
    public static func fetchDay(date: String) -> [LhbStock]? {
        DataSourceRegistry.timed(.lhb) { fetchDayImpl(date: date) }
    }

    static func fetchDayImpl(date: String) -> [LhbStock]? {
        var collected: [LhbStock] = []
        var total = -1
        var page = 1
        while page <= 8 {
            guard let url = listURL(date: date, page: page),
                  let text = DataSources.httpGet(url, timeout: 12,
                                                 referer: DataSourceEndpoints.thsDataReferer),
                  let (rows, count) = parseListPage(text, date: date) else { return nil }
            total = count
            collected.append(contentsOf: rows)
            if collected.count >= count || rows.isEmpty { break }
            page += 1
        }
        guard total >= 0, collected.count >= total else { return nil }
        return collected.sorted {
            if $0.netValue != $1.netValue { return $0.netValue > $1.netValue }
            return $0.code < $1.code
        }
    }

    static func listURL(date: String, page: Int) -> String? {
        var c = URLComponents(string: DataSourceEndpoints.thsLhbList)
        c?.queryItems = [
            URLQueryItem(name: "module", value: "all"),
            URLQueryItem(name: "date", value: date),
            URLQueryItem(name: "page", value: String(page)),
            URLQueryItem(name: "size", value: "100"),
            URLQueryItem(name: "filter", value: ""),
            URLQueryItem(name: "order_null_greater", value: "1"),
        ]
        return c?.url?.absoluteString
    }

    /// 解析列表响应：返回（行, data.count）。`status_code != 0` / 缺 data → nil。
    /// - Parameter date: 请求日期（列表响应体不带 date，按请求日盖章）。
    static func parseListPage(_ text: String, date: String = "") -> ([LhbStock], Int)? {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let code = json["status_code"] as? Int, code != 0 { return nil }
        guard let d = json["data"] as? [String: Any] else { return nil }
        let count = intValue(d["count"]) ?? 0
        let items = d["items"] as? [[String: Any]] ?? []
        let responseDate = stringValue(d["date"])
        let stamp = date.isEmpty ? responseDate : date
        let rows = items.compactMap { parseStockItem($0, fallbackDate: stamp) }
        return (rows, count)
    }

    static func parseStockItem(_ item: [String: Any], fallbackDate: String = "") -> LhbStock? {
        let code = stringValue(item["stock_code"])
        guard !code.isEmpty else { return nil }
        let rangeDays = intValue(item["range_days"]) ?? 1
        let tags = parseTags(item["tags"])
        let concepts = (item["concept_list"] as? [[String: Any]] ?? [])
            .map { stringValue($0["name"]) }
            .filter { !$0.isEmpty }
        let change = doubleValue(item["change"]) ?? 0
        let netRate = doubleValue(item["net_rate"])
        let date = fallbackDate.isEmpty ? stringValue(item["date"]) : fallbackDate
        return LhbStock(
            date: date,
            code: code,
            name: stringValue(item["stock_name"]),
            changePct: change * 100,
            buyValue: doubleValue(item["buy_value"]) ?? 0,
            sellValue: doubleValue(item["sell_value"]) ?? 0,
            netValue: doubleValue(item["net_value"]) ?? 0,
            netRate: netRate.map { $0 * 100 },
            rangeDays: rangeDays,
            orgNet: doubleValue(item["org_net_value"]),
            hotMoneyNet: doubleValue(item["hot_money_net_value"]),
            concepts: concepts,
            tags: tags,
            limitReason: stringValue(item["limit_reason"]).isEmpty ? nil : stringValue(item["limit_reason"]),
            hotRank: intValue(item["hot_rank"])
        )
    }

    /// 同花顺 tags：[{type: "hot_money", name: "T王买"}, {type: "range", name: "3日"}] → 只取游资标签。
    static func parseTags(_ raw: Any?) -> [String] {
        guard let arr = raw as? [[String: Any]] else { return [] }
        var out: [String] = []
        var seen = Set<String>()
        for t in arr {
            let type = stringValue(t["type"])
            let name = stringValue(t["name"])
            guard type == "hot_money", !name.isEmpty, seen.insert(name).inserted else { continue }
            out.append(name)
        }
        return out
    }

    // MARK: 个股席位详情

    /// 某只票某天的龙虎榜席位明细（含单日 / 3 日 / 10 日 / 30 日各档）。
    public static func fetchDetail(code: String, date: String) -> LhbDetail? {
        DataSourceRegistry.timed(.lhb) { fetchDetailImpl(code: code, date: date) }
    }

    static func fetchDetailImpl(code: String, date: String) -> LhbDetail? {
        guard let url = infoURL(code: code, date: date),
              let text = DataSources.httpGet(url, timeout: 12,
                                             referer: DataSourceEndpoints.thsDataReferer) else { return nil }
        return parseInfo(text, code: code, date: date)
    }

    static func infoURL(code: String, date: String) -> String? {
        var c = URLComponents(string: DataSourceEndpoints.thsLhbInfo)
        c?.queryItems = [
            URLQueryItem(name: "code", value: code),
            URLQueryItem(name: "date", value: date),
        ]
        return c?.url?.absoluteString
    }

    /// 解析 info 响应。`details.one / three / ten / thirty` 四档，只取非空档并按时长升序。
    static func parseInfo(_ text: String, code: String, date: String) -> LhbDetail? {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let sc = json["status_code"] as? Int, sc != 0 { return nil }
        guard let d = json["data"] as? [String: Any] else { return nil }
        let details = d["details"] as? [String: Any] ?? [:]
        let order: [(String, Int)] = [("one", 1), ("three", 3), ("ten", 10), ("thirty", 30)]
        var ranges: [LhbRangeDetail] = []
        for (key, fallbackDays) in order {
            let arr = details[key] as? [[String: Any]] ?? []
            for raw in arr {
                if let r = parseRange(raw, fallbackDays: fallbackDays) { ranges.append(r) }
            }
        }
        if ranges.isEmpty { return nil }
        ranges.sort { $0.rangeDays < $1.rangeDays }
        let concepts = (d["concept_list"] as? [[String: Any]] ?? [])
            .map { stringValue($0["name"]) }
            .filter { !$0.isEmpty }
        let name = stringValue(d["stock_name"])
        return LhbDetail(code: code, name: name, date: date, concepts: concepts, ranges: ranges)
    }

    static func parseRange(_ raw: [String: Any], fallbackDays: Int) -> LhbRangeDetail? {
        let rangeDays = intValue(raw["range_type"]) ?? fallbackDays
        let reasons = (raw["reason"] as? [[String: Any]] ?? [])
            .map { stringValue($0["content"]) }
            .filter { !$0.isEmpty }
        let buyItems = (raw["buy_items"] as? [[String: Any]] ?? []).compactMap { parseSeat($0) }
        let sellItems = (raw["sell_items"] as? [[String: Any]] ?? []).compactMap { parseSeat($0) }
        let change = doubleValue(raw["change"])
        let turnover = doubleValue(raw["turnover_rate"])
        let netRate = doubleValue(raw["stock_net_rate"])
        return LhbRangeDetail(
            rangeDays: rangeDays,
            startDate: stringValue(raw["start_date"]),
            endDate: stringValue(raw["end_date"]),
            reasons: reasons,
            buyValue: doubleValue(raw["buy_value"]) ?? 0,
            sellValue: doubleValue(raw["sell_value"]) ?? 0,
            netValue: doubleValue(raw["net_value"]) ?? 0,
            netRate: netRate.map { $0 * 100 },
            orgNet: doubleValue(raw["org_net_value"]),
            orgBuy: doubleValue(raw["org_buy_value"]),
            orgSell: doubleValue(raw["org_sell_value"]),
            hotMoneyNet: doubleValue(raw["hot_money_net_value"]),
            changePct: change.map { $0 * 100 },
            turnoverRate: turnover.map { $0 * 100 },
            amount: doubleValue(raw["amount"]),
            buyItems: buyItems,
            sellItems: sellItems
        )
    }

    static func parseSeat(_ raw: [String: Any]) -> LhbSeat? {
        let short = stringValue(raw["short_name"])
        let full = stringValue(raw["name"])
        let name = short.isEmpty ? full : short
        guard !name.isEmpty else { return nil }
        let hot = (raw["hot_money"] as? [[String: Any]] ?? [])
            .map { stringValue($0["name"]) }
            .filter { !$0.isEmpty }
        let isInst = name.contains("机构专用") || stringValue(raw["id"]) == "JGZY"
        return LhbSeat(
            rank: intValue(raw["rank_value"]) ?? 0,
            name: name,
            fullName: full,
            buyValue: doubleValue(raw["buy_value"]) ?? 0,
            sellValue: doubleValue(raw["sell_value"]) ?? 0,
            netValue: doubleValue(raw["net_value"]) ?? 0,
            hotMoney: hot,
            isInstitution: isInst,
            seatID: stringValue(raw["id"]).trimmingCharacters(in: .whitespacesAndNewlines),
            orgID: stringValue(raw["org_id"]).trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    // MARK: 历史上榜

    /// 个股历史上榜日期（升序）。失败 nil。
    public static func fetchHistoryDates(code: String) -> [LhbHistoryItem]? {
        DataSourceRegistry.timed(.lhb) { fetchHistoryDatesImpl(code: code) }
    }

    static func fetchHistoryDatesImpl(code: String) -> [LhbHistoryItem]? {
        var c = URLComponents(string: DataSourceEndpoints.thsLhbHistoryDates)
        c?.queryItems = [URLQueryItem(name: "code", value: code)]
        guard let url = c?.url?.absoluteString,
              let text = DataSources.httpGet(url, timeout: 12,
                                             referer: DataSourceEndpoints.thsDataReferer) else { return nil }
        return parseHistoryDates(text)
    }

    static func parseHistoryDates(_ text: String) -> [LhbHistoryItem]? {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let sc = json["status_code"] as? Int, sc != 0 { return nil }
        guard let arr = json["data"] as? [[String: Any]] else { return nil }
        let rows = arr.compactMap { raw -> LhbHistoryItem? in
            let d = stringValue(raw["date"])
            guard !d.isEmpty else { return nil }
            return LhbHistoryItem(
                date: d,
                rangeDays: intValue(raw["range_days"]) ?? 1,
                type: stringValue(raw["type"]),
                buyValue: doubleValue(raw["buy_value"]) ?? 0,
                sellValue: doubleValue(raw["sell_value"]) ?? 0
            )
        }
        return rows.sorted { $0.date < $1.date }
    }

    /// 个股最近一次上榜明细：先取历史上榜日期里最新的一天，再拉当天席位。
    public static func fetchLatestDetail(code: String) -> LhbDetail? {
        guard let history = fetchHistoryDates(code: code),
              let latest = history.last?.date else { return nil }
        return fetchDetail(code: code, date: latest)
    }

    // MARK: JSON 标量容错

    private static func stringValue(_ v: Any?) -> String {
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return ""
    }

    private static func doubleValue(_ v: Any?) -> Double? {
        if let d = v as? Double { return d }
        if let i = v as? Int { return Double(i) }
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String { return Double(s) }
        return nil
    }

    private static func intValue(_ v: Any?) -> Int? {
        if let i = v as? Int { return i }
        if let d = v as? Double { return Int(d) }
        if let n = v as? NSNumber { return n.intValue }
        if let s = v as? String { return Int(s) }
        return nil
    }
}