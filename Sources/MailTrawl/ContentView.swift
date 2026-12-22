import AppKit
import SwiftUI
import MailTrawlCore

struct ContentView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Group {
            switch model.access {
            case .checking:
                Theme.ground
            case .needsFullDiskAccess:
                AccessView()
            case .noMailData(let detail):
                BlockedView(title: "MailTrawl couldn't find Mail's messages",
                            message: "MailTrawl searches the mail that Mail.app keeps on this Mac. Set up at least one account in Mail, and let it download your mail; MailTrawl then continues by itself.",
                            detail: detail)
            case .granted:
                if let err = model.startupError {
                    BlockedView(title: "MailTrawl can't start", message: err, detail: nil)
                } else {
                    MainView()
                }
            }
        }
        .frame(minWidth: 860, maxWidth: .infinity, minHeight: 520, maxHeight: .infinity, alignment: .top)
        .background(Theme.ground)
    }
}

// MARK: - Main window

/// The shared column grid. The results' columns, the Fields panel and the
/// preview pane all start on these edges.
enum Columns {
    /// Left edge of every column's content.
    static let inset: CGFloat = 24
    static let date: CGFloat = 64
    static let from: CGFloat = 180
    static let folder: CGFloat = 132
    static let gap: CGFloat = 14
    /// Left edge of the From column.
    static var fromX: CGFloat { inset + date + gap }
    /// Left edge of the Subject column.
    static var subjectX: CGFloat { fromX + from + gap }
    /// Below this list width the folder moves under the sender.
    static let wideList: CGFloat = 720
    static let minList: CGFloat = 460
    static let minPreview: CGFloat = 340
    static let handle: CGFloat = 1

    static func listWidth(total: CGFloat, fraction: Double) -> CGFloat {
        let w = (total * fraction).rounded()
        return min(max(w, minList), max(minList, total - minPreview - handle))
    }
}

struct MainView: View {
    @EnvironmentObject var model: AppModel
    @FocusState private var focus: Focus?
    @Environment(\.openSettings) private var openSettings

    enum Focus: Hashable { case query, results }

    var body: some View {
        GeometryReader { geo in
            let listWidth = Columns.listWidth(total: geo.size.width, fraction: model.splitFraction)
            VStack(spacing: 0) {
                SearchBand(focus: $focus)
                    .overlay(alignment: .topLeading) {
                        if case .query = model.suggestTarget, !model.suggestions.isEmpty {
                            // Under the query text, just below the field (the
                            // band is 30 + 4 + 40 + 14 pt tall).
                            SuggestionList()
                                .offset(x: 53, y: 30 + 4 + 40 + 6)
                        }
                    }
                    .zIndex(2)
                if model.showFields {
                    FieldsPanel(listWidth: listWidth)
                        .transition(.opacity)
                        .zIndex(1)
                }
                YearRoute()
                Rule()
                content(listWidth: listWidth, total: geo.size.width)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                Rule()
                StatusBar()
            }
            // Fill the window from the top whatever the content's own
            // height; without this the column shrinks and centres while
            // results change.
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
        }
        .background(Theme.ground)
        .animation(.easeOut(duration: 0.15), value: model.showFields)
        .onChange(of: model.resultsFocusRequest) { _, _ in
            if !model.hits.isEmpty { focus = .results }
        }
        .ignoresSafeArea(.container, edges: .top)
        .onAppear {
            model.requestQueryFocus()
            // Development aid: `-MailTrawlShowSettings YES` opens Settings at launch.
            if UserDefaults.standard.bool(forKey: "MailTrawlShowSettings") { openSettings() }
        }
        .background {
            // ⌘F / ⌘L return to the query from anywhere.
            Button("") { model.requestQueryFocus() }.keyboardShortcut("f").hidden()
            Button("") { model.requestQueryFocus() }.keyboardShortcut("l").hidden()
        }
    }

