import XCTest
@testable import SelectedCore

/// 周频 ETF 动量轮动 v1.0 的规则回归：
/// · 核心计算（闸门 / 动量前 3 / 波动率目标 / 目标权重）用合成日线钉住；
/// · 与 Python 参考实现（`docs/策略调优/etf轮动`）的对照测试：用同一份日线数据复算
///   回测与最新信号，必须复现 `results_v1.json` 的结论（数据目录不在时自动跳过）。
final class EtfRotationTests: XCTestCase {

    // MARK: - 合成数据工具

    /// 生成一段等间隔交易日（只跳周末），从 `start` 起 `count` 天
    private func weekdays(from start: String, count: Int) -> [String] {
        var out: [String] = []
        var cur = start
        while out.count < count {
            guard let d = ChinaTime.parseDay(cur) else { break }
            let wd = ChinaTime.weekday(d)
            if wd != 1 && wd != 7 { out.append(cur) }
            cur = ChinaTime.shiftDays(cur, 1) ?? cur
            if cur == "" { break }
        }
        return out
    }

    /// 按收盘价序列造日线（开=前收，高/低=收盘，量额固定）
    private func bars(days: [String], closes: [Double]) -> [EtfRotationBar] {
        var out: [EtfRotationBar] = []
        for (i, d) in days.enumerated() where i < closes.count {
            let c = closes[i]
            let o = i > 0 ? closes[i - 1] : c
            out.append(EtfRotationBar(day: d, open: o, high: max(o, c), low: min(o, c),
                                      close: c, volume: 1000, amount: 1_000_000))
        }
        return out
    }

    private func makeMarket(days: [String], benchSlope: Double, includeBenchGateUp: Bool = true) -> [String: [EtfRotationBar]] {
        var m: [String: [EtfRotationBar]] = [:]
        let n = days.count
        // 沪深300ETF：linear 走势（benchSlope>0 在均线上方开闸）
        let benchCloses = (0..<n).map { 100.0 * (1 + benchSlope * Double($0)) }
        m["sh510300"] = bars(days: days, closes: benchCloses)
        // 国债ETF：几乎不走
        m["sh511010"] = bars(days: days, closes: Array(repeating: 100.0, count: n))
        // 4 只候选：不同斜率；整体斜率决定波动率大小
        for (k, item) in Array(EtfRotationPool.equity.enumerated().prefix(4)) where item.symbol != EtfRotationPool.benchmark.symbol {
            let slope = 0.002 + Double(k) * 0.0008
            let closes = (0..<n).map { 10.0 * pow(1 + slope, Double($0)) }
            m[item.symbol] = bars(days: days, closes: closes)
        }
        return m
    }

    // MARK: - 规则

    func testGateClosedGoesAllTreasury() {
        let days = weekdays(from: "2026-01-01", count: 160)
        // 基准一路下行：收盘 < MA120 → 闸门关
        let m = makeMarket(days: days, benchSlope: -0.001)
        let sig = EtfRotation.computeSignal(bars: m)
        XCTAssertNotNil(sig)
        XCTAssertFalse(sig!.gateOn)
        XCTAssertEqual(sig!.equityWeight, 0, accuracy: 1e-12)
        XCTAssertEqual(sig!.defenseWeight, 1, accuracy: 1e-12)
        XCTAssertTrue(sig!.picks.isEmpty)
    }

    func testGateOpenPicksTop3Momentum() {
        let days = weekdays(from: "2026-01-01", count: 160)
        let m = makeMarket(days: days, benchSlope: 0.0005)
        let sig = EtfRotation.computeSignal(bars: m)!
        XCTAssertTrue(sig.gateOn)
        XCTAssertEqual(sig.picks.count, 3, "动量前 3 等权")
        // 斜率最大的 3 只：池中第 4、3、2 只（k=3>2>1）
        let names = sig.picks.map(\.name)
        let expect = [EtfRotationPool.equity[3].name, EtfRotationPool.equity[2].name, EtfRotationPool.equity[1].name]
        XCTAssertEqual(names, expect, "按 60 日动量降序取前 3")
        XCTAssertTrue(sig.picks[0].momentumPct > sig.picks[1].momentumPct)
        // 权重和 = 1（股票 + 国债）
        let total = sig.picks.reduce(0.0) { $0 + $1.weight } + sig.defenseWeight
        XCTAssertEqual(total, 1.0, accuracy: 1e-9)
        // 单调上涨 → 波动率接近 0 → 不加杠杆（scale=1）
        XCTAssertEqual(sig.equityWeight, 1.0, accuracy: 1e-6)
        XCTAssertEqual(sig.defenseWeight, 0, accuracy: 1e-6)
    }

