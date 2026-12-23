import XCTest
@testable import SelectedCore

/// 个股「板块分析」：腾讯公司概况解析 + 东财 F10 代码映射 + 板块行情解析 + 名称归一化。
final class StockBoardTests: XCTestCase {

    /// 腾讯 `jiankuang` 真实片段（000001 平安银行，2026-12-22，字段原样）
    private let profileSample = #"""
    {"code":0,"msg":"","data":{"gsjj":{"plate":[{"name":"银行","id":"01801780","level":"1"},{"name":"股份制银行Ⅱ","id":"01801783","level":"2"}],"concept":[{"name":"融资融券","id":"02003596","tag":"涨停15"},{"name":"转融券标的","id":"02003631","tag":"涨停15"},{"name":"深股通","id":"02003804","tag":"涨停13"},{"name":"标普道琼斯中国","id":"02GN2102","tag":"涨停8"},{"name":"银行概念","id":"02021386","tag":""},{"name":"MSCI概念","id":"02031027","tag":""},{"name":"深圳特区","id":"02181319","tag":""},{"name":"CIPS概念","id":"02GN2054","tag":""},{"name":"纳入富时罗素","id":"02GN2091","tag":""},{"name":"破净股","id":"02GN2142","tag":""},{"name":"大盘股","id":"02GN2388","tag":""},{"name":"价值股","id":"02GN2429","tag":""}],"area":[{"name":"广东","id":"03001153"}]}}}
    """#

    /// 东财 F10 `CoreConception` 的 `ssbk` 真实片段（保留相关行，字段原样）
    private let coreSample = #"""
    {"ssbk":[
    {"SECUCODE":"000001.SZ","BOARD_CODE":"1283","BOARD_NAME":"银行","IS_PRECISE":null,"BOARD_RANK":1},
    {"SECUCODE":"000001.SZ","BOARD_CODE":"475","BOARD_NAME":"银行Ⅱ","IS_PRECISE":"0","BOARD_RANK":2},
    {"SECUCODE":"000001.SZ","BOARD_CODE":"1610","BOARD_NAME":"股份制银行Ⅲ","IS_PRECISE":null,"BOARD_RANK":3},
    {"SECUCODE":"000001.SZ","BOARD_CODE":"153","BOARD_NAME":"广东板块","IS_PRECISE":"0","BOARD_RANK":4},
    {"SECUCODE":"000001.SZ","BOARD_CODE":"1786","BOARD_NAME":"广东自贸区","IS_PRECISE":"1","BOARD_RANK":27},
    {"SECUCODE":"000001.SZ","BOARD_CODE":"1071","BOARD_NAME":"跨境支付","IS_PRECISE":"1","BOARD_RANK":28},
    {"SECUCODE":"000001.SZ","BOARD_CODE":"830","BOARD_NAME":"区块链","IS_PRECISE":"1","BOARD_RANK":29},
    {"SECUCODE":"000001.SZ","BOARD_CODE":"549","BOARD_NAME":"深圳特区","IS_PRECISE":"1","BOARD_RANK":31},
    {"SECUCODE":"000001.SZ","BOARD_CODE":"1640","BOARD_NAME":"价值股","IS_PRECISE":null,"BOARD_RANK":40}
    ],"hxtc":[]}
    """#

    /// 东财 `ulist.np/get` 板块行情真实片段（BK0475 / BK1283 / BK0830）
    private let quotesSample = #"""
    {"rc":0,"rt":11,"data":{"total":3,"diff":[
    {"f2":4550.25,"f3":1.12,"f6":29603330298.0,"f12":"BK0475","f14":"银行Ⅱ","f62":861841920.0,"f104":38,"f105":2,"f106":2,"f128":"中信银行"},
    {"f2":4550.25,"f3":1.12,"f6":29603330298.0,"f12":"BK1283","f14":"银行","f62":861841920.0,"f104":38,"f105":2,"f106":2,"f128":"中信银行"},
    {"f2":992.86,"f3":-2.34,"f6":150317178178.0,"f12":"BK0830","f14":"区块链","f62":-8363436032.0,"f104":34,"f105":200,"f106":5,"f128":"荣联科技"}
    ]}}
    """#

    // MARK: - 代码映射

    func testCodeMapping() {
        XCTAssertEqual(StockBoardSource.f10Code("600519"), "SH600519")
        XCTAssertEqual(StockBoardSource.f10Code("000001"), "SZ000001")
        XCTAssertEqual(StockBoardSource.f10Code("300750"), "SZ300750")
        XCTAssertEqual(StockBoardSource.f10Code("430047"), "BJ430047")
        XCTAssertEqual(StockBoardSource.f10Code("830799"), "BJ830799")
        XCTAssertNil(StockBoardSource.f10Code("12345"))
        XCTAssertNil(StockBoardSource.f10Code("hk00700"))
        XCTAssertEqual(StockBoardSource.tencentCode("600519"), "sh600519")
        XCTAssertEqual(StockBoardSource.tencentCode("000001"), "sz000001")
        XCTAssertEqual(StockBoardSource.tencentCode("920002"), "bj920002")
        XCTAssertNil(StockBoardSource.tencentCode(""))
    }

    func testURLs() {
        let p = StockBoardSource.profileURL(tencentCode: "sz000001")
        XCTAssertTrue(p.contains("stockinfo/jiankuang"))
        XCTAssertTrue(p.contains("code=sz000001"))
        XCTAssertTrue(p.contains("_appver=9.4"))
        let c = StockBoardSource.coreURL(f10Code: "SZ000001")
        XCTAssertTrue(c.contains("PC_HSF10/CoreConception/PageAjax"))
        XCTAssertTrue(c.contains("code=SZ000001"))
        let q = StockBoardSource.quotesURL(secids: ["90.BK1283", "90.BK0830"])
        XCTAssertTrue(q.contains("ulist.np/get"))
        XCTAssertTrue(q.contains("secids=90.BK1283,90.BK0830"))
        for f in ["f3", "f62", "f104", "f105", "f128"] { XCTAssertTrue(q.contains(f)) }
    }

    // MARK: - 腾讯公司概况

    func testParseProfile() throws {
        let p = try XCTUnwrap(StockBoardSource.parseProfile(profileSample))
        XCTAssertEqual(p.plates.map(\.name), ["银行", "股份制银行Ⅱ"])
        XCTAssertEqual(p.plates.map(\.level), [1, 2], "level 源是字符串，必须转成 Int")
        XCTAssertEqual(p.concepts.count, 12)
        XCTAssertEqual(p.concepts.first?.name, "融资融券")
        XCTAssertEqual(p.concepts.first?.tag, "涨停15")
        XCTAssertEqual(p.concepts.last?.name, "价值股")
        XCTAssertEqual(p.area, "广东")
    }

    func testParseProfileRejectsMalformed() {
        XCTAssertNil(StockBoardSource.parseProfile(""))
        XCTAssertNil(StockBoardSource.parseProfile("<html>"))
        XCTAssertNil(StockBoardSource.parseProfile(#"{"code":0,"data":{}}"#))
        // 行业链为空 = 不是个股（或结构变了）→ 判失败
        XCTAssertNil(StockBoardSource.parseProfile(#"{"data":{"gsjj":{"concept":[{"name":"A"}]}}}"#))
    }

    /// 也认 `data.data.gsjj` 这种套一层的外层形状
    func testParseProfileNestedData() throws {
        let nested = #"{"data":{"data":{"gsjj":{"plate":[{"name":"白酒","level":"1"}],"concept":[],"area":[]}}}}"#
        let p = try XCTUnwrap(StockBoardSource.parseProfile(nested))
        XCTAssertEqual(p.plates.first?.name, "白酒")
        XCTAssertEqual(p.area, "")
    }

    // MARK: - 东财 F10 代码

    func testParseCoreCodes() throws {
        let map = try XCTUnwrap(StockBoardSource.parseCoreCodes(coreSample))
        XCTAssertEqual(map["银行"], "BK1283", "同名取 BOARD_RANK 靠前的（银行 rank1 压过 银行Ⅱ rank2）")
        XCTAssertEqual(map["股份制银行"], "BK1610", "Ⅲ 被归一化掉，且数字补 4 位")
        XCTAssertEqual(map["广东"], "BK0153", "广东板块 → 去「板块」尾缀")
        XCTAssertEqual(map["深圳特区"], "BK0549")
        XCTAssertEqual(map["区块链"], "BK0830")
        XCTAssertEqual(map["价值股"], "BK1640")
        XCTAssertNil(map["银行ii"])
    }

    func testParseCoreCodesRejectsMalformed() {
        XCTAssertNil(StockBoardSource.parseCoreCodes(""))
        XCTAssertNil(StockBoardSource.parseCoreCodes("<html>"))
        XCTAssertNil(StockBoardSource.parseCoreCodes(#"{"hxtc":[]}"#))
        // 代码不是纯数字 → 跳过该行（不猜）
        let bad = #"{"ssbk":[{"BOARD_CODE":"BK1283","BOARD_NAME":"银行","BOARD_RANK":1},{"BOARD_CODE":"830","BOARD_NAME":"区块链","BOARD_RANK":2}]}"#
        let map = StockBoardSource.parseCoreCodes(bad)
        XCTAssertEqual(map, ["区块链": "BK0830"])
    }

    // MARK: - 名称归一化 / 匹配 / 过滤

    func testNormalize() {
        XCTAssertEqual(StockBoardSource.normalize("股份制银行Ⅱ"), "股份制银行")
        XCTAssertEqual(StockBoardSource.normalize("银行Ⅱ"), "银行")
        XCTAssertEqual(StockBoardSource.normalize("广东板块"), "广东")
        XCTAssertEqual(StockBoardSource.normalize("CIPS概念"), "cips")
        XCTAssertEqual(StockBoardSource.normalize("HS300_"), "hs300")
        XCTAssertEqual(StockBoardSource.normalize("中芯概念"), "中芯")
        XCTAssertEqual(StockBoardSource.normalize("AI概念"), "ai")
    }

    func testMatchCode() {
        let map = ["银行": "BK1283", "股份制银行": "BK1610", "广东": "BK0153", "深圳特区": "BK0549"]
        XCTAssertEqual(StockBoardSource.matchCode(name: "股份制银行Ⅱ", in: map, excluding: []),
                       "BK1610", "精确优先")
        XCTAssertEqual(StockBoardSource.matchCode(name: "广东", in: map, excluding: []), "BK0153")
        // 已被行业占用的代码不重复匹配（银行概念不会吃到 银行 的代码）
        XCTAssertNil(StockBoardSource.matchCode(name: "银行概念", in: map, excluding: ["BK1283", "BK1610"]),
                     "银行概念不许被误配到已占用的银行行业")
        XCTAssertEqual(StockBoardSource.matchCode(name: "深圳", in: map, excluding: []), "BK0549",
                       "包含匹配：深圳 ⊂ 深圳特区")
        XCTAssertNil(StockBoardSource.matchCode(name: "航", in: map, excluding: []),
                     "单字不参与包含匹配（防误吞）")
        XCTAssertNil(StockBoardSource.matchCode(name: "", in: map, excluding: []))
    }

    func testHiddenConcepts() {
        for bad in ["融资融券", "转融券标的", "深股通", "沪股通", "MSCI概念", "标普道琼斯中国",
                    "纳入富时罗素", "破净股", "大盘股", "昨日涨停", "昨日连板", "机构新高"] {
            XCTAssertTrue(StockBoardSource.shouldHideConcept(bad), "\(bad) 应被过滤")
        }
        for good in ["银行概念", "深圳特区", "区块链", "跨境支付", "价值股", "CIPS概念"] {
            XCTAssertFalse(StockBoardSource.shouldHideConcept(good), "\(good) 是正经题材，不该滤")
        }
    }

    // MARK: - 板块行情解析

    func testParseBoardQuotes() throws {
        let map = try XCTUnwrap(StockBoardSource.parseBoardQuotes(quotesSample))
        XCTAssertEqual(map.count, 3)
        let bank = try XCTUnwrap(map["BK0475"])
        XCTAssertEqual(bank.changePct, 1.12, accuracy: 1e-9)
        XCTAssertEqual(bank.mainNet, 861841920, accuracy: 1e-6)
        XCTAssertEqual(bank.upCount, 38)
        XCTAssertEqual(bank.downCount, 2)
        XCTAssertEqual(bank.leaderName, "中信银行")
        let chain = try XCTUnwrap(map["BK0830"])
        XCTAssertEqual(chain.changePct, -2.34, accuracy: 1e-9)
        XCTAssertEqual(chain.mainNet, -8363436032, accuracy: 1e-6)
        XCTAssertEqual(chain.downCount, 200)
    }

    func testParseBoardQuotesRejectsNonBoardAndMalformed() {
        XCTAssertNil(StockBoardSource.parseBoardQuotes("<html>"))
        XCTAssertNil(StockBoardSource.parseBoardQuotes(#"{}"#))
        let mixed = #"{"data":{"diff":[{"f12":"000001","f3":1.0},{"f12":"BK1283","f3":"-"},{"f12":"BK0830","f3":2.5}]}}"#
        let map = StockBoardSource.parseBoardQuotes(mixed)
        XCTAssertEqual(map?.count, 1, "非 BK 代码与涨跌幅为 '-' 的行都跳过")
        XCTAssertNotNil(map?["BK0830"])
    }

    // MARK: - 合并结果的结构

    func testAnalysisDerivedAccessors() {
        func q(_ name: String, level: Int) -> StockBoardQuote {
            StockBoardQuote(code: "", name: name, kind: .industry, level: level, tag: "",
                            changePct: nil, mainNet: nil, upCount: nil, downCount: nil)
        }
        let a = StockBoardAnalysis(code: "000001",
                                   industries: [q("银行", level: 1), q("股份制银行Ⅱ", level: 2)],
                                   concepts: [], areas: [])
        XCTAssertEqual(a.primaryIndustry?.name, "股份制银行Ⅱ", "末端 = 所属行业")
        XCTAssertEqual(a.parentIndustries.map(\.name), ["银行"], "上级行业从高到低")
        let single = StockBoardAnalysis(code: "600519", industries: [q("白酒", level: 1)],
                                        concepts: [], areas: [])
        XCTAssertEqual(single.primaryIndustry?.name, "白酒")
        XCTAssertTrue(single.parentIndustries.isEmpty)
    }
}