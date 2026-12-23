import SwiftUI
import SelectedCore

// MARK: - 设置 › 显示 › 菜单栏行情
//
// 原「极简常驻悬浮条」已删除：展示能力整体迁到 macOS 菜单栏。
// 这里配置「显示什么 / 轮播谁 / 多久换一只 / 是否固定」，菜单栏标签实时预览。

extension SettingsView {

    var menuBarSettingsCard: some View {
        let prefs = MenuBarPrefs.shared
        let rotation = MenuBarRotation.shared
        return Card("菜单栏行情") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Text("显示菜单栏行情")
                        .font(.callout.weight(.medium))
                    Spacer(minLength: 8)
                    Toggle("", isOn: Binding(
                        get: { prefs.enabled },
                        set: { prefs.enabled = $0 }))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }

                Divider()

                settingRow("轮播来源") {
                    Picker("", selection: Binding(
                        get: { prefs.source },
                        set: { prefs.source = $0 })) {
                        ForEach(MenuBarSource.allCases) { source in
                            Text(source.title).tag(source)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 300)
                }

                settingRow("轮播间隔") {
                    Picker("", selection: Binding(
                        get: { prefs.interval },
                        set: { prefs.interval = $0 })) {
                        ForEach(MenuBarPrefs.intervalOptions, id: \.self) { sec in
                            Text("\(Int(sec)) 秒").tag(sec)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 320)
                    .disabled(prefs.isPinned || !prefs.enabled)
                }

                settingRow("固定显示") {
                    Picker("", selection: Binding(
                        get: { rotation.pinnedItem != nil ? prefs.pinnedID : "" },
                        set: { prefs.pinnedID = $0 })) {
                        Text("不固定（轮播）").tag("")
                        Section("自选 / 持仓") {
                            ForEach(rotation.watchOptions) { item in
                                Text("\(item.name)  \(item.code)").tag(item.id)
                            }
                        }
                        Section("看板指数") {
                            ForEach(rotation.indexOptions) { item in
                                Text("\(item.name)  \(item.code)").tag(item.id)
                            }
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 230)
                    .disabled(!prefs.enabled)
                }

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    Text("显示内容")
                        .font(.callout.weight(.medium))
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3),
                              spacing: 8) {
                        ForEach(MenuBarField.allCases) { field in
                            menuFieldTile(prefs, field: field)
                        }
                    }
                }

                // 实时预览：直接反映当前菜单栏将显示的文字（固定显示时停在同一只）
                HStack(spacing: 8) {
                    Text("预览")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(previewText(prefs: prefs, rotation: rotation))
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(Tok.label)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Tok.sunken))
            }
        }
    }

    private func settingRow<Content: View>(_ title: String,
                                           @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.callout.weight(.medium))
            Spacer(minLength: 8)
            content()
        }
    }

    private func menuFieldTile(_ prefs: MenuBarPrefs, field: MenuBarField) -> some View {
        let selected = prefs.fields.contains(field)
        return Button {
            if !prefs.toggle(field) {
                ToastCenter.shared.show("至少保留一个显示字段", style: .warning)
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.callout)
                    .foregroundStyle(selected ? Sem.brand : Tok.labelSecondary)
                Text(field.title)
                    .font(.callout)
                    .foregroundStyle(Tok.label)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Tok.row))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(selected ? Sem.brand : Tok.stroke, lineWidth: selected ? 1 : 0.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(selected ? "点击隐藏「\(field.title)」" : "点击在菜单栏显示「\(field.title)」")
    }

    private func previewText(prefs: MenuBarPrefs, rotation: MenuBarRotation) -> String {
        guard prefs.enabled else { return "已关闭（仅显示应用图标）" }
        guard let item = rotation.currentItem else { return "暂无可展示的标的" }
        return rotation.text(for: item, fields: prefs.fields)
    }
}