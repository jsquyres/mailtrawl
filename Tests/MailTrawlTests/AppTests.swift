import AppKit
import Carbon.HIToolbox
import SwiftUI
import Testing
@testable import MailTrawl
@testable import MailTrawlCore

/// An app model over a throwaway index of made-up messages. Nothing here
/// starts the indexing service or looks at the real Mail folder.
@MainActor
final class TestApp {
    static let account = "11111111-1111-1111-1111-111111111111"
    let dir: URL
    let store: IndexStore
    let model: AppModel

    init() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("mailtrawl-app-\(UUID().uuidString)")
        store = try IndexStore(path: dir.appendingPathComponent("index.sqlite").path)
        try store.syncMailboxes([MailLibrary.Mailbox(id: 1, url: "imap://\(Self.account)/INBOX", accountID: Self.account,
                                                     folder: "INBOX", dataDir: nil)], accountNames: [:])
        model = AppModel(service: IndexService(store: store, openLibrary: { throw CancellationError() }))
        try add(1, "apple pie")
        try add(2, "apple tart")
        try add(3, "apricot")
    }

    deinit { try? FileManager.default.removeItem(at: dir) }

    /// Later ids are newer.
    func add(_ id: Int64, _ subject: String) throws {
        var m = ParsedMessage()
        m.subject = subject
        m.messageID = "<m\(id)@example.com>"
        try store.write([IndexDocument(rowid: id, mailbox: 1, date: 1_700_000_000 + id, read: true, flagged: false,
                                       message: m, fileSize: 1, fileMtime: 1)])
    }

    func quick() -> (QuickSearchModel, Opened) {
        let q = QuickSearchModel(app: model)
        let o = Opened()
        q.openURL = { o.urls.append($0.absoluteString) }
        return (q, o)
    }

    final class Opened { var urls: [String] = [] }
}

/// Waits for a search to land. The deadline only stops a broken build from
/// hanging; it is far longer than a search of three messages takes.
@MainActor
func settle(_ done: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(30)
    while !done(), Date() < deadline { try? await Task.sleep(nanoseconds: 5_000_000) }
    return done()
}

@MainActor
struct QuickSearchTests {
    /// Typing on and pressing Return at once opens the new query's first
    /// result, not the one on screen from the shorter query.
    @Test func returnWaitsForItsOwnResults() async throws {
        let t = try TestApp()
        let (q, opened) = t.quick()
        q.query = "ap*"
        #expect(await settle { q.hits.first?.id == 3 })
        q.query = "apple"
        #expect(q.hits.first?.id == 3) // still the old results
        q.submit()
        #expect(opened.urls.isEmpty)
        #expect(await settle { !opened.urls.isEmpty })
        #expect(opened.urls.count == 1 && opened.urls[0].contains("m2@example.com"))
    }

    @Test func returnOpensTheSelectedResult() async throws {
        let t = try TestApp()
        let (q, opened) = t.quick()
        q.query = "apple"
        #expect(await settle { q.hits.count == 2 })
        q.move(1)
        q.submit()
        #expect(opened.urls.count == 1 && opened.urls[0].contains("m1@example.com"))
    }

    @Test func typingAfterReturnCallsItOff() async throws {
        let t = try TestApp()
        let (q, opened) = t.quick()
        q.query = "apple"
        q.submit()
        q.query = "apricot"
        #expect(await settle { q.hits.first?.id == 3 })
        #expect(opened.urls.isEmpty)
    }

    /// Esc, or a click elsewhere, before the results are in.
    @Test func closingCallsOffReturn() async throws {
        let t = try TestApp()
        let panel = QuickSearchPanel(app: t.model)
        var opened: [URL] = []
        panel.model.openURL = { opened.append($0) }
        panel.model.query = "apple"
        panel.model.submit()
        #expect(panel.model.openWhenReady)
        panel.hide()
        #expect(!panel.model.openWhenReady)
        panel.model.reopened()
        #expect(await settle { panel.model.hits.count == 2 })
        #expect(opened.isEmpty)
        // Opening one, which closes the panel too, still works.
        panel.model.submit()
        #expect(opened.count == 1)
    }

