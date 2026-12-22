import Foundation
import Testing
@testable import MailTrawlCore

struct MIMETests {
    func parse(_ s: String) -> ParsedMessage {
        MIME.parse(Data(s.replacingOccurrences(of: "\n", with: "\r\n").utf8))
    }

    @Test func simpleMessage() {
        let m = parse("""
            From: "Lynch, Sean" <sean@example.com>
            To: jeff@example.com, Bob <bob@example.com>
            Cc: =?UTF-8?Q?Ren=C3=A9e?= <renee@example.com>
            Subject: Red
             slippers
            Message-ID: <abc@example.com>

            Hello there.
            """)
        #expect(m.subject == "Red slippers")
        #expect(m.from == [EmailAddress(name: "Lynch, Sean", address: "sean@example.com")])
        #expect(m.to.map(\.address) == ["jeff@example.com", "bob@example.com"])
        #expect(m.cc == [EmailAddress(name: "Renée", address: "renee@example.com")])
        #expect(m.messageID == "<abc@example.com>")
        #expect(m.body == "Hello there.")
        #expect(!m.hasAttachments)
    }

    @Test func encodedWords() {
        #expect(MIME.decodeEncodedWords("=?utf-8?B?SGVsbG8gV29ybGQ=?=") == "Hello World")
        // Whitespace between adjacent encoded words is dropped.
        #expect(MIME.decodeEncodedWords("=?iso-8859-1?Q?caf=E9?= =?iso-8859-1?Q?_au_lait?=") == "café au lait")
        #expect(MIME.decodeEncodedWords("Re: =?UTF-8?Q?na=C3=AFve?= idea") == "Re: naïve idea")
    }

    @Test func multipartAlternativePrefersPlain() {
        let m = parse("""
            Subject: alt
            Content-Type: multipart/alternative; boundary="XX"

            preamble
            --XX
            Content-Type: text/plain; charset=utf-8
            Content-Transfer-Encoding: quoted-printable

            caf=C3=A9 plain=
             text
            --XX
            Content-Type: text/html

            <p>html version</p>
            --XX--
            """)
        #expect(m.body == "café plain text")
    }

    @Test func htmlOnlyAndAttachments() {
        let m = parse("""
            Subject: mixed
            Content-Type: multipart/mixed; boundary=b1

            --b1
            Content-Type: text/html; charset="windows-1252"

            <html><head><style>p {color: red}</style><title>T</title></head>
            <body><p>Hello&nbsp;&amp; welcome</p><!-- hidden --><script>x()</script>Bye&#8230;</body></html>
            --b1
            Content-Type: application/pdf; name="budget.pdf"
            Content-Disposition: attachment; filename="budget.pdf"
            Content-Transfer-Encoding: base64

            JVBERi0xLjQK
            --b1
            Content-Type: image/png
            Content-Disposition: inline
            Content-ID: <logo>

            iVBORw0KGgo=
            --b1
            Content-Type: application/octet-stream
            Content-Disposition: attachment; filename*=UTF-8''r%C3%A9sum%C3%A9.docx

            abc
            --b1--
            """)
        #expect(m.body == "Hello & welcome\nBye…")
        #expect(m.hasAttachments)
        #expect(m.attachmentNames == ["budget.pdf", "résumé.docx"])
    }

    @Test func nestedAndForwarded() {
        let m = parse("""
            Subject: fwd
            Content-Type: multipart/mixed; boundary="outer"

            --outer
            Content-Type: multipart/alternative; boundary="inner"

            --inner
            Content-Type: text/plain

            See below.
            --inner--
            --outer
            Content-Type: message/rfc822

            From: Alice <alice@example.com>
            Subject: Original

            Original body.
            --outer--
            """)
        #expect(m.body.contains("See below."))
        #expect(m.body.contains("Subject: Original"))
        #expect(m.body.contains("Original body."))
    }

    @Test func base64AndCharsetFallback() {
        let m = parse("""
            Subject: b64
            Content-Type: text/plain; charset=bogus-charset
            Content-Transfer-Encoding: base64

            SGVsbG8gZnJvbSBiYXNlNjQ=
            """)
        #expect(m.body == "Hello from base64")
    }

    @Test func rfc2231Continuations() {
        let (type, params) = MIME.parseParameterized(
            "application/pdf; name*0*=UTF-8''long%20na; name*1*=me.pdf; foo=\"a;b\"")
        #expect(type == "application/pdf")
        #expect(params["name"] == "long name.pdf")
        #expect(params["foo"] == "a;b")
    }

