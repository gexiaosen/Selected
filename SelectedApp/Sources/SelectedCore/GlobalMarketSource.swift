import Foundation

// MARK: - 全球行情（美股 / 美股 ETF / 港股 ETF / 期货）
//
// 爱盯盘吸收第五批：用东财 push2delay2 的公开快照补上跨市场视野。
// 列表走 `ulist.np/get` 一次批量取（每页签 8~10 只，1 个请求），
// 点击某行再走 `stock/get` 取「资料」（行业 / 地区 / 每股净资产 / 股本 / 市值等慢字段）。
// 第六批起并入自选 / 提醒：自选里统一用 `watchCode` 落库（美股 / 期货 = secid，
// 港股 ETF = 5 位原始代码，与既有港股口径一致），行情走同一套 GlobalMarketSource，
// 适配成 `StockQuote` 后端与 A 股共用展示与提醒判据；全球标的无涨跌停价。

public enum GlobalMarketTab: String, CaseIterable, Identifiable, Sendable {
    case usStocks
    case usETFs
    case hkETFs
    case futures
    case globalIndices

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .usStocks: return "美股"
        case .usETFs: return "美股 ETF"
        case .hkETFs: return "港股 ETF"
        case .futures: return "期货"
        case .globalIndices: return "全球指数"
        }
    }

    public var subtitle: String {
        switch self {
        case .usStocks: return "美股龙头 · 延迟行情"
        case .usETFs: return "指数 / 行业 / 商品 ETF"
        case .hkETFs: return "港股指数与宽基 ETF"
        case .futures: return "股指 / 商品 / 汇率"
        case .globalIndices: return "港股 / 美股 / 亚欧主要指数"
        }
    }
}

/// 一个全球标的（静态目录项）。`secid` 是东财行情标识（如 `105.AAPL` / `116.02800`）。
public struct GlobalInstrument: Identifiable, Equatable, Hashable, Sendable {
    public let secid: String
    public let code: String
    public let name: String
    public let tab: GlobalMarketTab
    /// 补充说明（指数跟踪 / 品种备注，展示在资料区）
    public let note: String

    public var id: String { secid }

    public init(secid: String, code: String, name: String, tab: GlobalMarketTab, note: String = "") {
        self.secid = secid
        self.code = code
        self.name = name
        self.tab = tab
        self.note = note
    }

    /// 东财统一行情页（资料入口；由用户在界面主动点击才打开）。
    public var detailPageURL: String { "https://quote.eastmoney.com/unify/r/\(secid)" }

    /// 自选 / 提醒里的统一标识：美股 / 美股 ETF / 期货用东财 secid（如 `105.AAPL` / `103.NQ00Y`），
    /// 港股 ETF 用 5 位原始代码（如 `02800`，与既有港股自选口径一致）。
    public var watchCode: String {
        switch tab {
        case .hkETFs: return code
        case .usStocks, .usETFs, .futures, .globalIndices: return secid
        }
    }

    /// 适配为 `StockQuote.market` 的短码（"us" / "hketf" / "fut"）；只用于展示与成交量格式判断。
    /// 港股 ETF 用 "hketf" 与港股个股（"hk"）区分，成交量按股数紧凑展示、不套 A 股「手」。
    public var quoteMarket: String {
        switch tab {
        case .hkETFs: return "hketf"
        case .usStocks, .usETFs: return "us"
        case .futures: return "fut"
        case .globalIndices: return "gidx"
        }
    }

    /// 提醒评估时所属市场（交易时段 / 工作日按该市场本地时间判定）。
    public var alertMarket: AlertMarket {
        switch tab {
        case .usStocks, .usETFs: return .us
        case .hkETFs: return .hk
        case .futures: return .futures
        case .globalIndices:
            if secid.hasPrefix("124.") || secid == "100.HSI" || secid == "100.HSCEI" { return .hk }
            if ["100.DJIA", "100.NDX", "100.SPX"].contains(secid) { return .us }
            return .futures
        }
    }

