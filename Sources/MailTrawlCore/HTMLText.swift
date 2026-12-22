import Foundation

/// Fast, approximate HTML → plain text for indexing: drops tags, comments,
/// and the contents of <style>, <script> and <title>; decodes
/// entities; collapses whitespace.
public enum HTMLText {
    /// Not "head": its </head> is optional, so waiting for one could drop the
    /// whole body, and the elements in it that hold text are listed here.
    private static let skipContent: Set<String> = ["style", "script", "title", "xml"]
    private static let blockTags: Set<String> = [
        "br", "p", "div", "tr", "li", "ul", "ol", "table", "h1", "h2", "h3", "h4", "h5", "h6",
        "blockquote", "pre", "hr", "section", "article", "header", "footer", "dt", "dd",
    ]

    public static func plainText(_ html: String) -> String {
        let s = Array(html.unicodeScalars)
        var out = String.UnicodeScalarView()
        out.reserveCapacity(s.count / 2)
        var i = 0
        let n = s.count
        var skipUntil: String? = nil   // closing tag name we are waiting for
        // Quote characters known not to occur again, so an unclosed one
        // costs only one scan of the rest of the message.
        var usedUp = Set<Unicode.Scalar>()

        func lowerName(from start: Int) -> (String, Int) {
            var j = start
            var name = ""
            // Only a letter starts a tag: "<3" and "x <5" are text.
            guard j < n, s[j].isASCII, s[j].properties.isAlphabetic else { return ("", j) }
            while j < n {
                let c = s[j]
                if c.properties.isAlphabetic || (c.value >= 0x30 && c.value <= 0x39) {
                    name.unicodeScalars.append(c)
                    j += 1
                } else { break }
            }
            return (name.lowercased(), j)
        }

        while i < n {
            // Skipped content is raw text: a '<' in it (as in "a<b") isn't a
            // tag, so look only for the closing tag itself.
            if let waiting = skipUntil {
                while i < n {
                    if s[i] == "<", i + 1 < n, s[i + 1] == "/" {
                        let (name, afterName) = lowerName(from: i + 2)
                        if name == waiting {
                            i = afterName
                            while i < n && s[i] != ">" { i += 1 }
                            i = min(n, i + 1)
                            break
                        }
                    }
                    i += 1
                }
                skipUntil = nil
                continue
            }
            let c = s[i]
            if c == "<" {
                // Comment
                if i + 3 < n && s[i + 1] == "!" && s[i + 2] == "-" && s[i + 3] == "-" {
                    var j = i + 4
                    while j + 2 < n && !(s[j] == "-" && s[j + 1] == "-" && s[j + 2] == ">") { j += 1 }
                    i = min(n, j + 3)
                    continue
                }
                let closing = i + 1 < n && s[i + 1] == "/"
                let (name, afterName) = lowerName(from: closing ? i + 2 : i + 1)
                if name.isEmpty && !(i + 1 < n && (s[i + 1] == "!" || s[i + 1] == "?")) {
                    // A literal '<' in text.
                    out.append(c)
                    i += 1
                    continue
                }
                // Find the end of the tag, honoring quoted attribute values.
                // A quote opens a value only right after '='; a stray one
                // (as in width="100"") is just a character.
                var j = afterName
                var quote: Unicode.Scalar? = nil
                var firstEnd: Int? = nil
                var previous: Unicode.Scalar = " "
                while j < n {
                    let d = s[j]
                    if d == ">", firstEnd == nil { firstEnd = j }
                    if let q = quote {
                        if d == q { quote = nil }
                    } else if (d == "\"" || d == "'") && previous == "=" && !usedUp.contains(d) {
                        quote = d
                    } else if d == ">" {
                        break
                    }
                    if !d.properties.isWhitespace { previous = d }
                    j += 1
                }
                if let q = quote {
                    // Never closed: end the tag at its first '>' instead.
                    usedUp.insert(q)
                    j = firstEnd ?? n
                }
                i = min(n, j + 1)
                if !closing && skipContent.contains(name) {
                    let selfClosing = j > 0 && j - 1 < n && s[j - 1] == "/"
                    if !selfClosing { skipUntil = name }
                    continue
                }
                if blockTags.contains(name) {
                    out.append("\n")
                } else if name == "td" || name == "th" || name == "img" {
                    out.append(" ")
                }
                continue
            }
            if c == "&" {
                if let (decoded, next) = decodeEntity(s, at: i) {
                    out.append(contentsOf: decoded.unicodeScalars)
                    i = next
                    continue
                }
            }
            out.append(c)
            i += 1
        }
        return collapse(String(out))
    }

