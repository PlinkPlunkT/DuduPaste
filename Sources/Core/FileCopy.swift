import Foundation

/// 给复制的文件另存一份。这里只读写磁盘，可以在后台线程跑；哪些有副本由 Store 记
enum FileCopy {
    /// stamp 是所有修改时间的合计，用来看原文件后来有没有变过
    struct Info: Equatable, Sendable { var size: Int64, stamp: Int64 }
    enum Outcome: Equatable, Sendable {
        case saved(Info)
        case same            // 和已有的副本一样
        case gone            // 原文件都不在了
        case refused(Refusal)
    }
    /// 现在没有副本的原因，会记进数据库
    enum Refusal: Int, Error, Sendable {
        case tooBig = 1      // 自己就超过上限
        case evicted = 2     // 存过，后来给新的腾地方，或者被手动清掉了
        case unreadable = 3  // 还没从 iCloud 下载、没有权限读、磁盘满了等
    }

    /// paths 要先排好序。副本放在 folder/序号/文件名，不同目录里的同名文件不会互相覆盖
    static func save(_ paths: [String], to folder: URL, limit: Int64, known: Info?, dataDir: String) -> Outcome {
        let fm = FileManager.default
        let present = paths.enumerated().filter { fm.fileExists(atPath: $0.element) }
        guard !present.isEmpty else { return .gone }
        // 复制的文件夹里包含我们自己的数据目录时，会把自己套进去
        guard !present.contains(where: { dataDir == $0.element || dataDir.hasPrefix($0.element == "/" ? "/" : $0.element + "/") }) else { return .refused(.unreadable) }
        let info: Info
        switch measure(present.map(\.element), limit: limit) {
        case .success(let i): info = i
        case .failure(let why): return .refused(why)
        }
        if info == known { return .same }
        do {
            for (i, path) in present {
                let slot = folder.appendingPathComponent(String(i))
                try fm.createDirectory(at: slot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                // 同一块 APFS 磁盘上是“克隆”：瞬间完成，原文件没改动前也不额外占空间
                try fm.copyItem(atPath: path, toPath: slot.appendingPathComponent((path as NSString).lastPathComponent).path)
            }
            return .saved(info)
        } catch {
            NSLog("DuduPaste: 存副本失败 \(error.localizedDescription)")
            discard(folder)
            return .refused(.unreadable)
        }
    }

    /// 一超过上限就停，不会为了算大小翻完整个大文件夹
    static func measure(_ paths: [String], limit: Int64) -> Result<Info, Refusal> {
        var info = Info(size: 0, stamp: 0)
        func add(_ path: String) -> (bad: Refusal?, folder: Bool) {
            var s = stat()
            guard lstat(path, &s) == 0 else { return (nil, false) }
            guard s.st_flags & UInt32(SF_DATALESS) == 0 else { return (.unreadable, false) }      // 只在 iCloud 上，复制会触发下载
            let type = s.st_mode & S_IFMT
            if type == S_IFREG { info.size += Int64(s.st_size) }
            info.stamp &+= Int64(s.st_mtimespec.tv_sec) &* 1_000_000_000 &+ Int64(s.st_mtimespec.tv_nsec)
            return (info.size > limit ? .tooBig : nil, type == S_IFDIR)
        }
        for path in paths {
            let top = add(path)
            if let bad = top.bad { return .failure(bad) }
            guard top.folder, let inside = FileManager.default.enumerator(atPath: path) else { continue }
            for case let sub as String in inside { if let bad = add(path + "/" + sub).bad { return .failure(bad) } }
        }
        return .success(info)
    }

    /// 先改名让它立刻失效，再到后台慢慢删
    static func discard(_ url: URL) {
        let doomed = url.deletingLastPathComponent().appendingPathComponent(".trash-" + UUID().uuidString)
        guard rename(url.path, doomed.path) == 0 else { return }
        DispatchQueue.global(qos: .utility).async {
            let fm = FileManager.default
            if (try? fm.removeItem(at: doomed)) != nil { return }
            // 副本保留了原文件的锁定标记和只读权限，解开再删
            for case let sub as String in fm.enumerator(atPath: doomed.path) ?? .init() {
                let path = doomed.path + "/" + sub
                var s = stat()
                guard lstat(path, &s) == 0 else { continue }
                lchflags(path, 0)
                if s.st_mode & S_IFMT == S_IFDIR { chmod(path, 0o700) }
            }
            try? fm.removeItem(at: doomed)
        }
    }
}
