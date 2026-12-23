import Foundation

/// 数据源端点 **唯一出处**。
///
/// URL / token / Referer 常量若散在各数据源文件里，腾讯/东财任一 WAF 调整或 host 轮换
/// 就要逐文件搜索修改并重打包。收敛到这里后**只改这一处**。
///
/// 规则：数据源层一律从这里取值，不再在各自文件里写 URL 字面量；
/// 各 Source 的 `host` / `referer` 仍保留为本地静态常量（`host + path` 拼接不动），
/// 只是赋值来源改为本枚举 —— 把"改动面"与"使用面"解耦。
enum DataSourceEndpoints {

    // MARK: - 代码形状校验（所有"把代码拼进 URL / 文件名"的取数入口先过这里）
    //
    // ⚠ 为什么必须严格 ASCII（2026-10-16 审查 B4）：
    //   `Character.isNumber` 认全角 `１２３４`、也认阿拉伯-印度数字 `٠١٢`；
    //   界面侧的"像代码"判据用的就是它，而 `Store.addWatchByCode` 把用户粘贴的原串
    //   一路传到取数层。这类字符进 `URL(string:)` 会被拒（返回 nil ⇒ 静默空数据），
    //   更坏的是含 `&` / `,` / `=` 的原串会**往腾讯的 `q=` 里追加参数**，
    //   改变请求语义而不报任何错。项目里已有的严格写法见 `LhbSource.isDate`
    //   （`omittingEmptySubsequences: false` + `isASCII`）—— 这里把它推广到代码。
    /// 5 或 6 位纯 ASCII 数字（5 位 = 港股，6 位 = A 股 / 场内基金）
    static func isQuoteCode(_ s: String) -> Bool {
        (s.count == 5 || s.count == 6) && s.allSatisfy { $0.isASCII && $0.isNumber }
    }
    /// 6 位纯 ASCII 数字（A 股 / 场内基金）
    static func isSixDigitCode(_ s: String) -> Bool {
        s.count == 6 && s.allSatisfy { $0.isASCII && $0.isNumber }
    }

    // MARK: - 腾讯

    /// 实时行情（单只/批量）：`q=` 后接代码（逗号分隔），GBK 编码
    static let tencentQuotes = "https://qt.gtimg.cn/q="
    /// 前复权 K 线（日/周/月，`newfqkline`）
    static let tencentKLine = "https://proxy.finance.qq.com/ifzqgtimg/appstock/app/newfqkline/get"
    /// 分时（腾讯**镜像**）。
    /// ⚠ `https://web.ifzq.gtimg.cn/appstock/app/minute/query` 已被腾讯 WAF 整条路径拦截
    ///   （HTTP 501 + waf.tencent.com 跳转页，2026-10-21 实测），与当年 K 线是同一个坑。
    ///   `proxy.finance.qq.com` 是同一份数据、同一 JSON 格式。
    static let tencentMinute = "https://proxy.finance.qq.com/ifzqgtimg/appstock/app/minute/query"
    /// 分时备用 host（同数据同格式；主镜像不可用时切换）
    static let tencentMinuteAlt = "https://ifzq.gtimg.cn/appstock/app/minute/query"
    /// 分时 K 线请求的 Referer（实测无它腾讯可能返回空）
    static let tencentKLineReferer = "https://gu.qq.com"
    /// 公司概况（所属行业链 / 概念 / 地域）：`?code=sz000001&_appver=9.4`
    static let tencentStockProfile = "https://proxy.finance.qq.com/ifzqgtimg/appstock/app/stockinfo/jiankuang"

    // MARK: - 新浪

