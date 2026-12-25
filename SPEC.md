# MailTrawl: product specification

This document is meant to be enough, by itself, to rebuild MailTrawl: a native
macOS app that searches the mail Apple Mail already keeps on the Mac. It
describes behaviour, data formats, algorithms, timings, layout and wording as
built. `PRODUCT.md` says why the product exists, `DESIGN.md` is the visual
system in full, and `README.md` is for users; where they and this document
differ, the code decides and the document should be corrected.

"Must" marks behaviour the product depends on. Section 17 collects mistakes
that are easy to make and were made; read it before starting. Text in quotation
marks is the literal on-screen wording, with `{…}` for inserted values.

## Contents

1. Product in brief
2. Platform, constraints and structure
3. Mail's store on disk
4. Reading a message
5. HTML to text
6. The index
7. The search language
8. Running a search
9. The Fields form
10. Suggestions
11. Keeping the index current
12. App behaviour
13. The main window
14. Quick search, menu bar and shortcut
15. Settings
16. Command-line tool, build and signing
17. Pitfalls
18. Tests and acceptance
19. More wording

---

## 1. Product in brief

Mail's own search is slow and imprecise on a very large archive (the design
target is about 300,000 messages, several accounts, many folders). MailTrawl
keeps its own full-text index of Mail's local store and searches it with one
Gmail-style text field. A result opens in Mail, where reading, answering and
filing stay.

Two uses matter equally:

- **Quick lookup:** press ⌃⌘M (or keys of your own) in any app, type, press Return, and the message
  opens in Mail. Seconds, keyboard only.
- **Deep digging:** the full window, with a year-by-year overview, a form for
  common fields, a long result list and a preview.

Principles:

1. MailTrawl never writes to Mail's folder, and never needs mail credentials.
2. The text query is the only model. The Fields form is a second view of it.
3. Never surprise about completeness: indexing progress, hidden folders and
   accounts left out are always discoverable.
4. Results for one query are never presented as another's.

Not in scope: composing, replying, moving or deleting mail; searching inside
attached files; searching mail that Mail hasn't downloaded beyond its headers;
prefix matching without `*`; a UI for building boolean expressions.

## 2. Platform, constraints and structure

- macOS 14 or later, Swift tools 6.0 in Swift 5 language mode, SwiftUI with
  AppKit where SwiftUI falls short. No third-party dependencies; the system
  `sqlite3` (with FTS5) is linked.
- The project must build with the Command Line Tools alone, without Xcode.
  There the `@State` macro and XCTest are unavailable: view state lives in
  `ObservableObject`s (`@StateObject`, `@FocusState` work), and tests use Swift
  Testing.
- Not sandboxed. Reading `~/Library/Mail` requires the user to grant Full Disk
  Access.

Swift package targets:

| Target | Kind | Contents |
| --- | --- | --- |
| `MailTrawlCore` | library | everything without UI: Mail's store, parsing, index, query language, form model, suggestions, indexing service |
| `MailTrawl` | executable | the app |
| `mailtrawl-cli` | executable | command-line tool |
| `MailTrawlCoreTests`, `MailTrawlTests` | tests | |

The CLI must not be called `mailtrawl`: on a case-insensitive disk it would
collide with `MailTrawl`.

Suggested files in the core: `MailLibrary` (Mail's store), `MIME`, `HTMLText`,
`SQLite` (thin wrapper), `IndexStore`, `Indexer` (one pass), `IndexService`
(scheduling), `Query` (parser and SQL compiler), `QuerySyntax` (colouring and
caret analysis), `SearchForm`, `AddressBook`, `KeywordChoices`, `YearRange`.

### SQLite wrapper

A connection wraps one handle with a recursive lock, opened with
`SQLITE_OPEN_FULLMUTEX` and a 10 s busy timeout. Read-only connections open a
`file:` URI with `mode=ro`. Text is bound with an explicit byte length and read
with `sqlite3_column_bytes`, so NUL characters don't truncate it.

Cancellation: a thread-safe `CancelToken` is polled by an SQLite progress
handler (every 2,000 steps) for the duration of a locked block; an interrupted
statement surfaces as `CancellationError`, as does a token cancelled before the
lock was obtained. A helper runs work on a detached task and cancels the token
when the calling Swift task is cancelled.

### Dates

All dates and years in searches use a Gregorian calendar with the current time
zone and locale, whatever calendar the Mac displays. Call this the *mail
calendar*.

## 3. Mail's store on disk

Everything here is private to Apple and may change; keep it together. (`MailLibrary` has it,
except the address tables in `AddressBook` and the `.emlx` format in `MIME`.)

**Finding it.** The root is `~/Library/Mail`.

1. List the root. A permission error means *no access*; any other failure means
   *not found*.
2. Read `PersistenceInfo.plist` if possible: `LastUsedVersionDirectoryName`
   (such as `V10`) and `VersionDirectoryIdentifiers[that name]`, the *store
   identifier* used in paths below. If the named directory isn't there, use the
   highest-numbered `V<n>`. None: *not found*.
3. The database is `<version dir>/MailData/Envelope Index` (SQLite, WAL). If the
   file doesn't exist: *not found* (Full Disk Access wouldn't help). If it
   exists but isn't readable: *no access*.

**Tables used** (all read-only):

| Table | Columns used |
| --- | --- |
| `messages` | `ROWID`, `mailbox`, `date_received`, `date_sent`, `read`, `flagged`, `deleted`, `subject_prefix`, `subject`, `sender`, `global_message_id` |
| `mailboxes` | `ROWID`, `url` |
| `subjects` | `ROWID`, `subject` |
| `addresses` | `ROWID`, `address`, `comment` (display name) |
| `recipients` | `message`, `address` |
| `message_global_data` | `ROWID`, `message_id_header` |

A message exists if `deleted = 0`. Its date is
`COALESCE(date_received, date_sent, 0)`, in Unix seconds. Read a snapshot of
mailboxes and messages in one short transaction, so Mail's checkpoints aren't
held up.

**Mailboxes.** URLs look like `imap://<account UUID>/Years/2026`, with
percent-encoded components; `local://` marks mailboxes kept only on this Mac.
The first component is the account ID and the rest joined with `/` is the
*folder*. On disk the mailbox is
`<version dir>/<account>/Years.mbox/2026.mbox/<store identifier>/Data/…`. If the
directory for the store identifier isn't there, use any UUID-named child that
contains `Data`.

**Message files** are sharded by the row ID divided by 1000, its digits
reversed, one directory each: row 149361 is in `Data/9/4/1/Messages/`; IDs under
1000 are in `Data/Messages/`. The file is `<rowid>.emlx`, or else
`<rowid>.partial.emlx`. Neither exists if the message hasn't been downloaded.

**Accounts** are the UUID-named directories in the version directory. Names come
from `~/Library/Accounts/Accounts4.sqlite` (table `ZACCOUNT`, matched on
`ZIDENTIFIER`): the first non-empty of the account's `ZACCOUNTDESCRIPTION`, its
parent's (`ZPARENTACCOUNT` → `Z_PK`), and its `ZUSERNAME`. An unnamed account
with `local://` mailboxes is "On My Mac". Otherwise show the ID. Sort by name,
ignoring case.

