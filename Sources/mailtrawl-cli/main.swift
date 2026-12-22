import Foundation
import MailTrawlCore

let usage = """
    usage: mailtrawl-cli [--index PATH] <command>

    commands:
      index [--full]          bring the index up to date with Mail (--full: re-check every file)
      watch                   index, then keep watching Mail for changes
      search QUERY [--limit N] [--all-folders]
      accounts                list Mail accounts and whether each is indexed
      include ACCOUNT_ID...   index these accounts
      exclude ACCOUNT_ID...   stop indexing these accounts (removes their messages)
      parse FILE.emlx         show what the parser extracts from one message
      stats                   index statistics
      suggest TEXT [--to]     from: (or to:) suggestions for TEXT, with timing
    """

func fail(_ msg: String) -> Never {
    FileHandle.standardError.write((msg + "\n").data(using: .utf8)!)
    exit(1)
}

var args = Array(CommandLine.arguments.dropFirst())
var indexPath = IndexStore.defaultPath
if let i = args.firstIndex(of: "--index"), i + 1 < args.count {
    indexPath = args[i + 1]
    args.removeSubrange(i...(i + 1))
}
guard let command = args.first else { fail(usage) }
args.removeFirst()

func openStore() -> IndexStore {
    do { return try IndexStore(path: indexPath) } catch { fail("cannot open index: \(error)") }
}

/// For commands that only look: an index that isn't there, or is another
/// version's, is an error rather than something to create or empty.
func readStore() -> IndexStore {
    do { return try IndexStore(readingFrom: indexPath) } catch { fail("cannot open index: \(error)") }
}

func openLibrary() -> MailLibrary {
    do { return try MailLibrary() } catch { fail("\(error)") }
}

func runIndex(full: Bool) {
    let store = openStore()
    let indexer = Indexer(library: openLibrary(), store: store)
    var lastPrint = Date.distantPast
    do {
        let summary = try indexer.reconcile(full: full) { p in
            guard p.phase == .indexing, p.total > 0 else { return }
            if Date().timeIntervalSince(lastPrint) > 1 || p.done == p.total {
                lastPrint = Date()
                print("\rindexing \(p.done)/\(p.total)", terminator: "")
                fflush(stdout)
            }
        }
        print("\n\(summary)")
        print("\(store.messageCount) messages in index at \(store.path)")
    } catch {
        fail("index failed: \(error)")
    }
}

let dateFormatter: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd HH:mm"
    return f
}()

