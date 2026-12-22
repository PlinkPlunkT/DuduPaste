import AppKit
import Carbon.HIToolbox

enum KeepUnit: String, CaseIterable, Identifiable {
    case hour, day, week, month
    var id: String { rawValue }
    var name: String { switch self { case .hour: "小时"; case .day: "天"; case .week: "周"; case .month: "个月" } }
    var seconds: Double { switch self { case .hour: 3600; case .day: 86400; case .week: 7 * 86400; case .month: 30 * 86400 } }
}

enum SizeUnit: String, CaseIterable, Identifiable {
    case mb, gb
    var id: String { rawValue }
    var name: String { rawValue.uppercased() }
    func bytes(_ n: Int) -> Int64 { Int64(min(Double(max(0, n)) * (self == .mb ? 1e6 : 1e9), 1e18)) }
}

struct Shortcut: Equatable {
    var code: UInt32, modifiers: UInt32      // Carbon 的键码和修饰键
    var label: String

    static let standard = Shortcut(code: UInt32(kVK_ANSI_V), modifiers: UInt32(cmdKey | shiftKey), label: "⇧⌘V")

    init(code: UInt32, modifiers: UInt32, label: String) { (self.code, self.modifiers, self.label) = (code, modifiers, label) }

    /// 按键事件转成快捷键。必须带 ⌘、⌃ 或 ⌥（F1–F19 除外），否则会抢走正常打字。
    init?(_ e: NSEvent) {
        let flags = e.modifierFlags.intersection([.command, .control, .option, .shift])
        let functionKeys: [Int: String] = [kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19"]
        let special: [Int: String] = [kVK_Space: "空格", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓"]
        let code = Int(e.keyCode)
        guard functionKeys[code] != nil || !flags.isDisjoint(with: [.command, .control, .option]) else { return nil }
        guard let key = functionKeys[code] ?? special[code] ?? e.charactersIgnoringModifiers?.uppercased(), !key.isEmpty else { return nil }
        var carbon = 0, text = ""
        for (flag, value, symbol) in [(NSEvent.ModifierFlags.control, controlKey, "⌃"), (.option, optionKey, "⌥"), (.shift, shiftKey, "⇧"), (.command, cmdKey, "⌘")] where flags.contains(flag) {
            carbon |= value; text += symbol
        }
        self.init(code: UInt32(code), modifiers: UInt32(carbon), label: text + key)
    }
}

enum Access {
    /// 弹出系统的“辅助功能”授权提示
    static func request() {
        guard !AXIsProcessTrusted() else { return }
        // 旧版本留下的授权已经失效，系统设置里却还显示开着；先清掉自己的那条，用户才能重新打开
        if let id = Bundle.main.bundleIdentifier {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil"); p.arguments = ["reset", "Accessibility", id]
            p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            if (try? p.run()) != nil { p.waitUntilExit() }
        }
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }
}

/// 用户设置，存在 UserDefaults
@MainActor final class Prefs: ObservableObject {
    static let defaultExcluded = ["com.apple.Passwords", "com.apple.keychainaccess", "com.1password.1password", "com.bitwarden.desktop"]
    private let store: UserDefaults

    @Published var maxCount: Int { didSet { store.set(maxCount, forKey: "maxCount") } }          // 0 = 不限
    @Published var keepValue: Int { didSet { store.set(keepValue, forKey: "keepValue") } }       // 0 = 不限
    @Published var keepUnit: KeepUnit { didSet { store.set(keepUnit.rawValue, forKey: "keepUnit") } }
    @Published var autoPaste: Bool { didSet { store.set(autoPaste, forKey: "autoPaste") } }
    @Published var plainText: Bool { didSet { store.set(plainText, forKey: "plainText") } }
    /// 复制文件时另存一份副本，还是只记原位置
    @Published var storeFiles: Bool { didSet { store.set(storeFiles, forKey: "storeFiles") } }
    @Published var fileLimitValue: Int { didSet { store.set(fileLimitValue, forKey: "fileLimitValue") } }
    @Published var fileLimitUnit: SizeUnit { didSet { store.set(fileLimitUnit.rawValue, forKey: "fileLimitUnit") } }
    @Published var excluded: [String] { didSet { store.set(excluded, forKey: "excluded") } }
    @Published var shortcut: Shortcut {
        didSet { store.set(["code": Int(shortcut.code), "modifiers": Int(shortcut.modifiers), "label": shortcut.label], forKey: "shortcut") }
    }
    @Published var paused = false                                                                // 不保存：重启后总是继续记录
    /// 上次主动请求“辅助功能”权限时的版本
    var accessAskedVersion: String { get { store.string(forKey: "accessAskedVersion") ?? "" } set { store.set(newValue, forKey: "accessAskedVersion") } }
    var launchedBefore: Bool { get { store.bool(forKey: "launchedBefore") } set { store.set(newValue, forKey: "launchedBefore") } }

    init(_ store: UserDefaults) {
        self.store = store
        store.register(defaults: ["maxCount": 500, "keepValue": 30, "keepUnit": "day", "autoPaste": true, "fileLimitValue": 2, "fileLimitUnit": "gb", "excluded": Self.defaultExcluded])
        maxCount = store.integer(forKey: "maxCount")
        keepValue = store.integer(forKey: "keepValue")
        keepUnit = KeepUnit(rawValue: store.string(forKey: "keepUnit") ?? "") ?? .day
        autoPaste = store.bool(forKey: "autoPaste")
        plainText = store.bool(forKey: "plainText")
        storeFiles = store.bool(forKey: "storeFiles")
        fileLimitValue = store.integer(forKey: "fileLimitValue")
        fileLimitUnit = SizeUnit(rawValue: store.string(forKey: "fileLimitUnit") ?? "") ?? .gb
        excluded = store.stringArray(forKey: "excluded") ?? []
        if let s = store.dictionary(forKey: "shortcut"), let c = s["code"] as? Int, let m = s["modifiers"] as? Int, let l = s["label"] as? String {
            shortcut = Shortcut(code: UInt32(c), modifiers: UInt32(m), label: l)
        } else { shortcut = .standard }
    }

    var fileLimit: Int64 { fileLimitUnit.bytes(fileLimitValue) }
    var limits: Limits { Limits(count: maxCount, seconds: Double(keepValue) * keepUnit.seconds) }
}

/// 全局快捷键。用 Carbon 注册，不需要任何系统权限。
@MainActor final class HotKey {
    var action: () -> Void = {}
    private var ref: EventHotKeyRef?

    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, me in
            MainActor.assumeIsolated { Unmanaged<HotKey>.fromOpaque(me!).takeUnretainedValue().action() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
    }

    /// 传 nil 表示暂时停用。返回是否注册成功。
    @discardableResult func set(_ s: Shortcut?) -> Bool {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
        guard let s else { return true }
        return RegisterEventHotKey(s.code, s.modifiers, EventHotKeyID(signature: 0x434C5053, id: 1), GetApplicationEventTarget(), 0, &ref) == noErr
    }
}
