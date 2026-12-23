import XCTest
@testable import SelectedCore

// MARK: - 第五批：全球行情解析 + 自选扩展（置顶 / 备注）

final class GlobalMarketSourceTests: XCTestCase {

    private let listSample = """
    {"rc":0,"rt":11,"data":{"total":3,"diff":[
    {"f2":342.01,"f3":1.26,"f4":4.25,"f5":39085316,"f6":13333286912.0,"f7":1.95,"f8":0.27,"f9":37.6,"f10":0.56,"f12":"AAPL","f13":105,"f14":"苹果","f15":342.59,"f16":336.0,"f17":336.195,"f18":337.76,"f20":4970151565820,"f21":4970151565820,"f23":44.34},
    {"f2":22.44,"f3":0.27,"f4":0.06,"f6":9071567616.0,"f7":0.8,"f8":"-","f9":"-","f10":0.7,"f12":"02800","f13":116,"f14":"盈富基金","f15":22.52,"f16":22.34,"f17":22.4,"f18":22.38,"f20":"-","f21":"-","f23":"-"},
    {"f2":27878.63,"f3":-1.06,"f4":-298.87,"f6":"-","f7":1.5,"f8":"-","f9":"-","f10":"-","f12":"NQ00Y","f13":103,"f14":"小型纳指当月连续","f15":28278.0,"f16":27855.0,"f17":28159.85,"f18":28177.5,"f20":"-","f21":"-","f23":"-"}
    ]}}
    """

    private let detailSample = """
    {"rc":0,"data":{"f43":342.01,"f44":342.59,"f45":336.0,"f46":336.195,"f47":39085316,"f48":13333286912.0,"f57":"AAPL","f58":"苹果","f60":337.76,"f84":14532182000.0,"f85":14532182000.0,"f86":1797886800,"f92":7.7134322,"f116":4970151565820.0,"f117":4970151565820.0,"f127":"信息技术","f128":"-","f162":"-","f167":44.34,"f168":0.27,"f169":4.25,"f170":1.26,"f171":1.95}}
    """

    func testParseListRealShape() throws {
        let q = GlobalMarketSource.parseList(listSample)
        XCTAssertEqual(q.count, 3)
        let aapl = try XCTUnwrap(q["105.AAPL"])
        XCTAssertEqual(aapl.name, "苹果")
        XCTAssertEqual(aapl.price, 342.01, accuracy: 1e-9)
        XCTAssertEqual(aapl.changePercent ?? 0, 1.26, accuracy: 1e-9)
        XCTAssertEqual(aapl.amount ?? 0, 13_333_286_912.0, accuracy: 1e-3)
        XCTAssertEqual(aapl.peRatio ?? 0, 37.6, accuracy: 1e-9)
        XCTAssertEqual(aapl.pbRatio ?? 0, 44.34, accuracy: 1e-9)
        // 港股 ETF：缺值 "-" 必须折 nil，不折 0（否则界面会画成"0 换手/0 PE"）
        let hk = try XCTUnwrap(q["116.02800"])
        XCTAssertEqual(hk.price, 22.44, accuracy: 1e-9)
        XCTAssertNil(hk.turnoverRate)
        XCTAssertNil(hk.peRatio)
        XCTAssertNil(hk.marketCap)
        let fut = try XCTUnwrap(q["103.NQ00Y"])
        XCTAssertEqual(fut.price, 27878.63, accuracy: 1e-9)
        XCTAssertEqual(fut.changePercent ?? 0, -1.06, accuracy: 1e-9)
    }

