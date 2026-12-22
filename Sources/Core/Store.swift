import CryptoKit
import Foundation
import SQLite3

struct StoreError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// SQLite 存条目，blobs/ 存原始数据（按内容哈希命名，历史和分类共用一份）。只在主线程用。
final class Store {
    static let history = "history"
    let dir: URL
    private let blobs: URL
    private var db: OpaquePointer?
    /// 刚删除、还能撤销的条目
    private var trash: [[Item]] = []

    init(dir: URL) throws {
        self.dir = dir
        blobs = dir.appendingPathComponent("blobs")
        // 剪贴板内容比较私密，目录只允许本人读
        try FileManager.default.createDirectory(at: blobs, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        guard sqlite3_open(dir.appendingPathComponent("clips.sqlite").path, &db) == SQLITE_OK else { throw failure() }
        try run("PRAGMA journal_mode=WAL")
        try run("""
            CREATE TABLE IF NOT EXISTS items(
              id INTEGER PRIMARY KEY AUTOINCREMENT, list TEXT NOT NULL, kind TEXT NOT NULL, title TEXT NOT NULL,
              text TEXT NOT NULL, app_id TEXT NOT NULL, app_name TEXT NOT NULL, date REAL NOT NULL, sort REAL NOT NULL,
              hash TEXT NOT NULL, blob TEXT NOT NULL, width INTEGER NOT NULL, height INTEGER NOT NULL, count INTEGER NOT NULL)
            """)
        try run("CREATE UNIQUE INDEX IF NOT EXISTS items_hash ON items(list, hash)")
        try run("CREATE INDEX IF NOT EXISTS items_sort ON items(list, sort DESC)")
        try run("CREATE TABLE IF NOT EXISTS boards(id TEXT PRIMARY KEY, name TEXT NOT NULL, color INTEGER NOT NULL, position INTEGER NOT NULL)")
    }

    deinit { sqlite3_close(db) }

    // MARK: 条目

    /// 加入一条。同一列表里已有相同内容时，只把它挪到最前面。
    @discardableResult
    func add(_ clip: Clip, to list: String = Store.history, date: Date = Date()) throws -> Int64 {
        let blob = try write(clip.types)
        let now = date.timeIntervalSince1970
        if let old = try ids("SELECT id FROM items WHERE list=? AND hash=?", [list, clip.hash]).first {
            try run("UPDATE items SET date=?, sort=?, kind=?, text=?, count=?, blob=?, app_id=?, app_name=? WHERE id=?",
                    [now, now, clip.kind.rawValue, clip.text, clip.count, blob, clip.appID, clip.appName, old])
            return old
        }
        try run("INSERT INTO items(list,kind,title,text,app_id,app_name,date,sort,hash,blob,width,height,count) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)",
                [list, clip.kind.rawValue, clip.title, clip.text, clip.appID, clip.appName, now, now, clip.hash, blob,
                 clip.width, clip.height, clip.count])
        return sqlite3_last_insert_rowid(db)
    }

    /// 把一条复制进分类；分类里已有就挪到最前。
    func pin(_ id: Int64, to board: String) throws {
        guard let item = try item(id) else { return }
        let now = Date().timeIntervalSince1970
        if let old = try ids("SELECT id FROM items WHERE list=? AND hash=?", [board, item.hash]).first {
            try run("UPDATE items SET sort=? WHERE id=?", [now, old])
        } else {
            var copy = item
            copy.id = 0; copy.list = board; copy.sort = now
            try insert(copy)
        }
    }

    func moveToFront(_ id: Int64, touchDate: Bool) throws {
        let now = Date().timeIntervalSince1970
        try run(touchDate ? "UPDATE items SET sort=?1, date=?1 WHERE id=?2" : "UPDATE items SET sort=?1 WHERE id=?2", [now, id])
    }

    func items(in list: String, kind: Kind? = nil, matching query: String = "") throws -> [Item] {
        var sql = "SELECT id,list,kind,title,substr(text,1,1500),app_id,app_name,date,sort,hash,blob,width,height,count FROM items WHERE list=?"
        var args: [Any] = [list]
        if let kind { sql += " AND kind=?"; args.append(kind.rawValue) }
        // 空格分开的每个词都要出现
        for word in query.split(whereSeparator: \.isWhitespace) {
            let escaped = word.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_")
            sql += " AND (text LIKE ? ESCAPE '\\' OR title LIKE ? ESCAPE '\\' OR app_name LIKE ? ESCAPE '\\')"
            args += Array(repeating: "%\(escaped)%", count: 3)
        }
        return try rows(sql + " ORDER BY sort DESC, id DESC", args)
    }

    /// 单条，text 是全文
    func item(_ id: Int64) throws -> Item? {
        try rows("SELECT id,list,kind,title,text,app_id,app_name,date,sort,hash,blob,width,height,count FROM items WHERE id=?", [id]).first
    }

    /// 改标题；clip 不为空时连内容一起换掉
    func update(_ id: Int64, title: String, clip: Clip?) throws {
        guard let item = try item(id) else { return }
        guard let clip else { return try run("UPDATE items SET title=? WHERE id=?", [title, id]) }
        let blob = try write(clip.types)
        try transaction {
            // 改完和同列表另一条一样时，只留正在编辑的这条
            try run("DELETE FROM items WHERE list=? AND hash=? AND id<>?", [item.list, clip.hash, id])
            try run("UPDATE items SET title=?, kind=?, text=?, hash=?, blob=?, count=? WHERE id=?",
                    [title, clip.kind.rawValue, clip.text, clip.hash, blob, clip.count, id])
        }
        try collectGarbage()
    }

    func delete(_ id: Int64) throws {
        guard let item = try item(id) else { return }
        try run("DELETE FROM items WHERE id=?", [id])
        trash.append([item])
        if trash.count > 20 { trash.removeFirst() }
        try collectGarbage()
    }

    /// 撤销上一次删除，返回恢复的条目所在列表
    func undoDelete() throws -> String? {
        guard let last = trash.popLast() else { return nil }
        for item in last where try ids("SELECT id FROM items WHERE list=? AND hash=?", [item.list, item.hash]).isEmpty { try insert(item) }
        return last.first?.list
    }

    func clearHistory() throws {
        try run("DELETE FROM items WHERE list=?", [Store.history])
        trash = []
        try collectGarbage()
    }

    // MARK: 保留规则（只管历史，分类里的永久保留）

    private func expired(_ limits: Limits, now: Date) -> (String, [Any]) {
        let cutoff = limits.seconds > 0 ? now.timeIntervalSince1970 - limits.seconds : -1
        return ("list='history' AND (date < ? OR id NOT IN (SELECT id FROM items WHERE list='history' ORDER BY sort DESC, id DESC LIMIT ?))",
                [cutoff, limits.count > 0 ? limits.count : -1])
    }

    func countExpired(_ limits: Limits, now: Date = Date()) throws -> Int {
        let (condition, args) = expired(limits, now: now)
        return Int(try ids("SELECT COUNT(*) FROM items WHERE \(condition)", args).first ?? 0)
    }

    @discardableResult
    func prune(_ limits: Limits, now: Date = Date()) throws -> Int {
        let n = try countExpired(limits, now: now)
        guard n > 0 else { return 0 }
        let (condition, args) = expired(limits, now: now)
        try run("DELETE FROM items WHERE \(condition)", args)
        try collectGarbage()
        return n
    }

    func count(in list: String) throws -> Int { Int(try ids("SELECT COUNT(*) FROM items WHERE list=?", [list]).first ?? 0) }

    // MARK: 分类

    func boards() throws -> [Board] {
        var out: [Board] = []
        try run("SELECT id,name,color FROM boards ORDER BY position, rowid") { s in
            out.append(Board(id: Self.string(s, 0), name: Self.string(s, 1), color: Int(sqlite3_column_int64(s, 2))))
        }
        return out
    }

    /// 按数组顺序整体保存
    func save(_ boards: [Board]) throws {
        try transaction {
            try run("DELETE FROM boards")
            for (i, b) in boards.enumerated() { try run("INSERT INTO boards(id,name,color,position) VALUES(?,?,?,?)", [b.id, b.name, b.color, i]) }
        }
    }

    func deleteBoard(_ id: String) throws {
        try transaction {
            try run("DELETE FROM items WHERE list=?", [id])
            try run("DELETE FROM boards WHERE id=?", [id])
        }
        trash.removeAll { $0.contains { $0.list == id } }
        try collectGarbage()
    }

    // MARK: 原始数据

    func types(of item: Item) -> [String: Data] {
        guard !item.blob.isEmpty, let data = try? Data(contentsOf: blobs.appendingPathComponent(item.blob), options: .mappedIfSafe),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) else { return [:] }
        return plist as? [String: Data] ?? [:]
    }

