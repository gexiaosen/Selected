import Foundation

// MARK: - 个股概览（对齐爱盯盘 overview：腾讯 jiankuang + gudong + finance/main）

public struct StockOverviewMetric: Identifiable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let value: String
    public let sub: String
    /// 同比 / 增速方向：true = 正、false = 负；nil = 无方向（日期 / 普通副标题）
    public let subPositive: Bool?

    public init(id: String, label: String, value: String, sub: String, subPositive: Bool? = nil) {
        self.id = id
        self.label = label
        self.value = value
        self.sub = sub
        self.subPositive = subPositive
    }
}

public struct StockOverviewConcept: Equatable, Sendable {
    public let name: String
    public let tag: String
    public init(name: String, tag: String) {
        self.name = name
        self.tag = tag
    }
}

public struct StockMainBusinessItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let incomeText: String
    /// 营收占比（%）
    public let percent: Double
    public init(name: String, incomeText: String, percent: Double) {
        self.id = name
        self.name = name
        self.incomeText = incomeText
        self.percent = percent
    }
}

public struct StockMainBusinessGroup: Identifiable, Equatable, Sendable {
    public let kind: String
    public let title: String
    public let items: [StockMainBusinessItem]
    public var id: String { kind }
    public init(kind: String, title: String, items: [StockMainBusinessItem]) {
        self.kind = kind
        self.title = title
        self.items = items
    }
}

public struct StockMainBusinessPeriod: Identifiable, Equatable, Sendable {
    public let date: String
    public let groups: [StockMainBusinessGroup]
    public var id: String { date }
    public init(date: String, groups: [StockMainBusinessGroup]) {
        self.date = date
        self.groups = groups
    }
}

public struct StockIndustryMetric: Identifiable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let companyText: String
    public let averageText: String
    public let maxText: String
    public let minText: String
    public let companyValue: Double?
    public let averageValue: Double?
    public let maxValue: Double?
    public let minValue: Double?

    public init(id: String, label: String, companyText: String, averageText: String,
                maxText: String, minText: String, companyValue: Double?, averageValue: Double?,
                maxValue: Double?, minValue: Double?) {
        self.id = id
        self.label = label
        self.companyText = companyText
        self.averageText = averageText
        self.maxText = maxText
        self.minText = minText
        self.companyValue = companyValue
        self.averageValue = averageValue
        self.maxValue = maxValue
        self.minValue = minValue
    }
}

public struct StockIndustryCompare: Equatable, Sendable {
    public let industryName: String
    public let reportDate: String
    public let metrics: [StockIndustryMetric]
    public init(industryName: String, reportDate: String, metrics: [StockIndustryMetric]) {
        self.industryName = industryName
        self.reportDate = reportDate
        self.metrics = metrics
    }
}

public struct StockFinancialIndicator: Identifiable, Equatable, Sendable {
    public let label: String
    public let value: String
    public var id: String { label }
    public init(label: String, value: String) {
        self.label = label
        self.value = value
    }
}

public struct StockOverviewFinancials: Equatable, Sendable {
    public let reportDate: String
    public let profitability: [StockFinancialIndicator]
    public let operations: [StockFinancialIndicator]
    public init(reportDate: String, profitability: [StockFinancialIndicator], operations: [StockFinancialIndicator]) {
        self.reportDate = reportDate
        self.profitability = profitability
        self.operations = operations
    }
}

public struct StockDividend: Identifiable, Equatable, Sendable {
    public let nd: String
    public let date: String
    public let content: String
    public var id: String { date + "|" + content }
    public init(nd: String, date: String, content: String) {
        self.nd = nd
        self.date = date
        self.content = content
    }
}

public struct StockShareholderCount: Identifiable, Equatable, Sendable {
    public let date: String
    public let countText: String
    /// 数值按源文本去掉“万户 / 户”后的数字，用于纵向对比（单位一致即可）
    public let countValue: Double?
    /// 较上期（%）
    public let changePct: Double?
    public let avgMarketCapText: String
    public let avgValue: Double?
    public var id: String { date }
    public init(date: String, countText: String, countValue: Double?, changePct: Double?,
                avgMarketCapText: String, avgValue: Double?) {
        self.date = date
        self.countText = countText
        self.countValue = countValue
        self.changePct = changePct
        self.avgMarketCapText = avgMarketCapText
        self.avgValue = avgValue
    }
}

