import Foundation

/// One message, ready to be written to the index.
public struct IndexDocument: Sendable {
    public var rowid: Int64
    public var mailbox: Int64
    public var date: Int64
    public var read: Bool
    public var flagged: Bool
    public var message: ParsedMessage
    public var fileSize: Int64      // -1 when there is no file
    public var fileMtime: Double
}

public struct SearchHit: Identifiable, Hashable, Sendable {
    public let id: Int64            // Mail's message rowid
    public let date: Date
    public let fromName: String
    public let fromAddress: String
    public let to: String
    public let subject: String
    public let preview: String
    public let accountName: String
    public let folder: String
    public let messageID: String
    public let hasAttachments: Bool
    public let read: Bool
    public let flagged: Bool

    public var fromDisplay: String { fromName.isEmpty ? fromAddress : fromName }

    /// A `message:` URL that opens this message in Mail.app.
    public var mailURL: URL? {
        var id = messageID.trimmingCharacters(in: .whitespaces)
        if id.hasPrefix("<") { id.removeFirst() }
        if id.hasSuffix(">") { id.removeLast() }
        guard !id.isEmpty else { return nil }
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~@")
        guard let enc = id.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: "message:%3C\(enc)%3E")
    }
}

public struct SearchResults: Sendable {
    public let hits: [SearchHit]
    public let totalCount: Int
    public let highlightTerms: [String]
}

public struct IndexedAccount: Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let messageCount: Int
    public let included: Bool
}

/// MailTrawl's own index: message metadata plus a contentless FTS5 table.
public final class IndexStore: @unchecked Sendable {
    /// Raised when the tables change, or when the parser improves enough that
    /// mail already indexed should be read again: an index with another
    /// version is emptied when opened, and the next pass refills it.
    /// Settings are kept.
    public static let schemaVersion = "4"

    public let path: String
    let writer: Database
    let reader: Database
    /// For counts and lists, which can take a while, so that searches don't
    /// wait for them.
    let counter: Database

    public static var defaultPath: String {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("MailTrawl").appendingPathComponent("index.sqlite").path
    }

    /// Folder path components that mark junk and trash, hidden from results
    /// unless the query names a folder.
    static let hiddenFolderNames: Set<String> = [
        "trash", "junk", "spam", "deleted messages", "deleted items", "bin", "junk e-mail", "junk email",
    ]

    public init(path: String = IndexStore.defaultPath) throws {
        self.path = path
        try Self.makePrivate(path)
        writer = try Database(path: path)
        try writer.exec("PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL;")
        try Self.createSchema(writer)
        reader = try Database(path: path)
        try reader.exec("PRAGMA query_only=1;")
        counter = try Database(path: path)
        try counter.exec("PRAGMA query_only=1;")
    }

    public enum OpenError: Error, CustomStringConvertible {
        case missing(String)
        case otherVersion(String)
        public var description: String {
            switch self {
            case .missing(let path): return "there is no index at \(path)"
            case .otherVersion(let path): return "the index at \(path) was made by another version of MailTrawl"
            }
        }
    }

    /// Opens an existing index only to read it: never creates, empties or
    /// upgrades one, as `init(path:)` does.
    public init(readingFrom path: String) throws {
        guard FileManager.default.fileExists(atPath: path) else { throw OpenError.missing(path) }
        self.path = path
        reader = try Database(path: path, readOnly: true)
        counter = try Database(path: path, readOnly: true)
        writer = reader // which SQLite keeps from writing
        var version: String?
        do {
            try reader.prepare("SELECT value FROM meta WHERE key='schema'").forEach { version = $0.text(0) }
        } catch let e as SQLiteError where e.message.contains("no such table") {
        }
        guard version == Self.schemaVersion else { throw OpenError.otherVersion(path) }
    }

    /// The index holds the text of mail that macOS itself guards, so only
    /// the user may read it. SQLite gives its -wal and -shm files the same
    /// permissions as the database.
    private static func makePrivate(_ path: String) throws {
        let fm = FileManager.default
        let dir = URL(fileURLWithPath: path).deletingLastPathComponent().path
        if !fm.fileExists(atPath: dir) {
            try fm.createDirectory(atPath: dir, withIntermediateDirectories: true,
                                   attributes: [.posixPermissions: 0o700])
        } else if path == defaultPath {
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir)
        }
        if !fm.fileExists(atPath: path) {
            fm.createFile(atPath: path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        for file in [path, path + "-wal", path + "-shm"] where fm.fileExists(atPath: file) {
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file)
        }
    }

