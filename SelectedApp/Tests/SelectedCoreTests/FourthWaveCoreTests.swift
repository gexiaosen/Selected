import XCTest
@testable import SelectedCore

// MARK: - 指数历史分时

final class IndexIntradayTests: XCTestCase {

    func testSecidMapping() {
        XCTAssertEqual(IndexIntradaySource.secid(for: "sh000001"), "1.000001")
        XCTAssertEqual(IndexIntradaySource.secid(for: "sz399001"), "0.399001")
        XCTAssertEqual(IndexIntradaySource.secid(for: "bj899050"), "0.899050")
        XCTAssertNil(IndexIntradaySource.secid(for: "hk00700"))
    }

    func testURLClampsDays() {
        let url = IndexIntradaySource.url(fullCode: "sh000001", ndays: 99) ?? ""
        XCTAssertTrue(url.contains("secid=1.000001"))
        XCTAssertTrue(url.contains("ndays=5"))
        XCTAssertFalse(url.contains("hk"))
    }

    func testParseGroupsDaysResetsCumulativeAndFillsPreClose() {
        let json = """
        {"data":{"preClose":3000.0,"trends":[
        "2026-12-19 09:30,0.00,2990.00,2990.00,2990.00,100,1000.00,2990",
        "2026-12-19 09:31,0.00,2992.00,2992.00,2991.00,50,600.00,2991",
        "2026-12-19 11:31,0.00,2993.00,2993.00,2993.00,10,100.00,2991",
        "2026-12-19 15:00,0.00,2995.00,2995.00,2995.00,20,300.00,2992",
        "2026-12-22 09:30,0.00,3005.00,3005.00,3005.00,30,400.00,3005",
        "2026-12-22 09:31,0.00,3008.00,3008.00,3006.00,40,500.00,3006",
        "2026-12-22 15:00,3008.00,3010.00,3010.00,3008.00,25,350.00,3005"
        ]}}
        """
        let days = IndexIntradaySource.parse(Data(json.utf8)) ?? []
        XCTAssertEqual(days.count, 2)
        XCTAssertEqual(days[0].date, "2026-12-19")
        XCTAssertNil(days[0].previousClose, "最早一天源未给昨收，不猜")
        XCTAssertEqual(days[0].points.count, 3, "午休 11:31 应被过滤")
        XCTAssertEqual(days[0].points.last?.price, 2995.0)
        XCTAssertEqual(days[0].points.last?.volume, 170.0)
        XCTAssertEqual(days[0].points.last?.amount, 1900.0)
        XCTAssertEqual(days[1].date, "2026-12-22")
        XCTAssertEqual(days[1].previousClose, 3000.0)
        XCTAssertEqual(days[1].points.first?.volume, 30.0, "新的一天累计量要归零")
        XCTAssertEqual(days[1].lastPrice, 3010.0)
        XCTAssertEqual(days[1].changePct ?? 0, 10.0 / 3000.0 * 100, accuracy: 0.0001)
        XCTAssertEqual(days[1].openPrice, 3005.0)
        XCTAssertEqual(days[1].highPrice, 3010.0)
        XCTAssertEqual(days[1].lowPrice, 3005.0)
        XCTAssertEqual(days[1].amount, 1250.0)
    }

    func testParseRejectsEmptyOrGarbage() {
        XCTAssertNil(IndexIntradaySource.parse(Data("{}".utf8)))
        XCTAssertNil(IndexIntradaySource.parse(Data("{\"data\":{\"trends\":[]}}".utf8)))
    }
}

// MARK: - 涨跌分布

final class BreadthDistributionTests: XCTestCase {

    private let sample = """
    {"status_code":0,"data":{"up":1081,"down":4404,"flat":90,"limit_up":36,"limit_down":28,
    "last_update_time":"2026-12-22 15:00:00","table":[
    {"value":21,"key":">10%"},{"value":153,"key":"10~7"},{"value":296,"key":"7~5"},
    {"value":863,"key":"5~3"},{"value":3071,"key":"3~0"},{"value":90,"key":"0"},
    {"value":880,"key":"0~3"},{"value":98,"key":"3~5"},{"value":34,"key":"5~7"},
    {"value":42,"key":"7~10"},{"value":27,"key":">10%"}]}}
    """