    private func write(_ types: [String: Data]) throws -> String {
        guard !types.isEmpty else { return "" }
        var hasher = SHA256()
        for key in types.keys.sorted() { hasher.update(data: Data("\(key):\(types[key]!.count):".utf8)); hasher.update(data: types[key]!) }
        let name = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        let url = blobs.appendingPathComponent(name)
        if !FileManager.default.fileExists(atPath: url.path) {
            try PropertyListSerialization.data(fromPropertyList: types, format: .binary, options: 0).write(to: url, options: .atomic)
        }
        return name
    }

    private func collectGarbage() throws {
        var used = Set(trash.joined().map(\.blob))
        try run("SELECT DISTINCT blob FROM items") { used.insert(Self.string($0, 0)) }
        for name in try FileManager.default.contentsOfDirectory(atPath: blobs.path) where !used.contains(name) {
            try FileManager.default.removeItem(at: blobs.appendingPathComponent(name))
        }
    }

    var diskUsage: Int {
        let files = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.fileSizeKey])
        return (files?.allObjects as? [URL] ?? []).reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    // MARK: SQLite

    private func insert(_ i: Item) throws {
        try run("INSERT INTO items(list,kind,title,text,app_id,app_name,date,sort,hash,blob,width,height,count) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)",
                [i.list, i.kind.rawValue, i.title, i.text, i.appID, i.appName, i.date.timeIntervalSince1970, i.sort, i.hash, i.blob, i.width, i.height, i.count])
    }

    private func rows(_ sql: String, _ args: [Any]) throws -> [Item] {
        var out: [Item] = []
        try run(sql, args) { s in
            func int(_ i: Int32) -> Int { Int(sqlite3_column_int64(s, i)) }
            out.append(Item(id: sqlite3_column_int64(s, 0), list: Self.string(s, 1), kind: Kind(rawValue: Self.string(s, 2)) ?? .text,
                            title: Self.string(s, 3), text: Self.string(s, 4), appID: Self.string(s, 5), appName: Self.string(s, 6),
                            date: Date(timeIntervalSince1970: sqlite3_column_double(s, 7)), sort: sqlite3_column_double(s, 8),
                            hash: Self.string(s, 9), blob: Self.string(s, 10), width: int(11), height: int(12), count: int(13)))
        }
        return out
    }

    private func ids(_ sql: String, _ args: [Any]) throws -> [Int64] {
        var out: [Int64] = []
        try run(sql, args) { out.append(sqlite3_column_int64($0, 0)) }
        return out
    }

    private func transaction(_ body: () throws -> Void) throws {
        try run("BEGIN")
        do { try body(); try run("COMMIT") } catch { try? run("ROLLBACK"); throw error }
    }

    private func run(_ sql: String, _ args: [Any] = [], row: (OpaquePointer?) -> Void = { _ in }) throws {
        var s: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &s, nil) == SQLITE_OK else { throw failure() }
        defer { sqlite3_finalize(s) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (i, arg) in args.enumerated() {
            let n = Int32(i + 1)
            switch arg {
            case let v as String: sqlite3_bind_text(s, n, v, Int32(v.utf8.count), transient)
            case let v as Int64: sqlite3_bind_int64(s, n, v)
            case let v as Int: sqlite3_bind_int64(s, n, Int64(v))
            case let v as Double: sqlite3_bind_double(s, n, v)
            default: throw StoreError(message: "不支持的参数类型")
            }
        }
        while true {
            switch sqlite3_step(s) {
            case SQLITE_ROW: row(s)
            case SQLITE_DONE: return
            default: throw failure()
            }
        }
    }

    private func failure() -> StoreError { StoreError(message: "数据库出错：" + String(cString: sqlite3_errmsg(db))) }
    private static func string(_ s: OpaquePointer?, _ i: Int32) -> String { sqlite3_column_text(s, i).map { String(cString: $0) } ?? "" }
}