    private static let entities: [String: String] = [
        "nbsp": " ", "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'",
        "copy": "©", "reg": "®", "trade": "™", "hellip": "…", "mdash": "—", "ndash": "–",
        "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "bull": "•", "middot": "·",
        "laquo": "«", "raquo": "»", "deg": "°", "euro": "€", "pound": "£", "yen": "¥", "cent": "¢",
        "times": "×", "divide": "÷", "sect": "§", "para": "¶", "iexcl": "¡", "iquest": "¿",
        "zwnj": "", "zwj": "", "shy": "", "ensp": " ", "emsp": " ", "thinsp": " ",
        "agrave": "à", "aacute": "á", "acirc": "â", "auml": "ä", "atilde": "ã", "aring": "å",
        "egrave": "è", "eacute": "é", "ecirc": "ê", "euml": "ë", "igrave": "ì", "iacute": "í",
        "icirc": "î", "iuml": "ï", "ograve": "ò", "oacute": "ó", "ocirc": "ô", "ouml": "ö",
        "otilde": "õ", "oslash": "ø", "ugrave": "ù", "uacute": "ú", "ucirc": "û", "uuml": "ü",
        "ntilde": "ñ", "ccedil": "ç", "szlig": "ß", "Auml": "Ä", "Ouml": "Ö", "Uuml": "Ü",
        "Eacute": "É", "Ntilde": "Ñ",
    ]

    /// Replaces HTML character references (&amp;, &#x27;, …) in plain text.
    public static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        let u = Array(s.unicodeScalars)
        var out = String.UnicodeScalarView()
        var i = 0
        while i < u.count {
            if u[i] == "&", let (rep, next) = decodeEntity(u, at: i) {
                out.append(contentsOf: rep.unicodeScalars)
                i = next
            } else {
                out.append(u[i])
                i += 1
            }
        }
        return String(out)
    }

    private static func decodeEntity(_ s: [Unicode.Scalar], at start: Int) -> (String, Int)? {
        var j = start + 1
        var name = ""
        while j < s.count && j - start <= 10 && s[j] != ";" {
            let c = s[j]
            guard c.properties.isAlphabetic || (c.value >= 0x30 && c.value <= 0x39) || c == "#" else { return nil }
            name.unicodeScalars.append(c)
            j += 1
        }
        guard j < s.count, s[j] == ";", !name.isEmpty else { return nil }
        if name.hasPrefix("#") {
            let digits = name.dropFirst()
            let value: UInt32?
            if digits.first == "x" || digits.first == "X" {
                value = UInt32(digits.dropFirst(), radix: 16)
            } else {
                value = UInt32(digits)
            }
            guard let v = value else { return nil }
            // Zero-width and invisible characters used as email "preheader" padding.
            if [0x200B, 0x200C, 0x200D, 0xFEFF, 0xAD, 0x34F, 0x2060].contains(v) { return ("", j + 1) }
            if v == 0xA0 { return (" ", j + 1) }
            // As HTML specifies for &#0; and code points that don't exist.
            guard v != 0, let scalar = Unicode.Scalar(v) else { return ("\u{FFFD}", j + 1) }
            return (String(Character(scalar)), j + 1)
        }
        if let e = entities[name] ?? entities[name.lowercased()] { return (e, j + 1) }
        return nil
    }

    /// Collapses runs of spaces and blank lines.
    static func collapse(_ s: String) -> String {
        var lines: [String] = []
        var blank = 0
        // isNewline, as "\r\n" is one Character, equal to neither of its halves.
        for raw in s.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = raw.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\u{A0}" })
                .joined(separator: " ")
            if line.isEmpty {
                blank += 1
                if blank == 1 && !lines.isEmpty { lines.append("") }
            } else {
                blank = 0
                lines.append(line)
            }
        }
        while lines.last == "" { lines.removeLast() }
        return lines.joined(separator: "\n")
    }
}
