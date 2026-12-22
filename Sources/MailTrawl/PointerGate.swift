import AppKit

/// Tells the pointer moving onto a row from a row appearing under a pointer
/// at rest, which SwiftUI also reports as hovering. Only the first should
/// change the selection: otherwise Return acts on whatever row happened to
/// turn up there.
@MainActor
final class PointerGate {
    var location: () -> CGPoint = { NSEvent.mouseLocation }
    private var last: CGPoint?

    /// New rows are about to be shown: wherever the pointer is, it's at rest.
    func rest() { last = location() }

    /// Whether the pointer has moved since it was last looked at.
    func moved() -> Bool {
        let now = location()
        defer { last = now }
        return last != nil && last != now
    }
}
