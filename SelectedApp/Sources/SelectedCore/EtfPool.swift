import Foundation

/// 内置监控清单：20 只重点 + 10 只观察。
///
/// 口径：覆盖宽基与主要行业/主题，同一跟踪指数可有多只基金（共振判据按**指数类别**去重）。
/// ⚠ 代码只收沪深场内 ETF（沪 5 开头 / 深 15 开头），不做 LOF / 联接基金。
public enum EtfPool {
    public static let builtin: [EtfFund] = [
        EtfFund(code: "510310", name: "沪深300ETF易方达", indexName: "沪深300", group: .core),
        EtfFund(code: "588000", name: "科创50ETF华夏", indexName: "科创50", group: .core),
        EtfFund(code: "159915", name: "创业板ETF易方达", indexName: "创业板", group: .core),
        EtfFund(code: "510300", name: "沪深300ETF华泰柏瑞", indexName: "沪深300", group: .core),
        EtfFund(code: "563360", name: "A500ETF华泰柏瑞", indexName: "中证A500", group: .core),
        EtfFund(code: "159352", name: "A500ETF南方", indexName: "中证A500", group: .core),
        EtfFund(code: "512100", name: "中证1000ETF南方", indexName: "中证1000", group: .core),
        EtfFund(code: "159338", name: "中证A500ETF国泰", indexName: "中证A500", group: .core),
        EtfFund(code: "510500", name: "中证500ETF南方", indexName: "中证500", group: .core),
        EtfFund(code: "159949", name: "创业板50ETF华安", indexName: "创业板50", group: .core),
        EtfFund(code: "588080", name: "科创50ETF易方达", indexName: "科创50", group: .core),
        EtfFund(code: "510050", name: "上证50ETF华夏", indexName: "上证50", group: .core),
        EtfFund(code: "510210", name: "上证指数ETF富国", indexName: "上证综合", group: .core),
        EtfFund(code: "159845", name: "中证1000ETF华夏", indexName: "中证1000", group: .core),
        EtfFund(code: "159952", name: "创业板ETF广发", indexName: "创业板", group: .core),
        EtfFund(code: "159361", name: "A500ETF易方达", indexName: "中证A500", group: .core),
        EtfFund(code: "512050", name: "A500ETF华夏", indexName: "中证A500", group: .core),
        EtfFund(code: "159633", name: "中证1000ETF易方达", indexName: "中证1000", group: .core),
        EtfFund(code: "560010", name: "中证1000ETF广发", indexName: "中证1000", group: .core),
        EtfFund(code: "159919", name: "沪深300ETF嘉实", indexName: "沪深300", group: .core),

        EtfFund(code: "510330", name: "沪深300ETF华夏", indexName: "沪深300", group: .watch),
        EtfFund(code: "510180", name: "上证180ETF华安", indexName: "上证180", group: .watch),
        EtfFund(code: "159629", name: "中证1000ETF富国", indexName: "中证1000", group: .watch),
        EtfFund(code: "510230", name: "金融ETF国泰", indexName: "上证180金融", group: .watch),
        EtfFund(code: "159922", name: "中证500ETF嘉实", indexName: "中证500", group: .watch),
        EtfFund(code: "512500", name: "中证500ETF华夏", indexName: "中证500", group: .watch),
        EtfFund(code: "515800", name: "中证800ETF汇添富", indexName: "中证800", group: .watch),
        EtfFund(code: "588050", name: "科创50ETF工银", indexName: "科创50", group: .watch),
        EtfFund(code: "159901", name: "深证100ETF易方达", indexName: "深证100", group: .watch),
        EtfFund(code: "159339", name: "A500ETF银华", indexName: "中证A500", group: .watch),
    ]

    /// 代码形状校验：沪市 50/51/52/53/56/58 开头 6 位，深市 159 开头 6 位。
    public static func isValidCode(_ code: String) -> Bool {
        guard code.count == 6, code.allSatisfy({ $0.isASCII && $0.isNumber }) else { return false }
        return code.hasPrefix("5") || code.hasPrefix("15")
    }
}