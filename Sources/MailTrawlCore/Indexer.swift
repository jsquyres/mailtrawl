import Foundation

public struct IndexProgress: Sendable {
    public enum Phase: Sendable { case scanning, indexing, done }
    public var phase: Phase
    public var done: Int
    public var total: Int
}

public struct ReconcileSummary: Sendable, CustomStringConvertible {
    public var added = 0
    public var reindexed = 0
    public var removed = 0
    public var flagUpdates = 0
    public var missingFiles = 0
    public var failures = 0
    public var seconds: Double = 0

    public var changed: Bool { added + reindexed + removed + flagUpdates > 0 }

    public var description: String {
        String(format: "added %d, re-indexed %d, removed %d, flag updates %d, no local file %d, parse failures %d (%.1fs)",
               added, reindexed, removed, flagUpdates, missingFiles, failures, seconds)
    }
}

/// Brings the index in line with Mail's store. Mail's Envelope Index is the
/// list of messages that exist; each message's file supplies its content.
public final class Indexer: @unchecked Sendable {
    public let library: MailLibrary
    public let store: IndexStore
    /// Mail's database, and which file it is. Used by one pass at a time.
    private var envelope: (db: Database, file: FileID)?
    private var envelopesOpened = 0
    public var batchSize = 500
    /// Overrides the store's list, for a choice not saved yet.
    var excludedAccounts: (() -> Set<String>)?
    private let cancelLock = NSLock()
    private var _cancelled = false

    public init(library: MailLibrary, store: IndexStore) {
        self.library = library
        self.store = store
    }

    public func cancel() {
        cancelLock.lock(); _cancelled = true; cancelLock.unlock()
    }

    var cancelled: Bool {
        cancelLock.lock(); defer { cancelLock.unlock() }
        return _cancelled
    }

    struct FileID: Equatable {
        let device: dev_t, inode: ino_t
        init?(path: String) {
            var st = stat()
            guard stat(path, &st) == 0 else { return nil }
            device = st.st_dev
            inode = st.st_ino
        }
    }

    /// Mail's database, reopened if Mail has replaced the file (it does when
    /// it rebuilds it): an old connection would go on reading the deleted one.
    func envelopeDB() throws -> Database {
        let file = FileID(path: library.envelopeIndexPath)
        if let e = envelope, e.file == file { return e.db }
        envelope = nil
        let db = try library.openEnvelopeIndex()
        envelopesOpened += 1
        if let file { envelope = (db, file) }
        return db
    }

    /// Makes the next use open Mail's database afresh.
    func closeEnvelope() { envelope = nil }

    /// Identifies the state of Mail's database: which opening of it, and
    /// SQLite's number for the last commit by anyone (comparable only within
    /// one connection).
    struct EnvelopeVersion: Equatable {
        let opening: Int
        let commit: Int64
    }

    /// Changes whenever anyone commits to Mail's database or it is replaced;
    /// nil if it can't be read.
    func envelopeVersion() -> EnvelopeVersion? {
        var commit: Int64?
        try? envelopeDB().prepare("PRAGMA data_version").forEach { commit = $0.int(0) }
        return commit.map { EnvelopeVersion(opening: envelopesOpened, commit: $0) }
    }

    struct Job {
        let record: MailLibrary.MessageRecord
        let mailbox: MailLibrary.Mailbox
        let isNew: Bool
        let file: URL?
        let size: Int64
        let mtime: Double
    }

