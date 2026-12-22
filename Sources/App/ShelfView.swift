import SwiftUI
import UniformTypeIdentifiers

struct ShelfView: View {
    static let height: CGFloat = 334
    static let radius: CGFloat = 28
    static let suffixRow: CGFloat = 36
    @ObservedObject var shelf: Shelf
    @ObservedObject var prefs: Prefs

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                filters.frame(width: 250, alignment: .leading)
                tabs.frame(maxWidth: .infinity)
                actions.frame(width: 250, alignment: .trailing)
            }
            .padding(.horizontal, 20)
            .frame(height: 60)
            if !shelf.suffixes.isEmpty { suffixes }
            if shelf.items.isEmpty { empty } else { cards }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: 顶部

    private var filters: some View {
        HStack(spacing: 2) {
            ForEach(Kind.allCases, id: \.self) { kind in
                let on = shelf.filter == kind
                Button { shelf.show(filter: kind) } label: {
                    HStack(spacing: 4) {
                        Image(systemName: kind.symbol).font(.system(size: 12.5))
                        if on { Text(kind.name).font(.system(size: 12, weight: .medium)) }
                    }
                    .foregroundStyle(Color.primary.opacity(on ? 1 : 0.8))
                    .padding(.horizontal, 9).frame(height: 28)
                    .background(on ? Color.primary.opacity(0.14) : .clear, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain).help("只看\(kind.name)").accessibilityLabel("只看\(kind.name)").accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    /// 只看文件时的二级分类
    private var suffixes: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                SuffixChip(name: "全部", count: nil, on: shelf.suffix == nil) { shelf.show(suffix: nil) }
                ForEach(shelf.suffixes) { s in SuffixChip(name: s.id, count: s.count, on: shelf.suffix == s.id) { shelf.show(suffix: s.id) } }
            }
            .padding(.horizontal, 20)
        }
        .frame(height: Self.suffixRow, alignment: .top)
    }

    private var tabs: some View {
        HStack(spacing: 6) {
            SearchBox(shelf: shelf)
            ViewThatFits(in: .horizontal) {
                tabRow
                ScrollView(.horizontal, showsIndicators: false) { tabRow }
            }
            .layoutPriority(-1)
            Button { shelf.addBoard() } label: { Image(systemName: "plus").font(.system(size: 15)).frame(width: 30, height: 30).contentShape(Rectangle()) }
                .buttonStyle(.plain).help("新建分类").accessibilityLabel("新建分类")
        }
    }

    private var tabRow: some View {
        HStack(spacing: 4) {
            Button { shelf.show(tab: Store.history) } label: {
                TabLabel(on: shelf.tab == Store.history) {
                    Image(systemName: "clock.arrow.circlepath").font(.system(size: 12.5))
                    Text("剪贴板历史")
                }
            }
            .buttonStyle(.plain)
            ForEach(shelf.boards) { BoardTab(shelf: shelf, board: $0) }
        }
    }

    private var actions: some View {
        HStack(spacing: 6) {
            if prefs.paused {
                Button { prefs.paused = false } label: {
                    Label { Text("已暂停记录") } icon: { Image(systemName: "pause.circle.fill").foregroundStyle(.orange) }.font(.system(size: 12)).contentShape(Rectangle())
                }
                    .buttonStyle(.plain).help("点一下继续记录")
            }
            if let board = shelf.board {
                Button { shelf.openEditor(nil, board.id) } label: {
                    Label("新建内容", systemImage: "square.and.pencil").font(.system(size: 12.5)).padding(.horizontal, 10).frame(height: 28)
                        .background(Color.primary.opacity(0.1), in: Capsule()).contentShape(Capsule())
                }
                .buttonStyle(.plain).help("手动写一条常用内容 (⌘N)")
            }
            // 展开一层算确认，免得误点
            Menu {
                let n = shelf.historyCount
                Button("清空全部历史（\(n) 条），不能恢复", role: .destructive) { shelf.clearHistory() }.disabled(n == 0)
                Text(shelf.store.copies.isEmpty ? "分类里的常用内容会保留" : "存下来的文件副本一起删除，分类里的会保留")
            } label: { Image(systemName: "trash").font(.system(size: 14)).frame(width: 30, height: 30).contentShape(Rectangle()) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("一键清理历史记录").accessibilityLabel("一键清理历史记录")
            Menu {
                Button(prefs.paused ? "继续记录" : "暂停记录") { prefs.paused.toggle() }
                Button("新建常用内容…") { shelf.openEditor(nil, shelf.board?.id ?? shelf.boards.first?.id ?? "") }
                Divider()
                Button("设置…") { shelf.openSettings() }
                Button("退出 DuduPaste") { NSApp.terminate(nil) }
            } label: { Image(systemName: "ellipsis").font(.system(size: 15, weight: .medium)).frame(width: 30, height: 30).contentShape(Rectangle()) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("更多")
        }
    }

    // MARK: 卡片

    private var cards: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 22) {
                    ForEach(Array(shelf.items.enumerated()), id: \.element.id) { index, item in
                        CardView(shelf: shelf, item: item, index: index, selected: shelf.selection == item.id)
                            .onTapGesture(count: 2) { shelf.paste(item.id) }
                            .simultaneousGesture(TapGesture().onEnded { shelf.selection = item.id })
                            .onDrag { shelf.dragging = item.id; return provider(item) }
                            .contextMenu { CardMenu(shelf: shelf, item: item) }
                            .id(item.id)
                    }
                }
                .padding(.horizontal, 24)
                .frame(height: CardView.side + 12)
            }
            // 卡片滑到玻璃边缘时淡出，不硬切
            .mask {
                HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: 18)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 18)
                }
            }
            .onChange(of: shelf.selection) { id in
                guard let id else { return }
                withAnimation(.easeOut(duration: 0.18)) { proxy.scrollTo(id) }
            }
            .onChange(of: shelf.jumpToStart) { _ in
                if let first = shelf.items.first { proxy.scrollTo(first.id, anchor: .trailing) }
            }
        }
    }

    private var empty: some View {
        VStack(spacing: 8) {
            if !shelf.query.isEmpty || shelf.filter != nil {
                Image(systemName: "magnifyingglass").font(.system(size: 28, weight: .light)).foregroundStyle(Color.note)
                Text("没有找到\(shelf.filter?.name ?? "内容")").font(.system(size: 14, weight: .medium))
            } else if let board = shelf.board {
                Image(systemName: "tray").font(.system(size: 28, weight: .light)).foregroundStyle(Color.note)
                Text("“\(board.name)”里还没有内容").font(.system(size: 14, weight: .medium))
                Text("把卡片拖到上面的分类名上，或右键卡片选“加入分类”。放进来的内容不会过期。").font(.system(size: 12.5)).foregroundStyle(Color.note)
                Button("新建内容") { shelf.openEditor(nil, board.id) }.padding(.top, 4)
            } else {
                Image(systemName: "doc.on.clipboard").font(.system(size: 28, weight: .light)).foregroundStyle(Color.note)
                Text("还没有记录").font(.system(size: 14, weight: .medium))
                Text("复制任何东西，都会出现在这里。").font(.system(size: 12.5)).foregroundStyle(Color.note)
            }
        }
        .frame(maxWidth: .infinity).frame(height: CardView.side)
    }

    /// 拖到别的 app 里用的数据
    private func provider(_ item: Item) -> NSItemProvider {
        switch item.kind {
        case .file:
            return shelf.store.locations(of: item).lazy.compactMap(\.usable).first.flatMap { NSItemProvider(contentsOf: URL(fileURLWithPath: $0)) } ?? NSItemProvider()
        case .image:
            guard let (type, data) = shelf.store.types(of: item).first else { return NSItemProvider() }
            let p = NSItemProvider(item: data as NSData, typeIdentifier: type)
            p.suggestedName = "图片"
            return p
        default:
            let full = shelf.attempt { try shelf.store.item(item.id) } ?? nil
            return NSItemProvider(object: (full?.text ?? item.text) as NSString)
        }
    }
}