    static func createSchema(_ db: Database) throws {
        try db.exec("CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY, value TEXT)")
        var version: String?
        try db.prepare("SELECT value FROM meta WHERE key='schema'").forEach { version = $0.text(0) }
        if version != nil && version != schemaVersion {
            try db.exec("""
                DROP TABLE IF EXISTS msgs; DROP TABLE IF EXISTS mailboxes; DROP TABLE IF EXISTS fts;
                VACUUM;
                """)
        }
        try db.exec("""
            CREATE TABLE IF NOT EXISTS mailboxes(
                id INTEGER PRIMARY KEY,
                url TEXT NOT NULL,
                account_id TEXT NOT NULL,
                account_name TEXT NOT NULL,
                folder TEXT NOT NULL,
                hidden INTEGER NOT NULL DEFAULT 0);
            CREATE TABLE IF NOT EXISTS msgs(
                id INTEGER PRIMARY KEY,
                mailbox INTEGER NOT NULL,
                date INTEGER NOT NULL,
                read INTEGER NOT NULL,
                flagged INTEGER NOT NULL,
                subject TEXT NOT NULL,
                from_name TEXT NOT NULL,
                from_addr TEXT NOT NULL,
                to_text TEXT NOT NULL,
                preview TEXT NOT NULL,
                message_id TEXT NOT NULL,
                has_attachments INTEGER NOT NULL,
                file_size INTEGER NOT NULL,
                file_mtime REAL NOT NULL);
            CREATE INDEX IF NOT EXISTS msgs_date ON msgs(date);
            CREATE INDEX IF NOT EXISTS msgs_mailbox ON msgs(mailbox);
            CREATE VIRTUAL TABLE IF NOT EXISTS fts USING fts5(
                subj, frm, rcpt, cc, body, att,
                content='', contentless_delete=1,
                tokenize="unicode61 remove_diacritics 2");
            INSERT OR REPLACE INTO meta(key, value) VALUES('schema', '\(schemaVersion)');
            """)
    }

    // MARK: Settings

    public func setting(_ key: String) -> String? {
        var v: String?
        try? reader.prepare("SELECT value FROM meta WHERE key = ?").forEach([.text(key)]) { v = $0.text(0) }
        return v
    }

    public func setSetting(_ key: String, _ value: String?) throws {
        if let value {
            try writer.prepare("INSERT OR REPLACE INTO meta(key, value) VALUES(?, ?)").run(.text(key), .text(value))
        } else {
            try writer.prepare("DELETE FROM meta WHERE key = ?").run(.text(key))
        }
    }

    /// Accounts the user chose not to index. Stored as an exclusion list so
    /// that accounts added to Mail later are indexed by default.
    public var excludedAccounts: Set<String> {
        guard let s = setting("excluded_accounts"), !s.isEmpty else { return [] }
        return Set(s.split(separator: "\n").map(String.init))
    }

    public func setExcludedAccounts(_ ids: Set<String>) throws {
        try setSetting("excluded_accounts", ids.sorted().joined(separator: "\n"))
    }

    // MARK: Mailboxes

    func syncMailboxes(_ boxes: [MailLibrary.Mailbox], accountNames: [String: String]) throws {
        struct Entry: Hashable {
            let id: Int64, url: String, account: String, name: String, folder: String, hidden: Bool
        }
        let wanted = Set(boxes.map { b in
            Entry(id: b.id, url: b.url, account: b.accountID, name: accountNames[b.accountID] ?? b.accountID,
                  folder: b.folder, hidden: b.folder.split(separator: "/").contains {
                      Self.hiddenFolderNames.contains($0.lowercased())
                  })
        })
        // This runs on every pass, and mailboxes rarely change.
        var current = Set<Entry>()
        try writer.prepare("SELECT id, url, account_id, account_name, folder, hidden FROM mailboxes").forEach { r in
            current.insert(Entry(id: r.int(0), url: r.string(1), account: r.string(2), name: r.string(3),
                                 folder: r.string(4), hidden: r.int(5) != 0))
        }
        guard wanted != current else { return }
        try writer.transaction {
            try writer.exec("DELETE FROM mailboxes")
            let ins = try writer.prepare(
                "INSERT INTO mailboxes(id, url, account_id, account_name, folder, hidden) VALUES(?,?,?,?,?,?)")
            for e in wanted {
                try ins.run(.int(e.id), .text(e.url), .text(e.account), .text(e.name), .text(e.folder),
                            .int(e.hidden ? 1 : 0))
            }
        }
    }

