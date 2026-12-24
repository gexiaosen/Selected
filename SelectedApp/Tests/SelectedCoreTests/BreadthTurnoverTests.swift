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

    // MARK: - 图表坐标轴：午休压缩 / 刻度 / 金额量级

    func testAxisMinuteCompressesLunchBreak() {
        XCTAssertEqual(BreadthTurnoverAxis.axisMinute(for: "09:30"), 0)
        XCTAssertEqual(BreadthTurnoverAxis.axisMinute(for: "10:30"), 60)
        XCTAssertEqual(BreadthTurnoverAxis.axisMinute(for: "11:30"), 120)
        XCTAssertEqual(BreadthTurnoverAxis.axisMinute(for: "12:00"), 120, "午休压到同一刻度，不占宽度")
        XCTAssertEqual(BreadthTurnoverAxis.axisMinute(for: "13:00"), 120)
        XCTAssertEqual(BreadthTurnoverAxis.axisMinute(for: "13:01"), 121)
        XCTAssertEqual(BreadthTurnoverAxis.axisMinute(for: "15:00"), 240)
        XCTAssertNil(BreadthTurnoverAxis.axisMinute(for: "09:29"))
        XCTAssertNil(BreadthTurnoverAxis.axisMinute(for: "15:01"))
    }

    func testAxisDisplayTimeAndTicks() {
        XCTAssertEqual(BreadthTurnoverAxis.timeTicks.map(\.axisMinute), [0, 60, 120, 180, 240])
        XCTAssertEqual(BreadthTurnoverAxis.timeTicks[2].label, "11:30/13:00")
        XCTAssertEqual(BreadthTurnoverAxis.displayTime(axisMinute: 0), "09:30")
        XCTAssertEqual(BreadthTurnoverAxis.displayTime(axisMinute: 60), "10:30")
        XCTAssertEqual(BreadthTurnoverAxis.displayTime(axisMinute: 120), "11:30/13:00")
        XCTAssertEqual(BreadthTurnoverAxis.displayTime(axisMinute: 180), "14:00")
        XCTAssertEqual(BreadthTurnoverAxis.displayTime(axisMinute: 240), "15:00")
    }

    func testValueTicksUseCleanUpperBoundAndCompactUnit() {
        // 1.31 万亿 → 上界 1.6 万亿，中部 0.8 万亿（统一用万亿）
        let big = BreadthTurnoverAxis.valueTicks(maxAmount: 1.31e12)
        XCTAssertEqual(big.map(\.fraction), [0, 0.5, 1])
        XCTAssertEqual(big.map(\.label), ["0", "0.8万亿", "1.6万亿"])
        XCTAssertEqual(big[2].amount, 1.6e12, accuracy: 1)

        // 85 亿 → 上界 100 亿，中部 50 亿（统一用亿）
        let small = BreadthTurnoverAxis.valueTicks(maxAmount: 85e8)
        XCTAssertEqual(small.map(\.label), ["0", "50亿", "100亿"])
        XCTAssertEqual(small[2].amount, 100e8, accuracy: 1)

        // 2000 亿 → 上界 2400 亿，中部 1200 亿（统一用亿）
        let mid = BreadthTurnoverAxis.valueTicks(maxAmount: 2000e8)
        XCTAssertEqual(mid.map(\.label), ["0", "1200亿", "2400亿"])
        XCTAssertGreaterThanOrEqual(mid.last?.amount ?? 0, 2000e8 * 1.06)
    }

    // MARK: - 收盘后成交额定稿

    private static let finalizeDay = "2026-12-23"

    func testCloseFinalizeNeedsRefreshAfterSettleForPreCloseSnapshot() {
        let now = beijingDate("15:10")
        let day = Self.finalizeDay
        // 15:00 刚过抓的初值：15:05 之后再次进入看板必须补抓。
        XCTAssertTrue(MarketCloseFinalize.needsFinalRefresh(
            fetchedAt: "\(day) 15:00:07", day: day, now: now))
        // 兼容 T 分隔的落库格式。
        XCTAssertTrue(MarketCloseFinalize.needsFinalRefresh(
            fetchedAt: "\(day)T15:00:07", day: day, now: now))
    }

    func testCloseFinalizeSkipsRefreshBeforeSettleAndAfterFinalCutoff() {
        let day = Self.finalizeDay
        XCTAssertFalse(MarketCloseFinalize.needsFinalRefresh(
            fetchedAt: "\(day) 14:59:00", day: day, now: beijingDate("15:04")),
            "15:05 前盘中轮询会继续刷新，不再额外绕过缓存")
        // 15:40 之后抓到的快照视为定稿，不再重复补抓。
        XCTAssertFalse(MarketCloseFinalize.needsFinalRefresh(
            fetchedAt: "\(day) 15:41:00", day: day, now: beijingDate("16:00")))
        // 15:24 抓到的快照若在 15:40 后再次进看板，仍允许补抓一次（防止之前抓到的是初值）。
        XCTAssertTrue(MarketCloseFinalize.needsFinalRefresh(
            fetchedAt: "\(day) 15:24:00", day: day, now: beijingDate("16:00")))
    }

    func testCloseFinalizeRejectsOtherDayWeekendAndMissingFetchTime() {
        let now = beijingDate("15:20")
        let day = Self.finalizeDay
        XCTAssertTrue(MarketCloseFinalize.needsFinalRefresh(
            fetchedAt: "2026-12-22 17:50:00", day: day, now: now),
            "昨天的快照不能当成今天的定稿值 → 需要补抓")
        XCTAssertTrue(MarketCloseFinalize.needsFinalRefresh(
            fetchedAt: nil as String?, day: day, now: now), "今天还没抓过快照 → 视为需要补抓")
        XCTAssertFalse(MarketCloseFinalize.needsFinalRefresh(
            fetchedAt: nil as String?, day: "2026-12-22", now: now), "非今日查看不补抓")
        let saturday = ChinaTime.formatter("yyyy-MM-dd HH:mm").date(from: "2026-12-26 15:20") ?? Date()
        XCTAssertFalse(MarketCloseFinalize.needsFinalRefresh(
            fetchedAt: "2026-12-26 15:00:00", day: "2026-12-26", now: saturday),
            "周末不触发")
        // Date 形式（分时 bundle 的 fetchedAt）同样遵守定稿截止。
        let pre = beijingDate("15:00")
        XCTAssertTrue(MarketCloseFinalize.needsFinalRefresh(
            fetchedAt: pre, day: day, now: now))
        XCTAssertFalse(MarketCloseFinalize.isBeforeFinalCutoff(
            fetchedAt: beijingDate("15:40"), day: day))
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
