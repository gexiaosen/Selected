import SwiftUI
import AppKit

/// 带「触底停顿」的内嵌滚动容器（2026-12-16 老板要求）：
/// 鼠标在框里滚到底后，外层整页**不会立刻**被带着滚 —— 这一次手势（含触控板惯性）
/// 到边界就停住，框内先不动；**下一次**再滚才把滚轮交给外层。
struct HoldScrollView<Content: View>: NSViewRepresentable {
    var axes: Axis.Set = .vertical
    /// 离散滚轮（鼠标一格一格）触底后还要再滚多少（pt）才放行给外层
    var holdDistance: CGFloat = 44
    /// 离散滚轮停顿多久（秒）算「想继续往下看」，下一格直接放行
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

    /// 当前手势已经碰到边界 ⇒ 本次手势剩余事件（含触控板惯性）全部吃掉
    private var swallowing = false
    /// 触边已经被顶住过一次、已放行给外层 ⇒ 后续手势继续放行给外层，
    /// 直到用户往回滚、内层重新能滚动（`!boundary`）才复位
    private var released = false
    /// 当前新手势已经放行给外层（本次手势内一直放行）
    private var passing = false
    /// 离散滚轮（没有 phase 的鼠标滚轮）累计量
    private var discreteAccum: CGFloat = 0
    private var lastDiscreteAt: TimeInterval = 0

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

        // 这一下内层自己就能滚：清空状态，正常滚
        if !boundary {
            if !passing { swallowing = false }
            released = false
            discreteAccum = 0
            super.scrollWheel(with: event)
            return
        }

        // 连续手势（触控板 / 妙控鼠标）：按 phase 分「本次手势」与「下一次手势」
        let continuous = event.hasPreciseScrollingDeltas
            || !event.phase.isEmpty || !event.momentumPhase.isEmpty
        if continuous {
            let isNewGesture = event.phase.contains(.began)
            if isNewGesture {
                if released {
                    // 上一次已经顶住过并放行 ⇒ 后续手势继续交给外层
                    passing = true
                    swallowing = false
                } else {
                    // 第一次在边界起手：吃掉本次手势
                    passing = false
                    swallowing = true
                    released = true
                }
                return
            }
            if passing {
                if event.momentumPhase.contains(.ended) || event.momentumPhase.contains(.cancelled) {
                    passing = false
                }
                forwardToOuter(event)
                return
            }
            if swallowing {
                // 本次手势 + 惯性全部吃掉，等下一次 .began 再决定放行
                return
            }
            // 手势中途撞到边界：从这一下开始吃，下一次手势可放行
            swallowing = true
            released = true
            return
        }

        // 离散鼠标滚轮：一格一格，先顶住，累计超过 holdDistance 或停顿后下一格才放行
        if released {
            forwardToOuter(event)
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        let gap = now - lastDiscreteAt
        lastDiscreteAt = now
        if gap > settleTime { discreteAccum = 0 }
        discreteAccum += abs(dy) + abs(dx)
        if discreteAccum >= holdDistance {
            discreteAccum = 0
            released = true
            forwardToOuter(event)
        }
    }

    /// 把滚轮事件显式交给外层（整页）的 NSScrollView。
    /// 只调 `super` 时系统可能在边界做橡皮筋、不往外传 —— 所以沿父链找外层滚动容器。
    private func forwardToOuter(_ event: NSEvent) {
        var v: NSView? = superview
        while let s = v {
            if let scroll = s as? NSScrollView, scroll !== self {
                scroll.scrollWheel(with: event)
                return
            }
            v = s.superview
        }
        super.scrollWheel(with: event)
    }
}