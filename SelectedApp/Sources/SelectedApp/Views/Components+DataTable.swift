import SwiftUI
import SelectedCore

// MARK: - 表格统一口径
//
// 只抽「静态列 + 行」的简单表：ETF 推荐等（深度排除名单 2026-11-04 起不再展示）。
// 选股结果（可展开 / 键盘可达）、自选（可编辑列 / 逐行判定）这类交互表保留各自的行实现，
// 但表头字号、表头颜色、分隔线统一走本文件的 `TableMetrics` / `TableRule`，不再各写一套。

enum TableMetrics {
    /// 表头：11pt Medium + 次级色（取代各页的 10pt tertiary）
    static let headerFont = AppFont.detail.weight(.medium)
    static let headerColor = Color.secondary
    /// 普通/数字单元格：12pt
    static let rowFont = AppFont.bodySmall
    static let rowNumericFont = AppFont.numeric(AppFont.bodySmall)
    static let headerHeight: CGFloat = 26
    /// 行高：30 → 34（白卡上给数字一点呼吸；再高就不适合盘中扫表）
    static let rowHeight: CGFloat = 34
}

struct TableRule: View {
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Rectangle()
            .fill(Tok.hairline)
            // Retina 与非 Retina 都只占一个物理像素，不把 1pt 误当 1px。
            .frame(height: 1 / displayScale)
    }
}

// MARK: - 列宽：全 App 唯一算法
//
// 2026-10-27（B1 收口）把原先三份实现合成一份。三份各自的历史：
//   · 选股结果 `ResultsView.pickTableLayout` —— 按内容实测 ×1.35+4，富余先填等间隙（老板
//     2026-10-26 定的口径，也是本函数的口径）；
//   · 本文件 `SharedDataTable.columnWidths` —— 声明宽 + 按权重摊富余（弹性列拿 2 倍权重），
//     结果是"一列特别空、其余刚好"；
//   · 指标筛选 / 自选持仓 —— 写死码表，窗口变宽时富余全进最后一列。
//
// 口径（两个方向都不许走偏）：
//   ① 不许"每列 `maxWidth:.infinity` 均分剩余" —— 4 个字符的「量比」与 7 个字符的「成交额」
//      一样宽，列内两侧全是空白，末列还会跟右边那格贴上；
//   ② 也不许把富余一股脑塞进列内 —— 空白只是换了个地方继续存在。
//      **富余优先待在列与列之间，且每段必须一样宽**；间隙封顶（32pt）后才按比例回摊给列。
enum ColumnLayout {
    /// 间隙下限（= 原 `ResultsTableMetrics.columnSpacing`）
    static let minGap: CGFloat = 6
    /// 间隙上限：再宽就把一张表拉成"字之间隔着一段马路"
    static let maxGap: CGFloat = 40
    /// 列宽最大扩张系数 / 上限：避免宽页面把「名称」这类短内容列拉出大片空白
    static let maxColumnGrowthFactor: CGFloat = 0.30
    static let maxColumnGrowth: CGFloat = 56
    /// 列宽封顶后，若仍有富余，间隙最多再放宽到这里（剩余留白在表尾）
    static let maxSpreadGap: CGFloat = 72
    /// 内容宽 → 列宽的系数与左右呼吸（数字两侧留一点，但不至于列内出空洞）
    static let factor: CGFloat = 1.35
    static let pad: CGFloat = 4
    /// 弹性列的**起算宽**：`SharedDataTable` 的单元格是 View，量不到文字宽度，
    /// 只能按声明起算（真正定宽由 `distribute` 的间隙/回摊决定）。
    static let flexBase: CGFloat = 144

    /// 表头 / 单元格的实测字体（与 `TableMetrics` 同一档字号，别另起一套）
    static let headerNS = NSFont.systemFont(ofSize: 11, weight: .medium)
    static let rowNS = NSFont.systemFont(ofSize: 12)
    static let rowBoldNS = NSFont.boldSystemFont(ofSize: 12)
    /// 微字档（`AppFont.detailSmall` 的 NSFont 孪生）：图表线尾标注之类要**量宽度**时用，
    /// 字号必须和视图里真正用的那支一致，否则量窄了截字、量宽了留白。
    static let microNS = NSFont.systemFont(ofSize: 10)

    static func measure(_ s: String, _ font: NSFont) -> CGFloat {
        (s as NSString).size(withAttributes: [.font: font]).width
    }

