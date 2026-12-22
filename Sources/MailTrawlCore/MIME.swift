import Foundation

public struct EmailAddress: Hashable, Sendable {
    public var name: String
    public var address: String

    public init(name: String, address: String) {
        self.name = name
        self.address = address
    }

    /// "Name <addr>" or just the address.
    public var display: String {
        if name.isEmpty { return address }
        if address.isEmpty { return name }
        return "\(name) <\(address)>"
    }
}

public struct ParsedMessage: Equatable, Sendable {
    public var subject = ""
    public var from: [EmailAddress] = []
    public var to: [EmailAddress] = []
    /// Cc and Bcc recipients.
    public var cc: [EmailAddress] = []
    public var messageID = ""
    public var body = ""
    public var attachmentNames: [String] = []
    public var hasAttachments = false
}

/// A small, forgiving RFC 5322 / MIME parser aimed at extracting searchable
/// text. Attachment bodies are never decoded; only their names are kept.
public enum MIME {
    public static let defaultMaxBody = 128 * 1024

    // MARK: Entry points

    /// Parses an Apple Mail `.emlx` file: a byte-count line, the RFC 5322
    /// message, then an XML property list.
    public static func parseEmlx(_ data: Data, maxBody: Int = defaultMaxBody) -> ParsedMessage? {
        let bytes = [UInt8](data)
        guard let nl = bytes.firstIndex(of: 0x0A) else { return nil }
        let countStr = String(decoding: bytes[0..<nl], as: UTF8.self).trimmingCharacters(in: .whitespaces)
        guard let count = Int(countStr), count >= 0 else { return nil }
        let start = nl + 1
        // Clamp before adding: a corrupt count can be as large as Int.max.
        let end = start + min(count, bytes.count - start)
        return parse(bytes, range: start..<end, maxBody: maxBody)
    }

    public static func parse(_ data: Data, maxBody: Int = defaultMaxBody) -> ParsedMessage {
        let bytes = [UInt8](data)
        return parse(bytes, range: 0..<bytes.count, maxBody: maxBody)
    }

    static func parse(_ bytes: [UInt8], range: Range<Int>, maxBody: Int) -> ParsedMessage {
        var msg = ParsedMessage()
        let (hdrRange, bodyRange) = splitEntity(bytes, range)
        let headers = parseHeaders(bytes, hdrRange)

        msg.subject = cleanWhitespace(decodeEncodedWords(headers.first("subject") ?? ""))
        msg.from = parseAddressList(headers.first("from") ?? "")
        msg.to = headers.all("to").flatMap(parseAddressList)
        msg.cc = (headers.all("cc") + headers.all("bcc")).flatMap(parseAddressList)
        msg.messageID = normalizeMessageID(headers.first("message-id") ?? "")

        var c = Collector(maxBody: maxBody)
        walk(bytes, headers: headers, body: bodyRange, into: &c, depth: 0, defaultType: "text/plain")
        msg.body = c.text
        msg.attachmentNames = c.attachments
        msg.hasAttachments = c.hasAttachments
        return msg
    }

    // MARK: Body traversal

    struct Collector {
        let maxBody: Int
        var text = ""
        var attachments: [String] = []
        var hasAttachments = false
        var full: Bool { text.utf8.count >= maxBody }

        mutating func append(_ s: String) {
            guard !full else { return }
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            let separator = text.isEmpty ? "" : "\n\n"
            let room = maxBody - text.utf8.count - separator.utf8.count
            guard room > 0 else { return }
            if trimmed.utf8.count <= room {
                text += separator + trimmed
                return
            }
            // `room` is in bytes: cut there, backing up to a whole scalar.
            var cut = trimmed.utf8.index(trimmed.startIndex, offsetBy: room)
            while cut > trimmed.startIndex, cut.samePosition(in: trimmed.unicodeScalars) == nil {
                cut = trimmed.utf8.index(before: cut)
            }
            guard cut > trimmed.startIndex else { return }
            text += separator + String(trimmed[..<cut])
        }
    }

