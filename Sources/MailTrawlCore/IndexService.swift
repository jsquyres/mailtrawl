import CoreServices
import Foundation

/// Watches a directory tree with FSEvents and reports changed file paths.
final class FileWatcher {
    private var stream: FSEventStreamRef?
    private let queue = DispatchQueue(label: "mailtrawl.fswatch")
    private let handler: (_ paths: [String], _ incomplete: Bool) -> Void

    /// Flags on an event that stands for others the system didn't list, as
    /// happens when a lot changes at once.
    static let incompleteFlags = UInt32(kFSEventStreamEventFlagMustScanSubDirs
        | kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped)

    /// `handler` gets the changed paths, and whether some went unreported.
    init(path: String, latency: TimeInterval = 2.0,
         handler: @escaping (_ paths: [String], _ incomplete: Bool) -> Void) {
        self.handler = handler
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                       retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let me = Unmanaged<FileWatcher>.fromOpaque(info).takeUnretainedValue()
            let arr = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
            let incomplete = (0..<count).contains { flags[$0] & FileWatcher.incompleteFlags != 0 }
            me.handler(Array(arr.prefix(count)), incomplete)
        }
        let flags = UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes)
        stream = FSEventStreamCreate(nil, callback, &ctx, [path] as CFArray,
                                     FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency, flags)
        if let stream {
            FSEventStreamSetDispatchQueue(stream, queue)
            FSEventStreamStart(stream)
        }
    }

    func stop() {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
        stream = nil
    }

    deinit { stop() }
}

public struct IndexStatus: Sendable, Equatable {
    public enum Activity: Sendable, Equatable {
        case starting
        /// Comparing Mail's store with the index; `full` stats every file.
        case scanning(full: Bool)
        case indexing(done: Int, total: Int)
        case idle
        case failed(String)
    }
    public var activity: Activity
    public var messageCount: Int
    public var lastUpdate: Date?

    public init(activity: Activity, messageCount: Int, lastUpdate: Date?) {
        self.activity = activity
        self.messageCount = messageCount
        self.lastUpdate = lastUpdate
    }
}

/// Keeps the index current: a full reconcile at start, then incremental
/// reconciles driven by FSEvents on Mail's store, plus a periodic full
/// pass as a safety net. All work runs on one serial queue.
public final class IndexService: @unchecked Sendable {
    public let store: IndexStore
    private let queue = DispatchQueue(label: "mailtrawl.index", qos: .utility)
    /// Guards everything below it that isn't marked otherwise: these are set
    /// on `queue` or by callers, and read from any thread.
    private let stateLock = NSLock()
    private var _library: MailLibrary?
    private var indexer: Indexer?
    private var watcher: FileWatcher?
    /// Set by stop(), for good.
    private var stopped = false

    public var library: MailLibrary? { locked { _library } }

    private func locked<T>(_ body: () -> T) -> T {
        stateLock.lock(); defer { stateLock.unlock() }
        return body()
    }
    private var pendingRowids = Set<Int64>()
    private var pendingFull = false
    /// Mail changed (or a pass was asked for) since the last pass began,
    /// even if no particular message file is known to have changed.
    private var pendingPass = false
    /// The pending pass was asked for, rather than prompted by a change in
    /// Mail's folder: it can't be skipped, and doesn't wait out a long gap.
    private var pendingAsked = false
    /// The queued run, if any; replaced when a request can't wait for it.
    private var scheduled: (() -> Void)?
    /// Numbers the runs queued. A replaced one can already be on its way when
    /// it's called off, and must then not do its replacement's work early.
    private var latestRun = 0
    /// Runs something on `queue` after a wait, and returns how to call that
    /// off. Tests put their own here, and run it when they like.
    lazy var after: (TimeInterval, @escaping () -> Void) -> () -> Void = { [queue] wait, work in
        let item = DispatchWorkItem(block: work)
        queue.asyncAfter(deadline: .now() + wait, execute: item)
        return { item.cancel() }
    }
    /// When the queued run is to begin.
    private var due = Date.distantPast
    private var running = false
    private var timer: DispatchSourceTimer?
    private var lastRun = Date.distantPast
    /// How long the last quick and full passes took, for spacing the next.
    private var quickSeconds: TimeInterval = 0
    private var fullSeconds: TimeInterval = 0
    /// Mail's database as of the last good pass. Used only on `queue`.
    private var seenVersion: Indexer.EnvelopeVersion?
    /// Passes that have failed in a row, for spacing the retries.
    private var failures = 0
    /// After the quick launch-time pass, follow up with a full file check.
    private var followWithFull = false
    /// Which accounts are indexed changed, so suggestions must be rebuilt.
    private var addressBookStale = false
    /// The latest choice of accounts to leave out, until it is saved.
    private var unsavedExclusions: Set<String>?
    private let settingsQueue = DispatchQueue(label: "mailtrawl.settings", qos: .userInitiated)
    /// Off in tests, which call `handleEvents` themselves.
    var watchesFiles = true
    /// Called when a pass turns out to have nothing to do.
    var onPassSkipped: (() -> Void)?