public struct StockShareholderItem: Identifiable, Equatable, Sendable {
    public let rank: Int
    public let name: String
    public let sharesText: String
    /// 持股比例（%）
    public let ratioPct: Double?
    public let changeText: String
    public var id: String { "\(rank)|\(name)" }
    public init(rank: Int, name: String, sharesText: String, ratioPct: Double?, changeText: String) {
        self.rank = rank
        self.name = name
        self.sharesText = sharesText
        self.ratioPct = ratioPct
        self.changeText = changeText
    }
}

public struct StockShareholderGroup: Identifiable, Equatable, Sendable {
    public let kind: String
    public let title: String
    public let date: String
    public let items: [StockShareholderItem]
    public var id: String { kind }
    public init(kind: String, title: String, date: String, items: [StockShareholderItem]) {
        self.kind = kind
        self.title = title
        self.date = date
        self.items = items
    }
}

public struct StockExecutive: Identifiable, Equatable, Sendable {
    public let name: String
    public let role: String
    public let sharesText: String
    public let salaryText: String
    public var id: String { name + "|" + role }
    public init(name: String, role: String, sharesText: String, salaryText: String) {
        self.name = name
        self.role = role
        self.sharesText = sharesText
        self.salaryText = salaryText
    }
}

public struct StockConceptGroup: Identifiable, Equatable, Sendable {
    public let label: String
    public let names: [String]
    public var id: String { label }
    public var count: Int { names.count }
    public init(label: String, names: [String]) {
        self.label = label
        self.names = names
    }
}

/// 个股概览快照（只展示、不落库、不参与评分）。
public struct StockOverview: Equatable, Sendable {
    public let code: String
    public let name: String
    public let headquarters: String
    public let industryChain: [String]
    public let areaNames: [String]
    public let concepts: [StockOverviewConcept]
    public let businessText: String
    public let totalMarketCapText: String
    public let reportDate: String
    public let metrics: [StockOverviewMetric]
    public let shareStructure: [StockOverviewMetric]
    public let mainBusiness: [StockMainBusinessPeriod]
    public let industryCompare: StockIndustryCompare?
    public let financials: StockOverviewFinancials
    public let dividends: [StockDividend]
    public let shareholderCounts: [StockShareholderCount]
    public let shareholderGroups: [StockShareholderGroup]
    public let executives: [StockExecutive]
    public let conceptGroups: [StockConceptGroup]
}

public enum StockOverviewSource {

    static let referer = "https://gu.qq.com/"

    public static func jiankuangURL(code: String) -> String? {
        guard let full = tencentCode(code) else { return nil }
        return "https://proxy.finance.qq.com/ifzqgtimg/appstock/app/stockinfo/jiankuang?code=\(full)&_appver=9.4"
    }

    public static func gudongURL(code: String) -> String? {
        guard let full = tencentCode(code) else { return nil }
        return "https://proxy.finance.qq.com/ifzqgtimg/appstock/app/stockinfo/gudong?code=\(full)"
    }

    public static func financeMainURL(code: String) -> String? {
        guard let full = tencentCode(code) else { return nil }
        return DataSourceEndpoints.tencentFinanceMain + "?symbol=\(full)"
    }

    static func tencentCode(_ code: String) -> String? {
        let d = StockQuotes.digits(code)
        guard d.count == 6, d.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        let full = StockQuotes.fullCode(code).lowercased()
        if full.hasPrefix("sh") || full.hasPrefix("sz") || full.hasPrefix("bj") { return full }
        return nil
    }

    /// 抓取概览三件套（腾讯 jiankuang / gudong / finance main）。jiankuang 失败返回 nil。
    public static func fetch(code: String) -> StockOverview? {
        guard let jkURL = jiankuangURL(code: code),
              let jk = DataSources.httpGet(jkURL, timeout: 10, referer: referer) else { return nil }
        let gd = gudongURL(code: code).flatMap { DataSources.httpGet($0, timeout: 10, referer: referer) }
        let fm = financeMainURL(code: code).flatMap { DataSources.httpGet($0, timeout: 10, referer: referer) }
        return parse(jiankuangText: jk, gudongText: gd, financeMainText: fm, code: code)
    }

