import AppKit

/// 每 0.4 秒看一眼剪贴板有没有变（macOS 没有变化通知）
@MainActor final class Watcher {
    private let shelf: Shelf
    private var seen: Int, retries = 0
    private var timer: Timer?

    init(_ shelf: Shelf) {
        self.shelf = shelf
        seen = shelf.pasteboard.changeCount
        let t = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
        t.tolerance = 0.1
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func check() {
        let pb = shelf.pasteboard
        guard pb.changeCount != seen else { return }
        let change = pb.changeCount
        let app = NSWorkspace.shared.frontmostApplication
        let id = app?.bundleIdentifier ?? ""
        if shelf.prefs.paused || shelf.prefs.excluded.contains(id) { seen = change; retries = 0; return }

        switch Capture.read(pb) {
        case .empty:
            retries += 1
            if retries < 5 { return }                    // 可能还没写完，等下一轮
        case .skip: break
        case .clip(var raw):
            raw.appID = id; raw.appName = app?.localizedName ?? ""
            let date = Date(), clip = raw
            Task { [shelf] in
                guard let done = await Task.detached(operation: { Capture.finish(clip) }).value else { return }
                shelf.attempt {
                    let id = try shelf.store.add(done, date: date)
                    try shelf.store.prune(shelf.prefs.limits)
                    shelf.keepFiles(id)
                }
                shelf.recorded()
            }
        }
        seen = change; retries = 0
    }
}
