import Foundation
import Testing
@testable import MailTrawlCore

/// A miniature Mail folder in a temporary directory: an Envelope Index with
/// the tables MailTrawl reads, and `.emlx` message files laid out as Mail
/// does. Synthetic data only; the real Mail folder is never touched.
final class FakeMail {
    static let account = "22222222-2222-2222-2222-222222222222"
    static let storeDir = "33333333-3333-3333-3333-333333333333"

    let root: URL
    let versionDir: URL
    private(set) var envelope: Database
    let index: TempIndex

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("mailtrawl-fakemail-\(UUID().uuidString)")
        versionDir = root.appendingPathComponent("V10")
        try FileManager.default.createDirectory(at: versionDir.appendingPathComponent("MailData"),
                                                withIntermediateDirectories: true)
        envelope = try Database(path: versionDir.appendingPathComponent("MailData/Envelope Index").path)
        try envelope.exec("PRAGMA journal_mode = WAL") // as Mail's is
        try envelope.exec("""
            CREATE TABLE mailboxes(ROWID INTEGER PRIMARY KEY, url TEXT);
            CREATE TABLE messages(ROWID INTEGER PRIMARY KEY, mailbox INTEGER, date_received INTEGER,
                date_sent INTEGER, read INTEGER, flagged INTEGER, deleted INTEGER DEFAULT 0,
                subject INTEGER, subject_prefix TEXT, sender INTEGER, global_message_id INTEGER);
            CREATE TABLE subjects(ROWID INTEGER PRIMARY KEY, subject TEXT);
            CREATE TABLE addresses(ROWID INTEGER PRIMARY KEY, address TEXT, comment TEXT);
            CREATE TABLE message_global_data(ROWID INTEGER PRIMARY KEY, message_id_header TEXT);
            CREATE TABLE recipients(ROWID INTEGER PRIMARY KEY, message INTEGER, address INTEGER, type INTEGER, position INTEGER);
            """)
        index = try TempIndex()
        addMailbox(1, "INBOX")
        addMailbox(2, "Archive")
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    var envelopePath: String { versionDir.appendingPathComponent("MailData/Envelope Index").path }

    /// Swaps in a new database file with the same contents, as when Mail
    /// rebuilds its index.
    func replaceEnvelope() throws {
        let fresh = envelopePath + ".new"
        try envelope.exec("VACUUM INTO '\(fresh)'")
        for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: envelopePath + suffix) }
        try FileManager.default.moveItem(atPath: fresh, toPath: envelopePath)
        envelope = try Database(path: envelopePath)
        try envelope.exec("PRAGMA journal_mode = WAL")
    }

    func library() throws -> MailLibrary { try MailLibrary(root: root) }

    func mboxData(_ folder: String) -> URL {
        versionDir.appendingPathComponent(Self.account).appendingPathComponent(folder + ".mbox")
            .appendingPathComponent(Self.storeDir)
    }

    func addMailbox(_ id: Int64, _ folder: String) {
        try! envelope.exec("INSERT INTO mailboxes(ROWID, url) VALUES(\(id), 'imap://\(Self.account)/\(folder)')")
        try! FileManager.default.createDirectory(at: mboxData(folder).appendingPathComponent("Data"),
                                                 withIntermediateDirectories: true)
    }

    /// A message in Mail's database, with a file unless `file` is false.
    func add(_ rowid: Int64, mailbox: Int64, folder: String = "INBOX", subject: String, body: String,
             date: Int64 = day(2024, 5, 1), read: Bool = false, file: Bool = true) throws {
        try envelope.exec("INSERT INTO subjects(ROWID, subject) VALUES(\(rowid), '\(subject)')")
        try envelope.exec("INSERT INTO addresses(ROWID, address, comment) VALUES(\(rowid), 'a\(rowid)@example.com', 'Sender \(rowid)')")
        try envelope.exec("INSERT INTO message_global_data(ROWID, message_id_header) VALUES(\(rowid), '<m\(rowid)@example.com>')")
        try envelope.exec("""
            INSERT INTO messages(ROWID, mailbox, date_received, date_sent, read, flagged, subject, sender, global_message_id)
            VALUES(\(rowid), \(mailbox), \(date), \(date), \(read ? 1 : 0), 0, \(rowid), \(rowid), \(rowid))
            """)
        if file { try writeFile(rowid, folder: folder, subject: subject, body: body) }
    }

    func writeFile(_ rowid: Int64, folder: String = "INBOX", subject: String, body: String) throws {
        let dir = mboxData(folder).appendingPathComponent(MailLibrary.relativeMessageDir(rowid: rowid))
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let msg = "From: Sender <a\(rowid)@example.com>\r\nSubject: \(subject)\r\nMessage-ID: <m\(rowid)@example.com>\r\n\r\n\(body)\r\n"
        let emlx = "\(msg.utf8.count)\n\(msg)<?xml version=\"1.0\"?><plist version=\"1.0\"><dict/></plist>"
        try Data(emlx.utf8).write(to: dir.appendingPathComponent("\(rowid).emlx"))
    }

    func ids(_ q: String) throws -> [Int64] {
        try index.store.search(q, includeHidden: true).hits.map(\.id).sorted()
    }
}