    /// 价格小数位：港股 ETF 3 位、美元离岸人民币 4 位、其余 2 位。
    public var priceDigits: Int {
        if tab == .hkETFs { return 3 }
        if code == "USDCNH" { return 4 }
        return 2
    }
}

/// 全球目录的一条搜索结果（`rank` 与本地股票 / 基金搜索的排序档位同口径）。
public struct GlobalSearchMatch: Equatable, Sendable {
    public let instrument: GlobalInstrument
    public let rank: Int

    public init(instrument: GlobalInstrument, rank: Int) {
        self.instrument = instrument
        self.rank = rank
    }
}

public enum GlobalMarketCatalog {
    public static let usStocks: [GlobalInstrument] = [
        .init(secid: "105.NVDA", code: "NVDA", name: "英伟达", tab: .usStocks, note: "AI 算力 GPU"),
        .init(secid: "105.AAPL", code: "AAPL", name: "苹果", tab: .usStocks, note: "消费电子"),
        .init(secid: "105.MSFT", code: "MSFT", name: "微软", tab: .usStocks, note: "云计算 / 软件"),
        .init(secid: "105.GOOGL", code: "GOOGL", name: "谷歌-A", tab: .usStocks, note: "搜索 / 云 / AI"),
        .init(secid: "105.AMZN", code: "AMZN", name: "亚马逊", tab: .usStocks, note: "电商 / AWS"),
        .init(secid: "105.META", code: "META", name: "Meta", tab: .usStocks, note: "社交 / AI"),
        .init(secid: "105.TSLA", code: "TSLA", name: "特斯拉", tab: .usStocks, note: "电动车 / 智能驾驶"),
        .init(secid: "105.AVGO", code: "AVGO", name: "博通", tab: .usStocks, note: "半导体 / 网络"),
        .init(secid: "105.AMD", code: "AMD", name: "超威半导体", tab: .usStocks, note: "CPU / GPU"),
        .init(secid: "105.NFLX", code: "NFLX", name: "奈飞", tab: .usStocks, note: "流媒体"),
    ]

    public static let usETFs: [GlobalInstrument] = [
        .init(secid: "105.QQQ", code: "QQQ", name: "纳指100ETF", tab: .usETFs, note: "Invesco · 纳斯达克 100"),
        .init(secid: "107.SPY", code: "SPY", name: "标普500ETF", tab: .usETFs, note: "SPDR · 标普 500"),
        .init(secid: "107.DIA", code: "DIA", name: "道指ETF", tab: .usETFs, note: "SPDR · 道琼斯工业"),
        .init(secid: "107.IWM", code: "IWM", name: "罗素2000ETF", tab: .usETFs, note: "iShares · 小盘股"),
        .init(secid: "105.SOXX", code: "SOXX", name: "半导体ETF", tab: .usETFs, note: "iShares · 半导体"),
        .init(secid: "105.SMH", code: "SMH", name: "半导体指数ETF", tab: .usETFs, note: "VanEck · 半导体"),
        .init(secid: "107.GLD", code: "GLD", name: "黄金ETF", tab: .usETFs, note: "SPDR · 现货黄金"),
        .init(secid: "107.SCHD", code: "SCHD", name: "红利股ETF", tab: .usETFs, note: "Schwab · 高股息"),
    ]

    public static let hkETFs: [GlobalInstrument] = [
        .init(secid: "116.02800", code: "02800", name: "盈富基金", tab: .hkETFs, note: "跟踪恒生指数"),
        .init(secid: "116.02828", code: "02828", name: "恒生中国企业", tab: .hkETFs, note: "跟踪国企指数"),
        .init(secid: "116.03033", code: "03033", name: "南方恒生科技", tab: .hkETFs, note: "跟踪恒生科技"),
        .init(secid: "116.03067", code: "03067", name: "安硕恒生科技", tab: .hkETFs, note: "iShares · 恒生科技"),
        .init(secid: "116.03110", code: "03110", name: "GX恒生股息", tab: .hkETFs, note: "恒生高股息"),
        .init(secid: "116.02822", code: "02822", name: "南方A50", tab: .hkETFs, note: "跟踪富时中国 A50"),
        .init(secid: "116.02823", code: "02823", name: "安硕A50", tab: .hkETFs, note: "iShares · 富时 A50"),
        .init(secid: "116.03188", code: "03188", name: "华夏沪深三百", tab: .hkETFs, note: "跟踪沪深 300"),
        .init(secid: "116.03433", code: "03433", name: "南方美国国债20", tab: .hkETFs, note: "20 年期美债 ETF"),
    ]

