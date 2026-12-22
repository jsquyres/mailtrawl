import Foundation
import Testing
@testable import MailTrawlCore

/// A throwaway index in a temporary folder; synthetic messages only.
final class TempIndex {
    let dir: URL
    let store: IndexStore

    init() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("mailtrawl-test-\(UUID().uuidString)")
        store = try IndexStore(path: dir.appendingPathComponent("index.sqlite").path)
    }

    deinit { try? FileManager.default.removeItem(at: dir) }
}

/// Noon UTC on a day, as Unix seconds: the same calendar day in any time zone.
func day(_ y: Int, _ m: Int, _ d: Int) -> Int64 {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "UTC")!
    return Int64(c.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!.timeIntervalSince1970)
}

struct IndexStoreTests {
    static let account = "11111111-1111-1111-1111-111111111111"

    func mailbox(_ id: Int64, _ folder: String) -> MailLibrary.Mailbox {
        MailLibrary.Mailbox(id: id, url: "imap://\(Self.account)/\(folder)", accountID: Self.account,
                            folder: folder, dataDir: nil)
    }

    func doc(_ rowid: Int64, mailbox: Int64, date: Int64, subject: String, body: String = "",
             from: String = "sender@example.com", messageID: String? = nil, read: Bool = true,
             attachments: [String] = [], flagged: Bool = false, fileSize: Int64 = 100) -> IndexDocument {
        var m = ParsedMessage()
        m.subject = subject
        m.from = [EmailAddress(name: "", address: from)]
        m.body = body
        m.messageID = messageID ?? "<\(rowid)@example.com>"
        m.attachmentNames = attachments
        m.hasAttachments = !attachments.isEmpty
        return IndexDocument(rowid: rowid, mailbox: mailbox, date: date, read: read, flagged: flagged,
                             message: m, fileSize: fileSize, fileMtime: 1)
    }

    /// INBOX (1), Archive (2), Trash (3).
    func populated() throws -> TempIndex {
        let t = try TempIndex()
        try t.store.syncMailboxes([mailbox(1, "INBOX"), mailbox(2, "Archive"), mailbox(3, "Trash")],
                                  accountNames: [Self.account: "Work"])
        try t.store.write([
            doc(1, mailbox: 1, date: day(2023, 3, 1), subject: "Invoice March", body: "budget numbers"),
            doc(2, mailbox: 1, date: day(2023, 9, 1), subject: "Invoice September", read: false),
            doc(3, mailbox: 2, date: day(2024, 2, 1), subject: "Invoice February"),
            // The same message in INBOX and Archive.
            doc(4, mailbox: 1, date: day(2024, 6, 1), subject: "Invoice June", messageID: "<dup@example.com>"),
            doc(5, mailbox: 2, date: day(2024, 6, 1), subject: "Invoice June", messageID: "<dup@example.com>"),
            doc(6, mailbox: 3, date: day(2024, 7, 1), subject: "Invoice spam"),
            doc(7, mailbox: 1, date: day(2024, 8, 1), subject: "Holiday", attachments: ["photo.jpg"]),
        ])
        return t
    }

    /// Folders of an account that isn't indexed have nothing to find.
    @Test func foldersOfIndexedAccountsOnly() throws {
        let t = try TempIndex()
        func box(_ id: Int64, _ account: String, _ folder: String) -> MailLibrary.Mailbox {
            MailLibrary.Mailbox(id: id, url: "imap://\(account)/\(folder)", accountID: account, folder: folder, dataDir: nil)
        }
        try t.store.syncMailboxes([box(1, "a", "INBOX"), box(2, "b", "INBOX"), box(3, "b", "Old")], accountNames: [:])
        #expect(t.store.folders() == ["INBOX", "Old"])
        #expect(t.store.folders(excluding: ["b"]) == ["INBOX"])
    }

    @Test func searchOrderAndDedupe() throws {
        let t = try populated()
        let r = try t.store.search("invoice")
        #expect(r.hits.dropFirst().map(\.id) == [3, 2, 1])
        #expect([4, 5].contains(r.hits.first?.id)) // equal copies
        #expect(r.totalCount == 4)
        let june = try #require(r.hits.first)
        #expect(june.folder == "Archive, INBOX")
        #expect(june.accountName == "Work")
        #expect(r.highlightTerms == ["invoice"])
    }

    @Test func totalCountPastTheLimit() throws {
        let t = try populated()
        let r = try t.store.search("invoice", limit: 2)
        #expect(r.hits.count == 2)
        #expect(r.totalCount == 4)
    }

    @Test func hiddenFolders() throws {
        let t = try populated()
        #expect(try t.store.search("spam").hits.isEmpty)
        #expect(try t.store.search("spam", includeHidden: true).hits.map(\.id) == [6])
        #expect(try t.store.search("spam folder:trash").hits.map(\.id) == [6])
    }