struct IndexerTests {
    @Test func firstRunAddsEverything() throws {
        let m = try FakeMail()
        try m.add(1, mailbox: 1, subject: "Quarterly report", body: "revenue figures")
        try m.add(2, mailbox: 1, subject: "Lunch plans", body: "sandwiches")
        try m.add(1500, mailbox: 2, folder: "Archive", subject: "Old contract", body: "signatures")
        // Mail has only the headers of this one.
        try m.add(3, mailbox: 1, subject: "Headers only", body: "", file: false)
        let indexer = Indexer(library: try m.library(), store: m.index.store)
        let s = try indexer.reconcile(full: false)
        #expect(s.added == 4)
        #expect(s.missingFiles == 1)
        #expect(s.failures == 0)
        #expect(try m.ids("revenue") == [1])
        #expect(try m.ids("signatures") == [1500]) // sharded under Data/1/Messages
        #expect(try m.ids("subject:headers") == [3])
        #expect(try m.ids("from:a3@example.com") == [3])

        // Nothing changed: nothing to do.
        let again = try indexer.reconcile(full: true)
        #expect(!again.changed)
    }

    @Test func flagsDeletionsAndMoves() throws {
        let m = try FakeMail()
        try m.add(1, mailbox: 1, subject: "One", body: "alpha")
        try m.add(2, mailbox: 1, subject: "Two", body: "beta")
        let indexer = Indexer(library: try m.library(), store: m.index.store)
        _ = try indexer.reconcile(full: false)
        #expect(try m.ids("is:unread") == [1, 2])

        try m.envelope.exec("UPDATE messages SET read = 1 WHERE ROWID = 1")
        try m.envelope.exec("UPDATE messages SET deleted = 1 WHERE ROWID = 2")
        let s = try indexer.reconcile(full: false)
        #expect(s.flagUpdates == 1)
        #expect(s.removed == 1)
        #expect(s.added + s.reindexed == 0)
        #expect(try m.ids("is:unread").isEmpty)
        #expect(try m.ids("beta").isEmpty)

        // Moved to Archive: Mail changes its mailbox; the file moves too.
        try m.envelope.exec("UPDATE messages SET mailbox = 2 WHERE ROWID = 1")
        try m.writeFile(1, folder: "Archive", subject: "One", body: "alpha")
        let moved = try indexer.reconcile(full: false)
        #expect(moved.reindexed == 1)
        #expect(try m.index.store.search("folder:archive alpha").hits.map(\.id) == [1])
    }