    func testParseElevenBucketsDirectional() {
        let d = BreadthDistributionSource.parse(sample)
        XCTAssertNotNil(d)
        guard let d else { return }
        XCTAssertEqual(d.buckets.count, 11)
        XCTAssertEqual(d.buckets.first?.direction, .down)
        XCTAssertEqual(d.buckets.first?.count, 21)
        XCTAssertEqual(d.buckets[5].direction, .flat)
        XCTAssertEqual(d.buckets[5].count, 90)
        XCTAssertEqual(d.buckets.last?.direction, .up)
        XCTAssertEqual(d.buckets.last?.count, 27)
        XCTAssertEqual(d.buckets.first?.label, "≤ -10%")
        XCTAssertEqual(d.buckets.last?.shortLabel, "≥+10")
        XCTAssertEqual(d.up, 1081)
        XCTAssertEqual(d.down, 4404)
        XCTAssertEqual(d.limitUp, 36)
        XCTAssertEqual(d.limitDown, 28)
        XCTAssertEqual(d.updatedTime, "2026-12-22 15:00:00")
        XCTAssertEqual(d.maxCount, 3071)
        XCTAssertEqual(d.total, 5575)
    }

    func testParseRejectsWrongShape() {
        XCTAssertNil(BreadthDistributionSource.parse("not json"))
        XCTAssertNil(BreadthDistributionSource.parse("{\"status_code\":1,\"data\":{}}"))
        let short = "{\"status_code\":0,\"data\":{\"table\":[{\"value\":1,\"key\":\"0\"}]}}"
        XCTAssertNil(BreadthDistributionSource.parse(short))
    }
}

// MARK: - 涨停分析 + 天梯

final class LimitUpAnalysisTests: XCTestCase {

    private func rec(_ date: String, code: String, boards: Int, seal: Double,
                     first: String = "09:30:00") -> LimitUpRecord {
        LimitUpRecord(date: date, code: code, name: "票\(code)", price: 10, changePct: 10,
                      amount: 1e8, turnoverRate: 5, floatCap: 5e9, totalCap: 5e9,
                      boards: boards, statDays: boards, statBoards: boards,
                      firstSeal: first, lastSeal: first, brokenCount: 0,
                      sealFund: seal, industry: "行业")
    }

    func testAnalysisCountsAndStrengthOrder() {
        let records = [
            rec("2026-12-10", code: "600001", boards: 2, seal: 3e7),
            rec("2026-12-01", code: "600001", boards: 1, seal: 1e7),
            rec("2026-12-18", code: "600001", boards: 3, seal: 5e7),
        ]
        let a = LimitUpAnalysis(records: records)
        XCTAssertEqual(a.count, 3)
        XCTAssertEqual(a.maxBoards, 3)
        XCTAssertEqual(a.latest?.date, "2026-12-18")
        XCTAssertEqual(a.strength.map(\.date), ["2026-12-01", "2026-12-10", "2026-12-18"])
        XCTAssertEqual(a.strength.map(\.boards), [1, 2, 3])
        XCTAssertEqual(a.strength.last?.sealFund, 5e7)
        XCTAssertEqual(LimitUpAnalysis(records: []).count, 0)
        XCTAssertNil(LimitUpAnalysis(records: []).latest)
    }

    func testLadderGroupsByBoardsDescAndSealFundDesc() {
        let rows = [
            rec("2026-12-22", code: "000001", boards: 1, seal: 2e7),
            rec("2026-12-22", code: "000002", boards: 3, seal: 1e7),
            rec("2026-12-22", code: "000003", boards: 1, seal: 9e7),
            rec("2026-12-22", code: "000004", boards: 2, seal: 4e7),
            rec("2026-12-22", code: "000005", boards: 3, seal: 6e7),
        ]
        let groups = LimitUpLadder.groups(from: rows)
        XCTAssertEqual(groups.map(\.boards), [3, 2, 1])
        XCTAssertEqual(groups.map(\.title), ["3 板", "2 板", "首板"])
        XCTAssertEqual(groups[0].total, 2)
        XCTAssertEqual(groups[0].rows.map(\.code), ["000005", "000002"])
        XCTAssertEqual(groups[2].rows.map(\.code), ["000003", "000001"])
        XCTAssertTrue(LimitUpLadder.groups(from: []).isEmpty)
    }
}

// MARK: - 基金资料

final class FundInfoTests: XCTestCase {

    func testProfileParse() {
        let json = """
        {"Datas":{"FCODE":"159338","SHORTNAME":"中证A500ETF国泰","FTYPE":"指数型-股票",
        "DWJZ":"1.0823","FSRQ":"2026-12-21","LJJZ":"1.0823",
        "SYL_Y":"3.21","RANKM":"--","SYL_3Y":"8.90","RANKQ":"120/3000",
        "SYL_6Y":"12.50","RANKHY":"50/800","SYL_1N":"21.30","RANKY":"88/1200",
        "JJGS":"国泰基金","JJJL":"张三","ENDNAV":"12345678900","ISSBDATE":"2024-09-10",
        "SGZT":"开放申购","SHZT":"开放赎回","RISKLEVEL":"中高风险","FUNDINVEST":"贵州茅台,宁德时代"}}
        """
        let p = FundProfileSource.parse(json)
        XCTAssertEqual(p?.code, "159338")
        XCTAssertEqual(p?.name, "中证A500ETF国泰")
        XCTAssertEqual(p?.type, "指数型-股票")
        XCTAssertEqual(p?.netValue, 1.0823)
        XCTAssertEqual(p?.monthReturn, 3.21)
        XCTAssertEqual(p?.monthRank, "")
        XCTAssertEqual(p?.threeMonthRank, "120/3000")
        XCTAssertEqual(p?.scale, 12_345_678_900)
        XCTAssertEqual(p?.netValueDate, "2026-12-21")
        XCTAssertEqual(p?.establishedDate, "2024-09-10")
        XCTAssertNil(FundProfileSource.parse("{}"))
    }