    public static let futures: [GlobalInstrument] = [
        .init(secid: "103.NQ00Y", code: "NQ00Y", name: "小型纳指当月连续", tab: .futures, note: "纳斯达克 100 期货"),
        .init(secid: "103.ES00Y", code: "ES00Y", name: "小型标普当月连续", tab: .futures, note: "标普 500 期货"),
        .init(secid: "101.GC00Y", code: "GC00Y", name: "COMEX黄金", tab: .futures, note: "黄金期货主力"),
        .init(secid: "102.CL00Y", code: "CL00Y", name: "NYMEX原油", tab: .futures, note: "WTI 原油期货"),
        .init(secid: "112.B00Y", code: "B00Y", name: "布伦特原油当月连续", tab: .futures, note: "布伦特原油期货"),
        .init(secid: "104.CN00Y", code: "CN00Y", name: "A50期指当月连续", tab: .futures, note: "富时中国 A50 期货"),
        .init(secid: "134.HTI_M", code: "HTI_M", name: "恒生科技指数期货主力", tab: .futures, note: "恒生科技期货"),
        .init(secid: "133.USDCNH", code: "USDCNH", name: "美元兑离岸人民币", tab: .futures, note: "离岸人民币汇率"),
        .init(secid: "122.XAU", code: "XAU", name: "黄金/美元", tab: .futures, note: "伦敦金现"),
        .init(secid: "118.AUTD", code: "AUTD", name: "黄金T+D", tab: .futures, note: "上金所黄金延期"),
    ]

    /// 全球主要指数（2026-12 指数行情页并入自选 / 提醒：可直接搜索添加与设提醒）。
    public static let globalIndices: [GlobalInstrument] = [
        .init(secid: "100.HSI", code: "HSI", name: "恒生指数", tab: .globalIndices, note: "香港 · 恒生指数"),
        .init(secid: "124.HSTECH", code: "HSTECH", name: "恒生科技指数", tab: .globalIndices, note: "香港 · 恒生科技"),
        .init(secid: "100.HSCEI", code: "HSCEI", name: "国企指数", tab: .globalIndices, note: "香港 · 恒生中国企业"),
        .init(secid: "100.DJIA", code: "DJIA", name: "道琼斯", tab: .globalIndices, note: "美国 · 道琼斯工业平均"),
        .init(secid: "100.NDX", code: "NDX", name: "纳斯达克", tab: .globalIndices, note: "美国 · 纳斯达克综合"),
        .init(secid: "100.SPX", code: "SPX", name: "标普500", tab: .globalIndices, note: "美国 · 标准普尔 500"),
        .init(secid: "100.N225", code: "N225", name: "日经225", tab: .globalIndices, note: "日本 · 日经 225"),
        .init(secid: "100.GDAXI", code: "GDAXI", name: "德国DAX30", tab: .globalIndices, note: "德国 · DAX 30"),
        .init(secid: "100.FTSE", code: "FTSE", name: "英国富时100", tab: .globalIndices, note: "英国 · 富时 100"),
        .init(secid: "100.FCHI", code: "FCHI", name: "法国CAC40", tab: .globalIndices, note: "法国 · CAC 40"),
        .init(secid: "100.KS11", code: "KS11", name: "韩国KOSPI", tab: .globalIndices, note: "韩国 · KOSPI"),
        .init(secid: "100.TWII", code: "TWII", name: "台湾加权", tab: .globalIndices, note: "中国台湾 · 加权指数"),
        .init(secid: "100.SENSEX", code: "SENSEX", name: "印度孟买SENSEX", tab: .globalIndices, note: "印度 · SENSEX"),
        .init(secid: "100.UDI", code: "UDI", name: "美元指数", tab: .globalIndices, note: "汇率 · 美元指数"),
    ]

