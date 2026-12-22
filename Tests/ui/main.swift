// 界面自测：在进程内模拟按键、滚轮，截自己的窗口。数据、设置、剪贴板都是单独的一份。./test-ui.sh 运行
import AppKit
import Carbon.HIToolbox

let out = URL(fileURLWithPath: CommandLine.arguments[1])
var failures = 0, interruptions = 0
/// 测试自己发出的按键（按时间戳认），其余的都是有人在打字
@MainActor var sentKeys: Set<TimeInterval> = []
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    print(ok ? "  通过" : "✗ 失败 (第 \(line) 行)", what)
    if !ok { failures += 1 }
}

@MainActor func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }

/// 只截自己的窗口，不需要录屏权限
@MainActor func shot(_ name: String, _ w: NSWindow?) {
    typealias Fn = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    guard let w, w.windowNumber > 0, let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return print("  没有窗口可截：\(name)") }
    guard let image = unsafeBitCast(f, to: Fn.self)(.null, 8, UInt32(w.windowNumber), 1)?.takeRetainedValue() else { return print("  截图失败：\(name)") }
    try! NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name + ".png"))
}

/// 说明文档的截图用素净一点的背景
var calmBackdrop = false

/// 花哨的背景窗口，垫在呼出条下面
@MainActor func backdrop(_ screen: NSScreen) -> NSWindow {
    final class Art: NSView {
        override func draw(_ r: NSRect) {
            if calmBackdrop {
                let colors = [NSColor(srgbRed: 0.11, green: 0.16, blue: 0.42, alpha: 1), NSColor(srgbRed: 0.36, green: 0.29, blue: 0.77, alpha: 1),
                              NSColor(srgbRed: 0.78, green: 0.42, blue: 0.71, alpha: 1), NSColor(srgbRed: 0.95, green: 0.64, blue: 0.47, alpha: 1)]
                NSGradient(colors: colors)!.draw(in: bounds, angle: 20)
                return
            }
            NSGradient(colors: [.systemPink, .systemOrange, .systemYellow, .systemTeal, .systemBlue, .systemPurple])!.draw(in: bounds, angle: 12)
            for i in 0..<14 { (i % 2 == 0 ? NSColor.white : .black).withAlphaComponent(0.8).setFill(); NSBezierPath(ovalIn: NSRect(x: CGFloat(i) * 145, y: CGFloat(i * 97 % 260), width: 90, height: 90)).fill() }
            for i in 0..<18 { ("背景里的文字 Background text " as NSString).draw(at: NSPoint(x: CGFloat(i % 3) * 650 + 30, y: CGFloat(i) * 24), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 20), .foregroundColor: NSColor.black]) }
        }
    }
    let w = NSPanel(contentRect: NSRect(x: screen.frame.minX, y: screen.frame.minY, width: screen.frame.width, height: 440), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    w.contentView = Art(); w.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1); w.canHide = false; w.hidesOnDeactivate = false; w.isReleasedWhenClosed = false
    w.ignoresMouseEvents = true
    return w
}

/// 连同垫在下面的背景一起，按屏幕上实际合成的样子截（只截这两个窗口的话，毛玻璃会变成纯色）。范围不超出背景窗口，拍不到别的内容
@MainActor func shot(_ name: String, over back: NSWindow, _ w: NSWindow) {
    typealias Fn = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    guard w.windowNumber > 0, back.isVisible, let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return print("  没有窗口可截：\(name)") }
    let b = back.frame, area = CGRect(x: b.minX, y: NSScreen.screens[0].frame.height - b.maxY, width: b.width, height: b.height)
    guard let image = unsafeBitCast(f, to: Fn.self)(area, 4 | 8, UInt32(w.windowNumber), 0)?.takeRetainedValue() else { return print("  截图失败：\(name)") }
    try! NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name + ".png"))
}

