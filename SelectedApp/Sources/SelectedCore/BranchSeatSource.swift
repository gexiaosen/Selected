import Foundation

// MARK: - 龙虎榜营业部（同花顺 fuyao）

/// 营业部搜索命中。
public struct BranchSeatHit: Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    public let orgId: String

    public var displayName: String { name }
}

/// 营业部基本信息（`basic_info`）。
public struct BranchSeatInfo: Sendable, Equatable {
    public let id: String
    /// 源给出的全称（`sales_dept_info.full_name`），缺失时退到 `name`
    public let name: String
    /// 源简称（`sales_dept_info.name`）
    public let shortName: String
    public let orgId: String
    /// 近期上榜成交额（元；源可能不给）
    public let tradeAmount: Double?
    /// 净额（元；源可能缺省）
    public let netAmount: Double?
    /// 近一段时间上榜次数
    public let deptCount: Int?
    /// 关联个股（`stock_info`，源可能为 null）
    public let stockName: String?
    public let stockBoards: String?

    public var displayName: String { name.isEmpty ? shortName : name }
}

/// 营业部一条上榜操作记录。按插件口径：同一股票同一交易日只留净额绝对值更大的一条。
public struct BranchOperation: Sendable, Hashable, Identifiable {
    public var id: String { "\(code)|\(tradeDate)" }
    /// 6 位股票代码
    public let code: String
    public let name: String
    /// "yyyy-MM-dd"
    public let tradeDate: String
    /// 涨跌幅（%，源已是百分数，如 10.03）
    public let changePct: Double?
    /// 净买入额（元，可为负）
    public let netBuy: Double
}

/// 营业部操作记录一页。
public struct BranchOperationPage: Sendable, Equatable {
    public let total: Int
    public let rows: [BranchOperation]
}

public enum BranchSeatSource {

    // MARK: 搜索

    /// 按名称关键词搜索营业部（最多 8 条）。失败 nil。
    public static func search(keyword: String, limit: Int = 8) -> [BranchSeatHit]? {
        DataSourceRegistry.timed(.lhb) { searchImpl(keyword: keyword, limit: limit) }
    }

    static func searchImpl(keyword: String, limit: Int = 8) -> [BranchSeatHit]? {
        guard let url = searchURL(keyword: keyword, limit: limit),
              let text = DataSources.httpGet(url, timeout: 12,
                                             referer: DataSourceEndpoints.thsDataReferer) else { return nil }
        return parseSearch(text)
    }

    static func searchURL(keyword: String, limit: Int = 8) -> String? {
        var c = URLComponents(string: DataSourceEndpoints.thsLhbDepartList)
        c?.queryItems = [
            URLQueryItem(name: "type", value: "depart"),
            URLQueryItem(name: "keyword", value: keyword),
            URLQueryItem(name: "limit", value: String(limit)),
        ]
        return c?.url?.absoluteString
    }

    static func parseSearch(_ text: String) -> [BranchSeatHit]? {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let sc = json["status_code"] as? Int, sc != 0 { return nil }
        guard let arr = json["data"] as? [[String: Any]] else { return nil }
        return arr.compactMap { raw in
            let id = stringValue(raw["id"])
            let name = stringValue(raw["name"])
            guard !id.isEmpty, !name.isEmpty else { return nil }
            return BranchSeatHit(id: id, name: name, orgId: stringValue(raw["org_id"]))
        }
    }

    // MARK: 基本信息

    public static func fetchInfo(id: String) -> BranchSeatInfo? {
        DataSourceRegistry.timed(.lhb) { fetchInfoImpl(id: id) }
    }

    static func fetchInfoImpl(id: String) -> BranchSeatInfo? {
        var c = URLComponents(string: DataSourceEndpoints.thsLhbDepartInfo)
        c?.queryItems = [
            URLQueryItem(name: "id", value: id),
            URLQueryItem(name: "type", value: "1"),
        ]
        guard let url = c?.url?.absoluteString,
              let text = DataSources.httpGet(url, timeout: 12,
                                             referer: DataSourceEndpoints.thsDataReferer) else { return nil }
        return parseInfo(text, requestedId: id)
    }

