import SwiftUI

/// 侧栏 14 项定制图标（版本 A：极简线性，1.5 单位圆头描边）。
///
/// 每个图形按中文含义设计，统一取 24×24 网格；`SidebarGlyphShape` 把全部子路径拼成
/// 一条路径，由 `progress` 驱动描线生长（切换页面时选中项从 0 画到 1）。
nonisolated enum SidebarGlyph: String, CaseIterable {
    case dashboard, watch
    case indices, breadth, hot, limit, longhu, fund, industry, tzero
    case rotation, etf, indicators, board
}

nonisolated struct SidebarGlyphShape: Shape {
    let glyph: SidebarGlyph
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let full = Self.fullPath(glyph, in: rect)
        let clamped = min(max(progress, 0), 1)
        if clamped >= 1 { return full }
        if clamped <= 0 { return Path() }
        return full.trimmedPath(from: 0, to: clamped)
    }

    private static func fullPath(_ glyph: SidebarGlyph, in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let s = side / 24
        let ox = rect.midX - 12 * s
        let oy = rect.midY - 12 * s

        func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: ox + x * s, y: oy + y * s)
        }
        func addLine(_ path: inout Path, _ points: [(CGFloat, CGFloat)], closed: Bool = false) {
            guard let first = points.first else { return }
            path.move(to: P(first.0, first.1))
            for point in points.dropFirst() {
                path.addLine(to: P(point.0, point.1))
            }
            if closed { path.closeSubpath() }
        }
        func addCircle(_ path: inout Path, _ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat) {
            path.addEllipse(in: CGRect(x: ox + (cx - r) * s,
                                       y: oy + (cy - r) * s,
                                       width: r * 2 * s,
                                       height: r * 2 * s))
        }
        func addRoundRect(_ path: inout Path, _ x: CGFloat, _ y: CGFloat,
                          _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) {
            path.addRoundedRect(in: CGRect(x: ox + x * s, y: oy + y * s,
                                           width: w * s, height: h * s),
                                cornerSize: CGSize(width: r * s, height: r * s))
        }

        var path = Path()
        switch glyph {
        case .dashboard:
            // 看板：四块大小不一的卡片拼成的总览面板
            addRoundRect(&path, 3.2, 3.6, 7.6, 7.0, 1.6)
            addRoundRect(&path, 13.2, 3.6, 7.6, 4.4, 1.4)
            addRoundRect(&path, 3.2, 12.8, 7.6, 7.6, 1.7)
            addRoundRect(&path, 13.2, 10.2, 7.6, 10.2, 1.7)

        case .watch:
            // 自选：收藏用的五角星
            addLine(&path, [(12, 3.2), (14.8, 8.5), (20.7, 9.4), (16.4, 13.6),
                            (17.4, 19.5), (12, 16.7), (6.6, 19.5), (7.6, 13.6),
                            (3.3, 9.4), (9.2, 8.5)], closed: true)

        case .indices:
            // 指数行情：坐标轴 + 上升折线与箭头
            addLine(&path, [(3.6, 4.6), (3.6, 19.4), (20.4, 19.4)])
            addLine(&path, [(6.6, 15.4), (10.4, 11.2), (13.5, 13.8), (18.7, 8.2)])
            addLine(&path, [(15.5, 8.2), (18.7, 8.2), (18.7, 11.4)])
            addCircle(&path, 6.6, 15.4, 0.9)

        case .breadth:
            // 涨跌分布：以中线为界、上下两侧的涨跌柱分布
            addLine(&path, [(2.8, 12.0), (21.2, 12.0)])
            addRoundRect(&path, 3.4, 5.8, 3.6, 6.2, 1.4)
            addRoundRect(&path, 8.1, 3.0, 3.6, 9.0, 1.4)
            addRoundRect(&path, 12.8, 12.0, 3.6, 5.4, 1.4)
            addRoundRect(&path, 17.5, 12.0, 3.6, 3.6, 1.4)

        case .hot:
            // 股票热榜：外焰 + 内焰
            path.move(to: P(12, 3.2))
            path.addCurve(to: P(8.4, 13.4), control1: P(12, 6.8), control2: P(8.4, 8.9))
            path.addCurve(to: P(12, 20.6), control1: P(8.4, 16.8), control2: P(10.7, 19.3))
            path.addCurve(to: P(15.6, 13.4), control1: P(13.3, 19.3), control2: P(15.6, 16.8))
            path.addCurve(to: P(14.0, 9.4), control1: P(15.6, 11.5), control2: P(14.8, 10.2))
            path.addCurve(to: P(12.8, 12.0), control1: P(14.2, 11.0), control2: P(13.4, 12.0))
            path.addCurve(to: P(12, 3.2), control1: P(13.2, 9.2), control2: P(13.2, 5.8))
            path.closeSubpath()
            path.move(to: P(12, 14.7))
            path.addCurve(to: P(12, 18.0), control1: P(11.1, 15.8), control2: P(11.1, 17.1))
            path.addCurve(to: P(12, 14.7), control1: P(12.9, 17.1), control2: P(12.9, 15.8))
            path.closeSubpath()

        case .limit:
            // 涨跌停榜：上封顶线的涨箭头 + 下封底线的跌箭头
            addLine(&path, [(3.6, 3.8), (10.0, 3.8)])
            addLine(&path, [(6.8, 19.4), (6.8, 7.0)])
            addLine(&path, [(4.2, 9.6), (6.8, 7.0), (9.4, 9.6)])
            addLine(&path, [(14.0, 20.2), (20.4, 20.2)])
            addLine(&path, [(17.2, 4.6), (17.2, 17.0)])
            addLine(&path, [(14.6, 14.4), (17.2, 17.0), (19.8, 14.4)])

        case .longhu:
            // 龙虎榜：榜单文书 + 右下角席位印章
            addRoundRect(&path, 4.6, 3.4, 14.8, 17.2, 2.2)
            addLine(&path, [(8.2, 7.9), (15.8, 7.9)])
            addLine(&path, [(8.2, 11.4), (15.8, 11.4)])
            addLine(&path, [(8.2, 14.9), (12.0, 14.9)])
            addCircle(&path, 16.0, 16.2, 1.2)

        case .fund:
            // 资金流向：人民币钱币（¥）+ 向右流出的箭头
            addCircle(&path, 9.2, 12.0, 6.2)
            addLine(&path, [(6.7, 8.8), (9.2, 11.6), (11.7, 8.8)])
            addLine(&path, [(9.2, 11.6), (9.2, 15.6)])
            addLine(&path, [(7.1, 12.5), (11.3, 12.5)])
            addLine(&path, [(7.1, 14.1), (11.3, 14.1)])
            addLine(&path, [(16.8, 12.0), (21.4, 12.0)])
            addLine(&path, [(19.2, 9.8), (21.4, 12.0), (19.2, 14.2)])

        case .industry:
            // 行业概念：三个节点相互连接成的概念关系网
            addLine(&path, [(8.1, 8.5), (10.4, 15.1)])
            addLine(&path, [(15.9, 8.5), (13.6, 15.1)])
            addLine(&path, [(8.4, 7.4), (15.6, 7.4)])
            addCircle(&path, 6.2, 7.4, 2.1)
            addCircle(&path, 17.8, 7.4, 2.1)
            addCircle(&path, 12.0, 17.2, 2.1)

        case .tzero:
            // T+0 ETF：循环回转箭头 + 中心 T
            path.move(to: P(5.2, 9.8))
            path.addCurve(to: P(18.4, 7.4), control1: P(6.4, 5.2), control2: P(13.6, 4.1))
            addLine(&path, [(18.4, 3.9), (18.4, 7.4), (14.9, 7.4)])
            path.move(to: P(18.8, 14.2))
            path.addCurve(to: P(5.6, 16.6), control1: P(17.6, 18.9), control2: P(10.4, 20.0))
            addLine(&path, [(5.6, 20.1), (5.6, 16.6), (9.1, 16.6)])
            addLine(&path, [(9.4, 10.4), (14.6, 10.4)])
            addLine(&path, [(12.0, 10.4), (12.0, 15.4)])

        case .rotation:
            // ETF 轮动：一上一下两支反向交换箭头
            addLine(&path, [(3.4, 7.2), (17.0, 7.2)])
            addLine(&path, [(13.6, 3.8), (17.0, 7.2), (13.6, 10.6)])
            addLine(&path, [(20.6, 16.8), (7.0, 16.8)])
            addLine(&path, [(10.4, 13.4), (7.0, 16.8), (10.4, 20.2)])

        case .etf:
            // ETF 异动：突然放大的心跳脉冲线
            addLine(&path, [(2.4, 12.5), (6.8, 12.5), (9.5, 4.8),
                            (13.4, 19.6), (16.1, 10.8), (21.6, 10.8)])

        case .indicators:
            // 指标筛选：漏斗
            addLine(&path, [(3.6, 4.6), (20.4, 4.6), (14.2, 12.2),
                            (14.2, 18.8), (9.8, 20.6), (9.8, 12.2)], closed: true)

        case .board:
            // 板块热度：代表板块的六边形内嵌热度火苗
            addLine(&path, [(12.0, 3.2), (19.2, 7.4), (19.2, 16.6),
                            (12.0, 20.8), (4.8, 16.6), (4.8, 7.4)], closed: true)
            path.move(to: P(12.0, 8.0))
            path.addCurve(to: P(9.6, 13.3), control1: P(12.0, 10.0), control2: P(9.6, 11.0))
            path.addCurve(to: P(12.0, 17.0), control1: P(9.6, 15.1), control2: P(10.8, 16.3))
            path.addCurve(to: P(14.4, 13.3), control1: P(13.2, 16.3), control2: P(14.4, 15.1))
            path.addCurve(to: P(13.6, 11.3), control1: P(14.4, 12.3), control2: P(14.0, 11.7))
            path.addCurve(to: P(12.9, 12.7), control1: P(13.7, 12.2), control2: P(13.3, 12.7))
            path.addCurve(to: P(12.0, 8.0), control1: P(13.1, 11.4), control2: P(13.1, 9.7))
            path.closeSubpath()
        }

        return path
    }
}

/// 侧栏图标视图：未选中静态展示；切换为选中时描线生长一次（减弱动态时直接到位）。
struct SidebarGlyphView: View {
    let glyph: SidebarGlyph
    let isSelected: Bool
    var size: CGFloat = 17

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress: CGFloat

    init(glyph: SidebarGlyph, isSelected: Bool, size: CGFloat = 17) {
        self.glyph = glyph
        self.isSelected = isSelected
        self.size = size
        _progress = State(initialValue: isSelected ? 0 : 1)
    }

    var body: some View {
        SidebarGlyphShape(glyph: glyph, progress: progress)
            .stroke(isSelected ? Sem.brand : Tok.label,
                    style: StrokeStyle(lineWidth: size / 24 * 1.5,
                                       lineCap: .round,
                                       lineJoin: .round))
            .frame(width: size, height: size)
            .motionAware(Mot.glyph, value: progress)
            .onAppear {
                if reduceMotion {
                    progress = 1
                } else {
                    DispatchQueue.main.async { progress = 1 }
                }
            }
    }
}