**Opening a message in Mail:** the URL `message:%3C<Message-ID>%3E`, the ID
without angle brackets and percent-encoded except for alphanumerics and
`-._~@`. A message without a Message-ID can't be opened this way.

## 4. Reading a message

`.emlx` is a decimal byte count, padded with spaces (trim them), and a line feed; then that many bytes of RFC 5322
message, then a property list, which is ignored. Clamp the count to the file's
length *before* adding it to an offset (corrupt counts can be enormous). A
missing, non-numeric or negative count makes the file invalid.

Output: subject; From, To, and Cc plus Bcc address lists; normalised
Message-ID; body text; attachment names; whether it has attachments. The parser
must never fail or crash on malformed input.

**Entities.** Split headers from body at the first blank line, LF or CRLF. If
the first line isn't a header (no colon before a space, tab or line end), it is
all body. Header names are case-insensitive; continuation lines start with a
space or tab and join with one space; the first occurrence wins except for To,
Cc and Bcc, which accumulate. Raw header bytes are decoded as in *Charsets*.

**Parameters** (`Content-Type`, `Content-Disposition`): split on `;` outside
quotes; unescape quoted values. Support RFC 2231 encoded (`name*`) and continued
(`name*0*`) values. Join the *bytes* of adjacent encoded segments before
decoding, as a character may be split between them.

**Encoded words** (RFC 2047, `=?charset?B|Q?…?=`): ignore a `*language` suffix;
drop whitespace between adjacent encoded words; decode adjacent words in the
same charset as one byte run, falling back to one at a time if that isn't
valid.

**Transfer encodings.** Quoted-printable passes malformed escapes through.
Base64 is forgiving: skip characters outside the alphabet, treat `=` as the end
of a group, and keep whatever a truncated or unpadded input yields (Foundation's
decoder rejects such input whole).

**Charsets.** Resolve the declared label with these overrides, then the IANA
table: US-ASCII and UTF-8 → UTF-8; ISO-8859-1 and Latin-1 → Windows-1252;
Shift_JIS labels → CP932; GB2312, GBK and EUC-CN → GB 18030; EUC-KR and
KS C 5601 → CP949; Big5 → CP950. Then:

1. Decode strictly in that charset, or UTF-8 when missing or unknown.
2. If that fails for one of the four East Asian sets or EUC-JP, and the bytes
   aren't valid UTF-8, decode line by line; within a bad line go character by
   character (1 to 4 bytes), replacing each undecodable byte with U+FFFD. Give
   up if bad bytes outnumber good characters.
3. Otherwise decode as lossy UTF-8 if its non-ASCII characters are at least as
   many as its replacement characters; else as Windows-1252.

Drop NUL characters from all decoded text.

**Multipart.** A delimiter is `--boundary` at the start of a line, optionally
`--`, then only spaces or tabs to the line's end; `X` must not match a nested
boundary `X_alt`. The line break before a delimiter belongs to it. Keep the last
part of an unterminated multipart. A multipart with no boundary parameter is
plain text. The default type of a part is `text/plain`, or `message/rfc822`
inside `multipart/digest`. Stop at 20 levels of nesting.

- `multipart/alternative`: take the first alternative that yields text, trying
  `text/plain`, then HTML and nested multiparts from last to first, then
  anything else from last to first (such as an invitation's `text/calendar`).
  An empty plain part must not hide the HTML. From the alternatives not used,
  still collect attachment names.
- Other multiparts: every part in order.

**Attached messages** (`message/rfc822`, `message/global`): undo a base64 or
quoted-printable transfer encoding first (but not if it is labelled base64 and
its first line contains a colon), then add `From: …` and `Subject: …` lines and
the message's own text to the body. It counts as an attachment if it has a file
name or `Content-Disposition: attachment`.

**Leaves.** A part is an attachment if its disposition is `attachment`, or it
isn't `text/*`, or it has a file name and isn't `inline`. Record its name and
don't decode it. The name is `Content-Disposition`'s `filename`, or else `Content-Type`'s
`name`, with encoded words decoded. Not counted: images without an `attachment` disposition,
signatures (`…signature`) and `application/pkcs7-mime`. Text parts are trimmed
and joined with a blank line; HTML goes through section 5.

**Limits.** Body text stops at 128 KiB of UTF-8 for the index and 512 KiB for the
preview (which displays at most 200,000 characters), cut at a whole character.

**Addresses.** Split on commas outside quotes, angle brackets and parentheses.
Accept `Name <a@b>`, `a@b (Name)`, a bare address, a bare name, and group syntax
(drop the label). Unquote and decode names, collapse whitespace, and drop a name
equal to its address. The Message-ID is the first `<…>`, or the trimmed value
wrapped in brackets.

## 5. HTML to text

A fast single pass, not a DOM:

- A tag starts only with `<` or `</` followed by an ASCII letter (plus `<!` and
  `<?`). Anything else, as in `I <3 you`, is text.
- A quote opens an attribute value only right after `=`. If it never closes, the
  tag ends at its first `>`; remember that the quote character is used up so
  that scanning stays linear.
- Skip the contents of `style`, `script`, `title` and `xml` until the matching
  close tag, treating what's inside as raw text. Do *not* skip `head`: its close
  tag is optional. Skip comments.
- These become a line break, opening or closing: `br p div tr li ul ol table h1`–`h6
  blockquote pre hr section article header footer dt dd`. `td`, `th` and `img` become a
  space; other tags vanish.
- Decode numeric references and a table of common named ones. References to invisible
  characters used as padding (U+200B–200D, FEFF, 00AD, 034F, 2060) vanish;
  no-break spaces become spaces; zero and invalid code points become U+FFFD.
- Collapse runs of spaces and tabs, trim lines, and reduce runs of blank lines
  to one. CRLF counts as one line break.

## 6. The index

`~/Library/Application Support/MailTrawl/index.sqlite`, WAL, `synchronous=NORMAL`.
The directory is created with mode 0700 and the database, `-wal` and `-shm` with
0600, and existing files are tightened when opened: macOS guards Mail's folder,
but not this one.

```sql
CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT);
CREATE TABLE mailboxes(
  id INTEGER PRIMARY KEY, url TEXT NOT NULL, account_id TEXT NOT NULL,
  account_name TEXT NOT NULL, folder TEXT NOT NULL, hidden INTEGER NOT NULL DEFAULT 0);
CREATE TABLE msgs(
  id INTEGER PRIMARY KEY,            -- Mail's message row ID
  mailbox INTEGER NOT NULL, date INTEGER NOT NULL,
  read INTEGER NOT NULL, flagged INTEGER NOT NULL,
  subject TEXT NOT NULL, from_name TEXT NOT NULL, from_addr TEXT NOT NULL,
  to_text TEXT NOT NULL,             -- first 300 characters
  preview TEXT NOT NULL, message_id TEXT NOT NULL,
  has_attachments INTEGER NOT NULL,
  file_size INTEGER NOT NULL,        -- -1: no file
  file_mtime REAL NOT NULL);         -- -1: file couldn't be read, try again
CREATE INDEX msgs_date ON msgs(date);
CREATE INDEX msgs_mailbox ON msgs(mailbox);
CREATE VIRTUAL TABLE fts USING fts5(
  subj, frm, rcpt, cc, body, att,
  content='', contentless_delete=1, tokenize="unicode61 remove_diacritics 2");
```

- `fts.rowid` equals `msgs.id`. Address columns hold `name address` pairs joined
  with ` ; `; `att` holds attachment names.
- `preview` is up to 240 characters from the first 600 of the body, whitespace
  collapsed.
- `hidden` is 1 when any folder path component, lowercased, is one of: trash,
  junk, spam, deleted messages, deleted items, bin, junk e-mail, junk email.
- `meta` holds `schema` (the version, currently 4) and `excluded_accounts`
  (account IDs joined with line feeds).

**Versioning.** Opening an index with another schema version drops and recreates
everything except `meta`, so the next pass refills it. Raise the version when the
tables change *or* when the parser improves enough that indexed mail should be
read again. A separate read-only way to open the index never creates or changes
it, and fails if the file is missing or of another version.

**Connections:** one writer, one reader for searches, and one for counts and
lists, so that slow counting never delays a search. Rewrite `mailboxes` only when
it differs from what's stored.

## 7. The search language

Terms next to each other are ANDed. A field applies to one term: as in Gmail,
`subject:red slippers` is `subject:red` AND `slippers` anywhere.

```
query   = or*                       ; a stray ")" is skipped
or      = and ( ("OR" | "|") and )*
and     = ( "AND" | unary )*
unary   = "-" unary | primary       ; "-" only directly before a term
primary = "(" or ")" | quoted | field ":" ( "(" or ")" | quoted | word ) | word
```

A word runs to the next space, parenthesis or quotation mark. `|` means OR only where a term
could start: `a | b` and `a |b`, but `a|b` is one word (searched as a phrase).
`OR` and `AND` count only in capitals and only as whole words. AND binds tighter
than OR. A missing closing quote or parenthesis is implied at the end. A field
before parentheses applies to every bare term inside. Field names are
case-insensitive; a word with a colon whose prefix isn't a known field
(`https://…`, `foo:bar`) is plain text.

| Field (and synonyms) | Meaning |
| --- | --- |
| `from` (`sender`), `subject`, `body` | text in that part |
| `to` | To, Cc and Bcc |
| `cc` (`bcc`) | Cc and Bcc |
| `attachment` (`filename`) | attachment names |
| `folder` (`in`, `mailbox`, `label`) | folder path contains, ignoring the case of A to Z |
| `account` | account name contains, or ID equals |
| `after` (`since`) | from the start of the named period, inclusive |
| `before` (`until`) | before the start of the named period |
| `on`, `date` | within the period, or `a..b` through the end of `b`; either end may be missing |
| `newer_than`, `older_than` | a number and `d`, `w`, `m` or `y` back from now |
| `has:attachment` | also `attachments`, `attach` |
| `is:` | `unread`, `read`, `flagged` (`starred`), `unflagged` (`unstarred`) |

- **Dates** are `YYYY`, `YYYY-MM` or `YYYY-MM-DD`, with `-`, `/` or `.`, years
  1900 to 2100. Impossible dates such as 2024-02-31 are errors; compare the
  components after conversion, since calendars roll them over silently.
  Relative ages too large to represent are errors.
- **Text terms** match whole words (after FTS tokenising, ignoring case and
  accents); a quoted or punctuated value is a phrase. A trailing `*` on an
  unquoted word matches word beginnings. A term with no letter or digit is
  dropped.
- **Simplify** the tree: flatten nested ANDs and ORs, unwrap single children,
  cancel double negation, drop empty nodes.
- A query that comes to nothing (`from:` with no value yet, `-`) is *blank*: treat
  it like an empty field, never as a search that found nothing.
- Date nodes from relative terms remember what was typed, for section 9.

Errors carry a message for the user, for example "Can't read date "{x}" (use
YYYY, YYYY-MM or YYYY-MM-DD)", "Unknown is:{x} (try is:unread, is:read,
is:flagged)", "Can't read "{x}" (use e.g. 7d, 3w, 6m, 2y)".