    public var minimumInterval: TimeInterval = 5
    public static let maximumInterval: TimeInterval = 60

    /// How long to wait before trying again after `failures` failed passes.
    static func retryDelay(failures: Int, minimum: TimeInterval) -> TimeInterval {
        max(minimum, min(minimum * pow(2, Double(min(failures, 10))), maximumInterval))
    }

    /// The gap to leave before a pass prompted by Mail's own changes. Every
    /// pass compares the whole archive, so while Mail is busy the gaps grow
    /// with what a pass costs, to keep that to about a tenth of the time
    /// (more for passes over six seconds, as no gap exceeds the maximum).
    static func spacing(passSeconds: TimeInterval, minimum: TimeInterval) -> TimeInterval {
        max(minimum, min(passSeconds * 10, maximumInterval))
    }

    /// The gap to leave before the pending pass. One that was asked for
    /// doesn't wait; a full one prompted by dropped events does, since the
    /// system drops them just when Mail is busiest.
    static func gap(asked: Bool, full: Bool, quickSeconds: TimeInterval, fullSeconds: TimeInterval,
                    minimum: TimeInterval) -> TimeInterval {
        asked ? minimum : spacing(passSeconds: full ? fullSeconds : quickSeconds, minimum: minimum)
    }
    public var fullInterval: TimeInterval = 30 * 60

    /// Called on an arbitrary queue whenever status changes.
    public var onStatus: ((IndexStatus) -> Void)?
    public var onLog: ((String) -> Void)?

    private var _status = IndexStatus(activity: .starting, messageCount: 0, lastUpdate: nil)
    public var status: IndexStatus { locked { _status } }

    private let bookLock = NSLock()
    private var _addressBook: AddressBook?
    /// Book work runs here, so Contacts changes don't wait for indexing.
    private let bookQueue = DispatchQueue(label: "mailtrawl.addresses", qos: .utility)
    private var mailBook: AddressBook?
    private var contactCards: [ContactCard]?
    /// Names and addresses for from:/to: suggestions; nil until loaded.
    public var addressBook: AddressBook? {
        bookLock.lock(); defer { bookLock.unlock() }
        return _addressBook
    }
    /// Called (on an arbitrary queue) when the address book is replaced.
    public var onAddressBook: (() -> Void)?

    /// Rebuilds the address book from Mail's address tables, counting only
    /// indexed, non-junk mailboxes.
    private func reloadAddressBook() {
        guard let lib = library else { return }
        do {
            let db = try lib.openEnvelopeIndex()
            let book = try AddressBook.load(db: db, mailboxes: store.suggestionMailboxIDs())
            setMailBook(book)
        } catch {
            onLog?("address book failed: \(error)")
        }
    }

    func setMailBook(_ book: AddressBook) {
        bookQueue.async { [self] in
            mailBook = book
            publishBook()
        }
    }

    /// Names, nicknames and groupings from Contacts to add to suggestions;
    /// nil for none.
    public func setContacts(_ cards: [ContactCard]?) {
        bookQueue.async { [self] in
            contactCards = cards
            publishBook()
        }
    }

    /// On bookQueue.
    private func publishBook() {
        guard let mailBook else { return }
        let book = contactCards.map { mailBook.withContacts($0) } ?? mailBook
        bookLock.lock(); _addressBook = book; bookLock.unlock()
        onAddressBook?()
    }

    private let openLibrary: () throws -> MailLibrary

    public init(store: IndexStore, openLibrary: @escaping () throws -> MailLibrary = { try MailLibrary() }) {
        self.store = store
        self.openLibrary = openLibrary
        _status.messageCount = store.messageCount
    }

    private func publish(_ activity: IndexStatus.Activity, updated: Bool = false) {
        let count = store.messageCount
        let now = locked { () -> IndexStatus? in
            guard !stopped else { return nil }
            _status.activity = activity
            _status.messageCount = count
            if updated { _status.lastUpdate = Date() }
            return _status
        }
        if let now { onStatus?(now) }
    }

