import Foundation

/// Search language, modeled on Gmail's:
///
///     red slippers               both words, anywhere
///     "red slippers"             exact phrase
///     subject:slippers           field search (from to cc subject body attachment)
///     subject:"red slippers"     phrase in a field
///     subject:(red slippers)     both words in the subject
///     invoice*                   prefix
///     a OR b, a | b              either
///     -word, -from:x             exclude
///     ( ... )                    grouping
///     folder:2024 in:Archive     folder (substring of path, case-insensitive)
///     account:iCloud             account (substring of name)
///     after:2020-01-15 before:2021 on:2024-03 date:2019..2020
///     newer_than:7d older_than:2y  (d, w, m, y)
///     has:attachment is:unread is:read is:flagged
///
/// Juxtaposed terms are ANDed. `subject:red slippers` means subject:red AND
/// slippers (anywhere), as in Gmail.
public indirect enum QueryNode: Equatable, Sendable {
    case and([QueryNode])
    case or([QueryNode])
    case not(QueryNode)
    case text(field: TextField?, value: String, prefix: Bool)
    case folder(String)
    case account(String)
    /// Half-open range of Unix seconds: lower <= date < upper. `relative`
    /// is the age as typed ("2w") when the limit moves with the clock.
    case date(lower: Int64?, upper: Int64?, relative: String? = nil)
    case hasAttachment
    case read(Bool)
    case flagged(Bool)
}

public enum TextField: String, Sendable, CaseIterable {
    case from, to, cc, subject, body, attachment
}

public struct QueryError: Error, CustomStringConvertible, Equatable {
    public let message: String
    public var description: String { message }
}

extension Calendar {
    /// The calendar for the dates and years in searches: Gregorian, whatever
    /// calendar the Mac is set to show, because that is what `after:2024`
    /// means and how the index groups messages by year.
    public static var mail: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        c.locale = .current
        return c
    }
}

public enum QueryParser {
    static let textFields: [String: TextField] = [
        "from": .from, "sender": .from,
        "to": .to, "cc": .cc, "bcc": .cc,
        "subject": .subject, "body": .body,
        "attachment": .attachment, "filename": .attachment,
    ]
    static let otherFields: Set<String> = [
        "folder", "in", "mailbox", "label", "account",
        "after", "before", "on", "date", "older_than", "newer_than", "since", "until",
        "has", "is",
    ]

    /// Parses a query. Returns nil for an empty query.
    public static func parse(_ input: String, now: Date = Date(), calendar: Calendar = .mail) throws -> QueryNode? {
        var p = Parser(chars: Array(input), now: now, calendar: calendar)
        var nodes: [QueryNode] = []
        while true {
            if let n = try p.parseOr(field: nil) { nodes.append(n) }
            p.skipSpace()
            guard !p.atEnd else { break }
            p.pos += 1  // a stray ')': skip it and keep going
        }
        return simplify(.and(nodes))
    }

    /// Whether there's nothing in `input` to search for, though it may not
    /// be empty: "from:" before its value is typed, say, or "-". A search
    /// that can't be read isn't blank.
    public static func isBlank(_ input: String) -> Bool {
        do { return try parse(input) == nil } catch { return false }
    }

    static func simplify(_ node: QueryNode) -> QueryNode? {
        switch node {
        case .and(let kids):
            let k = kids.compactMap(simplify).flatMap { n -> [QueryNode] in
                if case .and(let inner) = n { return inner }
                return [n]
            }
            if k.isEmpty { return nil }
            return k.count == 1 ? k[0] : .and(k)
        case .or(let kids):
            let k = kids.compactMap(simplify).flatMap { n -> [QueryNode] in
                if case .or(let inner) = n { return inner }
                return [n]
            }
            if k.isEmpty { return nil }
            return k.count == 1 ? k[0] : .or(k)
        case .not(let inner):
            guard let i = simplify(inner) else { return nil }
            if case .not(let x) = i { return x }
            return .not(i)
        default:
            return node
        }
    }

    struct Parser {
        let chars: [Character]
        var pos = 0
        let now: Date
        let calendar: Calendar

        init(chars: [Character], now: Date, calendar: Calendar) {
            self.chars = chars
            self.now = now
            self.calendar = calendar
        }

        var atEnd: Bool { pos >= chars.count }

        mutating func skipSpace() {
            while pos < chars.count && chars[pos].isWhitespace { pos += 1 }
        }

