import AppKit
import Carbon.HIToolbox
import SwiftUI

/// The keys that bring up MailTrawl from any app: a key by its place on the
/// keyboard, as macOS registers it, and Carbon modifier flags.
struct Shortcut: Equatable {
    let keyCode: Int
    let modifiers: Int

    static let standard = Shortcut(keyCode: kVK_ANSI_M, modifiers: cmdKey | controlKey)

    init(keyCode: Int, modifiers: Int) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// The keys pressed in a key-down event. Caps Lock and fn don't count.
    init(_ event: NSEvent) {
        let flags = event.modifierFlags
        keyCode = Int(event.keyCode)
        modifiers = (flags.contains(.control) ? controlKey : 0) | (flags.contains(.option) ? optionKey : 0)
            | (flags.contains(.shift) ? shiftKey : 0) | (flags.contains(.command) ? cmdKey : 0)
    }

    /// Why these keys won't do, or nil. They are taken from every other app,
    /// so they mustn't be ones that people type or that apps commonly use.
    var problem: String? {
        if Self.functionKeys[keyCode] != nil { return nil }
        if modifiers & (controlKey | optionKey) != 0 || modifiers == cmdKey | shiftKey { return nil }
        if modifiers == cmdKey {
            return "Add ⌃, ⌥ or ⇧. With ⌘ alone, other apps would lose a shortcut of their own."
        }
        return "Hold down ⌃, ⌥ or ⌘ as well, or use a function key."
    }

    // MARK: Saving

    init?(saved: Any?) {
        guard let d = saved as? [String: Int], let key = d["keyCode"], let mods = d["modifiers"],
              (0...0x7F).contains(key), mods & ~(cmdKey | shiftKey | optionKey | controlKey) == 0 else { return nil }
        self.init(keyCode: key, modifiers: mods)
        if problem != nil { return nil }
    }

    var saved: [String: Int] { ["keyCode": keyCode, "modifiers": modifiers] }

    // MARK: Showing

    /// As menus write it: "⌃⌘M".
    @MainActor var label: String { label(typing: Self.typed) }

    /// `typing` says what a key types on the current keyboard layout.
    func label(typing: (Int) -> String?) -> String {
        let signs = [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
        return signs.filter { modifiers & $0.0 != 0 }.map(\.1).joined() + keyName(typing)
    }

    private func keyName(_ typing: (Int) -> String?) -> String {
        if let n = Self.functionKeys[keyCode] { return "F\(n)" }
        if let named = Self.namedKeys[keyCode] { return named.name }
        guard let typed = typing(keyCode) else { return "Key \(keyCode)" }
        return (isKeypad ? "Keypad " : "") + typed.uppercased()
    }

    /// For a menu item; nil for a key that menus can't tell from another.
    @MainActor var menuShortcut: KeyboardShortcut? {
        let key: Character
        if let n = Self.functionKeys[keyCode] {
            key = Character(UnicodeScalar(NSF1FunctionKey + n - 1)!)
        } else if let named = Self.namedKeys[keyCode] {
            key = named.key
        } else if !isKeypad, let typed = Self.typed(keyCode), typed.count == 1 {
            key = Character(typed)
        } else {
            return nil
        }
        var flags: SwiftUI.EventModifiers = []
        if modifiers & controlKey != 0 { flags.insert(.control) }
        if modifiers & optionKey != 0 { flags.insert(.option) }
        if modifiers & shiftKey != 0 { flags.insert(.shift) }
        if modifiers & cmdKey != 0 { flags.insert(.command) }
        return KeyboardShortcut(KeyEquivalent(key), modifiers: flags)
    }

    private var isKeypad: Bool { (kVK_ANSI_KeypadDecimal...kVK_ANSI_Keypad9).contains(keyCode) }

    private static let functionKeys: [Int: Int] = [
        kVK_F1: 1, kVK_F2: 2, kVK_F3: 3, kVK_F4: 4, kVK_F5: 5, kVK_F6: 6, kVK_F7: 7, kVK_F8: 8, kVK_F9: 9, kVK_F10: 10,
        kVK_F11: 11, kVK_F12: 12, kVK_F13: 13, kVK_F14: 14, kVK_F15: 15, kVK_F16: 16, kVK_F17: 17, kVK_F18: 18,
        kVK_F19: 19, kVK_F20: 20,
    ]

    /// Keys that type nothing that can be shown.
    private static let namedKeys: [Int: (name: String, key: Character)] = [
        kVK_Space: ("Space", " "), kVK_Return: ("↩", "\r"), kVK_Tab: ("⇥", "\t"), kVK_Escape: ("⎋", "\u{1B}"),
        kVK_Delete: ("⌫", "\u{8}"), kVK_ForwardDelete: ("⌦", "\u{F728}"), kVK_ANSI_KeypadEnter: ("⌤", "\u{3}"),
        kVK_ANSI_KeypadClear: ("⌧", "\u{F739}"),
        kVK_LeftArrow: ("←", "\u{F702}"), kVK_RightArrow: ("→", "\u{F703}"),
        kVK_UpArrow: ("↑", "\u{F700}"), kVK_DownArrow: ("↓", "\u{F701}"),
        kVK_Home: ("↖", "\u{F729}"), kVK_End: ("↘", "\u{F72B}"),
        kVK_PageUp: ("⇞", "\u{F72C}"), kVK_PageDown: ("⇟", "\u{F72D}"),
    ]

    /// What a key types by itself. Layouts without Latin letters, such as
    /// Russian, give the letters that their shortcuts go by.
    @MainActor private static func typed(_ keyCode: Int) -> String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        var dead: UInt32 = 0
        var length = 0
        var chars = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes {
            UCKeyTranslate($0.bindMemory(to: UCKeyboardLayout.self).baseAddress!, UInt16(keyCode),
                           UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                           OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, chars.count, &length, &chars)
        }
        let text = String(utf16CodeUnits: chars, count: length)
        guard status == noErr, let first = text.unicodeScalars.first, first.value > 0x20 else { return nil }
        return text
    }
}

