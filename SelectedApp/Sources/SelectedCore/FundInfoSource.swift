import Foundation

// MARK: - 基金概况（天天基金 FundBaseTypeInformation）

/// 基金概况（季报级慢变量 + 最新净值；只展示、不落库）。
public struct FundProfile: Equatable, Sendable {
    public let code: String
    public let name: String
    /// 基金类型（如「指数型-股票」「股票型」）
    public let type: String
    /// 单位净值
    public let netValue: Double?
    /// 净值日期 `yyyy-MM-dd`
    public let netValueDate: String
    /// 累计净值
    public let accumulatedNetValue: Double?
    public let monthReturn: Double?
    public let monthRank: String
    public let threeMonthReturn: Double?
    public let threeMonthRank: String
    public let sixMonthReturn: Double?
    public let sixMonthRank: String
    public let yearReturn: Double?
    public let yearRank: String
    public let company: String
    public let manager: String
    /// 基金规模（元，ENDNAV）
    public let scale: Double?
    /// 成立日期 `yyyy-MM-dd`
    public let establishedDate: String
    public let purchaseStatus: String
    public let redeemStatus: String
    public let riskLevel: String
    /// 重仓股摘要（源 `FUNDINVEST` 逗号串，可能为空）
    public let topHoldingsSummary: String

    public init(code: String, name: String, type: String, netValue: Double?, netValueDate: String,
                accumulatedNetValue: Double?, monthReturn: Double?, monthRank: String,
                threeMonthReturn: Double?, threeMonthRank: String, sixMonthReturn: Double?,
                sixMonthRank: String, yearReturn: Double?, yearRank: String, company: String,
                manager: String, scale: Double?, establishedDate: String, purchaseStatus: String,
                redeemStatus: String, riskLevel: String, topHoldingsSummary: String) {
        self.code = code
        self.name = name
        self.type = type
        self.netValue = netValue
        self.netValueDate = netValueDate
        self.accumulatedNetValue = accumulatedNetValue
        self.monthReturn = monthReturn
        self.monthRank = monthRank
        self.threeMonthReturn = threeMonthReturn
        self.threeMonthRank = threeMonthRank
        self.sixMonthReturn = sixMonthReturn
        self.sixMonthRank = sixMonthRank
        self.yearReturn = yearReturn
        self.yearRank = yearRank
        self.company = company
        self.manager = manager
        self.scale = scale
        self.establishedDate = establishedDate
        self.purchaseStatus = purchaseStatus
        self.redeemStatus = redeemStatus
        self.riskLevel = riskLevel
        self.topHoldingsSummary = topHoldingsSummary
    }
}

public enum FundProfileSource {

    static func url(code: String) -> String {
        DataSourceEndpoints.eastmoneyFundBase
            + "?FCODE=\(code)&deviceid=Wap&plat=Wap&product=EFund&version=2.0.0"
    }

    public static func fetch(code: String) -> FundProfile? {
        let c = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard DataSourceEndpoints.isSixDigitCode(c) else { return nil }
        return DataSourceRegistry.timed(.fundProfile) {
            guard let text = DataSources.httpGet(url(code: c), timeout: 10,
                                                 referer: "https://fund.eastmoney.com/") else { return nil }
            return parse(text)
        }
    }

    public static func parse(_ text: String) -> FundProfile? {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let d = json["Datas"] as? [String: Any] else { return nil }
        let code = string(d["FCODE"])
        guard !code.isEmpty else { return nil }
        return FundProfile(
            code: code,
            name: string(d["SHORTNAME"]),
            type: string(d["FTYPE"]),
            netValue: Num.doubleOrNil(d["DWJZ"]),
            netValueDate: clippedDate(string(d["FSRQ"])),
            accumulatedNetValue: Num.doubleOrNil(d["LJJZ"]),
            monthReturn: Num.doubleOrNil(d["SYL_Y"]),
            monthRank: rankText(d["RANKM"]),
            threeMonthReturn: Num.doubleOrNil(d["SYL_3Y"]),
            threeMonthRank: rankText(d["RANKQ"]),
            sixMonthReturn: Num.doubleOrNil(d["SYL_6Y"]),
            sixMonthRank: rankText(d["RANKHY"]),
            yearReturn: Num.doubleOrNil(d["SYL_1N"]),
            yearRank: rankText(d["RANKY"]),
            company: string(d["JJGS"]),
            manager: string(d["JJJL"]),
            scale: Num.doubleOrNil(d["ENDNAV"]),
            establishedDate: clippedDate(string(d["ISSBDATE"])),
            purchaseStatus: string(d["SGZT"]),
            redeemStatus: string(d["SHZT"]),
            riskLevel: riskText(string(d["RISKLEVEL"])),
            topHoldingsSummary: string(d["FUNDINVEST"]))
    }