**Compiling to SQL.** A subtree made only of text, AND and OR becomes one FTS5
expression used as `m.rowid IN (SELECT rowid FROM fts WHERE fts MATCH ?)`;
within an AND, merge all such children into one. Every value is a quoted FTS
phrase with inner quotes doubled, prefixed with its column (`{rcpt cc} : "x"` for
`to`), and followed by `*` for prefixes. Negation is SQL `NOT`. Folder and
account use `LIKE … ESCAPE '\'` with `%`, `_` and `\` escaped. All values are
bound parameters. Highlight terms are the text values not under a negation.

**Colouring.** A separate lexical scan marks spans in UTF-16 offsets: known field
names with their colon, operators (`OR`, `AND`, `|`, a negating `-`,
parentheses), and quoted phrases, inside which nothing is marked. It never fails.

## 8. Running a search

Results are ordered newest first, up to a limit: 1,000 in the window, 8 in quick
search, 25 by default in the CLI.

- **Hidden folders** are left out unless the user includes them or the query asks
  for a folder. `-folder:x` does not count as asking.
- **Copies** with the same Message-ID appear once, taking everything shown from
  the newest copy (of equals, one with a file). Account and folder names of all
  matching copies are listed without repeats. The result has an attachment or a
  flag if any copy does, and is unread if any copy is. Messages without an ID are
  never merged.
- **Total** is the row count when under the limit, else a count of distinct
  messages. Read hits and total in one transaction.

SQLite takes bare columns from the row with the maximum only if `max()` is the
statement's *sole* `min` or `max`, so combine the flags with `sum()`:

```sql
SELECT m.id, max(m.date * 2 + (m.file_size >= 0)), …,
       group_concat(mb.account_name, char(30)), group_concat(mb.folder, char(30)),
       m.message_id, sum(m.has_attachments), sum(m.read = 0), sum(m.flagged)
