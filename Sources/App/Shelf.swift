import AppKit
import SwiftUI

/// 呼出条的状态和操作
@MainActor final class Shelf: ObservableObject {
    let store: Store, prefs: Prefs
    /// 读写哪个剪贴板；自测时换成单独的
    let pasteboard: NSPasteboard

    @Published private(set) var items: [Item] = []
    @Published private(set) var boards: [Board] = []
    @Published private(set) var tab = Store.history
    @Published private(set) var filter: Kind?
    @Published var query = "" { didSet { if query != oldValue { reload(); selectFirst() } } }
    @Published var selection: Int64?
    @Published var previewing = false
    @Published var renaming: String?
    @Published private(set) var now = Date()
    @Published private(set) var jumpToStart = 0
    var dragging: Int64?

    // 由 AppDelegate 接上
    var close: () -> Void = {}
    var pasteIntoFrontApp: () -> Void = {}
    var openEditor: (Item?, String) -> Void = { _, _ in }
    var openSettings: () -> Void = {}
    var toast: (String) -> Void = { _ in }
    weak var searchField: NSTextField?

    init(store: Store, prefs: Prefs, pasteboard: NSPasteboard) {
        self.store = store; self.prefs = prefs; self.pasteboard = pasteboard
        reload()
    }

    /// 数据库操作都走这里，出错时告诉用户
    @discardableResult func attempt<T>(_ body: () throws -> T) -> T? {
        do { return try body() } catch { toast(error.localizedDescription); NSLog("DuduPaste: \(error)"); return nil }
    }

    var selected: Item? { items.first { $0.id == selection } }
    var board: Board? { boards.first { $0.id == tab } }

    func reload() {
        attempt {
            boards = try store.boards()
            if tab != Store.history, board == nil { tab = Store.history }
            let old = items.firstIndex { $0.id == selection }
            let fresh = try store.items(in: tab, kind: filter, matching: query)
            if fresh != items { items = fresh }
            // 选中的被删掉时，选它后面那张
            if selected == nil { selection = items.isEmpty ? nil : items[min(old ?? 0, items.count - 1)].id }
        }
    }

    private func selectFirst() { selection = items.first?.id; jumpToStart += 1 }

    /// 每次呼出都回到历史的最新一条
    func prepareToShow() {
        now = Date(); previewing = false; renaming = nil
        tab = Store.history; filter = nil
        if query.isEmpty { reload(); selectFirst() } else { query = "" }
    }

    func recorded() {
        let wasFirst = selection == items.first?.id
        now = Date(); reload()
        if wasFirst { selection = items.first?.id }
    }

    func show(tab id: String) {
        guard id != tab else { return }
        tab = id; previewing = false
        reload(); selectFirst()
    }

    func show(filter kind: Kind?) { filter = filter == kind ? nil : kind; reload(); selectFirst() }

    func stepTab(_ d: Int) {
        let all = [Store.history] + boards.map(\.id)
        show(tab: all[((all.firstIndex(of: tab) ?? 0) + d + all.count) % all.count])
    }

    func step(_ d: Int) {
        guard !items.isEmpty else { return }
        let i = items.firstIndex { $0.id == selection } ?? 0
        selection = items[max(0, min(items.count - 1, i + d))].id
    }

    // MARK: 使用

    /// 写回剪贴板；成功返回 true
    private func load(_ id: Int64, plain: Bool) -> Bool {
        guard let item = attempt({ try store.item(id) }) ?? nil else { return false }
        guard Capture.write(item, types: store.types(of: item), plain: plain, to: pasteboard) else {
            toast(item.kind == .file ? "文件已删除或移走，没法粘贴了" : "写入剪贴板失败"); return false
        }
        if item.list == Store.history { attempt { try store.moveToFront(id, touchDate: true) } }
        return true
    }

    func paste(_ id: Int64, plain: Bool? = nil) {
        guard load(id, plain: plain ?? prefs.plainText) else { return }
        let missing = items.first { $0.id == id }?.missing.count ?? 0
        close(); pasteIntoFrontApp()
        if missing > 0 { toast("有 \(missing) 个文件已删除或移走，只粘贴了剩下的") }
    }

    func copy(_ id: Int64) { if load(id, plain: false) { close(); toast("已复制") } }

    func delete(_ id: Int64) { attempt { try store.delete(id) }; reload(); if items.isEmpty { previewing = false } }

    func undo() {
        guard let list = attempt({ try store.undoDelete() }) ?? nil else { return }
        if list != tab { show(tab: list) } else { reload() }
    }

    func moveToFront(_ id: Int64) { attempt { try store.moveToFront(id, touchDate: false) }; reload() }

    func pin(_ id: Int64, to board: Board) {
        attempt { try store.pin(id, to: board.id); toast("已加入“\(board.name)”") }
        reload()
    }

    // MARK: 分类

    @discardableResult func addBoard() -> Board {
        let used = Set(boards.map(\.color))
        let board = Board(id: UUID().uuidString, name: "新分类", color: (0..<Palette.colors.count).first { !used.contains($0) } ?? boards.count)
        attempt { try store.save(boards + [board]) }
        reload(); show(tab: board.id)
        renaming = board.id
        return board
    }

    func change(_ id: String, _ edit: (inout Board) -> Void) {
        var all = boards
        guard let i = all.firstIndex(where: { $0.id == id }) else { return }
        edit(&all[i])
        attempt { try store.save(all) }; reload()
    }

    func rename(_ id: String, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { change(id) { $0.name = name } }
        if renaming == id { renaming = nil }
    }

    func move(_ id: String, by d: Int) {
        var all = boards
        guard let i = all.firstIndex(where: { $0.id == id }), all.indices.contains(i + d) else { return }
        all.swapAt(i, i + d)
        attempt { try store.save(all) }; reload()
    }

    func deleteBoard(_ id: String) { attempt { try store.deleteBoard(id) }; reload(); selectFirst() }
    func count(in board: String) -> Int { attempt { try store.count(in: board) } ?? 0 }
}
