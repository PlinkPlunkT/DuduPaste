import SwiftUI

/// 新建或编辑一条内容
struct EditorView: View {
    @ObservedObject var shelf: Shelf
    let item: Item?                    // text 是全文
    let done: () -> Void
    @State private var title: String
    @State private var text: String
    @State private var list: String

    init(shelf: Shelf, item: Item?, list: String, done: @escaping () -> Void) {
        self.shelf = shelf; self.item = item; self.done = done
        _title = State(initialValue: item?.title ?? "")
        _text = State(initialValue: item?.text ?? "")
        _list = State(initialValue: list)
    }

    private var hasText: Bool { item.map { ![.image, .file].contains($0.kind) } ?? true }
    private var valid: Bool { !hasText || (text.contains { !$0.isWhitespace } && (item != nil || !list.isEmpty)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("标题（可不填，例如：公司地址）", text: $title).textFieldStyle(.roundedBorder)
            if hasText {
                TextEditor(text: $text).font(.system(size: 13.5)).scrollContentBackground(.hidden).padding(6)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
                    .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(.gray.opacity(0.3)) }
                    .frame(minHeight: 170).accessibilityLabel("内容")
            }
            HStack {
                if item == nil {
                    Picker("放进", selection: $list) { ForEach(shelf.boards) { Text($0.name).tag($0.id) } }.fixedSize()
                    if shelf.boards.isEmpty { Text("请先在呼出条里新建一个分类").foregroundStyle(Color.note) }
                }
                Spacer()
                Button("取消", action: done).keyboardShortcut(.cancelAction)
                Button("保存 ⌘↩", action: save).keyboardShortcut(.return, modifiers: .command).buttonStyle(.borderedProminent).disabled(!valid)
            }
        }
        .padding(18)
        .frame(minWidth: 460, idealWidth: 500, minHeight: hasText ? 300 : nil)
    }

    private func save() {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let ok: Void? = shelf.attempt {
            if let item {
                try shelf.store.update(item.id, title: name, clip: hasText && text != item.text ? Capture.text(text) : nil)
            } else {
                var clip = Capture.text(text)
                clip.appID = Bundle.main.bundleIdentifier ?? ""; clip.appName = "DuduPaste"
                let id = try shelf.store.add(clip, to: list)
                try shelf.store.update(id, title: name, clip: nil)
            }
        }
        guard ok != nil else { return }        // 出错时留着窗口，别丢了写好的内容
        shelf.reload(); done()
    }
}
