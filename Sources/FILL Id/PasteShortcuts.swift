import AppKit
import Carbon
import Combine   // ObservableObject（MemberImportVisibility 有効のため明示 import が必須）

// クリーンペースト／クリーンペースト（トリム）のショートカットを変えられるようにする（2026-11-28 ユーザー指示）。
// SPAi の「設定 > ショートカット」（BuiltInShortcuts.swift・BuiltInShortcutsSettingsView.swift・ShortcutStore.swift）を
// FILL Id 用に移したもの。キー欄をクリック → キーを押すと即登録。Esc・ほかの場所のクリックで取りやめ、
// 修飾なし Delete か ✕ で「なし」（＝その機能を使わない）。旧版のオン／オフのスイッチは廃止した。

// MARK: - キー

/// グローバルキー1つ。Carbon の `RegisterEventHotKey` にそのまま渡せる形（keyCode ＋ Carbon 修飾キー）。
/// SPAi と違い、テンキーの数字は上段の数字にそろえない（FILL Id はテンキーの ⌘0 等を別の機能に使うため）。
nonisolated struct KeyShortcut: Codable, Equatable, Sendable {
    let keyCode: UInt32
    let modifiers: UInt32   // Carbon 修飾キー（cmdKey / optionKey / controlKey / shiftKey）

    /// 表示文字列（例 "⌥V"）。
    var display: String {
        KeyDisplay.modifierSymbols(modifiers) + KeyDisplay.keyName(keyCode)
    }
}

/// キーコード・修飾キーの表示名解決（SPAi の KeyDisplay から必要な分だけ移植）。
nonisolated enum KeyDisplay {

    /// NSEvent の修飾フラグ → Carbon 修飾キー。
    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var m: UInt32 = 0
        if flags.contains(.control) { m |= UInt32(controlKey) }
        if flags.contains(.option)  { m |= UInt32(optionKey) }
        if flags.contains(.shift)   { m |= UInt32(shiftKey) }
        if flags.contains(.command) { m |= UInt32(cmdKey) }
        return m
    }

    /// 修飾キーの記号列（macOS 標準の並び ⌃⌥⇧⌘）。
    static func modifierSymbols(_ carbon: UInt32) -> String {
        var s = ""
        if carbon & UInt32(controlKey) != 0 { s += "⌃" }
        if carbon & UInt32(optionKey)  != 0 { s += "⌥" }
        if carbon & UInt32(shiftKey)   != 0 { s += "⇧" }
        if carbon & UInt32(cmdKey)     != 0 { s += "⌘" }
        return s
    }

    /// F1〜F20。FILL Id ではペーストのショートカットに割り当てない。
    static let functionKeyCodes: Set<UInt32> = [
        122, 120, 99, 118, 96, 97, 98, 100,       // F1〜F8
        101, 109, 103, 111, 105, 107, 113,        // F9〜F15
        106, 64, 79, 80, 90,                      // F16〜F20
    ]

    static let escapeKeyCode: UInt32 = 53

    /// macOS が使っているキー：⌘⌥Esc＝強制終了ウインドウ／⌘⌥⇧Esc＝最前面アプリの強制終了。割り当てない。
    static func isSystemReserved(_ s: KeyShortcut) -> Bool {
        let forceQuit = UInt32(cmdKey | optionKey)
        return s.keyCode == escapeKeyCode
            && (s.modifiers == forceQuit || s.modifiers == forceQuit | UInt32(shiftKey))
    }

    /// 文字を持たないキーの表示名（UCKeyTranslate では取れないもの）。
    private static let specialNames: [UInt32: String] = [
        36: "↩", 48: "⇥", 49: "Space", 51: "⌫", 53: "⎋", 76: "⌤", 117: "⌦",
        123: "←", 124: "→", 125: "↓", 126: "↑", 115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
        101: "F9", 109: "F10", 103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15",
        106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
    ]

    /// キーコード → 表示名。文字キーは現在のキーボードレイアウトで解決する（JIS/US の記号差を吸収）。
    static func keyName(_ keyCode: UInt32) -> String {
        if let s = specialNames[keyCode] { return s }
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let rawData = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return "key\(keyCode)"
        }
        let data = Unmanaged<CFData>.fromOpaque(rawData).takeUnretainedValue() as Data
        var deadKeys: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 4)
        var length = 0
        let status = data.withUnsafeBytes { (buf: UnsafeRawBufferPointer) -> OSStatus in
            guard let layout = buf.bindMemory(to: UCKeyboardLayout.self).baseAddress else {
                return OSStatus(paramErr)
            }
            return UCKeyTranslate(layout, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0,
                                  UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit),
                                  &deadKeys, chars.count, &length, &chars)
        }
        guard status == noErr, length > 0 else { return "key\(keyCode)" }
        return String(utf16CodeUnits: chars, count: length).uppercased()
    }
}

// MARK: - 動作と保存

