import Foundation

/// 收盘后成交额定稿的判定口径。
///
/// 东财指数快照 `f6` 与分时 `trends2` 在 15:00 收盘集合竞价后仍可能有几分钟到十几分钟的
/// 数据延迟：15:00 刚抓到的值可能还是 1.15 万亿，过一阵才定稿成 1.20 万亿。
/// 因此收盘后需要继续轮询到 `pollUntilMinute`，且 15:05 之后看到的「早于定稿截止」的快照
/// 不能当作最终值缓存一整天；再次进入看板 / 休眠唤醒后要允许补抓一次。
public enum MarketCloseFinalize {
    /// 进入收盘后定稿补抓窗口的分钟（15:05）。
    public static let settleStartMinute = 15 * 60 + 5
    /// 收盘后继续 60s 轮询的截止分钟（15:40）。
    public static let pollUntilMinute = 15 * 60 + 40

    /// 抓取时刻是否早于收盘定稿截止（即可能是盘中 / 收盘瞬间的初值）。
    /// 缺失、格式不识别、或不是 `day` 当天的抓取，一律视为「需要补抓」。
    public static func isBeforeFinalCutoff(fetchedAt: String?, day: String) -> Bool {
        guard let fetchedAt, !fetchedAt.isEmpty else { return true }
        let normalized = fetchedAt.replacingOccurrences(of: "T", with: " ")
        guard normalized.count >= 16 else { return true }
        guard let date = ChinaTime.formatter("yyyy-MM-dd HH:mm:ss").date(from: normalized) else {
            return true
        }
        guard ChinaTime.day(date) == day else { return true }
        return ChinaTime.minutesOfDay(date) < pollUntilMinute
    }

    public static func isBeforeFinalCutoff(fetchedAt: Date?, day: String) -> Bool {
        guard let fetchedAt else { return true }
        guard ChinaTime.day(fetchedAt) == day else { return true }
        return ChinaTime.minutesOfDay(fetchedAt) < pollUntilMinute
    }

    /// 是否需要补抓「收盘定稿值」：今天已过 15:05，且当前快照抓取于定稿截止（15:40）之前。
    public static func needsFinalRefresh(fetchedAt: String?, day: String, now: Date = Date()) -> Bool {
        guard !ChinaTime.isWeekend(now), ChinaTime.day(now) == day else { return false }
        guard ChinaTime.minutesOfDay(now) >= settleStartMinute else { return false }
        return isBeforeFinalCutoff(fetchedAt: fetchedAt, day: day)
    }

    public static func needsFinalRefresh(fetchedAt: Date?, day: String, now: Date = Date()) -> Bool {
        guard !ChinaTime.isWeekend(now), ChinaTime.day(now) == day else { return false }
        guard ChinaTime.minutesOfDay(now) >= settleStartMinute else { return false }
        return isBeforeFinalCutoff(fetchedAt: fetchedAt, day: day)
    }
}