    func testVolTargetScalesEquityAndPutsRestInTreasury() {
        let days = weekdays(from: "2026-01-01", count: 160)
        var m = makeMarket(days: days, benchSlope: 0.0005)
        // 给 3 只候选 ETF 注入 ±3% 隔日震荡（年化波动 ≈ 45% > 20%）→ 股票总仓位 < 1
        for idx in [1, 2, 3] {
            let sym = EtfRotationPool.equity[idx].symbol
            var closes: [Double] = []
            for i in 0..<days.count {
                let base = 10.0 * pow(1.002, Double(i))
                let wobble = (i % 2 == 0) ? 1.03 : 1.0 / 1.03
                closes.append(base * wobble)
            }
            m[sym] = bars(days: days, closes: closes)
        }
        let sig = EtfRotation.computeSignal(bars: m)!
        XCTAssertTrue(sig.gateOn)
        guard let sigmaPct = sig.sigmaPct else { return XCTFail("应有 σ 估计") }
        XCTAssertGreaterThan(sigmaPct, 20)
        let expectScale = min(1.0, 20.0 / sigmaPct)
        XCTAssertEqual(sig.equityWeight, expectScale, accuracy: 0.02)
        XCTAssertEqual(sig.defenseWeight, 1 - expectScale, accuracy: 0.02)
        for p in sig.picks {
            XCTAssertEqual(p.weight, expectScale / 3, accuracy: 0.01)
        }
    }

    func testInsufficientHistoryReturnsNil() {
        let days = weekdays(from: "2026-01-01", count: 30)
        let m = makeMarket(days: days, benchSlope: 0.001)
        // 有数据但不足 120 日 → 信号可算（闸门默认关，防御 100%）
        let sig = EtfRotation.computeSignal(bars: m)
        XCTAssertNotNil(sig)
        XCTAssertFalse(sig!.gateOn, "算不出 MA120 时闸门按关闭处理")
        XCTAssertNil(EtfRotation.computeSignal(bars: [:]))
    }

    // MARK: - 与 Python 参考实现对照

    private var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // SelectedCoreTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // SelectedApp
            .deletingLastPathComponent()   // Selected
    }

    private func loadDocsBars() -> [String: [EtfRotationBar]]? {
        let dir = repoRoot.appendingPathComponent("docs/策略调优/etf轮动/data")
        guard FileManager.default.fileExists(atPath: dir.path) else { return nil }
        var out: [String: [EtfRotationBar]] = [:]
        for item in EtfRotationPool.all {
            let url = dir.appendingPathComponent("\(item.symbol).json")
            guard let data = try? Data(contentsOf: url),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let rows = obj["bars"] as? [[Any]] else { continue }
            var barsOut: [EtfRotationBar] = []
            for r in rows {
                guard r.count >= 6, let day = r[0] as? String,
                      let o = (r[1] as? NSNumber)?.doubleValue,
                      let c = (r[2] as? NSNumber)?.doubleValue,
                      let h = (r[3] as? NSNumber)?.doubleValue,
                      let l = (r[4] as? NSNumber)?.doubleValue,
                      let v = (r[5] as? NSNumber)?.doubleValue else { continue }
                let amt = r.count > 6 ? (r[6] as? NSNumber)?.doubleValue ?? 0 : 0
                barsOut.append(EtfRotationBar(day: day, open: o, high: h, low: l,
                                              close: c, volume: v, amount: amt))
            }
            out[item.symbol] = barsOut
        }
        return out[EtfRotationPool.benchmark.symbol] == nil ? nil : out
    }

    /// 用同一份日线复算：必须复现 Python 的 `results_v1.json`（误差 = 四舍五入一位小数）
    func testParityWithPythonReference() throws {
        guard let bars = loadDocsBars() else {
            throw XCTSkip("docs/策略调优/etf轮动/data 不在，跳过 Python 对照")
        }
        guard let bt = EtfRotation.backtest(bars: bars) else {
            return XCTFail("回测返回 nil")
        }
        let m = bt.metrics
        XCTAssertEqual(m.start, "2018-01-02")
        XCTAssertEqual(m.end, "2026-12-17")
        XCTAssertEqual(m.totalWeeks, 458)
        XCTAssertEqual(m.gateClosedWeeks, 225)
        XCTAssertEqual(m.cagrPct, 14.0, accuracy: 0.15, "年化")
        XCTAssertEqual(m.volPct, 12.8, accuracy: 0.15, "波动")
        XCTAssertEqual(m.mddPct, -14.2, accuracy: 0.15, "最大回撤")
        XCTAssertEqual(m.sharpe, 1.10, accuracy: 0.02, "夏普")
        XCTAssertEqual(m.turnoverPerYear, 8.5, accuracy: 0.3, "换手/年")

        let sig = try XCTUnwrap(EtfRotation.computeSignal(bars: bars))
        XCTAssertEqual(sig.date, "2026-12-17")
        XCTAssertFalse(sig.gateOn, "2026-12-17 沪深300ETF 收盘 4.069 < MA120 4.459")
        XCTAssertEqual(sig.defenseWeight, 1.0, accuracy: 1e-9)
        XCTAssertEqual(sig.equityWeight, 0.0, accuracy: 1e-9)
        XCTAssertTrue(sig.picks.isEmpty)
    }
}