    @Test func rowsAppearingUnderThePointerAreNotChosen() async throws {
        let t = try TestApp()
        let (q, _) = t.quick()
        var at = CGPoint(x: 5, y: 5)
        q.pointer.location = { at }
        q.reopened()
        at = CGPoint(x: 9, y: 9) // moved before there were any rows
        q.query = "apple"
        #expect(await settle { q.hits.count == 2 })
        q.rowHovered(1)
        #expect(q.index == 0)
        at.x += 1
        q.rowHovered(1)
        #expect(q.index == 1)
        q.move(-1)
        q.rowHovered(1) // still there, but the arrow key had the last word
        #expect(q.index == 0)
    }

    @Test func aFieldNameAloneIsNotASearch() async throws {
        let t = try TestApp()
        let (q, _) = t.quick()
        q.query = "nothing"
        #expect(await settle { q.searched })
        q.query = "from:"
        #expect(!q.searched) // so "No messages match" isn't shown
    }

    @Test func nothingIsSaidOfAQueryNotSearchedYet() async throws {
        let t = try TestApp()
        let (q, _) = t.quick()
        q.query = "zebra"
        #expect(await settle { q.searched })
        #expect(q.emptyText == "No messages match.")
        #expect(q.countText == "0 messages")
        q.query = "apple" // which does match
        #expect(q.emptyText == "Searching…")
        #expect(q.countText == "")
        #expect(await settle { q.countText == "2 messages" })
    }

    /// Also before there are results, and while suggestions are showing.
    @Test func commandReturnAlwaysShowsTheWindow() throws {
        let t = try TestApp()
        let quick = QuickSearchPanel(app: t.model)
        var shown = 0
        quick.model.showWindow = { shown += 1 }
        func press(_ modifiers: NSEvent.ModifierFlags) throws -> Bool {
            let e = try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0,
                context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
            return quick.panel.performKeyEquivalent(with: e)
        }
        quick.model.query = "from:jo"
        #expect(!quick.model.searched)
        #expect(try press(.command))
        #expect(shown == 1)
        #expect(t.model.query == "from:jo")
        #expect(try !press([.command, .shift]))
        // With nothing typed, the window's own search stays.
        quick.model.query = ""
        #expect(try press(.command))
        #expect(shown == 2)
        #expect(t.model.query == "from:jo")
    }

    @Test func errorReplacesTheOldCount() async throws {
        let t = try TestApp()
        let (q, opened) = t.quick()
        q.query = "apple"
        #expect(await settle { q.hits.count == 2 })
        q.query = "apple after:nonsense"
        #expect(await settle { q.error != nil })
        #expect(q.hits.count == 2) // kept, while the query is half typed
        q.submit()
        #expect(q.openWhenReady)
        #expect(await settle { !q.openWhenReady }) // that search has run
        #expect(opened.urls.isEmpty) // but Return doesn't open one of them
        q.query = "apple"
        #expect(await settle { q.error == nil })
    }

    @Test func reopeningSearchesAgain() async throws {
        let t = try TestApp()
        let (q, opened) = t.quick()
        q.query = "apple"
        #expect(await settle { q.hits.count == 2 })
        try t.add(9, "apple cake")
        q.reopened()
        q.submit() // before the refreshed results are in
        #expect(await settle { !opened.urls.isEmpty })
        #expect(q.hits.map(\.id) == [9, 2, 1])
        #expect(opened.urls[0].contains("m9@example.com"))
    }

    @Test func refreshKeepsTheSelectedMessage() async throws {
        let t = try TestApp()
        let (q, _) = t.quick()
        q.query = "apple"
        #expect(await settle { q.hits.count == 2 })
        q.move(1)
        try t.add(9, "apple cake")
        q.refresh()
        #expect(await settle { q.hits.count == 3 })
        #expect(q.hits[q.index].id == 1)
    }
}

@MainActor
struct AppModelTests {
    /// "No messages match" may be shown only once the search has run.
    @Test func resultsAreCurrentOnlyOnceSearched() async throws {
        let t = try TestApp()
        t.model.query = "apple"
        #expect(!t.model.resultsAreCurrent)
        #expect(await settle { t.model.resultsAreCurrent })
        #expect(t.model.hits.map(\.id) == [2, 1])
        t.model.query = "nothing"
        #expect(!t.model.resultsAreCurrent)
        #expect(await settle { t.model.resultsAreCurrent })
        #expect(t.model.hits.isEmpty)
    }