    private static func clippedDate(_ s: String) -> String {
        s.count >= 10 ? String(s.prefix(10)) : s
    }

    private static func riskText(_ raw: String) -> String {
        switch raw {
        case "1": return "低风险"
        case "2": return "中低风险"
        case "3": return "中风险"
        case "4": return "中高风险"
        case "5": return "高风险"
        default: return raw
        }
    }

    private static func rankText(_ v: Any?) -> String {
        let s = string(v)
        return s == "--" ? "" : s
    }

    static func string(_ v: Any?) -> String {
        if let s = v as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let n = v as? NSNumber { return n.stringValue }
        return ""
    }
}

// MARK: - 基金持仓（季报前十大重仓股）

public struct FundHolding: Identifiable, Equatable, Sendable {
    /// 股票代码（6 位）
    public let code: String
    public let name: String
    /// 占净值比例（%）
    public let ratioPct: Double
    /// 较上期变动类型：增持 / 减持 / 新增 / 联接 / 空
    public let changeType: String
    /// 较上期变动（百分点）
    public let changePct: Double?
    /// 所属行业（源 INDEXNAME，可能为空）
    public let industry: String

    public var id: String { code }

    public init(code: String, name: String, ratioPct: Double, changeType: String,
                changePct: Double?, industry: String) {
        self.code = code
        self.name = name
        self.ratioPct = ratioPct
        self.changeType = changeType
        self.changePct = changePct
        self.industry = industry
    }

    /// 「增持 +0.57% / 减持 -1.10% / 新增 / 联接」
    public var changeText: String {
        if changeType == "新增" || changeType == "联接" { return changeType }
        guard let v = changePct else { return "—" }
        return String(format: "%@ %+.2f%%", changeType.isEmpty ? "较上期" : changeType, v)
    }
}

public struct FundHoldings: Equatable, Sendable {
    /// 报告期截止日 `yyyy-MM-dd`
    public let deadline: String
    /// 行业/主题（源 INDEXNAME / 报告期说明）
    public let indexName: String
    public let items: [FundHolding]
    /// 数据来源口径：季报 / 手机接口 / 联接基金
    public let source: String

    public init(deadline: String, indexName: String, items: [FundHolding], source: String) {
        self.deadline = deadline
        self.indexName = indexName
        self.items = items
        self.source = source
    }
}

public enum FundHoldingsSource {

    public static func fetch(code: String) -> FundHoldings? {
        let c = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard DataSourceEndpoints.isSixDigitCode(c) else { return nil }
        return DataSourceRegistry.timed(.fundHoldings) {
            if let mobile = fetchMobile(code: c), !mobile.items.isEmpty { return mobile }
            if let html = fetchHTML(code: c), !html.items.isEmpty { return html }
            return nil
        }
    }

    // MARK: 手机接口（持仓明细，主路）

    static func mobileURL(code: String) -> String {
        DataSourceEndpoints.eastmoneyFundHoldings
            + "?FCODE=\(code)&Uid=&deviceid=Wap&plat=Wap&product=EFund&version=2.0.0"
    }

    static func fetchMobile(code: String) -> FundHoldings? {
        guard let text = DataSources.httpGet(mobileURL(code: code), timeout: 10,
                                             referer: "https://fund.eastmoney.com/") else { return nil }
        return parseMobile(text, code: code)
    }