    // MARK: Message state

    struct IndexedState {
        let mailbox: Int64
        let date: Int64
        let read: Bool
        let flagged: Bool
        let fileSize: Int64
        let fileMtime: Double
    }

    func indexedStates() throws -> [Int64: IndexedState] {
        var out: [Int64: IndexedState] = [:]
        out.reserveCapacity(300_000)
        try writer.prepare("SELECT id, mailbox, date, read, flagged, file_size, file_mtime FROM msgs").forEach { r in
            out[r.int(0)] = IndexedState(mailbox: r.int(1), date: r.int(2), read: r.int(3) != 0,
                                         flagged: r.int(4) != 0, fileSize: r.int(5), fileMtime: r.double(6))
        }
        return out
    }

    func write(_ docs: [IndexDocument]) throws {
        let previews = docs.map { Self.preview($0.message.body) }
        try writer.transaction {
            let delFts = try writer.prepare("DELETE FROM fts WHERE rowid = ?")
            let insMsg = try writer.prepare("""
                INSERT OR REPLACE INTO msgs(id, mailbox, date, read, flagged, subject, from_name, from_addr,
                    to_text, preview, message_id, has_attachments, file_size, file_mtime)
                VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?)
                """)
            let insFts = try writer.prepare("INSERT INTO fts(rowid, subj, frm, rcpt, cc, body, att) VALUES(?,?,?,?,?,?,?)")
            for (d, preview) in zip(docs, previews) {
                let m = d.message
                let from = m.from.first ?? EmailAddress(name: "", address: "")
                try delFts.run(.int(d.rowid))
                try insMsg.run(
                    .int(d.rowid), .int(d.mailbox), .int(d.date), .int(d.read ? 1 : 0), .int(d.flagged ? 1 : 0),
                    .text(m.subject), .text(from.name), .text(from.address),
                    .text(String(m.to.map(\.display).joined(separator: ", ").prefix(300))),
                    .text(preview), .text(m.messageID), .int(m.hasAttachments ? 1 : 0),
                    .int(d.fileSize), .double(d.fileMtime))
                func addrs(_ a: [EmailAddress]) -> String {
                    a.map { "\($0.name) \($0.address)" }.joined(separator: " ; ")
                }
                try insFts.run(.int(d.rowid), .text(m.subject), .text(addrs(m.from)), .text(addrs(m.to)),
                               .text(addrs(m.cc)), .text(m.body), .text(m.attachmentNames.joined(separator: " ; ")))
            }
        }
    }

    func delete(_ rowids: [Int64]) throws {
        guard !rowids.isEmpty else { return }
        try writer.transaction {
            let a = try writer.prepare("DELETE FROM msgs WHERE id = ?")
            let b = try writer.prepare("DELETE FROM fts WHERE rowid = ?")
            for r in rowids {
                try a.run(.int(r))
                try b.run(.int(r))
            }
        }
    }

    func updateFlags(_ updates: [(rowid: Int64, date: Int64, read: Bool, flagged: Bool)]) throws {
        guard !updates.isEmpty else { return }
        try writer.transaction {
            let s = try writer.prepare("UPDATE msgs SET date = ?, read = ?, flagged = ? WHERE id = ?")
            for u in updates {
                try s.run(.int(u.date), .int(u.read ? 1 : 0), .int(u.flagged ? 1 : 0), .int(u.rowid))
            }
        }
    }