        /// Is the next token the OR operator ("OR" or "|")?
        func atOr() -> Bool {
            guard pos < chars.count else { return false }
            if chars[pos] == "|" { return true }
            if pos + 1 < chars.count && chars[pos] == "O" && chars[pos + 1] == "R" {
                let after = pos + 2
                return after >= chars.count || chars[after].isWhitespace || chars[after] == "(" || chars[after] == "\""
            }
            return false
        }

        mutating func parseOr(field: String?) throws -> QueryNode? {
            var terms: [QueryNode] = []
            if let first = try parseAnd(field: field) { terms.append(first) }
            while true {
                skipSpace()
                guard atOr() else { break }
                pos += chars[pos] == "|" ? 1 : 2
                if let next = try parseAnd(field: field) { terms.append(next) }
            }
            if terms.isEmpty { return nil }
            return terms.count == 1 ? terms[0] : .or(terms)
        }

        mutating func parseAnd(field: String?) throws -> QueryNode? {
            var items: [QueryNode] = []
            while true {
                skipSpace()
                if atEnd || chars[pos] == ")" || atOr() { break }
                // An explicit AND is the same as juxtaposition.
                if matchesKeyword("AND") { pos += 3; continue }
                if let n = try parseUnary(field: field) { items.append(n) }
            }
            if items.isEmpty { return nil }
            return items.count == 1 ? items[0] : .and(items)
        }

        func matchesKeyword(_ kw: String) -> Bool {
            let k = Array(kw)
            guard pos + k.count <= chars.count, Array(chars[pos..<pos + k.count]) == k else { return false }
            let after = pos + k.count
            return after >= chars.count || chars[after].isWhitespace || chars[after] == "("
        }

        mutating func parseUnary(field: String?) throws -> QueryNode? {
            if chars[pos] == "-" && pos + 1 < chars.count && !chars[pos + 1].isWhitespace {
                pos += 1
                return try parseUnary(field: field).map { .not($0) }
            }
            return try parsePrimary(field: field)
        }

        mutating func parsePrimary(field: String?) throws -> QueryNode? {
            let c = chars[pos]
            if c == "(" {
                pos += 1
                let inner = try parseOr(field: field)
                skipSpace()
                if pos < chars.count && chars[pos] == ")" { pos += 1 }
                return inner
            }
            if c == "\"" {
                let s = readQuoted()
                return try makeLeaf(field: field, value: s, quoted: true)
            }
            // field:value ?
            if let (name, valueStart) = peekField() {
                pos = valueStart
                if pos < chars.count && chars[pos] == "(" {
                    pos += 1
                    let inner = try parseOr(field: name)
                    skipSpace()
                    if pos < chars.count && chars[pos] == ")" { pos += 1 }
                    return inner
                }
                if pos < chars.count && chars[pos] == "\"" {
                    return try makeLeaf(field: name, value: readQuoted(), quoted: true)
                }
                let w = readWord()
                if w.isEmpty { return nil }  // "subject:" with nothing after it
                return try makeLeaf(field: name, value: w, quoted: false)
            }
            let w = readWord()
            if w.isEmpty { pos += 1; return nil }
            return try makeLeaf(field: field, value: w, quoted: false)
        }

        /// If a known field name followed by ':' starts here, returns it and
        /// the position after the colon.
        func peekField() -> (String, Int)? {
            var j = pos
            while j < chars.count && (chars[j].isLetter || chars[j] == "_") { j += 1 }
            guard j > pos, j < chars.count, chars[j] == ":" else { return nil }
            let name = String(chars[pos..<j]).lowercased()
            guard textFields[name] != nil || otherFields.contains(name) else { return nil }
            return (name, j + 1)
        }

        mutating func readQuoted() -> String {
            pos += 1 // opening quote
            var s = ""
            while pos < chars.count && chars[pos] != "\"" {
                s.append(chars[pos])
                pos += 1
            }
            if pos < chars.count { pos += 1 }
            return s
        }

        mutating func readWord() -> String {
            var s = ""
            while pos < chars.count {
                let c = chars[pos]
                if c.isWhitespace || c == "(" || c == ")" || c == "\"" { break }
                s.append(c)
                pos += 1
            }
            return s
        }

