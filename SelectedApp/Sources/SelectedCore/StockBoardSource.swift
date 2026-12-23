import Foundation

/// 个股所属的一个板块（行业 / 概念 / 地域）及其板块行情。
///
/// 行情字段来自东财 `ulist.np/get`（按板块代码 `90.BKxxxx` 取）；**匹配不到东财板块代码的
/// 条目行情记 `nil`**（仍展示名称与标签，界面显示「—」而不是 0）。
public struct StockBoardQuote: Equatable, Sendable, Identifiable {
    public enum Kind: String, Sendable {
        case industry, concept, area
    }

    /// 东财板块代码（`BK1283` 这种）；未匹配到 → 空串
    public let code: String
    public let name: String
    public let kind: Kind
    /// 行业层级（1 = 一级行业 …）；概念 / 地域为 0
    public let level: Int
    /// 概念标签（腾讯给，如「涨停15」）；可为空
    public let tag: String
    /// 板块涨跌幅（%）；无行情 → nil
    public let changePct: Double?
    /// 板块主力净流入（元）；无行情 → nil
    public let mainNet: Double?
    /// 板块内上涨 / 下跌家数；无行情 → nil
    public let upCount: Int?
    public let downCount: Int?

    public var id: String { "\(kind.rawValue):\(name)" }
    public var hasQuote: Bool { changePct != nil }
}

/// 个股「板块分析」的合并结果。
public struct StockBoardAnalysis: Equatable, Sendable {
    public let code: String
    /// 行业链：从最上级到最细级（如 银行 → 股份制银行Ⅱ）
    public let industries: [StockBoardQuote]
    /// 关联概念（已剔除风格/指数类标签，如 融资融券、深股通、MSCI）
    public let concepts: [StockBoardQuote]
    /// 地域板块（如 广东）
    public let areas: [StockBoardQuote]

    /// 末端行业 = 「所属行业」
    public var primaryIndustry: StockBoardQuote? { industries.last }
    /// 上级行业（不含末端，从高到低）
    public var parentIndustries: [StockBoardQuote] {
        industries.count > 1 ? Array(industries.dropLast()) : []
    }
}

/// 腾讯自选股 `jiankuang` 的公司概况（所属行业链 / 概念 / 地域）。
struct StockBoardProfile: Equatable {
    struct Plate: Equatable { let name: String; let level: Int }
    struct Concept: Equatable { let name: String; let tag: String }
    let plates: [Plate]
    let concepts: [Concept]
    let area: String
}

/// 个股「板块分析」取数：
///
/// 1. 腾讯自选股 `jiankuang` 的 `gsjj`（公司概况）：行业链（level 1→2）+ 概念（带「涨停N」标签）+ 地域；
/// 2. 东财 F10 `CoreConception` 的 `ssbk`：板块名称 → 东财板块代码（`BKxxxx`）；
/// 3. 东财 `ulist.np/get` 批量取这些板块的**涨跌幅 / 主力净流入 / 涨跌家数 / 领涨股**。
///
/// ## 为什么是三条链路拼起来
/// 腾讯给的是**结构化且干净**的行业/概念归属（不含「融资融券」「深股通」这类行情衍生标签之外的噪音）；
/// 但腾讯不直接给板块涨跌幅；东财 `ulist` 按板块代码给行情 —— 代码只能从东财 F10 的 `ssbk` 里按名称匹配。
/// 匹配不到的条目照样展示（无行情），**不猜代码**。
///
/// ⚠ 只做展示：不参与评分 / 不参与筛选。
public enum StockBoardSource {

    static let tencentReferer = DataSourceEndpoints.tencentKLineReferer   // https://gu.qq.com
    static let f10Referer = DataSourceEndpoints.eastmoneyF10Referer
    static let push2Referer = DataSourceEndpoints.eastmoneyReferer

    // MARK: - 代码映射

    /// 6 位 A 股代码 → F10 代码前缀（`SH600519` / `SZ000001` / `BJ430047`）
    public static func f10Code(_ code: String) -> String? {
        guard DataSourceEndpoints.isSixDigitCode(code) else { return nil }
        switch code.first! {
        case "6": return "SH" + code
        case "0", "3": return "SZ" + code
        case "4", "8", "9": return "BJ" + code
        default: return nil
        }
    }

    /// 6 位 A 股代码 → 腾讯代码（`sh600519` / `sz000001` / `bj430047`）
    public static func tencentCode(_ code: String) -> String? {
        f10Code(code)?.lowercased()
    }

    // MARK: - URL

    static func profileURL(tencentCode: String) -> String {
        DataSourceEndpoints.tencentStockProfile + "?code=\(tencentCode)&_appver=9.4"
    }

    static func coreURL(f10Code: String) -> String {
        DataSourceEndpoints.eastmoneyF10Core + "?code=\(f10Code)"
    }

