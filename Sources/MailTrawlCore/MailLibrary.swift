import Foundation

/// Read-only view of Mail.app's on-disk store (~/Library/Mail/V*).
///
/// Mail's own SQLite database ("Envelope Index") is treated as the authority
/// for which messages exist and which mailbox each is in. Message files
/// (`<rowid>.emlx` / `<rowid>.partial.emlx`) supply the content. Nothing in
/// Mail's directory is ever written.
public final class MailLibrary {
    public let root: URL
    public let versionDir: URL
    public let envelopeIndexPath: String
    /// The per-store directory name inside each `.mbox` (e.g. a UUID).
    let storeIdentifier: String?

    public enum LocateError: Error, CustomStringConvertible {
        case noAccess(URL)
        case notFound(URL)
        public var description: String {
            switch self {
            case .noAccess(let u):
                return "Cannot read \(u.path). Grant Full Disk Access in System Settings → Privacy & Security."
            case .notFound(let u):
                return "No Mail data found in \(u.path)."
            }
        }
    }

    public init(root: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Mail")) throws {
        self.root = root
        let fm = FileManager.default
        let entries: [String]
        do {
            entries = try fm.contentsOfDirectory(atPath: root.path)
        } catch {
            let ns = error as NSError
            if ns.domain == NSCocoaErrorDomain && ns.code == NSFileReadNoPermissionError {
                throw LocateError.noAccess(root)
            }
            throw LocateError.notFound(root)
        }

        var versionName: String?
        var storeID: String?
        let infoURL = root.appendingPathComponent("PersistenceInfo.plist")
        if let data = try? Data(contentsOf: infoURL),
           let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            versionName = plist["LastUsedVersionDirectoryName"] as? String
            if let v = versionName, let ids = plist["VersionDirectoryIdentifiers"] as? [String: String] {
                storeID = ids[v]
            }
        }
        if versionName == nil || !entries.contains(versionName!) {
            // Fall back to the highest-numbered V<n> directory.
            versionName = entries
                .filter { $0.hasPrefix("V") && Int($0.dropFirst()) != nil }
                .max { Int($0.dropFirst())! < Int($1.dropFirst())! }
        }
        guard let versionName else { throw LocateError.notFound(root) }
        versionDir = root.appendingPathComponent(versionName)
        envelopeIndexPath = versionDir.appendingPathComponent("MailData/Envelope Index").path
        storeIdentifier = storeID
        // Missing (Mail not set up yet, or rebuilding it) is not the same as
        // forbidden: Full Disk Access wouldn't help.
        guard fm.fileExists(atPath: envelopeIndexPath) else {
            throw LocateError.notFound(versionDir.appendingPathComponent("MailData"))
        }
        guard fm.isReadableFile(atPath: envelopeIndexPath) else {
            throw LocateError.noAccess(URL(fileURLWithPath: envelopeIndexPath))
        }
    }

    // MARK: Accounts

    public struct Account: Hashable, Sendable {
        public let id: String
        public let name: String
    }

    /// Account directories in the version dir, with display names from the
    /// system accounts database where available.
    public func accounts() -> [Account] {
        let fm = FileManager.default
        let ids = ((try? fm.contentsOfDirectory(atPath: versionDir.path)) ?? [])
            .filter { UUID(uuidString: $0) != nil }
        var names = Self.accountNames(for: ids)
        // Local mailboxes have no system account; Mail calls them this.
        if ids.contains(where: { names[$0] == nil }) {
            for id in localAccountIDs() where names[id] == nil { names[id] = "On My Mac" }
        }
        return ids.map { Account(id: $0, name: names[$0] ?? $0) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Accounts whose mailboxes exist only on this Mac (`local://…` URLs).
    private func localAccountIDs() -> Set<String> {
        var out = Set<String>()
        try? openEnvelopeIndex().prepare("SELECT url FROM mailboxes WHERE url LIKE 'local://%'").forEach { row in
            if let id = Self.parseMailboxURL(row.string(0))?.account { out.insert(id) }
        }
        return out
    }

    /// Looks up account descriptions in ~/Library/Accounts/Accounts4.sqlite.
    /// Unnamed child accounts (e.g. iCloud's IMAP account) use their parent's
    /// name. Best effort: returns what it can.
    static func accountNames(for ids: [String]) -> [String: String] {
        let path = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Accounts/Accounts4.sqlite").path
        guard !ids.isEmpty, let db = try? Database(path: path, readOnly: true) else { return [:] }
        var result: [String: String] = [:]
        let sql = """
            SELECT a.ZIDENTIFIER, a.ZACCOUNTDESCRIPTION, a.ZUSERNAME, p.ZACCOUNTDESCRIPTION
            FROM ZACCOUNT a LEFT JOIN ZACCOUNT p ON p.Z_PK = a.ZPARENTACCOUNT
            """
        try? db.prepare(sql).forEach { row in
            let id = row.string(0)
            guard ids.contains(id) else { return }
            let candidates = [row.text(1), row.text(3), row.text(2)]
            if let name = candidates.compactMap({ $0 }).first(where: { !$0.isEmpty }) {
                result[id] = name
            }
        }
        return result
    }

    // MARK: Mailboxes

    public struct Mailbox: Sendable {
        public let id: Int64
        public let url: String
        public let accountID: String
        /// Slash-separated folder path, e.g. "Years/2026".
        public let folder: String
        /// Directory holding `Data/.../Messages`, if found on disk.
        public let dataDir: URL?
    }

    func mailboxes(db: Database) throws -> [Int64: Mailbox] {
        var result: [Int64: Mailbox] = [:]
        try db.prepare("SELECT ROWID, url FROM mailboxes").forEach { row in
            let id = row.int(0)
            if let mb = mailbox(id: id, url: row.string(1)) { result[id] = mb }
        }
        return result
    }

    /// Builds a mailbox description (including where its files live) from
    /// Mail's mailbox URL.
    public func mailbox(id: Int64, url: String) -> Mailbox? {
        guard let parsed = Self.parseMailboxURL(url) else { return nil }
        let mboxDir = parsed.components.reduce(versionDir.appendingPathComponent(parsed.account)) {
            $0.appendingPathComponent($1 + ".mbox")
        }
        return Mailbox(id: id, url: url, accountID: parsed.account,
                       folder: parsed.components.joined(separator: "/"), dataDir: findDataDir(mboxDir))
    }

    /// `imap://UUID/Years/2026` → ("UUID", ["Years", "2026"]).
    static func parseMailboxURL(_ url: String) -> (account: String, components: [String])? {
        guard let schemeEnd = url.range(of: "://") else { return nil }
        let rest = url[schemeEnd.upperBound...]
        let parts = rest.split(separator: "/", omittingEmptySubsequences: true).map {
            String($0).removingPercentEncoding ?? String($0)
        }
        guard let account = parts.first else { return nil }
        return (account, Array(parts.dropFirst()))
    }

    private func findDataDir(_ mboxDir: URL) -> URL? {
        let fm = FileManager.default
        if let sid = storeIdentifier {
            let candidate = mboxDir.appendingPathComponent(sid)
            if fm.fileExists(atPath: candidate.appendingPathComponent("Data").path) { return candidate }
        }
        if let kids = try? fm.contentsOfDirectory(atPath: mboxDir.path) {
            for k in kids where UUID(uuidString: k) != nil {
                let candidate = mboxDir.appendingPathComponent(k)
                if fm.fileExists(atPath: candidate.appendingPathComponent("Data").path) { return candidate }
            }
        }
        return nil
    }

    /// Mail shards message files by the rowid's thousands, digits reversed:
    /// rowid 149361 → Data/9/4/1/Messages/149361.emlx.
    public static func relativeMessageDir(rowid: Int64) -> String {
        let shard = rowid / 1000
        var path = "Data"
        if shard > 0 {
            for ch in String(shard).reversed() { path += "/\(ch)" }
        }
        return path + "/Messages"
    }

    /// Finds the message file for a rowid in a mailbox, preferring a full
    /// `.emlx` over a `.partial.emlx`.
    public func messageFile(rowid: Int64, mailbox: Mailbox) -> URL? {
        guard let dataDir = mailbox.dataDir else { return nil }
        let dir = dataDir.appendingPathComponent(Self.relativeMessageDir(rowid: rowid))
        let fm = FileManager.default
        for name in ["\(rowid).emlx", "\(rowid).partial.emlx"] {
            let u = dir.appendingPathComponent(name)
            if fm.fileExists(atPath: u.path) { return u }
        }
        return nil
    }

    /// Like `messageFile`, but with one `stat` per candidate and the file's
    /// size and modification time.
    public func statMessageFile(rowid: Int64, mailbox: Mailbox) -> (url: URL, size: Int64, mtime: Double)? {
        guard let dataDir = mailbox.dataDir else { return nil }
        let dir = dataDir.path + "/" + Self.relativeMessageDir(rowid: rowid) + "/"
        for name in ["\(rowid).emlx", "\(rowid).partial.emlx"] {
            var st = stat()
            let path = dir + name
            if stat(path, &st) == 0 {
                let mtime = Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1e9
                return (URL(fileURLWithPath: path), Int64(st.st_size), mtime)
            }
        }
        return nil
    }

    // MARK: Snapshot

    public struct MessageRecord: Sendable {
        public let rowid: Int64
        public let mailbox: Int64
        public let date: Int64
        public let read: Bool
        public let flagged: Bool
    }

    public struct Snapshot {
        public let mailboxes: [Int64: Mailbox]
        public let messages: [Int64: MessageRecord]
    }

    public func openEnvelopeIndex() throws -> Database {
        try Database(path: envelopeIndexPath, readOnly: true)
    }

    /// Reads the current set of messages. Kept to one short read transaction
    /// so Mail's checkpointing is not held up.
    public func snapshot(db: Database) throws -> Snapshot {
        try db.withLock {
            try db.exec("BEGIN")
            defer { try? db.exec("COMMIT") }
            let mboxes = try mailboxes(db: db)
            var msgs: [Int64: MessageRecord] = [:]
            msgs.reserveCapacity(300_000)
            let sql = """
                SELECT ROWID, mailbox, COALESCE(date_received, date_sent, 0), read, flagged
                FROM messages WHERE deleted = 0
                """
            try db.prepare(sql).forEach { row in
                let r = MessageRecord(rowid: row.int(0), mailbox: row.int(1), date: row.int(2),
                                      read: row.int(3) != 0, flagged: row.int(4) != 0)
                msgs[r.rowid] = r
            }
            return Snapshot(mailboxes: mboxes, messages: msgs)
        }
    }

    /// Header fields Mail keeps in its database, used when a message's file
    /// has not been downloaded.
    public struct EnvelopeHeaders {
        public var subject = ""
        public var senderAddress = ""
        public var senderName = ""
        public var messageID = ""
    }

    public func envelopeHeaders(db: Database, rowid: Int64) throws -> EnvelopeHeaders {
        var h = EnvelopeHeaders()
        let sql = """
            SELECT COALESCE(m.subject_prefix, '') || COALESCE(s.subject, ''),
                   COALESCE(a.address, ''), COALESCE(a.comment, ''), COALESCE(g.message_id_header, '')
            FROM messages m
            LEFT JOIN subjects s ON s.ROWID = m.subject
            LEFT JOIN addresses a ON a.ROWID = m.sender
            LEFT JOIN message_global_data g ON g.ROWID = m.global_message_id
            WHERE m.ROWID = ?
            """
        try db.prepare(sql).forEach([.int(rowid)]) { row in
            h.subject = row.string(0)
            h.senderAddress = row.string(1)
            h.senderName = row.string(2)
            h.messageID = row.string(3)
        }
        return h
    }
}