    @Test func changedFilesAreReindexed() throws {
        let m = try FakeMail()
        try m.add(1, mailbox: 1, subject: "Draft", body: "first version")
        try m.add(2, mailbox: 1, subject: "Later", body: "", file: false)
        let indexer = Indexer(library: try m.library(), store: m.index.store)
        _ = try indexer.reconcile(full: false)

        // A changed file is noticed when named by a file event…
        try m.writeFile(1, subject: "Draft", body: "second, longer version")
        let named = try indexer.reconcile(full: false, changedRowids: [1])
        #expect(named.reindexed == 1)
        #expect(try m.ids("longer") == [1])
        // …and a message whose body arrives later is picked up by any pass.
        try m.writeFile(2, subject: "Later", body: "downloaded body")
        let any = try indexer.reconcile(full: false)
        #expect(any.reindexed == 1)
        #expect(try m.ids("downloaded") == [2])
        // A full pass notices a change no event reported.
        try m.writeFile(1, subject: "Draft", body: "third")
        #expect(try indexer.reconcile(full: false).reindexed == 0)
        #expect(try indexer.reconcile(full: true).reindexed == 1)
        #expect(try m.ids("third") == [1])
    }

    @Test func excludedAccountsAreRemoved() throws {
        let m = try FakeMail()
        try m.add(1, mailbox: 1, subject: "One", body: "alpha")
        let indexer = Indexer(library: try m.library(), store: m.index.store)
        _ = try indexer.reconcile(full: false)
        try m.index.store.setExcludedAccounts([FakeMail.account])
        #expect(try indexer.reconcile(full: false).removed == 1)
        #expect(m.index.store.messageCount == 0)
    }

    @Test func unreadableFilesAreRetried() throws {
        let m = try FakeMail()
        func setReadable(_ rowid: Int64, _ readable: Bool) throws {
            let file = m.mboxData("INBOX").appendingPathComponent(MailLibrary.relativeMessageDir(rowid: rowid))
                .appendingPathComponent("\(rowid).emlx").path
            try FileManager.default.setAttributes([.posixPermissions: readable ? 0o644 : 0], ofItemAtPath: file)
        }
        try m.add(1, mailbox: 1, subject: "Known", body: "alpha")
        let indexer = Indexer(library: try m.library(), store: m.index.store)
        _ = try indexer.reconcile(full: false)

        // One already indexed changes, and a new one arrives; neither opens.
        try m.writeFile(1, subject: "Known", body: "alpha and more")
        try m.add(2, mailbox: 1, subject: "Fresh", body: "beta")
        try setReadable(1, false)
        try setReadable(2, false)
        let s = try indexer.reconcile(full: true)
        #expect(s.failures == 2)
        #expect(s.added == 1 && s.reindexed == 0)
        #expect(try m.ids("alpha") == [1]) // kept
        #expect(try m.ids("subject:fresh") == [2]) // headers
        #expect(try m.ids("beta").isEmpty)
        // Quick passes leave them alone; a full one that fails isn't a change.
        #expect(try indexer.reconcile(full: false).failures == 0)
        #expect(try !indexer.reconcile(full: true).changed)

        try setReadable(1, true)
        try setReadable(2, true)
        #expect(try indexer.reconcile(full: true).reindexed == 2)
        #expect(try m.ids("beta") == [2])
        #expect(try m.ids("more") == [1])
        #expect(try !indexer.reconcile(full: true).changed)
    }

    @Test func invalidFilesWaitForAChange() throws {
        let m = try FakeMail()
        try m.add(1, mailbox: 1, subject: "Garbled", body: "", file: false)
        let dir = m.mboxData("INBOX").appendingPathComponent(MailLibrary.relativeMessageDir(rowid: 1))
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("not a message".utf8).write(to: dir.appendingPathComponent("1.emlx"))
        let indexer = Indexer(library: try m.library(), store: m.index.store)
        #expect(try indexer.reconcile(full: false).failures == 1)
        #expect(try m.ids("subject:garbled") == [1])
        #expect(try indexer.reconcile(full: true).failures == 0)
        try m.writeFile(1, subject: "Garbled", body: "legible now")
        _ = try indexer.reconcile(full: true)
        #expect(try m.ids("legible") == [1])
    }