    static func quotesURL(secids: [String]) -> String {
        DataSourceEndpoints.eastmoneyPush2 + "/api/qt/ulist.np/get?fltt=2&invt=2"
            + "&secids=\(secids.joined(separator: ","))"
            + "&fields=f2,f3,f12,f14,f62,f104,f105,f106,f128"
    }

    // MARK: - 抓取

    /// 抓一只股票的板块分析。`nil` = 腾讯公司概况没拿到（主结构缺失）。
    public static func fetch(_ code: String) -> StockBoardAnalysis? {
        DataSourceRegistry.timed(.stockBoards) { fetchImpl(code) }
    }

    static func fetchImpl(_ code: String) -> StockBoardAnalysis? {
        guard let tc = tencentCode(code), let f10 = f10Code(code) else { return nil }

        guard let pText = DataSources.httpGet(profileURL(tencentCode: tc),
                                              referer: tencentReferer),
              let profile = parseProfile(pText) else {
            DataSources.logDataSource("stockboard", "profile_failed", code)
            return nil
        }
        DataSources.throttleAfterNetwork()

        // 东财 F10：名称 → 板块代码（失败不致命：概念/行业照常展示，只是没有行情）
        var codeMap: [String: String] = [:]
        if let cText = DataSources.httpGet(coreURL(f10Code: f10), referer: f10Referer),
           let parsed = parseCoreCodes(cText) {
            codeMap = parsed
        }
        DataSources.throttleAfterNetwork()

        // 组装条目（先给代码，再批量取行情）
        var used = Set<String>()
        func codeFor(_ name: String) -> String {
            guard let c = matchCode(name: name, in: codeMap, excluding: used) else { return "" }
            used.insert(c)
            return c
        }

        var industries: [StockBoardQuote] = []
        for p in profile.plates {
            industries.append(StockBoardQuote(code: codeFor(p.name), name: p.name,
                                              kind: .industry, level: p.level, tag: "",
                                              changePct: nil, mainNet: nil,
                                              upCount: nil, downCount: nil))
        }
        var concepts: [StockBoardQuote] = []
        var seenConcept = Set<String>()
        for c in profile.concepts where !shouldHideConcept(c.name) {
            let key = normalize(c.name)
            guard seenConcept.insert(key).inserted else { continue }
            concepts.append(StockBoardQuote(code: codeFor(c.name), name: c.name,
                                            kind: .concept, level: 0, tag: c.tag,
                                            changePct: nil, mainNet: nil,
                                            upCount: nil, downCount: nil))
        }
        var areas: [StockBoardQuote] = []
        if !profile.area.isEmpty {
            areas.append(StockBoardQuote(code: codeFor(profile.area), name: profile.area,
                                         kind: .area, level: 0, tag: "",
                                         changePct: nil, mainNet: nil,
                                         upCount: nil, downCount: nil))
        }

        // 批量取行情：按 40 个一组取全部已映射板块（不再截断，展开全部也有行情）
        let codes = Array(Set((industries + concepts + areas).map(\.code).filter { !$0.isEmpty })).sorted()
        var quotes: [String: BoardQuoteLite] = [:]
        var offset = 0
        while offset < codes.count {
            let chunk = Array(codes[offset..<min(offset + 40, codes.count)])
            let secids = chunk.map { "90." + $0 }
            if let qText = DataSources.httpGet(quotesURL(secids: secids),
                                               referer: push2Referer),
               let parsed = parseBoardQuotes(qText) {
                quotes.merge(parsed) { _, new in new }
            }
            DataSources.throttleAfterNetwork()
            offset += 40
        }

        // 腾讯板块排行兜底：F10 名称映射漏掉的行业/概念/地域，以及东财行情缺失的条目，
        // 用全量板块排行按名称补齐涨跌幅 / 涨跌家数 / 主力净额（对齐爱盯盘）。
        var rankFallback: [String: BoardQuoteLite] = [:]
        let missIndustry = industries.contains { quotes[$0.code] == nil }
        let missConcept = concepts.contains { quotes[$0.code] == nil }
        let missArea = areas.contains { quotes[$0.code] == nil }
        if missIndustry { rankFallback.merge(fetchTencentRanks(kind: "hy")) { _, new in new } }
        if missConcept { rankFallback.merge(fetchTencentRanks(kind: "gn")) { _, new in new } }
        if missArea { rankFallback.merge(fetchTencentRanks(kind: "area")) { _, new in new } }

        func attach(_ b: StockBoardQuote) -> StockBoardQuote {
            var q = quotes[b.code]
            if q == nil {
                q = rankFallback[normalize(b.name)]
            }
            guard let q else { return b }
            return StockBoardQuote(code: b.code, name: b.name, kind: b.kind, level: b.level,
                                   tag: b.tag, changePct: q.changePct, mainNet: q.mainNet,
                                   upCount: q.upCount, downCount: q.downCount)
        }
        return StockBoardAnalysis(code: code,
                                  industries: industries.map(attach),
                                  concepts: concepts.map(attach),
                                  areas: areas.map(attach))
    }

