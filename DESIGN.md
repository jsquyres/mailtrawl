---
name: MailTrawl
description: A departure-board search front end for the mail Mail.app already keeps.
colors:
  signal: "#D5001C"
  on-band: "#FFFFFF"
  ground: "#FFFFFF"
  ground-dark: "#121314"
  ink: "#141414"
  ink-dark: "#EDEEEF"
  on-ink: "#FFFFFF"
  on-ink-dark: "#121314"
  slate: "#5B636B"
  slate-dark: "#9BA3AB"
  panel: "#F4F5F6"
  panel-dark: "#1C1E20"
  rule: "#E3E5E8"
  rule-dark: "#2E3134"
  heavy-rule: "#141414"
  heavy-rule-dark: "#E8E8E8"
  track: "#C9CED3"
  track-dark: "#44494E"
  control: "#2E3338"
  control-dark: "#8C949C"
  mark: "#FFE14D"
  mark-dark: "#7A6200"
  warning: "#B25E00"
  warning-dark: "#FFB340"
typography:
  display:
    fontFamily: "SF Pro, -apple-system, system-ui"
    fontSize: "26pt"
    fontWeight: 700
  headline:
    fontFamily: "SF Pro, -apple-system, system-ui"
    fontSize: "22pt"
    fontWeight: 700
  query:
    fontFamily: "SF Pro, -apple-system, system-ui"
    fontSize: "20pt"
    fontWeight: 400
  title:
    fontFamily: "SF Pro, -apple-system, system-ui"
    fontSize: "20pt"
    fontWeight: 700
  year:
    fontFamily: "SF Pro, -apple-system, system-ui"
    fontSize: "15pt"
    fontWeight: 700
    fontFeature: "tnum"
  reading:
    fontFamily: "SF Pro, -apple-system, system-ui"
    fontSize: "13.5pt"
    fontWeight: 400
  body:
    fontFamily: "SF Pro, -apple-system, system-ui"
    fontSize: "13pt"
    fontWeight: 400
  body-strong:
    fontFamily: "SF Pro, -apple-system, system-ui"
    fontSize: "13pt"
    fontWeight: 600
  date:
    fontFamily: "SF Pro, -apple-system, system-ui"
    fontSize: "13pt"
    fontWeight: 700
    fontFeature: "tnum"
  snippet:
    fontFamily: "SF Pro, -apple-system, system-ui"
    fontSize: "12pt"
    fontWeight: 400
  caption:
    fontFamily: "SF Pro, -apple-system, system-ui"
    fontSize: "11.5pt"
    fontWeight: 400
    fontFeature: "tnum"
  label:
    fontFamily: "SF Pro, -apple-system, system-ui"
    fontSize: "10.5pt"
    fontWeight: 600
    letterSpacing: "0.6pt"
  mono:
    fontFamily: "SF Mono, ui-monospace, Menlo"
    fontSize: "13pt"
    fontWeight: 500
  wordmark:
    fontFamily: "SF Pro, -apple-system, system-ui"
    fontSize: "13pt"
    fontWeight: 700
rounded:
  xs: "5pt"
  sm: "6pt"
  md: "8pt"
  lg: "12pt"
spacing:
  hair: "1pt"
  xs: "4pt"
  sm: "6pt"
  md: "8pt"
  lg: "12pt"
  gap: "14pt"
  inset: "24pt"
  page: "40pt"
  col-date: "64pt"
  col-from: "180pt"
  col-folder: "132pt"
