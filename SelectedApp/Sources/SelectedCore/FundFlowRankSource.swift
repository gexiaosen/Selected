import Foundation

/// 资金流向排行页的范围（个股 / 行业板块 / 概念板块）。
public enum FundFlowRankScope: String, CaseIterable, Identifiable, Sendable {
    case stock, industry, concept

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .stock: return "个股"
        case .industry: return "行业"
        case .concept: return "概念"
        }
    }

    /// 东财 clist `fs=` 筛选域
    var fs: String {
        switch self {
        case .stock: return "m:0+t:6,m:0+t:80,m:1+t:2,m:1+t:23,m:0+t:81+s:2048"
        case .industry: return "m:90+t:2"
        case .concept: return "m:90+t:3"
        }
    }
}

/// 资金流向排行的一行（东财口径）：主力净流入 = 超大单净流入 + 大单净流入。
public struct FundFlowRankRow: Equatable, Sendable, Identifiable {
    public let code: String
    public let name: String
    public let price: Double?
    public let changePct: Double?
    public let mainNet: Double?
    public let mainRatio: Double?
    public let superLargeNet: Double?
    public let largeNet: Double?
    public let mediumNet: Double?
    public let smallNet: Double?

    public var id: String { code }

    public init(code: String, name: String, price: Double?, changePct: Double?,
                mainNet: Double?, mainRatio: Double?, superLargeNet: Double?,
                largeNet: Double?, mediumNet: Double?, smallNet: Double?) {
        self.code = code
        self.name = name
        self.price = price
        self.changePct = changePct
        self.mainNet = mainNet
        self.mainRatio = mainRatio
        self.superLargeNet = superLargeNet
        self.largeNet = largeNet
        self.mediumNet = mediumNet
        self.smallNet = smallNet
    }
}

/// 资金流向排行（东财 push2 clist，按主力净流入 `f62` 排序，前 100 名）。
public enum FundFlowRankSource {

    static let host = DataSourceEndpoints.eastmoneyPush2Delay2
    static let referer = DataSourceEndpoints.eastmoneyReferer
    static let fields = "f12,f14,f2,f3,f62,f184,f66,f69,f72,f75,f78,f81,f84,f87"
    static let pageSize = 100

    public static func url(scope: FundFlowRankScope, ascending: Bool = false) -> String {
        let po = ascending ? "0" : "1"
        return host + "/api/qt/clist/get?pn=1&pz=\(pageSize)&po=\(po)&np=1&fltt=2&invt=2"
            + "&fid=f62&fs=\(scope.fs)&fields=\(fields)"
    }

    public static func fetch(scope: FundFlowRankScope, ascending: Bool = false) -> [FundFlowRankRow]? {
        DataSourceRegistry.timed(.marketFundFlowRank) {
            guard let text = DataSources.httpGet(url(scope: scope, ascending: ascending),
                                                 referer: referer) else { return nil }
            DataSources.throttleAfterNetwork()
            guard let rows = parse(text), !rows.isEmpty else { return nil }
            return rows
        }
    }

    static func num(_ any: Any?) -> Double? {
        if let n = any as? NSNumber { return n.doubleValue }
        if let s = any as? String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty || t == "-" { return nil }
            return Double(t)
        }
        return nil
    }

    /// 纯解析：一页响应 → 排行数组；整体形状不对返回 `nil`。
    public static func parse(_ text: String) -> [FundFlowRankRow]? {
        guard let data = text.data(using: .utf8),
              let any = try? JSONSerialization.jsonObject(with: data),
              let obj = any as? [String: Any],
              let d = obj["data"] as? [String: Any] else { return nil }
        let raw: [[String: Any]]
        if let arr = d["diff"] as? [[String: Any]] {
            raw = arr
        } else if let dict = d["diff"] as? [String: [String: Any]] {
            raw = dict.keys.sorted { (Int($0) ?? 0) < (Int($1) ?? 0) }.compactMap { dict[$0] }
        } else {
            return nil
        }
        var out: [FundFlowRankRow] = []
        out.reserveCapacity(raw.count)
        for row in raw {
            let code = (row["f12"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let name = (row["f14"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !code.isEmpty, !name.isEmpty else { continue }
            out.append(FundFlowRankRow(
                code: code,
                name: name,
                price: num(row["f2"]),
                changePct: num(row["f3"]),
                mainNet: num(row["f62"]),
                mainRatio: num(row["f184"]),
                superLargeNet: num(row["f66"]),
                largeNet: num(row["f72"]),
                mediumNet: num(row["f78"]),
                smallNet: num(row["f84"])
            ))
        }
        return out
    }
}