    static func walk(_ bytes: [UInt8], headers: Headers, body: Range<Int>, into c: inout Collector,
                     depth: Int, defaultType: String) {
        guard depth < 20 else { return }
        let (ctype, ctParams) = parseParameterized(headers.first("content-type") ?? defaultType)
        let type = ctype.isEmpty ? defaultType : ctype
        let (disposition, dispParams) = parseParameterized(headers.first("content-disposition") ?? "")
        let filename = (dispParams["filename"] ?? ctParams["name"]).map(decodeEncodedWords)
        let cte = (headers.first("content-transfer-encoding") ?? "").trimmingCharacters(in: .whitespaces).lowercased()

        if type.hasPrefix("multipart/") {
            guard let boundary = ctParams["boundary"], !boundary.isEmpty else {
                // Malformed: treat the body as plain text.
                c.append(decodeText(bytes, body, cte: cte, charset: nil))
                return
            }
            let parts = splitMultipart(bytes, body, boundary: boundary)
            let childDefault = type == "multipart/digest" ? "message/rfc822" : "text/plain"
            if type == "multipart/alternative" {
                // Prefer the plain-text alternative; then HTML, or a multipart
                // that holds it, the last (usually richest) first; and only
                // then other text, such as an invitation's text/calendar.
                let parsed = parts.map { r -> (Headers, Range<Int>) in
                    let (h, b) = splitEntity(bytes, r)
                    return (parseHeaders(bytes, h), b)
                }
                let types = parsed.map { parseParameterized($0.0.first("content-type") ?? childDefault).0 }
                let plain = types.firstIndex(of: "text/plain")
                func isRich(_ i: Int) -> Bool { types[i] == "text/html" || types[i].hasPrefix("multipart/") }
                let others = parsed.indices.reversed().filter { $0 != plain }
                // An empty plain part (common in newsletters) says nothing:
                // go on to the next choice until one yields text.
                let order = (plain.map { [$0] } ?? []) + others.filter(isRich) + others.filter { !isRich($0) }
                let before = c.text.utf8.count
                for i in order {
                    let p = parsed[i]
                    if c.text.utf8.count == before {
                        walk(bytes, headers: p.0, body: p.1, into: &c, depth: depth + 1, defaultType: childDefault)
                    } else {
                        // Still collect attachment names from the others.
                        var scratch = Collector(maxBody: 0)
                        walk(bytes, headers: p.0, body: p.1, into: &scratch, depth: depth + 1, defaultType: childDefault)
                        c.attachments += scratch.attachments
                        c.hasAttachments = c.hasAttachments || scratch.hasAttachments
                    }
                }
            } else {
                for r in parts {
                    let (h, b) = splitEntity(bytes, r)
                    walk(bytes, headers: parseHeaders(bytes, h), body: b, into: &c, depth: depth + 1, defaultType: childDefault)
                }
            }
            return
        }

        if type == "message/rfc822" || type == "message/global" {
            // A message attached as a file counts as an attachment; one
            // forwarded in the body (no name, not marked as one) does not.
            let named = !(filename ?? "").isEmpty
            if named { c.attachments.append(filename!) }
            if named || disposition == "attachment" { c.hasAttachments = true }
            // The attached message may itself be encoded as a whole.
            var bytes = bytes, body = body
            if let decoded = decodeEmbedded(bytes, body, cte: cte) {
                bytes = decoded
                body = 0..<decoded.count
            }
            let (h, b) = splitEntity(bytes, body)
            let inner = parseHeaders(bytes, h)
            var summary: [String] = []
            if let f = inner.first("from") { summary.append("From: " + decodeEncodedWords(f)) }
            if let s = inner.first("subject") { summary.append("Subject: " + decodeEncodedWords(s)) }
            c.append(summary.joined(separator: "\n"))
            walk(bytes, headers: inner, body: b, into: &c, depth: depth + 1, defaultType: "text/plain")
            return
        }

        let isText = type.hasPrefix("text/")
        let isAttachment = disposition == "attachment" || !isText || (filename != nil && disposition != "inline")
        if isAttachment {
            // Inline images (logos, signatures) and cryptographic signatures
            // are not what people mean by "attachment".
            if type.hasPrefix("image/") && disposition != "attachment" { return }
            if type.hasSuffix("signature") || type == "application/pkcs7-mime" { return }
            c.hasAttachments = true
            if let filename, !filename.isEmpty { c.attachments.append(filename) }
            return
        }

        guard isText, !c.full else { return }
        let text = decodeText(bytes, body, cte: cte, charset: ctParams["charset"])
        if type == "text/html" {
            c.append(HTMLText.plainText(text))
        } else {
            c.append(text)
        }
    }

