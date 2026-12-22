import AppKit
import Combine
import SwiftUI
import MailTrawlCore

/// The ⌃⌘M quick search: a floating, Spotlight-style panel with the query
/// field and the top results. Return opens the selected message in Mail;
/// ⌘Return carries the search to the full MailTrawl window. It has its own
/// query, so it never disturbs the main window's search.
@MainActor
final class QuickSearchModel: ObservableObject {
    nonisolated static let rowsShown = 8

    @Published var query = "" {
        didSet {
            guard query != oldValue else { return }
            openWhenReady = false
            search()
        }
    }
    @Published private(set) var hits: [SearchHit] = []
    @Published private(set) var total = 0
    @Published private(set) var error: String?
    @Published private(set) var searched = false
    @Published var index = 0
    @Published private(set) var focusRequest = 0

    /// From:/to: suggestions for the term at the caret, as in the main window.
    @Published private(set) var suggestions: [AddressSuggestion] = []
    @Published var suggestionIndex = 0
    @Published private(set) var caretRequest: AppModel.CaretRequest?
    private var suggestRange: NSRange?

    unowned let app: AppModel
    var close: () -> Void = {}
    var openURL: (URL) -> Void = { NSWorkspace.shared.open($0) }
    lazy var showWindow: () -> Void = { [unowned app] in app.showMainWindow() }
    private var task: Task<Void, Never>?

    /// The search `hits` came from; nil when they're from before the panel
    /// was last opened.
    private var shown: (query: String, includeHidden: Bool)?
    /// Return was pressed before this query's results were in: open the
    /// first as soon as they are.
    private(set) var openWhenReady = false
    let pointer = PointerGate()

    private var isCurrent: Bool { shown.map { $0 == (query, app.includeHidden) } ?? false }

    /// What to say when there are no rows: nothing about a query that hasn't
    /// been searched for yet.
    var emptyText: String { error ?? (isCurrent ? "No messages match." : "Searching…") }

    /// How many messages match, for the rows shown.
    var countText: String {
        if hits.isEmpty, !isCurrent { return "" }
        return total == 1 ? "1 message" : "\(total.formatted()) messages"
    }

    init(app: AppModel) { self.app = app }

    func focus() { focusRequest += 1 }

    /// On opening the panel: what it last showed may be hours old.
    func reopened() {
        dismissSuggestions()
        shown = nil
        openWhenReady = false
        pointer.rest()
        search(immediately: true)
    }

    /// On closing the panel, however that came about: a message still to be
    /// opened when its results come in isn't wanted any more.
    func dismissed() {
        openWhenReady = false
        task?.cancel()
    }

    /// The pointer is over a row: select it, if it went there itself.
    func rowHovered(_ i: Int) {
        if pointer.moved() { index = i }
    }

    func suggestionHovered(_ i: Int) {
        if pointer.moved() { suggestionIndex = i }
    }

    /// Mail or a setting changed while the panel is open.
    func refresh() { search(immediately: true) }

    private func search(immediately: Bool = false) {
        task?.cancel()
        let q = query
        guard !QueryParser.isBlank(q) else {
            hits = []; total = 0; error = nil; searched = false; index = 0
            shown = nil
            openWhenReady = false
            dismissSuggestions()
            return
        }
        guard let store = app.service?.store else {
            error = "MailTrawl is still starting."
            searched = true
            openWhenReady = false
            return
        }
        let hidden = app.includeHidden
        task = Task { [weak self] in
            if !immediately { try? await Task.sleep(nanoseconds: 120_000_000) }
            guard !Task.isCancelled else { return }
            let outcome = await CancelToken.run(priority: .userInitiated) { token in
                try store.search(q, limit: QuickSearchModel.rowsShown, includeHidden: hidden, cancel: token)
            }
            guard !Task.isCancelled, let self else { return }
            searched = true
            let open = openWhenReady
            openWhenReady = false
            switch outcome {
            case .success(let r):
                // A refresh of the same search keeps the selected message.
                let kept = isCurrent && hits.indices.contains(index) ? hits[index].id : nil
                if r.hits.map(\.id) != hits.map(\.id) { pointer.rest() }
                hits = r.hits
                total = r.totalCount
                error = nil
                index = r.hits.firstIndex { $0.id == kept } ?? 0
                shown = (q, hidden)
                if open { openSelected() }
            case .failure(let e):
                // Keep what's shown while a query is half typed.
                error = (e as? QueryError)?.message ?? "MailTrawl can't search for that."
                if open { NSSound.beep() }
            }
        }
    }