    public func start() {
        queue.async { [self] in
            guard !locked({ stopped }) else { return }
            do {
                let lib = try openLibrary()
                let indexer = Indexer(library: lib, store: store)
                indexer.excludedAccounts = { [weak self] in self?.excludedAccounts ?? [] }
                let watcher = watchesFiles ? FileWatcher(path: lib.versionDir.path) { [weak self] paths, incomplete in
                    self?.handleEvents(paths, incomplete: incomplete)
                } : nil
                let t = DispatchSource.makeTimerSource(queue: queue)
                t.schedule(deadline: .now() + fullInterval, repeating: fullInterval)
                t.setEventHandler { [weak self] in self?.request(full: true) }
                t.resume()
                let tooLate = locked { () -> Bool in
                    guard !stopped else { return true }
                    _library = lib
                    self.indexer = indexer
                    self.watcher = watcher
                    timer = t
                    followWithFull = true
                    return false
                }
                if tooLate {
                    // stop() came in the meantime.
                    watcher?.stop()
                    t.cancel()
                    return
                }
            } catch {
                publish(.failed("\(error)"))
                return
            }
            request(full: false)
        }
    }

    /// Stops for good: no more passes, events or status reports. A pass
    /// under way ends after its current batch.
    public func stop() {
        stateLock.lock()
        stopped = true
        scheduled?()
        scheduled = nil
        let (indexer, watcher, timer) = (indexer, watcher, timer)
        self.watcher = nil
        self.timer = nil
        stateLock.unlock()
        indexer?.cancel()
        watcher?.stop()
        timer?.cancel()
    }

    /// For tests: whether a pass is queued or running.
    var hasWork: Bool { locked { scheduled != nil || running } }
    /// For tests: waits for whatever has already begun on the service's queue.
    func drain() { queue.sync {} }
    /// For tests: how long the last quick and full passes took.
    var passSeconds: (quick: TimeInterval, full: TimeInterval) {
        get { locked { (quickSeconds, fullSeconds) } }
        set { locked { (quickSeconds, fullSeconds) = newValue } }
    }
    /// For tests: when the queued pass is to begin; nil if none is queued.
    var nextPassDue: Date? { locked { scheduled == nil ? nil : due } }

    /// Changes in Mail's folder. `incomplete` means the system gave up
    /// listing them, so only a look at every file finds them all.
    func handleEvents(_ paths: [String], incomplete: Bool = false) {
        if incomplete {
            enqueue(full: true, rowids: Indexer.rowids(fromPaths: paths), asked: false)
            return
        }
        // Every commit reaches the database or its -wal; the -shm file is
        // only SQLite's shared lock and lookup state, which readers touch too.
        let relevant = paths.filter {
            $0.hasSuffix(".emlx") || ($0.contains("/MailData/Envelope Index") && !$0.hasSuffix("-shm"))
        }
        guard !relevant.isEmpty else { return }
        enqueue(full: false, rowids: Indexer.rowids(fromPaths: relevant), asked: false)
    }

    /// Asks for a reconcile. Requests made while one is running or queued
    /// are merged, and runs are spaced at least `minimumInterval` apart.
    public func request(full: Bool, rowids: Set<Int64> = []) {
        enqueue(full: full, rowids: rowids, asked: true)
    }

    private func enqueue(full: Bool, rowids: Set<Int64>, asked: Bool) {
        stateLock.lock(); defer { stateLock.unlock() }
        pendingPass = true
        // A full pass waits longer than the quick one that may be queued.
        let newlyFull = full && !pendingFull
        pendingFull = pendingFull || full
        pendingRowids.formUnion(rowids)
        let newlyAsked = asked && !pendingAsked
        pendingAsked = pendingAsked || asked
        // A run in progress schedules the next itself, when it ends.
        if !running, scheduled == nil || newlyAsked || newlyFull { schedule() }
    }

    /// Queues the next run, replacing any queued one. Call with `stateLock`.
    private func schedule() {
        scheduled?()
        scheduled = nil
        guard !stopped else { return }
        var gap = Self.gap(asked: pendingAsked, full: pendingFull, quickSeconds: quickSeconds,
                           fullSeconds: fullSeconds, minimum: minimumInterval)
        if failures > 0 { gap = max(gap, Self.retryDelay(failures: failures, minimum: minimumInterval)) }
        latestRun += 1
        let run = latestRun
        due = lastRun.addingTimeInterval(gap)
        scheduled = after(max(0, due.timeIntervalSinceNow)) { [weak self] in self?.runPending(run) }
    }

