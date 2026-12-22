import AppKit
import SwiftUI
import MailTrawlCore

/// The query field. An AppKit text field, because SwiftUI's can't colour
/// parts of its text: field names (`from:`) show in slate and operators
/// (OR, |, AND, a leading -, parentheses) in signal red, so a query's
/// structure, and why the Fields panel can't show it, is visible.
/// Styling is attributes only; the characters are never changed.
struct QueryTextField: NSViewRepresentable {
    @Binding var text: String
    /// Each change asks the field to take keyboard focus.
    let focusRequest: Int
    var onSubmit: () -> Void
    /// Down arrow; return true if handled.
    var onMoveDown: () -> Bool
    var onEscape: () -> Void
    /// After each edit by typing, with the caret's UTF-16 location.
    var onEdit: (Int) -> Void = { _ in }
    /// Arrow, Return, Tab and Esc while a suggestion list may be open;
    /// return true if the list took the key.
    var onSuggestionCommand: (AppModel.SuggestionCommand) -> Bool = { _ in false }
    /// When the field stops being edited.
    var onEndEditing: () -> Void = {}
    /// Moves the caret once per distinct request.
    var caretRequest: AppModel.CaretRequest?

    static let font = NSFont.systemFont(ofSize: 20)

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let f = FocusReportingTextField()
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.font = Self.font
        f.textColor = NSColor(Theme.ink)
        f.usesSingleLineMode = true
        f.cell?.isScrollable = true
        f.cell?.wraps = false
        f.lineBreakMode = .byClipping
        f.delegate = context.coordinator
        f.setAccessibilityLabel("Search query")
        f.setContentHuggingPriority(.defaultLow, for: .horizontal)
        f.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        context.coordinator.field = f
        context.coordinator.show(text)
        // Taking focus swaps in a fresh field editor with plain text;
        // colour it straight away rather than at the first keystroke.
        f.onBecomeFirstResponder = { [weak coordinator = context.coordinator] in
            coordinator?.refresh()
        }
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            context.coordinator.observers.append(NotificationCenter.default.addObserver(
                forName: name, object: nil, queue: .main
            ) { [weak coordinator = context.coordinator, weak f] note in
                guard let f, (note.object as? NSWindow) === f.window else { return }
                coordinator?.refresh()
            })
        }
        return f
    }

    func updateNSView(_ f: NSTextField, context: Context) {
        let c = context.coordinator
        c.parent = self
        if f.stringValue != text {
            // Changed from elsewhere: the Fields panel, Clear, an example.
            if let editor = f.currentEditor() as? NSTextView {
                c.replace(editor, with: text)
            }
            c.show(text)
            // The field may rebuild its text after this pass; colour again.
            DispatchQueue.main.async { c.refresh() }
        }
        if let req = caretRequest, req.id != c.lastCaretRequest {
            c.lastCaretRequest = req.id
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                guard let editor = f.currentEditor() else { return }
                let len = (editor.string as NSString).length
                editor.selectedRange = NSRange(location: min(req.location, len), length: 0)
            }
        }
        if c.lastFocusRequest != focusRequest {
            c.lastFocusRequest = focusRequest
            DispatchQueue.main.async {
                guard let window = f.window else { return }
                if f.currentEditor() == nil { window.makeFirstResponder(f) }
                f.currentEditor()?.selectedRange = NSRange(location: (f.stringValue as NSString).length, length: 0)
            }
        }
    }

    final class FocusReportingTextField: NSTextField {
        var onBecomeFirstResponder: (() -> Void)?

        override func becomeFirstResponder() -> Bool {
            let ok = super.becomeFirstResponder()
            if ok { DispatchQueue.main.async { [weak self] in self?.onBecomeFirstResponder?() } }
            return ok
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: QueryTextField
        weak var field: NSTextField?
        var lastFocusRequest = -1
        var lastCaretRequest = 0
        var observers: [NSObjectProtocol] = []

        init(_ parent: QueryTextField) { self.parent = parent }

        deinit { observers.forEach(NotificationCenter.default.removeObserver) }

        /// Set while the text is changed from code, which isn't typing.
        private var replacing = false

        /// Puts `text` in the field being edited, as an edit of its own, so
        /// ⌘Z steps back over it. Assigning `string` would leave earlier undo
        /// steps pointing at ranges in text that's gone.
        func replace(_ editor: NSTextView, with text: String) {
            replacing = true
            defer { replacing = false }
            if editor.hasMarkedText() { editor.unmarkText() }
            let all = NSRange(location: 0, length: (editor.string as NSString).length)
            editor.breakUndoCoalescing()
            if editor.shouldChangeText(in: all, replacementString: text) {
                editor.textStorage?.replaceCharacters(in: all, with: text)
                editor.didChangeText()
                editor.breakUndoCoalescing()
            }
            editor.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        }

        /// Shows `text`, coloured, whether or not the field is being edited.
        func show(_ text: String) {
            guard let f = field else { return }
            if let editor = f.currentEditor() as? NSTextView {
                colour(editor)
            } else {
                f.attributedStringValue = Self.attributed(text)
            }
        }

        /// Re-applies colour for the field's current state. Called after
        /// anything that can rebuild the field's text: a programmatic
        /// change, focus moving, the window gaining or losing key status.
        func refresh() {
            guard let f = field else { return }
            show(f.stringValue)
        }

        static let bold = NSFont.systemFont(ofSize: QueryTextField.font.pointSize, weight: .bold)

        /// Attributes for each kind of span. Operators are bold as well as
        /// red, which keeps them legible as large text in Dark Mode.
        static func attributes(for kind: QuerySyntax.Kind) -> [NSAttributedString.Key: Any]? {
            switch kind {
            case .field: return [.foregroundColor: NSColor(Theme.slate)]
            case .op: return [.foregroundColor: NSColor(Theme.signal), .font: bold]
            case .quoted: return nil
            }
        }

        static var plain: [NSAttributedString.Key: Any] {
            [.font: QueryTextField.font, .foregroundColor: NSColor(Theme.ink)]
        }

        static func style(_ a: NSMutableAttributedString) {
            let full = NSRange(location: 0, length: a.length)
            a.setAttributes(plain, range: full)
            for span in QuerySyntax.spans(a.string) where NSMaxRange(span.range) <= full.length {
                if let attrs = attributes(for: span.kind) { a.addAttributes(attrs, range: span.range) }
            }
        }

        static func attributed(_ text: String) -> NSAttributedString {
            let a = NSMutableAttributedString(string: text)
            style(a)
            return a
        }

        /// Colours the live field editor. Only attributes change, never the
        /// characters, so the caret, selection and undo are unaffected.
        func colour(_ editor: NSTextView) {
            // An input method is composing (Japanese, Chinese, dead keys):
            // its marking lives in these attributes. Colour on commit.
            guard !editor.hasMarkedText(), let ts = editor.textStorage else { return }
            let selection = editor.selectedRanges
            ts.beginEditing()
            Self.style(ts)
            ts.endEditing()
            editor.selectedRanges = selection
            editor.typingAttributes = Self.plain
        }

        func controlTextDidBeginEditing(_ obj: Notification) {
            if let editor = field?.currentEditor() as? NSTextView { colour(editor) }
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let f = field, !replacing else { return }
            if parent.text != f.stringValue { parent.text = f.stringValue }
            if let editor = f.currentEditor() as? NSTextView {
                colour(editor)
                if !editor.hasMarkedText() { parent.onEdit(editor.selectedRange().location) }
            }
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            parent.onEndEditing()
            refresh()
            DispatchQueue.main.async { [weak self] in self?.refresh() }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                if parent.onSuggestionCommand(.accept) { return true }
                parent.onSubmit()
                return true
            case #selector(NSResponder.insertTab(_:)):
                return parent.onSuggestionCommand(.accept)
            case #selector(NSResponder.moveDown(_:)):
                if parent.onSuggestionCommand(.down) { return true }
                return parent.onMoveDown()
            case #selector(NSResponder.moveUp(_:)):
                return parent.onSuggestionCommand(.up)
            case #selector(NSResponder.moveLeft(_:)), #selector(NSResponder.moveRight(_:)):
                _ = parent.onSuggestionCommand(.dismiss)
                return false
            case #selector(NSResponder.cancelOperation(_:)):
                if parent.onSuggestionCommand(.dismiss) { return true }
                parent.onEscape()
                return true
            default:
                return false
            }
        }
    }
}