    /// 一列的**内容基准宽** = max(表头, 所有单元格) × 1.35 + 4，再夹在 [minWidth, maxWidth] 里。
    /// ⚠ 参数名刻意不叫 `min`/`max` —— 那会把 `Swift.min/max` 遮蔽成 CGFloat，函数体里
    ///   的夹取写法当场编译不过（2026-10-27 实测）。
    /// - Parameter bold: 该列单元格是粗体（名称列），实测必须用同一支字体，否则量窄了会截字
    static func baseWidth(title: String, cells: [String], minWidth: CGFloat = 24,
                          maxWidth: CGFloat? = nil, bold: Bool = false) -> CGFloat {
        let cellFont = bold ? rowBoldNS : rowNS
        let widest = cells.map { measure($0, cellFont) }.max() ?? 0
        let measured = Swift.max(widest, measure(title, headerNS)) * factor + pad
        let floored = Swift.max(minWidth, measured)
        return maxWidth.map { Swift.min($0, floored) } ?? floored
    }

    /// 把视口富余分给「间隙 → 列宽」：先等量拉间隙到 `maxGap`，剩下的按比例摊给各列。
    /// - Returns: 每列最终宽度 + 统一间隙。放不下时压间隙（最低 2pt），**不静默错位** ——
    ///   右侧被卡片裁掉是看得见的。
    /// - Parameter gapCount: 间隙**段数**。默认 `列数 − 1`；调用方若还有不参与摊分的
    ///   写死列（分数 / 三轮分 / 行尾箭头），要把那些列之间的缝一并算进来 ——
    ///   段数错了就等于凭空少摊或多摊几段间隙（选股结果是 `指标列数 + 3`）。
    static func distribute(bases: [CGFloat], available: CGFloat,
                           gapCount: CGFloat? = nil) -> (widths: [CGFloat], gap: CGFloat) {
        let gaps = gapCount ?? CGFloat(Swift.max(bases.count - 1, 1))
        let baseSum = Swift.max(bases.reduce(0, +), 1)
        var slack = available - baseSum - minGap * gaps
        if slack < 0 {
            return (bases, Swift.max(2, minGap + slack / gaps))
        }
        // ① 富余先变成相等的间隙
        let gapRoom = Swift.min(slack, (maxGap - minGap) * gaps)
        var gap = minGap + gapRoom / gaps
        slack -= gapRoom
        guard slack > 0 else { return (bases, gap) }
        // ② 间隙封顶后按内容比例回摊，但每列最多长成 base 的 1.3 倍 / +56pt：
        //    防止宽窗口把「名称」这类短列拉成一大片空白（老板 2026-12-23 反馈）。
        let caps = bases.map { Swift.min($0 * maxColumnGrowthFactor, maxColumnGrowth) }
        var extra = [CGFloat](repeating: 0, count: bases.count)
        var remaining = slack
        for _ in 0..<4 {
            let eligible = bases.indices.filter { extra[$0] < caps[$0] - 0.5 && bases[$0] > 0 }
            guard !eligible.isEmpty else { break }
            let weight = eligible.reduce(CGFloat(0)) { $0 + bases[$1] }
            guard weight > 0 else { break }
            var used: CGFloat = 0
            for i in eligible {
                let add = Swift.min(caps[i] - extra[i], remaining * bases[i] / weight)
                extra[i] += add
                used += add
            }
            remaining -= used
            if used < 0.5 { break }
        }
        // ③ 列宽封顶后还有余量：间隙再放宽（上限 maxSpreadGap），其余留在表尾
        if remaining > 0.5 {
            let extraGap = Swift.min(remaining / gaps, Swift.max(0, maxSpreadGap - gap))
            gap += extraGap
        }
        return (zip(bases, extra).map(+), gap)
    }
}

struct DataTableColumn: Identifiable {
    let id: String
    let title: String
    /// nil = 弹性列（吃掉剩余宽度）
    var width: CGFloat?
    var alignment: Alignment
    var isNumeric: Bool

    init(_ id: String, _ title: String, width: CGFloat? = nil,
         alignment: Alignment = .leading, isNumeric: Bool = false) {
        self.id = id
        self.title = title
        self.width = width
        self.alignment = alignment
        self.isNumeric = isNumeric
    }
}