/// キーを変えられるペーストの動作。
nonisolated enum PasteShortcutAction: String, CaseIterable, Identifiable, Sendable {
    case cleanPaste
    case cleanPasteTrim

    var id: String { rawValue }

    var label: String {
        switch self {
        case .cleanPaste:     return String(localized: "Clean Paste")
        case .cleanPasteTrim: return String(localized: "Clean Paste (Trim)")
        }
    }

    /// 既定のキー：⌥V／⇧⌥V（旧版から同じ）。
    var defaultShortcut: KeyShortcut {
        switch self {
        case .cleanPaste:     return KeyShortcut(keyCode: UInt32(kVK_ANSI_V), modifiers: UInt32(optionKey))
        case .cleanPasteTrim: return KeyShortcut(keyCode: UInt32(kVK_ANSI_V), modifiers: UInt32(shiftKey | optionKey))
        }
    }

    var hotKeyAction: HotKeyAction {
        switch self {
        case .cleanPaste:     return .paste
        case .cleanPasteTrim: return .pasteTrim
        }
    }
}

/// ペーストのショートカットの保存（UserDefaults に JSON。動作 → キー、null＝なし）。保存に無い動作は既定のキー。
nonisolated enum PasteShortcutStore {
    private static let key = "FILLId.pasteShortcuts"

    /// 動作 → キー。「なし」の動作は含まない。
    static func load() -> [PasteShortcutAction: KeyShortcut] {
        let saved = readSaved() ?? initialValues()
        var map: [PasteShortcutAction: KeyShortcut] = [:]
        for action in PasteShortcutAction.allCases {
            if let entry = saved[action.rawValue] {
                if let entry { map[action] = entry }   // null＝なし
            } else {
                map[action] = action.defaultShortcut
            }
        }
        return map
    }

    static func save(_ map: [PasteShortcutAction: KeyShortcut]) {
        var raw: [String: KeyShortcut?] = [:]
        for action in PasteShortcutAction.allCases {
            raw[action.rawValue] = .some(map[action])
        }
        if let data = try? JSONEncoder().encode(raw) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    /// まだ保存が無いときの値。旧設定（スイッチ `Mode:TextPaste`）でクリーンペーストをオフにしていた人は、
    /// 2つとも「なし」で始める（オンの人・新規の人は既定のキー）。
    private static func initialValues() -> [String: KeyShortcut?] {
        guard !UserDefaults.standard.bool(forKey: PrefKey.textPaste) else { return [:] }
        var raw: [String: KeyShortcut?] = [:]
        for action in PasteShortcutAction.allCases { raw[action.rawValue] = .some(nil) }
        return raw
    }

    private static func readSaved() -> [String: KeyShortcut?]? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode([String: KeyShortcut?].self, from: data)
    }
}

// MARK: - 記録（設定ウインドウの「ショートカット」ページ）

/// キー欄での記録と、重なりの確認。
/// 記録中にホットキーを止める処理は要らない（FILL Id のホットキーは InDesign が最前面のときだけ登録され、
/// 設定ウインドウでキーを押している間は FILL Id が最前面＝登録されていないため）。
final class PasteShortcutsModel: ObservableObject {

    /// 置き換えの確認待ち（もう1つのペーストと重なったとき）。
    struct Pending {
        let action: PasteShortcutAction
        let shortcut: KeyShortcut
        let other: PasteShortcutAction
        let message: String
    }

    @Published private(set) var shortcuts: [PasteShortcutAction: KeyShortcut]
    /// 記録中の動作
    @Published private(set) var recording: PasteShortcutAction?
    /// 記録中に押さえている修飾キー（実況表示）
    @Published private(set) var liveModifiers = ""
    /// 記録中の案内（割り当てられないキーのときは注意に変わる）
    @Published private(set) var hint = ""
    @Published private(set) var pending: Pending?

    private var eventMonitor: Any?
    private var observers: [Any] = []

    var isRecording: Bool { recording != nil }

    init() {
        shortcuts = PasteShortcutStore.load()
    }

    /// 2つとも「なし」か（従属設定「ペースト時に画面を一瞬暗くする」を無効にする）。
    var isAllNone: Bool { shortcuts.isEmpty }

    /// 2つとも既定のキーか（「デフォルトに戻す」をグレーアウトする）。
    var isAllDefault: Bool {
        PasteShortcutAction.allCases.allSatisfy { shortcuts[$0] == $0.defaultShortcut }
    }

    // MARK: 記録

    func startRecording(_ action: PasteShortcutAction) {
        if isRecording { stopRecording() }
        pending = nil
        recording = action
        liveModifiers = ""
        hint = String(localized: "Press a key with ⌘, ⌥, or ⌃")
        installMonitors()
    }

    func stopRecording() {
        guard isRecording else { return }
        removeMonitors()
        recording = nil
        liveModifiers = ""
    }

    /// ✕ ボタン・記録中の修飾なし Delete：「なし」にする。
    func clear(_ action: PasteShortcutAction) {
        stopRecording()
        pending = nil
        guard shortcuts[action] != nil else { return }
        shortcuts[action] = nil
        commit()
    }