components:
  search-band:
    backgroundColor: "{colors.signal}"
    textColor: "{colors.on-band}"
    padding: "4pt 14pt 14pt"
  band-button:
    textColor: "{colors.on-band}"
    typography: "{typography.label}"
    rounded: "{rounded.xs}"
    padding: "0 9pt"
    height: "20pt"
  band-button-on:
    backgroundColor: "{colors.on-band}"
    textColor: "{colors.signal}"
    rounded: "{rounded.xs}"
  query-field:
    backgroundColor: "{colors.ground}"
    textColor: "{colors.ink}"
    typography: "{typography.query}"
    rounded: "{rounded.md}"
    padding: "0 12pt"
    height: "40pt"
  column-header:
    textColor: "{colors.slate}"
    typography: "{typography.label}"
    padding: "6pt 24pt"
  year-header:
    backgroundColor: "{colors.ground}"
    textColor: "{colors.ink}"
    typography: "{typography.year}"
    padding: "0 24pt 4pt"
    height: "33pt"
  result-row:
    textColor: "{colors.ink}"
    typography: "{typography.body}"
    padding: "6pt 24pt"
  result-row-selected:
    backgroundColor: "{colors.ink}"
    textColor: "{colors.on-ink}"
  year-route:
    backgroundColor: "{colors.ground}"
    textColor: "{colors.slate}"
    height: "66pt"
  fields-panel:
    backgroundColor: "{colors.panel}"
    padding: "12pt 24pt"
  button-primary:
    backgroundColor: "{colors.signal}"
    textColor: "{colors.on-band}"
  suggestion-list:
    backgroundColor: "{colors.ground}"
    textColor: "{colors.ink}"
    rounded: "{rounded.sm}"
    width: "440pt"
  suggestion-row:
    textColor: "{colors.ink}"
    typography: "{typography.body}"
    padding: "6pt 12pt"
  suggestion-row-selected:
    backgroundColor: "{colors.ink}"
    textColor: "{colors.on-ink}"
  quick-panel:
    backgroundColor: "{colors.ground}"
    textColor: "{colors.ink}"
    rounded: "{rounded.lg}"
    width: "680pt"
  quick-row:
    textColor: "{colors.ink}"
    typography: "{typography.body}"
    padding: "0 18pt"
    height: "52pt"
  quick-row-selected:
    backgroundColor: "{colors.ink}"
    textColor: "{colors.on-ink}"
  notice:
    backgroundColor: "{colors.ground}"
    textColor: "{colors.ink}"
    rounded: "{rounded.sm}"
    padding: "6pt 10pt"
  status-bar:
    backgroundColor: "{colors.ground}"
    textColor: "{colors.slate}"
    typography: "{typography.caption}"
    padding: "0 14pt"
    height: "26pt"
---

# Design System: MailTrawl

## Overview

**Creative North Star: "The Departure Board"**

MailTrawl answers every search the way a Swiss railway timetable answers "when is the next train": one strict tabular date column, a single signal-red line, years drawn as stations along it, and black ink on white paper. Hierarchy comes from type size and weight and from hairline rules, never from boxes, cards or coloured fills. The window is dense on purpose. A long dig through years of mail should show as many dated rows as fit, each with the same fixed furniture.

The system is native macOS through and through: SF Pro at a tight point scale, standard HIG controls (checkboxes, pop-up buttons, rounded-border fields, the bordered-prominent button), a hidden title bar whose traffic lights sit inside the red band. The palette is a dynamic light/dark pair for every neutral. Red alone stays identical in both appearances, because it is the brand and the route, not a state.

The world explicitly rejects the category default: a grey Mail clone with a blue accent and a search field tucked into a toolbar. The query field is the product, so it is large and sits on the band, not in a toolbar.

The user supplied the brand artwork in `Branding/` (red edition), and it stays theirs. The app icon (`Branding/AppIcon/`, made full-bleed at build time for macOS 26) is the bundle icon and appears at 64 × 64 pt on the Full Disk Access screen. The transparent welcome illustration (`Branding/MailTrawlWelcome.png`) appears only on the empty search screen, beside the example queries, at up to 320 pt wide (260 pt when the layout stacks). Both are placed as supplied. Neither is a style source.