    @Test func envelopeVersionFollowsCommits() throws {
        let m = try FakeMail()
        let indexer = Indexer(library: try m.library(), store: m.index.store)
        let v = try #require(indexer.envelopeVersion())
        _ = try indexer.reconcile(full: false)
        #expect(indexer.envelopeVersion() == v) // our own reading isn't a change
        try m.add(1, mailbox: 1, subject: "One", body: "alpha")
        #expect(indexer.envelopeVersion() != v)
    }

    @Test func unchangedMailboxesAreNotRewritten() throws {
        let m = try FakeMail()
        let indexer = Indexer(library: try m.library(), store: m.index.store)
        _ = try indexer.reconcile(full: false)
        let other = try Database(path: m.index.dir.appendingPathComponent("index.sqlite").path, readOnly: true)
        func version() throws -> Int64 {
            var v: Int64 = 0
            try other.prepare("PRAGMA data_version").forEach { v = $0.int(0) }
            return v
        }
        let before = try version()
        _ = try indexer.reconcile(full: false)
        #expect(try version() == before)
        m.addMailbox(3, "Projects")
        _ = try indexer.reconcile(full: false)
        #expect(try version() != before)
    }

    @Test func replacedDatabaseIsNoticed() throws {
        let m = try FakeMail()
        try m.add(1, mailbox: 1, subject: "One", body: "alpha")
        let indexer = Indexer(library: try m.library(), store: m.index.store)
        _ = try indexer.reconcile(full: false)
        let before = indexer.envelopeVersion()
        try m.replaceEnvelope()
        #expect(indexer.envelopeVersion() != before)
        try m.add(2, mailbox: 1, subject: "Two", body: "beta")
        #expect(try indexer.reconcile(full: false).added == 1)
        #expect(try m.ids("beta") == [2])
    }

    @Test func localAccountIsNamed() throws {
        let m = try FakeMail()
        let local = "44444444-4444-4444-4444-444444444444"
        try m.envelope.exec("INSERT INTO mailboxes(ROWID, url) VALUES(9, 'local://\(local)/Receipts')")
        try FileManager.default.createDirectory(at: m.versionDir.appendingPathComponent(local), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: m.versionDir.appendingPathComponent(FakeMail.account), withIntermediateDirectories: true)
        let names = Dictionary(uniqueKeysWithValues: try m.library().accounts().map { ($0.id, $0.name) })
        #expect(names[local] == "On My Mac")
        #expect(names[FakeMail.account] == FakeMail.account) // an unknown one keeps its ID
    }

    @Test func missingDatabaseIsNotAPermissionProblem() throws {
        let m = try FakeMail()
        try FileManager.default.removeItem(atPath: m.envelopePath)
        do {
            _ = try m.library()
            Issue.record("opened a Mail folder with no database")
        } catch MailLibrary.LocateError.notFound {
        }
        FileManager.default.createFile(atPath: m.envelopePath, contents: nil, attributes: [.posixPermissions: 0])
        do {
            _ = try m.library()
            Issue.record("opened an unreadable database")
        } catch MailLibrary.LocateError.noAccess {
        }
    }
}