    @ViewBuilder
    private func content(listWidth: CGFloat, total: CGFloat) -> some View {
        if model.queryIsBlank {
            EmptySearchView()
        } else if model.hits.isEmpty {
            NoResultsView()
        } else {
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    ColumnHeader(wide: listWidth >= Columns.wideList)
                    ResultsList(wide: listWidth >= Columns.wideList, focus: $focus)
                }
                .frame(width: listWidth)
                SplitHandle(total: total)
                PreviewPane()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

struct Rule: View {
    var color: Color = Theme.rule
    var body: some View { Rectangle().fill(color).frame(height: 1) }
}

/// The draggable line between the results and the preview.
struct SplitHandle: View {
    @EnvironmentObject var model: AppModel
    let total: CGFloat

    var body: some View {
        Rectangle()
            .fill(Theme.rule)
            .frame(width: Columns.handle)
            .overlay {
                Color.clear
                    .frame(width: 9)
                    .contentShape(Rectangle())
                    .onHover { inside in
                        if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { g in
                                let start = model.splitDragStart ?? model.splitFraction
                                model.splitDragStart = start
                                let f = start + Double(g.translation.width / max(total, 1))
                                model.splitFraction = min(max(f, 0.3), 0.8)
                            }
                            .onEnded { _ in model.splitDragStart = nil }
                    )
            }
            .accessibilityHidden(true)
    }
}

// MARK: - Search band

struct SearchBand: View {
    @EnvironmentObject var model: AppModel
    var focus: FocusState<MainView.Focus?>.Binding

    var body: some View {
        VStack(spacing: 0) {
            // Title-bar row: aligned with the window's traffic lights.
            HStack(spacing: 10) {
                Color.clear.frame(width: 70)
                Text("MailTrawl")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.onBand)
                Spacer()
                BandButton(title: "Fields", systemImage: "slider.horizontal.3", isOn: model.showFields) {
                    model.showFields.toggle()
                }
                .help("Show or hide search fields (⌥⌘F)")
                BandButton(title: nil, systemImage: "questionmark", isOn: model.showHelp) {
                    model.showHelp.toggle()
                }
                .help("Search syntax")
                .accessibilityLabel("Search syntax")
                .popover(isPresented: $model.showHelp, arrowEdge: .bottom) { SyntaxHelp() }
            }
            .frame(height: 30)
            .padding(.trailing, 12)
            .background { WindowDragArea() }

            QueryField(focus: focus)
                .padding(.horizontal, 14)
                .padding(.top, 4)
                .padding(.bottom, 14)
        }
        .background(Theme.band)
    }
}

/// Lets the band move the window, as a title bar would.
struct WindowDragArea: View {
    var body: some View {
        if #available(macOS 15.0, *) {
            Color.clear.contentShape(Rectangle()).gesture(WindowDragGesture())
        } else {
            Color.clear
        }
    }
}

struct BandButton: View {
    let title: String?
    let systemImage: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage).font(.system(size: 11, weight: .semibold))
                if let title { Text(title).font(.system(size: 12, weight: .semibold)) }
            }
            .padding(.horizontal, title == nil ? 0 : 9)
            .frame(minWidth: 22, minHeight: 20)
            .foregroundStyle(isOn ? Theme.band : Theme.onBand)
            .background {
                RoundedRectangle(cornerRadius: 5)
                    .fill(isOn ? Theme.onBand : Color.white.opacity(0.001))
                RoundedRectangle(cornerRadius: 5)
                    .strokeBorder(Theme.onBand.opacity(0.85), lineWidth: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct QueryField: View {
    @EnvironmentObject var model: AppModel
    var focus: FocusState<MainView.Focus?>.Binding

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Theme.slate)
            QueryTextField(
                text: $model.query,
                focusRequest: model.queryFocusRequest,
                onSubmit: { model.scheduleSearch(immediately: true) },
                onMoveDown: {
                    guard let first = model.hits.first else { return false }
                    if model.selection == nil { model.selection = first.id }
                    focus.wrappedValue = .results
                    return true
                },
                onEscape: { model.clearSearch() },
                onEdit: { caret in model.queryEdited(caret: caret) },
                onSuggestionCommand: { cmd in model.suggestionCommand(cmd, queryField: true) },
                onEndEditing: {
                    // Late, so a click on a suggestion lands first.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        if case .query = model.suggestTarget { model.dismissSuggestions() }
                    }
                },
                caretRequest: model.queryCaretRequest
            )
                .frame(maxWidth: .infinity)
                .overlay(alignment: .leading) {
                    if model.query.isEmpty {
                        Text("Search mail — from:sean subject:\"red slippers\" after:2020")
                            .font(.system(size: 20))
                            .foregroundStyle(Theme.slate)
                            .lineLimit(1)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
            // Fixed slot, so the field never changes width while searching.
            ZStack {
                if model.searching { ProgressView().controlSize(.small) }
            }
            .frame(width: 18)
            Button { model.clearSearch(); model.requestQueryFocus() } label: {
                Image(systemName: "xmark.circle.fill").font(.system(size: 15)).foregroundStyle(Theme.slate)
            }
            .buttonStyle(.plain)
            .help("Clear search (Esc)")
            .accessibilityLabel("Clear search")
            .opacity(model.query.isEmpty ? 0 : 1)
            .disabled(model.query.isEmpty)
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.ground))
        .shadow(color: .black.opacity(0.18), radius: 1.5, y: 1)
    }
}