    /// 纯解析：可离线单测。
    public static func parse(jiankuangText: String, gudongText: String?,
                             financeMainText: String?, code: String = "") -> StockOverview? {
        guard let jkData = jiankuangText.data(using: .utf8),
              let jkJson = try? JSONSerialization.jsonObject(with: jkData) as? [String: Any],
              let jkRoot = jkJson["data"] as? [String: Any],
              let gsjj = jkRoot["gsjj"] as? [String: Any], !gsjj.isEmpty else { return nil }
        let plates = gsjj["plate"] as? [[String: Any]] ?? []
        let conceptsRaw = gsjj["concept"] as? [[String: Any]] ?? []
        let areasRaw = gsjj["area"] as? [[String: Any]] ?? []
        let hydb = jkRoot["hydb"] as? [String: Any] ?? [:]
        let zyzb = (jkRoot["zyzb"] as? [String: Any])?["detail"] as? [String: Any] ?? [:]
        let stockHydb = hydb["stock"] as? [String: Any] ?? [:]

        let name = str(gsjj["gsmz"]).isEmpty
            ? (str(stockHydb["stockname"]).isEmpty ? str(jkRoot["name"]) : str(stockHydb["stockname"]))
            : str(gsjj["gsmz"])
        let reportDate = str(zyzb["date"]).isEmpty ? str(hydb["date"]) : str(zyzb["date"])

        let metrics = buildKeyMetrics(zyzb)
        let shareStructure = buildShareStructure(jkRoot["gdgb"] as? [String: Any] ?? [:])
        let mainBusiness = parseMainBusiness(jkRoot["zysr"])
        let industryCompare = parseIndustryCompare(hydb)
        let financials = parseFinancials(financeMainText: financeMainText, zyzb: zyzb)
        let dividends = parseDividends(jkRoot["fhsp"])
        let executives = parseExecutives(jkRoot["ggjj"])

        var gdRoot: [String: Any]?
        if let gudongText,
           let data = gudongText.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            gdRoot = json["data"] as? [String: Any]
        }
        let counts = parseShareholderCounts(gdRoot?["gudongrenshu"])
        let holders = parseShareholderGroups(gdRoot)