private struct SuffixChip: View {
    let name: String, count: Int?, on: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(name).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.primary.opacity(on ? 1 : 0.8))
                if let count { Text("\(count)").font(.system(size: 11)).monospacedDigit().foregroundStyle(Color.note) }
            }
            .padding(.horizontal, 10).frame(height: 26)
            .background(Color.primary.opacity(on ? 0.14 : 0.05), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain).accessibilityLabel(count.map { "\(name)，\($0) 条" } ?? name).accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct TabLabel<Content: View>: View {
    let on: Bool
    @ViewBuilder let content: Content
    var body: some View {
        HStack(spacing: 6) { content }
            .font(.system(size: 13)).lineLimit(1).fixedSize()
            .padding(.horizontal, 11).frame(height: 30)
            .background(on ? Color.primary.opacity(0.12) : .clear, in: Capsule())
            .contentShape(Capsule())
    }
}

private struct BoardTab: View {
    @ObservedObject var shelf: Shelf
    let board: Board
    @State private var draft = ""
    @State private var targeted = false
    @FocusState private var focused: Bool

    var body: some View {
        if shelf.renaming == board.id {
            TabLabel(on: true) {
                dot
                TextField("分类名", text: $draft).textFieldStyle(.plain).frame(width: 96).focused($focused)
                    .onSubmit { shelf.rename(board.id, to: draft) }
                    .onExitCommand { shelf.renaming = nil }
                    .onChange(of: focused) { now in if !now, shelf.renaming == board.id { shelf.rename(board.id, to: draft) } }
            }
            .onAppear { draft = board.name; DispatchQueue.main.async { focused = true } }
        } else {
            TabLabel(on: shelf.tab == board.id) { dot; Text(board.name) }
                .overlay { Capsule().strokeBorder(Color.accentColor, lineWidth: 2).opacity(targeted ? 1 : 0) }
                .onTapGesture(count: 2) { shelf.renaming = board.id }
                .simultaneousGesture(TapGesture().onEnded { shelf.show(tab: board.id) })
                .onDrop(of: [.item, .text, .url, .image], isTargeted: $targeted) { _ in
                    guard let id = shelf.dragging else { return false }
                    shelf.dragging = nil
                    shelf.pin(id, to: board)
                    return true
                }
                .contextMenu { menu }
                .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
        }
    }