    /// K 线 JSONP 基址（后面接 `var%20_…/` 与 `CN_MarketDataService.getKLineData?…`）
    static let sinaKLine = "https://quotes.sina.cn/cn/api/jsonp_v2.php/"
    /// 证券/指数列表 JSONP（`vip.stock.finance.sina.com.cn`）
    static let sinaList = "https://vip.stock.finance.sina.com.cn/quotes_service/api/json_v2.php/"
    /// 新浪行情域（资金流等按 host 拼路径时用）
    static let sinaHost = "https://vip.stock.finance.sina.com.cn"
    /// 新浪资金流 Referer
    static let sinaFinanceReferer = "https://finance.sina.com.cn"

    // MARK: - 东方财富

    /// 排行/行业/基本面（`/api/qt/clist/get` 等）
    static let eastmoneyPush2 = "https://push2.eastmoney.com"
    /// 历史 K 线（`/api/qt/stock/kline/get`）
    static let eastmoneyPush2His = "https://push2his.eastmoney.com"
    /// 涨停池（`/getTopicZTPool`）
    static let eastmoneyPush2Ex = "https://push2ex.eastmoney.com"
    /// 分时 1 分钟趋势（腾讯分时不可用时的**跨源兜底**）
    static let eastmoneyMinute = "https://push2his.eastmoney.com/api/qt/stock/trends2/get"
    /// 龙虎榜/席位（`/api/data/v1/get`）
    static let eastmoneyDataCenter = "https://datacenter-web.eastmoney.com"
    /// 个股 F10 核心题材（`/PC_HSF10/CoreConception/PageAjax?code=SZ000001`）→ 所属板块（名称 + BK 代码）
    static let eastmoneyF10Core = "https://emweb.securities.eastmoney.com/PC_HSF10/CoreConception/PageAjax"
    /// F10 域 Referer（实测必需）
    static let eastmoneyF10Referer = "https://emweb.securities.eastmoney.com/"
    /// 东财网页端用的公开 token（`ut`）。它是**固定值**、公开网页端的值，**不是用户凭证**；
    /// 换值只改这里。
    static let eastmoneyUT = "7eea3edcaed734bea9cbfc24409ed989"

    /// 东财**延时行情**子域（实为同一套实时快照接口）。
    /// ⚠ 2026-10-30 实测：`push2` 与 `push2delay` 对本机出口**间歇性空回包**（curl 52），
    ///   而同族的 `push2delay2` 稳定 200（27ms）—— 所以行情池把它排在第一位。
    static let eastmoneyPush2Delay = "https://push2delay.eastmoney.com"
    static let eastmoneyPush2Delay2 = "https://push2delay2.eastmoney.com"
    /// 东财编号行情主机（爱盯盘同款兜底链；同一份数据、同一套字段）
    static let eastmoneyPush2Numbered = [
        "https://1.push2.eastmoney.com",
        "https://7.push2.eastmoney.com",
        "https://21.push2.eastmoney.com",
        "https://28.push2.eastmoney.com",
    ]

    // MARK: - 新浪（行情池第二源）

    /// 新浪实时行情：`list=` 后接代码（逗号分隔），GBK 编码。
    /// ⚠ **必须带 Referer**：不带直接 403（2026-10-30 实测 9 字节拒绝页）。
    static let sinaHQ = "https://hq.sinajs.cn/list="
    static let sinaHQReferer = "https://finance.sina.com.cn"
    /// 东财通用 Referer（quote 域有防盗链；带上更稳）
    static let eastmoneyReferer = "https://quote.eastmoney.com/"
    /// 东财全球行情快照（美股 / 港股 / 期货单只资料，`stock/get`）
    static let eastmoneyGlobalQuote = eastmoneyPush2Delay2 + "/api/qt/stock/get"
    /// 东财全球行情批量列表（同一页签多 secid，`ulist.np/get`）
    static let eastmoneyGlobalList = eastmoneyPush2Delay2 + "/api/qt/ulist.np/get"
    /// 东财全量 ETF 清单（`fs=b:MK0021`；含代码/名称/成交额/上市日，用于动态池发现）
    static let eastmoneyFundList = "https://push2delay2.eastmoney.com/api/qt/clist/get"
    /// 天天基金基本概况（HTML 内含「跟踪标的」）
    static let eastmoneyFundProfile = "https://fundf10.eastmoney.com/jbgk_"
    static let eastmoneyFundProfileReferer = "https://fundf10.eastmoney.com/"
    /// 龙虎榜 Referer（data 域）
    static let eastmoneyDataCenterReferer = "https://data.eastmoney.com/"