    @Test func yearCountsFollowAndSurviveAnError() async throws {
        let t = try TestApp()
        t.model.query = "apple"
        #expect(await settle { t.model.yearCounts == [2023: 2] })
        t.model.query = "apple after:nonsense"
        #expect(await settle { t.model.queryError != nil })
        #expect(t.model.yearCounts == [2023: 2])
        #expect(t.model.hits.count == 2)
    }

    @Test func pickingAYear() throws {
        let t = try TestApp()
        t.model.query = "apple"
        t.model.selectYears(2023...2023)
        #expect(t.model.query == "apple date:2023")
        #expect(t.model.selectedYears == 2023...2023)
    }

    @Test func aFieldNameAloneIsBlank() throws {
        let t = try TestApp()
        t.model.query = "from:"
        #expect(t.model.queryIsBlank)
        t.model.query = "from:jo"
        #expect(!t.model.queryIsBlank)
    }

    /// The reason shown follows the facts from one blocked state to another.
    @Test func blockedStatesFollowEachOther() throws {
        let t = try TestApp()
        let there = URL(fileURLWithPath: "/nowhere")
        // Stands in for the timer, which would go on after the test.
        var intervals: [TimeInterval] = [], stops = 0
        var tick: @MainActor () -> Void = {}
        t.model.repeating = { seconds, action in
            intervals.append(seconds)
            tick = action
            return { stops += 1 }
        }
        t.model.locateMail = { throw MailLibrary.LocateError.noAccess(there) }
        t.model.checkAccess()
        #expect(t.model.access == .needsFullDiskAccess)
        t.model.locateMail = { throw MailLibrary.LocateError.notFound(there) }
        tick()
        guard case .noMailData = t.model.access else { Issue.record("\(t.model.access)"); return }
        #expect(intervals == [2]) // still the one timer
        #expect(stops == 0)
        t.model.locateMail = {}
        tick()
        #expect(t.model.access == .granted)
        #expect(stops == 1)
        // Losing access again starts a new one.
        t.model.locateMail = { throw MailLibrary.LocateError.noAccess(there) }
        t.model.checkAccess()
        #expect(intervals == [2, 2])
    }

    /// An account missing from the list for now keeps its exclusion.
    @Test func choosingOneAccountLeavesTheRest() throws {
        let t = try TestApp()
        try t.store.setExcludedAccounts(["away"])
        t.model.setIncluded(TestApp.account, false)
        #expect(t.model.service?.excludedAccounts == ["away", TestApp.account])
        t.model.setIncluded(TestApp.account, true)
        #expect(t.model.service?.excludedAccounts == ["away"])
    }

    @Test func previewFollowsADownload() async throws {
        let t = try TestApp()
        t.model.query = "apple"
        #expect(await settle { t.model.resultsAreCurrent })
        t.model.readMessage = { _, _ in .notDownloaded }
        t.model.selection = 1
        #expect(await settle { t.model.preview == .notDownloaded })
        var m = ParsedMessage()
        m.body = "Here at last"
        t.model.readMessage = { [m] _, _ in .message(m) }
        t.model.statusChanged(IndexStatus(activity: .idle, messageCount: 3, lastUpdate: Date()))
        #expect(t.model.preview == .notDownloaded) // no flash of "loading"
        #expect(await settle { t.model.preview == .message(m) })
    }