        let concepts = conceptsRaw.compactMap { item -> StockOverviewConcept? in
            let n = str(item["name"]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !n.isEmpty else { return nil }
            return StockOverviewConcept(name: n, tag: str(item["tag"]).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let totalCap = str(stockHydb["f_zsz"]).isEmpty
            ? (num(stockHydb["zsz"]).map { formatMoney($0) } ?? "")
            : str(stockHydb["f_zsz"])

        return StockOverview(
            code: code,
            name: name,
            headquarters: str(gsjj["dy"]),
            industryChain: plates.compactMap { p -> String? in
                let n = str(p["name"]).trimmingCharacters(in: .whitespacesAndNewlines)
                return n.isEmpty ? nil : n
            },
            areaNames: areasRaw.compactMap { a -> String? in
                let n = str(a["name"]).trimmingCharacters(in: .whitespacesAndNewlines)
                return n.isEmpty ? nil : n
            },
            concepts: concepts,
            businessText: str(gsjj["yw"]).trimmingCharacters(in: .whitespacesAndNewlines),
            totalMarketCapText: totalCap,
            reportDate: reportDate,
            metrics: metrics,
            shareStructure: shareStructure,
            mainBusiness: mainBusiness,
            industryCompare: industryCompare,
            financials: financials,
            dividends: dividends,
            shareholderCounts: counts,
            shareholderGroups: holders,
            executives: executives,
            conceptGroups: buildConceptGroups(concepts)
        )
    }

    // MARK: - 关键指标

    static func buildKeyMetrics(_ e: [String: Any]) -> [StockOverviewMetric] {
        let date = str(e["date"])
        func signedSub(_ raw: Any?) -> (String, Bool?) {
            let s = str(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !s.isEmpty else { return ("", nil) }
            let v = numText(s)
            return ("同比 \(s)", v.map { $0 >= 0 })
        }
        let revSub = signedSub(e["zsrzzl"])
        let profitSub = signedSub(e["jlrzzl"])
        return [
            StockOverviewMetric(id: "eps", label: "每股收益", value: dash(e["mgsy"]), sub: date),
            StockOverviewMetric(id: "revenue", label: "营业收入", value: dash(e["yyzsr"]),
                                sub: revSub.0, subPositive: revSub.1),
            StockOverviewMetric(id: "profit", label: "归母净利润", value: dash(e["jlr"]),
                                sub: profitSub.0, subPositive: profitSub.1),
            StockOverviewMetric(id: "bvps", label: "每股净资产", value: dash(e["mgjzc"]), sub: ""),
            StockOverviewMetric(id: "roe", label: "净资产收益率", value: dash(e["jzcsyl"]), sub: ""),
            StockOverviewMetric(id: "debt", label: "资产负债率", value: dash(e["zcfzl"]), sub: ""),
            StockOverviewMetric(id: "pe", label: "市盈率(TTM)", value: dash(e["syl"]), sub: ""),
            StockOverviewMetric(id: "pb", label: "市净率", value: dash(e["sjl"]), sub: ""),
        ]
    }

    static func buildShareStructure(_ g: [String: Any]) -> [StockOverviewMetric] {
        var out: [StockOverviewMetric] = []
        if !str(g["zgb"]).isEmpty { out.append(.init(id: "zgb", label: "总股本", value: dash(g["zgb"]), sub: "")) }
        if !str(g["ltgb"]).isEmpty { out.append(.init(id: "ltgb", label: "流通股本", value: dash(g["ltgb"]), sub: "")) }
        if !str(g["gdrs"]).isEmpty {
            // 源字段 gdrshb 是「百分比数值」：正数不带 + 号（如 12.09），负数带 - 号（如 -3.21）。
            // 直接拼「较上期 12.09%」看不出增减，这里显式转成「增加 / 减少 / 持平」。
            let changeText: String
            if let v = num(g["gdrshb"]) {
                if v > 0 { changeText = String(format: "较上期增加 %.2f%%", v) }
                else if v < 0 { changeText = String(format: "较上期减少 %.2f%%", abs(v)) }
                else { changeText = "较上期持平" }
            } else {
                changeText = ""
            }
            out.append(.init(id: "gdrs", label: "股东户数", value: dash(g["gdrs"]), sub: changeText))
        }
        if !str(g["rjcg"]).isEmpty { out.append(.init(id: "rjcg", label: "人均持股", value: dash(g["rjcg"]), sub: "")) }
        return out
    }

    // MARK: - 主营构成

    static func parseMainBusiness(_ raw: Any?) -> [StockMainBusinessPeriod] {
        guard let arr = raw as? [[String: Any]] else { return [] }
        let titles: [String: String] = ["sector": "分行业", "region": "分地区", "product": "分产品"]
        return arr.compactMap { period -> StockMainBusinessPeriod? in
            let date = str(period["date"])
            guard !date.isEmpty, let detail = period["detail"] as? [[String: Any]] else { return nil }
            let groups = detail.compactMap { group -> StockMainBusinessGroup? in
                let kind = str(group["type"])
                var entries = group["detail"] as? [[String: Any]] ?? []
                if let others = group["others"] as? [[String: Any]] { entries.append(contentsOf: others) }
                var seen = Set<String>()
                let items = entries.compactMap { row -> StockMainBusinessItem? in
                    let name = str(row["name"]).trimmingCharacters(in: .whitespacesAndNewlines)
                    let pct = num(row["zb"]) ?? 0
                    guard !name.isEmpty, pct > 0, seen.insert(name).inserted else { return nil }
                    return StockMainBusinessItem(name: name, incomeText: dash(row["income"]), percent: pct)
                }.sorted { $0.percent > $1.percent }
                guard !items.isEmpty else { return nil }
                return StockMainBusinessGroup(kind: kind, title: titles[kind] ?? "主营构成", items: items)
            }
            guard !groups.isEmpty else { return nil }
            return StockMainBusinessPeriod(date: date, groups: groups)
        }
    }

    // MARK: - 行业对比

    static func parseIndustryCompare(_ hydb: [String: Any]) -> StockIndustryCompare? {
        guard let stock = hydb["stock"] as? [String: Any], !stock.isEmpty else { return nil }
        let hy = hydb["hy"] as? [String: Any] ?? [:]
        let hmax = hydb["hymax"] as? [String: Any] ?? [:]
        let hmin = hydb["hymin"] as? [String: Any] ?? [:]
        let defs: [(id: String, label: String, field: String, unit: String)] = [
            ("eps", "每股收益", "mgsy", "元"),
            ("roe", "净资产收益率", "jzcsyl", "%"),
            ("debt", "资产负债率", "Fzcfzl", "%"),
            ("gross", "毛利率", "Fmll", "%"),
            ("pe", "市盈率", "syl", "倍"),
            ("pb", "市净率", "sjl", "倍"),
        ]
        func fmt(_ v: Double?, _ unit: String) -> String {
            guard let v else { return "--" }
            if unit == "%" { return String(format: "%.2f%%", v) }
            return String(format: "%.2f", v) + unit
        }
        let metrics = defs.compactMap { d -> StockIndustryMetric? in
            let c = num(stock[d.field])
            let a = num(hy[d.field])
            let hi = num(hmax[d.field])
            let lo = num(hmin[d.field])
            guard c != nil || a != nil || hi != nil || lo != nil else { return nil }
            return StockIndustryMetric(
                id: d.id, label: d.label,
                companyText: fmt(c, d.unit), averageText: fmt(a, d.unit),
                maxText: fmt(hi, d.unit), minText: fmt(lo, d.unit),
                companyValue: c, averageValue: a, maxValue: hi, minValue: lo)
        }
        guard !metrics.isEmpty else { return nil }
        return StockIndustryCompare(
            industryName: str(hydb["hyname"]),
            reportDate: str(hydb["date"]).isEmpty ? str(stock["date"]) : str(hydb["date"]),
            metrics: metrics)
    }

    // MARK: - 财务指标

    static func parseFinancials(financeMainText: String?, zyzb: [String: Any]) -> StockOverviewFinancials {
        var main: [String: Any] = [:]
        var dataInner: [String: Any] = [:]
        if let financeMainText,
           let d = financeMainText.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
           let data = json["data"] as? [String: Any],
           let inner = data["data"] as? [String: Any] {
            dataInner = inner
            main = inner
        }
        let ylnl = main["ylnl"] as? [String: Any] ?? [:]
        let cwfx = main["cwfx"] as? [String: Any] ?? [:]
        let yynl = main["yynl"] as? [String: Any] ?? [:]

        func latestValue(_ raw: Any?) -> Double? {
            guard let series = raw as? [String: Any] else { return nil }
            if let single = series["single"] as? [[String: Any]], let row = latestRow(single) {
                return num(row["value"])
            }
            return nil
        }
        func latestField(_ series: Any?, preferred: Set<String>) -> Double? {
            guard let dict = series as? [String: Any] else { return nil }
            let rows = dict.values.compactMap { $0 as? [[String: Any]] }.flatMap { $0 }
            // 只保留合法的 EndDate 行；最新报告期优先
            let sorted = rows.compactMap { row -> (Int, [String: Any])? in
                guard let d = num(row["EndDate"]) else { return nil }
                return (Int(d), row)
            }.sorted { $0.0 > $1.0 }
            for (_, row) in sorted {
                for key in preferred {
                    if let v = num(row[key]) { return v }
                }
                // 源结构可能把指标放在某一行里的第一个数值字段（跳过元数据）
                let skip: Set<String> = ["EndDate", "EndStr", "ReportType", "TBBD"]
                for (k, v) in row where !skip.contains(k) {
                    if let n = num(v) { return n }
                }
            }
            return nil
        }
        func fmt(_ v: Double?) -> String {
            guard let v else { return "—" }
            return String(format: "%.2f", v)
        }
        let roe = latestValue(ylnl["ROE"] ?? [:]) ?? num(zyzb["jzcsyl"])
        let roa = latestValue(ylnl["ROA"] ?? [:])
        let netMargin = latestValue(ylnl["NetProfitRatio"] ?? [:])
        let eps = latestValue(ylnl["EPS"] ?? [:]) ?? num(zyzb["mgsy"])
        let currentRatio = latestField(cwfx["ldbl"], preferred: ["CurrentRatio"])
        let quickRatio = latestField(cwfx["sdbl"], preferred: ["QuickRatio"])
        let equityMultiplier = latestField(cwfx["qycs"], preferred: ["EquityMultipler", "EquityMultiplier"])
        let assetTurnover = latestValue(yynl["TotalAssetTRate"] ?? [:])
        let inventoryTurnover = latestValue(yynl["InventoryTRate"] ?? [:])
        let operatingCycle = latestValue(yynl["OperCycle"] ?? [:])

        let profitability = [
            StockFinancialIndicator(label: "净资产收益率", value: fmt(roe)),
            StockFinancialIndicator(label: "总资产收益率", value: fmt(roa)),
            StockFinancialIndicator(label: "净利率", value: fmt(netMargin)),
            StockFinancialIndicator(label: "每股收益", value: fmt(eps)),
        ]
        let operations = [
            StockFinancialIndicator(label: "流动比率", value: fmt(currentRatio)),
            StockFinancialIndicator(label: "速动比率", value: fmt(quickRatio)),
            StockFinancialIndicator(label: "产权比率", value: fmt(equityMultiplier)),
            StockFinancialIndicator(label: "总资产周转率", value: fmt(assetTurnover)),
            StockFinancialIndicator(label: "存货周转率", value: fmt(inventoryTurnover)),
            StockFinancialIndicator(label: "营业周期(天)", value: fmt(operatingCycle)),
        ]
        _ = dataInner
        return StockOverviewFinancials(reportDate: str(zyzb["date"]), profitability: profitability, operations: operations)
    }

    private static func latestRow(_ rows: [[String: Any]]) -> [String: Any]? {
        rows.filter { num($0["EndDate"]) != nil }
            .max { (num($0["EndDate"]) ?? 0) < (num($1["EndDate"]) ?? 0) }
    }

    // MARK: - 分红 / 股东 / 高管 / 概念

    static func parseDividends(_ raw: Any?) -> [StockDividend] {
        guard let arr = raw as? [[String: Any]] else { return [] }
        return arr.prefix(3).compactMap { row in
            let content = str(row["content"]).trimmingCharacters(in: .whitespacesAndNewlines)
            let date = str(row["date"]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !content.isEmpty || !date.isEmpty else { return nil }
            return StockDividend(nd: str(row["nd"]), date: date, content: content.isEmpty ? "—" : content)
        }
    }

    static func parseShareholderCounts(_ raw: Any?) -> [StockShareholderCount] {
        guard let arr = raw as? [[String: Any]] else { return [] }
        let rows = arr.compactMap { row -> StockShareholderCount? in
            let date = str(row["date"]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !date.isEmpty else { return nil }
            let countText = dash(row["gdrs"])
            let change = num(row["gdrshb"])
            let avgRaw = str(row["gj"]).trimmingCharacters(in: .whitespacesAndNewlines)
            let avgText = (avgRaw.isEmpty || avgRaw == "--") ? "--" : avgRaw + "万"
            return StockShareholderCount(
                date: date, countText: countText,
                countValue: parseChineseNumber(countText),
                changePct: change,
                avgMarketCapText: avgText,
                avgValue: num(avgRaw))
        }.sorted { $0.date < $1.date }
        return Array(rows.suffix(6))
    }

    static func parseShareholderGroups(_ gdRoot: [String: Any]?) -> [StockShareholderGroup] {
        guard let root = gdRoot else { return [] }
        let defs: [(kind: String, title: String, key: String)] = [
            ("top", "十大股东", "shidagudong"),
            ("float", "十大流通股东", "liutonggudong"),
            ("fund", "基金持仓", "jijinchigu"),
        ]
        return defs.compactMap { d -> StockShareholderGroup? in
            guard let list = root[d.key] as? [[String: Any]], let latest = list.last else { return nil }
            let date = str(latest["date"])
            let rawItems = latest["list"] as? [[String: Any]] ?? []
            var seen = Set<String>()
            let items: [StockShareholderItem] = rawItems.prefix(10).enumerated().compactMap { idx, row in
                let name = str(row["gd"]).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty, seen.insert(name).inserted else { return nil }
                let bd = str(row["bd"]).trimmingCharacters(in: .whitespacesAndNewlines)
                let changeText = bd.isEmpty || bd == "--" ? "—" : (num(bd).map { String(format: "%+.2f", $0) } ?? bd)
                return StockShareholderItem(
                    rank: idx + 1, name: name, sharesText: dash(row["cgs"]),
                    ratioPct: num(row["zb"]), changeText: changeText)
            }
            guard !items.isEmpty else { return nil }
            return StockShareholderGroup(kind: d.kind, title: d.title, date: date, items: items)
        }
    }

    static func parseExecutives(_ raw: Any?) -> [StockExecutive] {
        guard let arr = raw as? [[String: Any]] else { return [] }
        var seen = Set<String>()
        return arr.compactMap { row -> StockExecutive? in
            let name = str(row["gg"]).trimmingCharacters(in: .whitespacesAndNewlines)
            let role = str(row["zw"]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, seen.insert(name + "|" + role).inserted else { return nil }
            return StockExecutive(name: name, role: role, sharesText: dash(row["cgs"]), salaryText: dash(row["xc"]))
        }.prefix(5).map { $0 }
    }

    static func buildConceptGroups(_ concepts: [StockOverviewConcept]) -> [StockConceptGroup] {
        var order: [String] = []
        var map: [String: [String]] = [:]
        for c in concepts {
            let tag = c.tag.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = tag.isEmpty ? "其他概念" : normalizeTag(tag)
            if map[key] == nil { order.append(key); map[key] = [] }
            map[key]?.append(c.name)
        }
        return order.map { StockConceptGroup(label: $0, names: map[$0] ?? []) }
            .sorted { a, b in
                if a.count != b.count { return a.count > b.count }
                return a.label < b.label
            }
    }

    static func normalizeTag(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // 涨停13 → 涨停 13；走势最相关保持不变
        var digits = ""
        var prefix = s
        while let last = prefix.last, last.isNumber {
            digits = String(last) + digits
            prefix.removeLast()
        }
        guard !digits.isEmpty, !prefix.isEmpty else { return s }
        return prefix + " " + digits
    }

    // MARK: - 标量 / 数字工具

    static func str(_ v: Any?) -> String {
        if let s = v as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let n = v as? NSNumber { return n.stringValue }
        return ""
    }

    static func dash(_ v: Any?) -> String {
        let s = str(v)
        return s.isEmpty || s == "--" || s == "-" ? "--" : s
    }

    static func num(_ v: Any?) -> Double? {
        if let n = v as? NSNumber { return n.doubleValue.isFinite ? n.doubleValue : nil }
        if let s = v as? String {
            let cleaned = s.replacingOccurrences(of: ",", with: "")
                .replacingOccurrences(of: "%", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty, cleaned != "--", cleaned != "-" else { return nil }
            return Double(cleaned)
        }
        return nil
    }

    static func numText(_ s: String) -> Double? {
        num(s)
    }

    static func parseChineseNumber(_ raw: String) -> Double? {
        let s = raw.replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "万股", with: "")
            .replacingOccurrences(of: "万户", with: "")
            .replacingOccurrences(of: "万", with: "")
            .replacingOccurrences(of: "户", with: "")
            .replacingOccurrences(of: "亿元", with: "")
            .replacingOccurrences(of: "亿", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return Double(s)
    }

    static func formatMoney(_ v: Double) -> String {
        let absV = abs(v)
        if absV >= 1e12 { return String(format: "%.2f万亿", v / 1e12) }
        if absV >= 1e8 { return String(format: "%.2f亿", v / 1e8) }
        if absV >= 1e4 { return String(format: "%.2f万", v / 1e4) }
        return String(format: "%.2f", v)
    }
}