    static func decodeText(_ bytes: [UInt8], _ range: Range<Int>, cte: String, charset: String?) -> String {
        let raw = bytes[range]
        return Charset.decode(decodeTransfer(raw, cte: cte) ?? Array(raw), charset: charset)
    }

    /// Undoes a content transfer encoding; nil if there is none to undo.
    private static func decodeTransfer(_ raw: ArraySlice<UInt8>, cte: String) -> [UInt8]? {
        switch cte {
        case "base64": return decodeBase64(raw)
        case "quoted-printable": return decodeQuotedPrintable(raw)
        default: return nil
        }
    }

    /// The bytes of an attached message sent encoded; nil if it wasn't, also
    /// when it's labelled base64 but plainly starts with a header (base64
    /// has no colons).
    private static func decodeEmbedded(_ bytes: [UInt8], _ body: Range<Int>, cte: String) -> [UInt8]? {
        let raw = bytes[body]
        if cte == "base64" {
            let firstLine = raw.drop { $0 == 0x0A || $0 == 0x0D }.prefix { $0 != 0x0A && $0 != 0x0D }
            if firstLine.contains(0x3A) { return nil }
        }
        return decodeTransfer(raw, cte: cte)
    }

    /// Forgiving base64: skips anything outside the alphabet, and keeps what
    /// it can of input that is cut short or lacks its final padding (which
    /// Foundation's decoder rejects whole).
    static func decodeBase64<S: Sequence>(_ raw: S) -> [UInt8] where S.Element == UInt8 {
        var out: [UInt8] = []
        out.reserveCapacity(raw.underestimatedCount / 4 * 3)
        var acc: UInt32 = 0
        var bits = 0
        for b in raw {
            let v: UInt8
            switch b {
            case 0x41...0x5A: v = b - 0x41
            case 0x61...0x7A: v = b - 0x61 + 26
            case 0x30...0x39: v = b - 0x30 + 52
            case 0x2B: v = 62
            case 0x2F: v = 63
            case 0x3D: acc = 0; bits = 0; continue // padding ends a group
            default: continue
            }
            acc = acc << 6 | UInt32(v)
            bits += 6
            if bits >= 8 {
                bits -= 8
                out.append(UInt8(truncatingIfNeeded: acc >> UInt32(bits)))
            }
        }
        return out
    }

    // MARK: Entity splitting

    /// Splits an entity into its header block and body. A part that does not
    /// begin with something header-like is treated as all body.
    static func splitEntity(_ bytes: [UInt8], _ range: Range<Int>) -> (Range<Int>, Range<Int>) {
        var i = range.lowerBound
        let end = range.upperBound
        // Does the first line look like a header ("Name: ...")?
        if i < end {
            if bytes[i] == 0x0A || (bytes[i] == 0x0D && i + 1 < end && bytes[i + 1] == 0x0A) {
                let bodyStart = bytes[i] == 0x0A ? i + 1 : i + 2
                return (i..<i, bodyStart..<end)
            }
            var j = i
            var sawColon = false
            while j < end && bytes[j] != 0x0A {
                let b = bytes[j]
                if b == 0x3A { sawColon = true; break }
                if b == 0x20 || b == 0x09 { break }
                j += 1
            }
            if !sawColon { return (i..<i, range) }
        }
        while i < end {
            var lineEnd = i
            while lineEnd < end && bytes[lineEnd] != 0x0A { lineEnd += 1 }
            let isBlank = lineEnd == i || (lineEnd == i + 1 && bytes[i] == 0x0D)
            if isBlank {
                return (range.lowerBound..<i, min(lineEnd + 1, end)..<end)
            }
            i = lineEnd + 1
        }
        return (range.lowerBound..<end, end..<end)
    }

