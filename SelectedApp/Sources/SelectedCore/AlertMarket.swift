import Foundation

// MARK: - 提醒市场归属（六批：全球行情并入自选 / 提醒）
//
// A 股 / 港股 / 美股 / 期货的交易时段各自独立：
//   · A 股按北京时间 09:30–11:30 / 13:00–15:00；
//   · 港股按香港时间 09:30–12:00 / 13:00–16:00；
//   · 美股按美东时间 09:30–16:00（夏令时由系统时区数据库自动换算）；
//   · 期货以北京时间近似全天（夜盘延续到周六凌晨，覆盖周五夜盘）。
// 判据仍然只有 `AlertEval` 一份；本文件只负责把「现在」换算成对应市场的
// 本地日期 / 分钟，以及每个市场「开盘 / 尾盘」对应的本地分钟区间。

public enum AlertMarket: String, CaseIterable, Sendable {
    case cn
    case hk
    case us
    case futures
}

/// 提醒所属市场的唯一路由。
///
/// 全球目录只覆盖精选标的；港股个股（如 `00700`）走既有港股代码体系，
/// 不能因为不在全球目录就回落成 A 股。尚未实现独立交易时段的亚欧指数
/// 返回 `nil`：提醒宁可明确不支持，也不能拿「期货全天」去评估闭市旧行情。
public enum AlertMarketResolver {
    public static func market(forWatchCode code: String) -> AlertMarket? {
        if let instrument = GlobalMarketCatalog.instrument(forWatchCode: code) {
            if instrument.tab == .globalIndices, instrument.alertMarket == .futures {
                return nil
            }
            return instrument.alertMarket
        }
        return StockQuotes.inferMarket(code: code) == "hk" ? .hk : .cn
    }

    public static func unsupportedMessage(forWatchCode code: String) -> String? {
        guard market(forWatchCode: code) == nil else { return nil }
        return "该指数所属市场的独立交易时段尚未接入，暂不能新增提醒；可先清空已有提醒。"
    }
}

public extension AlertWindow {
    /// 按市场取覆盖的本地分钟区间。
    ///
    /// · A 股：沿用原有 `minuteRanges`（唯一的 A 股时段定义）
    /// · 港股：全天 09:30–12:00 / 13:00–16:00；开盘前 30 分钟 / 收盘前 30 分钟
    /// · 美股：全天 09:30–16:00（美东本地分钟）；开盘前 30 分钟 / 收盘前 30 分钟
    /// · 期货：随时 = 全天；开盘 / 尾盘按北京时间日盘 09:00–10:00 / 14:30–15:00
    func contains(minuteOfDay m: Int, market: AlertMarket) -> Bool {
        switch market {
        case .cn:
            return contains(minuteOfDay: m)
        case .hk:
            switch self {
            case .anytime: return [570...720, 780...960].contains { $0.contains(m) }
            case .open:    return (570...600).contains(m)
            case .tail:    return (930...960).contains(m)
            }
        case .us:
            switch self {
            case .anytime: return (570...960).contains(m)
            case .open:    return (570...600).contains(m)
            case .tail:    return (930...960).contains(m)
            }
        case .futures:
            switch self {
            case .anytime: return (0...1439).contains(m)
            case .open:    return (540...600).contains(m)
            case .tail:    return (870...900).contains(m)
            }
        }
    }
}

/// 跨市场的本地日期 / 时刻换算（纯函数，可离线单测）。
public enum GlobalMarketSession {

    private static let nyZone = TimeZone(identifier: "America/New_York") ?? TimeZone(identifier: "UTC")!
    private static let hkZone = TimeZone(identifier: "Asia/Hong_Kong") ?? ChinaTime.zone

    private static let nyCalendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = nyZone
        return c
    }()

    private static let hkCalendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = hkZone
        return c
    }()

    private static func dayString(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// 该市场当地的 `yyyy-MM-dd`
    public static func day(_ date: Date, market: AlertMarket) -> String {
        switch market {
        case .cn, .futures: return ChinaTime.day(date)
        case .hk: return dayString(date, calendar: hkCalendar)
        case .us: return dayString(date, calendar: nyCalendar)
        }
    }

    /// 该市场当地的当日已过分钟数（0..1439）
    public static func minuteOfDay(_ date: Date, market: AlertMarket) -> Int {
        switch market {
        case .cn, .futures:
            return ChinaTime.minutesOfDay(date)
        case .hk:
            let c = hkCalendar.dateComponents([.hour, .minute], from: date)
            return (c.hour ?? 0) * 60 + (c.minute ?? 0)
        case .us:
            let c = nyCalendar.dateComponents([.hour, .minute], from: date)
            return (c.hour ?? 0) * 60 + (c.minute ?? 0)
        }
    }

    /// 该市场当地今天是否工作日（只跳周末；A 股节假日仍由 `DataSources.isTradingDay` 判）。
    ///
    /// 期货：北京时间周一至周五；周六 00:00–06:00 视作周五夜盘延续，仍算交易日。
    public static func isTradingDay(_ date: Date, market: AlertMarket) -> Bool {
        switch market {
        case .cn:
            return !ChinaTime.isWeekend(date)
        case .hk:
            let wd = hkCalendar.component(.weekday, from: date)
            return (2...6).contains(wd)
        case .us:
            let wd = nyCalendar.component(.weekday, from: date)
            return (2...6).contains(wd)
        case .futures:
            let wd = ChinaTime.weekday(date)
            if (2...6).contains(wd) { return true }
            return wd == 7 && ChinaTime.minutesOfDay(date) < 360
        }
    }

    /// 该市场是否处于可提醒的时段（用于轮询节奏与文案）；不判断节假日。
    public static func isOpen(now: Date = Date(), market: AlertMarket) -> Bool {
        guard isTradingDay(now, market: market) else { return false }
        let m = minuteOfDay(now, market: market)
        switch market {
        case .cn:
            return AlertWindow.inSession(minuteOfDay: m)
        case .hk:
            return AlertWindow.anytime.contains(minuteOfDay: m, market: .hk)
        case .us:
            return AlertWindow.anytime.contains(minuteOfDay: m, market: .us)
        case .futures:
            return true
        }
    }
}