    /// Return: opens the selected result. If the results shown are still an
    /// earlier query's, waits for this one's rather than open the wrong message.
    func submit() {
        if isCurrent {
            openSelected()
        } else {
            openWhenReady = true
            search(immediately: true)
        }
    }

    /// After typing: offer names and addresses if the caret is in the value
    /// of a from:, to:, cc: or bcc: term.
    func edited(caret: Int) {
        guard let book = app.service?.addressBook,
              let term = QuerySyntax.addressTerm(in: query, caret: caret) else {
            dismissSuggestions()
            return
        }
        let list = book.suggest(term.value, role: term.role)
        if list.map(\.id) != suggestions.map(\.id) { suggestionIndex = 0 }
        suggestions = list
        pointer.rest()
        suggestRange = list.isEmpty ? nil : term.valueRange
    }

    func dismissSuggestions() {
        guard !suggestions.isEmpty else { return }
        suggestions = []
        suggestRange = nil
        suggestionIndex = 0
    }

    /// Arrows, Return/Tab and Esc: the suggestion list takes them while it
    /// is open; otherwise the arrows move through results.
    func command(_ cmd: AppModel.SuggestionCommand) -> Bool {
        if !suggestions.isEmpty {
            switch cmd {
            case .up: suggestionIndex = max(suggestionIndex - 1, 0)
            case .down: suggestionIndex = min(suggestionIndex + 1, suggestions.count - 1)
            case .accept: accept(nil)
            case .dismiss: dismissSuggestions()
            }
            return true
        }
        switch cmd {
        case .up: move(-1); return true
        case .down: move(1); return true
        case .accept, .dismiss: return false
        }
    }

    /// Puts a suggestion (the highlighted one when nil) in place of what was
    /// typed, with a space after it, ready for the next term.
    func accept(_ chosen: AddressSuggestion?) {
        guard let range = suggestRange,
              let s = chosen ?? (suggestions.indices.contains(suggestionIndex) ? suggestions[suggestionIndex] : nil),
              let (text, caret) = AppModel.inserting(s, into: query, at: range) else { return }
        dismissSuggestions()
        query = text
        caretRequest = AppModel.CaretRequest(id: (caretRequest?.id ?? 0) + 1, location: caret)
    }

    func move(_ delta: Int) {
        guard !hits.isEmpty else { return }
        index = min(max(index + delta, 0), hits.count - 1)
    }

    func openSelected() {
        guard hits.indices.contains(index), let url = hits[index].mailURL else {
            NSSound.beep()
            return
        }
        close()
        openURL(url)
    }

    /// Shows this search, with every result, in the main window. With
    /// nothing typed, the window keeps the search it has.
    func showInMailTrawl() {
        let q = query
        close()
        if !QueryParser.isBlank(q) {
            app.dismissSuggestions()
            app.query = q
        }
        showWindow()
    }
}

/// A borderless panel that can take typing without activating MailTrawl, so
/// the app you were in stays frontmost, as with Spotlight.
final class KeyPanel: NSPanel {
    var onCommandReturn: () -> Void = {}

    override var canBecomeKey: Bool { true }

    /// Here rather than on the footer's button, which isn't always there.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if event.type == .keyDown, modifiers == .command, event.charactersIgnoringModifiers == "\r" {
            onCommandReturn()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

@MainActor
final class QuickSearchPanel: NSObject, NSWindowDelegate {
    let model: QuickSearchModel
    let panel: KeyPanel
    private var watch: AnyCancellable?
    static let width: CGFloat = 680