    static func splitMultipart(_ bytes: [UInt8], _ range: Range<Int>, boundary: String) -> [Range<Int>] {
        let delim = Array(("--" + boundary).utf8)
        var parts: [Range<Int>] = []
        var partStart: Int? = nil
        var pos = range.lowerBound
        while let hit = find(delim, in: bytes, from: pos, to: range.upperBound) {
            pos = hit + delim.count
            guard hit == range.lowerBound || bytes[hit - 1] == 0x0A else { continue }
            // The whole line must be the delimiter: a nested part's boundary
            // often begins with its parent's ("X" and "X_alt").
            var rest = pos
            if rest + 1 < range.upperBound, bytes[rest] == 0x2D, bytes[rest + 1] == 0x2D { rest += 2 }
            while rest < range.upperBound, bytes[rest] == 0x20 || bytes[rest] == 0x09 { rest += 1 }
            guard rest == range.upperBound || bytes[rest] == 0x0A || bytes[rest] == 0x0D else { continue }
            // Content ends before the line break preceding the delimiter.
            if let s = partStart {
                var e = hit
                if e > s && bytes[e - 1] == 0x0A { e -= 1 }
                if e > s && bytes[e - 1] == 0x0D { e -= 1 }
                parts.append(s..<max(s, e))
            }
            let isClose = pos + 1 < range.upperBound && bytes[pos] == 0x2D && bytes[pos + 1] == 0x2D
            if isClose { return parts }
            // Skip the rest of the delimiter line (transport padding).
            var lineEnd = pos
            while lineEnd < range.upperBound && bytes[lineEnd] != 0x0A { lineEnd += 1 }
            partStart = min(lineEnd + 1, range.upperBound)
            pos = partStart!
        }
        // Unterminated multipart: keep whatever followed the last delimiter.
        if let s = partStart, s < range.upperBound { parts.append(s..<range.upperBound) }
        return parts
    }

    static func find(_ needle: [UInt8], in bytes: [UInt8], from: Int, to: Int) -> Int? {
        guard !needle.isEmpty, to - from >= needle.count else { return nil }
        return bytes.withUnsafeBufferPointer { hay -> Int? in
            needle.withUnsafeBufferPointer { nd -> Int? in
                guard let base = hay.baseAddress, let nbase = nd.baseAddress else { return nil }
                guard let p = memmem(base + from, to - from, nbase, nd.count) else { return nil }
                return UnsafePointer<UInt8>(p.assumingMemoryBound(to: UInt8.self)) - base
            }
        }
    }

    // MARK: Headers

    struct Headers {
        var fields: [(name: String, value: String)] = []
        func first(_ name: String) -> String? { fields.first { $0.name == name }?.value }
        func all(_ name: String) -> [String] { fields.filter { $0.name == name }.map(\.value) }
    }

    static func parseHeaders(_ bytes: [UInt8], _ range: Range<Int>) -> Headers {
        var h = Headers()
        guard !range.isEmpty else { return h }
        let text = Charset.decodeHeaderBytes(bytes[range])
        var name: String?
        var value = ""
        func flush() {
            if let n = name { h.fields.append((n, value.trimmingCharacters(in: .whitespaces))) }
        }
        text.enumerateLines { line, _ in
            let line = line.hasSuffix("\r") ? String(line.dropLast()) : line
            if let f = line.first, f == " " || f == "\t" {
                if name != nil { value += " " + line.trimmingCharacters(in: .whitespaces) }
                return
            }
            flush()
            if let colon = line.firstIndex(of: ":") {
                name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                value = String(line[line.index(after: colon)...])
            } else {
                name = nil
                value = ""
            }
        }
        flush()
        return h
    }

