import Foundation

/// Which side of a message a suggestion is for: `from:` ranks addresses by
/// how often they sent you mail, `to:`/`cc:`/`bcc:` by how often they
/// received it.
public enum AddressRole: Sendable {
    case from, to
}

/// A person from macOS Contacts: the name to show, a nickname to match, and
/// their email addresses.
public struct ContactCard: Sendable, Equatable {
    public let name: String
    public let nickname: String
    public let emails: [String]

    public init(name: String, nickname: String = "", emails: [String]) {
        self.name = name
        self.nickname = nickname
        self.emails = emails
    }
}

/// One suggestion for a `from:`/`to:` value.
public struct AddressSuggestion: Sendable, Equatable, Identifiable {
    public enum Kind: Sendable, Equatable {
        /// Everyone using this display name, across all their addresses.
        case person(addressCount: Int)
        /// A Contacts card: exactly the addresses on it that appear in mail.
        case contact(addressCount: Int)
        /// One address.
        case address
    }

    public let kind: Kind
    /// Display name, or "" when there is none.
    public let name: String
    /// The address (for a person or contact, their most-used one).
    public let address: String
    /// Messages in the suggestion's role.
    public let count: Int
    /// For a contact: every address on the card seen in mail, most-used first.
    public var addresses: [String] = []

    public var id: String {
        switch kind {
        case .person: return "person:" + name.lowercased()
        case .contact: return "contact:" + addresses.joined(separator: ",").lowercased()
        case .address: return "address:" + address.lowercased()
        }
    }

    /// The text to put after `from:` in the query: a quoted name for a
    /// person (matching every address that carries it), `(a OR b)` for a
    /// contact, or the bare address.
    public var queryValue: String {
        switch kind {
        case .person:
            let clean = name.replacingOccurrences(of: "\"", with: "")
            return clean.contains(where: { !$0.isLetter && !$0.isNumber }) ? "\"\(clean)\"" : clean
        case .contact:
            let list = addresses.map(Self.quotedAddress)
            return list.count == 1 ? list[0] : "(" + list.joined(separator: " OR ") + ")"
        case .address:
            return Self.quotedAddress(address)
        }
    }

    /// The same, for the Fields panel's From and To boxes, which take a
    /// list of alternatives without the parentheses.
    public var formValue: String {
        if case .contact = kind, addresses.count > 1 {
            return addresses.map(Self.quotedAddress).joined(separator: " OR ")
        }
        return queryValue
    }

    static func quotedAddress(_ a: String) -> String {
        a.contains(where: { $0 == " " || $0 == "\"" || $0 == "(" || $0 == ")" })
            ? "\"\(a.replacingOccurrences(of: "\"", with: ""))\"" : a
    }
}

/// The names and addresses Mail has seen, ranked by use. Built from Mail's
/// own address tables, so it needs no permission beyond the one MailTrawl
/// already has, and every suggestion is an address that appears in mail.
/// Contacts, when given, adds names and nicknames to match and groups each
/// card's addresses into one suggestion.
public final class AddressBook: Sendable {
    struct Entry: Sendable {
        var address: String
        var name: String
        let fromCount: Int
        let toCount: Int
        /// Folded words of the name and address, for prefix matching.
        var tokens: [String]
        let foldedAddress: String
        /// On a Contacts card: suggested even with no mail in this role.
        var onCard = false
    }

    struct Person: Sendable {
        let name: String
        /// Addresses, most-used first.
        let addresses: [String]
        let fromCount: Int
        let toCount: Int
        let tokens: [String]
        let fromContacts: Bool
    }

    /// Mail's entries before any Contacts names were added.
    let mailEntries: [Entry]
    let entries: [Entry]
    let people: [Person]
    /// Contacts cards that matched an address in mail.
    public let contactsMatched: Int
    /// Contacts cards with at least one address.
    public let contactsUsed: Int

    public var count: Int { entries.count }