    // MARK: - 深圳证券交易所（官方交易日历）

    /// 按月返回每个自然日是否交易日：`?month=yyyy-MM` → `data[].jyrq` + `jybz`（`"1"`=交易日）。
    /// 2026-11-02 实测 HTTP 200 / 1.3KB / 0.17s，**无需 cookie、无需 Referer 白名单**，
    /// 且**含未来日**（当月整月日历一次给全）—— 这正是"靠上证行情猜今天开不开盘"猜不出的部分。
    static let szseCalendarMonth = "https://www.szse.cn/api/report/exchange/onepersistenthour/monthList"

    // MARK: - 同花顺（K 线兜底）

    /// 日 K 线 JSONP：`hs_{6位代码}/01/last.js`（`01`=日线；实测 `02/30/60` 是别的周期/口径，
    /// `03/04/100` 直接 404 → 本项目的周K/月K **不走这条**）。
    static let thsKLine = "https://d.10jqka.com.cn/v6/line/"
    static let thsReferer = "https://d.10jqka.com.cn/"

    // MARK: - 腾讯（分笔成交）

    /// 逐笔/分笔成交：`?appn=detail&action=data&c={fullCode}&p={页码}`。
    /// 与 `qt.gtimg.cn` 同族但**是另一个 host**，实测 200 / 0.15s / 2.8KB（单页约 150 笔）。
    static let tencentDetail = "https://stock.gtimg.cn/data/index.php"
    /// 历史分时（任意交易日的 1 分钟走势）：`?date=yyyyMMdd&stockCode=sh600519&sign=md5(...)`。
    /// 签名 = MD5("date=yyyyMMdd&stockCode=<fullCode>") 小写（爱盯盘同款公开接口）。
    static let tencentHistoryMinute = "https://proxy.finance.qq.com/cgi/cgi-bin/generalminute/history/minute"
    /// 个股资金分析（主力 / 散户实时统计 + 分时资金 + 近 20 日主力净流入与股价）
    static let tencentStockFundFlow = "https://proxy.finance.qq.com/cgi/cgi-bin/fundflow/hsfundtab"
    /// 个股两融（融资余额 / 融资净买入 / 融券余额，约 60 个交易日）
    static let tencentStockMargin = "https://proxy.finance.qq.com/cgi/cgi-bin/fundflow/hspublic"
    /// 财务趋势（利润表 / 资产负债表 / 现金流量表单季度序列）
    static let tencentFinanceBasic = "https://proxy.finance.qq.com/ifzqgtimg/stock/corp/finance/basic"
    /// 财务趋势（每股收益 / ROE / 净利率等盈利质量序列）
    static let tencentFinanceMain = "https://proxy.finance.qq.com/ifzqgtimg/stock/corp/finance/main"

    // MARK: - 同花顺（龙虎榜 / 热榜 / 涨停原因）

