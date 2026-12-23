import Foundation

// MARK: - 热榜（同花顺股票 / ETF 热榜）

public enum HotRankPeriod: String, CaseIterable, Sendable, Identifiable {
    case hour, day
    public var id: String { rawValue }
    public var title: String { self == .hour ? "1 小时" : "12 小时" }
}

/// 股票热榜条目
public struct HotStockItem: Sendable, Identifiable, Hashable {
    public var id: String { code }
    public let rank: Int
    public let code: String
    public let name: String
    /// 热度值
    public let hotValue: Double
    /// 涨跌幅（%）
    public let changePct: Double
    /// 排名变化（正 = 上升，负 = 下降，0 = 持平）
    public let rankChange: Int
    public let popularityTag: String?
    public let conceptTags: [String]
    public let analyseTitle: String
}

/// ETF 热榜条目
public struct HotETFItem: Sendable, Identifiable, Hashable {
    public var id: String { code }
    public let rank: Int
    public let code: String
    public let name: String
    public let hotValue: Double
    public let changePct: Double
    public let market: String
}

public enum HotRankSource {

    public static func fetchStocks(period: HotRankPeriod) -> [HotStockItem]? {
        DataSourceRegistry.timed(.hotRank) { fetchStocksImpl(period: period) }
    }

    public static func fetchETFs(period: HotRankPeriod) -> [HotETFItem]? {
        DataSourceRegistry.timed(.hotRank) { fetchETFsImpl(period: period) }
    }

    static func stocksURL(period: HotRankPeriod) -> String? {
        var c = URLComponents(string: DataSourceEndpoints.thsHotStock)
        c?.queryItems = [
            URLQueryItem(name: "stock_type", value: "a"),
            URLQueryItem(name: "type", value: period.rawValue),
            URLQueryItem(name: "list_type", value: "normal"),
            URLQueryItem(name: "limit", value: "100"),
        ]
        return c?.url?.absoluteString
    }

    static func etfURL(period: HotRankPeriod) -> String? {
        var c = URLComponents(string: DataSourceEndpoints.thsHotETF)
        c?.queryItems = [
            URLQueryItem(name: "type", value: period.rawValue),
            URLQueryItem(name: "list_type", value: "normal"),
            URLQueryItem(name: "limit", value: "100"),
        ]
        return c?.url?.absoluteString
    }

    static func fetchStocksImpl(period: HotRankPeriod) -> [HotStockItem]? {
        guard let url = stocksURL(period: period),
              let text = DataSources.httpGet(url, timeout: 10,
                                             referer: DataSourceEndpoints.thsHotReferer) else { return nil }
        return parseStocks(text)
    }

    static func fetchETFsImpl(period: HotRankPeriod) -> [HotETFItem]? {
        guard let url = etfURL(period: period),
              let text = DataSources.httpGet(url, timeout: 10,
                                             referer: DataSourceEndpoints.thsHotReferer) else { return nil }
        return parseETFs(text)
    }

    static func parseStocks(_ text: String) -> [HotStockItem]? {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let sc = json["status_code"] as? Int, sc != 0 { return nil }
        guard let d = json["data"] as? [String: Any],
              let list = d["stock_list"] as? [[String: Any]] else { return nil }
        let rows = list.enumerated().compactMap { (i, raw) -> HotStockItem? in
            let code = stringValue(raw["code"])
            guard !code.isEmpty else { return nil }
            let tag = raw["tag"] as? [String: Any] ?? [:]
            let concepts = (tag["concept_tag"] as? [String] ?? []).filter { !$0.isEmpty }
            let pop = stringValue(tag["popularity_tag"])
            let rate = doubleValue(raw["rate"]) ?? 0
            let chg = doubleValue(raw["rise_and_fall"]) ?? 0
            return HotStockItem(
                rank: intValue(raw["order"]) ?? (i + 1),
                code: code,
                name: stringValue(raw["name"]),
                hotValue: rate,
                changePct: chg,
                rankChange: intValue(raw["hot_rank_chg"]) ?? 0,
                popularityTag: pop.isEmpty ? nil : pop,
                conceptTags: concepts,
                analyseTitle: stringValue(raw["analyse_title"])
            )
        }
        return rows.sorted { $0.rank < $1.rank }
    }

