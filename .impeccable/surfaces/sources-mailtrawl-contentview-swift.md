---
version: 1
slug: "sources-mailtrawl-contentview-swift"
primary_target: "Sources/MailTrawl/ContentView.swift"
related_targets: ["Sources/MailTrawl/SettingsView.swift","Sources/MailTrawl/AppModel.swift"]
---

# MailTrawl main window

Scope: the whole MailTrawl window (search band, Fields panel, year route, results, preview, status bar) plus the Full Disk Access blocked state and the Settings window. Mode: Operate. Platform: native macOS (SwiftUI); HIG controls throughout.

Audience and job: the author and, later, colleagues with huge Mail archives. Quick lookups (type, confirm, open in Mail, leave) and long digs (refine, scan many results) weigh equally. Success: the right message found and confirmed in seconds; nothing about completeness is ever a mystery.

Constraints: the text query is the model; the Fields panel is a two-way view of it, disabled with a stated reason when the query exceeds it. Opening always hands off to Mail. Real mail data is private.

## Direction contract

THESIS: MailTrawl answers every search like a departure board: one strict tabular date column, years drawn as stations on a single red line. It refuses the category default of a grey Mail clone with a blue accent and a toolbar search field.

OWN-WORLD: Swiss railway timetable. White ground (near-black in Dark Mode), black ink, one signal red (#D5001C) owning the top band, the year route and the primary action only; slate secondary text; hairline rules; tabular figures everywhere numbers appear; SF Pro at a tight scale with hierarchy by size and weight, not boxes. Errors use amber with an icon, never red.

STORY: The visitor types a Gmail-style query (or fills Fields), sees at once how matches spread across the years, scans dated rows grouped under year headers, confirms the message in the preview, and opens it in Mail with Return.

FIRST VIEWPORT: Full-width red band (traffic lights, "MailTrawl" wordmark, a large white query field at 22 pt, Fields toggle, help). Optional Fields panel below on a pale ground, its fields aligned to the results' column edges. Then the year route: a horizontal line, one station per year, size by match count, counts above, selected date range in thick red; click or drag sets dates. Below: results list (≈60%) with sticky year headers and two-line rows (date | from | subject + preview | folder), preview pane (≈40%) with subject, metadata, red "Open in Mail", body text. Status bar: index state left, count and timing right.

FORM: Timetable, candidate 4 of 7 on my ordered list; seed:f7ed99a54842b161. Raised by: scale-only hierarchy (Type Specimen), one shared column grid (Grid Specimen), density courage (High-Density Portal), honest capacity footnote (Mixtape J-Card), fixed row furniture (Character Roster). Signature interaction: the year route, which sets the date range and stays in sync with after:/before:. Motion grammar: none beyond native; 150 ms state changes only.

FINISH: unreviewed and undocumented is unfinished; this build ends with the finish review, the verdict, DESIGN.md, and every shipping raster carrying its provenance