FROM msgs m JOIN mailboxes mb ON mb.id = m.mailbox
WHERE [mb.hidden = 0 AND] …
GROUP BY CASE WHEN m.message_id = '' THEN 'id:' || m.id ELSE m.message_id END
ORDER BY 2 DESC LIMIT ?
```

**Year counts** give distinct matches per local calendar year. For the year route
they set aside the query's own top-level date limits, so the whole archive's
spread stays visible; for the list's year headers they keep them. A blank query
counts everything. Messages without a date aren't counted. The archive's first year, for the
route, comes from all folders, hidden ones included.

## 9. The Fields form

A form for common searches, all ANDed: From, To, Subject, Has words, Without
(words to exclude), Folder, Account, first and last day, Has attachment, Unread,
Flagged. It is computed from the query text and writes the query text; it holds
no state of its own.

**Query to form.** Each top-level AND item must fit a field. Several terms for one
field join with spaces. `from:(a OR b)` and `to:(a OR b)` fit as `a OR b`. When a
date limit appears twice, show the tighter one. Anything else makes the query
unrepresentable, with a reason:

- `cc:`, `body:`, `attachment:` → "body: searches aren't in the Fields panel."
- negated anything but a plain word or phrase → "Excluding a field (like -from:) isn't in
  the Fields panel."
- other ORs → "OR isn't available in the Fields panel, except between addresses in
  From or To."
- groups, a second folder or account, `is:read`, `is:unflagged`, a mix of words
  and alternatives, and syntax errors have their own messages.

**Form to query.** Emit in this order: from, to, subject, words, excluded words,
folder, account, dates, `has:attachment`, `is:unread`, `is:flagged`. Several words
in a field are written `subject:(a b)`. Use the shortest date term: `date:2024`,
`date:2020..2023`, `date:2024-03`, `on:…`, `after:…`, `before:…`.

It must round-trip: a value that would read back as something else is quoted
(`OR`, `AND`, a leading `|` or `-`, a literal trailing `*`, parentheses, colons).
`"foo"bar` splits into a phrase and a word, as in the parser. `newer_than:2w` is
written back as typed until the user picks a date at that end, so editing another
field doesn't turn a moving limit into a fixed one.

Typing in the text field must not rewrite the text field, even if the form would
write the query differently.

## 10. Suggestions

Both query fields offer what can be put for the value being typed: names and addresses
for the address fields, and the answers themselves for fields that have a set of them.

### Names and addresses

While a `from:`, `sender:`, `to:`, `cc:` or `bcc:` value is typed, offer names and
addresses, up to eight.

**Source.** Mail's `addresses`, counted as sender (`messages.sender`) and as
recipient (`recipients`) over messages that aren't deleted, in indexed mailboxes
that aren't hidden. Merge addresses ignoring case; skip values without `@`; use
each address's most frequent display name, ignoring names that are just an
address. Load it after the first good pass, and again after each full pass and each change of
accounts.

Kinds of suggestion:

| Kind | Shown as | Inserts in the query | In the form |
| --- | --- | --- | --- |
| person: a name used in mail by two or more addresses | name, "Any of {n} addresses with this name" | `"Joe Smith"` | same |
| contact: a Contacts card with two or more addresses | card name, "Any of {n} addresses on their contact card" | `(a@x OR b@y)` | `a@x OR b@y` |
| address | name and address | the address | same |

A person is grouped by the names *in mail*, never by names from Contacts, because
the inserted term searches messages for that name. If a card covers exactly the
addresses of a person of the same name, only the card is offered.

**Matching** ignores case, accents and width: each typed word must begin a word of
the name or address, or the whole text must begin the address. **Ranking**:
10 × uses in the role being typed + uses in the other; ties put contacts before
people before addresses. Omit entries never used in that role, except addresses on
a contact card, which show "no mail" instead of a count.

**Contacts** (optional, off by default) adds card names and nicknames to match,
shows the card's name (or organisation) for its addresses, and groups each card's
addresses. It is only ever read. Ask for permission when the setting is turned on;
reload when Contacts changes, and when the app becomes active after having been
denied.

**Finding the term at the caret.** Take the last field name that ends at or before
the caret. A quoted value runs to its closing quote, unless that quote opens a
later phrase (a known field name lies between, or a term follows the quote
directly). An unquoted value ends at a space, parenthesis or quotation mark, but may be up to four plain
words with the caret in the last, so a full name can be typed without quotes. Offer nothing for an empty value.
In the form, the whole From or To box is the value and is replaced; offer nothing once it is a
finished quoted name or contains ` OR `.

### Fields with set answers

These are offered from the moment the colon is typed, up to eight, narrowed as you type.
Fields that take any text (`subject:`, `body:`, `attachment:`) offer nothing.

| Field | Offers | At the right |
| --- | --- | --- |
| `is:` | unread, read, flagged, unflagged | |
| `has:` | attachment | |
| `account:` | indexed accounts, by name; two of the same name once | messages |
| `folder:`, `in:`, `mailbox:`, `label:` | the folder paths of indexed accounts, hidden folders included | |
| `after:`, `since:`, `before:`, `until:`, `on:`, `date:` | dates, below | what it is |
| `newer_than:`, `older_than:` | 1d, 1w, 2w, 1m, 3m, 6m, 1y, 2y; after a number up to 999, that many d, w, m and y | "2 weeks" |

- **Dates.** With nothing or a word typed ("last m"): Today, Yesterday, This month, Last
  month, This year, Last year, each inserting its date (`2026-03-31`, `2026-03`, `2026`).
  After a figure: the archive's years that begin with it, newest first. After a year and a
  hyphen: that year's months ("March 2024"), all twelve, or up to this one. `2024-1` is January
  as it stands, so January comes first, then October to December.
- **Matching.** `is:`, `has:` and dates by their beginning. Accounts and folders if they contain
  the text, ignoring case and accents: the whole name first, then a last path part that begins
  with it, then any other part that does, then the rest, each in the Finder's order. Leave out
  names with a quotation mark, which a search can't express.
- **Part of a name.** `folder:2019` is a search for every folder with that in its name. When that
  is more than one, and none is called just that, offer what's typed first, with "Any folder with
  this in its name" ("Any account …"), so that Return doesn't narrow the search unasked.
- When what's typed is the only answer left, just as a search would match it (accents count, and
  a name with a space needs its quotes), offer nothing, so that Return searches.
- Find the value as above, but an empty one counts, unless something other than a space or a
  closing parenthesis follows the caret: whether that text is the value, nobody has said.
- An index update leaves an open list alone.
- Values with a space or parenthesis are inserted in quotes. As ever, `folder:` and `account:`
  match anywhere in the name, so `folder:INBOX` also finds a folder inside INBOX.
- The Fields panel has menus and calendars for these instead.

### Inserting

**Inserting** replaces the value's range and leaves the caret after one following
space (use a space already there). The range belongs to the query text it was
computed for: if the query has since changed other than by typing, close the list
and insert nothing.

## 11. Keeping the index current

**One pass** ("reconcile"):

1. Snapshot Mail's database; update `mailboxes`.
2. Delete indexed messages that are gone or in excluded accounts.
3. For each remaining message decide, in parallel, whether to check its file:
   always in a *full* pass; otherwise if it is new, moved, previously without a
   file, or named in the change events. If size, date and mailbox are unchanged,
   update only date, read and flagged when they differ.
4. Parse what needs it, newest first, in batches of 500: parse in parallel, write
   each batch in one transaction, report progress, and stop between batches if
   cancelled.
5. After more than 20,000 writes, run the FTS `optimize` command and truncate the
   WAL.

A message with no file is indexed from the headers in Mail's database (subject
with its prefix, sender, Message-ID). If a file exists but can't be *read*: for a
new message index the headers with modification time −1, so that the next full
pass retries; for one already indexed, keep what's there. A file that is readable
but *invalid* is indexed from headers and waits until it changes.

Reopen Mail's database when its device or inode changes, since Mail sometimes
replaces the file.

**Scheduling**, all on one serial utility-priority queue:

- At launch: a quick pass, then a full one. A full pass every 30 minutes.
- FSEvents on Mail's version directory (file events, 2 s latency). Only `.emlx`
  files and paths containing `/MailData/Envelope Index` matter, and not its `-shm`
  file, which readers touch too. If the system reports dropped events, do a full
  pass.
- Before a pass prompted by events, compare Mail's `PRAGMA data_version` (read before the
  previous good pass) and skip if nothing was committed and no message file is
  known to have changed. The number means something only within one connection: a database
  that was reopened counts as changed. A pass that was *asked for* always runs.
- Asking for a pass also shortens the wait of one already queued.
- Requests during a pass merge into the next, and requests while one is queued merge into
  it; if that turns a quick pass nobody asked for into a full one, its gap must be worked out
  again. The gap between passes is at least
  5 s. For passes nobody asked for it is ten times the duration of the last pass
  of that kind (quick or full), at most 60 s.
- A pass replaced in the queue may already have begun when it is called off: number them, and
  let only the latest take the pending work.
- A failed pass keeps its work and retries after 10, 20, 40, then 60 s, on a fresh
  connection to Mail's database.
- Stopping is final and cancels between batches.

Status is one of starting, scanning (quick or full), indexing (done, total), idle,
or failed (message), with the message count and the time of the last update.

**Accounts** are indexed unless excluded, so accounts added later are included. A
change of choice counts at once, is saved immediately even during a long pass
(on its own queue), and prompts a pass. Changing one account must not disturb the
exclusion of another that Mail doesn't list at the moment.

Reference points on an Apple silicon Mac with 276,000 messages: first index about
two minutes, index about 625 MB, common searches tens of milliseconds, and next
to no CPU when idle.

## 12. App behaviour

**Access states:** checking; granted; needs Full Disk Access; no Mail data. While
blocked, work out the state again every 2 s and show the current reason; on
success start by itself. `startupError` covers an index that can't be opened.

**Searching.** Each query change cancels the running search (including its SQL) and
starts another after 150 ms; Return, a change of the hidden-folders setting, and
index updates search at once, as does every 5,000 messages while indexing.

- Keep the previous results on screen until the new ones arrive. When the query
  can't be read, keep them and show the error beside them.
- Track which query the results shown belong to. Earlier rows keep their own count and time
  until the new results arrive. With no rows, "No messages match" and a count appear only for
  the query as it stands; until then say "Searching…". Quick search does the same.
- Then count years at lower priority. If counts lag results by 300 ms, show the
  old ones as stale.
- After an update keep the selection if the message is still listed, and re-read
  its preview quietly: replace it only if it changed, with no flash.
- An SQLite FTS error reads "MailTrawl can't search for that exact text."

**Selection and opening.** Opening the same message twice within 0.5 s counts once.
Without a Message-ID, beep; "Open in Mail" and "Copy Link" are disabled. Copy Link puts the `message:` URL on the clipboard.

**Hover.** Rows that appear under a resting pointer must not become selected: a row
takes the highlight only if the pointer has moved since it was last looked at, which is at every
hover report and whenever the rows are replaced.

**Saved preferences** (user defaults): `showFields` (off), `splitFraction` (0.6),
`includeHidden` (off), `useContacts` (off), `quickSearchEnabled` (on),
`hotKeyTarget` (`quickSearch` or `fullWindow`), `shortcut` (a dictionary of `keyCode`, a virtual
key code, and `modifiers`, Carbon flags; ⌃⌘M if missing or not allowed), `showInDock` (off).

**Lifecycle.** A menu bar app, with no Dock icon unless Settings asks for one. Closing the window
leaves it running. Opening it again from Finder shows the window. If macOS started it at
login, show no window: check in `applicationDidFinishLaunching` that the current
Apple event is `kAEOpenApplication` with `keyAELaunchedAsLogInItem` (it isn't
available earlier), and close the window whichever of the two appears first.

**Dock and app switcher.** macOS puts an app in both or in neither, so there is one setting: the
activation policy is `.regular` with it and `.accessory` without, changed at once and at launch.
`LSUIElement` stays, so that no icon flashes up when it is off. With it on, coming to the front
without a window, as from the app switcher (⌘Tab), opens the main window; but not in the first
5 s after a login launch, when macOS may bring it forward by itself.

**Development flags** (launch arguments, optional): `-MailTrawlInitialQuery q`,
`-MailTrawlSelectFirst YES`, `-MailTrawlFocusResults YES`, `-MailTrawlTypeQuery q`,
`-MailTrawlTypeFrom text`, `-MailTrawlTestContact 'Name|nick|a@x,b@y'`, `-MailTrawlShowQuick YES`,
`-MailTrawlQuickQuery q`, `-MailTrawlShowHelp YES`, `-MailTrawlShowSettings YES`,
`-MailTrawlAppearance dark|light`, `-MailTrawlDeactivate YES`.

## 13. The main window

### Visual system

The idea is a Swiss railway departure board: strict tabular columns, one red line,
black on white, hairlines instead of boxes. `DESIGN.md` has the full rules; these
are the essentials. The system font throughout; figures in columns, counts and the
year route monospaced-digit.

| Token | Light | Dark | Use |
| --- | --- | --- | --- |
| signal | `#D5001C` | `#D5001C` | band, year route, primary button, progress, query operators |
| ground | `#FFFFFF` | `#121314` | window, fields, preview |
| ink | `#141414` | `#EDEEEF` | text; fill of the selected row |
| on-ink | `#FFFFFF` | `#121314` | text on a selected row (secondary at 72%) |
| slate | `#5B636B` | `#9BA3AB` | secondary text, field names in the query |
| panel | `#F4F5F6` | `#1C1E20` | Fields panel |
| rule | `#E3E5E8` | `#2E3134` | hairlines |
| heavy rule | `#141414` | `#E8E8E8` | under year headers |
| track | `#C9CED3` | `#44494E` | inactive route |
| control | `#2E3338` | `#8C949C` | tint of ordinary controls |
| mark | `#FFE14D` | `#7A6200` | search-term highlight |
| warning | `#B25E00` | `#FFB340` | problems |