    static func preview(_ body: String) -> String {
        var out = ""
        var length = 0 // String.count would rescan the text each time
        var lastSpace = true
        for ch in body.prefix(600) {
            if ch.isWhitespace {
                if !lastSpace { out.append(" "); length += 1 }
                lastSpace = true
            } else {
                out.append(ch)
                length += 1
                lastSpace = false
            }
            if length >= 240 { break }
        }
        return out
    }

    public func optimize() throws {
        try writer.exec("INSERT INTO fts(fts) VALUES('optimize'); PRAGMA wal_checkpoint(TRUNCATE);")
    }

    // MARK: Queries

    public var messageCount: Int {
        var n = 0
        try? counter.prepare("SELECT count(*) FROM msgs").forEach { n = Int($0.int(0)) }
        return n
    }

    /// Accounts known from the last scan, with whether each is included.
    public func accounts() -> [IndexedAccount] {
        let excluded = excludedAccounts
        var result: [IndexedAccount] = []
        let sql = """
            SELECT mb.account_id, mb.account_name, count(m.id)
            FROM mailboxes mb LEFT JOIN msgs m ON m.mailbox = mb.id
            GROUP BY mb.account_id ORDER BY mb.account_name COLLATE NOCASE
            """
        try? counter.prepare(sql).forEach { r in
            let id = r.string(0)
            result.append(IndexedAccount(id: id, name: r.string(1), messageCount: Int(r.int(2)),
                                         included: !excluded.contains(id)))
        }
        return result
    }

    /// Whether a query asks for a folder, which can then be a hidden one.
    /// Leaving a folder out (-folder:x) doesn't ask for the others.
    static func mentionsFolder(_ node: QueryNode) -> Bool {
        switch node {
        case .folder: return true
        case .and(let k), .or(let k): return k.contains(where: mentionsFolder)
        default: return false
        }
    }

    static let dedupeKey = "CASE WHEN m.message_id = '' THEN 'id:' || m.id ELSE m.message_id END"

    /// Whether a query has a top-level date limit (after:, newer_than:, …),
    /// the part `yearCounts` sets aside unless asked to keep it.
    public static func hasDateLimit(_ query: String) -> Bool {
        switch try? QueryParser.parse(query) {
        case .date: return true
        case .and(let kids): return kids.contains { if case .date = $0 { return true }; return false }
        default: return false
        }
    }

    /// Matching messages per calendar year (local time). By default the
    /// query's own top-level date limits are set aside, so the year line can
    /// show the whole archive's spread; `keepingDates` counts exactly what
    /// the search matches. An empty query counts everything.
    public func yearCounts(_ query: String, includeHidden: Bool = false, keepingDates: Bool = false,
                           cancel: CancelToken? = nil) throws -> [Int: Int] {
        var node = try QueryParser.parse(query)
        if !keepingDates {
            if case .date = node { node = nil }
            if case .and(let kids) = node {
                node = QueryParser.simplify(.and(kids.filter { if case .date = $0 { return false }; return true }))
            }
        }
        var whereSQL = "1"
        var params: [SQLValue] = []
        if let node {
            let c = QueryCompiler.compile(node)
            whereSQL = c.whereClause
            params = c.params
        }
        if !includeHidden && !(node.map(Self.mentionsFolder) ?? false) {
            whereSQL = "mb.hidden = 0 AND " + whereSQL
        }
        let sql = """
            SELECT CAST(strftime('%Y', m.date, 'unixepoch', 'localtime') AS INTEGER) AS y,
                   count(DISTINCT \(Self.dedupeKey))
            FROM msgs m JOIN mailboxes mb ON mb.id = m.mailbox
            WHERE m.date > 0 AND \(whereSQL) GROUP BY y
            """
        var out: [Int: Int] = [:]
        try counter.withLock(cancel: cancel) {
            try counter.prepare(sql).forEach(params) { out[Int($0.int(0))] = Int($0.int(1)) }
        }
        return out
    }

    /// Distinct folder paths, to choose from. Folders found only in the
    /// accounts left out hold nothing to search.
    public func folders(excluding accounts: Set<String> = []) -> [String] {
        var out: [String] = []
        let sql = "SELECT DISTINCT folder, account_id FROM mailboxes WHERE folder != '' ORDER BY folder COLLATE NOCASE, folder"
        try? counter.prepare(sql).forEach { r in
            if !accounts.contains(r.string(1)), out.last != r.string(0) { out.append(r.string(0)) }
        }
        return out
    }

