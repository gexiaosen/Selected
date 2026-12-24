import XCTest
@testable import SelectedCore

/// 第七轮（对齐爱盯盘）：全周期 K 线 / 复权 / 五日分时、板块排行兜底、热度排名、概览、成分股、涨停分析。
final class SeventhWaveCoreTests: XCTestCase {

    // MARK: - K 线周期 / 复权 / 解析

    func testKLinePeriodsAndAdjust() {
        XCTAssertEqual(KLinePeriod.allCases.count, 12)
        XCTAssertTrue(KLinePeriod.minute.isTrend)
        XCTAssertTrue(KLinePeriod.fiveDay.isTrend)
        XCTAssertFalse(KLinePeriod.daily.isTrend)
        XCTAssertTrue(KLinePeriod.m1.isMinuteBar)
        XCTAssertTrue(KLinePeriod.m120.isMinuteBar)
        XCTAssertFalse(KLinePeriod.weekly.isMinuteBar)
        XCTAssertEqual(KLinePeriod.m1.eastmoneyKLT, 1)
        XCTAssertEqual(KLinePeriod.m5.eastmoneyKLT, 5)
        XCTAssertEqual(KLinePeriod.m15.eastmoneyKLT, 15)
        XCTAssertEqual(KLinePeriod.m30.eastmoneyKLT, 30)
        XCTAssertNil(KLinePeriod.minute.eastmoneyKLT)
        XCTAssertNil(KLinePeriod.fiveDay.eastmoneyKLT)
        XCTAssertEqual(KLineAdjust.none.rawValue, "0")
        XCTAssertEqual(KLineAdjust.qfq.rawValue, "1")
        XCTAssertEqual(KLineAdjust.hfq.rawValue, "2")
        XCTAssertEqual(KLineAdjust.allCases.map(\.displayName), ["不复权", "前复权", "后复权"])
        XCTAssertEqual(KLinePeriod.yearly.eastmoneyKLT, 106)
        XCTAssertEqual(KLinePeriod.m120.eastmoneyKLT, 120)
    }

    func testEastmoneyKLineURL() {
        let hfq = KLineService.eastmoneyKLineURL(fullCode: "sh600519", period: .m60, count: 120,
                                                 before: nil, adjust: .hfq) ?? ""
        XCTAssertTrue(hfq.contains("secid=1.600519"))
        XCTAssertTrue(hfq.contains("klt=60"))
        XCTAssertTrue(hfq.contains("fqt=2"))
        XCTAssertTrue(hfq.contains("lmt=120"))
        XCTAssertTrue(hfq.contains("end=20500101"))
        let yearly = KLineService.eastmoneyKLineURL(fullCode: "sz000001", period: .yearly, count: 30,
                                                    before: nil, adjust: .none) ?? ""
        XCTAssertTrue(yearly.contains("secid=0.000001"))
        XCTAssertTrue(yearly.contains("klt=106"))
        XCTAssertTrue(yearly.contains("fqt=0"))
        XCTAssertNil(KLineService.eastmoneyKLineURL(fullCode: "sh600519", period: .minute, count: 10))
        XCTAssertNil(KLineService.eastmoneyKLineURL(fullCode: "sh600519", period: .fiveDay, count: 10))
    }