/// 静态数据表：表头 + 每行一条 hairline 分隔线。
///
/// ⚠ **没有斑马纹，也不给开关**（老板 2026-10-23 看完判"很丑"，护栏 `no_zebra` 钉住）：
///   行的分界只由 `TableRule` 那条 1px hairline 给。要加隔行底色得先过他。
/// 用法：列定义固定宽度 / 弹性宽度；单元格内容由调用方给，数字列自动等宽并右对齐。
struct SharedDataTable<Row: Identifiable, Cell: View>: View {
    let columns: [DataTableColumn]
    let rows: [Row]
    let cell: (Row, DataTableColumn) -> Cell
    @State private var hoveredRow: Row.ID?
    /// 表宽实测（间隙与回摊都要它）；列宽算法本身在 `ColumnLayout`
    @State private var tableWidth: CGFloat = 0

    init(columns: [DataTableColumn], rows: [Row],
         @ViewBuilder cell: @escaping (Row, DataTableColumn) -> Cell) {
        self.columns = columns
        self.rows = rows
        self.cell = cell
    }

    /// 列宽 + 间隙：走 `ColumnLayout` 的**唯一算法**（富余先进等宽间隙 ≤32pt，封顶后按比例回摊）。
    /// 原先这里是"弹性列拿 2 倍权重"的另一套 —— 同一个 App 里三种列宽行为，2026-10-27 B1 合并。
    private func layout(for available: CGFloat) -> (widths: [CGFloat], gap: CGFloat) {
        ColumnLayout.distribute(bases: columns.map { $0.width ?? ColumnLayout.flexBase },
                                available: available)
    }

    var body: some View {
        // 详情页卡片内宽只有 584（640 - 页边距 28 - 卡内边距 28）：
        // 之前用 `max(tableWidth, 600)` 会把表锁在 600 宽，超出卡内宽 16pt，
        // 导致龙虎榜 / 概览等含表格的页签整体被撑宽并右移。初值取 320，首帧量到真实容器宽后再回摊。
        let L = layout(for: tableWidth > 0 ? tableWidth : 320)
        let widths = L.widths
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: L.gap) {
                ForEach(columns.indices, id: \.self) { i in
                    let c = columns[i]
                    framed(c, width: widths[i]) {
                        Text(c.title)
                            .lineLimit(1)
                    }
                }
            }
            .font(TableMetrics.headerFont)
            .foregroundStyle(TableMetrics.headerColor)
            .frame(height: TableMetrics.headerHeight)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { tableWidth = $0 }
            TableRule()

            LazyVStack(alignment: .leading, spacing: 0) {
                // 行身份跟业务 ID 走：排序、筛选或刷新后，悬停和动画不会串到另一行。
                ForEach(rows) { row in
                    VStack(spacing: 0) {
                        HStack(spacing: L.gap) {
                            ForEach(columns.indices, id: \.self) { j in
                                let c = columns[j]
                                framed(c, width: widths[j]) {
                                    cell(row, c)
                                        .font(c.isNumeric ? TableMetrics.rowNumericFont : TableMetrics.rowFont)
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                }
                            }
                        }
                        .frame(minHeight: TableMetrics.rowHeight)
                        // ⚠ 行必须与表头一样铺满表宽并靠左摆列：否则列宽总和 < 表宽时，
                        //   外层 VStack 会把行居中 ⇒ 数据整体相对表头右移（2026-12-23 截图确认）。
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(hoveredRow == row.id ? Tok.row : Color.clear)
                        .onHover { inside in
                            if inside { hoveredRow = row.id }
                            else if hoveredRow == row.id { hoveredRow = nil }
                        }
                        if row.id != rows.last?.id {
                            TableRule()
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func framed<Content: View>(_ c: DataTableColumn, width: CGFloat,
                                       @ViewBuilder content: () -> Content) -> some View {
        // ⚠ 用 ZStack 兜住内容：调用方对「占位空列」传 `EmptyView()` 时，SwiftUI 会把
        //   带 .frame 的 EmptyView 整格丢掉（连同 HStack spacing 一起消失），该列之后的
        //   所有单元格整体左移（2026-12-23 行业概念「查看」列相对表头左偏实测）。
        //   ZStack 是真实容器，空内容也能稳住列宽。
        ZStack(alignment: c.alignment) {
            content()
        }
        .frame(width: width, alignment: c.alignment)
    }
}
