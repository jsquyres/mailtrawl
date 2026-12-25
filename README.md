# MailTrawl

Fast, Gmail-style search over everything in macOS Mail.app — with results
that open straight back in Mail.

MailTrawl reads Mail's own on-disk store (`~/Library/Mail/V*`) **read-only**,
builds its own SQLite FTS5 index, and keeps it current as Mail syncs with
your IMAP servers. No IMAP credentials, no second copy of your mail.

## Search syntax

| Query | Meaning |
| --- | --- |
| `red slippers` | both words, anywhere |
| `"red slippers"` | exact phrase |
| `subject:slippers` | word in the subject (`from:`, `to:`, `cc:`, `body:`, `attachment:`) |
| `subject:"red slippers"` | phrase in the subject |
| `subject:(red slippers)` | both words in the subject |
| `subject:red slippers` | `subject:red` AND `slippers` anywhere (as in Gmail) |
| `from:"Joe Smith"` | by name: mail from any address that carries that name |
| `from:joe@work.example` | that one address (`to:`, `cc:` and `bcc:` work the same) |
| `invoic*` | prefix |
| `a OR b`, `a \| b` | either |
| `-word`, `-from:amazon` | exclude |
| `( … )` | grouping |
| `folder:2024`, `in:Archive` | folder path contains |
| `account:iCloud` | account name contains |
| `after:2020-03`, `before:2021`, `on:2024-05-01` | dates (YYYY, YYYY-MM, YYYY-MM-DD; `after:` is inclusive) |
| `date:2019`, `date:2019..2021` | within a period or range |
| `newer_than:2w`, `older_than:1y` | relative (`d`, `w`, `m`, `y`) |
| `has:attachment`, `is:unread`, `is:read`, `is:flagged` | status |