**Key Characteristics:**
- A full-width signal-red band at the top carries the traffic lights, the wordmark and a large white query field. As you type, the query shows its own structure: field names in slate, operators in red.
- The year route is a horizontal line of stations, one per year. Station size and the figure above each station show match counts, and the searched range is drawn in thick red.
- Results are two-line departures (date | from | subject + preview | folder) under sticky year headers.
- The selected row inverts to an ink bar, like a lit line on a departure board.
- Numbers in columns and counts use tabular figures.
- Structure comes from 1 pt hairlines. Shadows appear only under the window's query field and under what floats: the suggestion list and the quick search panel.

## Colors

One signal red over paper, ink and slate neutrals. Every neutral has a light and a dark value (`-dark` keys), switched by the system appearance.

### Primary
- **Signal Red** (`signal`): the top band (search band, brand band and the quick search panel's band), the year route's searched stretch and its in-range station rings, the primary action ("Open in Mail", "Open System Settings"), the indexing progress bar, and the operators typed in the band's query field (`OR`, `|`, `AND`, a negating `-`, parentheses). It has the same value in Light and Dark Mode.
- **On-Band White** (`on-band`): the wordmark, band buttons and every other mark placed on the red band. An active band button inverts to a white fill with red text.

### Neutral
- **Paper Ground** (`ground` / `ground-dark`): the window ground, the query field's fill, the suggestion list, the preview pane and the sticky year headers (which repaint the ground so rows pass under them cleanly).
- **Timetable Ink** (`ink` / `ink-dark`): primary text (including the year route's counts, plain query terms and quoted phrases), and the fill of the ink bar that marks the selected result row and the highlighted suggestion.
- **On-Ink** (`on-ink` / `on-ink-dark`): text on the ink bar. The bar's secondary text is on-ink at 72% opacity.
- **Slate** (`slate` / `slate-dark`): secondary text such as times, previews, folders, counts, column and field labels, the status bar, placeholders, gate-screen body copy, and the field names in the query (`from:`, `subject:`, including the colon).
- **Pale Panel** (`panel` / `panel-dark`): the Fields panel ground, the one secondary surface.
- **Hairline** (`rule` / `rule-dark`): 1 pt rules between rows, under the column header, around the route and status bar, and the split handle.
- **Heavy Rule** (`heavy-rule` / `heavy-rule-dark`): the strong 1 pt rule under each year header.
- **Track Grey** (`track` / `track-dark`): the route's inactive track and empty or out-of-range stations, and the whole route when the query sets its own dates.
- **Control Graphite** (`control` / `control-dark`): the app-wide tint for ordinary controls (checkboxes, switches, pickers, small icons), applied at the window and Settings scenes.

### Functional
- **Highlighter Yellow** (`mark` / `mark-dark`): background behind matched search terms in subjects, previews and the preview body. On the ink bar the highlight keeps its light yellow in both appearances and the marked text turns black.
- **Amber Warning** (`warning` / `warning-dark`): query problems, index failures and blocked states. It is always paired with the exclamation-triangle symbol, except in Settings, where it is plain text beside the control it concerns.
- **Flag Orange** (the system orange): the flag glyph on a flagged message, as Mail shows it, and nothing else.

### Named Rules
**The One Red Line Rule.** Signal red belongs to the band, the year route, the primary action and indexing progress. The query's operators are red because they are part of the band: the field is the band's paper inset, and red there shows the query's structure. Nothing else is red: no links, no selection, no badges, no errors, and no red syntax anywhere outside the band's query field.

**The Amber, Never Red Rule.** Every error and warning is amber with an exclamation-triangle icon. Red never signals a problem.

**The Graphite Controls Rule.** Standard controls take the control graphite tint, not red and not a custom accent, so the red stays rare.

## Typography

**Display / Body Font:** SF Pro (the system font)
**Label/Mono Font:** SF Mono, only for literal query syntax

**Character:** A single system family at a tight point scale, with hierarchy carried by size and weight like a printed timetable. Figures are always tabular, so dates, counts and timings line up in their columns.

### Hierarchy
- **Display** (bold 700, 26 pt): the Full Disk Access gate title, the largest type in the app.
- **Headline** (bold 700, 22 pt): state titles such as the empty search's message count, "No messages match" and blocked-state titles.
- **Query** (regular 400, 20 pt): the text and placeholder in the search band's query field. The text is ink, with syntax styled as described in The Visible Syntax Rule (operators bold 700).
- **Title** (bold 700, 20 pt): the message subject at the top of the preview pane.
- **Year** (bold 700, 15 pt, tabular): sticky year headers. Access-step titles use 15 pt semibold.
- **Reading** (regular 400, 13.5 pt, line spacing +3 pt, max 560 pt wide): message body text in the preview.
- **Body** (13 pt): result rows. The sender is regular when read and semibold when unread. The subject is medium 500 when read and semibold 600 when unread. The row date is bold and tabular.
- **Snippet** (regular 400, 12 pt): the preview line under each subject. Preview metadata values are 12.5 pt.
- **Caption** (regular 400, 11–11.5 pt, tabular): the status bar, folder names, year-header counts and the truncation footnote. Row times are 10.5 pt tabular.
- **Label** (semibold 600, 10.5 pt, tracking 0.6 pt, uppercase): column heads (DATE, FROM, SUBJECT, FOLDER), Fields panel labels, preview metadata labels and the route's YEARS label.
- **Mono** (SF Mono medium 500, 13 pt): example queries on the empty screen and the echoed query in "No messages match". The syntax help popover uses monospaced callout.
- **Wordmark** (bold 700, 13 pt, on-band white): "MailTrawl" on the band, aligned with the traffic lights.

The direction contract called for a 22 pt query field. The build settled at 20 pt, and the build's value is the record.

### Named Rules
**The Tabular Figures Rule.** Every number that appears in a column, a count, the year route or the status bar uses monospaced digits.

**The Column-Head Rule.** Uppercase tracked labels name a column or a field and nothing else. They never sit above a headline as decoration.

**The Literal Syntax Rule.** Query syntax shown as an example or echo is set in SF Mono, so it reads as something you can type.

**The Visible Syntax Rule.** In the live query field, field names with their colon are slate, operators (`OR`, `|`, `AND`, a negating `-`, parentheses) are signal red and bold, and everything else, quoted phrases included, stays ink. Styling is applied as attributes only and never changes the text itself. Text inside quotes is never tinted as syntax.

The bold weight is load-bearing. In Dark Mode, signal red on the dark field ground measures 3.4:1, which passes only as large text (20 pt bold clears the 3:1 floor). Red in the query must never appear at regular weight.

## Layout

One shared column grid governs the window. Content starts 24 pt in (`inset`) and columns are separated by 14 pt (`gap`). The date column is 64 pt, from is 180 pt and folder is 132 pt; the subject column takes the remaining width. The Fields panel's three groups (who / what / where) start on the Date edge (their fields on the From edge), the Subject edge and the preview pane's text edge, so the form reads as part of the timetable.

From top to bottom the window stacks: the band (30 pt title row plus the 40 pt query field, with 4 pt above and 14 pt below it), the optional Fields panel (12 pt vertical padding, 24 pt rows, 8 pt between rows), the year route (66 pt tall), a hairline, the content area, a hairline, and the 26 pt status bar.

The content area is split between the results list (default about 60%, draggable from 30% to 80%, min 460 pt) and the preview pane (min 340 pt), divided by a 1 pt handle with a 9 pt hit area. Below a list width of 720 pt the Folder column folds under the sender ("From · Folder"). The window has a minimum size of 860 × 520 pt and opens at 1280 × 800 pt.

The preview pane, the Full Disk Access screen and the blocked screens pad their content by 24 pt and 40 pt. The empty and blocked screens cap their text at 600–680 pt wide. Density is high: rows have 6 pt vertical padding and 1–2 pt between lines.

The suggestion list floats on the shared edges too. Under the query field it starts on the query text's left edge (53 pt in from the window, 6 pt below the field). Under the Fields panel it starts on the From edge, 4 pt below the From or To field it serves.

### Named Rules
**The Shared Edge Rule.** Every new region aligns its content to the `Columns` edges (inset, From, Subject). The query field and status bar (14 pt), the year route (16 pt) and the empty search (40 pt) keep their own insets; no new region invents one.

## Elevation & Depth

The window is flat and drawn with rules. Surfaces are separated by 1 pt hairlines, the heavy rule under year headers and the one tonal shift to the pale panel. Three shadows exist, each with a stated job. The query field sits on the red band with a soft 1 pt drop (black at 18%, radius 1.5 pt, y 1 pt) so the white field reads as raised paper. The suggestion list floats over the route, rows or panel below it, and carries a deeper, diffuse shadow (black at 20%, radius 10 pt, y 4 pt) on top of its hairline border, the same depth role that system menus and popovers play. The quick search panel is a window of its own and has the system's window shadow. Popovers and menus are the system's own.

### Shadow Vocabulary
- **Query lift** (`shadow(color: .black.opacity(0.18), radius: 1.5, y: 1)`; ≈ `box-shadow: 0 1px 3px rgba(0,0,0,0.18)`): the query field on the band, nowhere else.
- **Floating list** (`shadow(color: .black.opacity(0.2), radius: 10, y: 4)`; ≈ `box-shadow: 0 4px 20px rgba(0,0,0,0.2)`): the suggestion list, the one custom surface that floats over content within the window.
- **Quick search panel** (the system window shadow, `NSPanel.hasShadow`): the panel, over whatever app is behind it. No custom values.

### Named Rules
**The Hairline Rule.** Depth is conveyed by 1 pt rules and the ink bar, not shadows. A shadow is allowed only for the query lift, or for a transient surface that floats over other content (the suggestion list, the quick search panel), and even then the hairline border stays. In-flow regions never get a shadow.

## Shapes

The geometry is square and quiet. Rows, bands, panels and the preview are full-bleed rectangles with no rounding. Rounding appears only on small objects: band buttons at 5 pt with a 1 pt white outline, the inline notice and the suggestion list at 6 pt with a hairline border, the query field at 8 pt, and the quick search panel, a free-floating window, at 12 pt with a hairline border. System controls keep their native shapes. The route is the one round motif: a 2 pt track with round caps, a searched stretch 3 pt wide (all years) or 5 pt (a selection), and stations drawn as rings with a ground fill. Ring diameter is 6 pt for an empty year and 8–19 pt scaled by the square root of the match count.

## Components

### Search Band
The red band at the top of the window, and the app's signature. The 30 pt title row leaves 70 pt for the traffic lights, then the wordmark, then the band buttons trailing 12 pt from the edge. The title row doubles as the window's drag area (macOS 15 and later). Below the title row sits the query field, an AppKit text field so it can tint its syntax: paper ground, 8 pt radius, 40 pt high, a 17 pt medium magnifier in slate, 20 pt query text tinted by The Visible Syntax Rule, a fixed 18 pt slot for the spinner so the field never changes width, and a slate clear button that appears only when the field has text. Screens without a search use the brand band: the same red with only the wordmark.

### Band Buttons
Plain buttons drawn on red: 11 pt semibold symbol, optional 12 pt semibold title, 5 pt radius, a 1 pt white outline at 85% opacity, at least 22 × 20 pt. Off is white text with a clear fill. On inverts to a white fill with red text.

### Buttons
- **Primary:** the system bordered-prominent button tinted signal red ("Open in Mail" ⌘O, "Open System Settings"). There is one per view.
- **Secondary:** system bordered buttons in the control tint ("Copy Link", "Clear Search", "Search All Years").
- **Inline links:** plain underlined text in ink or slate ("All years" when a range is set, "Trash & Junk hidden" in the status bar).

### Inputs / Fields
- **Style:** Fields panel text fields are system rounded-border fields, with slate placeholder text inset 10 pt. Pickers are system pop-up buttons, flags are system checkboxes, and everything takes the control tint.
- **Flags:** Has attachment, Unread and Flagged sit on one line, aligned with the pop-ups above. When that is too narrow they start at the label's edge, and in the narrowest window Unread and Flagged drop to a second line.
- **Dates:** a checkbox enables the date, which is shown timetable-style in 12.5 pt tabular type (semibold ink when set, regular slate when empty) next to a calendar symbol that opens a graphical date-picker popover.
- **Blocked:** when the query exceeds what the panel can show, the fields drop to 45% opacity and are disabled. An inline notice above them (paper ground, 6 pt radius, hairline border, 12 pt text, slate info icon) says why and offers "Clear Search".

### Year Route
The signature interaction, 66 pt tall. A YEARS label sits on the left, and on the right an "All years" control (an underlined ink link when a range is set, slate text otherwise). Each station has its compact-notation match count above it (10.5 pt tabular: semibold ink when in range, regular slate when out of range) and its year below (10.5 pt tabular slate). When years are crowded, only every second or third year is labelled, always including the last. Clicking a station searches that year, dragging across stations sets a range, and clicking the only selected station again clears it. The route also takes keyboard focus, shown with the system focus ring: ← and → step a year, Shift+← and Shift+→ widen the range, and Esc clears it. VoiceOver gets one adjustable control with the same moves. While counts for a new search take longer than 0.3 s, the previous figures drop to 40% opacity and the station rings turn track grey. The route stays in sync with `after:`/`before:`. When the query sets its own dates the route turns track grey and is disabled.

### Results List
- **Column header:** label type in slate, 6 pt vertical padding, a hairline below.
- **Year header:** a pinned section header with the year in 15 pt bold tabular on the left and the count in 11 pt tabular slate on the right. It is 33 pt tall, with a heavy rule underneath, over the ground. A row selected with the keyboard always comes to rest clear of it.
- **Row:** two lines on the shared grid. Date is 13 pt bold tabular over a 10.5 pt time. From is 13 pt, with a 6 pt ink dot for unread. Subject is 13 pt medium or semibold over a 12 pt slate preview, with a paperclip glyph for attachments and an orange flag for flagged messages. Folder is 11 pt slate, truncated in the middle. Padding is 6 pt by 24 pt, and a hairline inset 24 pt from the left sits under each row.
- **Selected:** the whole row fills with ink, text turns on-ink, secondary text is on-ink at 72%, and the row's own rule hides.
- **Truncation footnote:** 11.5 pt slate text under the list when only the newest matches are shown.

### Suggestions
A floating list for the value being typed: names and addresses for `from:`, `to:`, `cc:` or `bcc:`, most-used first, or the answers of a field that has a set of them (`is:`, `has:`, `account:`, `folder:`, dates). It appears under the query field and under the Fields panel's From and To fields.
- **Surface:** 440 pt wide on the paper ground, with a 6 pt corner, a hairline border and the floating-list shadow.
- **Rows:** two lines, with 6 pt by 12 pt padding. A person row shows the name in 13 pt semibold, with "Any of N addresses with this name" beneath in 11.5 pt slate. An address row shows the name in 13 pt medium with the address beneath (or the bare address at regular weight). A Contacts row shows the card's name in 13 pt semibold, with its address, or "Any of N addresses on their contact card", beneath. Text truncates in the middle. The message count sits right-aligned in 11.5 pt tabular slate, or "no mail" for an address known only from Contacts.
- **Rows for set answers:** one line, with the same padding. The answer is in 13 pt medium with tabular figures; what it means ("Last month") or its message count sits right-aligned in 11.5 pt tabular slate.
- **Highlighted:** the same ink bar as the results list, with on-ink text and secondary text at 72%. Moving the pointer onto a row highlights it; a row that appears under a resting pointer is not highlighted.
- **Footer:** a keyboard hint ("↑↓ choose · Return insert · Esc close") in 10.5 pt slate, 5 pt by 12 pt padding, with a hairline above.

### Quick Search Panel
The panel that the shortcut opens (⌃⌘M unless changed): a borderless window, 680 pt wide, that floats over the current app without activating MailTrawl. It opens centred on the pointer's screen, its top edge 18% of the way down, and grows and shrinks downward from that fixed edge.
- **Band:** 64 pt of signal red holding the trawler silhouette (30 pt wide, on-band white) and the same white query field as the window: 40 pt high, 8 pt radius, 20 pt text with visible syntax. The field has no lift shadow here.
- **Results:** up to eight rows of 52 pt, padded 18 pt at the sides. The sender is 13 pt, medium when read and bold when unread, with the date right-aligned in 11.5 pt tabular slate; the subject is below in 12.5 pt slate. The selected row is the ink bar. The pointer selects as in the suggestion list.
- **Suggestions:** the suggestion rows, 44 pt tall, or 30 pt for set answers, take the place of the results while a list is open.
- **Footer:** 30 pt, a hairline above, 11 pt slate: the match count, the Return hint and an underlined "Show all in MailTrawl". While an unreadable query leaves earlier results showing, the count gives way to the problem in amber.

### Menu Bar Icon
A silhouette of the trawler with an envelope in its net, 23 × 18 pt, drawn as vectors in code. It is a template image, so macOS tints it for the menu bar, and it is never red. It is a separate, simplified drawing, not an edit of the supplied artwork, and appears only in the menu bar and on the quick search band.

### Preview Pane
The subject in 20 pt bold, then a grid of metadata with trailing-aligned uppercase labels and 12.5 pt values. Below that are the primary and secondary buttons, a hairline with 16 pt of space on each side, and the body in reading type with search terms marked and `[text](url)` links underlined. When nothing is selected, a centred slate prompt says how to open a message.

### Status Bar
26 pt tall on the ground, set in 11.5 pt tabular slate. On the left is index activity: a mini spinner, a 110 pt red progress bar while indexing, a slate check when up to date, or an amber triangle on failure. On the right are the "Trash & Junk hidden" link and the match count with timing.

### Empty and Gate States
- **Empty search:** a headline with the message count, two slate lines of guidance, and the example queries as full-width plain buttons separated by hairlines (mono query on the left, slate description on the right). The welcome illustration sits to the right, or below when space is tight.
- **No results:** a headline, the echoed query in mono, then the actions that widen the search.
- **Full Disk Access:** the brand band, the app icon at 64 pt, the display title, and three numbered steps. Each step has a 22 pt bold tabular numeral, a 15 pt semibold title, a hairline above it, and its own action.

## Do's and Don'ts

### Do:
- **Do** keep signal red (#D5001C) to the band (including the query's operators), the year route, the single primary action and indexing progress.
- **Do** set every number with tabular figures (`Font.tabular`).
- **Do** align new regions to the `Columns` grid: 24 pt inset, 14 pt gap, the date column at 64 pt and the from column at 180 pt.
- **Do** separate regions with 1 pt hairlines (`rule`) and mark year breaks with the heavy rule.
- **Do** show errors and warnings in amber with the exclamation-triangle symbol.
- **Do** define every new colour as a light/dark pair in `Theme`, and check it in both appearances.
- **Do** limit motion to native behaviour plus 150 ms ease-out state changes (the Fields panel fades in and out).
- **Do** place the user's artwork exactly as supplied: the app icon as the bundle icon and on the access screen, and the welcome illustration on the empty search screen only.

### Don't:
- **Don't** use red for errors, links, selection, badges or ordinary controls, or tint query syntax red outside the band's query field.
- **Don't** build hierarchy with cards, boxed groups or tinted fills. Use size, weight and rules.
- **Don't** add shadows beyond the query field's lift, the floating suggestion list's shadow and the quick search panel's system shadow, and never to in-flow regions.
- **Don't** move the query into a toolbar search field or recolour the band to grey with a blue accent.
- **Don't** use uppercase tracked labels as eyebrows above headlines. They name columns and fields only.
- **Don't** redraw, restyle, recolour or imitate the branding artwork (the menu bar silhouette is the one simplified drawing), and don't use the welcome illustration anywhere but the empty search screen.