    private func runPending(_ run: Int) {
        stateLock.lock()
        guard run == latestRun else {
            stateLock.unlock()
            return
        }
        guard !stopped, let indexer, pendingPass || pendingFull else {
            scheduled = nil
            stateLock.unlock()
            return
        }
        let full = pendingFull
        let rowids = pendingRowids
        let asked = pendingAsked
        pendingFull = false
        pendingPass = false
        pendingAsked = false
        pendingRowids = []
        scheduled = nil
        running = true
        stateLock.unlock()

        let started = Date()
        var passRan = false
        defer {
            stateLock.lock()
            lastRun = Date()
            if passRan {
                let took = lastRun.timeIntervalSince(started)
                if full { fullSeconds = took } else { quickSeconds = took }
            }
            running = false
            if followWithFull {
                followWithFull = false
                pendingFull = true
            }
            if pendingPass || pendingFull { schedule() }
            stateLock.unlock()
        }

        // Read before the pass: a commit made during it must prompt another.
        let version = indexer.envelopeVersion()
        if !asked, !full, rowids.isEmpty, let version, version == seenVersion {
            onPassSkipped?()
            return
        }
        passRan = true
        publish(.scanning(full: full))
        do {
            let summary = try indexer.reconcile(full: full, changedRowids: rowids) { [weak self] p in
                if p.phase == .indexing, p.total > 0 { self?.publish(.indexing(done: p.done, total: p.total)) }
            }
            seenVersion = version
            let staleBook = locked { () -> Bool in
                failures = 0
                defer { addressBookStale = false }
                return addressBookStale
            }
            if summary.changed || full { onLog?((full ? "full: " : "incremental: ") + summary.description) }
            // Counts drift slowly; refresh with each full pass, and load once at start.
            if full || staleBook || addressBook == nil { reloadAddressBook() }
            publish(.idle, updated: true)
        } catch {
            onLog?("reconcile failed: \(error)")
            indexer.closeEnvelope() // in case the connection is the trouble
            // Take back what this pass was to do, for the retry that the
            // block above then schedules.
            locked {
                failures += 1
                pendingPass = true
                pendingFull = pendingFull || full
                pendingAsked = pendingAsked || asked
                pendingRowids.formUnion(rowids)
            }
            publish(.failed("\(error)"))
        }
    }

    /// Accounts left out of the index, as last chosen.
    public var excludedAccounts: Set<String> {
        locked { unsavedExclusions } ?? store.excludedAccounts
    }

    /// Changes which accounts are indexed, then reconciles. The choice counts
    /// at once and is saved straight away, even while a long pass is running.
    public func setExcludedAccounts(_ ids: Set<String>) {
        locked {
            unsavedExclusions = ids
            addressBookStale = true
        }
        settingsQueue.async { [self] in
            do {
                try store.setExcludedAccounts(ids)
            } catch {
                onLog?("saving the account choice failed: \(error)")
            }
            locked { if unsavedExclusions == ids { unsavedExclusions = nil } }
            request(full: false)
        }
    }

    public enum MessageContent: Sendable {
        case message(ParsedMessage)
        /// Mail has only the headers; the body isn't downloaded.
        case notDownloaded
        case unavailable(String)
    }

    /// Reads one message's full text for the preview pane.
    public func loadMessage(_ rowid: Int64) -> MessageContent {
        guard let lib = library ?? (try? openLibrary()) else { return .unavailable("Mail's folder can't be read.") }
        guard let loc = store.location(of: rowid), let mb = lib.mailbox(id: loc.mailboxID, url: loc.url) else {
            return .unavailable("This message is no longer in Mail.")
        }
        guard let file = lib.statMessageFile(rowid: rowid, mailbox: mb) else { return .notDownloaded }
        guard let data = try? Data(contentsOf: file.url, options: .mappedIfSafe),
              let m = MIME.parseEmlx(data, maxBody: 512 * 1024) else {
            return .unavailable("This message couldn't be read.")
        }
        return .message(m)
    }

    /// Mail accounts on disk (including ones never indexed).
    public func mailAccounts() -> [MailLibrary.Account] {
        library?.accounts() ?? ((try? openLibrary())?.accounts() ?? [])
    }
}