    // MARK: - 腾讯板块排行兜底（行业 / 概念 / 地域全量）

    static let tencentRankBase = "https://proxy.finance.qq.com/ifzqgtimg/appstock/fundflow/Fundflow"

    static func tencentRankURL(kind: String) -> String {
        let ep: String
        switch kind {
        case "gn": ep = "getGnRank"
        case "area": ep = "getAreaRank"
        default: ep = "getHyRank"
        }
        return "\(tencentRankBase)/\(ep)?t=zljlr&o=1"
    }

    /// 腾讯板块排行（单位：万元 → 元）；返回（归一化名称 → 行情）。
    static func fetchTencentRanks(kind: String) -> [String: BoardQuoteLite] {
        guard let text = DataSources.httpGet(tencentRankURL(kind: kind),
                                             timeout: 10, referer: tencentReferer) else { return [:] }
        return parseTencentRanks(text)
    }

    static func parseTencentRanks(_ text: String) -> [String: BoardQuoteLite] {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = json["data"] as? [String: Any],
              let rows = payload["data"] as? [[String: Any]] else { return [:] }
        var out: [String: BoardQuoteLite] = [:]
        for r in rows {
            let name = DataSources.pyStr(r["name"])
            guard !name.isEmpty, let pct = num(r["zdf"]) else { continue }
            let mainWan = num(r["zljlr"]) ?? 0
            var up: Int?
            var down: Int?
            if let zgb = r["zgb"] as? String {
                let parts = zgb.split(separator: "/")
                if parts.count == 2 {
                    up = Int(parts[0].trimmingCharacters(in: .whitespaces))
                    down = Int(parts[1].trimmingCharacters(in: .whitespaces))
                }
            }
            let lead = (r["lzg"] as? [String: Any]).map { DataSources.pyStr($0["name"]) } ?? ""
            out[normalize(name)] = BoardQuoteLite(changePct: pct, mainNet: mainWan * 10_000,
                                                  upCount: up, downCount: down, leaderName: lead)
        }
        return out
    }

    // MARK: - 解析（纯函数）

    /// 腾讯 `jiankuang` → 公司概况（`data.gsjj`）。
    ///
    /// 腾讯回包的外层可能套一层 `data.code` 之类（实测 `data.gsjj` 直接可读）——
    /// 这里只在 `data` 下找 `gsjj`，找不到再往下找一层 `data`，不递归乱扫。
    static func parseProfile(_ text: String) -> StockBoardProfile? {
        guard let data = text.data(using: .utf8),
              let any = try? JSONSerialization.jsonObject(with: data),
              let obj = any as? [String: Any] else { return nil }
        guard let gsjj = findGSJJ(obj) else { return nil }
        let platesRaw = gsjj["plate"] as? [[String: Any]] ?? []
        var plates: [StockBoardProfile.Plate] = []
        for p in platesRaw {
            let name = DataSources.pyStr(p["name"])
            guard !name.isEmpty else { continue }
            let level = Int((p["level"] as? String) ?? "") ?? (p["level"] as? NSNumber)?.intValue ?? 0
            plates.append(.init(name: name, level: level))
        }
        let conceptsRaw = gsjj["concept"] as? [[String: Any]] ?? []
        var concepts: [StockBoardProfile.Concept] = []
        for c in conceptsRaw {
            let name = DataSources.pyStr(c["name"])
            guard !name.isEmpty else { continue }
            concepts.append(.init(name: name, tag: DataSources.pyStr(c["tag"])))
        }
        let areaRaw = gsjj["area"] as? [[String: Any]] ?? []
        let area = areaRaw.compactMap { s -> String? in
            let n = DataSources.pyStr(s["name"])
            return n.isEmpty ? nil : n
        }.first ?? ""
        // 行业链为空 = 这不是一只 A 股个股（或结构变了）→ 判失败
        guard !plates.isEmpty else { return nil }
        return StockBoardProfile(plates: plates, concepts: concepts, area: area)
    }

    /// 在顶层或 `data` 下一层找 `gsjj`（腾讯回包实测 `data.gsjj`）
    static func findGSJJ(_ obj: [String: Any]) -> [String: Any]? {
        if let g = obj["gsjj"] as? [String: Any] { return g }
        if let d = obj["data"] as? [String: Any] {
            if let g = d["gsjj"] as? [String: Any] { return g }
            if let d2 = d["data"] as? [String: Any], let g = d2["gsjj"] as? [String: Any] { return g }
        }
        return nil
    }