    func testHoldingsMobileParseAndLinkFund() {
        let json = """
        {"Expansion":"2026-09-30","Datas":{"fundStocks":[
        {"GPDM":"300308","GPJC":"中际旭创","JZBL":"3.18","PCTNVCHGTYPE":"增持","PCTNVCHG":"0.57","INDEXNAME":"通信设备"},
        {"GPDM":"600519","GPJC":"贵州茅台","JZBL":"2.90","PCTNVCHGTYPE":"减持","PCTNVCHG":"-0.12","INDEXNAME":"酿酒行业"}]}}
        """
        let h = FundHoldingsSource.parseMobile(json, code: "159338")
        XCTAssertEqual(h?.deadline, "2026-09-30")
        XCTAssertEqual(h?.items.count, 2)
        XCTAssertEqual(h?.items.first?.code, "300308")
        XCTAssertEqual(h?.items.first?.ratioPct, 3.18)
        XCTAssertEqual(h?.items.first?.changeText, "增持 +0.57%")
        XCTAssertEqual(h?.items.last?.changeText, "减持 -0.12%")

        let link = """
        {"Expansion":"2026-09-30","Datas":{"fundStocks":[],"ETFCODE":"159338","ETFSHORTNAME":"中证A500ETF国泰"}}
        """
        let l = FundHoldingsSource.parseMobile(link, code: "001001")
        XCTAssertEqual(l?.items.count, 1)
        XCTAssertEqual(l?.items.first?.changeType, "联接")
        XCTAssertEqual(l?.items.first?.ratioPct, 100)
        XCTAssertNil(FundHoldingsSource.parseMobile("{\"Datas\":{}}", code: "001001"))
    }

    func testHoldingsHTMLParsePicksNewestQuarter() {
        let html = """
        var apidata={ content:"<h4 class='t'><label class='left'><a>老基金</a> 2026年2季度</label><label class='right'><font class='px12'>2026-06-30</font></label></h4><table class='w782 comm tzxq'><tr><td>1</td><td>600519</td><td>贵州茅台</td><td>1</td><td>2</td><td>3</td><td>8.50%</td><td>1</td><td>1</td></tr></table><h4 class='t'><label class='left'><a>新基金</a> 2026年3季度</label><label class='right'><font class='px12'>2026-09-30</font></label></h4><table class='w782 comm tzxq'><tr><td>1</td><td>300308</td><td>中际旭创</td><td>1</td><td>2</td><td>3</td><td>3.18%</td><td>1</td><td>1</td></tr></table>",arryear:[2026],curyear:2026};
        """
        let h = FundHoldingsSource.parseHTML(html)
        XCTAssertEqual(h?.deadline, "2026-09-30")
        XCTAssertEqual(h?.items.count, 1)
        XCTAssertEqual(h?.items.first?.code, "300308")
        XCTAssertEqual(h?.items.first?.ratioPct, 3.18)
    }

    func testEstimateParseWithAndWithoutValuation() {
        let withEst = """
        {"Datas":[{"FCODE":"005827","SHORTNAME":"易方达蓝筹","PDATE":"2026-12-21","NAV":"2.1000","ACCNAV":"2.1000","NAVCHGRT":"0.50","GSZ":"2.1200","GSZZL":"0.95","GZTIME":"2026-12-22 14:30"}]}
        """
        let e = FundEstimateSource.parse(withEst)
        XCTAssertEqual(e?.code, "005827")
        XCTAssertTrue(e?.hasEstimate == true)
        XCTAssertEqual(e?.estimatedNav, 2.12)
        XCTAssertEqual(e?.estimatedChangePct, 0.95)
        XCTAssertEqual(e?.navChangePct, 0.5)

        let noEst = """
        {"Datas":[{"FCODE":"110022","SHORTNAME":"易方达消费","PDATE":"2026-12-21","NAV":"3.0690","ACCNAV":"3.0690","NAVCHGRT":"-0.13","GSZ":null,"GSZZL":null,"GZTIME":null}]}
        """
        let n = FundEstimateSource.parse(noEst)
        XCTAssertEqual(n?.nav, 3.069)
        XCTAssertFalse(n?.hasEstimate ?? true)
        XCTAssertNil(FundEstimateSource.parse("{\"Datas\":[]}"))
    }
}