    /// 解析 `FundMNInverstPosition`：`Datas.fundStocks[]` + `Expansion` 截止日。
    /// 基金无股票持仓但有 `ETFCODE`（ETF 联接基金）→ 单条「联接」。
    public static func parseMobile(_ text: String, code: String) -> FundHoldings? {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let d = json["Datas"] as? [String: Any] else { return nil }
        let deadline = FundProfileSource.string(json["Expansion"])
        let stocks = d["fundStocks"] as? [[String: Any]] ?? []
        if stocks.isEmpty {
            let etf = FundProfileSource.string(d["ETFCODE"])
            guard !etf.isEmpty else { return nil }
            let name = FundProfileSource.string(d["ETFSHORTNAME"])
            let item = FundHolding(code: etf, name: name.isEmpty ? etf : name, ratioPct: 100,
                                   changeType: "联接", changePct: nil, industry: "ETF 联接")
            return FundHoldings(deadline: deadline, indexName: "ETF 联接", items: [item], source: "基金持仓")
        }
        var items: [FundHolding] = []
        for s in stocks {
            let c = FundProfileSource.string(s["GPDM"])
            guard !c.isEmpty else { continue }
            let name = FundProfileSource.string(s["GPJC"])
            items.append(FundHolding(
                code: c,
                name: name.isEmpty ? c : name,
                ratioPct: Num.doubleOrNil(s["JZBL"]) ?? 0,
                changeType: FundProfileSource.string(s["PCTNVCHGTYPE"]),
                changePct: Num.doubleOrNil(s["PCTNVCHG"]),
                industry: FundProfileSource.string(s["INDEXNAME"])))
        }
        guard !items.isEmpty else { return nil }
        items.sort { $0.ratioPct > $1.ratioPct }
        let indexName = FundProfileSource.string(stocks.first?["INDEXNAME"])
        return FundHoldings(deadline: deadline, indexName: indexName, items: items, source: "季报持仓")
    }

    // MARK: 季报 HTML（fundf10，兜底）

    static func htmlURL(code: String) -> String {
        DataSourceEndpoints.eastmoneyFundArchives
            + "?type=jjcc&code=\(code)&topline=10000&year=&month=&rt=\(Int.random(in: 100_000...999_999))"
    }

    static func fetchHTML(code: String) -> FundHoldings? {
        guard let text = DataSources.httpGet(htmlURL(code: code), timeout: 12,
                                             referer: DataSourceEndpoints.eastmoneyFundProfileReferer) else {
            return nil
        }
        return parseHTML(text)
    }

    /// 解析 `FundArchivesDatas.aspx` 的 `var apidata={ content:"…" }`：
    /// 从多张 `table.tzxq` 中取截止日最新的一张，取前十大重仓（序号/代码/名称/占净值比例/持股数/市值）。
    public static func parseHTML(_ text: String) -> FundHoldings? {
        guard let content = extractJSString(text, key: "content") else { return nil }
        let tables = regexMatches(content, pattern: "<table[^>]*class=['\"][^'\"]*tzxq[^'\"]*['\"][^>]*>([\\s\\S]*?)</table>")
        let headers = regexMatches(content, pattern: "<h4[^>]*class=['\"]t['\"][^>]*>([\\s\\S]*?)</h4>")
        var best: FundHoldings?
        for (i, tableHTML) in tables.enumerated() {
            let head = i < headers.count ? headers[i] : ""
            let quarter = regexMatches(head, pattern: "(\\d{4}年\\d季度)").first ?? ""
            let deadline = regexMatches(head, pattern: "px12['\"]?>\\s*([0-9]{4}-[0-9]{2}-[0-9]{2})").first ?? ""
            let fundName = regexMatches(head, pattern: "<a[^>]*>([\\s\\S]*?)</a>").first ?? ""
            let rowsHTML = regexMatches(tableHTML, pattern: "<tr[^>]*>([\\s\\S]*?)</tr>")
            var items: [FundHolding] = []
            for rowHTML in rowsHTML {
                let cells = regexMatches(rowHTML, pattern: "<td[^>]*>([\\s\\S]*?)</td>").map(stripTags)
                guard cells.count >= 9 else { continue }
                let code = cells[1].trimmingCharacters(in: .whitespacesAndNewlines)
                let name = cells[2].trimmingCharacters(in: .whitespacesAndNewlines)
                guard DataSourceEndpoints.isSixDigitCode(code), !name.isEmpty else { continue }
                let ratio = Num.doubleOrNil(cells[6].replacingOccurrences(of: "%", with: "")
                    .replacingOccurrences(of: ",", with: "")) ?? 0
                items.append(FundHolding(code: code, name: name, ratioPct: ratio,
                                         changeType: "", changePct: nil, industry: ""))
            }
            guard !items.isEmpty else { continue }
            items.sort { $0.ratioPct > $1.ratioPct }
            let candidate = FundHoldings(deadline: deadline.isEmpty ? quarter : deadline,
                                         indexName: fundName,
                                         items: Array(items.prefix(10)),
                                         source: "季报持仓")
            if best == nil || candidate.deadline > best!.deadline { best = candidate }
        }
        return best
    }