    init(entries mail: [Entry], contacts: [ContactCard] = []) {
        mailEntries = mail
        var entries = mail
        var people: [Person] = []
        var matched = 0
        var used = 0
        if !contacts.isEmpty {
            var index: [String: Int] = [:]
            for (i, e) in entries.enumerated() { index[e.address.lowercased()] = i }
            for card in contacts {
                let name = card.name.trimmingCharacters(in: .whitespacesAndNewlines)
                let nick = card.nickname.trimmingCharacters(in: .whitespacesAndNewlines)
                var seen = Set<String>()
                var inMail = false
                // Every address on the card, adding the ones mail hasn't seen.
                let hits = card.emails.compactMap { email -> Int? in
                    let address = email.trimmingCharacters(in: .whitespaces)
                    let key = address.lowercased()
                    guard address.contains("@"), seen.insert(key).inserted else { return nil }
                    if let i = index[key] { inMail = true; return i }
                    let folded = Self.fold(address)
                    entries.append(Entry(address: address, name: "", fromCount: 0, toCount: 0,
                                         tokens: Self.words(folded), foldedAddress: folded))
                    index[key] = entries.count - 1
                    return entries.count - 1
                }
                guard !hits.isEmpty else { continue }
                used += 1
                if inMail { matched += 1 }
                let extra = Self.words(Self.fold(name)) + Self.words(Self.fold(nick))
                for i in hits {
                    // The name you gave them beats whatever their mail says.
                    if !name.isEmpty { entries[i].name = name }
                    entries[i].tokens += extra
                    entries[i].onCard = true
                }
                guard hits.count >= 2, !name.isEmpty || !nick.isEmpty else { continue }
                let list = hits.map { entries[$0] }
                    .sorted { ($0.fromCount + $0.toCount) > ($1.fromCount + $1.toCount) }
                people.append(Person(name: name.isEmpty ? nick : name, addresses: list.map(\.address),
                                     fromCount: list.reduce(0) { $0 + $1.fromCount },
                                     toCount: list.reduce(0) { $0 + $1.toCount },
                                     tokens: extra, fromContacts: true))
            }
        }
        // People by display name, unless a contact already covers exactly
        // those addresses under that name.
        var covered = Set<String>()
        for p in people { covered.insert(Self.key(p.name) + "|" + p.addresses.map { $0.lowercased() }.sorted().joined(separator: ",")) }
        var groups: [String: [Entry]] = [:]
        // By the names in mail: the suggestion searches messages for the name,
        // and they don't have the ones that only Contacts gives.
        for e in mail where !e.name.isEmpty { groups[Self.key(e.name), default: []].append(e) }
        for (key, list) in groups where list.count >= 2 {
            let sorted = list.sorted { ($0.fromCount + $0.toCount) > ($1.fromCount + $1.toCount) }
            if covered.contains(key + "|" + sorted.map { $0.address.lowercased() }.sorted().joined(separator: ",")) { continue }
            people.append(Person(name: sorted[0].name, addresses: sorted.map(\.address),
                                 fromCount: list.reduce(0) { $0 + $1.fromCount },
                                 toCount: list.reduce(0) { $0 + $1.toCount },
                                 tokens: Self.words(Self.fold(sorted[0].name)), fromContacts: false))
        }
        self.entries = entries
        self.people = people
        contactsMatched = matched
        contactsUsed = used
    }

    /// The same Mail addresses, with names, nicknames and groupings from
    /// these Contacts cards (or without any, for an empty list).
    public func withContacts(_ cards: [ContactCard]) -> AddressBook {
        AddressBook(entries: mailEntries, contacts: cards)
    }

    static func key(_ name: String) -> String {
        words(fold(name)).joined(separator: " ")
    }

    /// Reads Mail's address tables. `mailboxes` limits the counts to those
    /// Mail mailbox ids (the indexed, non-junk ones); nil counts every one.
    public static func load(db: Database, mailboxes: Set<Int64>?) throws -> AddressBook {
        let mailboxFilter: String
        if let mailboxes {
            mailboxFilter = mailboxes.isEmpty ? " AND 0"
                : " AND m.mailbox IN (" + mailboxes.map(String.init).joined(separator: ",") + ")"
        } else {
            mailboxFilter = ""
        }
        var fromCounts: [Int64: Int] = [:]
        var toCounts: [Int64: Int] = [:]
        var rows: [(id: Int64, address: String, comment: String)] = []
        try db.withLock {
            try db.exec("BEGIN")
            defer { try? db.exec("COMMIT") }
            try db.prepare("SELECT m.sender, count(*) FROM messages m WHERE m.deleted = 0\(mailboxFilter) GROUP BY m.sender")
                .forEach { r in fromCounts[r.int(0)] = Int(r.int(1)) }
            try db.prepare("""
                SELECT r.address, count(*) FROM recipients r JOIN messages m ON m.ROWID = r.message
                WHERE m.deleted = 0\(mailboxFilter) GROUP BY r.address
                """).forEach { r in toCounts[r.int(0)] = Int(r.int(1)) }
            try db.prepare("SELECT ROWID, address, comment FROM addresses").forEach { r in
                rows.append((r.int(0), r.string(1), r.string(2)))
            }
        }
        return build(rows.map { ($0.address, $0.comment, fromCounts[$0.id] ?? 0, toCounts[$0.id] ?? 0) })
    }

