import Foundation

/// 内置监控清单：**覆盖 13 个宽基/规模指数的可用场内 ETF**（2026-12-16 按基线可用性清理后共 86 只）。
///
/// 2026-12-16 老板：不运行的基金删掉。实测公开源 5 分钟历史，67 只 ETF 当日拿不到满 48 格
/// （成交稀疏导致 5 分钟 K 缺格，其中 47 只 0 个完整交易日、20 只完整日 < 5）⇒ 永远算不出
/// 基线、窗口判定一直是「数据不足」，已从清单移除；剩下的 86 只都有 ≥5 个完整交易日基线。
///
/// 口径：
/// - 只收**纯被动跟踪**这些指数的沪深场内 ETF；剔除红利/现金流/质量/成长/价值/ESG/增强/低波/策略、
///   沪港深/跨境/双创等行业与风格变种 —— 它们跟踪的不是同一个指数，混进来会把"共振"算错。
/// - 同一指数可有多只基金，共振判据按**指数类别**去重（见 `EtfFund.indexCategory`）。
/// - 不再区分「重点 / 观察」：所有标的一律 `.core`，同一套门槛、同一套全池方向。
/// - 名称取行情源规范化名（含管理人），页面上一眼能分清是哪只。
///
/// ⚠ 清单落库键带版本（`EtfStore.poolKey`）：换了这份表，旧的自定义清单不再生效。
public enum EtfPool {
    public static let builtin: [EtfFund] = [
        EtfFund(code: "510300", name: "沪深300ETF华泰柏瑞", indexName: "沪深300", group: .core),
        EtfFund(code: "510310", name: "沪深300ETF易方达", indexName: "沪深300", group: .core),
        EtfFund(code: "159919", name: "沪深300ETF嘉实", indexName: "沪深300", group: .core),
        EtfFund(code: "510330", name: "沪深300ETF华夏", indexName: "沪深300", group: .core),
        EtfFund(code: "515390", name: "沪深300ETF华安", indexName: "沪深300", group: .core),
        EtfFund(code: "159300", name: "沪深300ETF富国", indexName: "沪深300", group: .core),
        EtfFund(code: "510360", name: "沪深300ETF广发", indexName: "沪深300", group: .core),
        EtfFund(code: "159330", name: "沪深300ETF东财", indexName: "沪深300", group: .core),
        EtfFund(code: "515310", name: "沪深300ETF汇添富", indexName: "沪深300", group: .core),
        EtfFund(code: "510320", name: "沪深300ETF中金", indexName: "沪深300", group: .core),
        EtfFund(code: "515330", name: "沪深300ETF天弘", indexName: "沪深300", group: .core),
        EtfFund(code: "510050", name: "上证50ETF华夏", indexName: "上证50", group: .core),
        EtfFund(code: "510100", name: "上证50ETF易方达", indexName: "上证50", group: .core),
        EtfFund(code: "530050", name: "上证50ETF东财", indexName: "上证50", group: .core),
        EtfFund(code: "563360", name: "A500ETF华泰柏瑞", indexName: "中证A500", group: .core),
        EtfFund(code: "159352", name: "A500ETF南方", indexName: "中证A500", group: .core),
        EtfFund(code: "159338", name: "中证A500ETF国泰", indexName: "中证A500", group: .core),
        EtfFund(code: "159361", name: "A500ETF易方达", indexName: "中证A500", group: .core),
        EtfFund(code: "512050", name: "A500ETF华夏", indexName: "中证A500", group: .core),
        EtfFund(code: "563800", name: "A500ETF广发", indexName: "中证A500", group: .core),
        EtfFund(code: "159351", name: "A500ETF嘉实", indexName: "中证A500", group: .core),
        EtfFund(code: "563220", name: "A500ETF富国", indexName: "中证A500", group: .core),
        EtfFund(code: "159353", name: "中证A500ETF景顺", indexName: "中证A500", group: .core),
        EtfFund(code: "563880", name: "A500ETF汇添富", indexName: "中证A500", group: .core),
        EtfFund(code: "512020", name: "A500ETF鹏华", indexName: "中证A500", group: .core),
        EtfFund(code: "560610", name: "A500ETF招商", indexName: "中证A500", group: .core),
        EtfFund(code: "560530", name: "中证A500ETF摩根", indexName: "中证A500", group: .core),
        EtfFund(code: "159358", name: "中证A500ETF大成", indexName: "中证A500", group: .core),
        EtfFund(code: "560510", name: "中证A500ETF泰康", indexName: "中证A500", group: .core),
        EtfFund(code: "159339", name: "A500ETF银华", indexName: "中证A500", group: .core),
        EtfFund(code: "159380", name: "A500ETF东财", indexName: "中证A500", group: .core),
        EtfFund(code: "510500", name: "中证500ETF南方", indexName: "中证500", group: .core),
        EtfFund(code: "159922", name: "中证500ETF嘉实", indexName: "中证500", group: .core),
        EtfFund(code: "512500", name: "中证500ETF华夏", indexName: "中证500", group: .core),
        EtfFund(code: "510580", name: "中证500ETF易方达", indexName: "中证500", group: .core),
        EtfFund(code: "510510", name: "中证500ETF广发", indexName: "中证500", group: .core),
        EtfFund(code: "159337", name: "中证500ETF东财", indexName: "中证500", group: .core),
        EtfFund(code: "512510", name: "中证500ETF华泰柏瑞", indexName: "中证500", group: .core),
        EtfFund(code: "159982", name: "中证500ETF鹏华", indexName: "中证500", group: .core),
        EtfFund(code: "560010", name: "中证1000ETF广发", indexName: "中证1000", group: .core),
        EtfFund(code: "512100", name: "中证1000ETF南方", indexName: "中证1000", group: .core),
        EtfFund(code: "159845", name: "中证1000ETF华夏", indexName: "中证1000", group: .core),
        EtfFund(code: "159633", name: "中证1000ETF易方达", indexName: "中证1000", group: .core),
        EtfFund(code: "159629", name: "中证1000ETF富国", indexName: "中证1000", group: .core),
        EtfFund(code: "560110", name: "中证1000ETF汇添富", indexName: "中证1000", group: .core),
        EtfFund(code: "516300", name: "中证1000ETF华泰柏瑞", indexName: "中证1000", group: .core),
        EtfFund(code: "515800", name: "中证800ETF汇添富", indexName: "中证800", group: .core),
        EtfFund(code: "159915", name: "创业板ETF易方达", indexName: "创业板", group: .core),
        EtfFund(code: "159977", name: "创业板ETF天弘", indexName: "创业板", group: .core),
        EtfFund(code: "159957", name: "创业板ETF华夏", indexName: "创业板", group: .core),
        EtfFund(code: "159247", name: "创业板ETF汇添富", indexName: "创业板", group: .core),
        EtfFund(code: "159948", name: "创业板ETF南方", indexName: "创业板", group: .core),
        EtfFund(code: "159908", name: "创业板ETF博时", indexName: "创业板", group: .core),
        EtfFund(code: "159964", name: "创业板ETF平安", indexName: "创业板", group: .core),
        EtfFund(code: "159958", name: "创业板ETF工银", indexName: "创业板", group: .core),
        EtfFund(code: "159949", name: "创业板50ETF华安", indexName: "创业板50", group: .core),
        EtfFund(code: "159681", name: "创业板50ETF鹏华", indexName: "创业板50", group: .core),
        EtfFund(code: "159369", name: "创业板50ETF易方达", indexName: "创业板50", group: .core),
        EtfFund(code: "159371", name: "创业板50ETF富国", indexName: "创业板50", group: .core),
        EtfFund(code: "159373", name: "创业板50ETF嘉实", indexName: "创业板50", group: .core),
        EtfFund(code: "159298", name: "创业板50ETF大成", indexName: "创业板50", group: .core),
        EtfFund(code: "588000", name: "科创50ETF华夏", indexName: "科创50", group: .core),
        EtfFund(code: "588080", name: "科创50ETF易方达", indexName: "科创50", group: .core),
        EtfFund(code: "588060", name: "科创50ETF广发", indexName: "科创50", group: .core),
        EtfFund(code: "588050", name: "科创50ETF工银", indexName: "科创50", group: .core),
        EtfFund(code: "588090", name: "科创50ETF华泰柏瑞", indexName: "科创50", group: .core),
        EtfFund(code: "588940", name: "科创50ETF富国", indexName: "科创50", group: .core),
        EtfFund(code: "589850", name: "科创50ETF东财", indexName: "科创50", group: .core),
        EtfFund(code: "588870", name: "科创50ETF汇添富", indexName: "科创50", group: .core),
        EtfFund(code: "588950", name: "科创50ETF景顺", indexName: "科创50", group: .core),
        EtfFund(code: "589360", name: "科创50ETF国泰", indexName: "科创50", group: .core),
        EtfFund(code: "588180", name: "科创50ETF国联安", indexName: "科创50", group: .core),
        EtfFund(code: "589150", name: "科创50ETF平安", indexName: "科创50", group: .core),
        EtfFund(code: "588150", name: "科创50ETF南方", indexName: "科创50", group: .core),
        EtfFund(code: "588280", name: "科创50ETF华安", indexName: "科创50", group: .core),
        EtfFund(code: "588040", name: "科创50ETF鹏华", indexName: "科创50", group: .core),
        EtfFund(code: "588840", name: "科创50ETF万家", indexName: "科创50", group: .core),
        EtfFund(code: "588720", name: "科创50ETF中银", indexName: "科创50", group: .core),
        EtfFund(code: "159901", name: "深证100ETF易方达", indexName: "深证100", group: .core),
        EtfFund(code: "510180", name: "上证180ETF华安", indexName: "上证180", group: .core),
        EtfFund(code: "510230", name: "上证180金融ETF国泰", indexName: "上证180金融", group: .core),
        EtfFund(code: "510760", name: "上证指数ETF国泰", indexName: "上证综合", group: .core),
        EtfFund(code: "510210", name: "上证指数ETF富国", indexName: "上证综合", group: .core),
        EtfFund(code: "510980", name: "上证指数ETF汇添富", indexName: "上证综合", group: .core),
        EtfFund(code: "530060", name: "上证指数ETF易方达", indexName: "上证综合", group: .core),
        EtfFund(code: "510910", name: "上证指数ETF南方", indexName: "上证综合", group: .core),
    ]

    /// 代码形状校验：沪市 50/51/52/53/56/58 开头 6 位，深市 159 开头 6 位。
    public static func isValidCode(_ code: String) -> Bool {
        guard code.count == 6, code.allSatisfy({ $0.isASCII && $0.isNumber }) else { return false }
        return code.hasPrefix("5") || code.hasPrefix("15")
    }
}