// MARK: - Results

struct ColumnHeader: View {
    let wide: Bool

    var body: some View {
        HStack(spacing: Columns.gap) {
            label("Date").frame(width: Columns.date, alignment: .leading)
            label(wide ? "From" : "From · Folder").frame(width: Columns.from, alignment: .leading)
            label("Subject").frame(maxWidth: .infinity, alignment: .leading)
            if wide { label("Folder").frame(width: Columns.folder, alignment: .leading) }
        }
        .padding(.horizontal, Columns.inset)
        .padding(.vertical, 6)
        .overlay(alignment: .bottom) { Rule() }
    }

    func label(_ s: String) -> some View {
        Text(s.uppercased())
            .font(.system(size: 10.5, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(Theme.slate)
    }
}

struct ResultsList: View {
    @EnvironmentObject var model: AppModel
    let wide: Bool
    var focus: FocusState<MainView.Focus?>.Binding

    struct YearGroup: Identifiable {
        let year: Int
        var hits: [SearchHit]
        var id: Int { year }
    }

    private var groups: [YearGroup] {
        let cal = Calendar.mail
        var out: [YearGroup] = []
        for h in model.hits {
            let y = cal.component(.year, from: h.date)
            if out.last?.year == y { out[out.count - 1].hits.append(h) } else { out.append(YearGroup(year: y, hits: [h])) }
        }
        return out
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    ForEach(groups) { g in
                        Section {
                            ForEach(g.hits) { h in
                                row(h)
                                    .background { if model.selection == h.id { clearOfHeader(h.id, proxy) } }
                                    .id(h.id)
                            }
                        } header: {
                            YearHeader(year: g.year, count: model.headerCount(year: g.year, shown: g.hits.count))
                        }
                    }
                    if model.totalCount > model.hits.count {
                        Text("Showing the newest \(model.hits.count.formatted()) of \(model.totalCount.formatted()) matches. Narrow the search to see older ones.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.slate)
                            .padding(.horizontal, Columns.inset)
                            .padding(.vertical, 12)
                    }
                }
            }
            .coordinateSpace(.named("results"))
            .background(Theme.ground)
            .focusable()
            .focusEffectDisabled()
            .focused(focus, equals: .results)
            .onKeyPress(.downArrow) { model.moveSelection(1); return .handled }
            .onKeyPress(.upArrow) {
                if model.selection == model.hits.first?.id {
                    focus.wrappedValue = nil
                    model.requestQueryFocus()
                } else {
                    model.moveSelection(-1)
                }
                return .handled
            }
            .onKeyPress(.return) { model.open(model.selection); return .handled }
            .onChange(of: model.selection) { _, id in
                guard let id else { return }
                reveal.begin(id)
                proxy.scrollTo(id)
            }
            .accessibilityLabel("Search results")
        }
    }

    @StateObject private var reveal = Reveal()

    /// Behind the selected row. Scrolling to a row takes no account of the
    /// pinned year header, and can leave the row beneath it; when that has
    /// just happened, this scrolls on until the row is clear.
    private func clearOfHeader(_ id: SearchHit.ID, _ proxy: ScrollViewProxy) -> some View {
        GeometryReader { g in
            let space = NamedCoordinateSpace.named("results")
            Color.clear.onChange(of: g.frame(in: space).minY, initial: true) { _, top in
                guard let list = g.bounds(of: space)?.height,
                      let y = Reveal.anchor(top: top, row: g.size.height, list: list),
                      reveal.finish(id) else { return }
                proxy.scrollTo(id, anchor: UnitPoint(x: 0, y: y))
            }
        }
    }