    @Test func addressEdgeCases() {
        #expect(MIME.parseAddressList("undisclosed-recipients:;") == [])
        #expect(MIME.parseAddressList("sean@example.com (Sean Lynch)")
                == [EmailAddress(name: "Sean Lynch", address: "sean@example.com")])
        #expect(MIME.parseAddressList("Team: a@x.example, b@x.example;").map(\.address) == ["a@x.example", "b@x.example"])
        #expect(MIME.parseAddressList("\"a@x.example\" <a@x.example>") == [EmailAddress(name: "", address: "a@x.example")])
    }

    @Test func emlxFraming() {
        let msg = "Subject: hi\n\nbody\n"
        let emlx = "\(msg.utf8.count)    \n\(msg)<?xml version=\"1.0\"?><plist><dict/></plist>"
        let m = MIME.parseEmlx(Data(emlx.utf8))
        #expect(m?.subject == "hi")
        #expect(m?.body == "body")
    }

    @Test func messageDirSharding() {
        #expect(MailLibrary.relativeMessageDir(rowid: 1) == "Data/Messages")
        #expect(MailLibrary.relativeMessageDir(rowid: 47698) == "Data/7/4/Messages")
        #expect(MailLibrary.relativeMessageDir(rowid: 149361) == "Data/9/4/1/Messages")
    }

    @Test func mailboxURL() {
        let p = MailLibrary.parseMailboxURL("imap://ABC/ECC/Tech%20list")
        #expect(p?.account == "ABC")
        #expect(p?.components == ["ECC", "Tech list"])
    }

    func collect(_ parts: [String], max: Int) -> String {
        var c = MIME.Collector(maxBody: max)
        parts.forEach { c.append($0) }
        return c.text
    }

    @Test func bodyCap() {
        // One byte under the cap: no room for the separator, so stop there.
        #expect(collect(["abc", "d"], max: 4) == "abc")
        #expect(collect(["abc", "d"], max: 5) == "abc")
        #expect(collect(["abc", "defg"], max: 7) == "abc\n\nde")
        // The cap is in bytes, and never splits a character's encoding.
        #expect(collect(["日本語"], max: 7) == "日本")
        #expect(collect(["ab", "日本"], max: 6) == "ab")
        for max in 0...40 {
            #expect(collect(["naïve café", "日本語テキスト", "👩‍👩‍👧 end"], max: max).utf8.count <= max)
        }
    }

    @Test func bodyCapAcrossParts() {
        let raw = "Content-Type: multipart/mixed; boundary=b\r\n\r\n--b\r\n\r\nabc\r\n--b\r\n\r\nd\r\n--b--\r\n"
        #expect(MIME.parse(Data(raw.utf8), maxBody: 4).body == "abc")
    }

    @Test func attachedMessages() {
        func forwarded(_ headers: String) -> ParsedMessage {
            parse("Content-Type: multipart/mixed; boundary=b\n\n--b\n\(headers)\n\nSubject: Inner\n\nInner body.\n--b--\n")
        }
        let file = forwarded("Content-Type: message/rfc822\nContent-Disposition: attachment; filename=\"forward.eml\"")
        #expect(file.hasAttachments)
        #expect(file.attachmentNames == ["forward.eml"])
        #expect(file.body.contains("Inner body."))
        #expect(forwarded("Content-Type: message/rfc822\nContent-Disposition: attachment").hasAttachments)
        #expect(!forwarded("Content-Type: message/rfc822").hasAttachments)
    }

    @Test func corruptEmlxCount() {
        let m = MIME.parseEmlx(Data("\(Int.max)\nSubject: hi\n\nbody\n".utf8))
        #expect(m?.subject == "hi")
        #expect(MIME.parseEmlx(Data("nonsense\nSubject: hi\n".utf8)) == nil)
    }

    @Test func htmlSkippedContent() {
        // </head> is optional.
        #expect(HTMLText.plainText("<html><head><title>T</title><style>p{}</style><body><p>text") == "text")
        // '<' inside a script or style is not a tag.
        #expect(HTMLText.plainText("<script>if(a<b)x();</script><p>Hello") == "Hello")
        #expect(HTMLText.plainText("<STYLE>a<b \"</Style >Hi</b> 1 < 2") == "Hi 1 < 2")
        #expect(HTMLText.plainText("a<script>never closed") == "a")
    }

    func alternative(_ parts: String...) -> ParsedMessage {
        parse("Content-Type: multipart/alternative; boundary=b\n\n" + parts.map { "--b\n" + $0 + "\n" }.joined() + "--b--\n")
    }

    @Test func emptyPlainAlternativeFallsBackToHTML() {
        let html = "Content-Type: text/html\n\n<p>The real text</p>"
        #expect(alternative("Content-Type: text/plain\n\n \n", html).body == "The real text")
        #expect(alternative(html, "Content-Type: text/plain\n\n").body == "The real text")
        // A plain part with text is still the one used, once.
        #expect(alternative("Content-Type: text/plain\n\nPlain", html).body == "Plain")
        // Attachments inside a fallback are listed once.
        let mixed = "Content-Type: multipart/mixed; boundary=c\n\n--c\nContent-Type: text/html\n\nHi\n--c\n"
            + "Content-Type: application/pdf; name=a.pdf\n\nx\n--c--"
        let m = alternative("Content-Type: text/plain\n\n", mixed)
        #expect(m.body == "Hi")
        #expect(m.attachmentNames == ["a.pdf"])
    }

    @Test func boundaryThatStartsWithItsParents() {
        let m = parse("""
            Content-Type: multipart/mixed; boundary="X"

            --X
            Content-Type: multipart/alternative; boundary="X_alt"

            --X_alt
            Content-Type: text/plain

            plain
            --X_alt
            Content-Type: text/html

            <p>html</p>
            --X_alt--
            --X \t
            Content-Type: text/plain

            after
            --X--
            """)
        #expect(m.body == "plain\n\nafter")
    }

    @Test func charactersSplitBetweenEncodedWords() {
        // "é" is C3 A9; the halves are in separate words.
        #expect(MIME.decodeEncodedWords("=?utf-8?Q?caf=C3?= =?UTF-8?Q?=A9_noir?=") == "café noir")
        #expect(MIME.decodeEncodedWords("=?utf-8?B?5pel5g==?= =?utf-8?B?nKw=?=") == "日本")
        // Different charsets, and ordinary text, still separate words.
        #expect(MIME.decodeEncodedWords("=?utf-8?Q?=C3=A9?= =?iso-8859-1?Q?=E9?= x =?utf-8?Q?=C3=A9?=") == "éé x é")
    }

    @Test func charactersSplitBetweenFilenameSegments() {
        let (_, p) = MIME.parseParameterized("attachment; filename*0*=utf-8''caf%C3; filename*1*=%A9; filename*2=.pdf")
        #expect(p["filename"] == "café.pdf")
        #expect(MIME.parseParameterized("a; filename*=utf-8''%C3%A9.txt").1["filename"] == "é.txt")
    }

    @Test func forgivingBase64() {
        func decode(_ s: String) -> String { String(decoding: MIME.decodeBase64(s.utf8), as: UTF8.self) }
        #expect(decode("aGVsbG8gd29ybGQ=") == "hello world")
        #expect(decode("aGVsbG8gd29ybGQ") == "hello world") // no padding
        #expect(decode("aGVs\r\nbG8g d29y!bGQ=") == "hello world")
        #expect(decode("aGVsbG8=IHdvcmxk") == "hello world") // two runs joined
        #expect(decode("") == "")
        #expect(parse("Content-Transfer-Encoding: base64\n\naGVsbG8gd29ybGQ").body == "hello world")
        for n in 0..<50 {
            let d = Data((0..<n).map { UInt8($0 * 37 % 256) })
            #expect(MIME.decodeBase64(d.base64EncodedString().utf8) == [UInt8](d))
        }
    }

    @Test func badBytesInUTF8() {
        // One bad byte among good characters loses only itself…
        let bytes = Array("héllo wörld ".utf8) + [0xFF] + Array(" naïve".utf8)
        #expect(Charset.decode(bytes, charset: "utf-8") == "héllo wörld \u{FFFD} naïve")
        // …and Windows-1252 text labelled UTF-8 is still recognised.
        #expect(Charset.decode([0x63, 0x61, 0x66, 0xE9], charset: "utf-8") == "café")
    }

    @Test func nulCharacters() {
        #expect(parse("Subject: a\u{0}b\n\nbefore\u{0} after").body == "before after")
        #expect(HTMLText.plainText("a&#0;b") == "a\u{FFFD}b")
        #expect(HTMLText.plainText("a&#xD800;b") == "a\u{FFFD}b")
    }

    @Test func strayQuotesInTags() {
        #expect(HTMLText.plainText("<td width=\"100\"\">one</td><td>two \"x\"</td>") == "one two \"x\"")
        #expect(HTMLText.plainText("<font face=Arial'>it's here</font>") == "it's here")
        #expect(HTMLText.plainText("<a title=\"never closed>text</a> <b>more</b>") == "text more")
        // A quoted '>' is still part of the value.
        #expect(HTMLText.plainText("<a title = \"x > y\">link</a>") == "link")
    }

    @Test func onlyALetterStartsATag() {
        #expect(HTMLText.plainText("<p>I <3 you all</p><p>next</p>").contains("I <3 you all"))
        #expect(HTMLText.plainText("x <5 and y > 2 end") == "x <5 and y > 2 end")
        #expect(HTMLText.plainText("a <b>bold</b> <h1>head</h1>").contains("bold"))
        #expect(!HTMLText.plainText("a <b>bold</b>").contains("<"))
    }

    @Test func windowsLineEndingsInHTML() {
        #expect(HTMLText.plainText("<p>a</p>\r\n\r\n\r\n\r\n<p>b</p>") == HTMLText.plainText("<p>a</p>\n\n\n\n<p>b</p>"))
        #expect(!HTMLText.plainText("one\r\n   two\r\n").contains("\r"))
    }

    private func message(_ s: String) -> ParsedMessage {
        MIME.parse(Data(s.replacingOccurrences(of: "\n", with: "\r\n").utf8))
    }

    @Test func invitationsShowTheirHTML() {
        let calendar = "Content-Type: text/calendar; method=REQUEST\n\nBEGIN:VCALENDAR\nUID:42\nEND:VCALENDAR\n"
        func invitation(_ parts: String...) -> ParsedMessage {
            message("Subject: Lunch\nContent-Type: multipart/alternative; boundary=X\n\n"
                + parts.map { "--X\n" + $0 }.joined() + "--X--\n")
        }
        let html = "Content-Type: text/html\n\n<p>Join us for lunch</p>\n"
        #expect(invitation(html, calendar).body == "Join us for lunch")
        #expect(invitation("Content-Type: text/plain\n\n\n", html, calendar).body == "Join us for lunch")
        let related = "Content-Type: multipart/related; boundary=Y\n\n--Y\n" + html + "--Y--\n"
        #expect(invitation(related, calendar).body == "Join us for lunch")
        #expect(invitation(calendar).body.contains("UID:42")) // better than nothing
    }

    @Test func encodedAttachedMessages() {
        let inner = "From: Ann <ann@example.com>\r\nSubject: Inner words\r\n\r\nThe hidden caf\u{E9} text\r\n"
        func outer(_ type: String, _ cte: String, _ body: String) -> ParsedMessage {
            message("Subject: Fwd\nContent-Type: \(type)\nContent-Transfer-Encoding: \(cte)\n\n" + body)
        }
        let b64 = Data(inner.utf8).base64EncodedString(options: .lineLength76Characters)
        let qp = inner.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\u{E9}", with: "=C3=A9")
        for m in [outer("message/global", "base64", b64), outer("message/rfc822", "quoted-printable", qp),
                  outer("message/rfc822", "base64", inner.replacingOccurrences(of: "\r\n", with: "\n"))] { // mislabelled
            #expect(m.body.contains("Subject: Inner words"))
            #expect(m.body.contains("The hidden caf\u{E9} text"))
        }
    }

    /// Windows' additions to the East Asian charsets, under the plain labels.
    @Test func eastAsianExtensions() {
        #expect(Charset.decode([0x93, 0xFA, 0x96, 0x7B, 0x8C, 0xEA, 0x87, 0x40], charset: "Shift_JIS") == "\u{65E5}\u{672C}\u{8A9E}\u{2460}")
        #expect(Charset.decode([0xE9, 0x46], charset: "gb2312") == "\u{9555}")
        #expect(Charset.decode([0x8C, 0x63], charset: "euc-kr") == "\u{B620}")
        #expect(Charset.decode([0xF9, 0xD6], charset: "big5") == "\u{7881}")
    }

    @Test func badBytesInEastAsianText() {
        let word: [UInt8] = [0x93, 0xFA, 0x96, 0x7B] // 日本
        let nihon = "\u{65E5}\u{672C}"
        // Cut off inside a character.
        #expect(Charset.decode(word + [0x0A] + word + [0x93], charset: "shift_jis") == nihon + "\n" + nihon + "\u{FFFD}")
        // A stray byte in the middle spoils only itself.
        #expect(Charset.decode(word + [0xFF, 0x20] + word, charset: "shift_jis") == nihon + "\u{FFFD} " + nihon)
        // Really UTF-8, whatever the label says.
        #expect(Charset.decode(Array("caf\u{E9} \u{2014} na\u{EF}ve".utf8), charset: "euc-kr") == "caf\u{E9} \u{2014} na\u{EF}ve")
    }
}
