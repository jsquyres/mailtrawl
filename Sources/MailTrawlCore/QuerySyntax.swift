import Foundation

/// Marks the syntax in a query string for display: field names
/// (`from:`), operators (OR, |, AND, a leading -, parentheses) and quoted
/// phrases. Purely lexical and forgiving: it never fails, and text inside
/// quotes is never marked as syntax.
public enum QuerySyntax {
    public enum Kind: Sendable, Equatable {
        /// A known field name with its colon, e.g. `subject:`.
        case field
        /// OR, |, AND, a negating -, or a parenthesis.
        case op
        /// A quoted phrase, quotes included.
        case quoted
    }

    public struct Span: Sendable, Equatable {
        /// UTF-16 range, as NSString and AppKit text views count.
        public let range: NSRange
        public let kind: Kind
    }

    private static let fieldNames: Set<String> =
        Set(QueryParser.textFields.keys).union(QueryParser.otherFields)

    public static func spans(_ s: String) -> [Span] {
        let u = Array(s.utf16)
        var out: [Span] = []
        var i = 0
        /// True when position `j` starts a term (start, after space or "(").
        func atTermStart(_ j: Int) -> Bool {
            if j == 0 || isSpace(u[j - 1]) || u[j - 1] == 0x28 { return true }
            // Just after a negating "-" that itself starts a term.
            return u[j - 1] == 0x2D && (j == 1 || isSpace(u[j - 2]) || u[j - 2] == 0x28)
        }
        while i < u.count {
            let c = u[i]
            if c == 0x22 { // "
                var j = i + 1
                while j < u.count && u[j] != 0x22 { j += 1 }
                let end = min(j + 1, u.count)
                out.append(Span(range: NSRange(location: i, length: end - i), kind: .quoted))
                i = end
                continue
            }
            if c == 0x28 || c == 0x29 || c == 0x7C { // ( ) |
                out.append(Span(range: NSRange(location: i, length: 1), kind: .op))
                i += 1
                continue
            }
            if c == 0x2D, atTermStart(i), i + 1 < u.count, !isSpace(u[i + 1]) { // -term
                out.append(Span(range: NSRange(location: i, length: 1), kind: .op))
                i += 1
                continue
            }
            if isSpace(c) { i += 1; continue }
            // A word: up to space, quote, paren or colon.
            var j = i
            while j < u.count, !isSpace(u[j]), ![0x22, 0x28, 0x29, 0x3A].contains(u[j]) { j += 1 }
            let word = String(utf16CodeUnits: Array(u[i..<j]), count: j - i)
            if j < u.count, u[j] == 0x3A, atTermStart(i), fieldNames.contains(word.lowercased()) {
                out.append(Span(range: NSRange(location: i, length: j - i + 1), kind: .field))
                i = j + 1
                continue
            }
            let endsTerm = j == u.count || isSpace(u[j]) || u[j] == 0x28 || u[j] == 0x22
            if (word == "OR" || word == "AND"), atTermStart(i), endsTerm {
                out.append(Span(range: NSRange(location: i, length: j - i), kind: .op))
            }
            i = max(j, i + 1)
        }
        return out
    }

    private static func isSpace(_ c: UInt16) -> Bool { c == 0x20 || c == 0x09 || c == 0x0A || c == 0xA0 }
}
