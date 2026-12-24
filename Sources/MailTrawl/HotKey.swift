import AppKit
import Carbon.HIToolbox

/// A system-wide keyboard shortcut. Uses the Carbon hot-key API, which
/// needs no Accessibility or Input Monitoring permission: the system
/// delivers only this key combination to MailTrawl, and nothing else.
@MainActor
enum HotKey {
    /// Why macOS wouldn't register the keys, for Settings.
    struct Refused: Error { let reason: String }

    private static var handlers: [UInt32: () -> Void] = [:]
    private static var nextID: UInt32 = 1
    private static var installed = false

    /// Calls `handler` whenever the keys are pressed, in any app, until the
    /// closure that this returns is called.
    static func register(_ shortcut: Shortcut, handler: @escaping () -> Void) throws -> () -> Void {
        installHandler()
        let id = nextID
        nextID += 1
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x4D54_524C), id: id) // 'MTRL'
        // Exclusive, so that macOS reports another app's exclusive claim to
        // the same keys. One that didn't ask for exclusivity goes unnoticed.
        let status = RegisterEventHotKey(UInt32(shortcut.keyCode), UInt32(shortcut.modifiers), hotKeyID,
                                         GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &ref)
        guard status == noErr, let ref else {
            throw Refused(reason: status == eventHotKeyExistsErr ? "Another app is already using this shortcut."
                : "macOS refused the shortcut (error \(status)).")
        }
        handlers[id] = handler
        return {
            UnregisterEventHotKey(ref)
            handlers[id] = nil
        }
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