    /// Parses "type/subtype; a=b; c*=utf-8''x" into a lowercased value and
    /// parameters, including RFC 2231 extended and continued parameters.
    static func parseParameterized(_ header: String) -> (String, [String: String]) {
        let pieces = splitOutsideQuotes(header, separator: ";")
        guard let first = pieces.first else { return ("", [:]) }
        let value = first.trimmingCharacters(in: .whitespaces).lowercased()
        var simple: [String: String] = [:]
        var continued: [String: [(Int, String, Bool)]] = [:]
        for piece in pieces.dropFirst() {
            guard let eq = piece.firstIndex(of: "=") else { continue }
            var key = piece[..<eq].trimmingCharacters(in: .whitespaces).lowercased()
            var val = piece[piece.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if val.hasPrefix("\"") && val.hasSuffix("\"") && val.count >= 2 {
                val = String(val.dropFirst().dropLast())
                    .replacingOccurrences(of: "\\\"", with: "\"")
                    .replacingOccurrences(of: "\\\\", with: "\\")
            }
            var extended = false
            if key.hasSuffix("*") { extended = true; key.removeLast() }
            if let star = key.lastIndex(of: "*"), let n = Int(key[key.index(after: star)...]) {
                let base = String(key[..<star])
                continued[base, default: []].append((n, val, extended))
            } else if extended {
                let d = decodeRFC2231(val)
                simple[key] = Charset.decode(d.bytes, charset: d.charset)
            } else if simple[key] == nil {
                simple[key] = val
            }
        }
        for (base, segs) in continued where simple[base] == nil {
            var charset: String? = nil
            var out = ""
            // A character can be split between segments, so adjacent encoded
            // ones are decoded together.
            var encoded: [UInt8] = []
            for (i, seg) in segs.sorted(by: { $0.0 < $1.0 }).enumerated() {
                if seg.2 {
                    let d = decodeRFC2231(seg.1, hasPrefix: i == 0)
                    if i == 0 { charset = d.charset }
                    encoded += d.bytes
                } else {
                    out += Charset.decode(encoded, charset: charset) + seg.1
                    encoded = []
                }
            }
            simple[base] = out + Charset.decode(encoded, charset: charset)
        }
        return (value, simple)
    }

    /// Decodes `charset'lang'percent-encoded` (the prefix only on the first
    /// segment).
    static func decodeRFC2231(_ s: String, hasPrefix: Bool = true) -> (bytes: [UInt8], charset: String?) {
        var cs: String?
        var encoded = Substring(s)
        if hasPrefix {
            let parts = s.split(separator: "'", maxSplits: 2, omittingEmptySubsequences: false)
            if parts.count == 3 {
                cs = parts[0].isEmpty ? nil : String(parts[0])
                encoded = parts[2]
            }
        }
        var bytes: [UInt8] = []
        var it = Array(encoded.utf8)[...]
        while let b = it.popFirst() {
            if b == 0x25, it.count >= 2, let v = UInt8(String(decoding: it.prefix(2), as: UTF8.self), radix: 16) {
                bytes.append(v)
                it = it.dropFirst(2)
            } else {
                bytes.append(b)
            }
        }
        return (bytes, cs)
    }

    static func splitOutsideQuotes(_ s: String, separator: Character) -> [String] {
        var out: [String] = []
        var cur = ""
        var inQuote = false
        var escape = false
        for ch in s {
            if escape { cur.append(ch); escape = false; continue }
            if ch == "\\" && inQuote { cur.append(ch); escape = true; continue }
            if ch == "\"" { inQuote.toggle() }
            if ch == separator && !inQuote {
                out.append(cur)
                cur = ""
            } else {
                cur.append(ch)
            }
        }
        out.append(cur)
        return out
    }

    // MARK: Encoded words (RFC 2047)

    private static let encodedWord = try! NSRegularExpression(
        pattern: #"=\?([^?\s]+)\?([BbQq])\?([^?\s]*)\?="#)

    public static func decodeEncodedWords(_ s: String) -> String {
        guard s.contains("=?") else { return s }
        let ns = s as NSString
        var out = ""
        var last = 0
        var prevWasEncoded = false
        // Many mailers split a character between adjacent encoded words, so
        // a run in one charset is joined before it is decoded.
        var run: [[UInt8]] = []
        var runCharset = ""
        func flush() {
            guard !run.isEmpty else { return }
            if let whole = Charset.decodeStrictly(run.joined(), charset: runCharset) {
                out += whole
            } else {
                for word in run { out += Charset.decode(word, charset: runCharset) }
            }
            run = []
        }
        for m in encodedWord.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            let gap = ns.substring(with: NSRange(location: last, length: m.range.location - last))
            // Whitespace between adjacent encoded words is dropped.
            if !(prevWasEncoded && gap.allSatisfy(\.isWhitespace)) { flush(); out += gap }
            var charset = ns.substring(with: m.range(at: 1)).lowercased()
            if let star = charset.firstIndex(of: "*") { charset = String(charset[..<star]) }
            if charset != runCharset { flush(); runCharset = charset }
            let enc = ns.substring(with: m.range(at: 2)).uppercased()
            let payload = ns.substring(with: m.range(at: 3))
            let bytes: [UInt8]
            if enc == "B" {
                bytes = decodeBase64(payload.utf8)
            } else {
                bytes = decodeQuotedPrintable(Array(payload.utf8)[...], underscoreIsSpace: true)
            }
            run.append(bytes)
            last = m.range.location + m.range.length
            prevWasEncoded = true
        }
        flush()
        out += ns.substring(from: last)
        return out
    }

    static func decodeQuotedPrintable(_ raw: ArraySlice<UInt8>, underscoreIsSpace: Bool = false) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(raw.count)
        var i = raw.startIndex
        let end = raw.endIndex
        func hex(_ b: UInt8) -> UInt8? {
            switch b {
            case 0x30...0x39: return b - 0x30
            case 0x41...0x46: return b - 0x41 + 10
            case 0x61...0x66: return b - 0x61 + 10
            default: return nil
            }
        }
        while i < end {
            let b = raw[i]
            if b == 0x3D { // '='
                if i + 1 < end && raw[i + 1] == 0x0A { i += 2; continue }
                if i + 2 < end && raw[i + 1] == 0x0D && raw[i + 2] == 0x0A { i += 3; continue }
                if i + 2 < end, let h = hex(raw[i + 1]), let l = hex(raw[i + 2]) {
                    out.append(h << 4 | l)
                    i += 3
                    continue
                }
                out.append(b)
            } else if b == 0x5F && underscoreIsSpace {
                out.append(0x20)
            } else {
                out.append(b)
            }
            i += 1
        }
        return out
    }

