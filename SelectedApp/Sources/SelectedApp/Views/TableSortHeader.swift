import SwiftUI
import SelectedCore

// MARK: - 可排序数据表（T+0 热榜专用平行实现）
//
// 布局口径与 `SharedDataTable` 一致：`ColumnLayout.distribute` 唯一列宽算法 + `TableMetrics`
// 表头 / 行高字号；区别仅在数值列表头可点击，三态循环：默认 → 降序 → 升序 → 默认。
//
// ⚠ 未改动 `Components+DataTable.swift`（归 B 分支）：本视图是平行实现，列定义 / 单元格
//   仍复用 `DataTableColumn` / `TableMetrics`，与其他表同一套视觉口径。

/// 可排序数据表：表头点击切换排序方向，排序纯逻辑在 `T0EtfSource.sorted`（Core 可测）。
struct SortableDataTable<Row, Cell: View>: View {
    let columns: [DataTableColumn]
    let rows: [Row]
    /// 可排序列 id（与 `DataTableColumn.id` 对应；值取自 `T0SortKey.rawValue`）
    let sortableIDs: Set<String>
    @Binding var sort: T0Sort?
    /// 取某行某列的数值（取不到返回 nil，兜底按代码升序）
    let value: (Row, String) -> Double?
    let cell: (Row, DataTableColumn) -> Cell

    @State private var hoveredRow: Int?
    @State private var tableWidth: CGFloat = 0

    init(columns: [DataTableColumn], rows: [Row], sortableIDs: Set<String>,
         sort: Binding<T0Sort?>,
         value: @escaping (Row, String) -> Double?,
         @ViewBuilder cell: @escaping (Row, DataTableColumn) -> Cell) {
        self.columns = columns
        self.rows = rows
        self.sortableIDs = sortableIDs
        _sort = sort
        self.value = value
        self.cell = cell
    }

    /// 列宽 + 间隙：与 `SharedDataTable` 同一算法（富余先进等宽间隙，封顶后按比例回摊）。
    private func layout(for available: CGFloat) -> (widths: [CGFloat], gap: CGFloat) {
        ColumnLayout.distribute(bases: columns.map { $0.width ?? ColumnLayout.flexBase },
                                available: available)
    }

    var body: some View {
        let L = layout(for: max(tableWidth, 600))
        let widths = L.widths
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: L.gap) {
                ForEach(columns.indices, id: \.self) { i in
                    headerCell(columns[i], width: widths[i])
                }
            }
            .font(TableMetrics.headerFont)
            .foregroundStyle(TableMetrics.headerColor)
            .frame(height: TableMetrics.headerHeight)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { tableWidth = $0 }
            TableRule()

            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(rows.indices, id: \.self) { i in
                    let row = rows[i]
                    VStack(spacing: 0) {
                        HStack(spacing: L.gap) {
                            ForEach(columns.indices, id: \.self) { j in
                                contentCell(columns[j], width: widths[j], row: row)
                            }
                        }
                        .frame(minHeight: TableMetrics.rowHeight)
                        // 与表头同宽同起点（缺这条时行会被外层 VStack 居中 → 整体右移错位）
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(hoveredRow == i ? Tok.row : Color.clear)
                        .onHover { inside in
                            if inside { hoveredRow = i }
                            else if hoveredRow == i { hoveredRow = nil }
                        }
                        if i < rows.count - 1 {
                            TableRule()
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func headerCell(_ c: DataTableColumn, width: CGFloat) -> some View {
        if sortableIDs.contains(c.id), let key = T0SortKey(rawValue: c.id) {
            Button {
                cycle(key)
            } label: {
                HStack(spacing: 2) {
                    Text(c.title)
                    if sort?.key == key {
                        Image(systemName: sort?.order == .desc ? "chevron.down" : "chevron.up")
                            .font(AppFont.micro)
                    }
                }
                .font(TableMetrics.headerFont)
                .foregroundStyle(sort?.key == key ? Sem.brand : TableMetrics.headerColor)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: width, alignment: c.alignment)
            }
            .buttonStyle(.plain)
            .help("按「\(key.title)」排序：再点切换降序 / 升序，第三次恢复默认")
        } else {
            Text(c.title)
                .font(TableMetrics.headerFont)
                .foregroundStyle(TableMetrics.headerColor)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: width, alignment: c.alignment)
        }
    }

    /// 三态循环：新列 → 降序；同列 降序 → 升序 → 默认（nil）。
    private func cycle(_ key: T0SortKey) {
        guard sort?.key == key else {
            sort = T0Sort(key: key, order: .desc)
            return
        }
        switch sort?.order {
        case .desc: sort = T0Sort(key: key, order: .asc)
        case .asc: sort = nil
        case nil: sort = T0Sort(key: key, order: .desc)
        }
    }

    @ViewBuilder
    private func contentCell(_ c: DataTableColumn, width: CGFloat, row: Row) -> some View {
        // 与 `SharedDataTable.framed` 同款：ZStack 兜住 EmptyView 占位列，防止后续列左移。
        ZStack(alignment: c.alignment) {
            cell(row, c)
                .font(c.isNumeric ? TableMetrics.rowNumericFont : TableMetrics.rowFont)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .frame(width: width, alignment: c.alignment)
    }
}