    public static func instruments(for tab: GlobalMarketTab) -> [GlobalInstrument] {
        switch tab {
        case .usStocks: return usStocks
        case .usETFs: return usETFs
        case .hkETFs: return hkETFs
        case .futures: return futures
        case .globalIndices: return globalIndices
        }
    }

    public static var all: [GlobalInstrument] {
        usStocks + usETFs + hkETFs + futures + globalIndices
    }

    /// 按自选 / 提醒里的统一标识查目录（大小写不敏感）。
    public static func instrument(forWatchCode code: String) -> GlobalInstrument? {
        let c = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !c.isEmpty else { return nil }
        return all.first { $0.watchCode.caseInsensitiveCompare(c) == .orderedSame }
    }

    /// 宽容查找：统一标识、secid 或原始代码（如 AAPL / 02800 / NQ00Y）都能命中；
    /// 用于搜索与「直接添加」入口的规范化（A 股纯数字代码不会命中）。
    public static func instrument(forAnyCode code: String) -> GlobalInstrument? {
        let c = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !c.isEmpty else { return nil }
        if let exact = instrument(forWatchCode: c) { return exact }
        if let bySecid = all.first(where: { $0.secid.caseInsensitiveCompare(c) == .orderedSame }) {
            return bySecid
        }
        return all.first { $0.code.caseInsensitiveCompare(c) == .orderedSame }
    }

    /// 批量把自选代码解析成全球目录项（去重、忽略非全球代码）。
    public static func uniqueInstruments(forWatchCodes codes: [String]) -> [GlobalInstrument] {
        var seen = Set<String>()
        var out: [GlobalInstrument] = []
        for c in codes {
            guard let inst = instrument(forWatchCode: c) else { continue }
            if seen.insert(inst.secid).inserted { out.append(inst) }
        }
        return out
    }

    /// 自选搜索框用的全球目录搜索：按统一标识 / 原始代码 / 名称 / 类型 / 品种说明匹配。
    ///
    /// 排序与 A 股 / 基金搜索同一套口径：精确代码 0 > 代码前缀 1 > 名称前缀 2 > 其余包含 3；
    /// 同档按 `watchCode` 排序，保证结果稳定。空查询返回空数组。
    public static func search(_ rawQuery: String) -> [GlobalSearchMatch] {
        let q = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        let lower = q.lowercased()
        var out: [GlobalSearchMatch] = []
        for inst in all {
            let code = inst.watchCode
            let raw = inst.code
            let name = inst.name
            let tab = inst.tab.title
            let note = inst.note
            let codeHit = raw.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                || code.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            let nameHit = name.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            let tabHit = tab.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            let noteHit = note.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            guard codeHit || nameHit || tabHit || noteHit else { continue }
            let rank: Int
            if raw.lowercased() == lower || code.lowercased() == lower
                || name.lowercased() == lower {
                rank = 0
            } else if raw.lowercased().hasPrefix(lower) || code.lowercased().hasPrefix(lower) {
                rank = 1
            } else if name.lowercased().hasPrefix(lower) {
                rank = 2
            } else {
                rank = 3
            }
            out.append(GlobalSearchMatch(instrument: inst, rank: rank))
        }
        return out.sorted {
            $0.rank != $1.rank ? $0.rank < $1.rank
                : $0.instrument.watchCode < $1.instrument.watchCode
        }
    }