Red never means an error, and problems are always amber. Selection is an ink bar,
not a tint. Labels are 10.5 pt semibold capitals with 0.6 pt tracking.

**Columns:** inset 24, Date 64, From 180, Folder 132, gaps 14, all in points. The
results, Fields panel and preview line up with these edges; the query field and status bar are
inset 14, the year route 16 and the blank-query page 40.

**Window:** titled "MailTrawl", hidden title bar, opens at 1280 × 800, minimum
860 × 520. From top to bottom:

### Search band

Signal red. A 30 pt row leaves 70 pt for the traffic lights, then the name in 13 pt
bold white, then at the right a "Fields" button and a "?" button (22 × 20 pt
minimum, 5 pt corners, 1 pt white outline at 85%; inverted when on). The row
drags the window (`WindowDragGesture`, macOS 15 and later). Below, 4 pt down and 14 pt in from each side, the query field:
40 pt tall, 8 pt corners, ground fill, a soft shadow (18% black, radius 1.5, y 1),
magnifier, 20 pt text, a fixed 18 pt slot for a spinner, and a clear button. 14 pt
of red below. Placeholder: "Search mail — from:sean subject:"red slippers"
after:2020".

The field is an `NSTextField`, since SwiftUI's can't colour ranges: field names
slate, operators bold red, the rest ink. Colouring changes attributes only and
waits while an input method is composing. Text put in by code goes through
`shouldChangeText`, `textStorage` and `didChangeText`, so that undo steps over it.

| Key in the query field | Action |
| --- | --- |
| Return | accept the suggestion, else search now |
| Tab | accept the suggestion, else move on |
| ↓ | next suggestion, else move to the results |
| ↑ | previous suggestion |
| ← → | close suggestions and move the caret |
| Esc | close suggestions, else clear the search |

