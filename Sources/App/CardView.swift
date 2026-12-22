import SwiftUI
import UniformTypeIdentifiers

struct CardView: View {
    static let side: CGFloat = 236
    @ObservedObject var shelf: Shelf
    let item: Item
    let index: Int
    let selected: Bool
    @Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        let look = Apps.look(item.appID)
        VStack(spacing: 0) {
            header(look)
            // 文件还在不在要在这里查：只有这一层会在每次呼出时重算
            CardBody(shelf: shelf, item: item, places: shelf.store.locations(of: item), notice: notice)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .bottom) { footer }
        }
        .frame(width: Self.side, height: Self.side)
        // 卡片是内容，不再叠一层玻璃，只用半透明底色让下面的玻璃透上来一点
        .background(Color(nsColor: .textBackgroundColor).opacity(opaque ? 1 : 0.7))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1) }
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.accentColor, lineWidth: 4).padding(-4).opacity(selected ? 1 : 0)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.title.isEmpty ? item.kind.name : item.title)，\(item.text.prefix(80))")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private func header(_ look: Apps.Look) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title.isEmpty ? item.kind.name : item.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Text(ago(item.date, from: shelf.now)).font(.system(size: 11.5))
            }
            .foregroundStyle(look.text)
            Spacer(minLength: 0)
            Image(nsImage: look.icon).resizable().interpolation(.high).frame(width: 60, height: 60)
                .foregroundStyle(.white.opacity(0.9)).padding(.trailing, -20)
        }
        .padding(.horizontal, 12)
        .frame(height: 50)
        .background(look.color)
        .clipped()
    }

    /// 开着“另存一份副本”，这一条却没有副本
    private var notice: FileCopy.Refusal? { shelf.prefs.storeFiles ? shelf.store.uncopied[item.hash] : nil }

    @ViewBuilder private var footer: some View {
        let info = switch item.kind {
        case .text: "\(item.count) 个字符"
        case .image: "\(item.width) × \(item.height)"
        case .file: [item.count > 1 ? "\(item.count) 个文件" : "", shelf.store.copies[item.hash] == nil ? "" : "已存副本"].filter { !$0.isEmpty }.joined(separator: " · ")
        default: ""
        }
        HStack {
            if index < 9 { Text("⌘\(index + 1)").hidden() }
            Spacer()
            if !info.isEmpty {
                Text(info)
                    .foregroundStyle(item.kind == .image ? .white : Color.note)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(item.kind == .image ? Color.black.opacity(0.55) : .clear, in: RoundedRectangle(cornerRadius: 5))
            }
            Spacer()
            if index < 9 { Text("⌘\(index + 1)").foregroundStyle(Color.note).opacity(item.kind == .image || item.kind == .color ? 0 : 1) }
        }
        .font(.system(size: 11.5)).frame(height: 18)
        .padding(.horizontal, 12).padding(.bottom, 8)
    }
}

private struct CardBody: View {
    let shelf: Shelf
    let item: Item
    let places: [(path: String, usable: String?)]
    let notice: FileCopy.Refusal?

    var body: some View {
        switch item.kind {
        case .text:
            Text(item.text.prefix(600)).font(.system(size: 13)).lineSpacing(1.5)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(12).clipped()
                .mask {                    // 文字到底部淡出，不和字数叠在一起
                    VStack(spacing: 0) {
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 24)
                        Color.clear.frame(height: 26)
                    }
                }
        case .link:
            let url = URL(string: item.text)
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: "globe").font(.system(size: 30, weight: .light)).foregroundStyle(Color.note)      // 强调色只表示“选中”
                Spacer(minLength: 0)
                Text(url?.host ?? "").font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Text(item.text).font(.system(size: 12)).foregroundStyle(Color.note).lineLimit(3)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, 12).padding(.top, 14).padding(.bottom, 32)
        case .image:
            ClipImage(shelf: shelf, item: item, pixels: 480).background(Checkerboard())
        case .color:
            let color = Capture.color(item.text) ?? .gray
            ZStack {
                Checkerboard()
                Color(nsColor: color)
                Text(item.text).font(.system(size: 18, weight: .semibold, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.5)
                    .foregroundStyle(color.isLight ? .black : .white).padding(12)
            }
        case .file:
            FileBody(places: places, item: item, notice: notice)
        }
    }
}