    static func parseInfo(_ text: String, requestedId: String = "") -> BranchSeatInfo? {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let sc = json["status_code"] as? Int, sc != 0 { return nil }
        guard let d = json["data"] as? [String: Any] else { return nil }
        let sales = d["sales_dept_info"] as? [String: Any] ?? [:]
        let id = stringValue(d["id"])
        let orgId = stringValue(sales["org_id"])
        // 与插件一致：返回 id 必须匹配请求 id 或 org_id，避免串席位
        if !requestedId.isEmpty, id != requestedId, orgId != requestedId { return nil }
        let fullName = stringValue(sales["full_name"])
        let shortName = stringValue(sales["name"])
        guard !fullName.isEmpty || !shortName.isEmpty else { return nil }
        let stock = d["stock_info"] as? [String: Any]
        let stockName = stock.map { stringValue($0["name"]) } ?? ""
        let boards = stock.map { stringValue($0["few_days_boards"]) } ?? ""
        return BranchSeatInfo(
            id: id.isEmpty ? requestedId : id,
            name: fullName.isEmpty ? shortName : fullName,
            shortName: shortName,
            orgId: orgId,
            tradeAmount: doubleValue(d["trade_amount"]),
            netAmount: doubleValue(d["net_amount"]),
            deptCount: intValue(d["dept_count"]),
            stockName: stockName.isEmpty ? nil : stockName,
            stockBoards: boards.isEmpty ? nil : boards
        )
    }

    // MARK: 操作记录

    public static func fetchOperations(id: String, page: Int = 1, pageSize: Int = 30) -> BranchOperationPage? {
        DataSourceRegistry.timed(.lhb) { fetchOperationsImpl(id: id, page: page, pageSize: pageSize) }
    }

    static func fetchOperationsImpl(id: String, page: Int, pageSize: Int) -> BranchOperationPage? {
        guard let url = fetchOperationsURL(id: id, page: page, pageSize: pageSize),
              let text = DataSources.httpGet(url, timeout: 12,
                                             referer: DataSourceEndpoints.thsDataReferer) else { return nil }
        return parseOperations(text)
    }

    static func fetchOperationsURL(id: String, page: Int, pageSize: Int) -> String? {
        var c = URLComponents(string: DataSourceEndpoints.thsLhbDepartOperation)
        c?.queryItems = [
            URLQueryItem(name: "id", value: id),
            URLQueryItem(name: "type", value: "1"),
            URLQueryItem(name: "sort_type", value: "DESC"),
            URLQueryItem(name: "sort_field", value: "0"),
            URLQueryItem(name: "page", value: String(page)),
            URLQueryItem(name: "page_size", value: String(pageSize)),
        ]
        return c?.url?.absoluteString
    }

    static func parseOperations(_ text: String) -> BranchOperationPage? {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let sc = json["status_code"] as? Int, sc != 0 { return nil }
        guard let d = json["data"] as? [String: Any] else { return nil }
        let total = intValue(d["total_count"]) ?? 0
        let rawList = d["list"] as? [[String: Any]] ?? []
        var merged: [String: BranchOperation] = [:]
        var order: [String] = []
        for raw in rawList {
            guard let op = parseOperation(raw) else { continue }
            if let existing = merged[op.id] {
                if abs(op.netBuy) > abs(existing.netBuy) { merged[op.id] = op }
            } else {
                merged[op.id] = op
                order.append(op.id)
            }
        }
        return BranchOperationPage(total: total, rows: order.compactMap { merged[$0] })
    }

    static func parseOperation(_ raw: [String: Any]) -> BranchOperation? {
        let full = stringValue(raw["code"])
        let stockCode = stringValue(raw["stock_code"])
        let code = stockCode.isEmpty ? String(full.prefix(while: { $0 != "." })) : stockCode
        guard !code.isEmpty else { return nil }
        let rawDate = stringValue(raw["trade_date"])
        let date = formattedDate(rawDate)
        guard !date.isEmpty else { return nil }
        let name = stringValue(raw["name"])
        return BranchOperation(
            code: code,
            name: name.isEmpty ? code : name,
            tradeDate: date,
            changePct: doubleValue(raw["change"]),
            netBuy: doubleValue(raw["net_buy_amount_first"]) ?? 0
        )
    }

    static func formattedDate(_ raw: String) -> String {
        if raw.count == 8, raw.allSatisfy(\.isNumber) {
            return "\(raw.prefix(4))-\(raw.dropFirst(4).prefix(2))-\(raw.suffix(2))"
        }
        return raw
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