import Foundation
import Testing
@testable import MailTrawlCore

struct QuerySyntaxTests {
    /// The marked substrings with their kinds, in order.
    func marks(_ q: String) -> [String] {
        let ns = q as NSString
        return QuerySyntax.spans(q).map { span in
            let tag: String
            switch span.kind {
            case .field: tag = "F"
            case .op: tag = "O"
            case .quoted: tag = "Q"
            }
            return "\(tag):\(ns.substring(with: span.range))"
        }
    }

    @Test func fieldsAndOperators() {
        #expect(marks("subject:(invoice OR receipt) -from:github") ==
                ["F:subject:", "O:(", "O:OR", "O:)", "O:-", "F:from:"])
    }

    @Test func pipeAndAnd() {
        #expect(marks("a | b AND c") == ["O:|", "O:AND"])
    }

    @Test func quotesAreOpaque() {
        #expect(marks("subject:\"red OR -slippers\" x") == ["F:subject:", "Q:\"red OR -slippers\""])
        #expect(marks("\"unterminated OR") == ["Q:\"unterminated OR"])
    }

    @Test func plainWordsAreNotSyntax() {
        // Lowercase or, hyphenated words, unknown fields and mid-word colons.
        #expect(marks("coffee or tea e-mail re:hello ORegon 10:30") == [])
    }

    @Test func utf16Ranges() {
        // An emoji before a field shifts UTF-16 offsets by two.
        let spans = QuerySyntax.spans("😀 from:x")
        #expect(spans == [QuerySyntax.Span(range: NSRange(location: 3, length: 5), kind: .field)])
    }
}
