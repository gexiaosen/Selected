import Foundation
import Observation
import SelectedCore

/// 调度时间配置：**只存「用户把哪个任务改到几点」**。
/// 任务集合本身（有几个、叫什么、出厂几点）唯一来源是 `SelectedCore.ScheduleCatalog`。
@Observable
@MainActor
final public class ScheduleTimes {
    public static let shared = ScheduleTimes()

    public struct Entry: Equatable {
        public var key: String
        public var label: String
        public var hour: Int
        public var minute: Int
    }

    /// 调度项（**按时刻升序**，与设置页展示顺序一致）。
    public private(set) var entries: [Entry] = []

    /// 调度项变化回调（Scheduler 重载任务表用）。
    @ObservationIgnored public var onReload: (() -> Void)?

    private let defaultsKey = "scheduleTimes"

    private init() {
        load()
    }

    private static let defaults: [Entry] = ScheduleCatalog.tasks.map {
        .init(key: $0.id, label: $0.label, hour: $0.hour, minute: $0.minute)
    }

    private func load() {
        // 按 key 合并：存量无该 key 的新任务用默认时间；已移除任务的旧键直接跳过。
        if let raw = UserDefaults.standard.array(forKey: defaultsKey) as? [[String: Any]] {
            var list = Self.defaults
            for d in raw {
                guard let h = d["hour"] as? Int, let m = d["minute"] as? Int,
                      (0...23).contains(h), (0...59).contains(m) else { continue }
                guard let k = d["key"] as? String else {
                    NSLog("[NOTICE] 调度时间存量数据缺 key 字段（旧格式）→ 整批回落默认")
                    entries = Self.defaults
                    return
                }
                guard let idx = list.firstIndex(where: { $0.key == k }) else { continue }
                list[idx].hour = h
                list[idx].minute = m
            }
            entries = list
        } else {
            entries = Self.defaults
        }
    }

    private func save() {
        let raw: [[String: Any]] = entries.map {
            ["key": $0.key, "label": $0.label, "hour": $0.hour, "minute": $0.minute]
        }
        UserDefaults.standard.set(raw, forKey: defaultsKey)
    }

    /// 修改某个任务的时间（**即时生效**：`Scheduler` 每 tick 动态读取）。
    @discardableResult
    public func update(key: String, hour: Int, minute: Int) -> String? {
        guard let idx = entries.firstIndex(where: { $0.key == key }) else { return nil }
        entries[idx].hour = max(0, min(23, hour))
        entries[idx].minute = max(0, min(59, minute))
        save()
        onReload?()
        return nil
    }

    public func reset() {
        entries = Self.defaults
        save()
        onReload?()
    }

    public func time(of key: String) -> (hour: Int, minute: Int)? {
        entries.first { $0.key == key }.map { ($0.hour, $0.minute) }
    }

    /// 任务键 → `"HH:mm"`（读不到 → `"—"`）。**视图里嵌调度时刻一律走这里**。
    public func clock(_ key: String) -> String {
        guard let t = time(of: key) else { return "—" }
        return String(format: "%02d:%02d", t.hour, t.minute)
    }
}