    /// 从 JS 字面量中提取 `key:"..."` 的字符串内容（处理反斜杠转义）。
    static func extractJSString(_ text: String, key: String) -> String? {
        guard let range = text.range(of: "\(key):\"") else { return nil }
        var out = ""
        var i = range.upperBound
        while i < text.endIndex {
            let ch = text[i]
            if ch == "\\" {
                let next = text.index(after: i)
                guard next < text.endIndex else { break }
                let esc = text[next]
                switch esc {
                case "n": out.append("\n")
                case "r": out.append("\r")
                case "t": out.append("\t")
                default: out.append(esc)
                }
                i = text.index(after: next)
                continue
            }
            if ch == "\"" { break }
            out.append(ch)
            i = text.index(after: i)
        }
        return out
    }

    private static func regexMatches(_ text: String, pattern: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else {
            return []
        }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { m in
            m.numberOfRanges > 1 ? ns.substring(with: m.range(at: 1)) : ns.substring(with: m.range)
        }
    }

    private static func stripTags(_ html: String) -> String {
        html.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - 场外基金估值 / 净值（FundMNFInfo）

public struct FundEstimate: Equatable, Sendable {
    public let code: String
    public let name: String
    /// 净值日期 `yyyy-MM-dd`
    public let navDate: String
    /// 单位净值
    public let nav: Double?
    /// 累计净值
    public let accumulatedNav: Double?
    /// 最新已披露净值涨跌幅（%）
    public let navChangePct: Double?
    /// 盘中估算净值（源未给 → nil）
    public let estimatedNav: Double?
    /// 盘中估算涨跌幅（%）
    public let estimatedChangePct: Double?
    /// 估算时间（源 `GZTIME`，可能为日期或 `yyyy-MM-dd HH:mm`）
    public let estimateTime: String

    public var hasEstimate: Bool { estimatedNav != nil || estimatedChangePct != nil }

    public init(code: String, name: String, navDate: String, nav: Double?,
                accumulatedNav: Double?, navChangePct: Double?, estimatedNav: Double?,
                estimatedChangePct: Double?, estimateTime: String) {
        self.code = code
        self.name = name
        self.navDate = navDate
        self.nav = nav
        self.accumulatedNav = accumulatedNav
        self.navChangePct = navChangePct
        self.estimatedNav = estimatedNav
        self.estimatedChangePct = estimatedChangePct
        self.estimateTime = estimateTime
    }
}

public enum FundEstimateSource {

    static func url(code: String) -> String {
        DataSourceEndpoints.eastmoneyFundEstimate
            + "?pageIndex=1&pageSize=1&plat=Android&appType=ttjj&product=EFund"
            + "&Version=1&deviceid=Wap&Fcodes=\(code)"
    }

    public static func fetch(code: String) -> FundEstimate? {
        let c = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard DataSourceEndpoints.isSixDigitCode(c) else { return nil }
        return DataSourceRegistry.timed(.fundEstimate) {
            guard let text = DataSources.httpGet(url(code: c), timeout: 10,
                                                 referer: "https://fund.eastmoney.com/") else { return nil }
            return parse(text)
        }
    }

    /// 解析 `Datas[0]`：`NAV / ACCNAV / NAVCHGRT / GSZ / GSZZL / GZTIME / PDATE`。
    public static func parse(_ text: String) -> FundEstimate? {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = json["Datas"] as? [[String: Any]],
              let row = rows.first else { return nil }
        let code = FundProfileSource.string(row["FCODE"])
        guard !code.isEmpty else { return nil }
        let expansion = json["Expansion"] as? [String: Any]
        let estNav = Num.doubleOrNil(row["GSZ"]).flatMap { $0 > 0 ? $0 : nil }
        let estPct = Num.doubleOrNil(row["GSZZL"])
        let gzTime = FundProfileSource.string(row["GZTIME"])
        let fallbackTime = FundProfileSource.string(expansion?["GZTIME"])
        return FundEstimate(
            code: code,
            name: FundProfileSource.string(row["SHORTNAME"]),
            navDate: FundProfileSource.string(row["PDATE"]),
            nav: Num.doubleOrNil(row["NAV"]),
            accumulatedNav: Num.doubleOrNil(row["ACCNAV"]),
            navChangePct: Num.doubleOrNil(row["NAVCHGRT"]),
            estimatedNav: estNav,
            estimatedChangePct: estNav == nil ? nil : estPct,
            estimateTime: gzTime.isEmpty ? fallbackTime : gzTime)
    }
}