    /// - Parameters:
    ///   - full: stat every message file to catch content changes (used at
    ///     launch and periodically). Otherwise only `changedRowids` and
    ///     messages that previously had no file are checked.
    public func reconcile(full: Bool, changedRowids: Set<Int64> = [],
                          progress: ((IndexProgress) -> Void)? = nil) throws -> ReconcileSummary {
        let started = Date()
        var summary = ReconcileSummary()
        progress?(IndexProgress(phase: .scanning, done: 0, total: 0))

        let env = try envelopeDB()
        let snap = try library.snapshot(db: env)
        let accounts = library.accounts()
        let names = Dictionary(accounts.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        try store.syncMailboxes(Array(snap.mailboxes.values), accountNames: names)

        if cancelled { return summary }
        let excluded = excludedAccounts?() ?? store.excludedAccounts
        let current = try store.indexedStates()

        var wanted: [Int64: (MailLibrary.MessageRecord, MailLibrary.Mailbox)] = [:]
        wanted.reserveCapacity(snap.messages.count)
        for (id, rec) in snap.messages {
            guard let mb = snap.mailboxes[rec.mailbox], !excluded.contains(mb.accountID) else { continue }
            wanted[id] = (rec, mb)
        }

        let toRemove = current.keys.filter { wanted[$0] == nil }
        try store.delete(toRemove)
        summary.removed = toRemove.count

        // Decide which messages need (re)parsing. File stats run in parallel.
        let candidates = Array(wanted.values)
        var jobs = [Job?](repeating: nil, count: candidates.count)
        var flagUpdates = [(rowid: Int64, date: Int64, read: Bool, flagged: Bool)?](repeating: nil, count: candidates.count)
        jobs.withUnsafeMutableBufferPointer { jobsBuf in
            flagUpdates.withUnsafeMutableBufferPointer { flagBuf in
                DispatchQueue.concurrentPerform(iterations: candidates.count) { i in
                    let (rec, mb) = candidates[i]
                    let old = current[rec.rowid]
                    let mustCheckFile = old == nil || full || old!.mailbox != rec.mailbox
                        || old!.fileSize < 0 || changedRowids.contains(rec.rowid)
                    guard mustCheckFile else {
                        if let o = old, o.read != rec.read || o.flagged != rec.flagged || o.date != rec.date {
                            flagBuf[i] = (rec.rowid, rec.date, rec.read, rec.flagged)
                        }
                        return
                    }
                    let found = library.statMessageFile(rowid: rec.rowid, mailbox: mb)
                    let file = found?.url
                    let size = found?.size ?? -1
                    let mtime = found?.mtime ?? 0
                    if let o = old, o.mailbox == rec.mailbox, o.fileSize == size, o.fileMtime == mtime {
                        if o.read != rec.read || o.flagged != rec.flagged || o.date != rec.date {
                            flagBuf[i] = (rec.rowid, rec.date, rec.read, rec.flagged)
                        }
                        return
                    }
                    jobsBuf[i] = Job(record: rec, mailbox: mb, isNew: old == nil, file: size >= 0 ? file : nil,
                                     size: size, mtime: mtime)
                }
            }
        }
        let updates = flagUpdates.compactMap { $0 }
        try store.updateFlags(updates)
        summary.flagUpdates = updates.count

        // Newest first, so recent mail is searchable soonest on a first run.
        let todo = jobs.compactMap { $0 }.sorted { $0.record.date > $1.record.date }
        progress?(IndexProgress(phase: .indexing, done: 0, total: todo.count))

        var done = 0
        for chunkStart in stride(from: 0, to: todo.count, by: batchSize) {
            if cancelled { break }
            let chunk = Array(todo[chunkStart..<min(todo.count, chunkStart + batchSize)])
            var docs = [IndexDocument?](repeating: nil, count: chunk.count)
            var failed = [Bool](repeating: false, count: chunk.count)
            docs.withUnsafeMutableBufferPointer { docBuf in
                failed.withUnsafeMutableBufferPointer { failBuf in
                    DispatchQueue.concurrentPerform(iterations: chunk.count) { i in
                        let (doc, ok) = makeDocument(chunk[i], env: env)
                        docBuf[i] = doc
                        failBuf[i] = !ok
                    }
                }
            }
            try store.write(docs.compactMap { $0 })
            for (j, doc) in zip(chunk, docs) where doc != nil {
                if j.isNew { summary.added += 1 } else { summary.reindexed += 1 }
                if j.file == nil { summary.missingFiles += 1 }
            }
            summary.failures += failed.filter { $0 }.count
            done += chunk.count
            progress?(IndexProgress(phase: .indexing, done: done, total: todo.count))
        }

        if summary.added + summary.reindexed > 20_000 { try? store.optimize() }
        summary.seconds = Date().timeIntervalSince(started)
        progress?(IndexProgress(phase: .done, done: done, total: todo.count))
        return summary
    }

    /// Recorded in place of a file's date when the file couldn't be read. It
    /// never matches a real one, so the next full pass tries again.
    static let unreadMtime: Double = -1

    /// Parses one message. Falls back to the headers Mail keeps in its
    /// database when the file is missing or unreadable. Returns no document
    /// when a message already indexed can't be read now: what's there is
    /// better than headers, and its old size and date bring a later retry.
    func makeDocument(_ job: Job, env: Database) -> (IndexDocument?, Bool) {
        var parsed: ParsedMessage?
        var ok = true
        var mtime = job.mtime
        if let file = job.file {
            if let data = try? Data(contentsOf: file, options: .mappedIfSafe) {
                // One that isn't a valid message won't be until it changes.
                parsed = MIME.parseEmlx(data)
            } else if job.isNew {
                mtime = Self.unreadMtime
            } else {
                return (nil, false)
            }
            ok = parsed != nil
        }
        if parsed == nil {
            var p = ParsedMessage()
            if let h = try? library.envelopeHeaders(db: env, rowid: job.record.rowid) {
                p.subject = h.subject
                p.from = [EmailAddress(name: h.senderName, address: h.senderAddress)]
                p.messageID = h.messageID
            }
            parsed = p
        }
        let doc = IndexDocument(rowid: job.record.rowid, mailbox: job.record.mailbox, date: job.record.date,
                                read: job.record.read, flagged: job.record.flagged, message: parsed!,
                                fileSize: job.file == nil ? -1 : job.size,
                                fileMtime: mtime)
        return (doc, ok)
    }

    /// Extracts Mail rowids from changed file paths.
    public static func rowids(fromPaths paths: [String]) -> Set<Int64> {
        var out = Set<Int64>()
        for p in paths where p.hasSuffix(".emlx") {
            let name = (p as NSString).lastPathComponent
            if let n = Int64(name.prefix { $0.isNumber }) { out.insert(n) }
        }
        return out
    }
}
