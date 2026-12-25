# Product

<!-- impeccable:product-schema 1 -->

## Platform

macos

Native macOS app (SwiftUI, macOS 14+). Not one of Impeccable's listed platform values; Apple's Human Interface Guidelines for macOS govern structure, controls, and interaction.

## Users

Primary user: the author, a long-time Mail.app user with a very large IMAP archive (hundreds of thousands of messages across several accounts and many folders) who finds Mail's built-in search inadequate. Built for the author first, but it must be shareable with colleagues or friends later without rework.

Two equally important situations:
- **Quick lookup:** summon MailTrawl, type a query, confirm the right message, open it in Mail, leave. Keyboard-first, seconds long, many times a day.
- **Deep digging:** a longer session hunting through years of mail, refining the query, scanning many results.

## Product Purpose

MailTrawl is a better search front end for the mail people already keep in Mail.app. It does not replace Mail: Mail stays where messages are read, answered, and filed. Success is finding a specific old message in seconds with a query as simple as Gmail's, and trusting that the results are complete and current.

## Positioning

MailTrawl indexes Mail.app's own local store (read-only) instead of making a second copy over IMAP: no credentials, no second sync, and every result opens directly in Mail. It stays current as Mail syncs and catches up at launch on changes made while it was closed.

## Operating Context

- Lives in the menu bar, with no Dock icon unless Settings asks for one, which also puts it in the app switcher (⌘Tab). Closing the window leaves it running so the index stays current. It can open at login, and then starts without a window.
- Runs alongside Mail.app; opening a result hands off to Mail via the message's Message-ID.
- Requires Full Disk Access to read `~/Library/Mail`. Without it MailTrawl can do nothing, so the blocked state must say exactly what to do and open the right System Settings pane.
- First full index of ~275k messages takes about 2 minutes; afterwards updates are incremental. Indexing progress and freshness should be visible but quiet.

## Capabilities and Constraints

- **Search language (primary):** one Gmail-style text field. Field terms (`from:`, `to:`, `cc:`, `subject:`, `body:`, `attachment:`, `folder:`/`in:`, `account:`), phrases, `subject:(a b)`, prefixes (`word*`), `OR`, `-` negation, grouping, dates (`after:`, `before:`, `on:`, `date:a..b`, `newer_than:`, `older_than:`), `has:attachment`, `is:unread/read/flagged`. `subject:red slippers` means subject:red AND slippers anywhere (Gmail semantics).
- **Structured search panel (secondary, optional):** a toggleable form for the common fields (from, to, subject, has words, doesn't have, folder, account, date range with calendar pickers, has attachment, unread, flagged), all implicitly ANDed. No UI for building boolean logic.
- **Two-way sync:** edits in the text field are reflected live in the panel and vice versa. When the text query cannot be represented in the panel, the panel's fields are disabled and it says why.
- **Results:** sender, subject with a short preview, folder(s), date; copies of one message in several folders appear once. Trash/Junk/Spam excluded unless asked for.
- **Quick search:** ⌃⌘M from any app opens a small panel over it, with its own query and the top results. Return opens the message in Mail, ⌘Return carries the search to the full window, Esc closes it. The shortcut can be changed, open the full window instead, or be turned off. This is the quick-lookup path; the window is for deep digging.
- **Address suggestions:** while a `from:`, `to:`, `cc:` or `bcc:` value is typed (and in the panel's From and To fields), names and addresses are offered from the mail already in Mail, most-used first. macOS Contacts is an optional extra source, off by default and only ever read.
- **Set answers:** `is:`, `has:`, `account:`, `folder:` and the date fields list their answers as soon as the colon is typed, so nobody has to remember the words or the date format.
- **Preview pane:** selecting a result shows the message's text inside MailTrawl so the user can confirm it before opening it in Mail.
- **Accounts:** the user chooses which Mail accounts are indexed; accounts added later are indexed by default.
- Mail's on-disk format is private to Apple and may change between macOS versions.

## Brand Commitments

- Name: **MailTrawl**. Brand artwork is supplied by the user in `Branding/` (red edition): the app icon (a red trawler hauling a net of envelopes on a dark-red tile; the build derives a full-bleed version for macOS 26) and `MailTrawlWelcome.png`, a transparent illustration of the same scene shown beside the examples on the empty search screen only. The artwork is the user's; don't redraw or restyle it.

## Evidence on Hand

- A real index of the author's mail exists locally, so screenshots and checks can use real data. That data is private: never publish it or put it in shared artifacts.
- No users other than the author yet; no testimonials, benchmarks, or distribution claims exist.

## Product Principles

1. **Mail stays home.** MailTrawl finds; Mail reads, replies, and files. Never duplicate Mail's job beyond what confirming a result needs.
2. **The text field is the product.** Everything the panel can express, the text field can express; the panel is a teaching and convenience layer over it, never a different model.
3. **Fast and keyboard-first.** A lookup from summon to open should never need the mouse.
4. **Never surprise about completeness.** Indexing state, excluded folders, and excluded accounts are always discoverable, so a missing result can be explained.
5. **Read-only, visibly.** MailTrawl never modifies Mail's data, and its permission requests explain exactly why they are needed.

## Accessibility & Inclusion

Follow macOS conventions: the system font, full keyboard navigation, VoiceOver labels on icon-only controls, and correct appearance in Light and Dark Mode and with Increase Contrast.