    /// Whatever the pane shows of a message counts as a change to it.
    @Test func previewFollowsChangedAddresses() async throws {
        let t = try TestApp()
        t.model.query = "apple"
        #expect(await settle { t.model.resultsAreCurrent })
        let someone = [EmailAddress(name: "New", address: "new@example.com")]
        var m = ParsedMessage()
        m.body = "The same text"
        t.model.readMessage = { [m] _, _ in .message(m) }
        t.model.selection = 1
        #expect(await settle { t.model.preview == .message(m) })
        for (i, field) in [\ParsedMessage.from, \.to, \.cc].enumerated() {
            m[keyPath: field] = someone
            t.model.readMessage = { [m] _, _ in .message(m) }
            t.model.statusChanged(IndexStatus(activity: .idle, messageCount: 3,
                                              lastUpdate: Date(timeIntervalSince1970: Double(i))))
            #expect(await settle {
                if case .message(let shown) = t.model.preview { return shown[keyPath: field] == someone }
                return false
            })
        }
    }

    @Test func headerCounts() async throws {
        let t = try TestApp()
        t.model.query = "apple"
        #expect(await settle { t.model.yearCounts == [2023: 2] })
        #expect(t.model.headerCount(year: 2023, shown: 2) == 2)
        // With the list cut off, a header counts what isn't shown too.
        t.model.resultLimit = 1
        t.model.query = "ap*"
        #expect(await settle { t.model.resultsAreCurrent && t.model.headerYearCounts == [2023: 3] })
        #expect(t.model.hits.count == 1)
        #expect(t.model.headerCount(year: 2023, shown: 1) == 3)
    }

    @Test func rowsAreScrolledClearOfTheHeader() throws {
        let h = YearHeader.height
        #expect(ResultsList.Reveal.anchor(top: h, row: 44, list: 480) == nil)
        #expect(ResultsList.Reveal.anchor(top: 300, row: 44, list: 480) == nil)
        let y = try #require(ResultsList.Reveal.anchor(top: 1, row: 44, list: 480))
        #expect(abs(y * 480 - y * 44 - h) < 0.01) // where the row's top ends up
        #expect(ResultsList.Reveal.anchor(top: 0, row: 44, list: 60) == nil) // no room
        let r = ResultsList.Reveal()
        var time = Date(timeIntervalSince1970: 0)
        r.now = { time }
        #expect(!r.finish(1)) // the user's own scrolling is left alone
        r.begin(1)
        #expect(!r.finish(2))
        time += ResultsList.Reveal.window - 0.01
        #expect(r.finish(1))
        #expect(!r.finish(1))
        r.begin(1)
        time += ResultsList.Reveal.window
        #expect(!r.finish(1)) // too late: any scrolling since is the user's
    }

    @Test func loginLaunch() {
        func event(_ id: AEEventID, _ data: OSType?) -> NSAppleEventDescriptor {
            let e = NSAppleEventDescriptor(eventClass: kCoreEventClass, eventID: id, targetDescriptor: nil,
                                           returnID: AEReturnID(kAutoGenerateReturnID),
                                           transactionID: AETransactionID(kAnyTransactionID))
            if let data { e.setParam(NSAppleEventDescriptor(enumCode: data), forKeyword: keyAEPropData) }
            return e
        }
        #expect(AppDelegate.isLoginLaunch(event(kAEOpenApplication, keyAELaunchedAsLogInItem)))
        #expect(!AppDelegate.isLoginLaunch(event(kAEOpenApplication, nil)))
        #expect(!AppDelegate.isLoginLaunch(event(kAEReopenApplication, keyAELaunchedAsLogInItem)))
        #expect(!AppDelegate.isLoginLaunch(nil))
    }
}

/// From:/to: suggestions in the main window.
@MainActor
struct SuggestionTests {
    private func app() async throws -> TestApp {
        let t = try TestApp()
        t.model.service?.setMailBook(AddressBook.build([
            ("joe@example.com", "Joe Smith", 9, 1), ("john@example.com", "John Poe", 5, 1),
        ]))
        #expect(await settle { t.model.service?.addressBook != nil })
        return t
    }

    private func type(_ text: String, caret: Int? = nil, _ t: TestApp) {
        t.model.query = text
        t.model.queryEdited(caret: caret ?? (text as NSString).length)
    }

    @Test func inserting() async throws {
        let t = try await app()
        type("from:joe", t)
        let s = try #require(t.model.suggestions.first)
        let v = s.queryValue
        func at(_ q: String, _ place: Int, _ length: Int) -> (String, Int)? {
            AppModel.inserting(s, into: q, at: NSRange(location: place, length: length))
        }
        let end = try #require(at("from:joe", 5, 3))
        #expect(end.0 == "from:\(v) " && end.1 == (end.0 as NSString).length)
        // A space already there is used, not doubled.
        let middle = try #require(at("from:joe apple", 5, 3))
        #expect(middle.0 == "from:\(v) apple")
        #expect((middle.0 as NSString).substring(from: middle.1) == "apple")
        let tight = try #require(at("(from:joe)", 6, 3))
        #expect(tight.0 == "(from:\(v) )")
        #expect(at("from:", 5, 3) == nil)
    }

    @Test func acceptingAndSteering() async throws {
        let t = try await app()
        type("from:jo apple", caret: 7, t)
        #expect(t.model.suggestions.count == 2)
        #expect(!t.model.suggestionCommand(.down, form: .from)) // another field's keys
        #expect(t.model.suggestionCommand(.down, queryField: true))
        #expect(t.model.suggestionIndex == 1)
        let second = t.model.suggestions[1]
        #expect(t.model.suggestionCommand(.accept, queryField: true))
        #expect(t.model.query == "from:\(second.queryValue) apple")
        #expect(t.model.suggestTarget == nil)
        #expect(!t.model.suggestionCommand(.accept, queryField: true)) // Return is Return again
    }