    init(app: AppModel) {
        model = QuickSearchModel(app: app)
        panel = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: QuickSearchLayout.field),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        super.init()
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = true
        panel.delegate = self
        panel.setAccessibilityTitle("MailTrawl Quick Search")
        let host = NSHostingView(rootView: QuickSearchView(quick: model))
        host.sizingOptions = []
        panel.contentView = host
        model.close = { [weak self] in self?.hide() }
        panel.onCommandReturn = { [weak self] in self?.model.showInMailTrawl() }
        // Grow and shrink downward from a fixed top edge as results change.
        watch = model.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.fitHeight() }
        }
    }

    var isShown: Bool { panel.isVisible }

    func toggle() { isShown ? hide() : show() }

    func show() {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let area = screen?.visibleFrame {
            let h = QuickSearchLayout.height(model)
            let top = area.maxY - area.height * 0.18
            panel.setFrame(NSRect(x: area.midX - Self.width / 2, y: top - h, width: Self.width, height: h), display: false)
        }
        panel.makeKeyAndOrderFront(nil)
        model.focus()
        model.reopened()
    }

    func refreshIfShown() {
        if isShown { model.refresh() }
    }

    func hide() {
        model.dismissed()
        panel.orderOut(nil)
    }

    private func fitHeight() {
        guard panel.isVisible else { return }
        let h = QuickSearchLayout.height(model)
        var f = panel.frame
        guard abs(f.height - h) > 0.5 else { return }
        f.origin.y += f.height - h
        f.size.height = h
        panel.setFrame(f, display: true)
    }

    // Clicking anywhere else closes it.
    func windowDidResignKey(_ notification: Notification) { hide() }
}

/// Fixed heights, so the panel's frame can be worked out without layout.
enum QuickSearchLayout {
    /// The red band holding the query field.
    static let field: CGFloat = 64
    static let row: CGFloat = 52
    static let suggestion: CGFloat = 44
    static let message: CGFloat = 48
    static let footer: CGFloat = 30

    @MainActor static func height(_ m: QuickSearchModel) -> CGFloat {
        if !m.suggestions.isEmpty { return field + CGFloat(m.suggestions.count) * suggestion + footer }
        guard m.searched else { return field }
        let body = m.hits.isEmpty ? message : CGFloat(m.hits.count) * row
        return field + body + footer
    }
}

struct QuickSearchView: View {
    @ObservedObject var quick: QuickSearchModel