        func makeLeaf(field: String?, value: String, quoted: Bool) throws -> QueryNode? {
            guard let field else { return textLeaf(nil, value, quoted) }
            if let tf = textFields[field] { return textLeaf(tf, value, quoted) }
            let v = value.trimmingCharacters(in: .whitespaces)
            guard !v.isEmpty else { return nil }
            switch field {
            case "folder", "in", "mailbox", "label":
                return .folder(v)
            case "account":
                return .account(v)
            case "after", "since":
                let r = try dateRange(v)
                return .date(lower: r.0, upper: nil)
            case "before", "until":
                let r = try dateRange(v)
                return .date(lower: nil, upper: r.0)
            case "on", "date":
                if let dots = v.range(of: "..") {
                    let a = String(v[..<dots.lowerBound]), b = String(v[dots.upperBound...])
                    let lower = a.isEmpty ? nil : try dateRange(a).0
                    let upper = b.isEmpty ? nil : try dateRange(b).1
                    return .date(lower: lower, upper: upper)
                }
                let r = try dateRange(v)
                return .date(lower: r.0, upper: r.1)
            case "newer_than":
                return .date(lower: try relative(v), upper: nil, relative: v)
            case "older_than":
                return .date(lower: nil, upper: try relative(v), relative: v)
            case "has":
                switch v.lowercased() {
                case "attachment", "attachments", "attach": return .hasAttachment
                default: throw QueryError(message: "Unknown has:\(v) (try has:attachment)")
                }
            case "is":
                switch v.lowercased() {
                case "unread": return .read(false)
                case "read": return .read(true)
                case "flagged", "starred": return .flagged(true)
                case "unflagged", "unstarred": return .flagged(false)
                default: throw QueryError(message: "Unknown is:\(v) (try is:unread, is:read, is:flagged)")
                }
            default:
                return textLeaf(nil, "\(field):\(value)", quoted)
            }
        }

        func textLeaf(_ field: TextField?, _ value: String, _ quoted: Bool) -> QueryNode? {
            var v = value
            var prefix = false
            if !quoted && v.hasSuffix("*") {
                prefix = true
                while v.hasSuffix("*") { v.removeLast() }
            }
            // Terms with no letters or digits tokenize to nothing.
            guard v.unicodeScalars.contains(where: { CharacterSet.alphanumerics.contains($0) }) else { return nil }
            return .text(field: field, value: v, prefix: prefix)
        }

        /// The [start, end) of the period a date names: a year, month or day.
        func dateRange(_ s: String) throws -> (Int64, Int64) {
            let parts = s.split(whereSeparator: { $0 == "-" || $0 == "/" || $0 == "." }).map(String.init)
            let nums = parts.compactMap { Int($0) }
            guard nums.count == parts.count, (1...3).contains(nums.count), nums[0] >= 1900, nums[0] <= 2100 else {
                throw QueryError(message: "Can't read date \"\(s)\" (use YYYY, YYYY-MM or YYYY-MM-DD)")
            }
            var comps = DateComponents()
            comps.year = nums[0]
            comps.month = nums.count > 1 ? nums[1] : 1
            comps.day = nums.count > 2 ? nums[2] : 1
            // A calendar turns February 30 into March 1 or 2 without complaint.
            guard let start = calendar.date(from: comps),
                  calendar.dateComponents([.year, .month, .day], from: start) == comps else {
                throw QueryError(message: "Can't read date \"\(s)\"")
            }
            let unit: Calendar.Component = nums.count == 1 ? .year : nums.count == 2 ? .month : .day
            let end = calendar.date(byAdding: unit, value: 1, to: start)!
            return (Int64(start.timeIntervalSince1970), Int64(end.timeIntervalSince1970))
        }

        func relative(_ s: String) throws -> Int64 {
            guard let unitChar = s.last, let n = Int(s.dropLast()), n >= 0 else {
                throw QueryError(message: "Can't read \"\(s)\" (use e.g. 7d, 3w, 6m, 2y)")
            }
            let comp: Calendar.Component
            switch unitChar.lowercased() {
            case "d": comp = .day
            case "w": comp = .weekOfYear
            case "m": comp = .month
            case "y": comp = .year
            default: throw QueryError(message: "Can't read \"\(s)\" (use e.g. 7d, 3w, 6m, 2y)")
            }
            // Absurdly large values have no date, or one Int64 can't hold.
            guard let d = calendar.date(byAdding: comp, value: -n, to: now), d >= .distantPast else {
                throw QueryError(message: "\"\(s)\" is too far back")
            }
            return Int64(d.timeIntervalSince1970)
        }
    }
}