    /// 把东财批量快照按目录映射成自选列表的统一行情模型（键 = `watchCode`）。
    public static func stockQuotes(from fetched: [String: GlobalQuote],
                                   for instruments: [GlobalInstrument]) -> [String: StockQuote] {
        var out: [String: StockQuote] = [:]
        for inst in instruments {
            guard let q = fetched[inst.secid] else { continue }
            out[inst.watchCode] = q.stockQuote(market: inst.quoteMarket,
                                               fallbackName: inst.name)
        }
        return out
    }
}

/// 列表批量快照（`ulist.np/get`）。`price` 必有；其余字段源缺值时是 `nil`（不折成 0）。
public struct GlobalQuote: Equatable, Sendable {
    public let secid: String
    public let code: String
    public let name: String
    public let price: Double
    public let change: Double?
    public let changePercent: Double?
    public let open: Double?
    public let high: Double?
    public let low: Double?
    public let previousClose: Double?
    public let volume: Double?
    public let amount: Double?
    public let amplitude: Double?
    public let turnoverRate: Double?
    public let peRatio: Double?
    public let pbRatio: Double?
    public let marketCap: Double?
    public let floatMarketCap: Double?

    public init(secid: String, code: String, name: String, price: Double,
                change: Double?, changePercent: Double?,
                open: Double?, high: Double?, low: Double?, previousClose: Double?,
                volume: Double?, amount: Double?, amplitude: Double?, turnoverRate: Double?,
                peRatio: Double?, pbRatio: Double?, marketCap: Double?, floatMarketCap: Double?) {
        self.secid = secid
        self.code = code
        self.name = name
        self.price = price
        self.change = change
        self.changePercent = changePercent
        self.open = open
        self.high = high
        self.low = low
        self.previousClose = previousClose
        self.volume = volume
        self.amount = amount
        self.amplitude = amplitude
        self.turnoverRate = turnoverRate
        self.peRatio = peRatio
        self.pbRatio = pbRatio
        self.marketCap = marketCap
        self.floatMarketCap = floatMarketCap
    }

    /// 适配成自选 / 提醒共用的 `StockQuote`。
    ///
    /// 单位统一：东财 `amount` 是元 → `StockQuote.turnover` 是万元（除 10000）；
    /// 东财 `marketCap / floatMarketCap` 是元 → `StockQuote` 是亿元（除 1e8）；
    /// 全球标的没有 A 股板块涨跌停价，`limitUp / limitDown` 一律 nil（不触发涨跌停提醒）。
    public func stockQuote(market: String, fallbackName: String = "") -> StockQuote {
        let displayName = name.isEmpty ? fallbackName : name
        let preClose = previousClose ?? change.map { price - $0 } ?? price
        return StockQuote(
            market: market,
            code: code,
            name: displayName,
            currentPrice: price,
            previousClose: preClose,
            openPrice: open ?? 0,
            highPrice: high ?? 0,
            lowPrice: low ?? 0,
            volume: volume ?? 0,
            turnover: (amount ?? 0) / 1_0000,
            change: change ?? 0,
            changePercent: changePercent ?? 0,
            turnoverRate: turnoverRate,
            peRatio: peRatio,
            marketCap: marketCap.map { $0 / 1_0000_0000 },
            circulationMarketCap: floatMarketCap.map { $0 / 1_0000_0000 },
            amplitude: amplitude,
            volumeRatio: nil,
            pbRatio: pbRatio,
            limitUp: nil,
            limitDown: nil,
            quoteTime: nil)
    }
}

/// 单只资料（`stock/get`）：行业 / 地区 / 股本 / 每股净资产 / 行情时间等慢字段。
public struct GlobalDetail: Equatable, Sendable {
    public let secid: String
    public let code: String
    public let name: String
    public let price: Double
    public let change: Double?
    public let changePercent: Double?
    public let open: Double?
    public let high: Double?
    public let low: Double?
    public let previousClose: Double?
    public let volume: Double?
    public let amount: Double?
    public let amplitude: Double?
    public let turnoverRate: Double?
    public let peRatio: Double?
    public let pbRatio: Double?
    public let marketCap: Double?
    public let floatMarketCap: Double?
    public let bps: Double?
    public let totalShares: Double?
    public let floatShares: Double?
    public let industry: String
    public let region: String
    public let updatedAt: Date?