⌘F and ⌘L return to the field from anywhere. ⌥⌘F toggles Fields.

"?" opens a 540 pt wide popover, "Search syntax", with a two-column table of the
language and a closing note. Give it a fixed width so its height is measured
correctly.

### Suggestion list

440 pt wide, floating: 53 pt from the window's left edge and 6 pt under the query
field, or on the From column 4 pt under the form's From or To field. 6 pt corners,
hairline, shadow (20% black, radius 10, y 4). Two-line rows for names and addresses, with
the count at the right; one-line rows for set answers, 13 pt medium, with their note or count
at the right in 11.5 pt slate; then "↑↓ choose · Return insert · Esc close". Moving through it doesn't
change the query until one is accepted. It closes when its field loses focus, after
0.3 s so that a click on a row lands first.

### Fields panel

Optional; fades over 150 ms. Panel ground, 12 pt vertical padding, 24 pt rows 8 pt
apart, in three groups: From, To, Without, starting on the Date edge with fields on
the From edge; Subject, Has words, Dates on the Subject edge; Folder, Account and
the check boxes on the preview's text edge. Prompts: "name or address", "words to
exclude", "words in the subject", "anywhere in the message". Menus list what indexed accounts have. They start
with "Any folder" and "Any account", and keep a value typed in the query that isn't in the
list.

Each date has a check box, a value ("any start" and "today" when off) and a popover
with a graphical calendar, a date field and "Clear". Turning on the first date
defaults to a year ago, the last to today. The three check boxes sit in one row,
giving up their label indent and then wrapping to two rows as space shrinks.

When the query doesn't fit, the fields are disabled at 45% opacity under a notice
with the reason, "Keep editing the search above, or start over." and "Clear Search".

### Year route

66 pt tall. "YEARS" at the left; "All years" at the right, a link when a range is
set. One station per year from the first with mail (1980 or later) to this year,
evenly spaced on a 2 pt track. A station is a ring 6 pt across with no matches,
otherwise 8 + 11 × √(count ÷ largest count). Above it the count in compact notation,
below it the year (every second or third when closer than 44 or 30 pt, always the
last). The searched range is red, 5 pt thick, or 3 pt when it is every year.

- Click a year to search it, drag for a range, click the only selected year to
  clear. This writes the form's dates, and so the query.
- With keyboard focus: ← → step a year (from a range, to the single year next to it), with Shift widen the range, Esc clears.
  With nothing selected, start at the newest year; stop at the archive's ends.
- VoiceOver sees one slider, "Years searched", with the same actions and a value
  such as "2019 to 2021, 1,204 matches".
- Stale counts are at 40% opacity with grey rings. When the form can't show the
  query, the route is grey and disabled.

### Results and preview

A list and a preview, split at 60%, draggable from 30% to 80%; list at least
460 pt, preview at least 340 pt.

**Columns:** Date, From, Subject, Folder. Under a list width of 720 pt the folder
moves under the sender and the heading becomes "From · Folder".

**Year headers** stick to the top: 33 pt tall, year in 15 pt bold, "{n} messages" in
11 pt, a heavy rule below. When the list is cut off, the count comes from year
counts that respect the query's dates; otherwise from the rows shown.

**Rows** have two lines, 6 pt of vertical padding and a hairline: day and month ("05 Mar",
in the Mac's own order, 13 pt bold) over time (10.5 pt); sender (13 pt, semibold with a 6 pt dot when unread); subject
(13 pt medium, semibold when unread, "(no subject)" if empty) after an orange flag
and a paperclip where they apply, over the preview (12 pt slate); folder (11 pt,
truncated in the middle). Matched terms of two or more characters are highlighted
in subject and preview, ignoring case and accents. Decode HTML character references
(`&#x27;`) in senders, subjects and previews when showing them.

After 1,000 rows: "Showing the newest {n} of {total} matches. Narrow the search to
see older ones."

Click selects; double-click or Return opens in Mail; ↑ ↓ move; ↑ from the first row
returns to the query field. A context menu has "Open in Mail" and "Copy Message
Link". A row selected with the keyboard must come to rest clear of the sticky header.

**Preview:** the subject in 20 pt bold; a grid of From, To, Cc, Date, Folder
("{account} · {folder}") and Files; "Open in Mail" (⌘O, red) and "Copy Link"; a rule;
then the text in 13.5 pt, at most 560 pt wide, selectable, with highlights, and with
`[text](https://…)` shown as a link. Other states: "Select a message to see it here.
Return or double-click opens it in Mail."; "Mail hasn't downloaded this message's
text yet. Open it in Mail to download it."; "This message is no longer in Mail.";
"This message couldn't be read."; "(This message has no text.)".

**Blank query:** "Search {n} messages", "Type in the red band, or open Fields. Results
open in Mail.", a line about the year route, four clickable example queries with
descriptions, and the welcome artwork beside or below them.

**No results:** "No messages match", the query, "To widen the search:" with "Search
All Years" (if years are limited) and "Include Trash & Junk" (if hidden), advice to
use fewer words or `*`, and a note if some accounts aren't indexed. For an
unreadable query with nothing to keep on screen: "MailTrawl can't read that search"
and the reason.

### Status bar

26 pt, 11.5 pt text. Left: "Starting…", "Checking Mail for changes…", "Verifying every
message against Mail… results are usable now", "Indexing {done} of {total}" with a red
bar, "{n} messages indexed · up to date", or the failure in amber. Right: "Trash & Junk
hidden", a link that includes them; then "{n} messages · newest 1,000 shown · {t} ms",
or the query's error beside results that were kept.

### Blocked screens

**Full Disk Access.** The app icon at 64 pt, "MailTrawl needs Full Disk Access" in
26 pt bold, a short explanation that ends "MailTrawl only reads that folder; it never
changes your mail.", and three numbered steps: "Open Full Disk Access in System
Settings" (button "Open System Settings", which opens
`x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles`,
or the older `com.apple.preference.security` form); "Turn on MailTrawl in the list"
(button "Show MailTrawl in Finder"); "Come back to MailTrawl" ("Waiting for access…",
button "Quit and Reopen").

**No mail:** "MailTrawl couldn't find Mail's messages", with advice to set up an account
in Mail; it continues by itself.

### Menus

Beyond the standard ones: "Show Search Fields" / "Hide Search Fields" (⌥⌘F), "Include
Trash & Junk", a "Message" menu with "Open in Mail" (⌘O) and "Copy Message Link" (⇧⌘C),
and "Re-check All Messages". No New Window.

## 14. Quick search, menu bar and shortcut

**Shortcut:** ⌃⌘M unless changed in Settings, system-wide, through Carbon's `RegisterEventHotKey`, which needs no
extra permission. Register it as exclusive; macOS then reports another app's
exclusive claim (shown in Settings), but not a shared one. It toggles quick search,
or, by preference, shows and hides the full window.

**Changing it.** Clicking the shortcut in Settings records the next keys pressed there.

- Let go of the current shortcut while recording, so that its keys can be pressed too.
- Esc by itself, clicking the button again, or any window losing the keyboard ends it without a
  change. The current shortcut then works again.
- The keys must include ⌃ or ⌥, or be ⇧⌘ and a key, or be a function key with or without
  modifiers. Otherwise say why and keep recording: ⌘ and a key would take Copy or the like from
  every app. Caps Lock and fn don't count.