private struct FileBody: View {
    let places: [(path: String, usable: String?)]
    let item: Item
    let notice: FileCopy.Refusal?
    @State private var thumb: NSImage?

    private func warning(_ text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(text).lineLimit(1)
        }
        .font(.system(size: 11.5, weight: .medium))
    }

    var body: some View {
        let path = places.first?.path ?? "", usable = places.first?.usable
        let lost = places.filter { $0.usable == nil }.count
        let fromCopy = places.contains { $0.usable != nil && $0.usable != $0.path }
        VStack(spacing: 8) {
            Group {
                if let thumb { Image(nsImage: thumb).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 4)) }
                else { Image(nsImage: usable.map { NSWorkspace.shared.icon(forFile: $0) } ?? NSWorkspace.shared.icon(for: .data)).resizable().scaledToFit() }
            }
            .frame(height: notice == nil ? 76 : 58).opacity(usable == nil ? 0.35 : 1)      // 多一行字，图标让一点位置
            Text((path as NSString).lastPathComponent).font(.system(size: 13, weight: .medium)).lineLimit(2).multilineTextAlignment(.center)
            if lost == 0, fromCopy {
                Text("原文件已不在，会用副本").font(.system(size: 11.5)).foregroundStyle(Color.note)
            } else if lost == 0 {
                Text(((path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath)
                    .font(.system(size: 11.5)).foregroundStyle(Color.note).lineLimit(1).truncationMode(.middle)
            } else {
                warning(item.count == 1 ? "文件已删除或移走" : "\(lost) 个文件已删除或移走")
            }
            switch notice {
            case .tooBig: warning("超过上限，仅记录复制记录")
            case .unreadable: warning("存不了副本，仅记录复制记录")
            case .evicted: Text("副本已清理，仅记录复制记录").font(.system(size: 11.5)).foregroundStyle(Color.note)      // 正常的腾地方，不用警告
            case nil: EmptyView()
            }
        }
        .padding(.horizontal, 12).padding(.bottom, 22)
        .task(id: item.id) {
            guard let usable, UTType(filenameExtension: (path as NSString).pathExtension)?.conforms(to: .image) == true else { return }
            thumb = await Thumbs.load("file:" + path, pixels: 300) { try? Data(contentsOf: URL(fileURLWithPath: usable), options: .mappedIfSafe) }
        }
    }
}

struct ClipImage: View {
    let shelf: Shelf
    let item: Item
    let pixels: Int
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            Color.clear
            if let image = image ?? Thumbs.cached(key) { Image(nsImage: image).resizable().aspectRatio(contentMode: .fit) }
        }
        .task(id: item.id) {
            let store = shelf.store, item = item
            image = await Thumbs.load(key, pixels: pixels) { store.types(of: item).values.first }
        }
    }
    private var key: String { "\(pixels):\(item.blob)" }
}

struct Checkerboard: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Canvas { ctx, size in
            let n: CGFloat = 9
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(white: scheme == .dark ? 0.13 : 0.97)))
            var p = Path()
            for row in 0...Int(size.height / n) { for col in 0...Int(size.width / n) where (row + col) % 2 == 0 {
                p.addRect(CGRect(x: CGFloat(col) * n, y: CGFloat(row) * n, width: n, height: n))
            } }
            ctx.fill(p, with: .color(Color(white: scheme == .dark ? 0.19 : 0.9)))
        }
    }
}

extension NSColor {
    var isLight: Bool {
        guard let c = usingColorSpace(.sRGB) else { return false }
        return 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent > 0.6
    }
}
