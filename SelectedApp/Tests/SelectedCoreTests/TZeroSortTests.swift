import XCTest
@testable import SelectedCore

/// T+0 ETF 表头排序纯逻辑：默认口径（涨幅降序 + 代码兜底）、降序 / 升序、平局兜底。
final class TZeroSortTests: XCTestCase {

    /// 构造三只样本：A 涨幅最高 / B 规模最大 / C 居中，各周期值交错便于逐列校验。
    private func makeItems() -> [T0ETFItem] {
        [
            T0ETFItem(code: "A", name: "甲", changePct: 3.0, premiumRatio: -1.0,
                      dealAmount: 100, scale: 10, weekPct: 1, monthPct: 2, threeMonthPct: 3,
                      indexName: "指数甲", indexCode: "IDX.A"),
            T0ETFItem(code: "B", name: "乙", changePct: 1.0, premiumRatio: 2.0,
                      dealAmount: 300, scale: 30, weekPct: 3, monthPct: 1, threeMonthPct: 2,
                      indexName: "指数乙", indexCode: "IDX.B"),
            T0ETFItem(code: "C", name: "丙", changePct: 2.0, premiumRatio: 0.5,
                      dealAmount: 200, scale: 20, weekPct: 2, monthPct: 3, threeMonthPct: 1,
                      indexName: "指数丙", indexCode: "IDX.C"),
        ]
    }

    func testDefaultSortKeepsCurrentOrder() {
        // nil = 默认口径：涨幅降序；平局按代码升序兜底（与改造前现状一致）。
        let sorted = T0EtfSource.sorted(makeItems(), sort: nil)
        XCTAssertEqual(sorted.map(\.code), ["A", "C", "B"])
    }

    func testDescSortByScale() {
        let sorted = T0EtfSource.sorted(makeItems(),
                                        sort: T0Sort(key: .scale, order: .desc))
        XCTAssertEqual(sorted.map(\.code), ["B", "C", "A"], "规模降序：30 → 20 → 10")
    }

    func testAscSortByAmount() {
        let sorted = T0EtfSource.sorted(makeItems(),
                                         sort: T0Sort(key: .amount, order: .asc))
        XCTAssertEqual(sorted.map(\.code), ["A", "C", "B"], "成交额升序：100 → 200 → 300")
    }

    func testEverySortKeyMapsToField() {
        let items = makeItems()
        // 涨幅降序：A > C > B
        XCTAssertEqual(T0EtfSource.sorted(items, sort: T0Sort(key: .pct, order: .desc)).map(\.code),
                       ["A", "C", "B"])
        // 溢价率降序：B(2.0) > C(0.5) > A(-1.0)
        XCTAssertEqual(T0EtfSource.sorted(items, sort: T0Sort(key: .premium, order: .desc)).map(\.code),
                       ["B", "C", "A"])
        // 近一周降序：B(3) > C(2) > A(1)
        XCTAssertEqual(T0EtfSource.sorted(items, sort: T0Sort(key: .week, order: .desc)).map(\.code),
                       ["B", "C", "A"])
        // 近一月降序：C(3) > A(2) > B(1)
        XCTAssertEqual(T0EtfSource.sorted(items, sort: T0Sort(key: .month, order: .desc)).map(\.code),
                       ["C", "A", "B"])
        // 近三月降序：A(3) > B(2) > C(1)
        XCTAssertEqual(T0EtfSource.sorted(items, sort: T0Sort(key: .three, order: .desc)).map(\.code),
                       ["A", "B", "C"])
    }

    func testTieBreakFallsBackToCodeAscending() {
        let tied = [
            T0ETFItem(code: "B", name: "乙", changePct: 2.0, premiumRatio: 0,
                      dealAmount: 0, scale: 0, weekPct: 0, monthPct: 0, threeMonthPct: 0,
                      indexName: "x", indexCode: "IDX.B"),
            T0ETFItem(code: "A", name: "甲", changePct: 2.0, premiumRatio: 0,
                      dealAmount: 0, scale: 0, weekPct: 0, monthPct: 0, threeMonthPct: 0,
                      indexName: "x", indexCode: "IDX.A"),
        ]
        let sorted = T0EtfSource.sorted(tied, sort: T0Sort(key: .scale, order: .desc))
        XCTAssertEqual(sorted.map(\.code), ["A", "B"], "同值平局按代码升序兜底，顺序稳定")
    }

    func testAscThenDescRoundTrip() {
        let items = makeItems()
        let asc = T0EtfSource.sorted(items, sort: T0Sort(key: .scale, order: .asc))
        XCTAssertEqual(asc.map(\.code), ["A", "C", "B"])
        let desc = T0EtfSource.sorted(items, sort: T0Sort(key: .scale, order: .desc))
        XCTAssertEqual(desc.map(\.code), ["B", "C", "A"])
    }
}