    /// 东财 F10 `CoreConception` →（规范化板块名 → `BKxxxx`）。
    ///
    /// `BOARD_CODE` 是纯数字（`1283` / `475`）→ 补成 `BK1283` / `BK0475`（东财板块代码固定 4 位数字）。
    /// 同名取 `BOARD_RANK` 更靠前的那个。
    static func parseCoreCodes(_ text: String) -> [String: String]? {
        guard let data = text.data(using: .utf8),
              let any = try? JSONSerialization.jsonObject(with: data),
              let obj = any as? [String: Any],
              let arr = obj["ssbk"] as? [[String: Any]] else { return nil }
        var rows: [(rank: Int, name: String, code: String)] = []
        for r in arr {
            let name = DataSources.pyStr(r["BOARD_NAME"])
            let raw = DataSources.pyStr(r["BOARD_CODE"])
            guard !name.isEmpty, !raw.isEmpty, raw.allSatisfy({ $0.isASCII && $0.isNumber })
            else { continue }
            let padded = raw.count < 4 ? String(repeating: "0", count: 4 - raw.count) + raw : raw
            let rank = (r["BOARD_RANK"] as? NSNumber)?.intValue ?? 9999
            rows.append((rank, normalize(name), "BK" + padded))
        }
        guard !rows.isEmpty else { return nil }
        rows.sort { $0.rank < $1.rank }
        var map: [String: String] = [:]
        for r in rows where map[r.name] == nil { map[r.name] = r.code }
        return map
    }

    struct BoardQuoteLite: Equatable {
        let changePct: Double
        let mainNet: Double
        let upCount: Int?
        let downCount: Int?
        let leaderName: String
    }

    /// 东财 `ulist.np/get`（板块行情）→（`BKxxxx` → 行情）
    static func parseBoardQuotes(_ text: String) -> [String: BoardQuoteLite]? {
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
            return [:]
        }
        var out: [String: BoardQuoteLite] = [:]
        for r in raw {
            guard let code = r["f12"] as? String, code.hasPrefix("BK") else { continue }
            guard let pct = num(r["f3"]) else { continue }
            out[code] = BoardQuoteLite(
                changePct: pct,
                mainNet: num(r["f62"]) ?? 0,
                upCount: intNum(r["f104"]),
                downCount: intNum(r["f105"]),
                leaderName: DataSources.pyStr(r["f128"]))
        }
        return out
    }

    // MARK: - 名称匹配

    /// 归一化：去掉尾缀（概念 / 板块 / 指数 / 行业 / Ⅱ Ⅲ II III / 下划线）与空白、转小写。
    static func normalize(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for suffix in ["概念", "板块", "指数", "行业", "Ⅲ", "Ⅱ", "III", "II", "_"] where s.hasSuffix(suffix) {
            s = String(s.dropLast(suffix.count))
        }
        return s.replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "　", with: "")
            .lowercased()
    }

    /// 名称 → 东财板块代码（已在 `used` 里的不重复匹配）。
    /// 先精确后包含（包含要求较短串 ≥ 2 个字符，防「银行」误吞一切）。
    static func matchCode(name: String, in map: [String: String],
                          excluding used: Set<String>) -> String? {
        let n = normalize(name)
        guard !n.isEmpty else { return nil }
        if let c = map[n], !used.contains(c) { return c }
        let candidates = map.filter { !used.contains($0.value) }
            .sorted { $0.key.count > $1.key.count }
        for (k, c) in candidates {
            guard k.count >= 2, n.count >= 2 else { continue }
            if k == n || k.contains(n) || n.contains(k) { return c }
        }
        return nil
    }

    /// 风格 / 指数类「伪概念」：不是题材，滤掉（对齐爱盯盘的黑名单口径 + 实测补充）。
    static let hiddenConcepts: Set<String> = [
        "融资融券", "转融券标的", "转融通", "深股通", "沪股通", "港股通", "AH股",
        "大盘股", "中盘股", "小盘股", "高价股", "低价股", "百元股", "破净股",
        "MSCI概念", "纳入富时罗素", "标普概念", "标普道琼斯中国", "科创企业同股同权",
        "昨日高振幅", "昨日大额成交", "昨日涨停", "昨日连板",
    ]

    static func shouldHideConcept(_ name: String) -> Bool {
        if hiddenConcepts.contains(name) { return true }
        return name.hasSuffix("股通") || name.hasSuffix("新高") || name.hasSuffix("新低")
    }

    static func num(_ v: Any?) -> Double? {
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String, let d = Double(s) { return d }
        return nil
    }

    static func intNum(_ v: Any?) -> Int? {
        if let n = v as? NSNumber { return n.intValue }
        if let s = v as? String, let i = Int(s) { return i }
        return nil
    }
}