    var body: some View {
        VStack(spacing: 0) {
            // The MailTrawl band: the boat, then the query field in it.
            HStack(spacing: 12) {
                Image(nsImage: MenuBarIcon.image)
                    .renderingMode(.template)
                    .resizable()
                    .frame(width: 30, height: 23.5)
                    .foregroundStyle(Theme.onBand)
                    .help("MailTrawl")
                    .accessibilityLabel("MailTrawl")
                HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Theme.slate)
                    .accessibilityHidden(true)
                ZStack(alignment: .leading) {
                    if quick.query.isEmpty {
                        Text("Search mail")
                            .font(.system(size: 20))
                            .foregroundStyle(Theme.slate)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    QueryTextField(
                        text: $quick.query,
                        focusRequest: quick.focusRequest,
                        onSubmit: { quick.submit() },
                        onMoveDown: { quick.move(1); return true },
                        onEscape: { quick.close() },
                        onEdit: { caret in quick.edited(caret: caret) },
                        onSuggestionCommand: { cmd in quick.command(cmd) },
                        caretRequest: quick.caretRequest
                    )
                    .accessibilityLabel("Search mail")
                }
                }
                .padding(.horizontal, 12)
                .frame(height: 40)
                .background(RoundedRectangle(cornerRadius: 8).fill(Theme.ground))
            }
            .padding(.horizontal, 12)
            .frame(height: QuickSearchLayout.field)
            .background(Theme.band)

            if !quick.suggestions.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(quick.suggestions.enumerated()), id: \.element.id) { i, s in
                        SuggestionRow(suggestion: s, selected: i == quick.suggestionIndex)
                            .frame(height: QuickSearchLayout.suggestion)
                            .contentShape(Rectangle())
                            .onTapGesture { quick.accept(s) }
                            .onContinuousHover { if case .active = $0 { quick.suggestionHovered(i) } }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Address suggestions")
                Text("↑↓ choose · Return or Tab insert · Esc close")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.slate)
                    .padding(.horizontal, 18)
                    .frame(maxWidth: .infinity, minHeight: QuickSearchLayout.footer,
                           maxHeight: QuickSearchLayout.footer, alignment: .leading)
                    .overlay(alignment: .top) { Rule() }
            } else if quick.searched {
                if quick.hits.isEmpty {
                    Group {
                        if quick.error != nil {
                            Label(quick.emptyText, systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(Theme.warning)
                        } else {
                            Text(quick.emptyText).foregroundStyle(Theme.slate)
                        }
                    }
                        .font(.system(size: 13))
                        .padding(.horizontal, 18)
                        .frame(maxWidth: .infinity, minHeight: QuickSearchLayout.message,
                               maxHeight: QuickSearchLayout.message, alignment: .leading)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(quick.hits.enumerated()), id: \.element.id) { i, hit in
                            QuickRow(hit: hit, selected: i == quick.index)
                                .contentShape(Rectangle())
                                .onTapGesture { quick.index = i; quick.openSelected() }
                                .onContinuousHover { if case .active = $0 { quick.rowHovered(i) } }
                        }
                    }
                }
                QuickFooter(quick: quick)
            }
        }
        .frame(width: QuickSearchPanel.width)
        .background(Theme.ground)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.rule))
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

private struct QuickRow: View {
    let hit: SearchHit
    let selected: Bool

    private var primary: Color { selected ? Theme.onInk : Theme.ink }
    private var secondary: Color { selected ? Theme.onInk.opacity(0.72) : Theme.slate }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(hit.fromDisplay)
                    .font(.system(size: 13, weight: hit.read ? .medium : .bold))
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(QuickRow.date(hit.date))
                    .font(.tabular(11.5))
                    .foregroundStyle(secondary)
            }
            Text(Highlight.display(hit.subject.isEmpty ? "(no subject)" : hit.subject))
                .font(.system(size: 12.5))
                .foregroundStyle(secondary)
                .lineLimit(1)
        }
        .foregroundStyle(primary)
        .padding(.horizontal, 18)
        .frame(height: QuickSearchLayout.row)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? Theme.ink : Color.clear)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    /// Time today, "Dec 14" this year, "Dec 14, 2021" before.
    static func date(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return d.formatted(date: .omitted, time: .shortened) }
        if cal.component(.year, from: d) == cal.component(.year, from: Date()) {
            return d.formatted(.dateTime.month(.abbreviated).day())
        }
        return d.formatted(.dateTime.month(.abbreviated).day().year())
    }
}

private struct QuickFooter: View {
    @ObservedObject var quick: QuickSearchModel

    var body: some View {
        HStack(spacing: 14) {
            if let error = quick.error {
                // The rows above are the previous search's.
                if !quick.hits.isEmpty {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.warning)
                        .lineLimit(1)
                }
            } else {
                Text(quick.countText)
                    .font(.tabular(11))
            }
            Spacer()
            if !quick.hits.isEmpty, quick.error == nil { Text("↩ Open in Mail") }
            Button("⌘↩ Show all in MailTrawl") { quick.showInMailTrawl() }
                .buttonStyle(.plain)
                .underline()
        }
        .font(.system(size: 11))
        .foregroundStyle(Theme.slate)
        .padding(.horizontal, 18)
        .frame(height: QuickSearchLayout.footer)
        .overlay(alignment: .top) { Rule() }
    }
}
