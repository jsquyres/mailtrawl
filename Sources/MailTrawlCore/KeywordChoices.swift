import Foundation

/// One answer to offer for a field that has a known set of them, such as
/// `is:` or `folder:`.
public struct KeywordChoice: Sendable, Equatable {
    /// What is searched for: "unread", "Archive/2019", "2024-03".
    public let value: String
    /// What it means, where that isn't plain: "Last month"; else "".
    public let detail: String
    /// Messages it stands for, where that is known.
    public let count: Int?

    public init(_ value: String, detail: String = "", count: Int? = nil) {
        self.value = value
        self.detail = detail
        self.count = count
    }

    /// The text to put after the field's colon.
    public var queryValue: String {
        value.contains { $0.isWhitespace || $0 == "(" || $0 == ")" } ? "\"\(value)\"" : value
    }
}

/// A row in the suggestion list.
public enum Suggestion: Sendable, Equatable, Identifiable {
    case address(AddressSuggestion)
    case choice(KeywordChoice)

    public var id: String {
        switch self {
        case .address(let a): return a.id
        case .choice(let c): return "choice:" + c.value
        }
    }

    public var queryValue: String {
        switch self {
        case .address(let a): return a.queryValue
        case .choice(let c): return c.queryValue
        }
    }
}

/// The answers to offer for `account:`, `folder:`, `has:`, `is:` and the date
/// fields. The other fields take any text, so there is nothing to list.
public struct KeywordChoices {
    /// Indexed accounts, with their numbers of messages.
    public var accounts: [(name: String, count: Int)]
    public var folders: [String]
    /// The years the archive spans, if known.
    public var years: ClosedRange<Int>?
    public var now: Date
    public var calendar: Calendar

    public init(accounts: [(name: String, count: Int)] = [], folders: [String] = [], years: ClosedRange<Int>? = nil,
                now: Date = Date(), calendar: Calendar = .mail) {
        self.accounts = accounts
        self.folders = folders
        self.years = years
        self.now = now
        self.calendar = calendar
    }

    /// Up to `limit` answers for what has been typed so far, which may be
    /// nothing; `quoted` if a quotation mark came before it. Empty when `field`
    /// has no set answers, and when what's typed is the only one left: there is
    /// nothing more to choose.
    public func suggest(_ field: String, _ typed: String, quoted: Bool = false, limit: Int = 8) -> [KeywordChoice] {
        // After a space it is a word of its own, no longer the field's.
        guard !(typed.first?.isWhitespace ?? false) else { return [] }
        var limit = limit
        let found: [KeywordChoice]
        switch field.lowercased() {
        case "is":
            found = ["unread", "read", "flagged", "unflagged"].filter { starts($0, typed) }.map { KeywordChoice($0) }
        case "has":
            found = starts("attachment", typed) ? [KeywordChoice("attachment")] : []
        case "account":
            var counts: [String: Int] = [:]
            for a in accounts { counts[a.name, default: 0] += a.count }
            found = named(Array(counts.keys), typed, "account").map { c in
                c.detail.isEmpty ? KeywordChoice(c.value, count: counts[c.value]) : c
            }
        case "folder", "in", "mailbox", "label":
            found = named(folders, typed, "folder")
        case "after", "since", "before", "until", "on", "date":
            found = dates(typed)
            limit = max(limit, 12) // it would be odd to leave out some months
        case "newer_than", "older_than":
            found = ages(typed)
        default:
            found = []
        }
        // Without quotes, only the first word of a name belongs to the field.
        let whole = quoted || !typed.contains(where: \.isWhitespace)
        if whole, found.count == 1, asSearched(found[0].value) == asSearched(typed) { return [] }
        return Array(found.prefix(limit))
    }

    /// As the index compares names: only A to Z match whatever their case, and
    /// accents count, even how they are encoded.
    private func asSearched(_ s: String) -> [UInt8] {
        s.utf8.map { (0x41...0x5A).contains($0) ? $0 + 0x20 : $0 }
    }

    private func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    private func starts(_ s: String, _ typed: String) -> Bool { fold(s).hasPrefix(fold(typed)) }

