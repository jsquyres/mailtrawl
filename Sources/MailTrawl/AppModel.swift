import AppKit
import Foundation
import MailTrawlCore

@MainActor
final class AppModel: ObservableObject {
    // MARK: Query and the Fields panel (two views of one query)

    @Published var query = "" {
        didSet {
            guard query != oldValue else { return }
            if !applyingForm { readForm() }
            scheduleSearch()
        }
    }
    /// The Fields panel's view of `query`.
    @Published private(set) var form = SearchForm()
    /// Set when `query` can't be shown in the Fields panel; the panel is
    /// disabled and shows this.
    @Published private(set) var formBlockedReason: String?
    @Published var showFields = UserDefaults.standard.bool(forKey: "showFields") {
        didSet { UserDefaults.standard.set(showFields, forKey: "showFields") }
    }
    private var applyingForm = false

    /// The results list's share of the window width.
    @Published var splitFraction: Double = (UserDefaults.standard.object(forKey: "splitFraction") as? Double) ?? 0.6 {
        didSet { UserDefaults.standard.set(splitFraction, forKey: "splitFraction") }
    }
    var splitDragStart: Double?

    /// Bumped to put keyboard focus in the query field.
    @Published private(set) var queryFocusRequest = 0
    func requestQueryFocus() { queryFocusRequest += 1 }
    /// Bumped to put keyboard focus in the results list.
    @Published private(set) var resultsFocusRequest = 0
    func requestResultsFocus() { resultsFocusRequest += 1 }

    // MARK: Results

    @Published private(set) var hits: [SearchHit] = []
    @Published private(set) var totalCount = 0
    @Published private(set) var highlightTerms: [String] = []
    @Published private(set) var queryError: String?
    @Published private(set) var searchMillis: Int?
    @Published private(set) var searching = false
    @Published var selection: SearchHit.ID? {
        didSet { if selection != oldValue { loadPreview() } }
    }
    @Published var includeHidden = UserDefaults.standard.bool(forKey: "includeHidden") {
        didSet {
            UserDefaults.standard.set(includeHidden, forKey: "includeHidden")
            scheduleSearch(immediately: true)
            quickPanel?.refreshIfShown()
        }
    }
    @Published var showHelp = false

    // MARK: Contacts

    enum ContactsState: Equatable {
        case off, asking, loading, denied, failed(String)
        /// Cards read, and how many matched an address in mail.
        case loaded(cards: Int, matched: Int, used: Int)
    }

    /// Add names, nicknames and contact groupings from macOS Contacts to
    /// address suggestions. Off unless turned on in Settings.
    @Published var useContacts = UserDefaults.standard.bool(forKey: "useContacts") {
        didSet {
            guard useContacts != oldValue else { return }
            UserDefaults.standard.set(useContacts, forKey: "useContacts")
            applyContacts()
        }
    }
    @Published private(set) var contactsState: ContactsState = .off
    private var contactsObserver: NSObjectProtocol?
    private var activeObserver: NSObjectProtocol?
    private var contactsGeneration = 0

