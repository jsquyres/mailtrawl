import Foundation
import Testing
@testable import MailTrawlCore

struct KeywordChoicesTests {
    /// March 31, 2026: a month before it is no date at all.
    private let known: KeywordChoices = {
        let now = Calendar.mail.date(from: DateComponents(year: 2026, month: 3, day: 31, hour: 12))!
        return KeywordChoices(
            accounts: [("Work", 5), ("Home (old)", 7), ("Work", 2)],
            folders: ["Archive/2019", "INBOX", "Sent Messages", "Projects/Inbox zero", "Été", "say \"hi\"", "2019 plans/Old"],
            years: 2009...2026, now: now)
    }()

    private func values(_ field: String, _ typed: String) -> [String] { known.suggest(field, typed).map(\.value) }

    @Test func statuses() {
        #expect(values("is", "") == ["unread", "read", "flagged", "unflagged"])
        #expect(values("is", "UN") == ["unread", "unflagged"])
        #expect(values("has", "") == ["attachment"])
        #expect(values("subject", "").isEmpty)
        #expect(values("from", "").isEmpty)
    }

    /// With nothing left to choose, Return should search.
    @Test func finishedAnswersCloseTheList() {
        #expect(values("is", "unread").isEmpty)
        #expect(values("has", "Attachment").isEmpty)
        #expect(values("account", "work").isEmpty)
        #expect(values("after", "2024").isEmpty)
        #expect(values("after", "2024-03").isEmpty)
        #expect(values("after", "2024-03-05").isEmpty)
        #expect(values("newer_than", "2w").isEmpty)
        #expect(values("is", "unread apple").isEmpty)
        #expect(known.suggest("folder", "sent messages", quoted: true).isEmpty)
    }

    /// Without quotes, `folder:Sent Messages` is folder:Sent and a word: the
    /// name isn't finished until it's put in quotes.
    @Test func aNameWithASpaceNeedsItsQuotes() {
        #expect(known.suggest("folder", "Sent Messages").map(\.queryValue) == ["\"Sent Messages\""])
        #expect(known.suggest("account", "home (old)", quoted: true).isEmpty)
    }

    /// `folder:2019` is a search of its own, for every folder with that in its
    /// name. Return must not narrow it to one of them unasked.
    @Test func aPartOfSeveralNamesIsOfferedAsItIs() {
        #expect(known.suggest("in", "2019").first == KeywordChoice("2019", detail: "Any folder with this in its name"))
        #expect(values("in", "sent") == ["Sent Messages"]) // the same search: finish the name
        #expect(values("in", "inbox").first == "INBOX") // a name itself
        #expect(known.suggest("account", "o").first?.detail == "Any account with this in its name")
        let accents = KeywordChoices(folders: ["Été", "Étés"])
        #expect(accents.suggest("in", "ete").map(\.value) == ["Été", "Étés"]) // folder:ete finds neither
        let decomposed = KeywordChoices(folders: ["E\u{301}te\u{301}"])
        #expect(decomposed.suggest("in", "\u{C9}t\u{E9}").count == 1) // nor does the other spelling
    }

    @Test func foldersAndAccounts() {
        #expect(values("folder", "inbox") == ["INBOX", "Projects/Inbox zero"])
        #expect(values("in", "2019") == ["2019", "Archive/2019", "2019 plans/Old"])
        #expect(values("label", "ete") == ["Été"])
        #expect(values("mailbox", "sent mes") == ["Sent Messages"])
        #expect(values("folder", " mes").isEmpty) // a word after "folder: "
        #expect(!values("folder", "").contains("say \"hi\"")) // can't be written
        #expect(known.suggest("folder", "sent").first?.queryValue == "\"Sent Messages\"")
        #expect(known.suggest("account", "") == [KeywordChoice("Home (old)", count: 7), KeywordChoice("Work", count: 7)])
        #expect(known.suggest("account", "h").first?.queryValue == "\"Home (old)\"")
    }