    /// Names that contain what's typed, as `folder:` and `account:` match them:
    /// first the name itself, then those whose last part begins with it
    /// ("Archive/2019" for "20"), then those with another part that does.
    ///
    /// What's typed is a search too, for every name with that in it. Where that
    /// is more than one, it comes first, so that Return doesn't narrow it.
    private func named(_ names: [String], _ typed: String, _ kind: String) -> [KeywordChoice] {
        let t = fold(typed)
        func rank(_ name: String) -> Int? {
            let n = fold(name)
            if t.isEmpty || n == t { return 0 }
            guard n.contains(t) else { return nil }
            let parts = n.split(separator: "/")
            if parts.last?.hasPrefix(t) ?? false { return 1 }
            return parts.contains { $0.hasPrefix(t) } ? 2 : 3
        }
        var found: [(rank: Int, name: String)] = []
        // A quotation mark can't be written in a search.
        for name in names where !name.isEmpty && !name.contains("\"") {
            if let r = rank(name) { found.append((r, name)) }
        }
        found.sort { a, b in
            if a.rank != b.rank { return a.rank < b.rank }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        var choices = found.map { KeywordChoice($0.name) }
        let part = asSearched(typed)
        let same = found.filter { Data(asSearched($0.name)).range(of: Data(part)) != nil }
        if !part.isEmpty, same.count > 1, asSearched(found[0].name) != part {
            choices.insert(KeywordChoice(typed, detail: "Any \(kind) with this in its name"), at: 0)
        }
        return choices
    }

    // MARK: Dates

    /// By name (nothing typed yet, or "last m"); once a figure is typed, years;
    /// and once a year is typed with its hyphen, that year's months.
    private func dates(_ typed: String) -> [KeywordChoice] {
        let today = calendar.dateComponents([.year, .month, .day], from: now)
        guard let thisYear = today.year, let thisMonth = today.month else { return [] }
        guard typed.first?.isNumber ?? false else {
            func day(_ unit: Calendar.Component, _ ago: Int) -> DateComponents {
                // From the 1st, so that a month ago is always the month before.
                let from = unit == .month ? calendar.date(from: DateComponents(year: thisYear, month: thisMonth))! : now
                return calendar.dateComponents([.year, .month, .day], from: calendar.date(byAdding: unit, value: -ago, to: from)!)
            }
            func text(_ c: DateComponents, _ parts: Int) -> String {
                [String(c.year!), String(format: "%02d", c.month!), String(format: "%02d", c.day!)]
                    .prefix(parts).joined(separator: "-")
            }
            return [
                KeywordChoice(text(day(.day, 0), 3), detail: "Today"),
                KeywordChoice(text(day(.day, 1), 3), detail: "Yesterday"),
                KeywordChoice(text(day(.month, 0), 2), detail: "This month"),
                KeywordChoice(text(day(.month, 1), 2), detail: "Last month"),
                KeywordChoice(String(thisYear), detail: "This year"),
                KeywordChoice(String(thisYear - 1), detail: "Last year"),
            ].filter { starts($0.detail, typed) }
        }
        let first = min(years?.lowerBound ?? thisYear, thisYear)
        guard let hyphen = typed.firstIndex(of: "-") else {
            return Array((first...thisYear).reversed().map { KeywordChoice(String($0)) }
                .filter { $0.value.hasPrefix(typed) }.prefix(8))
        }
        guard let year = Int(typed[..<hyphen]), (1900...thisYear).contains(year) else { return [] }
        let month = typed[typed.index(after: hyphen)...]
        // "2024-1" is January as it stands, and may become October.
        return (1...(year == thisYear ? thisMonth : 12)).filter {
            String($0) == month || String(format: "%02d", $0).hasPrefix(month)
        }.map {
            KeywordChoice("\(year)-" + String(format: "%02d", $0), detail: "\(Self.months[$0 - 1]) \(year)")
        }
    }

    private static let months = ["January", "February", "March", "April", "May", "June", "July", "August",
                                 "September", "October", "November", "December"]

    /// Usual ages; once a number is typed, that many of each unit.
    private func ages(_ typed: String) -> [KeywordChoice] {
        let units = [("d", "day"), ("w", "week"), ("m", "month"), ("y", "year")]
        func age(_ n: Int, _ unit: (String, String)) -> KeywordChoice {
            KeywordChoice("\(n)\(unit.0)", detail: "\(n) \(unit.1)\(n == 1 ? "" : "s")")
        }
        if typed.isEmpty {
            return [(1, 0), (1, 1), (2, 1), (1, 2), (3, 2), (6, 2), (1, 3), (2, 3)].map { age($0.0, units[$0.1]) }
        }
        guard typed.count <= 3, typed.allSatisfy(\.isNumber), let n = Int(typed), n > 0 else { return [] }
        return units.map { age(n, $0) }
    }
}