    /// Brings suggestions in line with the Contacts setting: asks for
    /// permission the first time, then reads every card in the background.
    func applyContacts() {
        contactsGeneration += 1
        let generation = contactsGeneration
        guard useContacts else {
            contactsState = .off
            service?.setContacts(nil)
            if let o = contactsObserver { NotificationCenter.default.removeObserver(o); contactsObserver = nil }
            return
        }
        if activeObserver == nil {
            // Access granted in System Settings takes effect on return.
            activeObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.useContacts, self.contactsState == .denied,
                          ContactsSource.access != .denied else { return }
                    self.applyContacts()
                }
            }
        }
        if contactsObserver == nil {
            contactsObserver = NotificationCenter.default.addObserver(
                forName: .CNContactStoreDidChange, object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.applyContacts() }
            }
        }
        // Development aid: `-MailTrawlTestContact 'Name|nickname|a@x,b@y'`
        // stands in for Contacts, without asking for access.
        if let t = UserDefaults.standard.string(forKey: "MailTrawlTestContact") {
            let p = t.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            let card = ContactCard(name: p[0], nickname: p.count > 1 ? p[1] : "",
                                   emails: p.count > 2 ? p[2].split(separator: ",").map(String.init) : [])
            service?.setContacts([card])
            contactsState = .loaded(cards: 1, matched: 0, used: 0)
            return
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            switch ContactsSource.access {
            case .denied:
                contactsState = .denied
                service?.setContacts(nil)
                return
            case .notAsked:
                contactsState = .asking
                guard await ContactsSource.requestAccess() else {
                    if generation == contactsGeneration { contactsState = .denied }
                    return
                }
            case .allowed:
                break
            }
            guard generation == contactsGeneration else { return }
            if case .loaded = contactsState {} else { contactsState = .loading }
            let result = await Task.detached(priority: .utility) { Result { try ContactsSource.loadCards() } }.value
            guard generation == contactsGeneration, useContacts else { return }
            switch result {
            case .success(let cards):
                service?.setContacts(cards)
                // How many matched is known once the book is rebuilt.
                contactsState = .loaded(cards: cards.count, matched: service?.addressBook?.contactsMatched ?? 0,
                                        used: service?.addressBook?.contactsUsed ?? 0)
            case .failure(let error):
                contactsState = .failed(error.localizedDescription)
                service?.setContacts(nil)
            }
        }
    }

    /// Called when the service has a new address book.
    private func addressBookChanged() {
        if case .loaded(let cards, _, _) = contactsState, let book = service?.addressBook {
            contactsState = .loaded(cards: cards, matched: book.contactsMatched, used: book.contactsUsed)
        }
    }

    // MARK: Year route

    /// Matches per year for the current query (date limits ignored).
    @Published private(set) var yearCounts: [Int: Int] = [:]
    /// The counts belong to an earlier search than the results shown, and
    /// have for long enough to say so.
    @Published private(set) var yearCountsStale = false

    private struct CountedSearch: Equatable {
        let query: String
        let includeHidden: Bool
    }
    /// The search whose results are shown, and the one the counts are for.
    private var shownSearch: CountedSearch?
    private var countedSearch: CountedSearch?

    /// Whether the results shown are for the search as it now stands, rather
    /// than one still waiting to run.
    /// Nothing to search for yet, even if something is typed ("from:").
    var queryIsBlank: Bool { QueryParser.isBlank(query) }

    var resultsAreCurrent: Bool { shownSearch == CountedSearch(query: query, includeHidden: includeHidden) }
    private var staleTimer: Task<Void, Never>?

    /// Starts the clock on out-of-date counts. A quick count query beats it,
    /// so the year line doesn't flicker; typing on doesn't restart it.
    private func countsFellBehind() {
        guard staleTimer == nil else { return }
        staleTimer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            self?.yearCountsStale = true
        }
    }

    private func countsCaughtUp() {
        staleTimer?.cancel()
        staleTimer = nil
        if yearCountsStale { yearCountsStale = false }
    }
    /// Matches per year for the year headers, honouring the search's date
    /// limits. Needed only when the list is cut off; otherwise the headers
    /// count the rows shown, which is exact.
    @Published private(set) var headerYearCounts: [Int: Int] = [:]

    /// The message count a year's header shows.
    func headerCount(year: Int, shown: Int) -> Int {
        totalCount > hits.count ? max(shown, headerYearCounts[year] ?? shown) : shown
    }
    /// Years the archive spans.
    @Published private(set) var archiveYears: ClosedRange<Int>?

    // MARK: Preview

    enum Preview: Equatable {
        case none
        case loading
        case message(ParsedMessage)
        case notDownloaded
        case unavailable(String)
    }
    @Published private(set) var preview: Preview = .none
    private var previewTask: Task<Void, Never>?

    // MARK: Index, access, accounts

    @Published private(set) var status = IndexStatus(activity: .starting, messageCount: 0, lastUpdate: nil)
    enum Access: Equatable { case checking, granted, needsFullDiskAccess, noMailData(String) }
    @Published private(set) var access: Access = .checking
    @Published private(set) var startupError: String?
    @Published private(set) var accounts: [AccountChoice] = []
    @Published private(set) var folders: [String] = []
    @Published private(set) var accountNames: [String] = []

    struct AccountChoice: Identifiable, Hashable {
        let id: String
        let name: String
        var included: Bool
        var indexedCount: Int
    }

    var resultLimit = 1000
    private(set) var service: IndexService?
    private var searchTask: Task<Void, Never>?
    /// Stops the repeated access checks; nil when there are none.
    private var stopAccessChecks: (() -> Void)?
    private var lastSeenUpdate: Date?

    /// The one model, shared by the windows, the menu bar and the hotkey.
    static let shared = AppModel()

    init() {
        checkAccess()
    }

    /// For tests: works with the given service, and never looks at Mail.
    init(service: IndexService) {
        self.service = service
        access = .granted
    }

    // MARK: Menu bar and quick search (see MenuBar.swift)

    /// The shortcut opens MailTrawl from any app. On unless turned off in Settings.
    @Published var quickSearchEnabled = UserDefaults.standard.object(forKey: "quickSearchEnabled") as? Bool ?? true {
        didSet {
            guard quickSearchEnabled != oldValue else { return }
            UserDefaults.standard.set(quickSearchEnabled, forKey: "quickSearchEnabled")
            applyShortcut()
        }
    }
    /// Changed with `changeShortcut(to:)`.
    @Published var shortcut = Shortcut(saved: UserDefaults.standard.object(forKey: "shortcut")) ?? .standard
    /// What the shortcut opens.
    enum HotKeyTarget: String, CaseIterable, Identifiable {
        case quickSearch, fullWindow
        var id: String { rawValue }
        var label: String { self == .quickSearch ? "Quick search" : "Full window" }
    }
    @Published var hotKeyTarget = HotKeyTarget(rawValue: UserDefaults.standard.string(forKey: "hotKeyTarget") ?? "") ?? .quickSearch {
        didSet { UserDefaults.standard.set(hotKeyTarget.rawValue, forKey: "hotKeyTarget") }
    }
    /// Why the shortcut last asked for doesn't work, in a sentence.
    @Published var hotKeyFailure: String?
    @Published var loginItemError: String?
    /// Whether MailTrawl is in the Dock and the app switcher. macOS has no way
    /// to be in only one of them.
    @Published var showInDock = UserDefaults.standard.bool(forKey: "showInDock") {
        didSet {
            guard showInDock != oldValue else { return }
            UserDefaults.standard.set(showInDock, forKey: "showInDock")
            applyDockSetting()
        }
    }
    /// Tests put their own here.
    var setActivationPolicy: (NSApplication.ActivationPolicy) -> Void = { NSApp.setActivationPolicy($0) }
    /// Registers keys with macOS and returns what undoes it. Tests put their own here.
    var registerHotKey: (Shortcut, @escaping () -> Void) throws -> () -> Void = { try HotKey.register($0, handler: $1) }
    var unregisterHotKey: (() -> Void)?
    var quickPanel: QuickSearchPanel?
    var openMainWindow: (() -> Void)?
    var closeMainWindow: (() -> Void)?
    /// Set when macOS started MailTrawl at login; read once.
    var launchedAtLogin = false

    /// When that was, if it did.
    var loginLaunch: Date?

    func takeLoginLaunch() -> Bool {
        defer { launchedAtLogin = false }
        return launchedAtLogin
    }

    // MARK: Startup and Full Disk Access

    /// Finds Mail's data, or throws why it can't. Tests put their own here.
    var locateMail: () throws -> Void = { _ = try MailLibrary() }

    /// Works out whether Mail's data can be read. While it can't, this runs
    /// again every two seconds, and shows the reason of the moment: with
    /// access granted, Mail may still need setting up.
    func checkAccess() {
        let now: Access
        do {
            try locateMail()
            now = .granted
        } catch MailLibrary.LocateError.noAccess {
            now = .needsFullDiskAccess
        } catch {
            now = .noMailData("\(error)")
        }
        if access != now { access = now }
        if now == .granted {
            stopAccessChecks?()
            stopAccessChecks = nil
            startService()
        } else {
            pollForAccess()
        }
    }

    /// Calls something every so many seconds, and returns how to stop that.
    /// Tests put their own here, and call it when they like.
    var repeating: (TimeInterval, @escaping @MainActor () -> Void) -> () -> Void = { seconds, action in
        let timer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: true) { _ in
            // The timer fires on the main run loop.
            MainActor.assumeIsolated { action() }
        }
        return { timer.invalidate() }
    }

    /// While blocked, check again every two seconds so granting access in
    /// System Settings is picked up without a click.
    private func pollForAccess() {
        guard stopAccessChecks == nil else { return }
        stopAccessChecks = repeating(2) { [weak self] in
            guard let self, self.access != .granted else { return }
            self.checkAccess()
        }
    }

    private func startService() {
        guard service == nil else { return }
        do {
            let store = try IndexStore()
            let svc = IndexService(store: store)
            svc.onStatus = { [weak self] s in
                Task { @MainActor in self?.statusChanged(s) }
            }
            svc.onAddressBook = { [weak self] in
                Task { @MainActor in self?.addressBookChanged() }
            }
            service = svc
            status = svc.status
            svc.start()
            applyContacts()
            refreshLists()
            // Development aid: `MailTrawl -MailTrawlInitialQuery 'from:x'` starts with a search.
            if let q = UserDefaults.standard.string(forKey: "MailTrawlInitialQuery") {
                query = q
                if UserDefaults.standard.bool(forKey: "MailTrawlSelectFirst") {
                    Task { @MainActor [weak self] in
                        for _ in 0..<40 where self?.hits.isEmpty ?? false {
                            try? await Task.sleep(nanoseconds: 250_000_000)
                        }
                        self?.selection = self?.hits.first?.id
                        // Development aid: `-MailTrawlFocusResults YES` then moves focus to the list.
                        if UserDefaults.standard.bool(forKey: "MailTrawlFocusResults") {
                            try? await Task.sleep(nanoseconds: 300_000_000)
                            self?.requestResultsFocus()
                        }
                        // Development aid: `-MailTrawlDeactivate YES` leaves the window inactive.
                        if UserDefaults.standard.bool(forKey: "MailTrawlDeactivate") {
                            try? await Task.sleep(nanoseconds: 500_000_000)
                            NSApp.deactivate()
                        }
                    }
                }
            }
            // Development aid: `-MailTrawlTypeQuery 'text'` types it one key at a time.
            if let t = UserDefaults.standard.string(forKey: "MailTrawlTypeQuery") {
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    for ch in t {
                        guard let self else { return }
                        self.query.append(ch)
                        self.queryEdited(caret: (self.query as NSString).length)
                        try? await Task.sleep(nanoseconds: 180_000_000)
                    }
                }
            }
            // Development aid: `-MailTrawlTypeFrom 'text'` types into the panel's From field.
            if let t = UserDefaults.standard.string(forKey: "MailTrawlTypeFrom") {
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    for ch in t {
                        guard let self else { return }
                        self.editForm { $0.from.append(ch) }
                        self.formAddressEdited(.from)
                        try? await Task.sleep(nanoseconds: 180_000_000)
                    }
                }
            }
            if UserDefaults.standard.bool(forKey: "MailTrawlShowHelp") {
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    // A popover closes when the app isn't frontmost; wait for it.
                    for _ in 0..<40 where !NSApp.isActive { try? await Task.sleep(nanoseconds: 250_000_000) }
                    self?.showHelp = true
                }
            }
            scheduleSearch(immediately: true)
        } catch {
            startupError = "MailTrawl couldn't open its index: \(error)"
        }
    }

    func stop() { service?.stop() }

    func statusChanged(_ s: IndexStatus) {
        status = s
        if case .idle = s.activity, s.lastUpdate != lastSeenUpdate {
            lastSeenUpdate = s.lastUpdate
            refreshLists()
            scheduleSearch(immediately: true)
            // Mail may have downloaded or changed the message being shown.
            loadPreview(again: true)
            quickPanel?.refreshIfShown()
        } else if case .indexing(let done, _) = s.activity, done > 0, done % 5000 == 0 {
            scheduleSearch(immediately: true)
        }
    }

    func openFullDiskAccessSettings() {
        let urls = [
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles",
            "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles",
        ]
        for s in urls {
            if let u = URL(string: s), NSWorkspace.shared.open(u) { return }
        }
    }

    func revealAppInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    func relaunch() {
        let path = Bundle.main.bundlePath
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 0.5; /usr/bin/open \"$0\"", path]
        try? task.run()
        NSApp.terminate(nil)
    }

    // MARK: Fields panel sync

    private func readForm() {
        switch SearchForm.read(query) {
        case .form(let f):
            form = f
            formBlockedReason = nil
        case .unrepresentable(let why):
            formBlockedReason = why
        }
    }

    /// Applies a change made in the Fields panel and rewrites the query.
    func editForm(_ change: (inout SearchForm) -> Void) {
        guard formBlockedReason == nil else { return }
        var f = form
        change(&f)
        form = f
        // The query is written anew, so a list open for a place in the old
        // one no longer belongs anywhere.
        if case .query = suggestTarget { dismissSuggestions() }
        applyingForm = true
        query = f.query()
        applyingForm = false
    }

    func clearSearch() {
        dismissSuggestions()
        query = ""
        form = SearchForm()
        formBlockedReason = nil
    }

    // MARK: Suggestions

    /// The Fields panel's address fields.
    enum FormAddress: Hashable { case from, to }

    /// Where the open suggestion list belongs: the value of a term
    /// in the query (its range, to replace), or a Fields panel field.
    enum SuggestTarget: Equatable {
        case query(NSRange)
        case form(FormAddress)
    }

    enum SuggestionCommand { case up, down, accept, dismiss }

    /// A request to put the query caret at `location` (after a suggestion
    /// is inserted). `id` makes each request distinct.
    struct CaretRequest: Equatable { let id: Int; let location: Int }

    @Published private(set) var suggestions: [Suggestion] = []
    @Published private(set) var suggestTarget: SuggestTarget?
    /// The query the open list was made for; its range means nothing in another.
    private var suggestQuery = ""
    let pointer = PointerGate()
    @Published var suggestionIndex = 0
    @Published private(set) var queryCaretRequest: CaretRequest?

    private func showSuggestions(_ list: [Suggestion], for target: SuggestTarget) {
        guard !list.isEmpty else { dismissSuggestions(); return }
        if list.map(\.id) != suggestions.map(\.id) { suggestionIndex = 0 }
        suggestions = list
        suggestTarget = target
        suggestQuery = query
        pointer.rest()
    }

    /// The pointer is over a suggestion: highlight it, if it went there itself.
    func suggestionHovered(_ i: Int) {
        if pointer.moved() { suggestionIndex = i }
    }

    func dismissSuggestions() {
        guard suggestTarget != nil || !suggestions.isEmpty else { return }
        suggestions = []
        suggestTarget = nil
        suggestionIndex = 0
    }

    /// The answers known for account:, folder: and the like.
    static func answers(accounts: [AccountChoice], folders: [String], years: ClosedRange<Int>?) -> KeywordChoices {
        KeywordChoices(accounts: accounts.filter(\.included).map { ($0.name, $0.indexedCount) },
                       folders: folders, years: years)
    }

    /// What to offer for the value being typed at `caret` in a query, and the
    /// range to replace with it; nil when there is nothing. Quick search
    /// uses this too.
    func suggestions(in query: String, caret: Int) -> (list: [Suggestion], range: NSRange)? {
        let list: [Suggestion]
        let range: NSRange
        if let term = QuerySyntax.addressTerm(in: query, caret: caret) {
            list = service?.addressBook?.suggest(term.value, role: term.role).map(Suggestion.address) ?? []
            range = term.valueRange
        } else if let term = QuerySyntax.valueTerm(in: query, caret: caret) {
            list = Self.answers(accounts: accounts, folders: folders, years: archiveYears)
                .suggest(term.field, term.value, quoted: term.quoted).map(Suggestion.choice)
            range = term.valueRange
        } else {
            return nil
        }
        return list.isEmpty ? nil : (list, range)
    }

    /// The query was edited by typing; offer suggestions for the value at the
    /// caret, if there are any.
    func queryEdited(caret: Int) {
        guard let (list, range) = suggestions(in: query, caret: caret) else {
            if case .query = suggestTarget { dismissSuggestions() }
            return
        }
        showSuggestions(list, for: .query(range))
    }

    /// A Fields panel address field was edited by typing.
    func formAddressEdited(_ field: FormAddress) {
        let value = (field == .from ? form.from : form.to).trimmingCharacters(in: .whitespaces)
        // A finished quoted name, or nothing to go on.
        let done = (value.count >= 2 && value.hasPrefix("\"") && value.hasSuffix("\""))
            || value.contains(" OR ")
        guard !done, let book = service?.addressBook, !value.isEmpty else {
            dismissSuggestions()
            return
        }
        showSuggestions(book.suggest(value, role: field == .from ? .from : .to).map(Suggestion.address), for: .form(field))
    }

    /// Keyboard handling while a list is open. Returns false when there is
    /// no list for `target`, so the key does its usual job.
    func suggestionCommand(_ cmd: SuggestionCommand, queryField: Bool = false, form field: FormAddress? = nil) -> Bool {
        guard !suggestions.isEmpty, let target = suggestTarget else { return false }
        switch target {
        case .query:
            guard queryField else { return false }
            guard query == suggestQuery else { dismissSuggestions(); return false }
        case .form(let f): guard f == field else { return false }
        }
        switch cmd {
        case .up: suggestionIndex = max(suggestionIndex - 1, 0)
        case .down: suggestionIndex = min(suggestionIndex + 1, suggestions.count - 1)
        case .accept: acceptSuggestion(nil)
        case .dismiss: dismissSuggestions()
        }
        return true
    }

    /// `query` with a suggestion's value in place of `range` and a space
    /// after it, and where the caret goes: ready for the next term.
    static func inserting(_ s: Suggestion, into query: String, at range: NSRange) -> (String, Int)? {
        let ns = query as NSString
        guard NSMaxRange(range) <= ns.length else { return nil }
        let after = NSMaxRange(range)
        let spaceFollows = after < ns.length && ns.character(at: after) == 0x20
        let insert = s.queryValue + (spaceFollows ? "" : " ")
        let text = ns.replacingCharacters(in: range, with: insert)
        return (text, range.location + (insert as NSString).length + (spaceFollows ? 1 : 0))
    }

    /// Puts a suggestion (the highlighted one when nil) into the query or
    /// the Fields panel.
    func acceptSuggestion(_ chosen: Suggestion?) {
        guard let target = suggestTarget,
              let s = chosen ?? (suggestions.indices.contains(suggestionIndex) ? suggestions[suggestionIndex] : nil)
        else { return }
        dismissSuggestions()
        switch target {
        case .query(let range):
            guard query == suggestQuery, let (text, caret) = Self.inserting(s, into: query, at: range) else { return }
            query = text
            requestQueryFocus()
            queryCaretRequest = CaretRequest(id: (queryCaretRequest?.id ?? 0) + 1, location: caret)
        case .form(let field):
            guard case .address(let a) = s else { return } // the form's lists have nothing else
            editForm { if field == .from { $0.from = a.formValue } else { $0.to = a.formValue } }
        }
    }

    // MARK: Year route

    var selectedYears: ClosedRange<Int>? {
        guard formBlockedReason == nil else { return nil }
        let cal = Calendar.mail
        let lo = form.after.map { cal.component(.year, from: $0) }
        let hi = form.through.map { cal.component(.year, from: $0) }
        switch (lo, hi) {
        case (nil, nil): return nil
        case (let l?, nil): return l...max(l, archiveYears?.upperBound ?? l)
        case (nil, let h?): return min(h, archiveYears?.lowerBound ?? h)...h
        case (let l?, let h?): return min(l, h)...max(l, h)
        }
    }

    /// Restricts the search to whole years (from the year route).
    func selectYears(_ years: ClosedRange<Int>?) {
        editForm { f in
            guard let years else {
                f.after = nil
                f.through = nil
                return
            }
            let cal = Calendar.mail
            f.after = cal.date(from: DateComponents(year: years.lowerBound, month: 1, day: 1))
            f.through = cal.date(from: DateComponents(year: years.upperBound, month: 12, day: 31))
        }
    }

    // MARK: Search

    func scheduleSearch(immediately: Bool = false) {
        searchTask?.cancel()
        let q = query
        let hidden = includeHidden
        guard let store = service?.store else { return }
        let limit = resultLimit
        searchTask = Task { [weak self] in
            if !immediately { try? await Task.sleep(nanoseconds: 150_000_000) }
            guard !Task.isCancelled else { return }
            self?.searching = true
            let started = Date()
            let outcome = await CancelToken.run(priority: .userInitiated) { token in
                try store.search(q, limit: limit, includeHidden: hidden, cancel: token)
            }
            guard !Task.isCancelled, let self else { return }
            self.searching = false
            switch outcome {
            case .success(let r):
                self.hits = r.hits
                self.totalCount = r.totalCount
                let search = CountedSearch(query: q, includeHidden: hidden)
                self.shownSearch = search
                if search != self.countedSearch {
                    self.headerYearCounts = [:]
                    self.countsFellBehind()
                }
                self.highlightTerms = r.highlightTerms
                self.queryError = nil
                self.searchMillis = Int(Date().timeIntervalSince(started) * 1000)
                if let s = self.selection, !r.hits.contains(where: { $0.id == s }) { self.selection = nil }
            case .failure(let e):
                // Keep the previous results while the user is mid-typing.
                if let qe = e as? QueryError {
                    self.queryError = qe.message
                } else if let se = e as? SQLiteError, se.message.contains("fts5") {
                    self.queryError = "MailTrawl can't search for that exact text."
                } else {
                    self.queryError = "\(e)"
                }
                // Those results' counts stay too, unless still to be fetched.
                if self.shownSearch == self.countedSearch { return }
            }
            guard let shown = self.shownSearch else { return }
            let cutOff = self.totalCount > self.hits.count
            let counted = await CancelToken.run(priority: .utility) { token -> ([Int: Int], [Int: Int]) in
                let all = try store.yearCounts(shown.query, includeHidden: shown.includeHidden, cancel: token)
                guard cutOff else { return (all, [:]) }
                // Without a date limit, setting dates aside changes nothing.
                guard IndexStore.hasDateLimit(shown.query) else { return (all, all) }
                return (all, try store.yearCounts(shown.query, includeHidden: shown.includeHidden,
                                                  keepingDates: true, cancel: token))
            }
            guard !Task.isCancelled else { return }
            let (counts, headerCounts) = (try? counted.get()) ?? ([:], [:])
            self.yearCounts = counts
            self.headerYearCounts = headerCounts
            self.countedSearch = shown
            self.countsCaughtUp()
        }
    }

    /// Moves the selection up or down the results.
    func moveSelection(_ delta: Int) {
        guard !hits.isEmpty else { return }
        guard let cur = selection, let i = hits.firstIndex(where: { $0.id == cur }) else {
            selection = hits.first?.id
            return
        }
        selection = hits[min(max(i + delta, 0), hits.count - 1)].id
    }

    func hit(_ id: SearchHit.ID?) -> SearchHit? {
        guard let id else { return nil }
        return hits.first { $0.id == id }
    }

    private var lastOpen: (id: SearchHit.ID, at: Date)?

    func open(_ id: SearchHit.ID?) {
        guard let h = hit(id) else { return }
        // Return may reach both the list's primary action and our key handler.
        if let last = lastOpen, last.id == h.id, Date().timeIntervalSince(last.at) < 0.5 { return }
        lastOpen = (h.id, Date())
        guard let url = h.mailURL else {
            NSSound.beep()
            return
        }
        NSWorkspace.shared.open(url)
    }

    func copyMessageLink(_ id: SearchHit.ID?) {
        guard let s = hit(id)?.mailURL?.absoluteString else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }

    // MARK: Preview

    /// Reads a message for the preview. Tests put their own here.
    var readMessage: @Sendable (IndexService, Int64) -> IndexService.MessageContent = { $0.loadMessage($1) }

    /// Shows the selected message. `again` re-reads the one already shown,
    /// leaving it in place until then, and for good if it's unchanged.
    private func loadPreview(again: Bool = false) {
        previewTask?.cancel()
        guard let id = selection, let service else {
            preview = .none
            return
        }
        if !again { preview = .loading }
        let read = readMessage
        previewTask = Task { [weak self] in
            let content = await Task.detached(priority: .userInitiated) { read(service, id) }.value
            guard !Task.isCancelled, let self, self.selection == id else { return }
            let new: Preview
            switch content {
            case .message(let m): new = .message(m)
            case .notDownloaded: new = .notDownloaded
            case .unavailable(let why): new = .unavailable(why)
            }
            if new != self.preview { self.preview = new }
        }
    }

    // MARK: Accounts and lists

    /// Identifies the latest refresh; an older one's results are dropped.
    private var listsGeneration = 0

    /// Reloads the account, folder and year lists. The queries scan the
    /// whole index, so they run off the main thread.
    func refreshLists() {
        guard let service else { return }
        let store = service.store
        listsGeneration += 1
        let generation = listsGeneration
        Task.detached(priority: .userInitiated) {
            let known = store.accounts()
            let indexed = Dictionary(known.map { ($0.id, $0.messageCount) }, uniquingKeysWith: { a, _ in a })
            let excluded = service.excludedAccounts // counts a choice not saved yet
            let choices = service.mailAccounts().map {
                AccountChoice(id: $0.id, name: $0.name, included: !excluded.contains($0.id),
                              indexedCount: indexed[$0.id] ?? 0)
            }
            let folders = store.folders(excluding: excluded)
            let names = known.filter { !excluded.contains($0.id) }.map(\.name)
            await MainActor.run { [weak self] in
                guard let self, generation == self.listsGeneration else { return }
                self.accounts = choices
                self.folders = folders
                self.accountNames = names
            }
            let all = (try? store.yearCounts("", includeHidden: true)) ?? [:]
            let thisYear = Calendar.mail.component(.year, from: Date())
            let years = all.filter { $0.key >= 1980 && $0.key <= thisYear && $0.value > 0 }.map(\.key)
            let range = years.min().map { $0...max(thisYear, years.max()!) }
            await MainActor.run { [weak self] in self?.archiveYears = range }
        }
    }

    func setIncluded(_ id: String, _ included: Bool) {
        guard let service else { return }
        if let i = accounts.firstIndex(where: { $0.id == id }) { accounts[i].included = included }
        listsGeneration += 1 // a refresh already under way has the old choice
        // Change just this one: an excluded account may be missing from the
        // list for now (turned off in Mail, say), and must stay excluded.
        var excluded = service.excludedAccounts
        if included { excluded.remove(id) } else { excluded.insert(id) }
        service.setExcludedAccounts(excluded)
    }

    func recheckEverything() {
        service?.request(full: true)
    }
}