    @Test func dates() {
        #expect(known.suggest("after", "") == [
            KeywordChoice("2026-03-31", detail: "Today"), KeywordChoice("2026-03-30", detail: "Yesterday"),
            KeywordChoice("2026-03", detail: "This month"), KeywordChoice("2026-02", detail: "Last month"),
            KeywordChoice("2026", detail: "This year"), KeywordChoice("2025", detail: "Last year"),
        ])
        #expect(values("before", "last m") == ["2026-02"])
        #expect(values("date", "20").count == 8)
        #expect(values("on", "201").first == "2019")
        #expect(values("since", "2008").isEmpty) // before the archive begins
        #expect(known.suggest("until", "2024-").count == 12)
        // 2024-1 is January already.
        #expect(known.suggest("until", "2024-1").map(\.detail)
            == ["January 2024", "October 2024", "November 2024", "December 2024"])
        #expect(values("until", "2024-0").count == 9)
        #expect(values("after", "2026-") == ["2026-01", "2026-02", "2026-03"])
        #expect(values("date", "2019..20").isEmpty)
        #expect(values("after", "-").isEmpty)
    }

    @Test func ages() {
        #expect(known.suggest("newer_than", "").first == KeywordChoice("1d", detail: "1 day"))
        #expect(known.suggest("older_than", "3").map(\.detail) == ["3 days", "3 weeks", "3 months", "3 years"])
        #expect(values("older_than", "0").isEmpty)
        #expect(values("older_than", "x").isEmpty)
    }

    /// Whatever is offered must be a search that can be read.
    @Test func everyAnswerParses() throws {
        for (field, typed) in [("is", ""), ("has", ""), ("account", ""), ("folder", ""), ("after", ""), ("date", "2"),
                               ("until", "2024-"), ("newer_than", ""), ("older_than", "12")] {
            let list = known.suggest(field, typed)
            #expect(!list.isEmpty)
            for c in list {
                let parsed = try QueryParser.parse("\(field):\(c.queryValue) apple")
                guard case .and(let kids)? = parsed else {
                    Issue.record("\(field):\(c.queryValue) isn't one term")
                    continue
                }
                #expect(kids.count == 2)
                if field == "folder" { #expect(kids[0] == .folder(c.value)) }
                if field == "account" { #expect(kids[0] == .account(c.value)) }
            }
        }
    }

    @Test func valueAtCaret() {
        func term(_ s: String, _ caret: Int? = nil) -> QuerySyntax.ValueTerm? {
            QuerySyntax.valueTerm(in: s, caret: caret ?? (s as NSString).length)
        }
        #expect(term("apple -is:") == .init(field: "is", valueRange: NSRange(location: 10, length: 0), value: "", quoted: false))
        #expect(term("In:arch x", 5) == .init(field: "in", valueRange: NSRange(location: 3, length: 4), value: "ar", quoted: false))
        #expect(term("folder:\"Sent") == .init(field: "folder", valueRange: NSRange(location: 7, length: 5), value: "Sent", quoted: true))
        #expect(term("is:unread ") == nil)
        #expect(term("apple") == nil)
        // In front of text that's there already, nothing says it's the value.
        #expect(term("folder:\"Sent Messages\"", 7) == nil)
        #expect(term("is:apple", 3) == nil)
        #expect(term("(is:)", 4)?.value == "")
        // A word ends at a quotation mark.
        #expect(term("is:un\"red slippers\"", 5)?.valueRange == NSRange(location: 3, length: 2))
    }

    /// The answers find the messages they name, quotes and all.
    @Test func answersFindTheirMessages() throws {
        let t = try TempIndex()
        let boxes = [("INBOX", "a", "Work Mail"), ("Sent Messages", "a", "Work Mail"), ("Old (2019)", "b", "Home")]
        try t.store.syncMailboxes(boxes.enumerated().map { i, b in
            MailLibrary.Mailbox(id: Int64(i + 1), url: "imap://\(b.1)/\(i)", accountID: b.1, folder: b.0, dataDir: nil)
        }, accountNames: ["a": "Work Mail", "b": "Home"])
        try t.store.write((1...3).map { IndexStoreTests().doc($0, mailbox: $0, date: day(2024, Int($0), 9), subject: "x") })
        func ids(_ field: String, _ typed: String) throws -> [[Int64]] {
            let known = KeywordChoices(accounts: [("Work Mail", 2), ("Home", 1)], folders: t.store.folders(),
                                       years: 2024...2024, now: Date(timeIntervalSince1970: Double(day(2024, 3, 20))))
            return try known.suggest(field, typed).map { try t.store.search("\(field):\($0.queryValue)").hits.map(\.id) }
        }
        #expect(try ids("folder", "") == [[1], [3], [2]]) // INBOX, Old, Sent
        #expect(try ids("account", "") == [[3], [2, 1]]) // Home, Work Mail
        #expect(try ids("on", "2024-") == [[1], [2], [3]])
        #expect(try ids("date", "last m") == [[2]])
    }
}