    /// Builds from (address, display name, from count, to count) rows; one
    /// address may appear under several names.
    static func build(_ rows: [(address: String, comment: String, from: Int, to: Int)],
                      contacts: [ContactCard] = []) -> AddressBook {
        struct Acc { var address: String; var from = 0; var to = 0; var names: [String: Int] = [:] }
        var byAddress: [String: Acc] = [:]
        for row in rows where row.from + row.to > 0 {
            let address = row.address.trimmingCharacters(in: .whitespaces)
            guard address.contains("@") else { continue }
            let key = address.lowercased()
            var acc = byAddress[key] ?? Acc(address: address)
            acc.from += row.from
            acc.to += row.to
            let name = cleanName(row.comment, address: address)
            if !name.isEmpty { acc.names[name, default: 0] += row.from + row.to }
            byAddress[key] = acc
        }
        let entries = byAddress.values.map { acc -> Entry in
            let name = acc.names.max { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) }?.key ?? ""
            let folded = fold(acc.address)
            return Entry(address: acc.address, name: name, fromCount: acc.from, toCount: acc.to,
                         tokens: words(fold(name)) + words(folded), foldedAddress: folded)
        }
        return AddressBook(entries: entries, contacts: contacts)
    }

    /// A display name worth showing: unquoted, and not just the address again.
    static func cleanName(_ comment: String, address: String) -> String {
        var n = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        for q in ["\"", "'"] where n.count >= 2 && n.hasPrefix(q) && n.hasSuffix(q) {
            n = String(n.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
        }
        if n.isEmpty || n.lowercased() == address.lowercased() || n.contains("@") { return "" }
        return n
    }

    static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    static func words(_ s: String) -> [String] {
        s.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    }

    /// Up to `limit` suggestions for what has been typed so far: each typed
    /// word must start a word of the name or address (or the typed text
    /// must start the address). Most-used first; a contact or person comes
    /// before their own addresses.
    public func suggest(_ typed: String, role: AddressRole, limit: Int = 8) -> [AddressSuggestion] {
        let folded = Self.fold(typed.replacingOccurrences(of: "\"", with: "")).trimmingCharacters(in: .whitespaces)
        let qwords = Self.words(folded)
        guard !qwords.isEmpty else { return [] }
        func matches(_ tokens: [String], _ address: String?) -> Bool {
            if let address, address.hasPrefix(folded) { return true }
            return qwords.allSatisfy { q in tokens.contains { $0.hasPrefix(q) } }
        }
        func score(_ from: Int, _ to: Int) -> Int {
            role == .from ? from * 10 + to : to * 10 + from
        }
        var scored: [(score: Int, rank: Int, s: AddressSuggestion)] = []
        for p in people where matches(p.tokens, nil) {
            let n = role == .from ? p.fromCount : p.toCount
            guard n > 0 || p.fromContacts else { continue }
            let kind: AddressSuggestion.Kind = p.fromContacts
                ? .contact(addressCount: p.addresses.count) : .person(addressCount: p.addresses.count)
            scored.append((score(p.fromCount, p.toCount), p.fromContacts ? 0 : 1,
                           AddressSuggestion(kind: kind, name: p.name, address: p.addresses[0], count: n,
                                             addresses: p.fromContacts ? p.addresses : [])))
        }
        for e in entries where matches(e.tokens, e.foldedAddress) {
            let n = role == .from ? e.fromCount : e.toCount
            guard n > 0 || e.onCard else { continue }
            scored.append((score(e.fromCount, e.toCount), 2,
                           AddressSuggestion(kind: .address, name: e.name, address: e.address, count: n)))
        }
        scored.sort { a, b in
            if a.score != b.score { return a.score > b.score }
            if a.rank != b.rank { return a.rank < b.rank }
            return a.s.address < b.s.address
        }
        return scored.prefix(limit).map(\.s)
    }
}

