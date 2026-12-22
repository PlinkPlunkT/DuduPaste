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
    /// 只看文件时的二级分类：当前列表里有哪些后缀、各多少条。不看文件时是空的
    @Published private(set) var suffixes: [Suffix] = []
    @Published private(set) var suffix: String?
    /// 副本存好或清掉后加一，让卡片重画
    @Published private(set) var copiesChanged = 0
    private var copying: Task<Void, Never>?
    struct Suffix: Equatable, Identifiable { let id: String, count: Int }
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
            let fresh = try filter == .file ? filesBySuffix() : store.items(in: tab, kind: filter, matching: query)
            if filter != .file, !suffixes.isEmpty || suffix != nil { suffixes = []; suffix = nil }
            if fresh != items { items = fresh }
            // 选中的被删掉时，选它后面那张
            if selected == nil { selection = items.isEmpty ? nil : items[min(old ?? 0, items.count - 1)].id }
        }
    }

    /// 按后缀统计当前列表里的文件，再按选中的后缀和搜索词筛。统计不受搜索影响，免得打字时选项跳来跳去
    private func filesBySuffix() throws -> [Item] {
        let all = try store.items(in: tab, kind: .file)
        let owned = Dictionary(uniqueKeysWithValues: all.map { ($0.id, store.suffixes(of: $0)) })
        let counts = owned.values.joined().reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }
        let fresh = counts.map { Suffix(id: $0.key, count: $0.value) }.sorted { ($1.count, $0.id) < ($0.count, $1.id) }
        if fresh != suffixes { suffixes = fresh }
        if let s = suffix, counts[s] == nil { suffix = nil }
        let found = query.isEmpty ? all : try store.items(in: tab, kind: .file, matching: query)
        return suffix.map { s in found.filter { owned[$0.id]?.contains(s) == true } } ?? found
    }

    private func selectFirst() { selection = items.first?.id; jumpToStart += 1 }

    /// 每次呼出都回到历史的最新一条
    func prepareToShow() {
        now = Date(); previewing = false; renaming = nil
        tab = Store.history; filter = nil; suffix = nil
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

    func show(filter kind: Kind?) { filter = filter == kind ? nil : kind; suffix = nil; previewing = false; reload(); selectFirst() }
    func show(suffix s: String?) { suffix = suffix == s ? nil : s; previewing = false; reload(); selectFirst() }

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
        guard Capture.write(item, types: store.types(of: item), files: store.locations(of: item).compactMap(\.usable), plain: plain, to: pasteboard) else {
            toast(item.kind == .file ? "文件已删除或移走，没法粘贴了" : "写入剪贴板失败"); return false
        }
        if item.list == Store.history { attempt { try store.moveToFront(id, touchDate: true) } }
        else if item.kind == .file { attempt { try store.touch(id) } }          // 分类里常用的文件，副本不会被当成最老的清掉
        return true
    }

    func paste(_ id: Int64, plain: Bool? = nil) {
        guard load(id, plain: plain ?? prefs.plainText) else { return }
        let missing = items.first { $0.id == id }.map { store.locations(of: $0).filter { $0.usable == nil }.count } ?? 0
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
        keepFiles(id); reload()
    }

    /// 一键清理：历史记录和存下来的文件都删掉，分类里的留着
    func clearHistory() {
        previewing = false
        guard attempt({ try store.clearHistory() }) != nil else { return }
        toast("历史记录已清空"); reload()
    }
    var historyCount: Int { attempt { try store.count(in: Store.history) } ?? 0 }

    // MARK: 文件副本

    /// 按设置给文件存一份副本。在后台排队做，一次一个
    func keepFiles(_ id: Int64) {
        guard prefs.storeFiles, let item = attempt({ try store.item(id) }) ?? nil, item.kind == .file else { return }
        let previous = copying, paths = item.paths.sorted(), hash = item.hash
        copying = Task { [weak self] in
            await previous?.value
            guard let self, prefs.storeFiles else { return }
            let limit = prefs.fileLimit
            let folder = store.newCopyFolder(), known = store.copies[hash], dataDir = store.dir.path
            let result = await Task.detached(priority: .utility) { FileCopy.save(paths, to: folder, limit: limit, known: known, dataDir: dataDir) }.value
            attempt {
                switch result {
                case .saved(let info): try self.store.keepCopy(hash, info, from: folder); try self.store.trimCopies(self.prefs.fileLimit)
                case .refused(let why):
                    try self.store.refuseCopy(hash, why)
                    let these = paths.count == 1 ? "此文件" : "这 \(paths.count) 个文件"
                    switch why {
                    case .tooBig: self.toast("\(these)超出设定上限，DuduPaste 不保存此副本！")
                    case .unreadable, .evicted: self.toast("\(these)读取不到或存不下，DuduPaste 不保存此副本！")
                    }
                case .same, .gone: return
                }
                self.copiesChanged += 1
            }
        }
    }

    /// 条目和副本都按设置的上限清一遍
    func prune() {
        attempt { try store.prune(prefs.limits); if try store.trimCopies(prefs.fileLimit) > 0 { copiesChanged += 1 } }
        reload()
    }

    /// 只删副本，记录留着
    func clearCopies() { attempt { try store.trimCopies(0) }; copiesChanged += 1; reload() }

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