/// Takes the next keys pressed in Settings as the new shortcut.
@MainActor
final class ShortcutRecorder: ObservableObject {
    @Published private(set) var recording = false
    /// Why the keys just pressed won't do.
    @Published private(set) var problem: String?
    private let app: AppModel
    private var monitor: Any?
    private var resigned: NSObjectProtocol?

    init(app: AppModel) { self.app = app }

    func start() {
        guard !recording else { return }
        recording = true
        // Otherwise pressing the current shortcut would open MailTrawl.
        app.suspendShortcut()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.pressed(event) }
            return nil
        }
        // Another window or app is where the keys go now.
        resigned = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: nil,
                                                          queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
    }

    /// Ends without a change, and puts the current shortcut back to work.
    func stop() {
        guard recording else { return }
        end()
        app.applyShortcut()
    }

    func pressed(_ event: NSEvent) {
        guard recording, !event.isARepeat else { return }
        let keys = Shortcut(event)
        if keys == Shortcut(keyCode: kVK_Escape, modifiers: 0) { return stop() }
        problem = keys.problem
        guard problem == nil else { return }
        end()
        app.changeShortcut(to: keys)
    }

    private func end() {
        recording = false
        problem = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let resigned { NotificationCenter.default.removeObserver(resigned) }
        monitor = nil
        resigned = nil
    }
}

/// Settings' row for the shortcut: click it, then press the new keys.
struct ShortcutRow: View {
    @ObservedObject var model: AppModel
    @StateObject private var recorder: ShortcutRecorder

    init(model: AppModel) {
        self.model = model
        _recorder = StateObject(wrappedValue: ShortcutRecorder(app: model))
    }

    var body: some View {
        LabeledContent("Shortcut") {
            HStack {
                if model.shortcut != .standard, !recorder.recording {
                    Button("Use \(Shortcut.standard.label)") { model.changeShortcut(to: .standard) }
                }
                Button(recorder.recording ? "Press the new keys, or Esc" : model.shortcut.label) {
                    if recorder.recording { recorder.stop() } else { recorder.start() }
                }
                .help("Click, then press the keys that should open MailTrawl.")
                .accessibilityLabel(recorder.recording ? "Press the new keys, or Escape to cancel"
                    : "Change shortcut, now \(model.shortcut.label)")
            }
        }
        .onChange(of: model.quickSearchEnabled) { recorder.stop() }
        .onDisappear { recorder.stop() }
        if let problem = recorder.problem ?? model.hotKeyFailure {
            Text(problem).foregroundStyle(Theme.warning)
        }
    }
}
