import Foundation
import Testing
@testable import MailTrawlCore

struct SearchFormTests {
    var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d))!
    }

    func form(_ q: String) -> SearchForm? {
        if case .form(let f) = SearchForm.read(q, calendar: cal) { return f }
        return nil
    }

    func reason(_ q: String) -> String? {
        if case .unrepresentable(let r) = SearchForm.read(q, calendar: cal) { return r }
        return nil
    }

    @Test func readsSimpleFields() throws {
        let f = try #require(form("from:sean subject:\"red slippers\" invoice -spam folder:2024 has:attachment is:unread"))
        #expect(f.from == "sean")
        #expect(f.subject == "\"red slippers\"")
        #expect(f.hasWords == "invoice")
        #expect(f.notWords == "spam")
        #expect(f.folder == "2024")
        #expect(f.hasAttachment && f.unread && !f.flagged)
    }

    @Test func fieldGroupsJoin() throws {
        let f = try #require(form("subject:(red slippers) from:a from:b"))
        #expect(f.subject == "red slippers")
        #expect(f.from == "a b")
    }

    @Test func dates() throws {
        let f = try #require(form("date:2024"))
        #expect(f.after == day(2024, 1, 1))
        #expect(f.through == day(2024, 12, 31))
        let g = try #require(form("after:2020-03-05 before:2021"))
        #expect(g.after == day(2020, 3, 5))
        #expect(g.through == day(2020, 12, 31))
    }

    @Test func unrepresentable() {
        #expect(reason("a OR b") != nil)
        #expect(reason("-from:amazon") != nil)
        #expect(reason("body:invoice") != nil)
        #expect(reason("folder:a folder:b") != nil)
        #expect(reason("is:read") != nil)
        #expect(reason("after:yesterday") != nil)
        #expect(reason("") == nil)
    }

    @Test func writesQuery() {
        var f = SearchForm()
        f.from = "sean lynch"
        f.subject = "\"red slippers\""
        f.hasWords = "invoice OR"
        f.notWords = "spam -junk"
        f.folder = "Years/2024"
        f.account = "On My Mac"
        f.after = day(2024, 1, 1)
        f.through = day(2024, 12, 31)
        f.flagged = true
        #expect(f.query(calendar: cal)
                == "from:(sean lynch) subject:\"red slippers\" invoice \"OR\" -spam -junk folder:Years/2024 account:\"On My Mac\" date:2024 is:flagged")
    }

    @Test func dateTerms() {
        #expect(SearchForm.dateTerm(after: day(2020, 1, 1), through: day(2023, 12, 31), calendar: cal) == "date:2020..2023")
        #expect(SearchForm.dateTerm(after: day(2024, 3, 1), through: day(2024, 3, 31), calendar: cal) == "date:2024-03")
        #expect(SearchForm.dateTerm(after: day(2024, 1, 1), through: day(2024, 3, 31), calendar: cal) == "date:2024-01..2024-03")
        #expect(SearchForm.dateTerm(after: day(2024, 3, 5), through: day(2024, 3, 5), calendar: cal) == "on:2024-03-05")
        #expect(SearchForm.dateTerm(after: day(2024, 3, 5), through: nil, calendar: cal) == "after:2024-03-05")
        #expect(SearchForm.dateTerm(after: nil, through: day(2020, 12, 31), calendar: cal) == "before:2021")
    }

    @Test func roundTrips() throws {
        for q in ["from:sean", "from:(sean lynch) subject:\"red slippers\" date:2024",
                  "invoice -spam folder:Archive has:attachment is:unread is:flagged",
                  "to:jeff date:2020..2023", "after:2024-03-05", "on:2024-03-05", "pres*"] {
            let f = try #require(form(q))
            #expect(f.query(calendar: cal) == q)
        }
    }

    @Test func alternativesInFromAndTo() throws {
        let f = try #require(form("from:(a@x.example OR b@y.example) to:(c@z.example | d@z.example) budget"))
        #expect(f.from == "a@x.example OR b@y.example")
        #expect(f.to == "c@z.example OR d@z.example")
        #expect(f.hasWords == "budget")
        #expect(f.query(calendar: cal) == "from:(a@x.example OR b@y.example) to:(c@z.example OR d@z.example) budget")
        // Only same-field addresses; not mixed with other from: words.
        #expect(reason("from:a OR subject:b") != nil)
        #expect(reason("from:(a OR b) from:c") != nil)
        #expect(reason("from:(a OR b) from:(c OR d)") != nil)
        // "OR" not between words stays a literal word.
        var g = SearchForm()
        g.from = "OR a"
        #expect(g.query(calendar: cal) == "from:(\"OR\" a)")
    }

    @Test func literalAsteriskStaysQuoted() throws {
        for q in ["subject:\"foo*\"", "subject:foo*", "\"foo*\"", "from:(\"a*\" OR b)"] {
            let f = try #require(form(q))
            #expect(f.query(calendar: cal) == q)
        }
    }

    @Test func relativeDatesSurviveOtherEdits() throws {
        var f = try #require(form("to:jeff newer_than:2w"))
        #expect(f.after != nil) // the picker still shows a date
        f.unread = true
        #expect(f.query(calendar: cal) == "to:jeff newer_than:2w is:unread")
        for q in ["older_than:1y", "newer_than:6m older_than:3d"] {
            #expect(try #require(form(q)).query(calendar: cal) == q)
        }
    }

    @Test func pickingADateReplacesOnlyThatEnd() throws {
        var f = try #require(form("newer_than:6m older_than:3d"))
        f.after = day(2020, 3, 5)
        #expect(f.query(calendar: cal) == "older_than:3d after:2020-03-05")
        f.through = nil
        #expect(f.query(calendar: cal) == "after:2020-03-05")
        f.after = nil
        #expect(f.isEmpty)
    }

    @Test func tightestDateLimitWins() throws {
        #expect(try #require(form("newer_than:2w after:2001")).query(calendar: cal) == "newer_than:2w")
        #expect(try #require(form("after:2001 newer_than:99y")).query(calendar: cal) == "after:2001")
    }

    /// Reading a query into the form and writing it back must not change
    /// what it means.
    @Test func literalOperatorsSurvive() throws {
        for q in ["from:(alice \"OR\" bob)", "\"|bar\" foo", "\"AND\" x", "\"OR\"", "from:(alice OR bob)"] {
            let back = try #require(form(q)).query(calendar: cal)
            #expect(try QueryParser.parse(back) == QueryParser.parse(q), "\(q) became \(back)")
        }
        var f = SearchForm()
        f.hasWords = "foo |bar"
        #expect(try QueryParser.parse(f.query(calendar: cal))
            == .and([.text(field: nil, value: "foo", prefix: false), .text(field: nil, value: "|bar", prefix: false)]))
    }

    @Test func phraseRunIntoAWord() throws {
        #expect(SearchForm.tokens("\"foo\"bar a\"b c\" -\"d e\"") == ["\"foo\"", "bar", "a", "\"b c\"", "-\"d e\""])
        var f = SearchForm()
        f.hasWords = "\"foo\"bar"
        f.unread = true
        #expect(f.query(calendar: cal) == "\"foo\" bar is:unread")
        f.hasWords = "\"still typing"
        #expect(f.query(calendar: cal) == "\"still typing\" is:unread")
    }
}