    private var dot: some View { Circle().fill(Palette.color(board.color)).frame(width: 12, height: 12) }

    @ViewBuilder private var menu: some View {
        Button("新建内容…") { shelf.openEditor(nil, board.id) }
        Button("重命名") { shelf.renaming = board.id }
        Menu("颜色") {
            ForEach(Palette.names.indices, id: \.self) { i in
                Toggle(Palette.names[i], isOn: Binding(get: { board.color == i }, set: { _ in shelf.change(board.id) { $0.color = i } }))
            }
        }
        Button("左移") { shelf.move(board.id, by: -1) }.disabled(shelf.boards.first?.id == board.id)
        Button("右移") { shelf.move(board.id, by: 1) }.disabled(shelf.boards.last?.id == board.id)
        Divider()
        Menu("删除分类") {        // 展开一层算确认，免得误点
            Button("确认删除（里面有 \(shelf.count(in: board.id)) 条，不能恢复）", role: .destructive) { shelf.deleteBoard(board.id) }
        }
    }
}

private struct CardMenu: View {
    @ObservedObject var shelf: Shelf
    let item: Item

    var body: some View {
        Button("粘贴") { shelf.paste(item.id) }
        if item.kind != .image { Button("粘贴为纯文本") { shelf.paste(item.id, plain: true) } }
        Button("只复制") { shelf.copy(item.id) }
        Divider()
        Menu("加入分类") {
            ForEach(shelf.boards.filter { $0.id != item.list }) { b in Button(b.name) { shelf.pin(item.id, to: b) } }
            Divider()
            Button("新建分类…") { let id = item.id; shelf.pin(id, to: shelf.addBoard()) }
        }
        if item.list != Store.history { Button("移到最前") { shelf.moveToFront(item.id) } }
        Button(item.kind == .text || item.kind == .link || item.kind == .color ? "编辑…" : "改标题…") { shelf.openEditor(item, item.list) }
        Button("预览") { shelf.selection = item.id; shelf.previewing = true }
        if item.kind == .link, let url = URL(string: item.text) { Button("打开链接") { shelf.close(); NSWorkspace.shared.open(url) } }
        if item.kind == .file { Button("在访达中显示") { shelf.close(); NSWorkspace.shared.activateFileViewerSelecting(shelf.store.locations(of: item).map { URL(fileURLWithPath: $0.usable ?? $0.path) }) } }
        Divider()
        Button("删除", role: .destructive) { shelf.delete(item.id) }
    }
}

/// 搜索框一直握着键盘焦点，平时收成一个放大镜，一打字就展开（中文输入法也能直接打）
private struct SearchBox: View {
    @ObservedObject var shelf: Shelf
    @State private var open = false

    var body: some View {
        HStack(spacing: 6) {
            Button { open = true; shelf.searchField?.window?.makeFirstResponder(shelf.searchField) } label: {
                Image(systemName: "magnifyingglass").font(.system(size: 15)).frame(width: 30, height: 30).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("直接打字就能搜索").accessibilityLabel("搜索")
            SearchField(shelf: shelf) { open = $0 }
                .frame(width: open ? 180 : 1, height: 20).opacity(open ? 1 : 0.01)
            if open {
                Button { shelf.query = ""; open = false } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Color.note) }
                    .buttonStyle(.plain).padding(.trailing, 9).accessibilityLabel("清除搜索")
            }
        }
        .background(open ? Color.primary.opacity(0.1) : .clear, in: Capsule())
        .animation(.easeOut(duration: 0.15), value: open)
        .onChange(of: shelf.jumpToStart) { _ in if shelf.query.isEmpty, shelf.searchField?.stringValue.isEmpty != false { open = false } }
    }
}

private struct SearchField: NSViewRepresentable {
    let shelf: Shelf
    let opened: (Bool) -> Void

    func makeNSView(context: Context) -> NSTextField {
        let f = NSTextField()
        f.isBordered = false; f.drawsBackground = false; f.focusRingType = .none
        f.font = .systemFont(ofSize: 13); f.placeholderString = "搜索"
        f.cell?.isScrollable = true; f.cell?.wraps = false
        f.delegate = context.coordinator
        shelf.searchField = f
        return f
    }
    func updateNSView(_ f: NSTextField, context: Context) {
        context.coordinator.parent = self
        let composing = (f.currentEditor() as? NSTextView)?.hasMarkedText() == true
        if !composing, f.stringValue != shelf.query { f.stringValue = shelf.query }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: SearchField
        init(_ p: SearchField) { parent = p }
        func controlTextDidChange(_ n: Notification) {
            guard let f = n.object as? NSTextField else { return }
            parent.opened(!f.stringValue.isEmpty)
            // 拼音还没选字时不搜
            if (f.currentEditor() as? NSTextView)?.hasMarkedText() != true { parent.shelf.query = f.stringValue }
        }
    }
}