    // MARK: Addresses

    public static func parseAddressList(_ raw: String) -> [EmailAddress] {
        var result: [EmailAddress] = []
        for var piece in splitAddresses(raw) {
            piece = piece.trimmingCharacters(in: .whitespaces)
            // Group syntax: "Name: a@b, c@d;" — drop the group label.
            if let colon = piece.firstIndex(of: ":"),
               !piece[..<colon].contains("<"), !piece[..<colon].contains("@"), !piece[..<colon].contains("\"") {
                piece = String(piece[piece.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            }
            if piece.hasSuffix(";") { piece.removeLast() }
            piece = piece.trimmingCharacters(in: .whitespaces)
            guard !piece.isEmpty else { continue }

            var name = ""
            var addr = ""
            if let lt = piece.lastIndex(of: "<"), let gt = piece[lt...].firstIndex(of: ">") {
                addr = String(piece[piece.index(after: lt)..<gt])
                name = String(piece[..<lt]) + String(piece[piece.index(after: gt)...])
            } else if let lp = piece.firstIndex(of: "("), let rp = piece.lastIndex(of: ")"), lp < rp {
                addr = String(piece[..<lp])
                name = String(piece[piece.index(after: lp)..<rp])
            } else if piece.contains("@") {
                addr = piece
            } else {
                name = piece
            }
            name = name.trimmingCharacters(in: .whitespaces)
            if name.hasPrefix("\"") && name.hasSuffix("\"") && name.count >= 2 {
                name = String(name.dropFirst().dropLast()).replacingOccurrences(of: "\\\"", with: "\"")
            }
            name = cleanWhitespace(decodeEncodedWords(name))
            if name.hasPrefix("\"") && name.hasSuffix("\"") && name.count >= 2 {
                name = String(name.dropFirst().dropLast())
            }
            addr = addr.trimmingCharacters(in: .whitespaces)
            if name == addr { name = "" }
            result.append(EmailAddress(name: name, address: addr))
        }
        return result
    }

    static func splitAddresses(_ s: String) -> [String] {
        var out: [String] = []
        var cur = ""
        var inQuote = false, depthAngle = 0, depthParen = 0, escape = false
        for ch in s {
            if escape { cur.append(ch); escape = false; continue }
            switch ch {
            case "\\" where inQuote: escape = true
            case "\"": inQuote.toggle()
            case "<" where !inQuote: depthAngle += 1
            case ">" where !inQuote: depthAngle = max(0, depthAngle - 1)
            case "(" where !inQuote: depthParen += 1
            case ")" where !inQuote: depthParen = max(0, depthParen - 1)
            default: break
            }
            if ch == "," && !inQuote && depthAngle == 0 && depthParen == 0 {
                out.append(cur)
                cur = ""
            } else {
                cur.append(ch)
            }
        }
        out.append(cur)
        return out
    }

    // MARK: Misc

    static func normalizeMessageID(_ raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespaces)
        if let lt = t.firstIndex(of: "<"), let gt = t[lt...].firstIndex(of: ">") {
            return String(t[lt...gt])
        }
        return t.isEmpty ? "" : "<\(t)>"
    }

    static func cleanWhitespace(_ s: String) -> String {
        s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
}

enum Charset {
    static func encoding(for charset: String) -> String.Encoding? {
        let name = charset.trimmingCharacters(in: CharacterSet(charactersIn: "\"' ")).lowercased()
        switch name {
        case "utf-8", "utf8", "us-ascii", "ascii", "unicode-1-1-utf-8": return .utf8
        // Labelled Latin-1 mail is very often really Windows-1252.
        case "iso-8859-1", "latin1", "latin-1", "iso8859-1", "iso_8859-1", "windows-1252", "cp1252": return .windowsCP1252
        // These labels, too, are used for the larger sets Windows made of
        // them; the strict ones would reject a whole text over one "①".
        case "shift_jis", "shift-jis", "sjis", "x-sjis": return windowsJapanese
        case "gb2312", "gb_2312-80", "euc-cn", "gbk", "x-gbk", "cp936": return gb18030
        case "euc-kr", "ks_c_5601-1987", "ks_c_5601-1989", "ksc5601": return windowsKorean
        case "big5", "big-5", "cn-big5", "x-x-big5": return windowsBig5
        default: break
        }
        let cf = CFStringConvertIANACharSetNameToEncoding(name as CFString)
        guard cf != kCFStringEncodingInvalidId else { return nil }
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
    }

    private static func cf(_ e: CFStringEncoding) -> String.Encoding {
        String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(e))
    }
    private static let windowsJapanese = cf(CFStringEncoding(CFStringEncodings.dosJapanese.rawValue))
    private static let gb18030 = cf(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
    private static let windowsKorean = cf(CFStringEncoding(CFStringEncodings.dosKorean.rawValue))
    private static let windowsBig5 = cf(CFStringEncoding(CFStringEncodings.dosChineseTrad.rawValue))
    private static let eucJapanese = String.Encoding.japaneseEUC
    /// Charsets that mix one-byte and longer characters, without modes.
    private static let multibyte: Set<String.Encoding> = [windowsJapanese, gb18030, windowsKorean, windowsBig5, eucJapanese]

    /// Decodes bytes in the declared charset, falling back to UTF-8 and then
    /// Windows-1252 (which never fails). NULs are dropped: they mean nothing
    /// in mail, but would split words or cut text short further on.
    static func decode<C: Collection>(_ bytes: C, charset: String?) -> String where C.Element == UInt8 {
        if let s = decodeStrictly(bytes, charset: charset) { return s }
        let data = Data(bytes)
        if let e = charset.flatMap(encoding(for:)), multibyte.contains(e),
           String(data: data, encoding: .utf8) == nil, let s = decodeSkippingBad(data, e) {
            return withoutNULs(s)
        }
        return withoutNULs(decodeLeniently(data))
    }

    /// Decodes in the declared charset (or UTF-8 when it's missing or
    /// unknown); nil if the bytes aren't valid in it.
    static func decodeStrictly<S: Sequence>(_ bytes: S, charset: String?) -> String? where S.Element == UInt8 {
        String(data: Data(bytes), encoding: charset.flatMap(encoding(for:)) ?? .utf8).map(withoutNULs)
    }

    static func decodeHeaderBytes(_ bytes: ArraySlice<UInt8>) -> String {
        decode(bytes, charset: nil)
    }

    /// For bytes that aren't valid as labelled. Mostly-valid UTF-8 (one bad
    /// byte, or cut off inside a character) keeps its good characters;
    /// anything else is most likely Windows-1252.
    private static func decodeLeniently(_ data: Data) -> String {
        let lossy = String(decoding: data, as: UTF8.self)
        var bad = 0, good = 0
        for u in lossy.unicodeScalars where u.value > 0x7F {
            if u.value == 0xFFFD { bad += 1 } else { good += 1 }
        }
        if good >= bad { return lossy }
        return String(data: data, encoding: .windowsCP1252) ?? lossy
    }

    /// Decodes multibyte text with a few bad bytes, each of which becomes
    /// U+FFFD; nil if so much is bad that it must be something else.
    private static func decodeSkippingBad(_ data: Data, _ e: String.Encoding) -> String? {
        var out = ""
        var good = 0, bad = 0
        // A line feed is never part of a longer character, so only the lines
        // with something wrong need going through one character at a time.
        for line in data.split(separator: 0x0A, omittingEmptySubsequences: false) {
            if !out.isEmpty || line.startIndex > data.startIndex { out += "\n" }
            if let s = String(data: line, encoding: e) {
                out += s
                good += s.utf8.count - s.unicodeScalars.count // counts only non-ASCII
                continue
            }
            var i = line.startIndex
            while i < line.endIndex {
                if line[i] < 0x80 {
                    out.unicodeScalars.append(Unicode.Scalar(line[i]))
                    i += 1
                    continue
                }
                let found = (1...4).lazy.compactMap { n -> (String, Int)? in
                    guard i + n <= line.endIndex else { return nil }
                    return String(data: line[i..<(i + n)], encoding: e).map { ($0, n) }
                }.first
                if let (s, n) = found {
                    out += s
                    good += 1
                    i += n
                } else {
                    out += "\u{FFFD}"
                    bad += 1
                    i += 1
                }
            }
            if bad > 1000, bad > good { return nil }
        }
        return good >= bad ? out : nil
    }

    private static func withoutNULs(_ s: String) -> String {
        s.utf8.contains(0) ? String(String.UnicodeScalarView(s.unicodeScalars.filter { $0.value != 0 })) : s
    }
}
