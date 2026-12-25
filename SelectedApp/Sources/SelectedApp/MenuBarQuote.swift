import SwiftUI
import AppKit
import Observation
import SelectedCore

// MARK: - 菜单栏行情（原极简悬浮条的展示能力迁到 macOS 菜单栏）
//
// · 偏好：`MenuBarPrefs`（是否显示 / 来源 / 字段 / 轮播间隔 / 直接固定某只标的）
// · 轮播：`MenuBarRotation` 只推进当前索引，行情数据复用 `AlertMonitor` 写入的
//   `Store.liveQuotes` 与 `DashboardLiveMonitor` 写入的 `Store.liveIndexQuotes`，不额外发请求。
// · 文本：`MenuBarFormatter`（SelectedCore，可单测）。
// · 宽度：按当前来源/固定标的中的最长文本量出固定宽度，轮播时菜单栏项宽度不变，不挤动旁边图标。

struct MenuBarQuoteItem: Identifiable {
    let id: String
    let name: String
    let code: String
    let quote: StockQuote?
}

@Observable
@MainActor
final class MenuBarPrefs {
    static let shared = MenuBarPrefs()

    static let enabledKey = "menuBarQuote.enabled"
    static let fieldsKey = "menuBarQuote.fields"
    static let sourceKey = "menuBarQuote.source"
    static let intervalKey = "menuBarQuote.interval"
    static let pinnedIDKey = "menuBarQuote.pinnedID"
    /// 可选轮播间隔（秒）
    static let intervalOptions: [Double] = [2, 3, 5, 10, 30]

    var enabled: Bool {
        didSet { UserDefaults.standard.set(enabled, forKey: Self.enabledKey) }
    }
    var fields: [MenuBarField] {
        didSet {
            UserDefaults.standard.set(fields.map(\.rawValue), forKey: Self.fieldsKey)
            MenuBarRotation.shared.reset()
        }
    }
    var source: MenuBarSource {
        didSet {
            UserDefaults.standard.set(source.rawValue, forKey: Self.sourceKey)
            MenuBarRotation.shared.reset()
        }
    }
    var interval: Double {
        didSet { UserDefaults.standard.set(interval, forKey: Self.intervalKey) }
    }
    /// 直接固定在菜单栏的标的 ID（自选代码如 600519 / 看板指数代码如 sh000001）；空 = 不固定、按来源轮播。
    var pinnedID: String {
        didSet {
            UserDefaults.standard.set(pinnedID, forKey: Self.pinnedIDKey)
            MenuBarRotation.shared.reset()
        }
    }

    var isPinned: Bool { !pinnedID.isEmpty }

    private init() {
        let d = UserDefaults.standard
        // 首次启用：菜单栏直接展示行情（旧悬浮条的用户也自然迁移到菜单栏，不再弹长条窗）
        enabled = d.object(forKey: Self.enabledKey) == nil ? true : d.bool(forKey: Self.enabledKey)
        fields = MenuBarFormatter.normalize(d.stringArray(forKey: Self.fieldsKey) ?? [])
        source = MenuBarSource(rawValue: d.string(forKey: Self.sourceKey) ?? "") ?? .watchlist
        let savedInterval = d.double(forKey: Self.intervalKey)
        interval = Self.intervalOptions.contains(savedInterval) ? savedInterval : 3
        pinnedID = d.string(forKey: Self.pinnedIDKey) ?? ""
        // 旧版「固定显示」布尔键（只能停住轮播当前这只，不能固定指定标的）已废弃
        d.removeObject(forKey: "menuBarQuote.pinned")
    }

    /// 至少保留一个字段；试图取消最后一个时返回 false（UI 弹提示）。
    func toggle(_ field: MenuBarField) -> Bool {
        if fields.contains(field) {
            guard fields.count > 1 else { return false }
            fields = fields.filter { $0 != field }
        } else {
            fields = MenuBarFormatter.normalize(fields.map(\.rawValue) + [field.rawValue])
        }
        return true
    }
}

@Observable
@MainActor
final class MenuBarRotation {
    static let shared = MenuBarRotation()

    /// 当前轮播到的下标（对实际条数取模，列表变化不会越界）
    private(set) var index = 0
    private var loop: Task<Void, Never>?

    private init() {}