- If macOS refuses the new keys, keep the old shortcut working, and say why.
- Keep the key's place on the keyboard (its key code). Show what it types on the current layout,
  as menus do: "⌃⌥⇧⌘M", "⌥Space", "F5", "⌃Keypad 1". A layout without Latin letters gives the
  letters its shortcuts go by.
- Keys that macOS or another app has already claimed may never reach the recorder.

**Panel:** a borderless, non-activating `NSPanel` that can become key, so the app in
front stays in front. Floating level, on all Spaces and over full-screen apps, 680 pt
wide, 12 pt corners, system shadow, centred on the pointer's screen with its top 18%
of the visible height down. It grows downward from a fixed top edge.

- A 64 pt red band with the trawler silhouette and a 40 pt query field, "Search mail".
- Up to eight 52 pt rows: sender (13 pt, bold when unread) and date; then subject
  (12.5 pt). The date is a time today, "Dec 14" this year, "Dec 14, 2021" before.
- While suggestions are open, their rows in place of the results: 44 pt for names and addresses,
  30 pt for set answers.
- A 30 pt footer (the suggestion list has its own hint there): count, "↩ Open in Mail", "⌘↩ Show all in MailTrawl". An error replaces
  the count while older results stay. With none to keep, the error stands alone in amber, or
  "No messages match."

It has its own query and never disturbs the window's. It uses the same language,
hidden-folders setting and suggestions, and searches 120 ms after typing.

| Key | Action |
| --- | --- |
| Return, Tab | insert the highlighted suggestion; Return otherwise opens the selected message and closes |
| ⌘Return | carry the query to the main window, at any time; with nothing typed, just show the window |
| ↑ ↓ | move through suggestions or results |
| Esc | close suggestions, else the panel; so does a click elsewhere |

- Return before this query's results are in must wait for them and open the first,
  never an older query's result. Editing the query or closing the panel calls that
  off. If the search fails, beep.
- Reopening keeps the query, searches again and selects the first result. An index update
  while open also searches again, and keeps the selected message if it is still listed.

**Menu bar icon:** a template image, 23 × 18 pt, drawn as vectors: a trawler with a
wheelhouse, flag, boom and an envelope in its net. Menu: "Quick Search", "Open
MailTrawl", a status line, "Settings…" (⌘,), "Quit MailTrawl" (⌘Q). Show the
shortcut next to whichever item it triggers, except for keypad keys, which menus can't tell apart.

## 15. Settings

A grouped form, 520 pt wide. It is as tall as its contents, or as its screen has room for
between the menu bar and the Dock; then it scrolls, and flashes its scroll bar on opening.
Follow the window to another screen, and changes to the screen. If growing would put its
bottom edge below the screen, move it up.

- **Accounts to index:** a switch per account with "{n} messages" or "not indexed", and
  a footer saying that turning one off removes its messages from the index, not from
  Mail.
- **Results:** "Include Trash, Junk and Spam folders".
- **Name and address suggestions:** "Also use Contacts", then its state: waiting, reading,
  "{n} contacts have email addresses; {m} appear in your mail.", failed, or denied with a
  button to System Settings.
- **Menu bar:** "⌃⌘M opens MailTrawl from any app"; "Shortcut", a button showing the keys, which
  records new ones (section 14), with "Use ⌃⌘M" beside it once they differ; any conflict; "⌃⌘M
  opens" Quick search or Full window. The first and last name the current shortcut, and all but the
  first are disabled while it is off. Then "Show MailTrawl in the Dock and app switcher" and
  "Open MailTrawl at login" (`SMAppService.mainApp`), with a button to
  Login Items if macOS wants approval.
- **Index:** location, number of messages, "Re-check All Messages".
- **Version**, last and without a heading: the version as section 16 describes it,
  selectable. "About MailTrawl" in the application menu shows the same.

## 16. Command-line tool, build and signing

`mailtrawl-cli [--index PATH] <command>`; the terminal needs Full Disk Access for the
commands that read Mail.

| Command | Does |
| --- | --- |
| `index [--full]`, `watch` | one pass, or keep going |
| `search QUERY [--limit N] [--all-folders]` | prints the parsed query, SQL, hits, total and time |
| `accounts`, `include ID…`, `exclude ID…` | list and choose accounts |
| `stats`, `suggest TEXT [--to]`, `parse FILE` | inspect the index, suggestions, one message |

`search`, `stats`, `accounts` and `suggest` open the index read-only and fail if it is
missing or another version's. `include` and `exclude` refuse another version's and unknown IDs,
and only save the choice, for the next `index`. `index` and `watch` rebuild another version's.
Errors go to standard error, with exit status 1.

**`scripts/build-app.sh`** builds a release, assembles `build/MailTrawl.app` (bundle ID
`local.mailtrawl.MailTrawl`, `LSUIElement`, minimum system 14.0,
`NSContactsUsageDescription`), makes the icon, copies the welcome artwork, signs with the
hardened runtime and the `com.apple.security.personal-information.addressbook`
entitlement, and re-registers with Launch Services so Finder shows a new icon.
`--install` also copies it to `/Applications`; `--zip` also makes
`build/MailTrawl-<version>.zip`, and unpacks it again to check its signature. It builds for the Mac's own processor, or for each of `ARCHS` and
joins them.

**Version.** `version.txt` has the last release's number. With `RELEASE=1`, which only the
release workflow and its rehearsal in CI set, the app shows just that: `0.1.0`. Any other
build shows that it isn't the release: `0.1.0-dev (a2d0c94)`, with the commit, or
`0.1.0-dev (a2d0c94, modified)` when files aren't committed; its zip is
`MailTrawl-0.1.0-dev.zip`. `scripts/version.sh` works it out. It goes into `Info.plist` as
`MailTrawlVersion`; the two standard keys hold the plain number, as macOS expects.

**Releases.** Release Please keeps a pull request with the next version, worked out from the
Conventional Commits on `main`, and its changelog. Merging it tags `v<version>` and starts a
draft release; a workflow builds the app for Apple silicon and Intel, attaches the zip and
publishes. Released apps are signed ad hoc and not notarized. CI and the rules for `main` are
described in `AGENTS.md`.

**Icon.** macOS 26 frames icons that aren't full-bleed, so a script scales the supplied
artwork by 1.2 about its centre over its own background colour. Never alter the original.

**Signing.** An ad-hoc signature changes with every build, and macOS then forgets Full
Disk Access. `scripts/make-signing-cert.sh` makes a self-signed "MailTrawl Local Signing"
certificate and trusts it for code signing; the build uses it when present, and
`SIGN_IDENTITY` overrides it. If an earlier run stopped before the trust step, finish that
rather than import a second certificate.

**Artwork** is an input, not something to regenerate: `Branding/AppIcon/icon-1024.png` (a
red trawler hauling a net of envelopes) and `Branding/MailTrawlWelcome.png` (the same
scene, transparent, 1536 × 1024). Without them, use placeholders and say so.

## 17. Pitfalls

Each of these was a real bug, or nearly one.

