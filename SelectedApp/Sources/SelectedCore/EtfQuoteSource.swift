import Foundation

/// ETF 行情采集：**一次腾讯 `q=` 请求同时拿到行情与五档**。
///
/// ## 为什么要单独一条取数路径
/// - `QuoteAPI.batch` 走接口池，池的选源是按"谁快谁稳"动态切的 —— 一旦切到东财/新浪，
///   **外盘内盘与五档就没了**（那两家没有方向字段），ETF 方向判据整块失效。
/// - 五档本来就在同一份 `v_sh510300="…"` 回包里，单独调 `QuoteAPI.depths` 等于把请求翻倍。
///
/// 因此这里固定走腾讯：主路径解析行情 + 五档；腾讯整体失败时才降级到 `QuoteAPI.batch`
/// （只有量价、没有方向，规则层会如实标"主动方向缺失，仅量价推断"）。
public enum EtfQuoteSource {

    public struct Outcome: Sendable {
        public let quotes: [String: EtfQuote]
        public let provider: String
        public let warnings: [String]
    }

    /// 腾讯单批上限（与 `TencentQuoteProvider.batchLimit` 同口径）
    private static let batchLimit = 500

    public static func fetch(_ funds: [EtfFund]) async -> Outcome {
        guard !funds.isEmpty else { return Outcome(quotes: [:], provider: "none", warnings: []) }
        let symbols = funds.map(\.symbol)
        var warnings: [String] = []

        var quotes: [String: EtfQuote] = [:]
        var gotTencent = false
        var index = 0
        while index < symbols.count {
            let chunk = Array(symbols[index..<Swift.min(index + batchLimit, symbols.count)])
            index += batchLimit
            do {
                let text = try await TencentQuoteProvider.fetchRawText(chunk)
                let parsed = StockQuotes.parseBatchFullKeys(text)
                let depths = QuoteBook.parseDepthBatch(text)
                if !parsed.isEmpty { gotTencent = true }
                for full in chunk {
                    guard let q = parsed[full] else { continue }
                    quotes[full] = convert(q, book: depths[full])
                }
            } catch {
                warnings.append("腾讯行情暂不可用：\(error)")
            }
        }

        if gotTencent {
            return Outcome(quotes: quotes, provider: "tencent", warnings: warnings)
        }

        // 降级：接口池批量（无五档、无主动方向）
        let fallback = await QuoteAPI.batch(funds.map(\.code))
        for fund in funds {
            guard let q = fallback[fund.code] else { continue }
            quotes[fund.symbol] = convert(q, book: nil, sourceOverride: "fallback")
        }
        if !quotes.isEmpty {
            warnings.append("行情使用备用源，缺少主动方向与五档；相关标的暂停方向判定")
        }
        return Outcome(quotes: quotes, provider: quotes.isEmpty ? "none" : "fallback",
                       warnings: warnings)
    }

    /// `StockQuote` → `EtfQuote`（纯函数，单测可直接构造输入）。
    public static func convert(_ q: StockQuote, book: QuoteDepth?,
                               sourceOverride: String? = nil) -> EtfQuote {
        // ⚠ 源缺 `quoteTime` 时**不能拿本机时间顶上**：规则层的新鲜度判据会把
        //   "不知道几点"当成"刚刚更新"，缺时间戳的行情必须先被认出来。
        //   这里用 `.distantPast`，规则层 freshness 判 false，如实显示"等待行情"。
        let ts = q.quoteTime ?? Date.distantPast
        return EtfQuote(
            symbol: q.fullCode,
            code: q.code,
            name: q.name,
            ts: ts,
            price: q.currentPrice,
            prevClose: q.previousClose,
            pct: q.changePercent,
            // 腾讯 A 股 f37 单位是万元 → 折成元
            amountYuan: q.turnover * 10_000,
            volumeLots: q.volume,
            outerLots: q.outerLots,
            innerLots: q.innerLots,
            source: sourceOverride ?? "tencent",
            book: book.flatMap { makeBook($0, price: q.currentPrice) }
        )
    }

    /// 近价五档汇总：只算距现价 0.3% 以内的档位，单位亿元。
    /// 档位不满五档时返回 nil（接口异常时的半截盘口不可信）。
    static func makeBook(_ depth: QuoteDepth, price: Double) -> EtfBook? {
        guard price > 0, depth.bids.count == 5, depth.asks.count == 5 else { return nil }
        func sum(_ levels: [QuoteLevel]) -> Double {
            levels.filter { abs($0.price / price - 1) <= 0.003 }
                .reduce(0) { $0 + $1.price * $1.volumeLots * 100 / 1e8 }
        }
        return EtfBook(bidYi: sum(depth.bids), askYi: sum(depth.asks))
    }
}