/// The service against a fake Mail folder. Events are handed to it directly
/// rather than waited for, so nothing depends on when macOS delivers them.
struct IndexServiceTests {
    /// What the service reported, from any thread.
    final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var _passes: [Bool] = [] // whether each was full
        private var _idle = 0, _skipped = 0, _failed = 0
        private func locked<T>(_ f: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return f() }
        var passes: [Bool] { locked { _passes } }
        var idle: Int { locked { _idle } }
        var skipped: Int { locked { _skipped } }
        var failed: Int { locked { _failed } }
        func add(_ s: IndexStatus) {
            locked {
                switch s.activity {
                case .scanning(let full): _passes.append(full)
                case .idle: _idle += 1
                case .failed: _failed += 1
                default: break
                }
            }
        }
        func skip() { locked { _skipped += 1 } }
    }

    /// Waits for work on the service's own queues to show its effect. The
    /// deadline only keeps a broken build from hanging the tests: it is far
    /// longer than any of this takes, and passing never depends on it.
    func wait(until done: () throws -> Bool) async throws -> Bool {
        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline {
            if try done() { return true }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        return try done()
    }

    func service(_ m: FakeMail, _ log: Log, live: Bool = false) -> IndexService {
        let s = IndexService(store: m.index.store, openLibrary: { try m.library() })
        s.minimumInterval = 0.01
        s.watchesFiles = live
        s.onStatus = { log.add($0) }
        s.onPassSkipped = { log.skip() }
        return s
    }

    /// Started, with the quick and the full launch passes finished.
    func settled(_ m: FakeMail, _ log: Log, live: Bool = false) async throws -> IndexService {
        let s = service(m, log, live: live)
        s.start()
        #expect(try await wait { log.idle >= 2 })
        #expect(log.passes == [false, true])
        return s
    }

    @Test func spacing() {
        #expect(IndexService.spacing(passSeconds: 0.01, minimum: 5) == 5)
        #expect(IndexService.spacing(passSeconds: 2, minimum: 5) == 20)
        #expect(IndexService.spacing(passSeconds: 300, minimum: 5) == 60)
        func gap(asked: Bool, full: Bool) -> TimeInterval {
            IndexService.gap(asked: asked, full: full, quickSeconds: 1, fullSeconds: 4, minimum: 5)
        }
        #expect(gap(asked: true, full: true) == 5)
        #expect(gap(asked: false, full: false) == 10)
        #expect(gap(asked: false, full: true) == 40) // dropped events, while Mail is busy
        #expect((1...5).map { IndexService.retryDelay(failures: $0, minimum: 5) } == [10, 20, 40, 60, 60])
    }

    @Test func followsMailAndSkipsEmptyEvents() async throws {
        let m = try FakeMail()
        let log = Log()
        try m.add(1, mailbox: 1, subject: "One", body: "alpha")
        let s = try await settled(m, log)
        defer { s.stop() }
        #expect(try m.ids("alpha") == [1])

        try m.add(2, mailbox: 1, subject: "Two", body: "beta")
        s.handleEvents([m.envelopePath + "-wal"])
        #expect(try await wait { log.idle == 3 })
        #expect(try m.ids("beta") == [2])

        // The database was touched, but nothing was committed.
        s.handleEvents([m.envelopePath])
        #expect(try await wait { log.skipped == 1 })
        #expect(log.passes.count == 3)
        // Files of no interest don't even get that far.
        s.handleEvents([m.envelopePath + "-shm", "/x/notes.txt"])

        // One that's asked for always runs.
        s.request(full: false)
        #expect(try await wait { log.idle == 4 })
        #expect(log.skipped == 1)
    }

    @Test func droppedEventsBringAFullPass() async throws {
        let m = try FakeMail()
        let log = Log()
        try m.add(1, mailbox: 1, subject: "One", body: "alpha")
        let s = try await settled(m, log)
        defer { s.stop() }
        try m.writeFile(1, subject: "One", body: "rewritten")
        s.handleEvents([m.versionDir.path], incomplete: true)
        #expect(try await wait { log.idle == 3 })
        #expect(log.passes.last == true)
        #expect(try m.ids("rewritten") == [1])
        s.drain()
        #expect(s.passSeconds.quick > 0 && s.passSeconds.full > 0) // each spaces its own kind
    }

    /// Mail gets busy: ordinary events first, then more than macOS will list.
    /// The full pass this calls for must not run at the quick one's time.
    @Test func droppedEventsLengthenAQueuedWait() async throws {
        let m = try FakeMail()
        let log = Log()
        let s = try await settled(m, log)
        defer { s.stop() }
        s.drain()
        // Nothing begins until the test says so.
        var runs: [() -> Void] = []
        var calledOff = 0
        s.after = { _, work in
            runs.append(work)
            return { calledOff += 1 }
        }
        s.minimumInterval = 20
        s.passSeconds = (quick: 0.1, full: 5) // gaps of 20 and 50 seconds
        s.handleEvents([m.envelopePath])
        let quick = try #require(s.nextPassDue)
        s.handleEvents([m.versionDir.path], incomplete: true)
        let full = try #require(s.nextPassDue)
        #expect(abs(full.timeIntervalSince(quick) - 30) < 0.001)
        // Further events neither hurry it nor put it off.
        s.handleEvents([m.versionDir.path], incomplete: true)
        s.handleEvents([m.envelopePath])
        #expect(s.nextPassDue == full)
        // Someone asking does hurry it.
        s.request(full: false)
        #expect(s.nextPassDue == quick)
        #expect(runs.count == 3 && calledOff == 2)
        // One called off too late, having already begun, leaves the work alone.
        runs[0]()
        runs[1]()
        #expect(log.passes == [false, true])
        #expect(s.nextPassDue == quick)
        runs[2]()
        #expect(log.passes == [false, true, true])
        #expect(!s.hasWork)
    }

    @Test func failedPassIsRetriedWithItsFiles() async throws {
        let m = try FakeMail()
        let log = Log()
        try m.add(1, mailbox: 1, subject: "One", body: "alpha")
        let s = try await settled(m, log)
        defer { s.stop() }
        try m.envelope.exec("ALTER TABLE messages RENAME TO away")
        try m.writeFile(1, subject: "One", body: "rewritten")
        s.handleEvents([m.mboxData("INBOX").path + "/Data/Messages/1.emlx"])
        #expect(try await wait { log.failed >= 2 }) // it tries again by itself
        try m.envelope.exec("ALTER TABLE away RENAME TO messages")
        #expect(try await wait { log.idle == 3 })
        #expect(try m.ids("rewritten") == [1])
        #expect(!log.passes.dropFirst(2).contains(true)) // found without a full pass
    }

    @Test func stopIsFinal() async throws {
        // At once, whether or not starting has got anywhere.
        let m = try FakeMail()
        let early = Log()
        let a = service(m, early)
        a.start()
        a.stop()
        a.drain()
        let count = early.passes.count
        a.request(full: true)
        a.handleEvents([m.envelopePath], incomplete: true)
        #expect(!a.hasWork)
        a.drain()
        #expect(early.passes.count == count)
        // And after running, with a pass asked for but not begun.
        let log = Log()
        let b = try await settled(m, log)
        b.minimumInterval = 60 // so that it can't have begun by the next line
        b.request(full: true)
        #expect(b.hasWork)
        b.stop()
        b.request(full: true)
        b.handleEvents([m.envelopePath], incomplete: true)
        #expect(!b.hasWork) // nothing queued, so nothing can run later
        b.drain()
        #expect(log.passes.count == 2)
    }

    @Test func accountChoiceIsKeptDuringAPass() async throws {
        let m = try FakeMail()
        try m.add(1, mailbox: 1, subject: "One", body: "alpha")
        let log = Log()
        let s = service(m, log)
        let begun = DispatchSemaphore(value: 0), go = DispatchSemaphore(value: 0)
        let first = Log()
        s.onStatus = { status in
            if case .scanning = status.activity, first.passes.isEmpty {
                first.add(status)
                begun.signal()
                go.wait() // hold the pass, as a long first index would
            }
            log.add(status)
        }
        s.start()
        defer { s.stop() }
        #expect(try await wait { begun.wait(timeout: .now()) == .success })
        s.setExcludedAccounts([FakeMail.account])
        #expect(s.excludedAccounts == [FakeMail.account]) // at once
        #expect(try await wait { m.index.store.excludedAccounts == [FakeMail.account] }) // saved mid-pass
        go.signal()
        #expect(try await wait { log.idle >= 2 })
        #expect(m.index.store.messageCount == 0)
    }

    /// The one test that needs macOS to deliver real file events, which it
    /// does in its own time (and not at all in some sandboxes), so it runs
    /// only when asked for: MAILTRAWL_LIVE_TESTS=1 swift test
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MAILTRAWL_LIVE_TESTS"] != nil))
    func realFileEvents() async throws {
        let m = try FakeMail()
        let log = Log()
        let s = try await settled(m, log, live: true)
        defer { s.stop() }
        try m.add(2, mailbox: 1, subject: "Two", body: "beta")
        #expect(try await wait { try m.ids("beta") == [2] })
    }
}
