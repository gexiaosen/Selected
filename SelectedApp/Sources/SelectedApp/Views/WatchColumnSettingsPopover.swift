import SwiftUI
import SelectedCore

// MARK: - 表头列设置浮层（勾选 + 拖拽重排）
//
// 替代原先的 SwiftUI `Menu`：
//   · 已勾选状态用实心勾选圆标出（深色 / 浅色都清晰），不再靠"菜单里有没有对勾"猜；
//   · 已显示列支持拖拽重排（`List.onMove`），也给了上 / 下按钮兜底键盘用户；
//   · 顺序与勾选状态都通过回调写回 `@AppStorage("watchlistColumns")` /
//     `("holdingColumns")`，冷启动按持久化串解析保留用户顺序。
//
// 自选与持仓共用本组件：列枚举不同，故按 `Col` 泛型化，标题 / 文案 / 勾选判定由调用方注入。

/// 列设置浮层。
/// - Parameters:
///   - selected: 当前已显示列（**用户顺序**）
///   - all: 全部可选项（用于展示未勾选列）
///   - label: 列标题
///   - isSelected: 某列是否已显示
///   - onToggle: 勾选 / 取消勾选
///   - onReorder: 重排后回传新顺序（调用方落持久化串）
struct ColumnSettingsPopover<Col: Hashable & Identifiable>: View {
    let title: String
    let selected: [Col]
    let all: [Col]
    let label: (Col) -> String
    let isSelected: (Col) -> Bool
    let onToggle: (Col) -> Void
    let onReorder: ([Col]) -> Void

    private var available: [Col] { all.filter { !isSelected($0) } }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            List {
                if !selected.isEmpty {
                    Section {
                        ForEach(selected) { col in
                            row(col, selected: true)
                        }
                        .onMove { source, destination in
                            var next = selected
                            next.move(fromOffsets: source, toOffset: destination)
                            onReorder(next)
                        }
                    } header: {
                        sectionHeader("已显示 · 拖拽调整顺序")
                    }
                }
                if !available.isEmpty {
                    Section {
                        ForEach(available) { col in
                            row(col, selected: false)
                        }
                    } header: {
                        sectionHeader("可选字段")
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .frame(width: 232, height: min(CGFloat((selected + available).count * 34 + 44), 320))
        }
        .padding(10)
        .background(Tok.float)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(title).font(AppFont.detail.weight(.semibold))
            Spacer(minLength: 8)
            Text("\(selected.count)/\(all.count)")
                .font(AppFont.detailSmall)
                .foregroundStyle(Tok.labelSecondary)
        }
        .padding(.horizontal, 6).padding(.bottom, 8)
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(AppFont.detailSmall)
            .foregroundStyle(Tok.labelSecondary)
            .padding(.horizontal, 6)
            .textCase(nil)
    }

    private func row(_ col: Col, selected: Bool) -> some View {
        HStack(spacing: 8) {
            // 勾选/取消只挂在左侧标签区，避免点右侧上下移按钮时误触发 toggle
            HStack(spacing: 8) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.callout)
                    .foregroundStyle(selected ? Sem.brand : Tok.dim)
                Text(label(col))
                    .font(AppFont.bodySmall)
                    .lineLimit(1)
                Spacer(minLength: 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { onToggle(col) }
            if selected {
                // 上 / 下移按钮（键盘 / 触控板兜底；拖拽手柄仅作视觉提示）
                HStack(spacing: 2) {
                    Button { move(col, by: -1) } label: {
                        Image(systemName: "chevron.up")
                            .font(AppFont.micro.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Tok.labelSecondary)
                    .disabled(isFirst(col))
                    .help("上移")
                    Button { move(col, by: 1) } label: {
                        Image(systemName: "chevron.down")
                            .font(AppFont.micro.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Tok.labelSecondary)
                    .disabled(isLast(col))
                    .help("下移")
                }
                Image(systemName: "line.3.horizontal")
                    .font(AppFont.detail)
                    .foregroundStyle(Tok.dim)
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 4)
        .clickableRow()
    }

    private func index(of col: Col) -> Int? { selected.firstIndex(of: col) }
    private func isFirst(_ col: Col) -> Bool { index(of: col) == 0 }
    private func isLast(_ col: Col) -> Bool { index(of: col) == selected.count - 1 }

    private func move(_ col: Col, by delta: Int) {
        guard let i = index(of: col) else { return }
        let j = i + delta
        guard j >= 0, j < selected.count else { return }
        var next = selected
        next.swapAt(i, j)
        onReorder(next)
    }
}