While you type a `from:`, `to:`, `cc:` or `bcc:` value (or in the Fields
panel's From and To boxes), MailTrawl suggests names and addresses from the
mail Mail already has, most-used first: senders for `from:`, recipients for
the others. A person row inserts the quoted name (all their addresses); an
address row inserts that one address. Mail doesn't record Bcc recipients of
received mail, so `bcc:` searches the same Cc text as `cc:`.

Fields with a set of answers offer them as soon as you type the colon: `is:`,
`has:`, `account:`, `folder:` and the date fields. For dates, pick Today, Last
month and so on, or type a year, and a hyphen for its months.

Settings › "Also use Contacts" (off by default) adds macOS Contacts: the
names and nicknames on your cards match too, and a card with several
addresses becomes one suggestion that inserts exactly those addresses,
`from:(a@x.example OR b@y.example)`. The Fields panel's From and To boxes accept the
same list as `a@x.example OR b@y.example`. MailTrawl only reads Contacts, and asks
for permission the first time you turn this on.

Terms are ANDed. Trash, Junk and Spam folders are left out unless you use
`folder:` or include them: click "Trash & Junk hidden" in the status bar, or
turn it on in Settings or the menus. Copies of one message in several folders
(same Message-ID) appear once, listing all the folders.

## Menu bar and quick search

MailTrawl lives in the menu bar, with no Dock icon. Settings can also show it in
the Dock and the app switcher (⌘Tab); macOS has no way to be in only one.
Closing its window leaves it running, so the index stays current; quit from the
menu bar icon, which also opens the window and Settings. Settings can open
MailTrawl at login, in which case it starts without a window.

**⌃⌘M**, from any app, opens a Spotlight-style quick search: type a query
(same syntax, with the same suggestions: Return or Tab inserts one, followed by a
space, ready for the next term), move with ↑/↓, Return opens the message in Mail,
⌘Return shows the whole search in the MailTrawl window, Esc or a click elsewhere closes it.
Settings can change the shortcut (click it, then press the keys you want), make it
open the full window instead, or turn it off.
If another app has claimed the keys exclusively, Settings says so; macOS doesn't
report an app that shares it, so if the shortcut does nothing or does two
things, look for another app using it. It needs no Accessibility or Input Monitoring permission.

## Installing

MailTrawl runs on macOS 14 or later, on Apple silicon and Intel.

1. Download `MailTrawl-<version>.zip` from the
   [latest release](https://github.com/jsquyres/mailtrawl/releases/latest),
   unzip it and move MailTrawl to your Applications folder.
2. Open MailTrawl. macOS refuses, because releases aren't notarized by Apple.
   Click **Done**, not "Move to Trash".
3. Open System Settings → **Privacy & Security** and scroll down to Security.
   Next to the message that MailTrawl was blocked, click **Open Anyway**, and
   confirm with your password.
4. MailTrawl opens and asks for **Full Disk Access**, which it needs to read
   Mail's folder. Click **Open System Settings** and turn on MailTrawl in the
   list. It continues by itself.

macOS takes each new version for a new app, so repeat these steps after an
update. If MailTrawl is already in the Full Disk Access list, first select it
there and remove it with the − button, then add the new one with +.

## Building

Requires macOS 14+ and Swift 6.

```sh
scripts/build-app.sh            # → build/MailTrawl.app (icon and artwork from Branding/)
scripts/build-app.sh --install  # also copies it to /Applications
scripts/build-app.sh --zip      # also makes build/MailTrawl-<version>.zip
```

The version, at the bottom of Settings and in About MailTrawl, is a plain number
such as `0.1.0` only in a release. In your own builds it looks like
`0.1.0-dev (a2d0c94)`: the last release and the commit you built, with
`modified` added if you had changes that weren't committed.

On first launch, grant MailTrawl **Full Disk Access** (System Settings → Privacy
& Security → Full Disk Access); it continues by itself.

An ad-hoc signed build is a "new" app to macOS after every rebuild, and loses
Full Disk Access and Contacts permission. To keep them, run
`scripts/make-signing-cert.sh` once: it creates a self-signed "MailTrawl
Local Signing" certificate in your login keychain (macOS asks for your
password to trust it), and `build-app.sh` then signs with it. Grant Full Disk
Access once more after the first build signed this way. `SIGN_IDENTITY=...`
overrides the choice.

The command-line tool is handy for testing:

```sh
swift build -c release
.build/release/mailtrawl-cli index            # bring the index up to date
.build/release/mailtrawl-cli search 'from:amazon after:2025'
.build/release/mailtrawl-cli accounts         # list accounts; include/exclude IDs
.build/release/mailtrawl-cli watch            # index and follow changes live
.build/release/mailtrawl-cli parse FILE.emlx  # what the parser extracts
.build/release/mailtrawl-cli stats            # index size and message counts
.build/release/mailtrawl-cli suggest joe      # from: suggestions (--to for to:)
```

It uses the app's index unless given `--index PATH`. `search`, `stats`,
`accounts` and `suggest` only read, and stop with an error if there is no
index there or another version of MailTrawl made it.

Tests: `scripts/run-tests.sh`, which is `swift test` and fails on compiler
warnings too. They use made-up mail in temporary folders, never your own.
`MAILTRAWL_LIVE_TESTS=1 swift test` adds one that waits for real file events.

## Contributing

Changes come in through pull requests, with every commit signed off
(`git commit -s`). [AGENTS.md](AGENTS.md) has the conventions, for people and
coding agents alike; [SPEC.md](SPEC.md) describes what MailTrawl does in
detail.

## How it works

- **Which messages exist:** Mail's `Envelope Index` SQLite database, opened
  read-only (`mode=ro`). It also supplies mailbox, date, and read/flagged
  state.
- **Content:** each message's `.emlx` / `.partial.emlx` file, found at
  `<mailbox>.mbox/<store>/Data/<rowid/1000 digits reversed>/Messages/<rowid>.emlx`.
  A built-in MIME parser extracts headers, plain text (HTML is converted),
  and attachment names. Attached files are never decoded, but attached
  emails are: their sender, subject and text are indexed too. Messages whose
  file isn't downloaded are indexed from the headers in Mail's database.
- **Index:** `~/Library/Application Support/MailTrawl/index.sqlite` — a
  metadata table plus a contentless FTS5 table (`unicode61`, diacritics
  folded).
- **Staying current:** a quick reconcile at launch (Mail's message list vs.
  the index), then a full pass that stats every message file. While
  running, FSEvents on Mail's store triggers incremental reconciles, at
  least 5 s apart and up to 60 s when passes are slow and Mail is busy, plus
  a full pass every 30 minutes. A new version of MailTrawl may rebuild the
  index once, to apply improvements to mail already indexed.
- **Opening:** `message:%3C<Message-ID>%3E` URLs, which Mail handles.

Account selection (Settings, or `mailtrawl-cli include/exclude`) is stored in the
index; accounts added to Mail later are indexed by default.

## Caveats

- **Privacy:** macOS guards Mail's folder with Full Disk Access, but MailTrawl's
  index is an ordinary file in your Library. It holds subjects, names, addresses,
  previews and the words of every indexed message. Only your user account can
  read it, but any app running as you could, without asking for Full Disk
  Access. It isn't encrypted (beyond FileVault, if that's on). To remove it, quit
  MailTrawl and delete `~/Library/Application Support/MailTrawl`.
- Mail's store layout is private to Apple and may change between macOS
  versions; the parts MailTrawl depends on are in `MailLibrary.swift`,
  `AddressBook.swift` (its address tables) and `MIME.swift` (`.emlx` files).
- MailTrawl sees what Mail has downloaded. If Mail isn't running, server-side
  changes reach MailTrawl once Mail syncs them.

## License

[BSD 3-Clause](LICENSE)
