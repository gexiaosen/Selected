import XCTest
@testable import SelectedCore

/// 两市成交额分时（看板右卡）：合并对齐 / 预计全天额口径 / 交易分钟数边界。
///
/// 只钉纯函数口径，不打真实网络；夹具里金额单位用「亿」便于读数，源内口径是元。
final class BreadthTurnoverTests: XCTestCase {

    // MARK: - 合并对齐

    func testMergeAlignsByTimeAndSumsAmounts() {
        let sh = indexDay("2026-12-23", [("09:30", 100), ("10:30", 300)])
        let sz = indexDay("2026-12-23", [("09:30", 200), ("10:30", 400)])
        let merged = BreadthTurnoverSource.merge(sh: sh, sz: sz)

        XCTAssertEqual(merged.date, "2026-12-23")
        XCTAssertEqual(merged.points.map(\.time), ["09:30", "10:30"])
        XCTAssertEqual(merged.points[0].amount, 300, accuracy: 1e-9)
        XCTAssertEqual(merged.points[1].amount, 700, accuracy: 1e-9)
    }

    /// 深证缺某个时刻的点：不折 0 补点，只取上证额。
    func testMergeSkipsMissingSidePoint() {
        let sh = indexDay("2026-12-23", [("09:30", 100), ("10:30", 300)])
        let sz = indexDay("2026-12-23", [("10:30", 400)])
        let merged = BreadthTurnoverSource.merge(sh: sh, sz: sz)

        XCTAssertEqual(merged.points.map(\.time), ["09:30", "10:30"])
        XCTAssertEqual(merged.points[0].amount, 100, accuracy: 1e-9)
        XCTAssertEqual(merged.points[1].amount, 700, accuracy: 1e-9)
    }

    // MARK: - 预计全天额 · 昨日同期占比

    func testEstimateUsesPrevDayRatioWhenAvailable() {
        // 今日 10:30 累计 8000 亿；昨日 10:30 累计 10000 亿、全天 20000 亿。
        let today = day("2026-12-23", [("09:30", 2000), ("10:30", 8000)])
        let prev = day("2026-12-22", [("09:30", 2500), ("10:30", 10000), ("15:00", 20000)])
        let est = BreadthTurnoverSource.estimate(day: today, prevDay: prev,
                                                 now: beijingDate("10:30"))

        XCTAssertEqual(est.basis, .prevDayRatio)
        XCTAssertEqual(est.currentAmount, 8000, accuracy: 1e-9)
        // 8000 / 10000 × 20000 = 16000 亿
        XCTAssertEqual(try XCTUnwrap(est.fullDayEstimate), 16000, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(est.prevDayFullDay), 20000, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(est.prevDayAmountAtSameTime), 10000, accuracy: 1e-9)
        XCTAssertEqual(est.elapsedMinutes, 60)
    }

    // MARK: - 预计全天额 · 时间进度兜底

    func testEstimateFallsBackToTimeProgress() {
        let today = day("2026-12-23", [("09:30", 2000), ("10:30", 8000)])
        let est = BreadthTurnoverSource.estimate(day: today, prevDay: nil,
                                                 now: beijingDate("10:30"))

        XCTAssertEqual(est.basis, .timeProgress)
        // 8000 × 240 / 60 = 32000 亿
        XCTAssertEqual(try XCTUnwrap(est.fullDayEstimate), 32000, accuracy: 1e-6)
        XCTAssertEqual(est.prevDayFullDay, nil)
        XCTAssertEqual(est.elapsedMinutes, 60)
    }

    /// 昨日同期点缺失（0 或 nil）→ 同样回退时间进度。
    func testEstimateFallsBackWhenPrevSameTimeMissing() {
        let today = day("2026-12-23", [("10:30", 8000)])
        let prev = day("2026-12-22", [("10:30", 0), ("15:00", 20000)])
        let est = BreadthTurnoverSource.estimate(day: today, prevDay: prev,
                                                 now: beijingDate("10:30"))

        XCTAssertEqual(est.basis, .timeProgress)
        XCTAssertEqual(try XCTUnwrap(est.fullDayEstimate), 32000, accuracy: 1e-6)
    }

    // MARK: - 开盘前 / 收盘后

    func testEstimateNilBeforeOpen() {
        let today = day("2026-12-23", [])
        let est = BreadthTurnoverSource.estimate(day: today, prevDay: nil,
                                                 now: beijingDate("09:00"))

        XCTAssertNil(est.fullDayEstimate)
        XCTAssertNil(est.basis)
        XCTAssertEqual(est.elapsedMinutes, 0)
    }

    func testEstimateNilAfterCloseButKeepsActualAmount() {
        let today = day("2026-12-23", [("15:00", 15000)])
        let est = BreadthTurnoverSource.estimate(day: today, prevDay: nil,
                                                 now: beijingDate("15:30"))

        XCTAssertNil(est.fullDayEstimate, "收盘后不再给估算值，界面展示实际全天额")
        XCTAssertEqual(est.currentAmount, 15000, accuracy: 1e-9)
        XCTAssertEqual(est.elapsedMinutes, 240)
    }

    // MARK: - 交易分钟数边界

    func testElapsedMinutesBoundaries() {
        XCTAssertEqual(BreadthTurnoverSource.elapsedMinutes(minute: 570), 0, "09:30 开盘瞬间")
        XCTAssertEqual(BreadthTurnoverSource.elapsedMinutes(minute: 690), 120, "11:30 上午收盘")
        XCTAssertEqual(BreadthTurnoverSource.elapsedMinutes(minute: 720), 120, "午休不计入")
        XCTAssertEqual(BreadthTurnoverSource.elapsedMinutes(minute: 780), 120, "13:00 下午开盘")
        XCTAssertEqual(BreadthTurnoverSource.elapsedMinutes(minute: 900), 240, "15:00 收盘")
        XCTAssertEqual(BreadthTurnoverSource.elapsedMinutes(minute: 930), 240, "收盘后封顶 240")
    }

    // MARK: - 辅助

    private func day(_ date: String, _ amounts: [(String, Double)]) -> BreadthTurnoverDay {
        BreadthTurnoverDay(date: date,
                           points: amounts.map { BreadthTurnoverPoint(time: $0.0, amount: $0.1) })
    }

    private func indexDay(_ date: String, _ amounts: [(String, Double)]) -> IndexIntradayDay {
        IndexIntradayDay(date: date, previousClose: nil,
                         points: amounts.map { MinutePoint(time: $0.0, price: 100, volume: 0, amount: $0.1) })
    }

    private func beijingDate(_ hhmm: String) -> Date {
        ChinaTime.formatter("yyyy-MM-dd HH:mm").date(from: "2026-12-23 \(hhmm)") ?? Date()
    }
}
