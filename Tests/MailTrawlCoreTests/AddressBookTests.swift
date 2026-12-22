import Foundation
import Testing
@testable import MailTrawlCore

/// Synthetic addresses only.
struct AddressBookTests {
    let book = AddressBook.build([
        ("joe@work.example", "Joe Smith", 50, 20),
        ("joe.smith@home.example", "\"Joe Smith\"", 10, 5),
        ("jsmith@old.example", "joe smith", 2, 0),
        ("joanne@example.org", "Joanne Doe", 5, 90),
        ("noreply@shop.example", "noreply@shop.example", 300, 0),
        ("unused@example.org", "Nobody", 0, 0),
        ("Joe@Work.example", "Joseph Smith", 1, 0),
    ])

    @Test func personComesFirstAndGroupsAddresses() {
        let s = book.suggest("joe sm", role: .from)
        #expect(s.first == AddressSuggestion(kind: .person(addressCount: 3), name: "Joe Smith",
                                             address: "joe@work.example", count: 63))
        #expect(s.dropFirst().map(\.address) == ["joe@work.example", "joe.smith@home.example", "jsmith@old.example"])
    }

    @Test func addressesMergeCaseInsensitively() {
        // "Joe@Work.example" folds into joe@work.example; the most-used name wins.
        let a = book.suggest("joe@work", role: .from).first { $0.kind == .address }
        #expect(a?.count == 51)
        #expect(a?.name == "Joe Smith")
    }

    @Test func roleChangesRanking() {
        #expect(book.suggest("jo", role: .to).first?.address == "joanne@example.org")
        #expect(book.suggest("jo", role: .from).first?.name == "Joe Smith")
    }

    @Test func unusedAndNameless() {
        #expect(book.suggest("nobody", role: .from).isEmpty)
        let n = book.suggest("noreply", role: .from)
        #expect(n.map(\.name) == [""])
        #expect(n.first?.queryValue == "noreply@shop.example")
    }

    @Test func queryValues() {
        #expect(AddressSuggestion(kind: .person(addressCount: 2), name: "Joe Smith", address: "", count: 1).queryValue == "\"Joe Smith\"")
        #expect(AddressSuggestion(kind: .person(addressCount: 2), name: "Cher", address: "", count: 1).queryValue == "Cher")
    }

    @Test func addressTermAtCaret() {
        let q = "subject:x from:jo"
        let t = QuerySyntax.addressTerm(in: q, caret: (q as NSString).length)
        #expect(t == QuerySyntax.AddressTerm(role: .from, valueRange: NSRange(location: 15, length: 2), value: "jo"))
        // Quoted, caret before the closing quote: the range takes the quote too.
        let q2 = "to:\"Joe S\" x"
        let t2 = QuerySyntax.addressTerm(in: q2, caret: 9)
        #expect(t2 == QuerySyntax.AddressTerm(role: .to, valueRange: NSRange(location: 3, length: 7), value: "Joe S"))
        // Negated field; a field that isn't an address; after a space.
        #expect(QuerySyntax.addressTerm(in: "-cc:bo", caret: 6)?.role == .to)
        #expect(QuerySyntax.addressTerm(in: "subject:jo", caret: 10) == nil)
        #expect(QuerySyntax.addressTerm(in: "from:jo ", caret: 8) == nil)
        // A full name typed without quotes.
        let q3 = "from:vanessa pa is:unread"
        #expect(QuerySyntax.addressTerm(in: q3, caret: 15)
                == QuerySyntax.AddressTerm(role: .from, valueRange: NSRange(location: 5, length: 10), value: "vanessa pa"))
        #expect(QuerySyntax.addressTerm(in: "from:jo OR x", caret: 12) == nil)
        #expect(QuerySyntax.addressTerm(in: "from:jo subject:x", caret: 17) == nil)
        #expect(QuerySyntax.addressTerm(in: "from:a b c d e", caret: 14) == nil)
        #expect(QuerySyntax.addressTerm(in: "from:", caret: 5) == nil)
    }

    @Test func unclosedQuoteBeforeAnotherPhrase() {
        func replaced(_ s: String, caretAfter typed: String) -> String? {
            guard let t = QuerySyntax.addressTerm(in: s, caret: (typed as NSString).length) else { return nil }
            return (s as NSString).replacingCharacters(in: t.valueRange, with: "@")
        }
        #expect(replaced("from:\"jo subject:\"red slippers\"", caretAfter: "from:\"jo") == "from:@ subject:\"red slippers\"")
        #expect(replaced("from:\"jo \"red slippers\"", caretAfter: "from:\"jo") == "from:@ \"red slippers\"")
        #expect(replaced("from:\"jo subject:foo\"", caretAfter: "from:\"jo") == "from:@ subject:foo\"")
        // Its own closing quote is still included.
        #expect(replaced("from:\"jo smith\" x", caretAfter: "from:\"jo") == "from:@ x")
        #expect(replaced("from:\"jo\"", caretAfter: "from:\"jo") == "from:@")
    }

    @Test func contactsGroupAndName() {
        let withCards = book.withContacts([
            // Two addresses with different names in mail; a nickname.
            ContactCard(name: "Jo Anne Doe", nickname: "Jojo", emails: ["joanne@example.org", "JOE.SMITH@home.example", "never@seen.example"]),
            ContactCard(name: "Shop", emails: ["noreply@shop.example"]),
            ContactCard(name: "Ghost", emails: ["ghost@nowhere.example"]),
        ])
        #expect(withCards.contactsMatched == 2)
        let s = withCards.suggest("jojo", role: .to)
        let c = s.first
        #expect(c?.name == "Jo Anne Doe")
        #expect(c?.kind == .contact(addressCount: 3))
        #expect(c?.addresses == ["joanne@example.org", "joe.smith@home.example", "never@seen.example"])
        #expect(c?.queryValue == "(joanne@example.org OR joe.smith@home.example OR never@seen.example)")
        #expect(c?.formValue == "joanne@example.org OR joe.smith@home.example OR never@seen.example")
        #expect(c?.count == 95)
        // The card's name replaces the one from mail, and matches.
        #expect(withCards.suggest("shop", role: .from).first?.name == "Shop")
        // A card with no mail at all is still suggested, after those with mail.
        let ghost = withCards.suggest("ghost", role: .from)
        #expect(ghost.map(\.address) == ["ghost@nowhere.example"])
        #expect(ghost.first?.count == 0)
        #expect(withCards.contactsUsed == 3)
        // Without cards, nothing changes.
        #expect(withCards.withContacts([]).suggest("jojo", role: .to).isEmpty)
    }

    @Test func contactCoveringANameGroupReplacesIt() {
        let withCards = book.withContacts([
            ContactCard(name: "Joe Smith", emails: ["joe@work.example", "joe.smith@home.example", "jsmith@old.example"]),
        ])
        let s = withCards.suggest("joe smith", role: .from)
        #expect(s.first?.kind == .contact(addressCount: 3))
        #expect(!s.contains { if case .person = $0.kind { return true } else { return false } })
    }

    /// A person row searches messages for the name, so it covers only the
    /// addresses that carry it there, whatever Contacts calls the others.
    @Test func peopleAreGroupedByTheirNamesInMail() {
        let mail = AddressBook.build([
            ("jdoe@work.example", "jdoe", 5, 0),
            ("jane@home.example", "Jane Doe", 3, 0),
            ("jane@club.example", "Jane Doe", 2, 0),
        ])
        let book = mail.withContacts([ContactCard(name: "Jane Doe", emails: ["jdoe@work.example"])])
        let people = book.suggest("jane doe", role: .from).filter { if case .person = $0.kind { return true } else { return false } }
        #expect(people.map(\.kind) == [.person(addressCount: 2)])
        #expect(people.first?.count == 5)
        // Names only Contacts gives make no group at all.
        let two = AddressBook.build([("a@x.example", "", 1, 0), ("b@x.example", "", 1, 0)]).withContacts([
            ContactCard(name: "Sam Poe", emails: ["a@x.example"]), ContactCard(name: "Sam Poe", emails: ["b@x.example"]),
        ])
        #expect(two.people.isEmpty)
        #expect(two.suggest("sam", role: .from).count == 2)
    }
}