    @Test func fieldsAndFlags() throws {
        let t = try populated()
        #expect(try t.store.search("budget").hits.map(\.id) == [1])
        #expect(try t.store.search("subject:budget").hits.isEmpty)
        #expect(try t.store.search("is:unread").hits.map(\.id) == [2])
        #expect(try t.store.search("has:attachment").hits.map(\.id) == [7])
        #expect(try t.store.search("attachment:photo").hits.map(\.id) == [7])
        #expect(try t.store.search("folder:archive invoice").hits.map(\.id) == [5, 3])
        #expect(try t.store.search("").hits.isEmpty)
    }

    @Test func yearCounts() throws {
        let t = try populated()
        #expect(try t.store.yearCounts("invoice") == [2023: 2, 2024: 2])
        #expect(try t.store.yearCounts("invoice", includeHidden: true) == [2023: 2, 2024: 3])
        // The year line sets the search's dates aside; the headers keep them.
        #expect(try t.store.yearCounts("invoice after:2023-06") == [2023: 2, 2024: 2])
        #expect(try t.store.yearCounts("invoice after:2023-06", keepingDates: true) == [2023: 1, 2024: 2])
        #expect(IndexStore.hasDateLimit("invoice after:2023-06"))
        #expect(IndexStore.hasDateLimit("newer_than:2w"))
        #expect(!IndexStore.hasDateLimit("invoice"))
        #expect(!IndexStore.hasDateLimit("a OR after:2020"))
    }

    @Test func updatesAndDeletes() throws {
        let t = try populated()
        try t.store.updateFlags([(rowid: 2, date: day(2023, 9, 1), read: true, flagged: true)])
        #expect(try t.store.search("is:unread").hits.isEmpty)
        #expect(try t.store.search("is:flagged").hits.map(\.id) == [2])
        try t.store.delete([1, 2])
        #expect(try t.store.search("invoice").totalCount == 2)
        #expect(try t.store.search("budget").hits.isEmpty)
        #expect(t.store.messageCount == 5)
    }

    @Test func rewritingReplacesText() throws {
        let t = try populated()
        try t.store.write([doc(1, mailbox: 1, date: day(2023, 3, 1), subject: "Receipt March", body: "totals")])
        #expect(try t.store.search("budget").hits.isEmpty)
        #expect(try t.store.search("totals").hits.map(\.id) == [1])
        #expect(t.store.messageCount == 7)
    }

    @Test func accountsAndExclusions() throws {
        let t = try populated()
        #expect(t.store.accounts().map(\.messageCount) == [7])
        try t.store.setExcludedAccounts([Self.account])
        #expect(t.store.excludedAccounts == [Self.account])
        #expect(t.store.accountNames().isEmpty)
        #expect(t.store.suggestionMailboxIDs() == [1, 2])
    }

    @Test func mailURL() {
        let hit = SearchHit(id: 1, date: Date(), fromName: "", fromAddress: "", to: "", subject: "", preview: "",
                            accountName: "", folder: "", messageID: "<abc+1/x@example.com>", hasAttachments: false,
                            read: true, flagged: false)
        #expect(hit.mailURL?.absoluteString == "message:%3Cabc%2B1%2Fx@example.com%3E")
    }

    @Test func rowidsFromPaths() {
        let paths = [
            "/x/INBOX.mbox/S/Data/1/Messages/1234.emlx",
            "/x/INBOX.mbox/S/Data/Messages/56.partial.emlx",
            "/x/MailData/Envelope Index-wal",
            "/x/Messages/notes.emlx",
        ]
        #expect(Indexer.rowids(fromPaths: paths) == [1234, 56])
    }

    /// Everything shown for a message comes from its newest copy, whatever
    /// flags the other copies carry.
    @Test func copiesAreNotMixed() throws {
        for reversed in [false, true] {
            let t = try populated()
            let copies = [
                doc(20, mailbox: 1, date: day(2025, 1, 1), subject: "Zebra old", messageID: "<z@x>", read: false,
                    attachments: ["a.pdf"], flagged: true),
                doc(21, mailbox: 2, date: day(2025, 1, 2), subject: "Zebra new", messageID: "<z@x>"),
            ]
            try t.store.write(reversed ? copies.reversed() : copies)
            let h = try #require(try t.store.search("zebra").hits.first)
            #expect(h.id == 21)
            #expect(h.subject == "Zebra new")
            #expect(h.date == Date(timeIntervalSince1970: TimeInterval(day(2025, 1, 2))))
            #expect(h.flagged && !h.read && h.hasAttachments) // from either copy
        }
    }

