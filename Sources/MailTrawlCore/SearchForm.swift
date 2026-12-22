import Foundation

/// The structured ("Fields") view of a query: the common search terms, all
/// ANDed. It converts to query text and back; a query that uses anything
/// the form cannot show (OR, -from:, body:, two folders…) is reported as
/// not representable, with a reason meant for the user.
public struct SearchForm: Equatable, Sendable {
    public var from = ""
    public var to = ""
    public var subject = ""
    public var hasWords = ""
    public var notWords = ""
    public var folder: String? = nil
    public var account: String? = nil
    /// First day included (start of day).
    public var after: Date? = nil { didSet { newerThan = nil } }
    /// Last day included (start of day).
    public var through: Date? = nil { didSet { olderThan = nil } }
    /// The age behind `after` when it came from newer_than: ("2w"), written
    /// back as typed so that editing another field doesn't fix the date.
    /// Setting `after` replaces it. `olderThan` is the same for `through`.
    public private(set) var newerThan: String? = nil
    public private(set) var olderThan: String? = nil
    public var hasAttachment = false
    public var unread = false
    public var flagged = false

    public init() {}

    public var isEmpty: Bool { self == SearchForm() }

    public enum Reading: Equatable, Sendable {
        case form(SearchForm)
        case unrepresentable(String)
    }

    // MARK: Query text → form