**Mail and indexing**
- A missing Envelope Index and a forbidden one need different advice.
- Mail replaces its database file; an open connection keeps reading the deleted one.
- Your own reads touch `-shm`. Reacting to it makes the indexer wake itself forever.
- FSEvents drops events exactly when most is changing.
- Read `data_version` before a pass, not after, or a commit during it is missed.

**Parsing**
- Newsletters often have an empty plain part; invitations end with calendar data.
- One strict decode failure must not turn a whole message into mojibake.
- In Swift "\r\n" is a single `Character`, equal to neither "\r" nor "\n".
- Calendars turn February 31 into March without complaint.

**SQLite**
- A second `min()` or `max()` makes bare columns come from arbitrary rows.
- Cancelling a Swift task doesn't stop a running statement.

**Interface**
- Assigning an `NSTextView`'s `string` leaves undo pointing outside the text, and ⌘Z can
  crash.
- Recolouring during input-method composition breaks Japanese, Chinese and dead keys.
- `ScrollViewReader.scrollTo` ignores pinned headers. Extra padding on the row doesn't
  help; measure the row after scrolling and scroll again with an anchor of
  header ÷ (list height − row height).
- SwiftUI reports hovering for rows that appear under a resting pointer.
- `currentAppleEvent` is nil in `applicationWillFinishLaunching`.
- A list of suggestions holds a text range; anything that rewrites the text invalidates it.

**Working on it**
- Run only the signed app bundle. The bare executable has no Full Disk Access and opens a
  second window that asks for it.
- The index and any screenshot of the app contain private mail. Never commit or share them.

## 18. Tests and acceptance

Tests must use made-up mail in temporary folders, never the real store. Build a fake Mail
folder with its own small Envelope Index and `.emlx` files; hand file events to the service
directly; give models their index, URL opener, message reader and pointer position from
outside. Wait on conditions with a generous deadline, never for a fixed time. One test that
needs real FSEvents runs only with `MAILTRAWL_LIVE_TESTS=1`. For a fix, check that its test
fails without it.

Automated tests should cover every rule in sections 4 to 11, plus, in the app: Return before
results arrive, closing the panel with one pending, refresh keeping the selection, stale
results and counts, blocked states following one another, inserting suggestions, and undo
across inserted text.

Check by hand in the built app:

1. Without Full Disk Access it explains itself, and continues within seconds once granted.
2. On first run recent mail is searchable before indexing ends, and progress shows.
3. New mail, a read message and a deleted one are reflected within seconds of Mail
   showing them.
4. `subject:red slippers`, `subject:(red slippers)` and `subject:"red slippers"` differ as
   described.
5. Editing a field changes the query and the reverse, including `from:(a OR b)`; `-from:x`
   disables the panel with a reason.
6. With 1,000 results, ↓ and ↑ never leave the selected row under a year header.
7. ⌃⌘M from a full-screen app, a query and Return at once open the right message.
8. At 860 pt wide nothing overlaps or runs off, in Light and Dark Mode.
9. With VoiceOver, every control has a name and the year route can be adjusted.
10. After a login with "Open MailTrawl at login" on, the menu bar icon appears, and the Dock icon
    if Settings asks for it, but no window.
11. Idle for a minute, it uses almost no CPU.

## 19. More wording

Texts not given above.

**Example queries** on the blank page, with their descriptions, above them "The line above is
your archive by year. Click a year to search it, or drag across years for a range.":

| Query | Description |
| --- | --- |
| `from:amazon subject:order after:2024` | orders from Amazon since 2024 |
| `"red slippers" has:attachment` | an exact phrase, with attachments |
| `subject:(budget OR forecast) folder:Archive` | either word in subjects, one folder |
| `to:jeff is:unread newer_than:2w` | unread mail to Jeff, last two weeks |

**Search syntax** popover:

| Query | Description |
| --- | --- |
| `red slippers` | both words, anywhere in the message |
| `"red slippers"` | exact phrase |
| `subject:slippers` | word in the subject |
| `subject:"red slippers"` | phrase in the subject |
| `subject:(red slippers)` | both words in the subject |
| `from:"Sean Lee"` | by name: any of that person's addresses |
| `from:sean@example.com` | that one address |
| `to:jeff  cc:bob` | recipients (to: includes cc) |
| `body:invoice  attachment:pdf` | body text; attachment file names |
| `invoic*` | words starting with “invoic” |
| `a OR b   a \| b` | either one |
| `-word  -from:amazon` | exclude |
| `( … )` | grouping |
| `folder:2024  in:Archive` | folder path contains |
| `account:iCloud` | account name contains |
| `after:2020-03  before:2021` | on/after, before (YYYY, YYYY-MM, YYYY-MM-DD) |
| `date:2019  date:2019..2021` | within a year, month, day or range |
| `newer_than:2w  older_than:1y` | relative: d, w, m, y |
| `has:attachment` | has attachments |
| `is:unread  is:read  is:flagged` | status |

"Terms are combined with AND. As you type a value, MailTrawl suggests people,
accounts, folders, dates and statuses. Open a result with a double-click or Return."

**Why the Fields panel can't show a query**, besides those in section 9:

- "Grouped terms aren't available in the Fields panel."
- "The Fields panel holds one folder at a time.", and the same for "one account"
- "From holds one list of alternatives at a time.", and "To …"
- "From holds either words or a list of alternatives (a OR b), not both.", and "To …"
- "is:read isn't in the Fields panel (it has Unread only)."
- "is:unflagged isn't in the Fields panel."

**Menu bar status line:** "Needs Full Disk Access", "No Mail data found", "Starting…",
"{n} messages · checking Mail", "Indexing {done} of {total}", "{n} messages · up to date",
"Indexing stopped (see the window)".

**Quick search:** "↑↓ choose · Return or Tab insert · Esc close"; "MailTrawl is still
starting."; "MailTrawl can't search for that."

**Problems starting:** "MailTrawl can't start", over "MailTrawl couldn't open its index: {error}".

**Settings:**

- Accounts: "Turning an account off removes its messages from MailTrawl's index (Mail is not
  affected). Accounts added to Mail later are indexed automatically."
- Suggestions: "Suggestions come from the mail you already have. With Contacts on, they also
  match the names and nicknames on your contact cards, and offer each card's addresses as one
  choice. MailTrawl only reads Contacts."
- Contacts states: "Waiting for you to allow access to Contacts…", "Reading Contacts…",
  "Couldn't read Contacts: {error}", "MailTrawl isn't allowed to read Contacts. Allow it in System
  Settings › Privacy & Security › Contacts."
- Menu bar: "MailTrawl lives in the menu bar. Closing its window leaves it running, so the index
  stays current; quit from the menu bar icon. Quick search is a small panel over the app you're
  in: type, then Return opens the message in Mail."
- Shortcut button: "Press the new keys, or Esc" while recording. Keys that won't do: "Hold down ⌃,
  ⌥ or ⌘ as well, or use a function key." or "Add ⌃, ⌥ or ⇧. With ⌘ alone, other apps would lose a
  shortcut of their own."
- Shortcut: "⌃⌘M isn't available: {reason}", naming the keys asked for, where the reason is "Another app is already using
  this shortcut." or "macOS refused the shortcut (error {n})."
- Login: "Allow MailTrawl in System Settings › General › Login Items.", "Couldn't change the login
  item: {error}"
