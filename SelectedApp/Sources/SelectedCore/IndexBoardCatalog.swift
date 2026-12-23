import Foundation

/// 指数行情页的 6 个分组（大盘指数 / 中国指数 / 50 指数 / 港股指数 / 汇率期货黄金 / 国外指数）。
public enum IndexBoardGroup: String, CaseIterable, Identifiable, Sendable {
    case broad, china, fifty, hk, macro, overseas

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .broad: return "大盘指数"
        case .china: return "中国指数"
        case .fifty: return "50 指数"
        case .hk: return "港股指数"
        case .macro: return "汇率期货黄金"
        case .overseas: return "国外指数"
        }
    }
}

/// 指数行情页的一张卡片：
/// · A 股指数走 `QuoteAPI.indexes`（键 = `sh000001` 这类完整代码），点击打开历史分时；
/// · 全球指数 / 期货 / 美股走 `GlobalMarketSource.fetchQuotes`（东财 push2delay2），
///   点击打开 `GlobalStockDetailSheet`；全球指数已并入 `GlobalMarketCatalog`，可搜索添加自选与提醒。
public struct IndexBoardItem: Identifiable, Equatable, Sendable {
    public enum Source: Equatable, Sendable {
        case aShare(symbol: String)
        case global(secid: String)
    }

    public let name: String
    public let source: Source

    public var id: String {
        switch source {
        case .aShare(let symbol): return "a:" + symbol
        case .global(let secid): return "g:" + secid
        }
    }

    public var isAShare: Bool {
        if case .aShare = source { return true }
        return false
    }

    /// A 股指数对应的 `MarketIndex`（历史分时弹窗 / 固定看板都用它）。
    public var marketIndex: MarketIndex? {
        guard case .aShare(let symbol) = source else { return nil }
        if let idx = IndexCatalog.index(for: symbol) { return idx }
        return MarketIndex(symbol: symbol, name: name, shortName: name)
    }

    /// 全球标的对应的目录项（`GlobalStockDetailSheet` 要它）。
    public var globalInstrument: GlobalInstrument? {
        guard case .global(let secid) = source else { return nil }
        return GlobalMarketCatalog.instrument(forWatchCode: secid)
    }

    public init(name: String, source: Source) {
        self.name = name
        self.source = source
    }
}

public enum IndexBoardCatalog {

    private static func a(_ symbol: String) -> IndexBoardItem {
        let idx = IndexCatalog.index(for: symbol)
        return IndexBoardItem(name: idx?.name ?? symbol, source: .aShare(symbol: symbol))
    }

    private static func g(_ secid: String, fallback: String = "") -> IndexBoardItem {
        let inst = GlobalMarketCatalog.instrument(forWatchCode: secid)
        return IndexBoardItem(name: inst?.name ?? fallback, source: .global(secid: secid))
    }

    public static let groups: [(group: IndexBoardGroup, items: [IndexBoardItem])] = [
        (.broad, [
            a("sh000001"), a("sz399001"), a("sz399006"), a("sh000688"),
            a("bj899050"), a("sh000510"),
        ]),
        (.china, [
            a("sh000300"), a("sh000905"), a("sh000852"), a("sh000680"),
        ]),
        (.fifty, [
            a("sh000016"), a("sz399850"), a("sz399673"), g("104.CN00Y", fallback: "A50期指当月连续"),
        ]),
        (.hk, [
            g("100.HSI", fallback: "恒生指数"), g("124.HSTECH", fallback: "恒生科技指数"),
            g("100.HSCEI", fallback: "国企指数"), g("134.HTI_M", fallback: "恒生科技指数期货主力"),
        ]),
        (.macro, [
            g("100.UDI", fallback: "美元指数"), g("133.USDCNH", fallback: "美元兑离岸人民币"),
            g("101.GC00Y", fallback: "COMEX黄金"), g("122.XAU", fallback: "黄金/美元"),
            g("118.AUTD", fallback: "黄金T+D"), g("102.CL00Y", fallback: "NYMEX原油"),
            g("112.B00Y", fallback: "布伦特原油当月连续"),
        ]),
        (.overseas, [
            g("100.DJIA", fallback: "道琼斯"), g("100.NDX", fallback: "纳斯达克"),
            g("100.SPX", fallback: "标普500"), g("100.N225", fallback: "日经225"),
            g("100.GDAXI", fallback: "德国DAX30"), g("100.FTSE", fallback: "英国富时100"),
            g("100.FCHI", fallback: "法国CAC40"), g("100.KS11", fallback: "韩国KOSPI"),
            g("100.TWII", fallback: "台湾加权"), g("100.SENSEX", fallback: "印度孟买SENSEX"),
        ]),
    ]

    public static var all: [IndexBoardItem] { groups.flatMap(\.items) }

    public static var aShareSymbols: [String] {
        all.compactMap { item in
            guard case .aShare(let symbol) = item.source else { return nil }
            return symbol
        }
    }

    public static var globalInstruments: [GlobalInstrument] {
        all.compactMap(\.globalInstrument)
    }
}