    public static func read(_ query: String, calendar: Calendar = .mail) -> Reading {
        let node: QueryNode?
        do {
            node = try QueryParser.parse(query, calendar: calendar)
        } catch {
            return .unrepresentable("\(error)")
        }
        guard let node else { return .form(SearchForm()) }
        let items: [QueryNode]
        if case .and(let kids) = node { items = kids } else { items = [node] }

        var f = SearchForm()
        var from: [String] = [], to: [String] = [], subject: [String] = []
        var has: [String] = [], not: [String] = []
        var lower: Int64? = nil, upper: Int64? = nil
        var newerThan: String? = nil, olderThan: String? = nil
        // from:(a OR b) / to:(a OR b): a list of alternatives in one box.
        var fromAlternatives: [String]? = nil, toAlternatives: [String]? = nil

        for item in items {
            switch item {
            case .text(let field, let value, let prefix):
                let token = displayToken(value, prefix: prefix)
                switch field {
                case nil: has.append(token)
                case .from: from.append(token)
                case .to: to.append(token)
                case .subject: subject.append(token)
                case .cc: return .unrepresentable("cc: searches aren't in the Fields panel.")
                case .body: return .unrepresentable("body: searches aren't in the Fields panel.")
                case .attachment: return .unrepresentable("attachment: searches aren't in the Fields panel.")
                }
            case .not(.text(nil, let value, let prefix)):
                not.append(displayToken(value, prefix: prefix))
            case .not:
                return .unrepresentable("Excluding a field (like -from:) isn't in the Fields panel.")
            case .or(let kids):
                let fields = kids.map { kid -> (TextField?, String)? in
                    if case .text(let field, let value, let prefix) = kid { return (field, displayToken(value, prefix: prefix)) }
                    return nil
                }
                guard fields.allSatisfy({ $0 != nil }), let field = fields.first??.0,
                      fields.allSatisfy({ $0!.0 == field }), field == .from || field == .to else {
                    return .unrepresentable("OR isn't available in the Fields panel, except between addresses in From or To.")
                }
                let list = fields.map { $0!.1 }
                if field == .from {
                    if fromAlternatives != nil { return .unrepresentable("From holds one list of alternatives at a time.") }
                    fromAlternatives = list
                } else {
                    if toAlternatives != nil { return .unrepresentable("To holds one list of alternatives at a time.") }
                    toAlternatives = list
                }
            case .and:
                return .unrepresentable("Grouped terms aren't available in the Fields panel.")
            case .folder(let name):
                if f.folder != nil { return .unrepresentable("The Fields panel holds one folder at a time.") }
                f.folder = name
            case .account(let name):
                if f.account != nil { return .unrepresentable("The Fields panel holds one account at a time.") }
                f.account = name
            case .date(let l, let u, let relative):
                // The tightest limit at each end is the one shown.
                if let l, l > lower ?? .min { lower = l; newerThan = relative }
                if let u, u < upper ?? .max { upper = u; olderThan = relative }
            case .hasAttachment:
                f.hasAttachment = true
            case .read(false):
                f.unread = true
            case .read(true):
                return .unrepresentable("is:read isn't in the Fields panel (it has Unread only).")
            case .flagged(true):
                f.flagged = true
            case .flagged(false):
                return .unrepresentable("is:unflagged isn't in the Fields panel.")
            }
        }
        if fromAlternatives != nil, !from.isEmpty {
            return .unrepresentable("From holds either words or a list of alternatives (a OR b), not both.")
        }
        if toAlternatives != nil, !to.isEmpty {
            return .unrepresentable("To holds either words or a list of alternatives (a OR b), not both.")
        }
        f.from = fromAlternatives?.joined(separator: " OR ") ?? from.joined(separator: " ")
        f.to = toAlternatives?.joined(separator: " OR ") ?? to.joined(separator: " ")
        f.subject = subject.joined(separator: " ")
        f.hasWords = has.joined(separator: " ")
        f.notWords = not.joined(separator: " ")
        if let lower {
            f.after = calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(lower)))
            f.newerThan = newerThan
        }
        if let upper {
            // `upper` is exclusive; the form shows the last day included.
            f.through = calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(upper - 1)))
            f.olderThan = olderThan
        }
        return .form(f)
    }

    static func displayToken(_ value: String, prefix: Bool) -> String {
        // A literal trailing * stays quoted, or it would read back as a prefix.
        // So does a word that would read back as an operator.
        if value.contains(where: { $0.isWhitespace }) || (!prefix && value.hasSuffix("*")) || isOperator(value) {
            return "\"\(value)\""
        }
        return value + (prefix ? "*" : "")
    }

    /// Whether the parser would take a bare word for an operator. It reads
    /// "|" as OR even with a word right after it.
    static func isOperator(_ w: String) -> Bool { w == "OR" || w == "AND" || w.hasPrefix("|") }

    // MARK: Form → query text

    public func query(calendar: Calendar = .mail) -> String {
        var parts: [String] = []
        if let t = Self.fieldTerm("from", from, alternatives: true) { parts.append(t) }
        if let t = Self.fieldTerm("to", to, alternatives: true) { parts.append(t) }
        if let t = Self.fieldTerm("subject", subject) { parts.append(t) }
        parts += Self.tokens(hasWords).map(Self.safeWord)
        parts += Self.tokens(notWords).map { "-" + Self.safeWord($0.hasPrefix("-") ? String($0.dropFirst()) : $0) }
        if let folder, !folder.isEmpty { parts.append("folder:" + Self.quoteIfNeeded(folder)) }
        if let account, !account.isEmpty { parts.append("account:" + Self.quoteIfNeeded(account)) }
        if let newerThan { parts.append("newer_than:" + newerThan) }
        if let olderThan { parts.append("older_than:" + olderThan) }
        if let d = Self.dateTerm(after: newerThan == nil ? after : nil, through: olderThan == nil ? through : nil,
                                 calendar: calendar) { parts.append(d) }
        if hasAttachment { parts.append("has:attachment") }
        if unread { parts.append("is:unread") }
        if flagged { parts.append("is:flagged") }
        return parts.joined(separator: " ")
    }

    static func fieldTerm(_ name: String, _ value: String, alternatives: Bool = false) -> String? {
        let words = tokens(value)
        guard !words.isEmpty else { return nil }
        // "a OR b OR c": every other word is OR.
        if alternatives, words.count >= 3, words.count % 2 == 1,
           words.enumerated().allSatisfy({ i, w in (i % 2 == 1) == (w == "OR") }) {
            let items = words.enumerated().filter { $0.offset % 2 == 0 }.map { safeWord($0.element) }
            return "\(name):(" + items.joined(separator: " OR ") + ")"
        }
        if words.count == 1 { return "\(name):\(safeWord(words[0]))" }
        return "\(name):(" + words.map(safeWord).joined(separator: " ") + ")"
    }

    /// Splits on whitespace, keeping "quoted phrases" together (quotes kept).
    /// As in the parser, a phrase also ends the word before it and starts a
    /// new one after it: `"foo"bar` is a phrase and a word.
    static func tokens(_ s: String) -> [String] {
        var out: [String] = []
        var cur = ""
        var inQuote = false
        for ch in s {
            if ch == "\"" {
                if !inQuote, !cur.isEmpty, cur != "-", !cur.hasSuffix(":") { out.append(cur); cur = "" }
                cur.append(ch)
                inQuote.toggle()
                if !inQuote { out.append(cur); cur = "" }
                continue
            }
            if ch.isWhitespace && !inQuote {
                if !cur.isEmpty { out.append(cur); cur = "" }
            } else {
                cur.append(ch)
            }
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }

    /// A token that the parser will read back as plain text: quoted phrases
    /// pass through; operators and syntax characters get quoted.
    static func safeWord(_ w: String) -> String {
        if w.hasPrefix("\"") { return w.hasSuffix("\"") && w.count >= 2 ? w : w + "\"" }
        let special = isOperator(w) || w.hasPrefix("-")
            || w.contains(where: { "():\"".contains($0) })
        return special ? "\"" + w.replacingOccurrences(of: "\"", with: "") + "\"" : w
    }

    static func quoteIfNeeded(_ s: String) -> String {
        s.contains(where: { $0.isWhitespace || "():\"".contains($0) })
            ? "\"" + s.replacingOccurrences(of: "\"", with: "") + "\""
            : s
    }

    /// The shortest date term for a range: date:2024, date:2020..2023,
    /// date:2024-03, after:2024-03-05, before:2021, …
    static func dateTerm(after: Date?, through: Date?, calendar: Calendar) -> String? {
        let lower = after.map { calendar.startOfDay(for: $0) }
        let upper = through.map { calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: $0))! }
        func comps(_ d: Date) -> DateComponents { calendar.dateComponents([.year, .month, .day], from: d) }
        func fmt(_ d: Date, _ granularity: Int) -> String {
            let c = comps(d)
            switch granularity {
            case 1: return String(format: "%04d", c.year!)
            case 2: return String(format: "%04d-%02d", c.year!, c.month!)
            default: return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
            }
        }
        func granularity(_ d: Date) -> Int {
            let c = comps(d)
            if c.month == 1 && c.day == 1 { return 1 }
            if c.day == 1 { return 2 }
            return 3
        }
        switch (lower, upper) {
        case (nil, nil):
            return nil
        case (let l?, nil):
            return "after:" + fmt(l, granularity(l))
        case (nil, let u?):
            return "before:" + fmt(u, granularity(u))
        case (let l?, let u?):
            guard l < u else { return "after:\(fmt(l, 3)) before:\(fmt(u, 3))" }
            let g = max(granularity(l), granularity(u))
            if g < 3 {
                let unit: Calendar.Component = g == 1 ? .year : .month
                let last = calendar.date(byAdding: unit, value: -1, to: u)!
                if fmt(l, g) == fmt(last, g) { return "date:" + fmt(l, g) }
                return "date:\(fmt(l, g))..\(fmt(last, g))"
            }
            let lastDay = calendar.date(byAdding: .day, value: -1, to: u)!
            if l == lastDay { return "on:" + fmt(l, 3) }
            return "after:\(fmt(l, 3)) before:\(fmt(u, 3))"
        }
    }
}