    static let thsDataReferer = "https://data.10jqka.com.cn/"
    static let thsHotReferer = "https://dq.10jqka.com.cn/"
    /// 龙虎榜当日个股列表（`?module=all&date=yyyy-MM-dd&page=&size=`；含游资标签 / 概念 / 机构净额）
    static let thsLhbList = "https://data.10jqka.com.cn/dataapi/transaction/stock/v1/list"
    /// 龙虎榜个股席位详情（`?code=&date=`；details.one/three/ten/thirty 四档）
    static let thsLhbInfo = "https://data.10jqka.com.cn/dataapi/transaction/stock/v1/info"
    /// 个股历史上榜日期（`?code=`）
    static let thsLhbHistoryDates = "https://data.10jqka.com.cn/dataapi/transaction/stock/v1/history_date"
    /// 同花顺热榜：股票（`?stock_type=a&type=hour|day&list_type=normal&limit=100`）
    static let thsHotStock = "https://dq.10jqka.com.cn/fuyao/hot_list_data/out/hot_list/v1/stock"
    /// 同花顺热榜：ETF（`?type=hour|day&list_type=normal&limit=100`）
    static let thsHotETF = "https://dq.10jqka.com.cn/fuyao/hot_list_data/out/hot_list/v1/etf"
    /// 同花顺涨停池（含涨停原因 / 涨停形态 / 封单额 / 开板次数；`date=yyyyMMdd`）
    static let thsLimitUpPool = "https://data.10jqka.com.cn/dataapi/limit_up/limit_up_pool"
    /// 龙虎榜营业部搜索（`?type=depart&keyword=&limit=8`）
    static let thsLhbDepartList = "https://data.10jqka.com.cn/dataapi/transaction/market/v1/depart_list"
    /// 龙虎榜营业部基本信息（`?id=&type=1`）
    static let thsLhbDepartInfo = "https://dq.10jqka.com.cn/fuyao/lhb/info/v1/basic_info"
    /// 龙虎榜营业部操作记录（`?id=&type=1&sort_type=DESC&sort_field=0&page=&page_size=`）
    static let thsLhbDepartOperation = "https://dq.10jqka.com.cn/fuyao/lhb_service/trade/v1/operation"

    // MARK: - 东方财富（T+0 ETF 筛选器 / 两融余额）

    /// ETF 筛选器（返回全部 T+0 ETF：涨跌幅 / 溢价率 / 成交额 / 规模 / 跟踪指数）
    static let eastmoneyETFSelector = "https://datacenter.eastmoney.com/stock/etfselector/api/data/get"
    static let eastmoneyETFSelectorReferer = "https://quote.eastmoney.com/"
    /// 两融余额（沪深两市日频序列：RPTA_RZRQ_LSHJ 的 DIM_DATE / RZRQYE / RZJME）
    static let eastmoneyMarginTrading = "https://datacenter-web.eastmoney.com/api/data/v1/get"
    /// 个股公告（东财公告中心：`?sr=-1&page_size=12&page_index=1&ann_type=A&stock_list=600276`）
    static let eastmoneyAnnouncement = "https://np-anotice-stock.eastmoney.com/api/security/ann"
    /// 基金概况（天天基金手机接口：`?FCODE=&deviceid=Wap&plat=Wap&product=EFund&version=2.0.0`）
    static let eastmoneyFundBase = "https://fundmobapi.eastmoney.com/FundMApi/FundBaseTypeInformation.ashx"
    /// 基金持仓（手机接口，主路；`?FCODE=&deviceid=Wap&plat=Wap&product=EFund&version=2.0.0`）
    static let eastmoneyFundHoldings = "https://fundmobapi.eastmoney.com/FundMNewApi/FundMNInverstPosition"
    /// 基金季报持仓 HTML（fundf10 兜底；`?type=jjcc&code=&topline=10000&year=&month=`）
    static let eastmoneyFundArchives = "https://fundf10.eastmoney.com/FundArchivesDatas.aspx"
    /// 场外基金估值 / 净值（手机接口；`?Fcodes=`）
    static let eastmoneyFundEstimate = "https://fundmobapi.eastmoney.com/FundMNewApi/FundMNFInfo"
    /// 全市场涨跌分布（同花顺 fuyao 实时；11 档区间 + 涨跌停家数）
    static let thsUpDownDistribution = "https://dq.10jqka.com.cn/fuyao/up_down_distribution/distribution/v2/realtime"
}