    /// Mail mailbox ids that hold indexed messages, excluding junk and
    /// trash: the mailboxes whose senders and recipients make good
    /// suggestions.
    public func suggestionMailboxIDs() -> Set<Int64> {
        var out = Set<Int64>()
        try? counter.prepare("SELECT id FROM mailboxes WHERE hidden = 0 AND id IN (SELECT DISTINCT mailbox FROM msgs)")
            .forEach { out.insert($0.int(0)) }
        return out
    }

    /// Account display names of indexed accounts.
    public func accountNames() -> [String] {
        accounts().filter(\.included).map(\.name)
    }

    /// Where Mail keeps a message: its mailbox's id and URL.
    public func location(of rowid: Int64) -> (mailboxID: Int64, url: String)? {
        var out: (Int64, String)?
        try? reader.prepare("SELECT mb.id, mb.url FROM msgs m JOIN mailboxes mb ON mb.id = m.mailbox WHERE m.id = ?")
            .forEach([.int(rowid)]) { out = ($0.int(0), $0.string(1)) }
        return out
    }

    public func search(_ query: String, limit: Int = 500, includeHidden: Bool = false,
                       cancel: CancelToken? = nil) throws -> SearchResults {
        guard let node = try QueryParser.parse(query) else {
            return SearchResults(hits: [], totalCount: 0, highlightTerms: [])
        }
        let compiled = QueryCompiler.compile(node)
        var whereSQL = compiled.whereClause
        if !includeHidden && !Self.mentionsFolder(node) {
            whereSQL = "mb.hidden = 0 AND " + whereSQL
        }
        let from = "FROM msgs m JOIN mailboxes mb ON mb.id = m.mailbox WHERE \(whereSQL)"
        // Copies of one message in several folders (same Message-ID) are
        // shown once, listing every folder.
        let key = Self.dedupeKey
        var hits: [SearchHit] = []
        var total = 0
        try reader.withLock {
            try reader.exec("BEGIN")
            defer { try? reader.exec("COMMIT") }
            // One row per message, from its newest copy (of equals, one with
            // a file). SQLite takes bare columns from the row holding the
            // max() only if that is the statement's sole min() or max(), so
            // the flags are combined with sum().
            let sql = """
                SELECT m.id, max(m.date * 2 + (m.file_size >= 0)), m.from_name, m.from_addr, m.to_text, m.subject, m.preview,
                       group_concat(mb.account_name, char(30)), group_concat(mb.folder, char(30)),
                       m.message_id, sum(m.has_attachments), sum(m.read = 0), sum(m.flagged)
                \(from) GROUP BY \(key) ORDER BY 2 DESC LIMIT ?
                """
            func unique(_ s: String) -> [String] {
                var seen = Set<String>()
                return s.split(separator: "\u{1E}").map(String.init).filter { seen.insert($0).inserted }
            }
            try reader.withLock(cancel: cancel) {
                try reader.prepare(sql).forEach(compiled.params + [.int(Int64(limit))]) { r in
                    hits.append(SearchHit(
                        id: r.int(0), date: Date(timeIntervalSince1970: TimeInterval(r.int(1) >> 1)),
                        fromName: r.string(2), fromAddress: r.string(3), to: r.string(4),
                        subject: r.string(5), preview: r.string(6),
                        accountName: unique(r.string(7)).joined(separator: ", "),
                        folder: unique(r.string(8)).sorted().joined(separator: ", "),
                        messageID: r.string(9), hasAttachments: r.int(10) != 0,
                        read: r.int(11) == 0, flagged: r.int(12) != 0))
                }
                if hits.count < limit {
                    total = hits.count
                } else {
                    try reader.prepare("SELECT count(DISTINCT \(key)) \(from)").forEach(compiled.params) {
                        total = Int($0.int(0))
                    }
                }
            }
        }
        return SearchResults(hits: hits, totalCount: total, highlightTerms: QueryCompiler.highlightTerms(node))
    }
}
