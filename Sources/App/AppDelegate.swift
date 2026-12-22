import AppKit
import SwiftUI

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private(set) var shelf: Shelf!, prefs: Prefs!, panel: PanelController!, watcher: Watcher!
    private let hotKey = HotKey()
    private(set) var status: NSStatusItem!
    private(set) var settings: NSWindow?, editor: NSWindow?
    private var toastPanel: NSPanel?, toastID = 0
    private var hourly: Timer?
    private let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
    var askAccess: () -> Void = Access.request

    func applicationDidFinishLaunching(_ n: Notification) {
        // 自测用：DUDUPASTE_TEST=目录 时，数据、设置、剪贴板都用单独的一份
        let test = ProcessInfo.processInfo.environment["DUDUPASTE_TEST"]
        let dir = test.map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("DuduPaste")
        let store: Store
        do { store = try Store(dir: dir) } catch {
            NSApp.activate(ignoringOtherApps: true)
            let a = NSAlert(); a.messageText = "DuduPaste 打不开数据"; a.informativeText = "\(error.localizedDescription)\n\(dir.path)"; a.runModal()
            return NSApp.terminate(nil)
        }
        prefs = Prefs(test == nil ? .standard : UserDefaults(suiteName: "app.dudupaste.test")!)
        shelf = Shelf(store: store, prefs: prefs, pasteboard: test == nil ? .general : NSPasteboard(name: .init("app.dudupaste.test")))
        if !prefs.launchedBefore {
            shelf.attempt { try store.save(["常用内容", "实用链接", "AI"].enumerated().map { Board(id: UUID().uuidString, name: $1, color: $0) }) }
            shelf.reload()
        }
        panel = PanelController(shelf)
        shelf.close = { [unowned self] in panel.hideNow() }
        shelf.pasteIntoFrontApp = { [unowned self] in pasteIntoFrontApp() }
        shelf.openSettings = { [unowned self] in showSettings() }
        shelf.openEditor = { [unowned self] in showEditor($0, list: $1) }
        shelf.toast = { [unowned self] in toast($0) }
        watcher = Watcher(shelf)
        shelf.prune()
        hourly = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.shelf.prune() } }

        hotKey.action = { [unowned self] in panel.toggle() }
        NSApp.mainMenu = mainMenu()
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = OldSystem.menuIcon
        status.menu = NSMenu(); status.menu?.delegate = self
        if !hotKey.set(prefs.shortcut) { toast("快捷键 \(prefs.shortcut.label) 注册失败，请在设置里换一个") }
        if !prefs.launchedBefore { prefs.launchedBefore = true; showSettings() }
    }

    /// 从启动台或聚焦再次打开时，直接呼出
    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows: Bool) -> Bool { panel?.show(); return false }

    // MARK: 粘贴

    private func pasteIntoFrontApp() {
        guard prefs.autoPaste else { return toast("已复制，按 ⌘V 粘贴") }
        guard AXIsProcessTrusted() else {
            toast("已复制，按 ⌘V 粘贴。开启“辅助功能”权限后可以自动粘贴")
            // 每个版本只主动问一次；更新后签名变了，之前的授权会失效，所以要再问
            if prefs.accessAskedVersion != version { prefs.accessAskedVersion = version; askAccess() }
            return
        }
        // 等键盘焦点回到原来的窗口，并等用户松开呼出时按住的修饰键
        func send(_ tries: Int) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                let held = CGEventSource.flagsState(.combinedSessionState).intersection([.maskShift, .maskAlternate, .maskControl])
                if !held.isEmpty, tries < 15 { return send(tries + 1) }
                let source = CGEventSource(stateID: .combinedSessionState)
                for down in [true, false] {
                    let e = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: down)
                    e?.flags = .maskCommand
                    e?.post(tap: .cghidEventTap)
                }
            }
        }
        send(0)
    }

    // MARK: 菜单

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector) { menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self }
        add("打开剪贴板（\(prefs.shortcut.label)）", #selector(openShelf))
        add(prefs.paused ? "继续记录" : "暂停记录", #selector(togglePause))
        menu.addItem(.separator())
        add("设置…", #selector(showSettings))
        add("退出 DuduPaste", #selector(quit))
    }
    @objc private func openShelf() { panel.show() }
    @objc private func togglePause() { prefs.paused.toggle() }
    @objc private func quit() { NSApp.terminate(nil) }

    /// 没有菜单栏也要有主菜单，否则输入框里的 ⌘C ⌘V ⌘Z 不起作用
    private func mainMenu() -> NSMenu {
        let main = NSMenu()
        func sub(_ title: String, _ items: [(String, Selector, String)]) {
            let m = NSMenu(title: title)
            for (t, a, k) in items { m.addItem(withTitle: t, action: a, keyEquivalent: k) }
            main.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = m
        }
        sub("DuduPaste", [("关闭窗口", #selector(NSWindow.performClose(_:)), "w"), ("退出 DuduPaste", #selector(NSApplication.terminate(_:)), "q")])
        sub("编辑", [("撤销", Selector(("undo:")), "z"), ("重做", Selector(("redo:")), "Z"), ("剪切", #selector(NSText.cut(_:)), "x"), ("拷贝", #selector(NSText.copy(_:)), "c"),
                   ("粘贴", #selector(NSText.paste(_:)), "v"), ("全选", #selector(NSText.selectAll(_:)), "a")])
        return main
    }

    // MARK: 窗口

    private func window(_ title: String, _ view: some View, resizable: Bool = false) -> NSWindow {
        let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        if resizable { w.styleMask.insert(.resizable) }
        w.title = title
        // 毛玻璃铺满整个窗口，包括标题栏；内容只放在标题栏下面，滚动时不会和标题叠在一起
        w.titlebarAppearsTransparent = true; w.isOpaque = false; w.backgroundColor = .clear
        let host = NSHostingView(rootView: view), body = NSView()
        host.translatesAutoresizingMaskIntoConstraints = false
        body.addSubview(host)
        w.contentView = frosted(body, radius: 0)
        NSLayoutConstraint.activate([
            host.topAnchor.constraint(equalTo: (w.contentLayoutGuide as! NSLayoutGuide).topAnchor), host.bottomAnchor.constraint(equalTo: body.bottomAnchor),
            host.leadingAnchor.constraint(equalTo: body.leadingAnchor), host.trailingAnchor.constraint(equalTo: body.trailingAnchor),
        ])
        // 接鼠标时系统默认用带白底槽的滚动条，在玻璃上很突兀
        func overlay(_ v: NSView) { (v as? NSScrollView)?.scrollerStyle = .overlay; v.subviews.forEach(overlay) }
        DispatchQueue.main.async { overlay(host) }
        let fit = host.fittingSize
        w.setContentSize(NSSize(width: fit.width, height: fit.height + w.frame.height - w.contentLayoutRect.height))
        w.isReleasedWhenClosed = false
        w.collectionBehavior = .moveToActiveSpace
        w.delegate = self
        w.center()
        // 开在鼠标所在的屏幕上
        if let s = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })?.visibleFrame {
            w.setFrameOrigin(NSPoint(x: s.midX - w.frame.width / 2, y: s.minY + max(0, (s.height - w.frame.height) * 0.6)))
        }
        return w
    }

    @objc private func showSettings() {
        panel.hide()
        if settings == nil { settings = window("DuduPaste 设置", SettingsView(prefs: prefs, shelf: shelf, setHotKey: { [unowned self] in hotKey.set($0) })) }
        front(settings)
    }

    private func showEditor(_ item: Item?, list: String) {
        let full = item.flatMap { i in shelf.attempt { try shelf.store.item(i.id) } ?? nil }
        if item != nil, full == nil { return }
        panel.hide()
        editor?.close()
        editor = window(item == nil ? "新建常用内容" : "编辑", EditorView(shelf: shelf, item: full, list: list) { [unowned self] in editor?.close() }, resizable: true)
        front(editor)
    }

    /// 只在菜单栏的 app 直接请求激活会被系统拒绝，窗口就落在别的 app 后面。
    /// 所以开窗口期间先变成普通 app（程序坞里会有图标，⌘Tab 也能切回来），关掉窗口再变回去
    private func front(_ w: NSWindow?) {
        NSApp.setActivationPolicy(.regular)
        NSApp.unhide(nil)
        w?.orderFrontRegardless()
        // 等菜单或呼出条收起、焦点交还之后再激活，不然会被抢回去
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            guard let w, w.isVisible else { return }
            NSApp.activate(ignoringOtherApps: true)
            w.makeKeyAndOrderFront(nil)
        }
    }

    func windowWillClose(_ n: Notification) {
        let closing = n.object as? NSWindow
        if closing === settings { settings = nil; hotKey.set(prefs.shortcut) }
        if closing === editor { editor = nil }
        // 没有别的窗口了就隐藏自己，把焦点还给原来的 app，不然接着呼出会粘贴到自己身上
        if settings == nil, editor == nil { NSApp.hide(nil); NSApp.setActivationPolicy(.accessory) }
    }

    // MARK: 提示

    private func toast(_ text: String) {
        toastPanel?.orderOut(nil)
        let host = NSHostingView(rootView: Text(text).font(.system(size: 13, weight: .medium)).padding(.horizontal, 18).padding(.vertical, 11).fixedSize())
        let size = host.fittingSize
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.contentView = glass(host, radius: size.height / 2); p.hasShadow = true; p.isOpaque = false; p.backgroundColor = .clear; p.hidesOnDeactivate = false; p.ignoresMouseEvents = true; p.canHide = false
        p.isReleasedWhenClosed = false
        p.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3); p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.screens[0]
        p.setFrame(NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.minY + (panel?.isOpen == true ? panel.height + 20 : 110), width: size.width, height: size.height), display: true)
        p.orderFront(nil)
        toastPanel = p; toastID += 1
        let id = toastID
        // 停 2 秒，再淡出
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            NSAnimationContext.runAnimationGroup { $0.duration = 0.35; p.animator().alphaValue = 0 } completionHandler: { [weak self] in
                MainActor.assumeIsolated { p.orderOut(nil); if self?.toastID == id { self?.toastPanel = nil } }
            }
        }
    }
}