    /// The row just selected and being brought into view. Only then is it
    /// moved: the user may scroll it under the header afterwards.
    @MainActor
    final class Reveal: ObservableObject {
        static let window: TimeInterval = 0.25
        /// Tests put their own clock here.
        var now: () -> Date = { Date() }
        private var pending: (id: SearchHit.ID, until: Date)?

        func begin(_ id: SearchHit.ID) { pending = (id, now().addingTimeInterval(Self.window)) }

        func finish(_ id: SearchHit.ID) -> Bool {
            guard let p = pending, p.id == id, now() < p.until else { return false }
            pending = nil
            return true
        }

        /// Where to line up a row whose top is at `top`, so that it sits just
        /// below the pinned header; nil if it's already clear of it.
        nonisolated static func anchor(top: CGFloat, row: CGFloat, list: CGFloat) -> CGFloat? {
            guard top < YearHeader.height - 0.5, list > row + YearHeader.height else { return nil }
            // scrollTo lines up the same fraction of the row and of the list.
            return YearHeader.height / (list - row)
        }
    }

    private func row(_ h: SearchHit) -> some View {
        let selected = model.selection == h.id
        return ResultRow(hit: h, terms: model.highlightTerms, selected: selected, wide: wide)
            .contentShape(Rectangle())
            .gesture(TapGesture(count: 2).onEnded { model.open(h.id) })
            .simultaneousGesture(TapGesture().onEnded {
                model.selection = h.id
                focus.wrappedValue = .results
            })
            .contextMenu {
                Button("Open in Mail") { model.open(h.id) }
                Button("Copy Message Link") { model.copyMessageLink(h.id) }
            }
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { model.open(h.id) }
            .accessibilityHint("Opens in Mail")
    }
}

struct YearHeader: View {
    nonisolated static let height: CGFloat = 33
    let year: Int
    let count: Int

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(String(year))
                .font(.tabular(15, .bold))
            Spacer()
            Text(count == 1 ? "1 message" : "\(count.formatted()) messages")
                .font(.tabular(11))
                .foregroundStyle(Theme.slate)
        }
        .padding(.bottom, 4)
        .frame(height: Self.height, alignment: .bottom)
        .overlay(alignment: .bottom) { Rule(color: Theme.heavyRule) }
        .padding(.horizontal, Columns.inset)
        .background(Theme.ground)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// One departure: date | from | subject + preview | folder. The selected
/// row inverts to an ink bar, as on a departure board.
struct ResultRow: View {
    let hit: SearchHit
    let terms: [String]
    let selected: Bool
    let wide: Bool

    private var primary: Color { selected ? Theme.onInk : Theme.ink }
    private var secondary: Color { selected ? Theme.onInk.opacity(0.72) : Theme.slate }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Columns.gap) {
            VStack(alignment: .leading, spacing: 1) {
                Text(DateText.dayMonth(hit.date)).font(.tabular(13, .bold))
                Text(DateText.time(hit.date)).font(.tabular(10.5)).foregroundStyle(secondary)
            }
            .frame(width: Columns.date, alignment: .leading)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    if !hit.read {
                        Circle().fill(primary).frame(width: 6, height: 6)
                            .accessibilityLabel("Unread")
                    }
                    Text(Highlight.display(hit.fromDisplay))
                        .font(.system(size: 13, weight: hit.read ? .regular : .semibold))
                        .lineLimit(1)
                }
                if !wide { folderText }
            }
            .frame(width: Columns.from, alignment: .leading)
            .help(hit.fromAddress)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    if hit.flagged {
                        Image(systemName: "flag.fill").foregroundStyle(.orange).accessibilityLabel("Flagged")
                    }
                    if hit.hasAttachments {
                        Image(systemName: "paperclip").foregroundStyle(secondary).accessibilityLabel("Has attachments")
                    }
                    Text(Highlight.attributed(Highlight.display(hit.subject.isEmpty ? "(no subject)" : hit.subject),
                                              terms, onInk: selected))
                        .font(.system(size: 13, weight: hit.read ? .medium : .semibold))
                        .lineLimit(1)
                }
                .font(.system(size: 11))
                if !hit.preview.isEmpty {
                    Text(Highlight.attributed(Highlight.display(hit.preview), terms, onInk: selected))
                        .font(.system(size: 12))
                        .foregroundStyle(secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if wide {
                folderText.frame(width: Columns.folder, alignment: .leading)
            }
        }
        .foregroundStyle(primary)
        .padding(.horizontal, Columns.inset)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? Theme.ink : Color.clear)
        .overlay(alignment: .bottom) {
            Rule().padding(.leading, Columns.inset).opacity(selected ? 0 : 1)
        }
        .accessibilityElement(children: .combine)
    }

    private var folderText: some View {
        Text(hit.folder)
            .font(.system(size: 11))
            .foregroundStyle(secondary)
            .lineLimit(1)
            .truncationMode(.middle)
            .help("\(hit.accountName) — \(hit.folder)")
    }
}