    /// 启动轮播计时（App 启动时调一次；固定某只标的时原地不动，不产生额外开销）。
    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                let seconds = max(1, MenuBarPrefs.shared.interval)
                try? await Task.sleep(for: .seconds(seconds))
                guard !Task.isCancelled else { break }
                self?.tick()
            }
        }
    }

    private func tick() {
        let prefs = MenuBarPrefs.shared
        guard prefs.enabled, !prefs.isPinned else { return }
        let count = items.count
        guard count > 1 else {
            if index != 0 { index = 0 }
            return
        }
        index = (index + 1) % count
    }

    func reset() {
        if index != 0 { index = 0 }
    }

    private func watchItems(from store: Store) -> [MenuBarQuoteItem] {
        store.watchItems.map { row in
            MenuBarQuoteItem(id: row.code, name: row.displayName, code: row.code,
                             quote: store.liveQuotes[row.code])
        }
    }

    private func indexItems(from store: Store) -> [MenuBarQuoteItem] {
        DashboardPrefs.shared.displayed.map { item in
            MenuBarQuoteItem(id: item.symbol, name: item.name, code: item.symbol,
                             quote: store.liveIndexQuotes[item.symbol])
        }
    }

    /// 自选列表（含持仓）全部标的 —— 设置页 / 快捷菜单直接选固定标的用
    var watchOptions: [MenuBarQuoteItem] {
        watchItems(from: Store.shared)
    }

    /// 看板指数全部标的
    var indexOptions: [MenuBarQuoteItem] {
        indexItems(from: Store.shared)
    }

    /// 当前轮播来源对应的标的列表
    var items: [MenuBarQuoteItem] {
        let store = Store.shared
        switch MenuBarPrefs.shared.source {
        case .watchlist:
            return watchItems(from: store)
        case .holdings:
            return store.watchItems.filter(\.isHolding).map { row in
                MenuBarQuoteItem(id: row.code, name: row.displayName, code: row.code,
                                 quote: store.liveQuotes[row.code])
            }
        case .indices:
            return indexItems(from: store)
        }
    }

    /// 直接固定在菜单栏的标的（跨来源查找；自选被删/指数被移除时返回 nil 并自动回落到轮播）
    var pinnedItem: MenuBarQuoteItem? {
        let id = MenuBarPrefs.shared.pinnedID
        guard !id.isEmpty else { return nil }
        let store = Store.shared
        if let row = store.watchItems.first(where: { $0.code == id }) {
            return MenuBarQuoteItem(id: row.code, name: row.displayName, code: row.code,
                                    quote: store.liveQuotes[row.code])
        }
        if let index = DashboardPrefs.shared.displayed.first(where: { $0.symbol == id }) {
            return MenuBarQuoteItem(id: index.symbol, name: index.name, code: index.symbol,
                                    quote: store.liveIndexQuotes[index.symbol])
        }
        return nil
    }

    var currentItem: MenuBarQuoteItem? {
        if let pinned = pinnedItem { return pinned }
        let list = items
        guard !list.isEmpty else { return nil }
        return list[index % list.count]
    }

    /// 菜单栏项固定宽度：取「固定标的」或「当前来源全部轮播标的」中的最长文本宽度，加缓冲。
    /// 轮播只换文本不换宽度 → 菜单栏项不抖动，旁边的系统 / 第三方图标不被推来推去。
    var stableLabelWidth: CGFloat {
        let prefs = MenuBarPrefs.shared
        let list: [MenuBarQuoteItem]
        if let pinned = pinnedItem {
            list = [pinned]
        } else {
            list = items
        }
        guard !list.isEmpty else { return 0 }
        let maxWidth = list
            .map { MenuBarTextMetrics.width(text(for: $0, fields: prefs.fields)) }
            .max() ?? 0
        return ceil(maxWidth) + 8
    }

    func text(for item: MenuBarQuoteItem, fields: [MenuBarField]) -> String {
        MenuBarFormatter.text(fields: fields, name: item.name, code: item.code, quote: item.quote)
    }
}

/// 菜单栏文本宽度测量（用系统菜单栏字体 + 等宽数字，与 SwiftUI 标签一致）
enum MenuBarTextMetrics {
    static let font: NSFont = {
        let size = NSFont.menuBarFont(ofSize: 0).pointSize
        return NSFont.monospacedDigitSystemFont(ofSize: size, weight: .regular)
    }()

    static func width(_ text: String) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }
}
