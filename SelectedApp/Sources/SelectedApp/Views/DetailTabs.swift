import SwiftUI

/// 详情页统一页签栏（个股 / 基金 / 全球标的共用同一套视觉与命中区）。
struct DetailTabBar<Tab: Hashable>: View {
    let tabs: [Tab]
    let selection: Tab
    let title: (Tab) -> String
    let onSelect: (Tab) -> Void

    var body: some View {
        HStack(spacing: 3) {
            ForEach(tabs, id: \.self) { tab in
                Button {
                    onSelect(tab)
                } label: {
                    Text(title(tab))
                        .font(AppFont.detailSmall.weight(selection == tab ? .semibold : .medium))
                        .foregroundStyle(selection == tab ? Tok.onAccent : Tok.labelSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(selection == tab ? Sem.brand : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 7))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(title(tab))
            }
        }
        .padding(3)
        .background(Tok.chip, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Tok.hairline, lineWidth: 0.6))
        .frame(maxWidth: .infinity)
    }
}