// MARK: - Empty and no-result states

struct EmptySearchView: View {
    @EnvironmentObject var model: AppModel

    private let examples: [(String, String)] = [
        ("from:amazon subject:order after:2024", "orders from Amazon since 2024"),
        ("\"red slippers\" has:attachment", "an exact phrase, with attachments"),
        ("subject:(budget OR forecast) folder:Archive", "either word in subjects, one folder"),
        ("to:jeff is:unread newer_than:2w", "unread mail to Jeff, last two weeks"),
    ]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 48) {
                intro.frame(width: 680, alignment: .leading)
                Branding.welcome(maxWidth: 320)
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 28) {
                intro
                Branding.welcome(maxWidth: 260)
            }
        }
        .padding(.horizontal, Columns.inset + 16)
        .padding(.vertical, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.ground)
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Search \(model.status.messageCount.formatted()) messages")
                    .font(.system(size: 22, weight: .bold))
                Text("Type in the red band, or open Fields. Results open in Mail.")
                    .foregroundStyle(Theme.slate)
                Text("The line above is your archive by year. Click a year to search it, or drag across years for a range.")
                    .foregroundStyle(Theme.slate)
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(examples, id: \.0) { ex in
                    Button { model.query = ex.0 } label: {
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .firstTextBaseline, spacing: 16) {
                                exampleQuery(ex.0).frame(width: 380, alignment: .leading)
                                Text(ex.1).foregroundStyle(Theme.slate).fixedSize()
                                Spacer(minLength: 0)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                exampleQuery(ex.0)
                                Text(ex.1).foregroundStyle(Theme.slate)
                            }
                        }
                        .padding(.vertical, 7)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .overlay(alignment: .bottom) { Rule() }
                    .help("Search for this")
                }
            }
            .frame(maxWidth: 680)
        }
    }

    private func exampleQuery(_ q: String) -> some View {
        Text(q)
            .font(.system(size: 13, weight: .medium, design: .monospaced))
            .foregroundStyle(Theme.ink)
    }
}

struct NoResultsView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let err = model.queryError {
                Label("MailTrawl can't read that search", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.warning)
                Text(err).foregroundStyle(Theme.slate)
            } else if model.searching || !model.resultsAreCurrent {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Searching…").foregroundStyle(Theme.slate)
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("No messages match")
                        .font(.system(size: 22, weight: .bold))
                    Text(model.query)
                        .font(.system(size: 13, weight: .medium, design: .monospaced))
                        .foregroundStyle(Theme.ink)
                        .textSelection(.enabled)
                        .lineLimit(3)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("To widen the search:").foregroundStyle(Theme.slate)
                    HStack(spacing: 8) {
                        if model.selectedYears != nil {
                            Button("Search All Years") { model.selectYears(nil) }
                        }
                        if !model.includeHidden {
                            Button("Include Trash & Junk") { model.includeHidden = true }
                        }
                    }
                    Text("Use fewer words, or match the start of a word with * (invoic*).")
                        .foregroundStyle(Theme.slate)
                    if model.accounts.contains(where: { !$0.included }) {
                        Text("Some accounts aren't indexed. Change that in Settings (⌘,).")
                            .foregroundStyle(Theme.slate)
                    }
                }
            }
        }
        .padding(.horizontal, Columns.inset)
        .padding(.vertical, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.ground)
    }
}

// MARK: - Status bar