// MARK: - SQL compilation

public struct CompiledQuery {
    /// A boolean SQL expression over `m` (messages) and `mb` (mailboxes).
    public let whereClause: String
    public let params: [SQLValue]
}

public enum QueryCompiler {
    static func ftsColumns(_ f: TextField?) -> String? {
        switch f {
        case nil: return nil
        case .from: return "frm"
        case .to: return "{rcpt cc}"
        case .cc: return "cc"
        case .subject: return "subj"
        case .body: return "body"
        case .attachment: return "att"
        }
    }

    static func ftsPhrase(_ value: String, prefix: Bool) -> String {
        "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\"" + (prefix ? "*" : "")
    }

    /// An FTS5 MATCH expression for a subtree made only of text terms
    /// combined with AND/OR; nil if the subtree contains anything else.
    static func ftsExpression(_ node: QueryNode) -> String? {
        switch node {
        case .text(let field, let value, let prefix):
            let phrase = ftsPhrase(value, prefix: prefix)
            if let cols = ftsColumns(field) { return "\(cols) : \(phrase)" }
            return phrase
        case .and(let kids):
            let parts = kids.map(ftsExpression)
            if parts.contains(where: { $0 == nil }) { return nil }
            return "(" + parts.map { $0! }.joined(separator: " AND ") + ")"
        case .or(let kids):
            let parts = kids.map(ftsExpression)
            if parts.contains(where: { $0 == nil }) { return nil }
            return "(" + parts.map { $0! }.joined(separator: " OR ") + ")"
        default:
            return nil
        }
    }

    public static func compile(_ node: QueryNode) -> CompiledQuery {
        var params: [SQLValue] = []
        let sql = compile(node, &params)
        return CompiledQuery(whereClause: sql, params: params)
    }

    static func ftsIn(_ expr: String, _ params: inout [SQLValue]) -> String {
        params.append(.text(expr))
        return "m.rowid IN (SELECT rowid FROM fts WHERE fts MATCH ?)"
    }

    static func likePattern(_ s: String) -> String {
        let escaped = s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
        return "%" + escaped + "%"
    }

    static func compile(_ node: QueryNode, _ params: inout [SQLValue]) -> String {
        if let fts = ftsExpression(node) { return ftsIn(fts, &params) }
        switch node {
        case .and(let kids):
            // Merge the plain text terms into one FTS query; compile the rest.
            let textKids = kids.filter { ftsExpression($0) != nil }
            let others = kids.filter { ftsExpression($0) == nil }
            var clauses: [String] = []
            if !textKids.isEmpty {
                let expr = textKids.map { ftsExpression($0)! }.joined(separator: " AND ")
                clauses.append(ftsIn(expr, &params))
            }
            for k in others { clauses.append(compile(k, &params)) }
            return "(" + clauses.joined(separator: " AND ") + ")"
        case .or(let kids):
            return "(" + kids.map { compile($0, &params) }.joined(separator: " OR ") + ")"
        case .not(let inner):
            return "NOT " + compile(inner, &params)
        case .text:
            fatalError("unreachable: text is always FTS-expressible")
        case .folder(let f):
            params.append(.text(likePattern(f)))
            return "mb.folder LIKE ? ESCAPE '\\'"
        case .account(let a):
            params.append(.text(likePattern(a)))
            params.append(.text(a))
            return "(mb.account_name LIKE ? ESCAPE '\\' OR mb.account_id = ?)"
        case .date(let lower, let upper, _):
            var c: [String] = []
            if let l = lower { params.append(.int(l)); c.append("m.date >= ?") }
            if let u = upper { params.append(.int(u)); c.append("m.date < ?") }
            return c.isEmpty ? "1" : "(" + c.joined(separator: " AND ") + ")"
        case .hasAttachment:
            return "m.has_attachments = 1"
        case .read(let r):
            return r ? "m.read = 1" : "m.read = 0"
        case .flagged(let f):
            return f ? "m.flagged = 1" : "m.flagged = 0"
        }
    }

    /// Positive text terms, for highlighting matches in the UI.
    public static func highlightTerms(_ node: QueryNode) -> [String] {
        switch node {
        case .text(_, let v, _): return [v]
        case .and(let k), .or(let k): return k.flatMap(highlightTerms)
        default: return []
        }
    }
}