    /// Fields with set answers offer them as soon as the colon is typed.
    @Test func keywordAnswers() throws {
        let t = try TestApp()
        type("apple is:", t)
        #expect(t.model.suggestions.map(\.queryValue) == ["unread", "read", "flagged", "unflagged"])
        #expect(t.model.suggestionCommand(.down, queryField: true))
        #expect(t.model.suggestionCommand(.accept, queryField: true))
        #expect(t.model.query == "apple is:read ")
        // Typed in full: Return searches.
        type("apple is:unrea", t)
        #expect(t.model.suggestions.count == 1)
        type("apple is:unread", t)
        #expect(!t.model.suggestionCommand(.accept, queryField: true))
        type("subject:", t)
        #expect(t.model.suggestions.isEmpty)
    }

    /// The index's folders, and only the accounts that are indexed.
    @Test func foldersAndAccountsAreOffered() async throws {
        let t = try TestApp()
        t.model.refreshLists()
        #expect(await settle { !t.model.folders.isEmpty })
        type("in:", t)
        #expect(t.model.suggestions.map(\.queryValue) == ["INBOX"])
        let known = AppModel.answers(accounts: [
            .init(id: "1", name: "Work Mail", included: true, indexedCount: 5),
            .init(id: "2", name: "Old", included: false, indexedCount: 0),
        ], folders: [], years: nil)
        #expect(known.suggest("account", "").map(\.queryValue) == ["\"Work Mail\""])
    }

    @Test func quickSearchOffersAnswersToo() throws {
        let t = try TestApp()
        let quick = QuickSearchModel(app: t.model)
        quick.query = "has:"
        quick.edited(caret: 4)
        #expect(quick.command(.accept))
        #expect(quick.query == "has:attachment ")
        #expect(quick.suggestions.isEmpty)
    }

    /// Mail arriving while the list is open leaves it alone.
    @Test func anIndexUpdateKeepsTheListOpen() throws {
        let t = try TestApp()
        let quick = QuickSearchModel(app: t.model)
        quick.query = "is:"
        quick.edited(caret: 3)
        #expect(quick.command(.down))
        quick.refresh()
        #expect(quick.suggestions.count == 4)
        #expect(quick.suggestionIndex == 1)
        quick.query = ""
        #expect(quick.suggestions.isEmpty)
    }

    /// A year's twelve months must fit on a small screen.
    @Test func monthsFitTheQuickPanel() throws {
        let t = try TestApp()
        let quick = QuickSearchModel(app: t.model)
        quick.query = "on:2025-"
        quick.edited(caret: 8)
        #expect(quick.suggestions.count == 12)
        #expect(QuickSearchLayout.height(quick) <= 480)
    }

    @Test func fieldsPanelTarget() async throws {
        let t = try await app()
        t.model.editForm { $0.from = "joe" }
        t.model.formAddressEdited(.from)
        guard case .address(let s)? = t.model.suggestions.first else {
            Issue.record("no address suggested")
            return
        }
        #expect(!t.model.suggestionCommand(.accept, queryField: true))
        #expect(t.model.suggestionCommand(.accept, form: .from))
        #expect(t.model.form.from == s.formValue)
    }

    /// A list open for a place in the query goes when the query is rewritten.
    @Test func rewritingTheQueryClosesTheList() async throws {
        let t = try await app()
        type("apple from:jo", t)
        #expect(!t.model.suggestions.isEmpty)
        t.model.editForm { $0.unread = true }
        #expect(t.model.suggestions.isEmpty)
        let q = t.model.query
        #expect(!t.model.suggestionCommand(.accept, queryField: true))
        #expect(t.model.query == q)
        // However it came to be rewritten.
        type("apple from:jo", t)
        let s = t.model.suggestions.first
        t.model.query = "something else altogether"
        t.model.acceptSuggestion(s)
        #expect(t.model.query == "something else altogether")
    }

