import Testing
import Foundation
@testable import SelectedCore

@Suite("菜单栏行情格式化")
struct MenuBarQuoteTests {

    private func quote(code: String = "600519", name: String = "贵州茅台",
                       price: Double = 1530.10, change: Double = 18.60,
                       changePct: Double = 1.23,
                       high: Double = 1539.75, low: Double = 1519.11,
                       turnover: Double = 123600, volume: Double = 50000) -> StockQuote {
        StockQuote(market: "sh", code: code, name: name, currentPrice: price,
                   previousClose: price - change, openPrice: 1527.00,
                   highPrice: high, lowPrice: low, volume: volume, turnover: turnover,
                   change: change, changePercent: changePct,
                   turnoverRate: nil, peRatio: nil, marketCap: nil,
                   circulationMarketCap: nil, amplitude: nil, volumeRatio: nil,
                   pbRatio: nil, limitUp: nil, limitDown: nil)
    }

    @Test("默认字段 = 名称 价格 涨跌幅")
    func defaultText() {
        let text = MenuBarFormatter.text(fields: MenuBarFormatter.defaultFields,
                                         name: "贵州茅台", code: "600519",
                                         quote: quote())
        #expect(text == "贵州茅台 1530.10 +1.23%")
    }

    @Test("全字段按声明顺序拼接，带符号与量纲正确")
    func allFields() {
        let text = MenuBarFormatter.text(fields: MenuBarField.allCases,
                                         name: "贵州茅台", code: "600519",
                                         quote: quote())
        #expect(text == "贵州茅台 600519 1530.10 +18.60 +1.23% 1539.75 1519.11 12.36亿 5.00万手")
    }

    @Test("缺失行情用占位符，名称缺失回落代码")
    func missingQuote() {
        let text = MenuBarFormatter.text(fields: [.name, .code, .price, .changePercent],
                                         name: "", code: "600519", quote: nil)
        #expect(text == "600519 600519 — —")
    }

    @Test("字段配置归一：去重、按固定顺序、未知忽略、空回落默认")
    func normalize() {
        #expect(MenuBarFormatter.normalize(["changePercent", "name", "name", "bogus"])
                == [.name, .changePercent])
        #expect(MenuBarFormatter.normalize([]) == MenuBarFormatter.defaultFields)
        #expect(MenuBarFormatter.normalize(["volume", "code", "price"])
                == [.code, .price, .volume])
    }

    @Test("场内基金价格走三位小数（涨跌额同精度）")
    func fundDigits() {
        let q = quote(code: "159338", name: "中证A500ETF国泰",
                      price: 1.019, change: 0.004, changePct: 0.39,
                      high: 1.026, low: 1.019, turnover: 308200, volume: 123456)
        let text = MenuBarFormatter.text(fields: [.price, .change],
                                         name: "中证A500ETF国泰", code: "159338", quote: q)
        #expect(text == "1.019 +0.004")
    }
}