    func testParseEastmoneyKLines() {
        let json = #"""
        {"rc":0,"data":{"code":"600519","klines":[
          "2026-12-22,1450.00,1460.50,1470.00,1445.00,20000,2900000000.00,3.2",
          "2026-12-21,1430.00,1445.00,1450.00,1425.00,18000,2600000000.00,2.9",
          "badrow,1,2,3,4,5,6"
        ]}}
        """#
        let items = KLineService.parseEastmoneyKLines(Data(json.utf8)) ?? []
        XCTAssertEqual(items.map(\.date), ["2026-12-21", "2026-12-22"], "升序")
        XCTAssertEqual(items.last?.close ?? 0, 1460.50, accuracy: 1e-6)
        XCTAssertEqual(items.last?.volume ?? 0, 20000, accuracy: 1)
        XCTAssertEqual(items.last?.amount ?? 0, 2_900_000_000, accuracy: 1)
        XCTAssertNil(KLineService.parseEastmoneyKLines(Data("<html>".utf8)))
        XCTAssertNil(KLineService.parseEastmoneyKLines(Data(#"{"data":{"klines":[]}}"#.utf8)))
    }

    func testParseFiveDay() {
        let json = #"""
        {"rc":0,"data":{"preClose":1450.0,"trends":[
          "2026-12-18 09:31,1450.0,1452.0,1453.0,1449.0,1200,1740000,1451.0",
          "2026-12-21 09:31,1452.0,1456.0,1458.0,1451.0,1500,2180000,1454.0"
        ]}}
        """#
        let res = KLineService.parseFiveDay(Data(json.utf8))
        XCTAssertEqual(res?.previousClose ?? 0, 1450.0, accuracy: 1e-6)
        XCTAssertEqual(res?.points.count, 2)
        XCTAssertEqual(res?.points.first?.date, "2026-12-18")
        XCTAssertEqual(res?.points.first?.time, "09:31")
        XCTAssertEqual(res?.points.last?.price ?? 0, 1456.0, accuracy: 1e-6)
        XCTAssertEqual(res?.points.last?.avgPrice ?? 0, 1454.0, accuracy: 1e-6)
        XCTAssertNil(KLineService.parseFiveDay(Data(#"{"data":{"trends":[]}}"#.utf8)))
    }

    // MARK: - 腾讯板块排行兜底

    func testParseTencentRanks() {
        let text = #"""
        {"code":0,"data":{"data":[
          {"name":"白酒","zdf":1.52,"zljlr":32500,"zgb":"20/1","lzg":{"name":"贵州茅台"}},
          {"name":"银行Ⅱ","zdf":-0.36,"zljlr":-1800,"zgb":"38/2","lzg":{"name":"中信银行"}}
        ]}}
        """#
        let map = StockBoardSource.parseTencentRanks(text)
        XCTAssertEqual(map.count, 2)
        let baijiu = map[StockBoardSource.normalize("白酒")]
        XCTAssertEqual(baijiu?.changePct ?? 0, 1.52, accuracy: 1e-6)
        XCTAssertEqual(baijiu?.mainNet ?? 0, 325_000_000, accuracy: 1)
        XCTAssertEqual(baijiu?.upCount, 20)
        XCTAssertEqual(baijiu?.downCount, 1)
        XCTAssertEqual(baijiu?.leaderName, "贵州茅台")
        XCTAssertEqual(map[StockBoardSource.normalize("银行")]?.upCount, 38)
        XCTAssertTrue(StockBoardSource.parseTencentRanks("<html>").isEmpty)
    }

    // MARK: - 热度排名

    func testHotRankParsing() throws {
        let cur = #"{"data":{"rank":123,"rankChange":5,"marketAllCount":5600,"calcTime":"2026-12-23 09:30:00"}}"#
        let c = StockHotRankSource.parseCurrent(Data(cur.utf8))
        XCTAssertEqual(c?.rank, 123)
        XCTAssertEqual(c?.rankChange, 5)
        XCTAssertEqual(c?.marketAllCount, 5600)
        XCTAssertNil(StockHotRankSource.parseCurrent(Data(#"{"data":{"rank":0}}"#.utf8)))

        let his = #"{"data":[{"calcTime":"2026-12-23 09:30:00","rank":123},{"calcTime":"2026-12-23 10:00:00","rank":120},{"calcTime":"2026-12-22 09:30:00","rank":150},{"calcTime":"bad","rank":1}]}"#
        let days = StockHotRankSource.parseHistory(Data(his.utf8))
        XCTAssertEqual(days.map(\.date), ["2026-12-22", "2026-12-23"], "按日期去重升序")
        XCTAssertEqual(days.last?.rank, 123, "同日多条取先出现的（源按最新时间倒序）")
        let snap = StockHotRankSnapshot(current: c, history: days, source: .eastmoney,
                                        fallbackHotValue: nil, fallbackTag: nil)
        XCTAssertEqual(snap.history(for: .d30).count, 2)
        XCTAssertEqual(snap.history(for: .all).count, 2)
        XCTAssertEqual(StockHotRankSource.securityCode("600519"), "SH600519")
        XCTAssertEqual(StockHotRankSource.securityCode("000001"), "SZ000001")
        XCTAssertNil(StockHotRankSource.securityCode("abc"))
    }

    // MARK: - 概览

    private let overviewJK = #"""
    {"code":0,"data":{
      "gsjj":{
        "gsmz":"贵州茅台","dy":"贵州","yw":"茅台酒及系列酒的生产与销售。",
        "plate":[{"name":"食品饮料","level":"1"},{"name":"白酒Ⅱ","level":"2"}],
        "concept":[{"name":"融资融券","tag":"涨停15"},{"name":"沪股通","tag":"涨停15"},{"name":"MSCI概念","tag":"涨停8"}],
        "area":[{"name":"贵州"}]
      },
      "zyzb":{"detail":{"date":"2026-09-30","mgsy":"51.53","yyzsr":"1332.84亿","zsrzzl":"9.08","jlr":"646.27亿","jlrzzl":"6.25","mgjzc":"216.40","jzcsyl":"24.53","zcfzl":"18.20","syl":"21.50","sjl":"7.20"}},
      "gdgb":{"zgb":"12.56亿","ltgb":"12.56亿","gdrs":"27.84万户","gdrshb":"-3.21","rjcg":"2.10万股"},
      "zysr":[{"date":"2026-06-30","detail":[
        {"type":"sector","detail":[{"name":"茅台酒","income":"864.5亿","zb":"84.20"},{"name":"系列酒","income":"162.3亿","zb":"15.80"}]},
        {"type":"product","detail":[{"name":"茅台酒","income":"864.5亿","zb":"84.20"},{"name":"系列酒","income":"162.3亿","zb":"15.80"}]}
      ]}],
      "hydb":{"hyname":"白酒","date":"2026-09-30",
        "stock":{"mgsy":"51.53","jzcsyl":"24.53","Fzcfzl":"18.20","Fmll":"91.50","syl":"21.50","sjl":"7.20","f_zsz":"1.80万亿"},
        "hy":{"mgsy":"12.10","jzcsyl":"15.20","Fzcfzl":"30.10","Fmll":"75.00","syl":"28.00","sjl":"4.50"},
        "hymax":{"mgsy":"51.53","jzcsyl":"24.53","Fzcfzl":"35.00","Fmll":"91.50","syl":"40.00","sjl":"7.20"},
        "hymin":{"mgsy":"0.10","jzcsyl":"2.00","Fzcfzl":"18.20","Fmll":"45.00","syl":"12.00","sjl":"1.10"}
      },
      "fhsp":[{"nd":"2025","date":"2026-06-20","content":"10派276.24元(含税)"},{"nd":"2024","date":"2025-06-20","content":"10派238.82元(含税)"}],
      "ggjj":[{"gg":"张德芹","zw":"董事长","xc":"120.5万"},{"gg":"王莉","zw":"总经理","xc":"96.3万"}]
    }}
    """#

    private let overviewGD = #"""
    {"code":0,"data":{
      "gudongrenshu":[
        {"date":"2026-03-31","gdrs":"25.10万户","gdrshb":"1.20","gj":"65.2"},
        {"date":"2026-06-30","gdrs":"26.30万户","gdrshb":"4.78","gj":"60.1"},
        {"date":"2026-09-30","gdrs":"27.84万户","gdrshb":"5.86","gj":"58.3"}
      ],
      "shidagudong":[{"date":"2026-09-30","list":[
        {"gd":"中国贵州茅台酒厂(集团)有限责任公司","cgs":"6.79亿","zb":"54.07","bd":"0"},
        {"gd":"香港中央结算有限公司","cgs":"0.82亿","zb":"6.53","bd":"-0.12"}
      ]}],
      "liutonggudong":[{"date":"2026-09-30","list":[
        {"gd":"中国贵州茅台酒厂(集团)有限责任公司","cgs":"6.79亿","zb":"54.07","bd":"0"}
      ]}],
      "jijinchigu":[{"date":"2026-09-30","list":[
        {"gd":"易方达蓝筹精选混合","cgs":"0.05亿","zb":"0.40","bd":"0.02"}
      ]}]
    }}
    """#

    private let overviewMain = #"""
    {"code":0,"data":{"data":{
      "ylnl":{
        "ROE":{"single":[{"EndDate":20260630,"value":"20.10"},{"EndDate":20260930,"value":"24.53"}]},
        "ROA":{"single":[{"EndDate":20260930,"value":"18.88"}]},
        "NetProfitRatio":{"single":[{"EndDate":20260930,"value":"48.50"}]},
        "EPS":{"single":[{"EndDate":20260930,"value":"51.53"}]}
      },
      "cwfx":{
        "ldbl":{"Q3":[{"EndDate":20260930,"CurrentRatio":"3.85"}]},
        "sdbl":{"Q3":[{"EndDate":20260930,"QuickRatio":"3.10"}]},
        "qycs":{"Q3":[{"EndDate":20260930,"EquityMultipler":"1.22"}]}
      },
      "yynl":{
        "TotalAssetTRate":{"single":[{"EndDate":20260930,"value":"0.52"}]},
        "InventoryTRate":{"single":[{"EndDate":20260930,"value":"0.31"}]},
        "OperCycle":{"single":[{"EndDate":20260930,"value":"1160.5"}]}
      }
    }}}
    """#

    func testOverviewParseFull() throws {
        let o = try XCTUnwrap(StockOverviewSource.parse(
            jiankuangText: overviewJK, gudongText: overviewGD,
            financeMainText: overviewMain, code: "600519"))
        XCTAssertEqual(o.name, "贵州茅台")
        XCTAssertEqual(o.headquarters, "贵州")
        XCTAssertEqual(o.industryChain, ["食品饮料", "白酒Ⅱ"])
        XCTAssertEqual(o.totalMarketCapText, "1.80万亿")
        XCTAssertEqual(o.businessText, "茅台酒及系列酒的生产与销售。")
        XCTAssertEqual(o.metrics.count, 8)
        XCTAssertEqual(o.metrics.first(where: { $0.id == "eps" })?.value, "51.53")
        XCTAssertEqual(o.metrics.first(where: { $0.id == "revenue" })?.sub, "同比 9.08")
        XCTAssertEqual(o.metrics.first(where: { $0.id == "revenue" })?.subPositive, true)
        XCTAssertEqual(o.shareStructure.map(\.label), ["总股本", "流通股本", "股东户数", "人均持股"])
        XCTAssertEqual(o.shareStructure.first(where: { $0.id == "gdrs" })?.sub, "较上期减少 3.21%",
                       "负变动必须显出「减少」，不能只写百分比")
        XCTAssertEqual(o.mainBusiness.count, 1)
        XCTAssertEqual(o.mainBusiness.first?.groups.map(\.title), ["分行业", "分产品"])
        XCTAssertEqual(o.mainBusiness.first?.groups.first?.items.first?.name, "茅台酒")
        XCTAssertEqual(o.mainBusiness.first?.groups.first?.items.first?.percent ?? 0, 84.20, accuracy: 1e-6)

        let cmp = try XCTUnwrap(o.industryCompare)
        XCTAssertEqual(cmp.industryName, "白酒")
        XCTAssertEqual(cmp.metrics.count, 6)
        XCTAssertEqual(cmp.metrics.first(where: { $0.id == "debt" })?.companyText, "18.20%")
        XCTAssertEqual(cmp.metrics.first(where: { $0.id == "pe" })?.maxText, "40.00倍")

        let fin = o.financials
        XCTAssertEqual(fin.profitability.first(where: { $0.label == "净资产收益率" })?.value, "24.53")
        XCTAssertEqual(fin.profitability.first(where: { $0.label == "总资产收益率" })?.value, "18.88")
        XCTAssertEqual(fin.operations.first(where: { $0.label == "流动比率" })?.value, "3.85")
        XCTAssertEqual(fin.operations.first(where: { $0.label == "营业周期(天)" })?.value, "1160.50")

        XCTAssertEqual(o.dividends.count, 2)
        XCTAssertEqual(o.dividends.first?.nd, "2025")
        XCTAssertEqual(o.shareholderCounts.map(\.date), ["2026-03-31", "2026-06-30", "2026-09-30"], "升序")
        XCTAssertEqual(o.shareholderCounts.last?.countValue ?? 0, 27.84, accuracy: 1e-6)
        XCTAssertEqual(o.shareholderCounts.last?.changePct ?? 0, 5.86, accuracy: 1e-6)
        XCTAssertEqual(o.shareholderCounts.last?.avgMarketCapText, "58.3万")

        XCTAssertEqual(o.shareholderGroups.map(\.kind), ["top", "float", "fund"])
        XCTAssertEqual(o.shareholderGroups.first?.items.count, 2)
        XCTAssertEqual(o.shareholderGroups.first?.items.last?.ratioPct ?? 0, 6.53, accuracy: 1e-6)
        XCTAssertEqual(o.executives.first?.name, "张德芹")
        XCTAssertEqual(o.conceptGroups.map(\.label), ["涨停 15", "涨停 8"], "标签归一化并按数量降序")
        XCTAssertEqual(o.conceptGroups.first?.names, ["融资融券", "沪股通"])
    }

    func testOverviewShareholderIncreaseText() throws {
        let positiveJK = overviewJK.replacingOccurrences(of: #""gdrshb":"-3.21""#,
                                                         with: #""gdrshb":"12.09""#)
        let o = try XCTUnwrap(StockOverviewSource.parse(
            jiankuangText: positiveJK, gudongText: nil,
            financeMainText: nil, code: "600519"))
        XCTAssertEqual(o.shareStructure.first(where: { $0.id == "gdrs" })?.sub, "较上期增加 12.09%")
    }

    func testOverviewRejectsMalformedAndURLs() {
        XCTAssertNil(StockOverviewSource.parse(jiankuangText: "<html>", gudongText: nil, financeMainText: nil))
        XCTAssertNil(StockOverviewSource.parse(jiankuangText: #"{"data":{}}"#, gudongText: nil, financeMainText: nil))
        XCTAssertTrue(StockOverviewSource.jiankuangURL(code: "600519")?.contains("code=sh600519") ?? false)
        XCTAssertTrue(StockOverviewSource.gudongURL(code: "000001")?.contains("code=sz000001") ?? false)
        XCTAssertTrue(StockOverviewSource.financeMainURL(code: "600519")?.contains("symbol=sh600519") ?? false)
        XCTAssertNil(StockOverviewSource.jiankuangURL(code: "AAPL"))
        // 缺 finance/gudong 仍可只靠 jiankuang 出概览
        let partial = StockOverviewSource.parse(jiankuangText: overviewJK, gudongText: nil,
                                                financeMainText: nil, code: "600519")
        XCTAssertNotNil(partial)
        XCTAssertTrue(partial?.shareholderGroups.isEmpty ?? false)
        XCTAssertEqual(partial?.financials.operations.first?.value, "—", "缺 cwfx 时占位不崩")
    }

    // MARK: - 成分股

    func testConstituentsIndexParsing() throws {
        let text = #"""
        {"code":0,"data":{"total":2,"rank_list":[
          {"code":"sh600519","name":"贵州茅台","zxj":1460.5,"zdf":1.23,"hsl":0.45,"volume":12345,"zsz":18200},
          {"code":"sz000001","name":"平安银行","zxj":11.2,"zdf":-0.5,"hsl":1.2,"volume":880000,"zsz":2100},
          {"code":"bad","name":"无效"}
        ]}}
        """#
        let page = StockConstituentsSource.parseIndexPage(text)
        XCTAssertEqual(page.total, 2)
        XCTAssertEqual(page.items.count, 2)
        XCTAssertEqual(page.items.first?.code, "600519")
        XCTAssertEqual(page.items.first?.marketCap ?? 0, 1.82e12, accuracy: 1)
        let finished = StockConstituentsSource.finishIndex(page.items, name: "沪深300")
        XCTAssertEqual(finished.items.count, 2)
        let weights = finished.items.compactMap(\.weightPct).reduce(0, +)
        XCTAssertEqual(weights, 100, accuracy: 0.01)
        XCTAssertEqual(StockConstituentsSource.tencentIndexSymbol("000300"), "sh000300")
        XCTAssertEqual(StockConstituentsSource.tencentIndexSymbol("399001"), "sz399001")
        XCTAssertEqual(StockConstituentsSource.tencentIndexSymbol("899050"), "bj899050")
        XCTAssertNil(StockConstituentsSource.tencentIndexSymbol("AAPL"))
        XCTAssertTrue(StockConstituentsSource.parseIndexPage("bad").items.isEmpty)
    }

    // MARK: - 涨停分析

    func testLimitUpHistoryParseTradeDays() {
        let ok = #"{"status_code":0,"data":{"trade_day_list":["2026-12-22","2026-12-23","bad","2026-12-21"]}}"#
        XCTAssertEqual(LimitUpHistorySource.parseTradeDays(ok), ["2026-12-21", "2026-12-22", "2026-12-23"])
        XCTAssertNil(LimitUpHistorySource.parseTradeDays(#"{"status_code":1,"data":{}}"#))
        XCTAssertNil(LimitUpHistorySource.parseTradeDays("<html>"))
    }

    func testLimitUpReasonExtendedFields() throws {
        let item: [String: Any] = [
            "code": "603122", "reason_type": "机器人+无人机", "limit_up_type": "换手板",
            "high_days": "2天2板", "high_days_value": 131073,
            "order_amount": 2.55e8, "open_num": 1,
            "first_limit_up_time": "1797994881", "last_limit_up_time": "1797994881",
            "latest": 10.96, "change_rate": 10.04, "turnover_rate": 9.72, "currency_value": 4.36e9,
        ]
        let r = try XCTUnwrap(LimitUpReasonSource.parseItem(item))
        XCTAssertEqual(r.boards, 2)
        XCTAssertEqual(r.boardsText, "2天2板")
        XCTAssertEqual(r.price ?? 0, 10.96, accuracy: 1e-6)
        XCTAssertEqual(r.changePct ?? 0, 10.04, accuracy: 1e-6)
        XCTAssertEqual(r.turnoverRate ?? 0, 9.72, accuracy: 1e-6)
        XCTAssertEqual(r.marketValue ?? 0, 4.36e9, accuracy: 1)
        XCTAssertFalse(r.firstSeal.isEmpty)
        XCTAssertEqual(r.form, "换手板")
        XCTAssertEqual(r.reason, "机器人+无人机")
        // 首板 high_days_value = 65537 → floor 1
        var first = item
        first["high_days_value"] = 65537
        first["high_days"] = "首板"
        let r1 = try XCTUnwrap(LimitUpReasonSource.parseItem(first))
        XCTAssertEqual(r1.boards, 1)
        XCTAssertEqual(r1.boardsText, "首板")
        XCTAssertNil(LimitUpReasonSource.parseItem(["name": "no code"]))
    }
}