    @Test func rowsAppearingUnderThePointerAreNotChosen() async throws {
        let t = try await app()
        var at = CGPoint(x: 5, y: 5)
        t.model.pointer.location = { at }
        type("from:jo", t)
        t.model.suggestionHovered(1)
        #expect(t.model.suggestionIndex == 0)
        at.y += 1
        t.model.suggestionHovered(1)
        #expect(t.model.suggestionIndex == 1)
    }
}

@MainActor
struct QueryTextFieldTests {
    /// ⌘Z after text is put in from code (a suggestion, the Fields panel)
    /// steps back to what was typed.
    @Test func undoAcrossAReplacement() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 60), styleMask: [.titled],
                              backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 30))
        editor.allowsUndo = true
        window.contentView?.addSubview(editor)
        guard let undo = editor.undoManager else {
            Issue.record("no undo manager")
            return
        }
        undo.groupsByEvent = false
        func step(_ f: () -> Void) { undo.beginUndoGrouping(); f(); undo.endUndoGrouping() }
        let c = QueryTextField.Coordinator(QueryTextField(text: .constant(""), focusRequest: 0, onSubmit: {}, onMoveDown: { false }, onEscape: {}))
        step { editor.insertText("from:jo and more", replacementRange: NSRange(location: 0, length: 0)) }
        step { c.replace(editor, with: "x") }
        #expect(editor.string == "x")
        #expect(editor.selectedRange().location == 1)
        undo.undo()
        #expect(editor.string == "from:jo and more")
        undo.undo()
        #expect(editor.string == "")
        undo.redo()
        undo.redo()
        #expect(editor.string == "x")
    }
}

struct AppVersionTests {
    @Test func isTheOneTheBuildRecorded() {
        // The usual key has only the last release's number, whatever was built.
        let info = ["CFBundleShortVersionString": "0.1.0", "MailTrawlVersion": "0.1.0-dev (a2d0c94, modified)"]
        #expect(AppVersion.text(info) == "0.1.0-dev (a2d0c94, modified)")
        #expect(AppVersion.text([:]) == "unknown")
        let about = AppVersion.aboutOptions("0.1.0-dev (a2d0c94)")
        #expect(about[.applicationVersion] as? String == "0.1.0-dev (a2d0c94)")
        #expect(about[.version] as? String == "")
    }
}

/// Settings is as tall as its contents, or as the screen allows, and scrolls.
@MainActor
struct SettingsHeightTests {
    /// The window's height, and how much of the form is out of sight.
    func layout(room: CGFloat) async throws -> (height: CGFloat, hidden: CGFloat) {
        let t = try TestApp()
        let host = NSHostingView(rootView: SettingsForm(room: room).environmentObject(t.model))
        // The form lays out its rows only in a window; this one isn't shown.
        let window = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.setContentSize(host.fittingSize)
        func scroller(_ v: NSView) -> NSScrollView? {
            (v as? NSScrollView) ?? v.subviews.lazy.compactMap(scroller).first
        }
        let scroll = try #require(scroller(host))
        #expect(await settle {
            window.setContentSize(host.fittingSize)
            window.layoutIfNeeded()
            return (scroll.documentView?.frame.height ?? 0) > 0
        })
        let form = try #require(scroll.documentView)
        return (host.frame.height, form.frame.height - scroll.contentView.bounds.height)
    }

    @Test func scrollsOnlyWhenTheScreenIsTooLow() async throws {
        let tall = try await layout(room: 5000)
        #expect(tall.height > 700 && tall.height < 2000)
        #expect(tall.hidden <= 0)
        let low = try await layout(room: 500)
        #expect(low.height == 500)
        #expect(abs(low.hidden - (tall.height - 500)) < 2)
    }

    @Test func roomIsTheScreenLessTheTitleBar() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 300), styleMask: [.titled],
                              backing: .buffered, defer: true)
        let bar = window.frame.height - 300
        #expect(bar > 0)
        #expect(ScreenRoom.room(for: window, on: NSRect(x: 0, y: 50, width: 1000, height: 800)) == 800 - bar)
    }

    /// A window that grows downward past the Dock moves up; others stay put.
    @Test func windowsStayAboveTheBottomEdge() {
        let visible = NSRect(x: 0, y: 50, width: 1000, height: 800)
        func y(_ y: CGFloat, _ height: CGFloat) -> CGFloat {
            ScreenRoom.bottom(of: NSRect(x: 9, y: y, width: 300, height: height), on: visible)
        }
        #expect(y(-100, 400) == 50)
        #expect(y(200, 400) == 200)
        #expect(y(-100, 800) == 50) // fills it exactly
    }

    /// Dragged to another screen, it isn't pulled away from the pointer.
    @Test func draggingToAnotherScreenDoesNotMoveIt() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 300), styleMask: [.titled],
                              backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let room = ScreenRoom()
        let start = window.frame.minY // where macOS put it on this screen
        let upper = NSRect(x: 0, y: start + 100, width: 1000, height: 700)
        room.update(window, on: upper, moving: false)
        #expect(window.frame.minY == start)
        #expect(room.room == ScreenRoom.room(for: window, on: upper))
        room.update(window, on: upper, moving: true)
        #expect(window.frame.minY == start + 100)
    }
}