    @Test func copyWithAFileIsPreferred() throws {
        let t = try populated()
        try t.store.write([
            doc(30, mailbox: 1, date: day(2025, 1, 1), subject: "Yak", messageID: "<y@x>", fileSize: -1),
            doc(31, mailbox: 2, date: day(2025, 1, 1), subject: "Yak", messageID: "<y@x>"),
            doc(32, mailbox: 3, date: day(2025, 1, 1), subject: "Yak", messageID: "<y@x>", fileSize: -1),
        ])
        #expect(try t.store.search("yak", includeHidden: true).hits.map(\.id) == [31])
    }

    @Test func excludingAFolderKeepsTrashHidden() throws {
        let t = try populated()
        #expect(try t.store.search("invoice -folder:archive").hits.map(\.id) == [4, 2, 1])
        #expect(try t.store.yearCounts("invoice -folder:archive") == [2023: 2, 2024: 1])
        #expect(try t.store.search("spam (folder:trash OR folder:junk)").hits.map(\.id) == [6])
    }

    @Test func textAfterANULIsKept() throws {
        let t = try populated()
        try t.store.write([doc(40, mailbox: 1, date: day(2025, 1, 1), subject: "Odd", body: "left\u{0} walrus")])
        let r = try t.store.search("walrus")
        #expect(r.hits.map(\.id) == [40])
        #expect(r.hits.first?.preview.hasSuffix("walrus") == true)
    }

    @Test func previewLength() {
        #expect(IndexStore.preview("a  b\n\nc") == "a b c")
        #expect(IndexStore.preview(String(repeating: "é", count: 5000)).count == 240)
    }

    @Test func onlyTheUserCanReadTheIndex() throws {
        let t = try populated()
        func mode(_ p: String) throws -> Int {
            try #require(try FileManager.default.attributesOfItem(atPath: p)[.posixPermissions] as? Int)
        }
        #expect(try mode(t.dir.path) == 0o700)
        for suffix in ["", "-wal", "-shm"] { #expect(try mode(t.store.path + suffix) == 0o600) }
        // An index made before this is tightened when it's opened.
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: t.store.path)
        _ = try IndexStore(path: t.store.path)
        #expect(try mode(t.store.path) == 0o600)
    }

    @Test func cancelledQueriesStop() async throws {
        let t = try populated()
        let done = CancelToken()
        done.cancel()
        #expect(throws: CancellationError.self) { try t.store.search("invoice", cancel: done) }
        #expect(throws: CancellationError.self) { try t.store.yearCounts("invoice", cancel: done) }

        // One already running, which would otherwise take many seconds.
        let (running, started) = AsyncStream<Void>.makeStream()
        let task = Task { [reader = t.store.reader] in
            await CancelToken.run(priority: .userInitiated) { token in
                try reader.withLock(cancel: token) {
                    try reader.prepare("WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 40000000) SELECT i FROM n WHERE i = 1 OR i = 40000000")
                        .forEach { _ in started.yield() } // the first row comes at once
                }
            }
        }
        for await _ in running { break }
        task.cancel()
        let result = await task.value
        #expect(throws: CancellationError.self) { try result.get() }
        // The connection still works.
        #expect(try t.store.search("invoice").totalCount == 4)
    }

    @Test func readingNeverCreatesOrWrites() throws {
        let t = try populated()
        let missing = t.dir.appendingPathComponent("typo.sqlite").path
        #expect(throws: IndexStore.OpenError.self) { try IndexStore(readingFrom: missing) }
        #expect(!FileManager.default.fileExists(atPath: missing))
        let r = try IndexStore(readingFrom: t.store.path)
        #expect(try r.search("invoice").totalCount == 4)
        #expect(r.messageCount == 7)
        #expect(throws: (any Error).self) { try r.setExcludedAccounts([Self.account]) }
        #expect(t.store.excludedAccounts.isEmpty)
    }

    @Test func olderIndexIsRebuiltKeepingSettings() throws {
        let t = try populated()
        try t.store.setExcludedAccounts([Self.account])
        let same = try IndexStore(path: t.store.path)
        #expect(same.messageCount == 7) // the current version is left alone
        try t.store.setSetting("schema", "2")
        #expect(throws: IndexStore.OpenError.self) { try IndexStore(readingFrom: t.store.path) }
        #expect(t.store.messageCount == 7) // only looking doesn't empty it
        let reopened = try IndexStore(path: t.store.path)
        #expect(reopened.messageCount == 0)
        #expect(try reopened.search("invoice", includeHidden: true).hits.isEmpty)
        #expect(reopened.excludedAccounts == [Self.account])
        #expect(reopened.setting("schema") == IndexStore.schemaVersion)
    }
}
