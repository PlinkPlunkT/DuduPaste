import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// 旧系统上的替代外观。自测时设 DUDUPASTE_OLD=1，可以在新系统上看到旧系统的样子
@MainActor enum OldSystem {
    static let forced = ProcessInfo.processInfo.environment["DUDUPASTE_OLD"] != nil
    /// 猫图标 macOS 14 才有，更早的用猫爪
    static var menuIcon: NSImage? {
        (forced ? nil : NSImage(systemSymbolName: "cat.fill", accessibilityDescription: "DuduPaste"))
            ?? NSImage(systemSymbolName: "pawprint.fill", accessibilityDescription: "DuduPaste")
    }
}

/// 浮在别的 app 上面的一块玻璃（呼出条、预览、提示）。macOS 26 起用系统的液态玻璃：通透度跟随系统设置，系统升级后样式也跟着变；更早的系统用毛玻璃
@MainActor func glass(_ content: NSView, radius: CGFloat) -> NSView {
    content.autoresizingMask = [.width, .height]
    if #available(macOS 26, *), !OldSystem.forced {
        let g = NSGlassEffectView()
        g.style = .regular; g.cornerRadius = radius; g.contentView = content
        return g
    }
    return frosted(content, radius: radius)
}

/// 普通毛玻璃：旧系统上代替液态玻璃；设置这类满是文字的窗口也用它，因为液态玻璃会被背景染得太艳，字不好认
@MainActor func frosted(_ content: NSView, radius: CGFloat) -> NSView {
    content.autoresizingMask = [.width, .height]
    let v = NSVisualEffectView()
    // 窗口不在最前面时跟着系统变淡；呼出条从不激活，要一直保持
    v.material = .popover; v.blendingMode = .behindWindow; v.state = radius > 0 ? .active : .followsWindowActiveState
    v.wantsLayer = true; v.layer?.cornerRadius = radius; v.layer?.cornerCurve = .continuous; v.layer?.masksToBounds = true
    // 圆角为 0 是铺满整个窗口的，窗口自己有边
    v.layer?.borderWidth = radius > 0 ? 1 : 0; v.layer?.borderColor = NSColor.gray.withAlphaComponent(0.35).cgColor
    for sub in [TintView(), content] { sub.frame = v.bounds; sub.autoresizingMask = [.width, .height]; v.addSubview(sub) }
    return v
}

/// 垫一层窗口底色，背景再花，文字的对比度也够
private final class TintView: NSView {
    override func draw(_ r: NSRect) { NSColor.windowBackgroundColor.withAlphaComponent(0.72).setFill(); bounds.fill() }
}

/// 屏幕底部的呼出条。它能接键盘，但不会让当前 app 失去激活状态，所以选完能直接粘贴回去。
@MainActor final class PanelController: NSObject, NSWindowDelegate {
    private let shelf: Shelf
    let panel: NSPanel
    private let slider: NSView
    let preview: NSPanel
    private var monitors: [Any] = []
    private var previewLink: AnyCancellable?
    private(set) var isOpen = false
    private var axis: Axis?                       // 触控板一次滑动锁定一个方向
    private var wheelTarget: CGFloat?, wheelStamp = Date.distantPast
    private let inset: CGFloat = 8
    /// 只看文件时多一行后缀，呼出条跟着变高
    var height: CGFloat { ShelfView.height + (shelf.suffixes.isEmpty ? 0 : ShelfView.suffixRow) }
    private var shown: NSRect { NSRect(x: inset, y: inset, width: panel.frame.width - inset * 2, height: height) }
    private var heightLink: AnyCancellable?