    public init(secid: String, code: String, name: String, price: Double,
                change: Double?, changePercent: Double?,
                open: Double?, high: Double?, low: Double?, previousClose: Double?,
                volume: Double?, amount: Double?, amplitude: Double?, turnoverRate: Double?,
                peRatio: Double?, pbRatio: Double?, marketCap: Double?, floatMarketCap: Double?,
                bps: Double?, totalShares: Double?, floatShares: Double?,
                industry: String, region: String, updatedAt: Date?) {
        self.secid = secid
        self.code = code
        self.name = name
        self.price = price
        self.change = change
        self.changePercent = changePercent
        self.open = open
        self.high = high
        self.low = low
        self.previousClose = previousClose
        self.volume = volume
        self.amount = amount
        self.amplitude = amplitude
        self.turnoverRate = turnoverRate
        self.peRatio = peRatio
        self.pbRatio = pbRatio
        self.marketCap = marketCap
        self.floatMarketCap = floatMarketCap
        self.bps = bps
        self.totalShares = totalShares
        self.floatShares = floatShares
        self.industry = industry
        self.region = region
        self.updatedAt = updatedAt
    }
}

public enum GlobalMarketSource {

    private static let listFields = "f2,f3,f4,f5,f6,f7,f8,f9,f10,f12,f13,f14,f15,f16,f17,f18,f20,f21,f23"
    private static let detailFields = "f43,f44,f45,f46,f47,f48,f57,f58,f60,f84,f85,f86,f92,f116,f117,f127,f128,f162,f167,f168,f169,f170,f171"

    /// 批量列表 URL（`ulist.np/get` 支持多 secid，一次请求）。
    public static func listURL(secids: [String]) -> String {
        let ids = secids.joined(separator: ",")
        return DataSourceEndpoints.eastmoneyGlobalList
            + "?fltt=2&invt=2&fields=\(listFields)&secids=\(ids)"
    }

    /// 单只资料 URL（`stock/get`）。
    public static func detailURL(secid: String) -> String {
        DataSourceEndpoints.eastmoneyGlobalQuote
            + "?fltt=2&invt=2&fields=\(detailFields)&secid=\(secid)"
    }

    /// 批量取一个页签内全部标的。全部失败返回空字典；部分成功保留已解析行。
    public static func fetchQuotes(_ instruments: [GlobalInstrument]) -> [String: GlobalQuote] {
        guard !instruments.isEmpty else { return [:] }
        let url = listURL(secids: instruments.map(\.secid))
        return DataSourceRegistry.timed(.globalQuote) {
            guard let text = DataSources.httpGet(url, timeout: 10,
                                                 referer: DataSourceEndpoints.eastmoneyReferer) else { return nil }
            let quotes = parseList(text)
            return quotes.isEmpty ? nil : quotes
        } ?? [:]
    }

    /// 取单只资料（行业 / 地区 / 股本 / 每股净资产 / 行情时间）。
    public static func fetchDetail(secid: String) -> GlobalDetail? {
        let s = secid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.contains("."), !s.contains("&"), !s.contains(" ") else { return nil }
        let url = detailURL(secid: s)
        return DataSourceRegistry.timed(.globalQuote) {
            guard let text = DataSources.httpGet(url, timeout: 10,
                                                 referer: DataSourceEndpoints.eastmoneyReferer) else { return nil }
            return parseDetail(text, secid: s)
        }
    }

    // MARK: - K 线（东财 push2his kline/get，日 / 周 / 月，前复权）

    /// 东财 K 线返回字段：日期,开,收,高,低,量,额,振幅,涨跌幅,涨跌额,换手率。
    private static let klineFields = "f51,f52,f53,f54,f55,f56,f57,f58,f59,f60,f61"

