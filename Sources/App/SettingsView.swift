import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @ObservedObject var prefs: Prefs
    @ObservedObject var shelf: Shelf
    let setHotKey: (Shortcut?) -> Bool

    // 保留规则先改草稿，点“应用”才生效：不然输入 100 时刚打出 1，历史就被删光了
    @State private var count = 0
    @State private var keep = 0
    @State private var unit = KeepUnit.day
    @State private var limitCount = true
    @State private var limitTime = true

    @State private var size = 0
    @State private var sizeUnit = SizeUnit.gb
    @State private var confirmCopies = false

    @State private var trusted = AXIsProcessTrusted()
    @State private var login = SMAppService.mainApp.status == .enabled
    @State private var message = ""
    @State private var confirmClear = false
    @State private var usage = ""
    @State private var pasteRunning = false
    private let tick = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section("呼出") {
                LabeledContent("快捷键") { ShortcutRecorder(shortcut: $prefs.shortcut, setHotKey: setHotKey) }
                if pasteRunning {
                    Warning("Paste 正在运行。如果两边快捷键一样，会同时弹出来或者互相抢，退出 Paste 或换一个快捷键即可。")
                }
            }

            Section {
                HStack {
                    Text("最多保存")
                    Spacer()
                    TextField("条数", value: $count, format: .number.grouping(.never)).labelsHidden().multilineTextAlignment(.trailing).textFieldStyle(.roundedBorder).frame(width: 80).disabled(!limitCount)
                    Text("条")
                    Toggle("限制条数", isOn: $limitCount).labelsHidden()
                }
                HStack {
                    Text("最长保存")
                    Spacer()
                    TextField("时长", value: $keep, format: .number.grouping(.never)).labelsHidden().multilineTextAlignment(.trailing).textFieldStyle(.roundedBorder).frame(width: 80).disabled(!limitTime)
                    Picker("单位", selection: $unit) { ForEach(KeepUnit.allCases) { Text($0.name).tag($0) } }.labelsHidden().fixedSize().disabled(!limitTime)
                    Toggle("限制时长", isOn: $limitTime).labelsHidden()
                }
                if changed {
                    let n = shelf.attempt { try shelf.store.countExpired(draft) } ?? 0
                    HStack {
                        if n > 0 { Warning("应用后会删除 \(n) 条旧记录") } else { Text("不会删除现有记录").foregroundStyle(Color.note) }
                        Spacer()
                        Button("还原", action: load)
                        Button("应用", action: apply).buttonStyle(.borderedProminent).disabled(!valid)
                    }
                }
            } header: { Text("历史保存多少") } footer: { Text("关掉开关就是不限。放进分类的常用内容不受影响，会一直保留。").foregroundStyle(Color.note) }

            Section {
                Picker("复制文件时", selection: $prefs.storeFiles) {
                    Text("只记录原位置").tag(false)
                    Text("另存一份副本").tag(true)
                }
                if prefs.storeFiles || !shelf.store.copies.isEmpty {
                    HStack {
                        Text("副本最多占")
                        Spacer()
                        TextField("大小", value: $size, format: .number.grouping(.never)).labelsHidden().multilineTextAlignment(.trailing).textFieldStyle(.roundedBorder).frame(width: 80)
                        Picker("单位", selection: $sizeUnit) { ForEach(SizeUnit.allCases) { Text($0.name).tag($0) } }.labelsHidden().fixedSize()
                    }
                    if size != prefs.fileLimitValue || sizeUnit != prefs.fileLimitUnit {
                        let n = shelf.attempt { try shelf.store.copiesOver(sizeUnit.bytes(size)).count } ?? 0
                        HStack {
                            if n > 0 { Warning("应用后会清掉最久没用的 \(n) 份副本，记录保留") } else { Text("不会清掉现有副本").foregroundStyle(Color.note) }
                            Spacer()
                            Button("还原", action: loadSize)
                            Button("应用") { prefs.fileLimitValue = size; prefs.fileLimitUnit = sizeUnit; shelf.prune() }.buttonStyle(.borderedProminent).disabled(size < 1)
                        }
                    }
                    HStack {
                        Text("已存 \(fileSize(shelf.store.copiesSize))")
                        Spacer()
                        Button("打开目录") { NSWorkspace.shared.open(shelf.store.files) }
                        Button("清空副本…", role: .destructive) { confirmCopies = true }.disabled(shelf.store.copies.isEmpty)
                    }
                    .confirmationDialog("清空全部文件副本？", isPresented: $confirmCopies) {
                        Button("清空副本", role: .destructive) { shelf.clearCopies(); refresh() }
                    } message: { Text("不能恢复。记录会保留，之后只能从原位置粘贴，分类里的文件也一样。") }
                }
            } header: { Text("复制的文件") } footer: {
                Text(prefs.storeFiles ? "从现在起复制的文件会存一份，原文件删掉后也能粘贴。超过上限时，就从最久没用的开始删副本，分类里的也算在内，那条记录变成仅记录复制记录。文件本身超过上限就不存副本，只留复制记录，并弹出提示。"
                                      : "不占空间。原文件删掉或移走后，就不能再粘贴。").foregroundStyle(Color.note)
            }

            Section("粘贴") {
                Toggle("选中后直接粘贴到当前 app", isOn: $prefs.autoPaste)
                if prefs.autoPaste, !trusted {
                    HStack {
                        Warning("需要“辅助功能”权限，没开时只会复制，要自己按 ⌘V")
                        Spacer()
                        Button("去开启", action: Access.request)
                    }
                }
                Toggle("总是粘贴为纯文本（去掉字体、颜色）", isOn: $prefs.plainText)
            }

            Section {
                ForEach(prefs.excluded.filter(Apps.installed), id: \.self) { id in
                    HStack {
                        Image(nsImage: Apps.look(id).icon).resizable().scaledToFit().frame(width: 20, height: 20)
                        Text(Apps.name(id))
                        Spacer()
                        Button { prefs.excluded.removeAll { $0 == id } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless).accessibilityLabel("移除 \(Apps.name(id))")
                    }
                }
                Button("添加 app…", action: addExcluded)
            } header: { Text("不记录这些 app") } footer: { Text("密码管理器标记为保密的内容，不管从哪个 app 复制都不会记录。").foregroundStyle(Color.note) }

            Section("通用") {
                Toggle("开机自动启动", isOn: Binding(get: { login }, set: setLogin))
                if !message.isEmpty { Warning(message) }
                LabeledContent("占用空间", value: usage)
                HStack {
                    Text("清空剪贴板历史")
                    Spacer()
                    Button("清空…", role: .destructive) { confirmClear = true }
                }
                .confirmationDialog("清空全部剪贴板历史？", isPresented: $confirmClear) {
                    Button("清空", role: .destructive) { shelf.clearHistory(); refresh() }
                } message: { Text("不能恢复，存下来的文件副本也会一起删除。分类里的常用内容会保留。") }
            }
        }
        .formStyle(.grouped).scrollContentBackground(.hidden)      // 露出窗口的玻璃
        .mask {        // 滚到标题栏下面时淡出，不硬切
            VStack(spacing: 0) { LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 12); Color.black }
        }
        .frame(width: 500, height: 640)
        .onAppear { load(); refresh() }
        .onReceive(tick) { _ in refresh() }
    }

    private var draft: Limits { Limits(count: limitCount ? count : 0, seconds: limitTime ? Double(keep) * unit.seconds : 0) }
    private var changed: Bool { draft != prefs.limits }
    private var valid: Bool { (!limitCount || count > 0) && (!limitTime || keep > 0) }

    private func loadSize() { size = prefs.fileLimitValue; sizeUnit = prefs.fileLimitUnit }

    private func load() {
        loadSize()
        limitCount = prefs.maxCount > 0; count = limitCount ? prefs.maxCount : 500
        limitTime = prefs.keepValue > 0; keep = limitTime ? prefs.keepValue : 30
        unit = prefs.keepUnit
    }

    private func apply() {
        prefs.maxCount = limitCount ? count : 0
        prefs.keepValue = limitTime ? keep : 0
        prefs.keepUnit = unit
        shelf.prune(); refresh()
    }

    private func refresh() {
        trusted = AXIsProcessTrusted()
        login = SMAppService.mainApp.status == .enabled
        usage = fileSize(Int64(shelf.store.diskUsage))
        pasteRunning = NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == "com.wiheads.paste" }
    }

    private func setLogin(_ on: Bool) {
        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }; message = "" }
        catch { message = "设置失败：\(error.localizedDescription)" }
        login = SMAppService.mainApp.status == .enabled
    }

    private func addExcluded() {
        let p = NSOpenPanel()
        p.directoryURL = URL(fileURLWithPath: "/Applications"); p.allowedContentTypes = [.applicationBundle]; p.allowsMultipleSelection = true; p.prompt = "添加"
        guard p.runModal() == .OK else { return }
        for id in p.urls.compactMap({ Bundle(url: $0)?.bundleIdentifier }) where !prefs.excluded.contains(id) { prefs.excluded.append(id) }
    }
}

/// 橙色只用在图标上：玻璃下面透上来的颜色说不准，橙色的字常常看不清
private struct Warning: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Label { Text(text) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }.font(.callout)
    }
}

private struct ShortcutRecorder: View {
    @Binding var shortcut: Shortcut
    let setHotKey: (Shortcut?) -> Bool
    @State private var monitor: Any?
    @State private var hint = ""

    var body: some View {
        HStack {
            if !hint.isEmpty { Text(hint).font(.callout).foregroundStyle(Color.note) }
            Button(monitor == nil ? shortcut.label : "按下新的快捷键…") { monitor == nil ? start() : stop() }
            if shortcut != .standard, monitor == nil { Button("恢复默认") { shortcut = .standard; stop() } }
        }
        .onDisappear(perform: stop)
    }

    private func start() {
        _ = setHotKey(nil)                       // 先停用，免得按旧快捷键时弹出来
        hint = "Esc 取消"
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == 53 { stop(); return nil }
            guard let new = Shortcut(e) else { hint = "要带上 ⌘、⌃ 或 ⌥"; return nil }
            shortcut = new; stop()
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        hint = setHotKey(shortcut) ? "" : "这个快捷键注册不了，换一个"
    }
}
