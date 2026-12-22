import SwiftUI
import MailTrawlCore

/// The optional structured view of the query. Every edit rewrites the text
/// query; every keystroke in the text query updates these fields. When the
/// query can't be shown here, the fields are disabled and the reason shown.
///
/// The panel sits on the results' grid: its first column of fields starts
/// on the From column, its second on the Subject column, its third on the
/// preview pane's text edge. Columns read who / what / where.
struct FieldsPanel: View {
    @EnvironmentObject var model: AppModel
    let listWidth: CGFloat
    @FocusState private var focusedAddress: AppModel.FormAddress?

    private var blocked: Bool { model.formBlockedReason != nil }

    // Column geometry (see `Columns`).
    private let labelA = Columns.date
    private let labelB: CGFloat = 72
    private let labelC: CGFloat = 64
    private var widthB: CGFloat { max(listWidth - Columns.inset - Columns.subjectX, 330) }
    private var gapBC: CGFloat { Columns.inset * 2 + Columns.handle }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let reason = model.formBlockedReason {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle.fill").foregroundStyle(Theme.slate)
                    Text("\(reason) Keep editing the search above, or start over.")
                        .foregroundStyle(Theme.ink)
                    Button("Clear Search") { model.clearSearch() }
                        .controlSize(.small)
                    Spacer(minLength: 0)
                }
                .font(.system(size: 12))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.ground))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.rule))
                .accessibilityElement(children: .combine)
            }

            HStack(alignment: .top, spacing: 0) {
                // Who
                VStack(alignment: .leading, spacing: 8) {
                    row("From", labelA) { addressText(\.from, .from) }
                    row("To", labelA) { addressText(\.to, .to) }
                    row("Without", labelA) { text(\.notWords, "Without", prompt: "words to exclude") }
                }
                .frame(width: Columns.date + Columns.gap + Columns.from)
                Color.clear.frame(width: Columns.gap, height: 1)
                // What
                VStack(alignment: .leading, spacing: 8) {
                    row("Subject", labelB) { text(\.subject, "Subject", prompt: "words in the subject") }
                    row("Has words", labelB) { text(\.hasWords, "Has words", prompt: "anywhere in the message") }
                    row("Dates", labelB) { dates }
                }
                // Leading: in a narrow window the dates run a little into the
                // gap after them, rather than push the column left.
                .frame(width: widthB, alignment: .leading)
                Color.clear.frame(width: gapBC, height: 1)
                // Where
                VStack(alignment: .leading, spacing: 8) {
                    row("Folder", labelC) { folderPicker }
                    row("Account", labelC) { accountPicker }
                    flags
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .disabled(blocked)
            .opacity(blocked ? 0.45 : 1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, Columns.inset)
        .padding(.trailing, Columns.inset)
        .padding(.vertical, 12)
        .background(Theme.panel)
        .overlay(alignment: .bottom) { Rule() }
        .overlay(alignment: .topLeading) {
            // Hangs under the From or To field (rows are 24 pt + 8 pt apart,
            // inside 12 pt of padding; the field starts on the From column).
            if case .form(let field) = model.suggestTarget, !model.suggestions.isEmpty, !blocked {
                SuggestionList()
                    .offset(x: Columns.fromX, y: 12 + (field == .from ? 0 : 32) + 24 + 4)
            }
        }
        .onChange(of: focusedAddress) { _, now in
            // Leaving the field closes its list (late, so a click on a row lands first).
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                if case .form(let f) = model.suggestTarget, f != focusedAddress, now != f {
                    model.dismissSuggestions()
                }
            }
        }
    }

    private func row<Content: View>(_ label: String, _ width: CGFloat, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(alignment: .center, spacing: Columns.gap) {
            Text(label.uppercased())
                .font(.system(size: 10.5, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(Theme.slate)
                .lineLimit(1)
                .fixedSize()
                .frame(width: width, alignment: .leading)
                .accessibilityHidden(label.isEmpty)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 24)
    }

    // MARK: Controls

    /// From/To: a text field that offers names and addresses as you type.
    private func addressText(_ key: WritableKeyPath<SearchForm, String>, _ field: AppModel.FormAddress) -> some View {
        text(key, field == .from ? "From" : "To", prompt: "name or address") { model.formAddressEdited(field) }
            .focused($focusedAddress, equals: field)
            .onKeyPress(.downArrow) { model.suggestionCommand(.down, form: field) ? .handled : .ignored }
            .onKeyPress(.upArrow) { model.suggestionCommand(.up, form: field) ? .handled : .ignored }
            .onKeyPress(.return) { model.suggestionCommand(.accept, form: field) ? .handled : .ignored }
            .onKeyPress(.tab) { model.suggestionCommand(.accept, form: field) ? .handled : .ignored }
            .onKeyPress(.escape) { model.suggestionCommand(.dismiss, form: field) ? .handled : .ignored }
    }

    private func text(_ key: WritableKeyPath<SearchForm, String>, _ label: String, prompt: String,
                      edited: @escaping () -> Void = {}) -> some View {
        let value = model.form[keyPath: key]
        return TextField("", text: Binding(
            get: { model.form[keyPath: key] },
            set: { v in
                model.editForm { $0[keyPath: key] = v }
                edited()
            }
        ))
        .textFieldStyle(.roundedBorder)
        .overlay(alignment: .leading) {
            if value.isEmpty {
                Text(prompt)
                    .foregroundStyle(Theme.slate)
                    .padding(.leading, 10)
                    .lineLimit(1)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityLabel(label)
        .accessibilityHint(prompt)
    }

    private var folderPicker: some View {
        let current = model.form.folder ?? ""
        let options = model.folders.contains(current) || current.isEmpty ? model.folders : [current] + model.folders
        return Picker("", selection: Binding(
            get: { current },
            set: { v in model.editForm { $0.folder = v.isEmpty ? nil : v } }
        )) {
            Text("Any folder").tag("")
            Divider()
            ForEach(options, id: \.self) { Text($0).tag($0) }
        }
        .labelsHidden()
        .accessibilityLabel("Folder")
    }

    private var accountPicker: some View {
        let current = model.form.account ?? ""
        let options = model.accountNames.contains(current) || current.isEmpty
            ? model.accountNames : [current] + model.accountNames
        return Picker("", selection: Binding(
            get: { current },
            set: { v in model.editForm { $0.account = v.isEmpty ? nil : v } }
        )) {
            Text("Any account").tag("")
            Divider()
            ForEach(options, id: \.self) { Text($0).tag($0) }
        }
        .labelsHidden()
        .accessibilityLabel("Account")
    }

    private var dates: some View {
        HStack(spacing: 6) {
            OptionalDate(label: "from", date: model.form.after, defaultDate: defaultStart) { d in
                model.editForm { $0.after = d }
            }
            Text("–").foregroundStyle(Theme.slate)
            OptionalDate(label: "through", date: model.form.through, defaultDate: Date()) { d in
                model.editForm { $0.through = d }
            }
        }
        .fixedSize()
    }

    private var defaultStart: Date {
        Calendar.mail.date(byAdding: .year, value: -1, to: Calendar.mail.startOfDay(for: Date()))!
    }

    /// On one line, lined up with the menus above, when there's room; in a
    /// narrow window they take the label's space too, then a second line.
    private var flags: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { attachmentFlag; unreadFlag; flaggedFlag }
                .padding(.leading, labelC + Columns.gap)
                .frame(height: 24)
            HStack(spacing: 14) { attachmentFlag; unreadFlag; flaggedFlag }
                .frame(height: 24)
            VStack(alignment: .leading, spacing: 4) {
                attachmentFlag
                HStack(spacing: 14) { unreadFlag; flaggedFlag }
            }
            .padding(.top, 4)
        }
        .toggleStyle(.checkbox)
    }

    private var attachmentFlag: some View {
        Toggle("Has attachment", isOn: Binding(
            get: { model.form.hasAttachment }, set: { v in model.editForm { $0.hasAttachment = v } })).fixedSize()
    }

    private var unreadFlag: some View {
        Toggle("Unread", isOn: Binding(
            get: { model.form.unread }, set: { v in model.editForm { $0.unread = v } })).fixedSize()
    }

    private var flaggedFlag: some View {
        Toggle("Flagged", isOn: Binding(
            get: { model.form.flagged }, set: { v in model.editForm { $0.flagged = v } })).fixedSize()
    }
}

/// A checkbox that switches a date on or off, a date shown timetable-style,
/// and a button that opens a calendar.
struct OptionalDate: View {
    let label: String
    let date: Date?
    let defaultDate: Date
    let set: (Date?) -> Void
    @StateObject private var calendar = PopoverState()

    var body: some View {
        HStack(spacing: 4) {
            Toggle(isOn: Binding(get: { date != nil }, set: { on in set(on ? defaultDate : nil) })) {
                EmptyView()
            }
            .toggleStyle(.checkbox)
            .labelsHidden()
            .accessibilityLabel("Limit \(label) date")
            Button { calendar.shown.toggle() } label: {
                HStack(spacing: 5) {
                    Text(date.map { $0.formatted(.dateTime.day().month(.abbreviated).year()) }
                         ?? (label == "from" ? "any start" : "today"))
                        .font(.tabular(12.5, date == nil ? .regular : .semibold))
                        .foregroundStyle(date == nil ? Theme.slate : Theme.ink)
                    Image(systemName: "calendar").foregroundStyle(Theme.slate)
                }
                .frame(minWidth: 112, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Choose the \(label) date on a calendar")
            .accessibilityLabel("\(label.capitalized) date: \(date.map { DateText.full($0) } ?? "none")")
            .popover(isPresented: $calendar.shown, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    DatePicker("", selection: binding(date ?? defaultDate), displayedComponents: .date)
                        .datePickerStyle(.graphical)
                        .labelsHidden()
                    HStack {
                        DatePicker("", selection: binding(date ?? defaultDate), displayedComponents: .date)
                            .datePickerStyle(.field)
                            .labelsHidden()
                        Spacer()
                        if date != nil {
                            Button("Clear") { set(nil); calendar.shown = false }
                        }
                    }
                }
                .padding(12)
            }
        }
    }

    private func binding(_ current: Date) -> Binding<Date> {
        Binding(get: { current }, set: { set(Calendar.mail.startOfDay(for: $0)) })
    }
}

@MainActor
final class PopoverState: ObservableObject {
    @Published var shown = false
}