    /// 全球 K 线 URL。东财 `klt`：101 日 / 102 周 / 103 月；`fqt=1` 前复权。
    /// 用 `beg` 向前推足量自然日 + `lmt` 截尾，避免 `beg=0` 时把几十年历史整包拉回。
    /// 分时（`.minute`）不走本接口（全球分时另有口径），返回 nil。
    public static func klineURL(secid: String, period: KLinePeriod,
                                count: Int = 300, now: Date = Date()) -> String? {
        let s = secid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, s.count <= 24,
              s.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "_") }),
              s.contains(".") else { return nil }
        let klt: Int
        let lookbackDays: Int
        switch period {
        case .daily:
            klt = 101
            lookbackDays = count * 2 + 45
        case .weekly:
            klt = 102
            lookbackDays = count * 8 + 60
        case .monthly:
            klt = 103
            lookbackDays = count * 32 + 90
        case .yearly:
            klt = 106
            lookbackDays = count * 370 + 120
        default:
            return nil
        }
        let begDate = now.addingTimeInterval(-Double(lookbackDays) * 86_400)
        let beg = ChinaTime.dayFormatter.string(from: begDate).replacingOccurrences(of: "-", with: "")
        return DataSourceEndpoints.eastmoneyPush2His + "/api/qt/stock/kline/get"
            + "?secid=\(s)&fields1=f1,f2,f3,f4,f5,f6&fields2=\(klineFields)"
            + "&klt=\(klt)&fqt=1&beg=\(beg)&end=20500101&lmt=\(max(1, count))"
    }

    /// 取单只全球标的的 K 线（日 / 周 / 月）。失败或无有效行返回 nil。
    public static func fetchKLines(secid: String, period: KLinePeriod,
                                   count: Int = 300) -> [KLineItem]? {
        guard let url = klineURL(secid: secid, period: period, count: count) else { return nil }
        return DataSourceRegistry.timed(.globalQuote) {
            guard let text = DataSources.httpGet(url, timeout: 12,
                                                 referer: DataSourceEndpoints.eastmoneyReferer) else { return nil }
            let items = parseKLines(text)
            return items.isEmpty ? nil : Array(items.suffix(max(1, count)))
        }
    }

    /// 解析 `kline/get` 回包为 `[KLineItem]`（按日期升序）。
    ///
    /// 每行 `日期,开,收,高,低,量,额,...`；单行字段不足或价格结构异常（非正 / 最高低于开收 /
    /// 最低高于开收）就跳过该行，避免一根坏 K 线把整张图带偏；全部无效返回空数组。
    /// 量纲保持东财原值（美股 / 港股为股，期货 / 外汇为 0；额统一为元 / 美元原币种）。
    public static func parseKLines(_ text: String) -> [KLineItem] {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = json["data"] as? [String: Any],
              let rows = payload["klines"] as? [String] else { return [] }
        var out: [KLineItem] = []
        out.reserveCapacity(rows.count)
        for row in rows {
            let f = row.split(separator: ",", omittingEmptySubsequences: false)
            guard f.count >= 7,
                  let open = Double(f[1]), let close = Double(f[2]),
                  let high = Double(f[3]), let low = Double(f[4]) else { continue }
            let volume = Double(f[5]) ?? 0
            let amount = Double(f[6]) ?? 0
            let day = String(f[0])
            guard open.isFinite, close.isFinite, high.isFinite, low.isFinite,
                  open > 0, close > 0, high > 0, low > 0,
                  high >= max(open, close), low <= min(open, close) else { continue }
            guard isKLineDay(day) else { continue }
            out.append(KLineItem(date: day, open: open, high: high, low: low, close: close,
                                 volume: max(0, volume), amount: max(0, amount)))
        }
        return out.sorted { $0.date < $1.date }
    }

    /// `yyyy-MM-dd`（ASCII 数字 + 固定分隔位置）。
    private static func isKLineDay(_ s: String) -> Bool {
        let p = s.split(separator: "-", omittingEmptySubsequences: false)
        guard p.count == 3, p[0].count == 4, p[1].count == 2, p[2].count == 2 else { return false }
        return p.allSatisfy { part in part.allSatisfy { $0.isASCII && $0.isNumber } }
    }

    /// 解析 `ulist.np/get` 回包（`data.diff` 数组或字典两种形态都认）。
    public static func parseList(_ text: String) -> [String: GlobalQuote] {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = json["data"] as? [String: Any] else { return [:] }
        let rows: [[String: Any]]
        if let arr = payload["diff"] as? [[String: Any]] {
            rows = arr
        } else if let dict = payload["diff"] as? [String: Any] {
            rows = dict.values.compactMap { $0 as? [String: Any] }
        } else {
            return [:]
        }
        var out: [String: GlobalQuote] = [:]
        for d in rows {
            guard let code = str(d["f12"]), !code.isEmpty,
                  let price = num(d["f2"]), price > 0 else { continue }
            let market = num(d["f13"]).map { String(Int($0)) } ?? ""
            let rawSecid = market.isEmpty ? code : "\(market).\(code)"
            // 目录里能按（市场号.代码）或纯代码命中就统一成目录 secid，避免市场号缺失时键对不上。
            let canonical = GlobalMarketCatalog.all.first {
                $0.secid == rawSecid || $0.code == code
            }?.secid ?? rawSecid
            let name = str(d["f14"]) ?? ""
            out[canonical] = GlobalQuote(
                secid: canonical, code: code, name: name, price: price,
                change: num(d["f4"]), changePercent: num(d["f3"]),
                open: num(d["f17"]), high: num(d["f15"]), low: num(d["f16"]),
                previousClose: num(d["f18"]),
                volume: num(d["f5"]), amount: num(d["f6"]),
                amplitude: num(d["f7"]), turnoverRate: num(d["f8"]),
                peRatio: num(d["f9"]), pbRatio: num(d["f23"]),
                marketCap: num(d["f20"]), floatMarketCap: num(d["f21"]))
        }
        return out
    }

    /// 解析单只资料回包（`data` 为字典；字段 `"-"` 一律折 nil）。
    public static func parseDetail(_ text: String, secid: String) -> GlobalDetail? {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let d = json["data"] as? [String: Any],
              let price = num(d["f43"]), price > 0,
              let code = str(d["f57"]) else { return nil }
        let updated: Date? = num(d["f86"]).flatMap { ts in
            ts > 1_000_000_000 ? Date(timeIntervalSince1970: ts) : nil
        }
        let industry = str(d["f127"]) ?? ""
        let region = str(d["f128"]) ?? ""
        return GlobalDetail(
            secid: secid, code: code, name: str(d["f58"]) ?? "", price: price,
            change: num(d["f169"]), changePercent: num(d["f170"]),
            open: num(d["f46"]), high: num(d["f44"]), low: num(d["f45"]),
            previousClose: num(d["f60"]),
            volume: num(d["f47"]), amount: num(d["f48"]),
            amplitude: num(d["f171"]), turnoverRate: num(d["f168"]),
            peRatio: num(d["f162"]), pbRatio: num(d["f167"]),
            marketCap: num(d["f116"]), floatMarketCap: num(d["f117"]),
            bps: num(d["f92"]), totalShares: num(d["f84"]), floatShares: num(d["f85"]),
            industry: industry == "-" ? "" : industry,
            region: region == "-" ? "" : region,
            updatedAt: updated)
    }

    // MARK: - 字段折叠（源里缺值是 "-" / "--" / 空串，统一折 nil）

    private static func str(_ any: Any?) -> String? {
        if let s = any as? String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return (t.isEmpty || t == "-" || t == "--") ? nil : t
        }
        if let n = any as? NSNumber { return n.stringValue }
        return nil
    }

    private static func num(_ any: Any?) -> Double? {
        if let n = any as? NSNumber {
            let v = n.doubleValue
            return v.isFinite ? v : nil
        }
        if let s = any as? String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            guard t != "-", t != "--", let v = Double(t), v.isFinite else { return nil }
            return v
        }
        return nil
    }
}
