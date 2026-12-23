import XCTest
@testable import SelectedCore

/// ETF 异动「选中交互」相关的回归与性能基线。
///
/// 这一组锁两件事：
/// 1. `EtfRow` 的值语义（Equatable）成立 —— 清单行视图靠它跳过未变更重绘，
///    选中切换时不整表重建；
/// 2. 按 code 查行的正确性，供分析卡 / 面包屑复用。
final class EtfSelectionPerfTests: XCTestCase {

    // MARK: - 工具

    private func makeFund(code: String = "510300", name: String = "沪深300ETF",
                          indexName: String = "沪深300") -> EtfFund {
        EtfFund(code: code, name: name, indexName: indexName, group: .core)
    }

    private func makeQuote(price: Double = 4.0, pct: Double = 0.5,
                           amountYi: Double = 50) -> EtfQuote {
        EtfQuote(symbol: "sh510300", code: "510300", name: "沪深300ETF",
                 ts: Date(timeIntervalSince1970: 1_766_000_000),
                 price: price, prevClose: price / (1 + pct / 100), pct: pct,
                 amountYuan: amountYi * 1e8, volumeLots: amountYi * 1e6,
                 outerLots: 1000, innerLots: 800, source: "tencent", book: nil)
    }

    private func makeRow(code: String = "510300", price: Double = 4.0,
                         ratio: Double? = 2.0, amountYi: Double? = 4.0) -> EtfRow {
        var window = EtfWindowResult()
        window.ratio = ratio
        window.amountYi = amountYi
        window.direction = .buy
        return EtfRow(fund: makeFund(code: code), quote: makeQuote(price: price),
                      window: window, activity: nil, early: nil,
                      cumulativeRatio: ratio, fresh: true, earlyFresh: false)
    }

    // MARK: - 值语义

    func testEtfRowEquatableSameValue() {
        let a = makeRow()
        let b = makeRow()
        XCTAssertEqual(a, b)
    }

    func testEtfRowEquatableDifferentQuote() {
        let a = makeRow(price: 4.0)
        let b = makeRow(price: 4.1)
        XCTAssertNotEqual(a, b)
    }

    func testEtfRowEquatableDifferentRatio() {
        let a = makeRow(ratio: 2.0)
        let b = makeRow(ratio: 3.0)
        XCTAssertNotEqual(a, b)
    }

    // MARK: - 按 code 查行（分析卡 / 面包屑共用）

    func testFindRowByCode() {
        let rows = [makeRow(code: "510300"), makeRow(code: "510500"), makeRow(code: "159915")]
        XCTAssertEqual(rows.first { $0.fund.code == "510500" }?.fund.name, "沪深300ETF")
        XCTAssertNil(rows.first { $0.fund.code == "999999" })
    }

    // MARK: - 性能基线：一批行的值比对不应成瓶颈

    func testRowEqualityComparisonPerf() {
        let rows = (0..<200).map { makeRow(code: "5103\($0)") }
        let copy = rows
        measure {
            for (lhs, rhs) in zip(rows, copy) {
                _ = lhs == rhs
            }
        }
    }
}