/// 屏幕上最靠前的普通窗口是不是它（只读窗口顺序，不需要权限）
@MainActor func isFrontmost(_ w: NSWindow?) -> Bool {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    let first = list.first { $0[kCGWindowLayer as String] as? Int == 0 }
    if w == nil || first?[kCGWindowNumber as String] as? Int != w?.windowNumber { print("    最前面的是：\(first?[kCGWindowOwnerName as String] ?? "-")，自己激活：\(NSApp.isActive)") }
    return w != nil && first?[kCGWindowNumber as String] as? Int == w?.windowNumber
}

@MainActor func press(_ code: Int, _ chars: String = "", _ flags: NSEvent.ModifierFlags = [], in w: NSWindow) async {
    for type in [NSEvent.EventType.keyDown, .keyUp] {
        let time = ProcessInfo.processInfo.systemUptime; sentKeys.insert(time)
        NSApp.postEvent(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: time, windowNumber: w.windowNumber,
                                         context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: UInt16(code))!, atStart: false)
    }
    await wait(0.12)
}

@MainActor func run(_ app: AppDelegate) async {
    let shelf = app.shelf!, panel = app.panel!, w = panel.panel
    func position() -> Int { shelf.items.firstIndex { $0.id == shelf.selection } ?? -1 }
    func scroll(_ v: NSView?) -> NSScrollView? {
        guard let v else { return nil }
        if let s = v as? NSScrollView, s.frame.height > 200 { return s }
        for sub in v.subviews { if let s = scroll(sub) { return s } }
        return nil
    }
    func front() -> String { NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "" }
    let me = ProcessInfo.processInfo.processIdentifier
    // 测试期间有人点鼠标或切换 app，呼出条会按设计收起。记下来，免得误以为是 bug
    let began = Date()
    func note(_ what: String) { interruptions += 1; print(String(format: "    [%.1fs] ", Date().timeIntervalSince(began)) + what) }
    let clicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { _ in MainActor.assumeIsolated { note("有人在别处点了鼠标") } }
    // 别人打的字不能进搜索框，不然后面全乱
    let typing = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
        let ours = MainActor.assumeIsolated { sentKeys.contains { abs($0 - e.timestamp) < 0.0005 } || { note("有人按了键盘，已拦下"); return false }() }
        return ours ? e : nil
    }
    let switches = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { n in
        let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        MainActor.assumeIsolated {
            if panel.isOpen, a?.processIdentifier != me { note("呼出条开着时，有人切换到了 \(a?.localizedName ?? "-")") }
            else { print(String(format: "    [%.1fs] 前台变成 ", Date().timeIntervalSince(began)) + (a?.localizedName ?? "-")) }
        }
    }
    let resigns = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: w, queue: .main) { _ in
        MainActor.assumeIsolated { print(String(format: "    [%.1fs] 呼出条失去键盘，仍开着：", Date().timeIntervalSince(began)) + "\(panel.isOpen)") }
    }
    defer { [clicks, typing].compactMap { $0 }.forEach(NSEvent.removeMonitor); NSWorkspace.shared.notificationCenter.removeObserver(switches); NotificationCenter.default.removeObserver(resigns) }
    app.settings?.close(); await wait(0.4)
    check(app.status?.button?.image != nil, OldSystem.forced ? "菜单栏的猫爪图标（旧系统）" : "菜单栏的猫图标")
    check(!NSApp.isActive && NSWorkspace.shared.frontmostApplication?.processIdentifier != me, "关掉设置窗口后，焦点还给原来的 app")
    let previous = front()

    // 样本
    let now = Date()
    func add(_ clip: Clip, _ id: String, _ name: String, _ age: Double) {
        var c = Capture.finish(clip)!; c.appID = id; c.appName = name
        try! shelf.store.add(c, date: now - age)
    }
    func text(_ s: String) -> Clip { Clip(kind: .text, text: s) }
    for i in 0..<60 { add(text("更早的记录 \(i)"), "com.apple.Notes", "备忘录", 86400 * 2 + Double(i) * 7200) }
    add(text("138 0000 0000"), "com.anthropic.claudefordesktop", "Claude", 20)
    add(text("1、会议改到周四下午三点，地点不变。\n2、请提前把方案发到群里，大家先看一遍再讨论。\n3、需要准备的材料：预算表、时间表、人员名单。\n4、如果有冲突，今天下班前告诉我。\n5、线上参加的同学提前十分钟进会议室调试设备。\n6、会后整理一份纪要，周五中午之前发出来。\n7、下次例会暂定月底，具体时间再通知。"), "com.tencent.xinWeChat", "微信", 300)
    add(Clip(kind: .image, types: ["public.png": try! Data(contentsOf: out.appendingPathComponent("sample.png"))]), "com.apple.Safari", "Safari", 3700)
    add(text("https://developer.apple.com/documentation/appkit/nspasteboard"), "com.google.Chrome", "Chrome", 7300)
    add(Clip(kind: .file, text: "/System/Applications/Calculator.app", count: 1), "com.apple.finder", "访达", 9000)
    add(text("#2F8CFF"), "com.microsoft.VSCode", "Code", 20000)
    add(text("oo.example.xyz"), "com.microsoft.rdc.macos", "Windows App", 40000)
    shelf.reload()

    add(Clip(kind: .file, text: "/bin/ls\n/tmp/已经删掉的.txt", count: 2), "com.apple.finder", "访达", 9500)
    add(Clip(kind: .file, text: "/tmp/已经删掉的.pdf", count: 1), "com.apple.finder", "访达", 9600)
    shelf.reload()
    let back = backdrop(NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.screens[0])

    print("呼出")
    back.orderFront(nil); panel.show(); await wait(0.6)
    shot("1-history", w); shot("0-glass-dark", over: back, w)
    calmBackdrop = true; back.contentView?.needsDisplay = true; await wait(0.2); shot("screenshot", over: back, w); calmBackdrop = false; back.contentView?.needsDisplay = true; back.orderOut(nil)
    check(panel.isOpen && w.isKeyWindow && front() == previous, "呼出条接管键盘，前台仍是原来的 app")
    check(w.frame.width == w.screen?.frame.width && w.frame.minY == w.screen?.frame.minY, "贴着屏幕底部、和屏幕一样宽")
    check(position() == 0, "默认选中最新一条")

    print("键盘和滚轮")
    for _ in 0..<3 { await press(kVK_RightArrow, in: w) }
    check(position() == 3, "→ 选下一张")
    await press(kVK_LeftArrow, in: w); check(position() == 2, "← 选上一张")
    let clip = scroll(w.contentView)?.contentView
    let x0 = clip?.bounds.minX ?? -1
    func wheel(_ dy: Int32, _ unit: CGScrollEventUnit = .line) {
        let e = CGEvent(scrollWheelEvent2Source: nil, units: unit, wheelCount: 1, wheel1: dy, wheel2: 0, wheel3: 0)!
        e.location = CGPoint(x: w.frame.midX, y: NSScreen.screens[0].frame.maxY - (w.frame.minY + 120))
        // 从 CGEvent 造出来的事件没有窗口，直接交给处理函数
        _ = panel.turn(NSEvent(cgEvent: e)!, at: NSPoint(x: w.frame.width / 2, y: 120))
    }
    for _ in 0..<6 { wheel(-1); await wait(0.05) }
    await wait(0.5)
    let x1 = clip?.bounds.minX ?? -1
    check(x1 > x0 + 500, "滚轮向下 → 往右翻（\(Int(x0)) → \(Int(x1))）")
    shot("2-scrolled", w)
    for _ in 0..<20 { wheel(2); await wait(0.02) }
    await wait(0.4); check(clip?.bounds.minX == 0, "滚回最左边不会越界")
    await press(kVK_End, in: w); await wait(0.5)
    check(position() == shelf.items.count - 1 && (clip?.bounds.minX ?? 0) > 5000, "End 跳到最后一张，列表跟着滚")
    await press(kVK_Home, in: w); await wait(0.4); check(position() == 0, "Home 回到第一张")

    print("预览")
    await press(kVK_RightArrow, in: w); await press(kVK_Space, " ", in: w); await wait(0.3)
    check(panel.preview.isVisible, "空格打开预览"); back.setContentSize(NSSize(width: back.frame.width, height: 900)); back.orderFront(nil); await wait(0.2); shot("3-preview-text", over: back, panel.preview); back.orderOut(nil); back.setContentSize(NSSize(width: back.frame.width, height: 440))
    await press(kVK_RightArrow, in: w); await wait(0.6); shot("4-preview-image", panel.preview)
    await press(kVK_Escape, in: w); check(!panel.preview.isVisible && panel.isOpen, "Esc 先关预览，不关呼出条")

    print("搜索")
    let editor = shelf.searchField?.currentEditor() as? NSTextView
    check(editor != nil && w.firstResponder === editor, "不用点，直接就能打字搜索")
    editor?.setMarkedText("hui'yi", selectedRange: NSRange(location: 6, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0)); await wait(0.1)
    check(shelf.query.isEmpty, "拼音没选字前不搜索")
    let arrow = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil,
                                 characters: "\u{F703}", charactersIgnoringModifiers: "\u{F703}", isARepeat: false, keyCode: UInt16(kVK_RightArrow))!
    check(!panel.key(arrow), "选字时方向键留给输入法")
    editor?.insertText("会议", replacementRange: NSRange(location: NSNotFound, length: 0)); await wait(0.4)
    check(shelf.query == "会议" && shelf.items.count == 1, "搜到 1 条"); shot("5-search", w)
    await press(kVK_Escape, in: w); await wait(0.2); check(shelf.query.isEmpty && shelf.items.count > 60 && panel.isOpen, "Esc 先清空搜索")
    shelf.show(filter: .link); await wait(0.2); check(shelf.items.map(\.kind) == [.link], "只看链接"); shot("6-filter", w); shelf.show(filter: .link)

    print("文件后缀")
    let bar = w.contentView!.subviews[0]
    check(shelf.suffixes.isEmpty && bar.frame.height == ShelfView.height, "平时没有后缀这一行")
    shelf.show(filter: .file); await wait(0.5)
    check(shelf.suffixes.map(\.id) == ["APP", "PDF", "TXT", "无后缀"] && shelf.items.count == 3, "只看文件时列出后缀：\(shelf.suffixes.map { "\($0.id) \($0.count)" })")
    check(bar.frame.height == ShelfView.height + ShelfView.suffixRow && bar.frame.maxY <= w.frame.height, "呼出条长高一行")
    back.orderFront(nil); await wait(0.2); shot("c-suffix", over: back, w); back.orderOut(nil)
    shelf.show(suffix: "PDF"); await wait(0.2); check(shelf.items.count == 1 && shelf.items[0].text.hasSuffix(".pdf"), "只看 PDF"); shot("c-suffix-pdf", w)
    shelf.show(suffix: "TXT"); check(shelf.items.count == 1 && shelf.items[0].count == 2, "一条里有几个文件，按其中一个也能找到")
    shelf.query = "ls"; check(shelf.items.count == 1 && shelf.suffixes.count == 4, "搜索和后缀一起用"); shelf.query = ""
    shelf.show(filter: .file); await wait(0.5); check(shelf.suffixes.isEmpty && shelf.suffix == nil && bar.frame.height == ShelfView.height && shelf.items.count > 60, "取消后变回原样")

    print("分类")
    let board = shelf.boards[0]
    let phone = shelf.items[0].id
    shelf.pin(phone, to: board); shelf.pin(shelf.items[3].id, to: board)
    await press(kVK_RightArrow, "", .command, in: w); await wait(0.3)
    check(shelf.tab == board.id && shelf.items.count == 2, "⌘→ 切到“常用内容”，里面 2 条"); shot("7-board", w)
    await press(kVK_Delete, in: w); check(shelf.items.count == 1, "⌫ 删除")
    await press(kVK_ANSI_Z, "z", .command, in: w); check(shelf.items.count == 2, "⌘Z 撤销")
    await press(kVK_Tab, "\t", in: w); await wait(0.2); check(shelf.items.isEmpty, "Tab 切到空分类"); shot("8-empty", w)
    let new = shelf.addBoard(); await wait(0.4)
    check(shelf.renaming == new.id && w.firstResponder is NSTextView && w.firstResponder !== shelf.searchField?.currentEditor(), "新分类直接进入改名")
    shot("9-rename", w)
    (w.firstResponder as? NSTextView)?.selectAll(nil); (w.firstResponder as? NSTextView)?.insertText("工作", replacementRange: NSRange(location: NSNotFound, length: 0))
    await press(kVK_Return, "\r", in: w); await wait(0.2)
    check(shelf.boards.last?.name == "工作" && shelf.renaming == nil && panel.isOpen, "回车保存名字")
    shelf.deleteBoard(new.id); check(shelf.boards.count == 3 && shelf.tab == Store.history, "删除分类后回到历史")

    print("粘贴")
    let pb = shelf.pasteboard
    var asked = 0
    app.askAccess = { asked += 1 }              // 自测时不真的弹系统提示
    await press(kVK_ANSI_4, "4", .command, in: w); await wait(0.3)
    check(pb.string(forType: .string) == "https://developer.apple.com/documentation/appkit/nspasteboard" && !panel.isOpen && !w.isVisible, "⌘4 用第 4 条并收起")
    await wait(0.6); panel.show(); await wait(0.4)
    check(shelf.items[0].kind == .link && shelf.items.count == 69, "用过的挪到最前，不会重复记录")
    await press(kVK_RightArrow, in: w); await press(kVK_Return, "\r", in: w)
    check(pb.string(forType: .string) == "138 0000 0000" && !w.isVisible, "回车粘贴")
    await wait(0.06); check(!NSApp.isActive && !w.isKeyWindow && front() == previous, "发 ⌘V 之前，键盘焦点已经回到原来的 app")

    check(AXIsProcessTrusted() || asked == 1, "没有权限时，粘贴了两次，只弹一次授权提示")

    print("监听剪贴板")
    pb.clearContents(); pb.setString("刚复制的", forType: .string); await wait(0.9)
    check(shelf.items.first?.text == "刚复制的", "新复制的出现在最前")
    app.prefs.paused = true; pb.clearContents(); pb.setString("暂停时的", forType: .string); await wait(0.9); app.prefs.paused = false; await wait(0.6)
    check(shelf.items.first?.text == "刚复制的", "暂停时不记录，恢复后也不补记")

    print("鼠标")
    func click(_ x: CGFloat, _ y: CGFloat, count: Int = 1) async {
        for n in 1...count { for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            NSApp.postEvent(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                                               context: nil, eventNumber: 0, clickCount: n, pressure: 1)!, atStart: false)
            await wait(0.03)
        } }
        await wait(0.5)
    }
    func cardX(_ i: Int) -> CGFloat { 8 + 24 + 118 + CGFloat(i) * 258 }
    panel.show(); await wait(0.5)
    await click(cardX(2), 155); check(position() == 2 && panel.isOpen, "单击选中第 3 张")
    let want = shelf.items[1].text
    await click(cardX(1), 155, count: 2); check(!panel.isOpen && pb.string(forType: .string) == want, "双击粘贴第 2 张")
    NSApp.appearance = NSAppearance(named: .aqua)
    back.orderFront(nil); panel.show(); await wait(0.6); shot("0-glass-light", over: back, w); back.orderOut(nil)
    // “常用内容”标签：居中一排，位置从截图量出
    await click(w.frame.width / 2 + 18, 342 - 30); check(shelf.tab == board.id, "点标签切换分类")
    NSApp.appearance = nil
    await press(kVK_Escape, in: w); await wait(0.3)

    print("窗口")
    panel.show(); await wait(0.4); shelf.openEditor(nil, board.id); await wait(0.6)
    check(!panel.isOpen && app.editor?.isVisible == true, "新建内容窗口"); shot("a-editor", app.editor); app.editor?.close()
    await wait(0.4)
    check(front() == previous, "关掉编辑窗口后回到原来的 app")
    panel.show(); await wait(0.4); shelf.openSettings(); await wait(0.8)
    check(isFrontmost(app.settings) && NSApp.isActive && app.settings?.isKeyWindow == true, "从呼出条打开设置：窗口在最前面")
    shot("b-settings", app.settings)
    back.setContentSize(NSSize(width: back.frame.width, height: 1000)); back.orderFront(nil)
    app.settings?.level = NSWindow.Level(rawValue: back.level.rawValue + 1)
    for (name, look) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
        NSApp.appearance = NSAppearance(named: look); await wait(0.4); shot("b-settings-\(name)", over: back, app.settings!)
    }
    app.prefs.storeFiles = true; await wait(0.2)
    if let s = scroll(app.settings?.contentView), let d = s.documentView { d.scroll(NSPoint(x: 0, y: 330)); await wait(0.3) }
    shot("b-settings-files", over: back, app.settings!)
    app.prefs.storeFiles = false; NSApp.appearance = nil
    back.orderOut(nil); back.setContentSize(NSSize(width: back.frame.width, height: 440))
    app.settings?.close(); await wait(0.5)
    let menu = NSMenu(); app.menuNeedsUpdate(menu)
    let item = menu.items.first { $0.title == "设置…" }!
    NSApp.sendAction(item.action!, to: item.target, from: item); await wait(0.8)
    check(isFrontmost(app.settings) && NSApp.isActive && app.settings?.isKeyWindow == true, "从菜单栏图标打开设置：窗口在最前面")
    app.settings?.close(); await wait(0.5)
    check(front() == previous && NSApp.activationPolicy() == .accessory, "关掉设置后回到原来的 app，程序坞里不留图标")
    panel.show(); await wait(0.3); await press(kVK_Escape, in: w); await wait(0.4); check(!w.isVisible, "Esc 收起")

    print("存副本")
    app.prefs.storeFiles = true
    let note = shelf.store.dir.appendingPathComponent("合同.docx"); try! Data("内容".utf8).write(to: note)
    pb.clearContents(); pb.writeObjects([note as NSURL]); await wait(1.2)
    let kept = shelf.items[0]
    check(kept.kind == .file && shelf.store.copies[kept.hash]?.size == 6, "复制文件后，后台存好副本")
    try! FileManager.default.removeItem(at: note)
    panel.show(); await wait(0.5); shot("d-copy", w)
    await press(kVK_Return, "\r", in: w)
    let pasted = (pb.readObjects(forClasses: [NSURL.self]) as? [URL])?.first
    check(pasted?.lastPathComponent == "合同.docx" && pasted?.path.hasPrefix(shelf.store.files.path) == true && pasted.flatMap { try? Data(contentsOf: $0) } == Data("内容".utf8), "原文件删掉后，粘贴的是副本")
    var said: [String] = []
    let speak = shelf.toast; shelf.toast = { said.append($0); speak($0) }
    app.prefs.fileLimitValue = 1; app.prefs.fileLimitUnit = .mb
    let films = ["影片.mov", "影片2.mov"].map { shelf.store.dir.appendingPathComponent($0) }
    for (i, f) in films.enumerated() { try! Data(repeating: UInt8(i), count: 1_500_000 - i * 700_000).write(to: f) }
    let clock = Date()
    pb.clearContents(); pb.writeObjects([films[0] as NSURL])
    while said.isEmpty, Date().timeIntervalSince(clock) < 3 { await wait(0.05) }
    let shown = Date(), bubble = NSApp.windows.first { $0.isVisible && $0.ignoresMouseEvents && $0.frame.height < 60 }
    func at(_ s: Double) async { await wait(max(0, s - Date().timeIntervalSince(shown))) }
    check(said == ["此文件超出设定上限，DuduPaste 不保存此副本！"] && bubble != nil && shelf.store.uncopied[shelf.items[0].hash] == .tooBig, "复制的文件超过上限：弹出提示，不存副本：\(said)")
    await at(0.3); shot("f-toast", bubble)
    await at(1.8); check(bubble?.isVisible == true && bubble?.alphaValue == 1, "提示停留 2 秒")
    await at(2.9); check(bubble?.isVisible == false, "然后淡出消失")
    pb.clearContents(); pb.writeObjects(films as [NSURL]); await wait(1.2)
    check(said.last == "这 2 个文件超出设定上限，DuduPaste 不保存此副本！" && shelf.items[0].count == 2, "几个文件按合计大小算")
    pb.clearContents(); pb.writeObjects([films[1] as NSURL]); await wait(1.2)
    check(said.count == 2 && shelf.store.copies[shelf.items[0].hash]?.size == 800_000, "没超过的照常存，不提示")
    let older = shelf.items[0], third = shelf.store.dir.appendingPathComponent("新的.zip"); try! Data(count: 500_000).write(to: third)
    shelf.pin(older.id, to: shelf.boards.first { $0.id != board.id }!); await wait(0.2); said = []
    pb.clearContents(); pb.writeObjects([third as NSURL]); await wait(1.2)
    check(said.isEmpty && shelf.store.copies[shelf.items[0].hash]?.size == 500_000 && shelf.store.uncopied[older.hash] == .evicted && shelf.store.copiesSize == 500_000, "地方不够时删最老的副本，放进分类的也一样，新的照常存")
    panel.show(); await wait(0.5); shot("g-over", w); panel.hide(); await wait(0.4)
    shelf.toast = speak; app.prefs.fileLimitValue = 2; app.prefs.fileLimitUnit = .gb
    app.prefs.storeFiles = false
    let other = shelf.store.dir.appendingPathComponent("别的.txt"); try! Data("x".utf8).write(to: other)
    pb.clearContents(); pb.writeObjects([other as NSURL]); await wait(1.0)
    check(shelf.items[0].kind == .file && shelf.store.copies[shelf.items[0].hash] == nil, "设成只记录原位置时不存")

    print("一键清理")
    let inBoard = shelf.count(in: board.id)
    panel.show(); await wait(0.4)
    var opened: NSMenu?
    let watch = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { opened = $0.object as? NSMenu }
    await click(w.frame.width - 80, 342 - 30)
    print("    点垃圾桶弹出：\(opened?.items.map(\.title) ?? [])")
    check(opened?.items.first?.title == "清空全部历史（\(shelf.items.count) 条），不能恢复" && shelf.items.count > 60, "点垃圾桶先弹出确认，还没删")
    opened?.cancelTracking(); await wait(0.3); if opened?.items.isEmpty == false { opened?.performActionForItem(at: 0) }
    NotificationCenter.default.removeObserver(watch); await wait(0.4)
    check(shelf.items.isEmpty && shelf.store.copies.isEmpty && inBoard == 2 && shelf.count(in: board.id) == 2, "历史和副本都清空，分类里的还在"); shot("e-cleared", w)
    panel.hide(); await wait(0.3)
}

setvbuf(stdout, nil, _IONBF, 0)        // 崩溃时也能看到跑到哪一步
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    Task { @MainActor in
        await wait(0.8); await run(delegate)
        print(failures == 0 ? "全部通过" : "\(failures) 项失败" + (interruptions > 0 ? "（期间被打断 \(interruptions) 次，请重跑）" : "")); fflush(stdout)
        exit(failures == 0 ? 0 : 1)
    }
    withExtendedLifetime(delegate) { app.run() }
}