    static func parseETFs(_ text: String) -> [HotETFItem]? {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let sc = json["status_code"] as? Int, sc != 0 { return nil }
        guard let d = json["data"] as? [String: Any],
              let list = d["list"] as? [[String: Any]] else { return nil }
        let rows = list.enumerated().compactMap { (i, raw) -> HotETFItem? in
            let code = stringValue(raw["code"])
            guard !code.isEmpty else { return nil }
            return HotETFItem(
                rank: i + 1,
                code: code,
                name: stringValue(raw["name"]),
                hotValue: doubleValue(raw["rate"]) ?? 0,
                changePct: doubleValue(raw["rise_and_fall"]) ?? 0,
                market: stringValue(raw["market"])
            )
        }
        return rows
    }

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

// MARK: - T+0 ETF（东财 ETF 筛选器）

/// T+0 ETF 分类（对齐爱盯盘：按跟踪指数代码归类；「全部 T+0」= 筛选器全量）。
public enum T0ETFCategory: String, CaseIterable, Sendable, Identifiable {
    case all, nasdaq, chinaInternet, hkTech, hkMedical, hkDividend, gold, crossBorder

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: return "全部 T+0"
        case .nasdaq: return "纳斯达克"
        case .chinaInternet: return "中概互联"
        case .hkTech: return "恒生科技"
        case .hkMedical: return "港股医疗"
        case .hkDividend: return "港股红利"
        case .gold: return "黄金 ETF"
        case .crossBorder: return "跨境 ETF"
        }
    }

    /// 该分类包含的跟踪指数代码（东财 DERIVE_INDEX_CODE）。`nil` = 不过滤。
    public var indexCodes: Set<String>? {
        switch self {
        case .all: return nil
        case .nasdaq:
            return ["NDXTMC.GI", "NDX.GI"]
        case .chinaInternet:
            return ["H30533.CSI", "930604.CSI", "930796.CSI", "HSIII.HI", "931637.CSI", "987022.SZ"]
        case .hkTech:
            return ["HSSC50.HI", "HSSCT.HI", "HSTECH.HI", "HSSCNE.HI", "931574.CSI",
                    "931573.CSI", "HSSCITI.HI", "987008.SZ", "931573CNY00.CSI"]
        case .hkMedical:
            return ["932069.CSI", "HSBIO.HI", "HSSCPB.HI", "931250.CSI", "987018.SZ",
                    "HSSCID.HI", "HSHCI.HI", "931787.CSI", "HSSCHI.HI", "930965.CSI", "HSIDI.HI"]
        case .hkDividend:
            return ["931233.CSI", "930914.CSI", "931722.CSI", "SPAHLVCP.SPI", "HSSCSOY.HI",
                    "HSHYLV.HI", "987016.SZ", "HSSCHKY.HI", "930839.CSI", "HSMCHYI.HI"]
        case .gold:
            return ["SHAU.SGE", "AU9999.SGE"]
        case .crossBorder:
            return ["750108.MSCI", "NBI.GI", "DCESMFI.DCE", "DJIA.GI", "TPX.SPI", "GDAXI.GI",
                    "BVSP.GI", "FCHI.GI", "FISAULMU.GI", "SPX.GI", "IMIT50.GI", "SPNCSCHN.SPI",
                    "N225.GI", "ESZCE_ECIA.CZC", "ASIATECP.GI", "SPSIOP.SPI", "SP5CSSUP.SPI",
                    "SPSIBI.SPI", "GPCSP006.GI"]
        }
    }
}

/// T+0 ETF 条目（东财 ETF 筛选器一行）。
public struct T0ETFItem: Sendable, Identifiable, Hashable {
    public var id: String { code }
    public let code: String
    public let name: String
    /// 当日涨跌幅（%）
    public let changePct: Double
    /// 溢价率（%）
    public let premiumRatio: Double
    /// 成交额（元）
    public let dealAmount: Double
    /// 基金规模（元）
    public let scale: Double
    /// 近一周 / 近一月 / 近三月涨跌幅（%）
    public let weekPct: Double
    public let monthPct: Double
    public let threeMonthPct: Double
    /// 跟踪指数名称 / 指数代码（用于「每个指数只留规模最大」归类）
    public let indexName: String
    public let indexCode: String
}

public enum T0EtfSource {

    /// 拉取东财 ETF 筛选器的全部 T+0 ETF（约 350 只，单请求）。失败 nil。
    public static func fetchAll() -> [T0ETFItem]? {
        DataSourceRegistry.timed(.t0Etf) { fetchAllImpl() }
    }

    static func selectorURL() -> String? {
        var c = URLComponents(string: DataSourceEndpoints.eastmoneyETFSelector)
        c?.queryItems = [
            URLQueryItem(name: "type", value: "RPTA_APP_ETFSELECT"),
            URLQueryItem(name: "sty", value: "ETF_TYPE_CODE,DEAL_AMOUNT,SECUCODE,SECURITY_CODE,CHANGE_RATE_1W,CHANGE_RATE_1M,CHANGE_RATE_3M,CHANGE_RATE_12M,ETF_SCALE,YTD_CHANGE_RATE,DEC_TOTALSHARE,DEC_NAV,SECURITY_NAME_ABBR,DERIVE_INDEX_CODE,INDEX_CODE,INDEXNAME,NW_PRICE,CHANGE_RATE,CHANGE,VOLUME,PREMIUM_DISCOUNT_RATIO,QUANTITY_RELATIVE_RATIO,HIGH_PRICE,LOW_PRICE,PRE_CLOSE_PRICE,PREMIUM_RATIO,HIGH,LOW,SPEED_UP"),
            URLQueryItem(name: "source", value: "SECURITIES"),
            URLQueryItem(name: "client", value: "APP"),
            URLQueryItem(name: "filter", value: "(IS_SUPPORT=\"1\")"),
            URLQueryItem(name: "p", value: "1"),
            URLQueryItem(name: "ps", value: "530"),
            URLQueryItem(name: "st", value: "CHANGE_RATE,CHANGE,SECURITY_CODE"),
            URLQueryItem(name: "sr", value: "-1,-1,1"),
            URLQueryItem(name: "isIndexFilter", value: "0"),
        ]
        return c?.url?.absoluteString
    }