@MainActor
struct DockTests {
    @Test func dockIconFollowsTheSetting() throws {
        defer { UserDefaults.standard.removeObject(forKey: "showInDock") }
        let t = try TestApp()
        var policies: [NSApplication.ActivationPolicy] = []
        t.model.setActivationPolicy = { policies.append($0) }
        #expect(!t.model.showInDock) // off unless asked for
        t.model.applyDockSetting()
        t.model.showInDock = true
        #expect(UserDefaults.standard.bool(forKey: "showInDock"))
        t.model.showInDock = false
        #expect(policies == [.accessory, .regular, .accessory])
    }

    /// Without the Dock icon, coming to the front opens nothing by itself.
    @Test func theAppSwitcherOpensTheWindow() throws {
        defer { UserDefaults.standard.removeObject(forKey: "showInDock") }
        let t = try TestApp()
        t.model.setActivationPolicy = { _ in }
        #expect(!t.model.opensWindow(whenShowing: false))
        t.model.showInDock = true
        #expect(t.model.opensWindow(whenShowing: false))
        #expect(!t.model.opensWindow(whenShowing: true))
    }

    /// Started at login, it stays out of the way even if macOS activates it.
    @Test func loginLaunchOpensNoWindow() throws {
        defer { UserDefaults.standard.removeObject(forKey: "showInDock") }
        let t = try TestApp()
        t.model.setActivationPolicy = { _ in }
        t.model.showInDock = true
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        t.model.loginLaunch = start
        #expect(!t.model.opensWindow(whenShowing: false, now: start.addingTimeInterval(1)))
        #expect(t.model.opensWindow(whenShowing: false, now: start.addingTimeInterval(60)))
    }
}

/// Never registers real keys, which would take them from the whole Mac, and
/// leaves no saved shortcut behind.
@MainActor
@Suite(.serialized)
struct ShortcutTests {
    static let optionSpace = Shortcut(keyCode: kVK_Space, modifiers: optionKey)

    final class Keys {
        var registered: [Shortcut] = []
        var taken: Shortcut?
        var press: (() -> Void)?
    }

    func app() throws -> (TestApp, Keys) {
        let t = try TestApp()
        let keys = Keys()
        t.model.shortcut = .standard
        t.model.registerHotKey = { s, handler in
            if s == keys.taken { throw HotKey.Refused(reason: "Another app is already using this shortcut.") }
            keys.registered.append(s)
            keys.press = handler
            return { keys.registered.removeAll { $0 == s } }
        }
        t.model.applyShortcut()
        return (t, keys)
    }

