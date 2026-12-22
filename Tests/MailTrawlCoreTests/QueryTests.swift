import Foundation
import Testing
@testable import MailTrawlCore

struct QueryTests {
    var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    func parse(_ s: String) throws -> QueryNode? {
        try QueryParser.parse(s, now: Date(timeIntervalSince1970: 1_700_000_000), calendar: utc)
    }

    func text(_ v: String, _ f: TextField? = nil, prefix: Bool = false) -> QueryNode {
        .text(field: f, value: v, prefix: prefix)
    }

    func fts(_ q: String, param i: Int = 0) throws -> String {
        let node = try #require(try parse(q))
        guard case .text(let s) = QueryCompiler.compile(node).params[i] else {
            Issue.record("param \(i) is not text")
            return ""
        }
        return s
    }

    @Test func empty() throws {
        #expect(try parse("") == nil)
        #expect(try parse("   ") == nil)
        #expect(try parse("subject:") == nil)
    }

    @Test func bareWordsAreANDed() throws {
        #expect(try parse("red slippers") == .and([text("red"), text("slippers")]))
    }

    @Test func phrase() throws {
        #expect(try parse("\"red slippers\"") == text("red slippers"))
    }

    @Test func fieldAppliesToOneTermOnly() throws {
        // Gmail semantics: subject:red slippers == subject:red AND slippers
        #expect(try parse("subject:red slippers") == .and([text("red", .subject), text("slippers")]))
    }

    @Test func fieldPhraseAndGroup() throws {
        #expect(try parse("subject:\"red slippers\"") == text("red slippers", .subject))
        #expect(try parse("subject:(red slippers)") == .and([text("red", .subject), text("slippers", .subject)]))
        #expect(try parse("subject:(red OR blue)") == .or([text("red", .subject), text("blue", .subject)]))
    }

    @Test func fieldsAreCaseInsensitive() throws {
        #expect(try parse("From:sean@example.com") == text("sean@example.com", .from))
    }

    @Test func orAndNegation() throws {
        #expect(try parse("a OR b c") == .or([text("a"), .and([text("b"), text("c")])]))
        #expect(try parse("a | b") == .or([text("a"), text("b")]))
        #expect(try parse("invoice -from:amazon") == .and([text("invoice"), .not(text("amazon", .from))]))
        // Lowercase "or" is just a word.
        #expect(try parse("this or that") == .and([text("this"), text("or"), text("that")]))
        // A hyphen inside a word is not negation.
        #expect(try parse("e-mail") == text("e-mail"))
    }