    func confirmReplace() {
        guard let p = pending else { return }
        shortcuts[p.other] = nil
        shortcuts[p.action] = p.shortcut
        pending = nil
        commit()
    }

    func cancelPending() {
        pending = nil
    }

    /// 「デフォルトに戻す」：2つとも既定のキー（⌥V／⇧⌥V）にする。
    func restoreDefaults() {
        stopRecording()
        pending = nil
        for action in PasteShortcutAction.allCases { shortcuts[action] = action.defaultShortcut }
        commit()
    }

    /// 保存して、ホットキーを登録し直してもらう（InDesign が最前面なら AppDelegate が登録し直す）。
    private func commit() {
        PasteShortcutStore.save(shortcuts)
        NotificationCenter.default.post(name: .preferencesChanged, object: nil)
    }

    private func handleKeyDown(_ event: NSEvent) {
        guard let action = recording else { return }
        let mods = KeyDisplay.carbonModifiers(from: event.modifierFlags)
        let keyCode = UInt32(event.keyCode)

        if keyCode == KeyDisplay.escapeKeyCode, mods == 0 {  // Esc → 取りやめ
            stopRecording()
            return
        }
        if (keyCode == 51 || keyCode == 117), mods == 0 {    // 修飾なし Delete → なし
            clear(action)
            return
        }
        // F キーは修飾キーの有無にかかわらず割り当てない（表示切替の F キーなどと紛れるため。ユーザー指示 2026-11-28。
        // SPAi は F キー単独を許すが、FILL Id では禁止）
        guard !KeyDisplay.functionKeyCodes.contains(keyCode) else {
            hint = String(localized: "F keys cannot be assigned")
            return
        }
        // ⌘⌥⌃ のいずれか必須
        guard mods & UInt32(cmdKey | optionKey | controlKey) != 0 else {
            hint = String(localized: "Include at least one of ⌘ ⌥ ⌃")
            return
        }

        let shortcut = KeyShortcut(keyCode: keyCode, modifiers: mods)
        guard !KeyDisplay.isSystemReserved(shortcut) else {
            hint = String(localized: "\(shortcut.display) is reserved by macOS and cannot be assigned")
            return
        }
        // FILL Id の固定のキー（全体表示・ズーム・表示切替）とは重ねない（置き換えられないので注意だけ出す）
        if let name = Self.fixedKeyOwner(shortcut) {
            hint = String(localized: "\(shortcut.display) is used by “\(name)” and cannot be assigned")
            return
        }
        stopRecording()
        guard shortcut != shortcuts[action] else { return }   // いまと同じキー

        if let other = shortcuts.first(where: { $0.key != action && $0.value == shortcut })?.key {
            pending = Pending(action: action, shortcut: shortcut, other: other,
                              message: String(localized: "\(shortcut.display) is already used by “\(other.label)”. Replacing it will remove that shortcut."))
        } else {
            shortcuts[action] = shortcut
            commit()
        }
    }

    /// 固定のキーを使っている機能の名前（設定ウインドウの項目名）。なければ nil。
    /// 機能のオン／オフにかかわらず重ねない（あとでオンにしたときに重ならないように）。
    private static func fixedKeyOwner(_ s: KeyShortcut) -> String? {
        let cmd = UInt32(cmdKey), opt = UInt32(optionKey), shift = UInt32(shiftKey)
        switch (s.keyCode, s.modifiers) {
        case (0x52, cmd), (0x52, cmd | opt):                             // テンキー0：⌘0／⌥⌘0
            return String(localized: "Fit page / spread (⌘0 / ⌥⌘0)")
        case (0x45, cmd), (0x4E, cmd), (0x45, cmd | shift), (0x4E, cmd | shift):  // テンキー＋−
            return String(localized: "Zoom in / out (⌘± / ⇧⌘±)")
        default:
            return nil   // 表示切替の F キーとは、F キーを割り当てないので重ならない
        }
    }

    // MARK: モニタ

    private func installMonitors() {
        removeMonitors()
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged, .leftMouseDown]) {
            [weak self] event in
            guard let self, self.isRecording else { return event }
            switch event.type {
            case .keyDown:
                self.handleKeyDown(event)
                return nil
            case .flagsChanged:
                self.liveModifiers = KeyDisplay.modifierSymbols(KeyDisplay.carbonModifiers(from: event.modifierFlags))
                return event
            default:
                // ほかの場所のクリックで取りやめ（クリックはそのまま通す。キー欄なら記録をやり直す）
                self.stopRecording()
                return event
            }
        }
        // ウインドウ・アプリから離れたら取りやめ
        let center = NotificationCenter.default
        observers = [NSWindow.didResignKeyNotification, NSApplication.didResignActiveNotification].map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.stopRecording() }
            }
        }
    }

    private func removeMonitors() {
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
        eventMonitor = nil
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
    }
}