    init(_ shelf: Shelf) {
        self.shelf = shelf
        panel = KeyPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        preview = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        let host = NSHostingView(rootView: ShelfView(shelf: shelf, prefs: shelf.prefs))
        host.sizingOptions = []
        slider = glass(host, radius: ShelfView.radius)
        super.init()
        for p in [panel, preview] {
            p.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)      // 盖过程序坞
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false
            p.hidesOnDeactivate = false; p.isReleasedWhenClosed = false; p.animationBehavior = .none
            p.canHide = false        // 设置窗口关掉后 app 会隐藏自己，呼出条不能跟着藏
        }
        panel.title = "DuduPaste"; preview.title = "DuduPaste 预览"
        panel.delegate = self
        let content = NSView()
        content.addSubview(slider)
        panel.contentView = content
        let previewHost = NSHostingView(rootView: PreviewView(shelf: shelf))
        previewHost.sizingOptions = []
        preview.contentView = glass(previewHost, radius: 22)
        preview.hasShadow = true
        previewLink = shelf.$selection.combineLatest(shelf.$previewing).receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.updatePreview() } }
        heightLink = shelf.$suffixes.map(\.isEmpty).removeDuplicates().dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated {
                guard let self, self.isOpen else { return }
                self.animate(0.18, .easeOut) { self.slider.animator().frame = self.shown }
                self.updatePreview()
            } }
    }

    func toggle() { isOpen ? hide() : show() }

    func show() {
        guard !isOpen else { return }
        isOpen = true
        shelf.prepareToShow()
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main ?? NSScreen.screens[0]
        // 窗口固定在屏幕底部，只滑动里面的内容；直接移动窗口的话，下方接了显示器时会滑过去穿帮
        panel.setFrame(NSRect(x: screen.frame.minX, y: screen.frame.minY, width: screen.frame.width, height: ShelfView.height + ShelfView.suffixRow + inset), display: false)
        let shown = shown
        slider.frame = shown.offsetBy(dx: 0, dy: -shown.maxY)
        panel.makeKeyAndOrderFront(nil)
        focusSearch()
        animate(0.24, .easeOut) { self.slider.animator().frame = shown }
        watch()
    }

    func hide() {
        guard isOpen else { return }
        isOpen = false
        shelf.previewing = false; shelf.renaming = nil
        updatePreview()
        monitors.forEach(NSEvent.removeMonitor); monitors = []
        animate(0.16, .easeIn) { self.slider.animator().frame = self.slider.frame.offsetBy(dx: 0, dy: -self.slider.frame.maxY) } done: {
            if !self.isOpen { self.panel.orderOut(nil) }
        }
    }

    /// 粘贴前调用：不等动画，马上把键盘还给原来的 app
    func hideNow() { hide(); panel.orderOut(nil) }

    private func animate(_ t: Double, _ curve: CAMediaTimingFunctionName, _ body: @escaping () -> Void, done: @escaping () -> Void = {}) {
        NSAnimationContext.runAnimationGroup({ c in
            c.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : t
            c.timingFunction = CAMediaTimingFunction(name: curve)
            body()
        }, completionHandler: { MainActor.assumeIsolated(done) })
    }

    func windowDidResignKey(_ n: Notification) {
        DispatchQueue.main.async { if !self.panel.isKeyWindow { self.hide() } }
    }

    private func focusSearch() { if let f = shelf.searchField { panel.makeFirstResponder(f) } }

    private func watch() {
        func add(_ m: Any?) { if let m { monitors.append(m) } }
        add(NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in MainActor.assumeIsolated { self?.hide() } })
        add(NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in MainActor.assumeIsolated { self?.key(e) == true } ? nil : e })
        add(NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in MainActor.assumeIsolated { self?.wheel(e) == true } ? nil : e })
    }

    // MARK: 键盘

    /// 返回 true 表示已处理
    func key(_ e: NSEvent) -> Bool {
        guard e.window === panel else { return false }
        let editor = panel.firstResponder as? NSTextView
        let searching = editor != nil && editor === shelf.searchField?.currentEditor()
        if editor != nil, !searching { return false }                    // 正在给分类改名
        if editor?.hasMarkedText() == true { return false }              // 正在用输入法选字
        if !searching { focusSearch() }

        let flags = e.modifierFlags.intersection([.command, .shift, .option, .control])
        let noQuery = shelf.query.isEmpty
        let id = shelf.selection
        switch (Int(e.keyCode), flags) {
        case (kVK_Escape, _):
            if shelf.previewing { shelf.previewing = false } else if !noQuery { shelf.query = "" } else { hide() }
        case (kVK_LeftArrow, []): shelf.step(-1)
        case (kVK_RightArrow, []): shelf.step(1)
        case (kVK_LeftArrow, .command), (kVK_Tab, .shift), (kVK_UpArrow, []): shelf.stepTab(-1)
        case (kVK_RightArrow, .command), (kVK_Tab, []), (kVK_DownArrow, []): shelf.stepTab(1)
        case (kVK_Home, _): shelf.step(-shelf.items.count)
        case (kVK_End, _): shelf.step(shelf.items.count)
        case (kVK_PageUp, _): shelf.step(-6)
        case (kVK_PageDown, _): shelf.step(6)
        case (kVK_Return, []), (kVK_ANSI_KeypadEnter, []): if let id { shelf.paste(id) }
        case (kVK_Return, .shift): if let id { shelf.paste(id, plain: true) }
        case (kVK_Space, []) where noQuery || shelf.previewing: if id != nil { shelf.previewing.toggle() }
        case (kVK_Delete, []) where noQuery, (kVK_ForwardDelete, []) where noQuery, (kVK_Delete, .command) where noQuery: if let id { shelf.delete(id) }
        case (_, .command):
            switch e.charactersIgnoringModifiers?.lowercased() ?? "" {
            case let n where Int(n).map({ (1...9).contains($0) }) == true:
                let i = Int(n)! - 1
                if shelf.items.indices.contains(i) { shelf.paste(shelf.items[i].id) }
            case "c" where editor?.selectedRange().length ?? 0 == 0: if let id { shelf.copy(id) }
            case "z" where noQuery: shelf.undo()
            case "e": if let item = shelf.selected { shelf.openEditor(item, item.list) }
            case "n": shelf.openEditor(nil, shelf.board?.id ?? shelf.boards.first?.id ?? "")
            case ",": shelf.openSettings()
            case "w", "q": hide()                                    // 别让 ⌘Q 把工具本身退掉
            default: return false
            }
        default: return false
        }
        return true
    }

    // MARK: 滚轮：上下滚也能左右翻

    private func wheel(_ e: NSEvent) -> Bool { e.window === panel && turn(e, at: e.locationInWindow) }

    func turn(_ e: NSEvent, at point: NSPoint) -> Bool {
        guard let scroll = scrollView(at: point), let doc = scroll.documentView else { return false }
        let clip = scroll.contentView
        let limit = max(0, doc.frame.width - clip.bounds.width)
        let dx = e.scrollingDeltaX, dy = e.scrollingDeltaY

        if e.hasPreciseScrollingDeltas {
            if e.phase == .began || e.phase == .mayBegin { axis = nil }
            if axis == nil, dx != 0 || dy != 0 { axis = abs(dy) > abs(dx) ? .vertical : .horizontal }
            guard axis == .vertical else { return false }
            clip.setBoundsOrigin(NSPoint(x: max(0, min(limit, clip.bounds.minX - dy)), y: clip.bounds.minY))
            scroll.reflectScrolledClipView(clip)
            return true
        }
        let d = abs(dy) >= abs(dx) ? dy : dx
        guard d != 0 else { return true }
        // 一格滚半张卡片，滚得快就走得远；连续滚动时在上次的目标上累加
        let base = Date().timeIntervalSince(wheelStamp) < 0.25 ? wheelTarget ?? clip.bounds.minX : clip.bounds.minX
        let target = max(0, min(limit, base - (d > 0 ? 1 : -1) * max(1, min(8, abs(d))) * 129))
        wheelTarget = target; wheelStamp = Date()
        animate(0.22, .easeOut) {
            clip.animator().setBoundsOrigin(NSPoint(x: target, y: clip.bounds.minY))
            scroll.reflectScrolledClipView(clip)
        }
        return true
    }

    private func scrollView(at point: NSPoint) -> NSScrollView? {
        var v = panel.contentView?.hitTest(point)
        while let view = v { if let s = view as? NSScrollView { return s }; v = view.superview }
        // 命中的可能是 SwiftUI 的覆盖层，再按位置找
        func find(_ view: NSView) -> NSScrollView? {
            if let s = view as? NSScrollView, s.convert(s.bounds, to: nil).contains(point) { return s }
            for sub in view.subviews { if let s = find(sub) { return s } }
            return nil
        }
        return panel.contentView.flatMap(find)
    }

    // MARK: 预览

    private func updatePreview() {
        guard isOpen, shelf.previewing, let item = shelf.selected else { preview.orderOut(nil); return }
        let screen = NSRect(x: panel.frame.minX, y: panel.frame.minY, width: panel.frame.width, height: inset + height)      // 呼出条占的地方
        let size = PreviewView.size(for: item, max: NSSize(width: min(900, screen.width - 40), height: (panel.screen?.visibleFrame.height ?? 900) - screen.height - 30))
        let origin = NSPoint(x: screen.midX - size.width / 2, y: screen.maxY + 10)
        preview.setFrame(NSRect(origin: origin, size: size), display: true)
        preview.orderFront(nil)
    }
}