    static func fetchAllImpl() -> [T0ETFItem]? {
        guard let url = selectorURL(),
              let text = DataSources.httpGet(url, timeout: 15,
                                             referer: DataSourceEndpoints.eastmoneyETFSelectorReferer) else { return nil }
        return parseSelector(text)
    }

    static func parseSelector(_ text: String) -> [T0ETFItem]? {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        guard let result = json["result"] as? [String: Any],
              let list = result["data"] as? [[String: Any]] else { return nil }
        let rows = list.compactMap { raw -> T0ETFItem? in
            let code = stringValue(raw["SECURITY_CODE"])
            guard !code.isEmpty else { return nil }
            return T0ETFItem(
                code: code,
                name: stringValue(raw["SECURITY_NAME_ABBR"]),
                changePct: doubleValue(raw["CHANGE_RATE"]) ?? 0,
                premiumRatio: doubleValue(raw["PREMIUM_RATIO"]) ?? 0,
                dealAmount: doubleValue(raw["DEAL_AMOUNT"]) ?? 0,
                scale: doubleValue(raw["ETF_SCALE"]) ?? 0,
                weekPct: doubleValue(raw["CHANGE_RATE_1W"]) ?? 0,
                monthPct: doubleValue(raw["CHANGE_RATE_1M"]) ?? 0,
                threeMonthPct: doubleValue(raw["CHANGE_RATE_3M"]) ?? 0,
                indexName: stringValue(raw["INDEXNAME"]),
                indexCode: stringValue(raw["DERIVE_INDEX_CODE"])
            )
        }
        return rows
    }

    /// 按分类过滤（保持传入顺序）。
    public static func filter(_ items: [T0ETFItem], category: T0ETFCategory) -> [T0ETFItem] {
        guard let codes = category.indexCodes else { return items }
        return items.filter { codes.contains($0.indexCode) }
    }

    /// 每个跟踪指数只留规模最大的一只（同指数多只 ETF 时去掉重复，按规模降序取第一）。
    public static func maxScalePerIndex(_ items: [T0ETFItem]) -> [T0ETFItem] {
        var best: [String: T0ETFItem] = [:]
        var order: [String] = []
        for it in items {
            let key = it.indexCode.isEmpty ? it.code : it.indexCode
            if let cur = best[key] {
                if it.scale > cur.scale { best[key] = it }
            } else {
                best[key] = it
                order.append(key)
            }
        }
        return order.compactMap { best[$0] }
    }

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
}

// MARK: - T+0 ETF 表头排序（纯逻辑，可在 Core 测试自检）

/// T+0 可排序数值列（表头点击：默认 → 降序 → 升序 → 默认 三态循环）。
public enum T0SortKey: String, CaseIterable, Sendable, Identifiable {
    case pct, premium, amount, scale, week, month, three

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .pct: return "涨幅"
        case .premium: return "溢价率"
        case .amount: return "成交额"
        case .scale: return "规模"
        case .week: return "近一周"
        case .month: return "近一月"
        case .three: return "近三月"
        }
    }

    public func value(of item: T0ETFItem) -> Double {
        switch self {
        case .pct: return item.changePct
        case .premium: return item.premiumRatio
        case .amount: return item.dealAmount
        case .scale: return item.scale
        case .week: return item.weekPct
        case .month: return item.monthPct
        case .three: return item.threeMonthPct
        }
    }
}

/// 排序方向：默认口径为降序（与现状「涨幅从高到低」一致）。
public enum T0SortOrder: String, Sendable, Equatable {
    case desc, asc
}

/// 表头选中的排序状态；`nil` = 默认口径（不参与表头排序）。
public struct T0Sort: Sendable, Equatable {
    public let key: T0SortKey
    public var order: T0SortOrder

    public init(key: T0SortKey, order: T0SortOrder) {
        self.key = key
        self.order = order
    }
}

extension T0EtfSource {
    /// 按表头排序；`sort == nil` 保持现状口径（涨幅降序，代码升序兜底）。
    public static func sorted(_ items: [T0ETFItem], sort: T0Sort?) -> [T0ETFItem] {
        guard let sort else {
            return items.sorted {
                if $0.changePct != $1.changePct { return $0.changePct > $1.changePct }
                return $0.code < $1.code
            }
        }
        return items.sorted { a, b in
            let va = sort.key.value(of: a)
            let vb = sort.key.value(of: b)
            if va != vb { return sort.order == .desc ? va > vb : va < vb }
            return a.code < b.code
        }
    }
}