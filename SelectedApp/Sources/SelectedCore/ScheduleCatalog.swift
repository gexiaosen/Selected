import Foundation

/// **可调度任务的注册表**：有哪些任务、各叫什么、出厂默认几点、完成通知怎么收尾。
///
/// 唯一真值：`ScheduleTimes` 只管「用户改过的时刻」（存 UserDefaults）；
/// `Scheduler` 只管执行分派，不再持有任何任务表。
public enum ScheduleCatalog {

    /// 完成通知标题的**后缀**（与 `label` 拼成整句：「板块热度」+「已入库」）。
    public enum NotifySuffix: String, Sendable {
        case stored = "已入库"
    }

    public struct Task: Sendable, Equatable {
        public let id: String
        public let label: String
        /// **出厂**默认时刻（用户可在设置页改；实际时刻以 `ScheduleTimes` 为准）
        public let hour: Int
        public let minute: Int
        public let suffix: NotifySuffix

        /// 完成通知标题 = `label` + 后缀（唯一出口，没有例外）。
        public var notifyTitle: String { label + suffix.rawValue }

        /// 当日分钟数（比较先后用）
        public var minuteOfDay: Int { hour * 60 + minute }

        public init(id: String, label: String, hour: Int, minute: Int, suffix: NotifySuffix) {
            self.id = id
            self.label = label
            self.hour = hour
            self.minute = minute
            self.suffix = suffix
        }
    }

    /// 注册表 —— **按出厂时刻升序**。
    public static let tasks: [Task] = [
        // 板块热度：15:00 收盘定稿后、涨停统计之前。
        .init(id: "boardheat", label: "板块热度", hour: 15, minute: 10, suffix: .stored),
        // ETF 轮动：日线收盘定稿后，拉 40 只 ETF 前复权日线 → 算信号 → 落 rot_signals。
        .init(id: "etfrot", label: "ETF 轮动", hour: 15, minute: 12, suffix: .stored),
        // 涨停统计：涨停在收盘时定稿，排在板块热度之后、指标快照之前。
        .init(id: "limitup", label: "涨停统计", hour: 15, minute: 15, suffix: .stored),
        // 指标快照：输入是「历史K线缓存 + 今日收盘行情」，必须收盘定稿后。
        .init(id: "indsnap", label: "指标快照", hour: 15, minute: 25, suffix: .stored),
    ]

    public static func task(_ id: String) -> Task? { tasks.first { $0.id == id } }

    public static var ids: [String] { tasks.map(\.id) }

    /// 任务的**展示顺序**（按时刻稳定升序；圆点行 / 菜单栏按时间线读）。
    public static var displayOrder: [String] { tasksInDisplayOrder.map(\.id) }

    public static var tasksInDisplayOrder: [Task] {
        RoundOrder.sortedByMinuteOfDay(tasks, \.minuteOfDay)
    }
}