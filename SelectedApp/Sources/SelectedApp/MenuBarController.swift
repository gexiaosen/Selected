import AppKit
import Observation
import SelectedCore

// MARK: - 菜单栏状态项（AppKit NSStatusItem）
//
// 为什么不用 SwiftUI `MenuBarExtra`：它的 label 宿主只按 `Text` 自身固有宽度定状态项宽度，
// 外层的 `.frame(width:)` 不会传给 NSStatusItem —— 轮播换到短名称时整项会变窄、挤动旁边图标。
// 改成显式 `statusItem.length = 最长文本宽度 + 边距`，宽度由 AppKit 精确钉死；
// 右键 / 左键菜单固定为：打开主面板 / 状态栏显示行情 / 设置 / 退出。
//
// 更新机制：Observation 追踪 `MenuBarPrefs` / `MenuBarRotation.index` / `Store.liveQuotes`，
// 任一变化就刷新标题（只读已有行情，不额外发请求）。

@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    static let shared = MenuBarController()

    private var statusItem: NSStatusItem?
    private var toggleItem: NSMenuItem?
    private var titleFont: NSFont {
        NSFont.monospacedDigitSystemFont(ofSize: NSFont.menuBarFont(ofSize: 0).pointSize,
                                         weight: .regular)
    }
    /// 固定宽度附加的左右留白（pt）
    private let horizontalPadding: CGFloat = 14

    private override init() { super.init() }

    /// 安装状态项（App 启动调用一次，幂等）。
    func install() {
        guard statusItem == nil else { return }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self

        let openItem = NSMenuItem(title: "打开主面板", action: #selector(openMainPanel), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        let showItem = NSMenuItem(title: "状态栏显示行情", action: #selector(toggleQuoteDisplay), keyEquivalent: "")
        showItem.target = self
        menu.addItem(showItem)
        toggleItem = showItem

        let settingsItem = NSMenuItem(title: "设置", action: #selector(openSettingsWindow), keyEquivalent: "")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出", action: #selector(quitApp), keyEquivalent: "")
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        if let button = item.button {
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleProportionallyDown
        }
        statusItem = item
        refresh()
        observeChanges()
    }

    // MARK: - 刷新状态项（固定宽度）

    private func refresh() {
        guard let item = statusItem, let button = item.button else { return }
        let prefs = MenuBarPrefs.shared
        let rotation = MenuBarRotation.shared
        toggleItem?.state = prefs.enabled ? .on : .off

        if prefs.enabled, let current = rotation.currentItem {
            // 宽度 = 当前来源（或固定标的）里最长一条文本的宽度 + 留白，测量字体与实际标题字体一致。
            let text = rotation.text(for: current, fields: prefs.fields)
            let maxWidth = rotation.stableLabelWidth
            item.length = max(24, maxWidth + horizontalPadding)
            button.image = nil
            button.imagePosition = .noImage
            button.font = titleFont
            button.title = text
        } else {
            item.length = NSStatusItem.squareLength
            button.title = ""
            button.imagePosition = .imageOnly
            let image = NSImage(systemSymbolName: "chart.line.uptrend.xyaxis",
                                accessibilityDescription: "Selected")
            image?.isTemplate = true
            button.image = image
        }
    }

    /// Observation 监听：偏好 / 轮播索引 / 自选与指数行情变化都会触发一次刷新。
    private func observeChanges() {
        withObservationTracking {
            let prefs = MenuBarPrefs.shared
            _ = prefs.enabled
            _ = prefs.fields
            _ = prefs.source
            _ = prefs.pinnedID
            let rotation = MenuBarRotation.shared
            _ = rotation.index
            _ = rotation.currentItem
            _ = rotation.stableLabelWidth
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.refresh()
                self.observeChanges()
            }
        }
    }

    // MARK: - NSMenuDelegate

    func menuNeedsUpdate(_ menu: NSMenu) {
        toggleItem?.state = MenuBarPrefs.shared.enabled ? .on : .off
    }

    // MARK: - Actions

    @objc private func openMainPanel() {
        if let reopen = AppDelegate.reopenMainWindow {
            reopen()
        } else if !focusExistingMainWindow() {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    @objc private func toggleQuoteDisplay() {
        MenuBarPrefs.shared.enabled.toggle()
    }

    @objc private func openSettingsWindow() {
        if let open = AppDelegate.openSettingsWindow {
            open()
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        if !NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil) {
            _ = NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: nil)
        }
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}