    func key(_ code: Int, _ flags: NSEvent.ModifierFlags) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                                      context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false,
                                      keyCode: UInt16(code)))
    }

    @Test func labels() {
        func label(_ code: Int, _ mods: Int) -> String {
            Shortcut(keyCode: code, modifiers: mods).label { [kVK_ANSI_M: "m", kVK_ANSI_Keypad1: "1"][$0] }
        }
        #expect(label(kVK_ANSI_M, cmdKey | controlKey) == "⌃⌘M")
        #expect(label(kVK_ANSI_M, cmdKey | shiftKey | optionKey | controlKey) == "⌃⌥⇧⌘M")
        #expect(label(kVK_Space, optionKey) == "⌥Space")
        #expect(label(kVK_F19, 0) == "F19") // among the keypad's codes
        #expect(label(kVK_ANSI_Keypad1, controlKey) == "⌃Keypad 1")
        #expect(label(kVK_ISO_Section, controlKey) == "⌃Key 10") // types nothing here
    }

    @Test func menusShowTheKeys() {
        #expect(Self.optionSpace.menuShortcut == KeyboardShortcut(" ", modifiers: .option))
        #expect(Shortcut(keyCode: kVK_F5, modifiers: shiftKey).menuShortcut
            == KeyboardShortcut(KeyEquivalent("\u{F708}"), modifiers: .shift))
        #expect(Shortcut(keyCode: kVK_ANSI_Keypad1, modifiers: controlKey).menuShortcut == nil)
    }

    /// Keys that people type, or that every app uses, aren't taken from them.
    @Test func keysThatWontDo() {
        func ok(_ code: Int, _ mods: Int) -> Bool { Shortcut(keyCode: code, modifiers: mods).problem == nil }
        #expect(!ok(kVK_ANSI_M, 0))
        #expect(!ok(kVK_ANSI_M, shiftKey))
        #expect(!ok(kVK_ANSI_C, cmdKey))
        #expect(ok(kVK_ANSI_C, cmdKey | shiftKey))
        #expect(ok(kVK_ANSI_M, controlKey))
        #expect(ok(kVK_Space, optionKey))
        #expect(ok(kVK_F5, 0))
    }

    @Test func savingAndReading() {
        #expect(Shortcut(saved: Self.optionSpace.saved) == Self.optionSpace)
        #expect(Shortcut(saved: nil) == nil)
        #expect(Shortcut(saved: "⌃⌘M") == nil)
        #expect(Shortcut(saved: ["keyCode": 8, "modifiers": cmdKey]) == nil) // ⌘C
        #expect(Shortcut(saved: ["keyCode": -1, "modifiers": controlKey]) == nil)
        #expect(Shortcut(saved: ["keyCode": 8, "modifiers": -1]) == nil)
    }

    @Test func recordingChangesAndSavesTheShortcut() throws {
        defer { UserDefaults.standard.removeObject(forKey: "shortcut") }
        let (t, keys) = try app()
        #expect(keys.registered == [.standard])
        let recorder = ShortcutRecorder(app: t.model)
        recorder.start()
        #expect(keys.registered.isEmpty) // or pressing them would open MailTrawl
        recorder.pressed(try key(kVK_ANSI_C, .command))
        #expect(recorder.recording && recorder.problem != nil)
        recorder.pressed(try key(kVK_Space, [.option, .capsLock]))
        #expect(!recorder.recording && recorder.problem == nil)
        #expect(t.model.shortcut == Self.optionSpace)
        #expect(keys.registered == [Self.optionSpace])
        #expect(Shortcut(saved: UserDefaults.standard.object(forKey: "shortcut")) == Self.optionSpace)
    }

    @Test func escapeKeepsTheShortcut() throws {
        let (t, keys) = try app()
        let recorder = ShortcutRecorder(app: t.model)
        recorder.start()
        recorder.pressed(try key(kVK_Escape, []))
        #expect(!recorder.recording)
        #expect(t.model.shortcut == .standard)
        #expect(keys.registered == [.standard])
        recorder.pressed(try key(kVK_Space, .option)) // no longer listening
        #expect(t.model.shortcut == .standard)
    }

    /// Going to another window ends it, so the shortcut isn't left dead.
    @Test func leavingTheWindowEndsRecording() throws {
        let (t, keys) = try app()
        let recorder = ShortcutRecorder(app: t.model)
        recorder.start()
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: nil)
        #expect(!recorder.recording)
        #expect(keys.registered == [.standard])
    }

    /// Keys that another app has claimed leave the old shortcut working.
    @Test func takenKeysKeepTheOldShortcut() throws {
        let (t, keys) = try app()
        keys.taken = Self.optionSpace
        t.model.changeShortcut(to: Self.optionSpace)
        #expect(t.model.shortcut == .standard)
        #expect(keys.registered == [.standard])
        #expect(t.model.hotKeyFailure == "⌥Space isn't available: Another app is already using this shortcut.")
        #expect(UserDefaults.standard.object(forKey: "shortcut") == nil)
        t.model.applyShortcut()
        #expect(t.model.hotKeyFailure == nil)
    }

    @Test func turnedOffNothingIsRegistered() throws {
        defer { UserDefaults.standard.removeObject(forKey: "quickSearchEnabled") }
        let (t, keys) = try app()
        t.model.quickSearchEnabled = false
        #expect(keys.registered.isEmpty)
        t.model.quickSearchEnabled = true
        #expect(keys.registered == [.standard])
    }
}