    @Test func grouping() throws {
        #expect(try parse("subject:invoice (from:amazon OR from:apple)")
                == .and([text("invoice", .subject), .or([text("amazon", .from), text("apple", .from)])]))
        // Unbalanced parentheses are tolerated.
        #expect(try parse("(a b") == .and([text("a"), text("b")]))
        #expect(try parse("a) b") == .and([text("a"), text("b")]))
    }

    @Test func prefixAndPunctuation() throws {
        #expect(try parse("invoic*") == text("invoic", prefix: true))
        #expect(try parse("- & ...") == nil)
    }

    @Test func unknownFieldIsText() throws {
        #expect(try parse("https://example.com") == text("https://example.com"))
        #expect(try parse("foo:bar") == text("foo:bar"))
    }

    @Test func folderAccountFlags() throws {
        #expect(try parse("folder:\"Years/2024\"") == .folder("Years/2024"))
        #expect(try parse("in:Archive account:iCloud") == .and([.folder("Archive"), .account("iCloud")]))
        #expect(try parse("has:attachment is:unread is:flagged") == .and([.hasAttachment, .read(false), .flagged(true)]))
        #expect(throws: QueryError.self) { try parse("is:bogus") }
    }

    @Test func dates() throws {
        let y2020 = Int64(1_577_836_800)  // 2020-01-01 UTC
        let y2021 = Int64(1_609_459_200)
        #expect(try parse("after:2020") == .date(lower: y2020, upper: nil))
        #expect(try parse("before:2021") == .date(lower: nil, upper: y2021))
        #expect(try parse("date:2020") == .date(lower: y2020, upper: y2021))
        #expect(try parse("on:2020-01-01") == .date(lower: y2020, upper: y2020 + 86400))
        #expect(try parse("date:2020..2020") == .date(lower: y2020, upper: y2021))
        #expect(try parse("after:2020/01/02") == .date(lower: y2020 + 86400, upper: nil))
        #expect(try parse("newer_than:1d") == .date(lower: 1_700_000_000 - 86400, upper: nil, relative: "1d"))
        #expect(throws: QueryError.self) { try parse("after:yesterday") }
        #expect(throws: QueryError.self) { try parse("before:2020-13") }
    }

    // MARK: Compilation

    @Test func compileMergesTextTerms() throws {
        let node = try #require(try parse("subject:\"red slippers\" from:sean folder:2024"))
        let c = QueryCompiler.compile(node)
        #expect(c.whereClause
                == "(m.rowid IN (SELECT rowid FROM fts WHERE fts MATCH ?) AND mb.folder LIKE ? ESCAPE '\\')")
        #expect(try fts("subject:\"red slippers\" from:sean folder:2024") == "subj : \"red slippers\" AND frm : \"sean\"")
        #expect(try fts("subject:\"red slippers\" from:sean folder:2024", param: 1) == "%2024%")
    }

    @Test func compileQuotingAndPrefix() throws {
        // body:a"b → body:a, then a separate quoted term "b"
        #expect(try fts("to:jeff* body:a\"b") == "({rcpt cc} : \"jeff\"* AND body : \"a\" AND \"b\")")
        #expect(try fts("subject:\"say \"\"hi\"") == "(subj : \"say \" AND \"hi\")")
    }

    @Test func compileNegationAndOr() throws {
        let c = QueryCompiler.compile(try #require(try parse("invoice -from:amazon")))
        #expect(c.whereClause == "(m.rowid IN (SELECT rowid FROM fts WHERE fts MATCH ?) AND NOT m.rowid IN (SELECT rowid FROM fts WHERE fts MATCH ?))")
        let o = QueryCompiler.compile(try #require(try parse("a OR has:attachment")))
        #expect(o.whereClause == "(m.rowid IN (SELECT rowid FROM fts WHERE fts MATCH ?) OR m.has_attachments = 1)")
    }

    @Test func hugeRelativeDatesAreErrors() {
        for n in ["9223372036854775807", "922337203685477580", "99999999999", "1000000"] {
            for unit in ["d", "w", "m", "y"] where !(n == "1000000" && unit == "d") {
                #expect(throws: QueryError.self) { try parse("newer_than:\(n)\(unit)") }
            }
        }
    }

    @Test func datesAreGregorian() throws {
        let c = Calendar.mail
        #expect(c.identifier == .gregorian)
        #expect(c.timeZone == .current)
        guard case .date(let lower?, _, _)? = try QueryParser.parse("date:2024") else {
            Issue.record("not a date")
            return
        }
        #expect(c.component(.year, from: Date(timeIntervalSince1970: TimeInterval(lower))) == 2024)
    }

    @Test func impossibleDaysAreErrors() throws {
        for q in ["on:2024-02-31", "before:2023-02-29", "after:2024-04-31", "on:2024-01-32", "on:2024-00-10", "on:2024-13-01"] {
            #expect(throws: QueryError.self, "\(q)") { try QueryParser.parse(q) }
        }
        for q in ["on:2024-02-29", "before:2023-12-31", "after:2024-04", "date:2024"] {
            #expect(try QueryParser.parse(q) != nil, "\(q)")
        }
    }

    @Test func blankQueries() {
        for q in ["", "  ", "from:", "subject:", "-", "\"\"", "()"] { #expect(QueryParser.isBlank(q), "\(q)") }
        for q in ["from:x", "a", "on:nonsense", "is:unread"] { #expect(!QueryParser.isBlank(q), "\(q)") }
    }
}