switch command {
case "index":
    runIndex(full: args.contains("--full"))

case "watch":
    let service = IndexService(store: openStore())
    service.onLog = { print("[\(dateFormatter.string(from: Date()))] \($0)") }
    var lastActivity: IndexStatus.Activity?
    service.onStatus = { s in
        if case .indexing(let d, let t) = s.activity, d != t, d % 5000 != 0 { return }
        guard s.activity != lastActivity else { return }
        lastActivity = s.activity
        print("[\(dateFormatter.string(from: Date()))] \(s.activity) — \(s.messageCount) messages")
    }
    service.start()
    signal(SIGINT) { _ in exit(0) }
    dispatchMain()

case "search":
    var limit = 25
    var includeHidden = false
    if let i = args.firstIndex(of: "--limit"), i + 1 < args.count, let n = Int(args[i + 1]) {
        limit = n
        args.removeSubrange(i...(i + 1))
    }
    if let i = args.firstIndex(of: "--all-folders") {
        includeHidden = true
        args.remove(at: i)
    }
    let query = args.joined(separator: " ")
    do {
        if let node = try QueryParser.parse(query) {
            let c = QueryCompiler.compile(node)
            print("parsed: \(node)\nsql:    \(c.whereClause)  \(c.params)\n")
        }
        let start = Date()
        let r = try readStore().search(query, limit: limit, includeHidden: includeHidden)
        let ms = Int(Date().timeIntervalSince(start) * 1000)
        for h in r.hits {
            let from = h.fromDisplay.padding(toLength: 28, withPad: " ", startingAt: 0)
            print("\(dateFormatter.string(from: h.date))  \(from)  \(h.subject)  [\(h.accountName)/\(h.folder)]")
        }
        print("\n\(r.totalCount) matches (\(ms) ms)")
    } catch {
        fail("\(error)")
    }

case "accounts":
    let store = readStore()
    let excluded = store.excludedAccounts
    let counts = Dictionary(store.accounts().map { ($0.id, $0.messageCount) }, uniquingKeysWith: { a, _ in a })
    for a in openLibrary().accounts() {
        let mark = excluded.contains(a.id) ? "[ ]" : "[x]"
        print("\(mark) \(a.id)  \(a.name)  (\(counts[a.id] ?? 0) indexed)")
    }

case "include", "exclude":
    // May come before the first `index`, but must not empty an index that
    // another version is using.
    if FileManager.default.fileExists(atPath: indexPath) { _ = readStore() }
    let store = openStore()
    var excluded = store.excludedAccounts
    let known = Set(openLibrary().accounts().map(\.id))
    for id in args {
        guard known.contains(id) else { fail("unknown account \(id); see `mailtrawl-cli accounts`") }
        if command == "include" { excluded.remove(id) } else { excluded.insert(id) }
    }
    do { try store.setExcludedAccounts(excluded) } catch { fail("\(error)") }
    print("saved; run `mailtrawl-cli index` to apply")

case "parse":
    guard let path = args.first else { fail(usage) }
    guard let data = FileManager.default.contents(atPath: path) else { fail("cannot read \(path)") }
    guard let m = path.hasSuffix(".emlx") ? MIME.parseEmlx(data) : Optional(MIME.parse(data)) else {
        fail("not an emlx file")
    }
    print("Subject:     \(m.subject)")
    print("From:        \(m.from.map(\.display).joined(separator: ", "))")
    print("To:          \(m.to.map(\.display).joined(separator: ", "))")
    print("Cc/Bcc:      \(m.cc.map(\.display).joined(separator: ", "))")
    print("Message-ID:  \(m.messageID)")
    print("Attachments: \(m.hasAttachments) \(m.attachmentNames)")
    print("Body (\(m.body.count) chars):\n\(m.body.prefix(3000))")

case "stats":
    let store = readStore()
    print("index: \(store.path)")
    print("messages: \(store.messageCount)")
    if let attrs = try? FileManager.default.attributesOfItem(atPath: store.path), let size = attrs[.size] as? Int64 {
        print("size: \(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))")
    }
    for a in store.accounts() { print("  \(a.name): \(a.messageCount)\(a.included ? "" : " (excluded)")") }

case "suggest":
    let role: AddressRole = args.contains("--to") ? .to : .from
    let text = args.filter { $0 != "--to" }.joined(separator: " ")
    guard !text.isEmpty else { fail(usage) }
    let store = readStore()
    let lib: MailLibrary
    do { lib = try MailLibrary() } catch { fail("\(error)") }
    var t = Date()
    let book: AddressBook
    do { book = try AddressBook.load(db: try lib.openEnvelopeIndex(), mailboxes: store.suggestionMailboxIDs()) }
    catch { fail("\(error)") }
    print("loaded \(book.count) addresses in \(Int(Date().timeIntervalSince(t) * 1000)) ms")
    t = Date()
    let found = book.suggest(text, role: role)
    print("suggested in \(String(format: "%.1f", Date().timeIntervalSince(t) * 1000)) ms")
    for s in found {
        switch s.kind {
        case .person(let n): print("  person  \(s.name) — \(n) addresses, \(s.count) messages  → \(s.queryValue)")
        case .contact(let n): print("  contact \(s.name) — \(n) addresses, \(s.count) messages  → \(s.queryValue)")
        case .address: print("  address \(s.name.isEmpty ? "" : s.name + " ")<\(s.address)>, \(s.count) messages  → \(s.queryValue)")
        }
    }

default:
    fail(usage)
}
