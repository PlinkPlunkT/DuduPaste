import SwiftUI

struct PreviewView: View {
    @ObservedObject var shelf: Shelf

    static func size(for item: Item, max m: NSSize) -> NSSize {
        guard item.kind == .image, item.width > 0, item.height > 0 else { return NSSize(width: min(620, m.width), height: min(420, m.height)) }
        let scale = min(1, m.width / CGFloat(item.width), (m.height - 38) / CGFloat(item.height))
        return NSSize(width: max(320, CGFloat(item.width) * scale), height: max(160, CGFloat(item.height) * scale + 38))
    }

    var body: some View {
        if shelf.previewing, let id = shelf.selection, let item = shelf.attempt({ try shelf.store.item(id) }) ?? nil {
            VStack(spacing: 0) {
                HStack {
                    Text(item.title.isEmpty ? item.kind.name : item.title).fontWeight(.semibold).lineLimit(1)
                    Spacer()
                    Text([item.appName, item.date.formatted(.dateTime.year().month().day().hour().minute().locale(Locale(identifier: "zh_CN")))].filter { !$0.isEmpty }.joined(separator: " · ")).foregroundStyle(.secondary)
                }
                .font(.system(size: 12.5)).padding(.horizontal, 14).frame(height: 38)
                if item.kind == .image {
                    ClipImage(shelf: shelf, item: item, pixels: 1800).id(item.id)
                } else {
                    FullText(text: String(item.text.prefix(200_000)))
                }
            }
        } else { Color.clear }
    }
}

/// 长文本用 NSTextView，比 SwiftUI Text 快得多
private struct FullText: NSViewRepresentable {
    let text: String
    func makeNSView(context: Context) -> NSScrollView {
        let s = NSTextView.scrollableTextView()
        s.drawsBackground = false; s.autohidesScrollers = true
        let t = s.documentView as! NSTextView
        t.isEditable = false; t.drawsBackground = false; t.font = .systemFont(ofSize: 13.5); t.textContainerInset = NSSize(width: 9, height: 4)
        return s
    }
    func updateNSView(_ s: NSScrollView, context: Context) {
        let t = s.documentView as! NSTextView
        if t.string != text { t.string = text; t.textColor = .labelColor; t.scroll(.zero) }
    }
}
