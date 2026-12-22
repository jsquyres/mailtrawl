import AppKit
import Carbon.HIToolbox

/// A system-wide keyboard shortcut. Uses the Carbon hot-key API, which
/// needs no Accessibility or Input Monitoring permission: the system
/// delivers only this key combination to MailTrawl, and nothing else.
@MainActor
final class HotKey {
    private var ref: EventHotKeyRef?
    private let id: UInt32
    private static var handlers: [UInt32: () -> Void] = [:]
    private static var nextID: UInt32 = 1
    private static var installed = false

    /// Why registration failed, for Settings; nil when registered.
    let failure: String?

    /// `keyCode` is a virtual key code (kVK_…); `modifiers` are Carbon
    /// modifier flags (cmdKey, controlKey, optionKey, shiftKey).
    init(keyCode: Int, modifiers: Int, handler: @escaping () -> Void) {
        Self.installHandler()
        id = Self.nextID
        Self.nextID += 1
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x4D54_524C), id: id) // 'MTRL'
        // Exclusive, so that macOS reports another app's exclusive claim to
        // the same keys. One that didn't ask for exclusivity goes unnoticed.
        let status = RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), hotKeyID,
                                         GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &ref)
        if status == noErr {
            self.ref = ref
            failure = nil
            Self.handlers[id] = handler
        } else if status == eventHotKeyExistsErr {
            failure = "Another app is already using this shortcut."
        } else {
            failure = "macOS refused the shortcut (error \(status))."
        }
    }

    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
        Self.handlers[id] = nil
    }

    private static func installHandler() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            guard status == noErr else { return status }
            let id = hotKeyID.id
            DispatchQueue.main.async {
                MainActor.assumeIsolated { HotKey.handlers[id]?() }
            }
            return noErr
        }, 1, &spec, nil, nil)
    }
}