    func testParseListAcceptsDictShapeAndSkipsInvalid() {
        let dict = """
        {"data":{"diff":{"0":{"f2":22.44,"f3":0.27,"f12":"02800","f13":116,"f14":"盈富基金"},
        "1":{"f2":"-","f3":"-","f12":"BAD","f13":116,"f14":"无价"}}}}
        """
        let q = GlobalMarketSource.parseList(dict)
        XCTAssertEqual(q.count, 1)
        XCTAssertNotNil(q["116.02800"])
        XCTAssertTrue(GlobalMarketSource.parseList("<html>").isEmpty)
        XCTAssertTrue(GlobalMarketSource.parseList(#"{"data":null}"#).isEmpty)
    }

    func testParseDetailFieldsAndSentinel() throws {
        let d = try XCTUnwrap(GlobalMarketSource.parseDetail(detailSample, secid: "105.AAPL"))
        XCTAssertEqual(d.code, "AAPL")
        XCTAssertEqual(d.name, "苹果")
        XCTAssertEqual(d.price, 342.01, accuracy: 1e-9)
        XCTAssertEqual(d.industry, "信息技术")
        XCTAssertEqual(d.region, "", "地区 \"-\" 应折成空串")
        XCTAssertEqual(d.totalShares ?? 0, 14_532_182_000, accuracy: 1)
        XCTAssertEqual(d.bps ?? 0, 7.7134322, accuracy: 1e-6)
        XCTAssertEqual(d.marketCap ?? 0, 4_970_151_565_820, accuracy: 1)
        XCTAssertNil(d.peRatio, "源里市盈率 \"-\" 必须 nil，让界面回落列表值")
        XCTAssertNotNil(d.updatedAt)
        // 缺现价 / data null → 无效，不能拿 0 当价格
        XCTAssertNil(GlobalMarketSource.parseDetail(#"{"data":{"f57":"AAPL"}}"#, secid: "105.AAPL"))
        XCTAssertNil(GlobalMarketSource.parseDetail(#"{"data":null}"#, secid: "105.AAPL"))
    }

    func testCatalogCoversFourTabsWithUniqueSecids() {
        XCTAssertEqual(GlobalMarketTab.allCases.map(\.title), ["美股", "美股 ETF", "港股 ETF", "期货", "全球指数"])
        for tab in GlobalMarketTab.allCases {
            let list = GlobalMarketCatalog.instruments(for: tab)
            XCTAssertGreaterThanOrEqual(list.count, 8, "\(tab.title) 标的过少")
            XCTAssertTrue(list.allSatisfy { $0.tab == tab })
            XCTAssertTrue(list.allSatisfy { $0.detailPageURL.hasPrefix("https://quote.eastmoney.com/") })
        }
        let all = GlobalMarketCatalog.all
        XCTAssertEqual(Set(all.map(\.secid)).count, all.count, "secid 不能重复")
        XCTAssertTrue(GlobalMarketCatalog.usStocks.allSatisfy { $0.secid.hasPrefix("105.") })
        XCTAssertTrue(GlobalMarketCatalog.hkETFs.allSatisfy { $0.secid.hasPrefix("116.") })
        XCTAssertTrue(GlobalMarketCatalog.futures.contains { $0.code == "NQ00Y" })
        XCTAssertTrue(GlobalMarketSource.listURL(secids: ["105.AAPL", "105.MSFT"]).contains("secids=105.AAPL,105.MSFT"))
        XCTAssertTrue(GlobalMarketSource.detailURL(secid: "105.AAPL").contains("secid=105.AAPL"))
    }
}

final class WatchExtrasTests: XCTestCase {

    private var savedDataDir: String?
    private var tempRoot = ""

    override func setUp() {
        super.setUp()
        savedDataDir = ProcessInfo.processInfo.environment["SELECTED_DATA_DIR"]
        tempRoot = NSTemporaryDirectory() + "SelectedWatchExtrasTests-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: tempRoot, withIntermediateDirectories: true)
        WatchStore.shared.close()
        SQLiteWriter.shared.close()
        DataConnections.closeAll()
        setenv("SELECTED_DATA_DIR", tempRoot, 1)
        _ = DBBootstrap.ensureReady()
    }

    override func tearDown() {
        WatchStore.shared.close()
        SQLiteWriter.shared.close()
        DataConnections.closeAll()
        if let old = savedDataDir { setenv("SELECTED_DATA_DIR", old, 1) } else { unsetenv("SELECTED_DATA_DIR") }
        if !tempRoot.isEmpty { try? FileManager.default.removeItem(atPath: tempRoot) }
        super.tearDown()
    }

    func testPinAndNotePersistAndTrim() throws {
        let store = WatchStore.shared
        XCTAssertEqual(try store.add(code: "600276", name: "恒瑞医药"), "")
        XCTAssertEqual(try store.add(code: "000001", name: "平安银行"), "")

        XCTAssertEqual(try store.setPinned(code: "600276", pinned: true), "")
        XCTAssertEqual(try store.setNote(code: "600276", note: "  等回调到 20 日线  "), "")
        let extras = store.extras()
        XCTAssertEqual(extras["600276"], WatchStore.WatchExtra(pinned: true, note: "等回调到 20 日线"))
        XCTAssertNil(extras["000001"], "没配置过的票不产生幽灵行")

        // 置顶不影响备注；改备注不影响置顶
        XCTAssertEqual(try store.setPinned(code: "600276", pinned: false), "")
        XCTAssertEqual(try store.setNote(code: "600276", note: "改备注"), "")
        XCTAssertEqual(store.extras()["600276"], WatchStore.WatchExtra(pinned: false, note: "改备注"))

        // 空备注 = 清除
        XCTAssertEqual(try store.setNote(code: "600276", note: "   "), "")
        XCTAssertEqual(store.extras()["600276"]?.note, "")

        // 超长拒绝、不静默截断
        let tooLong = String(repeating: "字", count: WatchStore.noteMaxLength + 1)
        XCTAssertTrue(try store.setNote(code: "600276", note: tooLong).contains("最多"))
        // 不在自选的票拒绝写入
        XCTAssertFalse(try store.setPinned(code: "300750", pinned: true).isEmpty)
        XCTAssertFalse(try store.setNote(code: "300750", note: "x").isEmpty)
    }

    func testRemoveWatchCleansExtras() throws {
        let store = WatchStore.shared
        XCTAssertEqual(try store.add(code: "600276", name: "恒瑞医药"), "")
        XCTAssertEqual(try store.setPinned(code: "600276", pinned: true), "")
        XCTAssertEqual(try store.setNote(code: "600276", note: "观察"), "")
        XCTAssertEqual(try store.remove(code: "600276"), "")
        XCTAssertNil(store.extras()["600276"], "移出自选必须同一事务清掉置顶/备注，重加自选不得带回旧状态")
    }

    func testGlobalSymbolsPersistInWatchlistWithExtras() throws {
        let store = WatchStore.shared
        XCTAssertEqual(try store.add(code: "105.AAPL", name: "苹果"), "")
        XCTAssertEqual(try store.add(code: "02800", name: "盈富基金"), "")
        XCTAssertEqual(try store.add(code: "103.NQ00Y", name: "纳指100期货"), "")
        XCTAssertEqual(try store.setPinned(code: "105.AAPL", pinned: true), "")
        XCTAssertEqual(try store.setNote(code: "105.AAPL", note: "财报前观察"), "")
        let codes = Set(store.watchItems().compactMap { $0["code"] as? String })
        XCTAssertTrue(codes.isSuperset(of: ["105.AAPL", "02800", "103.NQ00Y"]))
        XCTAssertEqual(store.extras()["105.AAPL"],
                       WatchStore.WatchExtra(pinned: true, note: "财报前观察"))
        XCTAssertEqual(try store.remove(code: "105.AAPL"), "")
        XCTAssertFalse(store.watchItems().contains { ($0["code"] as? String) == "105.AAPL" })
        XCTAssertNil(store.extras()["105.AAPL"])
    }

    func testExtrasTableRegisteredInSwiftOnlySchema() throws {
        let tables = try SQLiteWriter.shared.write { tx in
            try tx.query("SELECT name FROM sqlite_master WHERE type='table' AND name='watch_extras'", [])
        }
        XCTAssertEqual(tables.count, 1, "DBBootstrap 应建好 watch_extras")
    }
}