extension QuerySyntax {
    /// The value being typed at a caret: the field it belongs to, in lower
    /// case, its range (to replace when a suggestion is chosen) and what is
    /// typed so far, which may be nothing.
    public struct ValueTerm: Sendable, Equatable {
        public let field: String
        public let valueRange: NSRange
        public let value: String
        /// Whether it begins with a quotation mark, which isn't in `value`.
        public let quoted: Bool
    }

    /// The address term being typed: a value of `from:`, `to:`, `cc:` or
    /// `bcc:` with something to look for.
    public struct AddressTerm: Sendable, Equatable {
        public let role: AddressRole
        public let valueRange: NSRange
        public let value: String
    }

    static let addressFields: [String: AddressRole] = [
        "from": .from, "sender": .from, "to": .to, "cc": .to, "bcc": .to,
    ]

    /// Whether the quote at `quote` ends the quoted value being typed at
    /// `caret`, rather than opening a phrase in a later term.
    private static func closesValue(_ s: NSString, quote: Int, from caret: Int) -> Bool {
        guard quote < s.length else { return false }
        if quote + 1 < s.length, let next = Unicode.Scalar(s.character(at: quote + 1)),
           !CharacterSet.whitespaces.contains(next), next != "(", next != ")" { return false }
        let between = s.substring(with: NSRange(location: caret, length: quote - caret))
        return !between.split(whereSeparator: \.isWhitespace).contains { word in
            guard let colon = word.firstIndex(of: ":") else { return false }
            let name = word[..<colon].lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "-("))
            return QueryParser.textFields[name] != nil || QueryParser.otherFields.contains(name)
        }
    }

    public static func addressTerm(in s: String, caret: Int) -> AddressTerm? {
        guard let t = valueTerm(in: s, caret: caret), let role = addressFields[t.field],
              t.value.contains(where: { $0.isLetter || $0.isNumber }) else { return nil }
        return AddressTerm(role: role, valueRange: t.valueRange, value: t.value)
    }

    public static func valueTerm(in s: String, caret: Int) -> ValueTerm? {
        let ns = s as NSString
        guard caret >= 0, caret <= ns.length else { return nil }
        // The last field name that ends at or before the caret.
        guard let field = spans(s).last(where: { $0.kind == .field && NSMaxRange($0.range) <= caret }) else { return nil }
        let name = ns.substring(with: NSRange(location: field.range.location, length: field.range.length - 1)).lowercased()
        let start = NSMaxRange(field.range)
        let typed = ns.substring(with: NSRange(location: start, length: caret - start))
        var end = caret
        if typed.hasPrefix("\"") {
            // A quoted value being typed: no closing quote yet.
            guard !typed.dropFirst().contains("\"") else { return nil }
            while end < ns.length, ns.character(at: end) != 0x22 { end += 1 }
            if closesValue(ns, quote: end, from: caret) {
                end += 1 // include the closing quote
            } else {
                // That quote belongs to a later term; this value has none yet.
                end = caret
                while end < ns.length, let u = Unicode.Scalar(ns.character(at: end)),
                      !CharacterSet.whitespaces.contains(u), u != "\"", u != "(", u != ")" { end += 1 }
            }
        } else {
            // A name typed in full ("from:vanessa park"): up to four plain
            // words, none an operator or another field, caret in the last.
            let words = typed.split(separator: " ", omittingEmptySubsequences: false)
            guard words.count <= 4, !typed.hasSuffix(" "),
                  !typed.contains(where: { $0 == "(" || $0 == ")" || $0 == "\"" || $0 == "\t" || $0 == "\n" }),
                  words.dropFirst().allSatisfy({ w in
                      !w.isEmpty && !w.contains(":") && !w.hasPrefix("-") && w != "OR" && w != "AND" && w != "|"
                  })
            else { return nil }
            while end < ns.length, let u = Unicode.Scalar(ns.character(at: end)),
                  !CharacterSet.whitespaces.contains(u), u != "(", u != ")", u != "\"" { end += 1 }
            // A field typed in front of text already there: whether that is
            // its value or the next term, nobody has said.
            if typed.isEmpty, end > caret || (end < ns.length && [0x22, 0x28].contains(ns.character(at: end))) { return nil }
        }
        let value = typed.hasPrefix("\"") ? String(typed.dropFirst()) : typed
        return ValueTerm(field: name, valueRange: NSRange(location: start, length: end - start), value: value,
                         quoted: typed.hasPrefix("\""))
    }
}