struct StatusBar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 12) {
            activity
            Spacer()
            if !model.includeHidden {
                Button { model.includeHidden = true } label: {
                    Text("Trash & Junk hidden").underline()
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.slate)
                .help("Click to include Trash, Junk and Spam folders")
            }
            if !model.queryIsBlank, model.queryError == nil {
                // Not "0 messages" before the search has run.
                Text(model.hits.isEmpty && !model.resultsAreCurrent ? "" : countText).foregroundStyle(Theme.slate)
            } else if let err = model.queryError, !model.hits.isEmpty {
                Label(err, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.warning)
                    .lineLimit(1)
            }
        }
        .font(.tabular(11.5))
        .padding(.horizontal, 14)
        .frame(height: 26)
        .background(Theme.ground)
    }

    private var countText: String {
        let n = model.totalCount
        var s = n == 1 ? "1 message" : "\(n.formatted()) messages"
        if n > model.hits.count { s += " · newest \(model.hits.count.formatted()) shown" }
        if let ms = model.searchMillis { s += " · \(ms) ms" }
        return s
    }

    @ViewBuilder private var activity: some View {
        switch model.status.activity {
        case .starting:
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("Starting…").foregroundStyle(Theme.slate)
            }
        case .scanning(let full):
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text(full ? "Verifying every message against Mail… results are usable now"
                          : "Checking Mail for changes…")
                    .foregroundStyle(Theme.slate)
            }
        case .indexing(let done, let total):
            HStack(spacing: 8) {
                ProgressView(value: Double(done), total: Double(max(total, 1)))
                    .progressViewStyle(.linear)
                    .tint(Theme.signal)
                    .frame(width: 110)
                Text("Indexing \(done.formatted()) of \(total.formatted())").foregroundStyle(Theme.slate)
            }
        case .idle:
            HStack(spacing: 5) {
                Image(systemName: "checkmark.circle").foregroundStyle(Theme.slate)
                Text("\(model.status.messageCount.formatted()) messages indexed · up to date")
                    .foregroundStyle(Theme.slate)
            }
            .help(model.status.lastUpdate.map { "Last checked \(DateText.full($0))" } ?? "")
        case .failed(let msg):
            Label(msg, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.warning)
                .lineLimit(1)
                .help(msg)
        }
    }
}

// MARK: - Helpers

enum DateText {
    static func dayMonth(_ d: Date) -> String {
        d.formatted(.dateTime.day(.twoDigits).month(.abbreviated))
    }

    static func time(_ d: Date) -> String {
        d.formatted(date: .omitted, time: .shortened)
    }

    static func full(_ d: Date) -> String {
        d.formatted(date: .complete, time: .shortened)
    }
}

enum Highlight {
    /// Decodes HTML character references some senders put in headers and
    /// snippets (e.g. &#x27;).
    static func display(_ s: String) -> String {
        s.contains("&") ? HTMLText.decodeEntities(s) : s
    }

    private static let markdownLink = try! NSRegularExpression(
        pattern: #"\[([^\]\n]{1,300})\]\((https?://[^\s)]+)\)"#)

    /// The text with each search term marked. With `links`, `[text](url)`
    /// markup (common in plain-text mail) becomes a link on its text.
    static func attributed(_ s: String, _ terms: [String], onInk: Bool = false, links: Bool = false,
                           limit: Int = 200_000) -> AttributedString {
        let text = s.count > limit ? String(s.prefix(limit)) : s
        var a = AttributedString()
        if links {
            let ns = text as NSString
            var last = 0
            for m in markdownLink.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                a += AttributedString(ns.substring(with: NSRange(location: last, length: m.range.location - last)))
                var link = AttributedString(ns.substring(with: m.range(at: 1)))
                if let url = URL(string: ns.substring(with: m.range(at: 2))) {
                    link.link = url
                    link.underlineStyle = .single
                }
                a += link
                last = m.range.location + m.range.length
            }
            a += AttributedString(ns.substring(from: last))
        } else {
            a = AttributedString(text)
        }
        let plain = String(a.characters)
        for term in terms where term.count >= 2 {
            var searchStart = plain.startIndex
            while let r = plain.range(of: term, options: [.caseInsensitive, .diacriticInsensitive],
                                      range: searchStart..<plain.endIndex) {
                if let ar = Range(r, in: a) {
                    a[ar].backgroundColor = onInk ? Color(nsColor: NSColor(srgbRed: 1, green: 0.88, blue: 0.3, alpha: 1)) : Theme.mark
                    if onInk { a[ar].foregroundColor = .black }
                }
                searchStart = r.upperBound
            }
        }
        return a
    }
}
