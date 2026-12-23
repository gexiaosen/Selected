import SwiftUI
import SelectedCore

/// 自选备注编辑弹窗（右键「添加备注… / 编辑备注…」打开）。
/// 草稿态：确认才落库；最多 `WatchStore.noteMaxLength` 字，超长行内报错、不静默截断。
struct WatchNoteSheet: View {
    let code: String
    let name: String
    private let store = Store.shared
    @Environment(\.dismiss) private var dismiss

    @State private var text: String
    @State private var errorText = ""
    @FocusState private var editorFocused: Bool

    init(code: String, name: String, initialNote: String) {
        self.code = code
        self.name = name
        _text = State(initialValue: initialNote)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "note.text")
                    .foregroundStyle(Sem.warn)
                Text("备注 · \(name)")
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                Text(code)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Tok.labelSecondary)
            }
            TextField("记录你的观察点，例如：等回调到 20 日线再加仓", text: $text, axis: .vertical)
                .lineLimit(3...5)
                .font(.callout)
                .textFieldStyle(.plain)
                .focused($editorFocused)
                .padding(8)
                .background(Tok.sunken, in: RoundedRectangle(cornerRadius: Radius.tile, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Radius.tile, style: .continuous)
                        .strokeBorder(errorText.isEmpty ? Tok.hairline : Sem.up, lineWidth: 0.5)
                }
                .onChange(of: text) { _, _ in
                    if !errorText.isEmpty { errorText = "" }
                }
            HStack(spacing: 8) {
                if !errorText.isEmpty {
                    Text(errorText).font(.caption).foregroundStyle(Sem.up)
                }
                Spacer()
                Text("\(text.count)/\(WatchStore.noteMaxLength)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Tok.labelSecondary)
            }
            Spacer(minLength: 0)
            HStack(spacing: 12) {
                if !text.isEmpty {
                    Button("清空") {
                        text = ""
                        store.setWatchNote(code: code, note: "")
                        dismiss()
                    }
                    .btnSecondary()
                }
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .btnSecondary()
                Button("保存") { confirm() }
                    .keyboardShortcut(.defaultAction)
                    .btnPrimary()
            }
        }
        .padding(16)
        .frame(width: SheetMetrics.watchNote.width, height: SheetMetrics.watchNote.height)
        .onAppear { editorFocused = true }
    }

    private func confirm() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count <= WatchStore.noteMaxLength else {
            errorText = "备注最多 \(WatchStore.noteMaxLength) 字，当前 \(trimmed.count) 字"
            return
        }
        store.setWatchNote(code: code, note: trimmed)
        dismiss()
    }
}
