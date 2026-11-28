import SwiftUI
import Combine   // MemberImportVisibility 下では @Published に必須
import ServiceManagement

/// 設定ウインドウ。SwiftUI の標準フォーム（`Form`＋`.formStyle(.grouped)`）＝白い地に薄いグレーの角丸カード。
/// macOS 26 でウインドウの地がほぼ白になり、旧来のフラットレイアウト（区切り線で分ける）ではまとまりが
/// 分からなくなったため、OS 純正の設定画面と同じ部品へ移した
/// （共有資料「設定ウインドウ_macOS26のカード型レイアウト.md」・ステップ4）。
/// ツールバーのアイコン（「一般」「ショートカット」）でページを切り替える（ユーザー指示 2026-11-28）。
/// - 一般：上から「表示モード」／「ログイン時に起動」。
/// - ショートカット：クリーンペーストのキー設定の組と、全体表示・ズーム（スイッチ）の2枚。
/// 項目は1画面に収まるのでスクロールを止め、内容の高さをそのままウインドウの高さにする
/// （ページを切り替えると高さが変わり、ウインドウは左上を固定して伸縮する）。
struct SettingsView: View {
    static let width: CGFloat = 400
    @ObservedObject var tabState: SettingsTabState

    var body: some View {
        Form {
            switch tabState.selection {
            case .general:
                DisplayModeSettingsView()
                LaunchAtLoginSettingsView()
            case .shortcuts:
                ShortcutsSettingsView()
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .frame(width: Self.width)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - ツールバー（ページ切り替え）

/// 設定ウインドウのページ。
enum SettingsTab: String, CaseIterable {
    case general, shortcuts

    var identifier: NSToolbarItem.Identifier { NSToolbarItem.Identifier(rawValue) }

    var label: String {
        switch self {
        case .general:  return NSLocalizedString("General", comment: "Settings tab")
        case .shortcuts: return NSLocalizedString("Shortcuts", comment: "Settings tab")
        }
    }

    var symbol: String {
        switch self {
        case .general:  return "gearshape"
        case .shortcuts: return "keyboard"
        }
    }
}

/// ツールバー（AppKit）と SettingsView（SwiftUI）が共有するページ選択状態。
final class SettingsTabState: ObservableObject {
    @Published var selection: SettingsTab = .general
}

/// 環境設定スタイルのツールバー（アイコンで選択）。浮紙の SettingsWindowController と同じ方式。
/// `NSHostingController` で SwiftUI をホストすると TabView が自動でツールバーにならないため、
/// 本物の `NSToolbar`（selectable アイテム＋ `toolbarStyle = .preference`）を付けて選択を伝える。
/// ウインドウタイトルは選択中のページ名（システム設定と同じ流儀）。
final class SettingsToolbarController: NSObject, NSToolbarDelegate {
    let tabState = SettingsTabState()
    private weak var window: NSWindow?

    func attach(to window: NSWindow) {
        self.window = window
        let toolbar = NSToolbar(identifier: "FILLIdSettingsToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconAndLabel
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
        window.toolbarStyle = .preference
        select(tabState.selection)
    }

    private func select(_ tab: SettingsTab) {
        tabState.selection = tab
        window?.toolbar?.selectedItemIdentifier = tab.identifier
        window?.title = tab.label
    }

    @objc private func selectTab(_ sender: NSToolbarItem) {
        guard let tab = SettingsTab(rawValue: sender.itemIdentifier.rawValue) else { return }
        select(tab)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard let tab = SettingsTab(rawValue: itemIdentifier.rawValue) else { return nil }
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        item.label = tab.label
        item.image = NSImage(systemSymbolName: tab.symbol, accessibilityDescription: tab.label)
        item.target = self
        item.action = #selector(selectTab(_:))
        return item
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        SettingsTab.allCases.map(\.identifier)
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        SettingsTab.allCases.map(\.identifier)
    }

    func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        SettingsTab.allCases.map(\.identifier)
    }
}

// MARK: - ログイン時に起動

struct LaunchAtLoginSettingsView: View {
    @State private var launchAtLogin = (SMAppService.mainApp.status == .enabled)

    var body: some View {
        Section {
            Toggle("Launch at Login", isOn: $launchAtLogin)
                .onChange(of: launchAtLogin) { newValue in setLaunchAtLogin(newValue) }
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        // 失敗して元の値へ戻したときの再入を避ける
        guard enabled != (SMAppService.mainApp.status == .enabled) else { return }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSLog("[FILL Id] Failed to change login item: %@", error.localizedDescription)
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
        }
    }
}

// MARK: - 表示モード

struct DisplayModeSettingsView: View {
    @AppStorage(DisplayModeStore.key) private var rawMode: String = DisplayModeStore.defaultValue.rawValue
    /// ノッチ付きディスプレイがあるか。ディスプレイ構成の変化に追従して更新する。
    @State private var hasNotch = NotchDetector.hasNotchedDisplay

    private var displayMode: Binding<DisplayMode> {
        Binding(
            get: {
                let stored = DisplayMode(rawValue: rawMode) ?? DisplayModeStore.defaultValue
                // ノッチ環境では「メニューバーのみ」を選べない → 実効モード（両方表示）を選択表示する。
                if stored == .menuBar && hasNotch { return DisplayModeStore.defaultValue }
                return stored
            },
            set: { newValue in
                rawMode = newValue.rawValue
                NotificationCenter.default.post(name: .displayModeChanged, object: nil)
            }
        )
    }

    var body: some View {
        // ラジオはボタンがラベルの左に縦並び（システム設定と同じ）。1つのカード行にまとめる。
        // Picker(.radioGroup) は1項目だけ .disabled にしても文字が薄くならないので、自前の RadioRow を使う。
        Section("Display Mode") {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(DisplayMode.allCases) { mode in
                    // ノッチ環境では「メニューバーのみ」を無効化（アイコンがノッチの陰に隠れるため）。
                    RadioRow(title: mode.label,
                             isSelected: displayMode.wrappedValue == mode,
                             isDisabled: mode == .menuBar && hasNotch) {
                        displayMode.wrappedValue = mode
                    }
                }
            }

            if hasNotch {
                Text("“Menu Bar Only” is unavailable on this Mac because the built-in display has a notch, where the menu bar icon could become hidden.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // ⌘ キーを押しながら起動して表示モードを戻す注記は画面から外した（ヘルプの「ヒント」に記載。ステップ4）
        }
        // ディスプレイ構成が変わったらノッチ判定を更新（メニューバーのみの有効/無効に反映）。
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            hasNotch = NotchDetector.hasNotchedDisplay
        }
    }
}

/// ラジオ1行。ボタン（円）をラベルの左に置く。無効時はグレーアウトして選択不可にする。
private struct RadioRow: View {
    let title: LocalizedStringKey
    let isSelected: Bool
    var isDisabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: isSelected ? "circle.inset.filled" : "circle")
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                Text(title)
                    .foregroundStyle(.primary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.4 : 1)   // .plain スタイルは自動で薄くならないため明示的にグレーアウト
    }
}

// MARK: - ショートカット

/// 「ショートカット」ページ（2026-11-28 に「機能」から改名）。カードを2枚並べる（見出しなし）。
/// 1枚目はクリーンペースト／クリーンペースト（トリム）のキー設定（SPAi の「設定 > ショートカット」と同じ操作）と、
/// その従属設定（字下げ）と「デフォルトに戻す」。2枚目は全体表示とズームのオン／オフ（キーは固定）。
/// 従属設定を他の機能と同列の行にすると、クリーンペーストの設定だと伝わらないため（ユーザー指摘 2026-11-10）。
/// クリーンペーストの旧スイッチは廃止し、キーを「なし」にすると使わない扱いにした（ユーザー確定 2026-11-28）。
struct ShortcutsSettingsView: View {
    @StateObject private var model = PasteShortcutsModel()
    @AppStorage(PrefKey.viewFit)   private var viewFit = true
    @AppStorage(PrefKey.zoom)      private var zoom = true
    @AppStorage(PrefKey.pasteFlash) private var pasteFlash = true

    var body: some View {
        Section {
            ForEach(PasteShortcutAction.allCases) { action in
                shortcutRow(action)
            }
            // クリーンペーストの従属設定。字下げして示す。2つとも「なし」のときは無効
            Toggle("Briefly dim the screen on paste", isOn: $pasteFlash)
                .padding(.leading, 20)
                .disabled(model.isAllNone)
            // 2つまとめて既定のキー（⌥V／⇧⌥V）に戻す（カードの最下行・右端。SPAi と同じ）
            HStack {
                Spacer()
                Button("Restore Defaults") { model.restoreDefaults() }
                    .disabled(model.isAllDefault)
            }
        } header: {
            // 見出しは付けず、操作の説明だけを見出しの位置に出す（ページ名と重複するため。SPAi と同じ説明文）
            Text("Click a shortcut, then press the new keys. Click ✕ to remove it.")
                .font(.subheadline)
                .fontWeight(.regular)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onDisappear { model.stopRecording() }   // ページを切り替えたら取りやめ
        Section {
            Toggle("Fit page / spread (⌘0 / ⌥⌘0)", isOn: $viewFit)
                .onChange(of: viewFit) { _ in postPrefsChanged() }
            Toggle("Zoom in / out (⌘± / ⇧⌘±)", isOn: $zoom)
                .onChange(of: zoom) { _ in postPrefsChanged() }
        }
    }

    private func postPrefsChanged() {
        NotificationCenter.default.post(name: .preferencesChanged, object: nil)
    }

    /// 1動作＝カードの1行（名前が左、キー欄と ✕ が右）。記録中は案内、重なったら確認の帯を行の下に出す。
    @ViewBuilder
    private func shortcutRow(_ action: PasteShortcutAction) -> some View {
        let isEmpty = model.shortcuts[action] == nil && model.recording != action
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(action.label)
                    .lineLimit(1)
                    .layoutPriority(1)   // 「クリーンペースト（トリム）」を折り返さない（キー欄より優先）
                Spacer(minLength: 8)
                keyField(action)
                Button {
                    model.clear(action)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isEmpty)
                .opacity(isEmpty ? 0.35 : 1)
            }
            if model.recording == action {
                Text(model.hint)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let p = model.pending, p.action == action {
                conflictBand(p)
            }
        }
    }

    private func keyField(_ action: PasteShortcutAction) -> some View {
        let isRecording = model.recording == action
        let shortcut = model.shortcuts[action]
        return Button {
            model.startRecording(action)
        } label: {
            Group {
                if isRecording {
                    Text(model.liveModifiers.isEmpty ? String(localized: "Type Shortcut") : model.liveModifiers)
                        .foregroundStyle(model.liveModifiers.isEmpty ? .secondary : .primary)
                } else if let shortcut {
                    Text(shortcut.display)
                } else {
                    Text("None")
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .frame(width: 100, height: 22)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(
                RoundedRectangle(cornerRadius: 5)
                    .strokeBorder(isRecording ? Color.accentColor : Color.primary.opacity(0.2),
                                  lineWidth: isRecording ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// 重なりの確認の帯（文＋キャンセル／置き換える。SPAi と同じアクセント色の帯）。
    private func conflictBand(_ p: PasteShortcutsModel.Pending) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(p.message)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel Replacing") { model.cancelPending() }   // 「Cancel」の訳は「中止」（ペーストの警告用）なので別キー
                Button("Replace") { model.confirmReplace() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(Color.accentColor.opacity(0.22)))
    }
}
