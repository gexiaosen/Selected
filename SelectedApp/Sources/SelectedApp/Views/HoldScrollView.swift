import SwiftUI
import AppKit

/// 带「触底停顿」的内嵌滚动容器（2026-12-16 老板要求）：
/// 鼠标在框里滚到底后，外层整页**不会立刻**被带着滚 —— 先吃掉这一下，
/// 继续滚超过 `holdDistance`（或停顿一下再滚）才把滚轮交还给外层。
struct HoldScrollView<Content: View>: NSViewRepresentable {
    var axes: Axis.Set = .vertical
    /// 触底后还要再滚多少（pt）才放行给外层
    var holdDistance: CGFloat = 44
    /// 触底后停顿多久（秒）算「想继续往下看」，下一次滚动直接放行
    var settleTime: TimeInterval = 0.26
    @ViewBuilder var content: () -> Content

    final class Coordinator {
        var host: NSHostingView<Content>?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> HoldWheelScrollView {
        let scroll = HoldWheelScrollView()
        scroll.holdDistance = holdDistance
        scroll.settleTime = settleTime
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.hasVerticalScroller = axes.contains(.vertical)
        scroll.hasHorizontalScroller = axes.contains(.horizontal)
        scroll.axesExposed = axes

        let host = NSHostingView(rootView: content())
        host.sizingOptions = [.intrinsicContentSize]
        host.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = host
        let clip = scroll.contentView
        var constraints: [NSLayoutConstraint] = [
            host.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            host.topAnchor.constraint(equalTo: clip.topAnchor),
        ]
        // 只纵滚：内容宽度跟随可视区；只横滚：内容高度跟随可视区
        if axes.contains(.vertical) && !axes.contains(.horizontal) {
            constraints.append(host.widthAnchor.constraint(equalTo: clip.widthAnchor))
        }
        if axes.contains(.horizontal) && !axes.contains(.vertical) {
            constraints.append(host.heightAnchor.constraint(equalTo: clip.heightAnchor))
        }
        NSLayoutConstraint.activate(constraints)
        context.coordinator.host = host
        return scroll
    }

    func updateNSView(_ nsView: HoldWheelScrollView, context: Context) {
        context.coordinator.host?.rootView = content()
        nsView.holdDistance = holdDistance
        nsView.settleTime = settleTime
    }
}

/// 覆写 `scrollWheel` 的 NSScrollView：内容滚到边界时先「顶住」，再放行给外层。
final class HoldWheelScrollView: NSScrollView {
    var holdDistance: CGFloat = 44
    var settleTime: TimeInterval = 0.26
    /// 当前容器允许滚动的方向（由 representable 设）
    var axesExposed: Axis.Set = .vertical

    /// 已经顶在边界上（本次到达边界后开始吃滚轮事件）
    private var holdArmed = false
    /// 这次到达边界后已经放行给外层
    private var released = false
    private var accum: CGFloat = 0
    private var lastEventAt: TimeInterval = 0

    override func scrollWheel(with event: NSEvent) {
        guard let doc = documentView else {
            super.scrollWheel(with: event)
            return
        }
        let visible = contentView.bounds
        let docSize = doc.frame.size
        let flipped = doc.isFlipped
        let maxX = max(0, docSize.width - visible.width)
        let maxY = max(0, docSize.height - visible.height)
        let ox = visible.origin.x
        let oy = visible.origin.y

        // 翻转文档（NSHostingView）：原点 y=0 在顶，往下滚 origin.y 增大
        let atTop = flipped ? oy <= 0.5 : oy >= maxY - 0.5
        let atBottom = flipped ? oy >= maxY - 0.5 : oy <= 0.5
        let atLeft = ox <= 0.5
        let atRight = ox >= maxX - 0.5

        let dx = event.scrollingDeltaX
        let dy = event.scrollingDeltaY
        // AppKit 口径：delta > 0 = 内容往下/往右（看更早的内容）
        var boundary = false
        if axesExposed.contains(.vertical) {
            if (dy > 0.01 && atTop) || (dy < -0.01 && atBottom) { boundary = true }
        }
        if axesExposed.contains(.horizontal) {
            if (dx > 0.01 && atLeft) || (dx < -0.01 && atRight) { boundary = true }
        }

        // 这一下内层自己就能滚：清空停顿状态，正常滚
        if !boundary {
            holdArmed = false
            released = false
            accum = 0
            super.scrollWheel(with: event)
            return
        }

        let now = ProcessInfo.processInfo.systemUptime
        let gap = now - lastEventAt
        lastEventAt = now

        if holdArmed {
            if released {
                // 已经放行：交给外层
                super.scrollWheel(with: event)
                return
            }
            // 顶住时停顿了一下 = 想看外面了，放行
            if gap > settleTime {
                released = true
                super.scrollWheel(with: event)
                return
            }
            // 继续滚够距离才放行
            accum += abs(dy) + abs(dx)
            if accum >= holdDistance {
                released = true
                accum = 0
                super.scrollWheel(with: event)
            }
            return
        }

        // 刚到边界：先吃掉这一下（内层不动、外层也不动），后面的滚动再按上面的规则放行
        holdArmed = true
        released = false
        accum = 0
    }
}
