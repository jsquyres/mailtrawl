import ServiceManagement
import SwiftUI
import MailTrawlCore

struct SettingsView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Form {
            Section {
                if model.accounts.isEmpty {
                    Text("No Mail accounts found.").foregroundStyle(.secondary)
                }
                ForEach(model.accounts) { acct in
                    Toggle(isOn: Binding(get: { acct.included }, set: { model.setIncluded(acct.id, $0) })) {
                        HStack {
                            Text(acct.name)
                            Spacer()
                            Text(acct.included ? "\(acct.indexedCount.formatted()) messages" : "not indexed")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                }
            } header: {
                Text("Accounts to index")
            } footer: {
                Text("Turning an account off removes its messages from MailTrawl's index (Mail is not affected). Accounts added to Mail later are indexed automatically.")
                    .foregroundStyle(.secondary)
            }

            Section("Results") {
                Toggle("Include Trash, Junk and Spam folders", isOn: $model.includeHidden)
            }

            Section {
                Toggle("Also use Contacts", isOn: $model.useContacts)
                ContactsStatus()
            } header: {
                Text("Name and address suggestions")
            } footer: {
                Text("Suggestions come from the mail you already have. With Contacts on, they also match the names and nicknames on your contact cards, and offer each card's addresses as one choice. MailTrawl only reads Contacts.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("\(AppModel.quickSearchShortcut) opens MailTrawl from any app", isOn: $model.quickSearchEnabled)
                Picker("\(AppModel.quickSearchShortcut) opens", selection: $model.hotKeyTarget) {
                    ForEach(AppModel.HotKeyTarget.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .disabled(!model.quickSearchEnabled)
                if let failure = model.hotKeyFailure {
                    Text("\(AppModel.quickSearchShortcut) isn't available: \(failure)")
                        .foregroundStyle(Theme.warning)
                }
                Toggle("Open MailTrawl at login", isOn: Binding(
                    get: { model.opensAtLogin }, set: { model.opensAtLogin = $0 }))
                if model.loginItemNeedsApproval {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Allow MailTrawl in System Settings › General › Login Items.")
                            .foregroundStyle(Theme.warning)
                        Spacer()
                        Button("Open System Settings") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
                if let err = model.loginItemError {
                    Text("Couldn't change the login item: \(err)").foregroundStyle(Theme.warning)
                }
            } header: {
                Text("Menu bar")
            } footer: {
                Text("MailTrawl lives in the menu bar. Closing its window leaves it running, so the index stays current; quit from the menu bar icon. Quick search is a small panel over the app you're in: type, then Return opens the message in Mail.")
                    .foregroundStyle(.secondary)
            }

            Section("Index") {
                LabeledContent("Location") {
                    Text(model.service?.store.path ?? "—")
                        .textSelection(.enabled)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
                LabeledContent("Messages") {
                    Text(model.status.messageCount.formatted())
                }
                HStack {
                    Spacer()
                    Button("Re-check All Messages") { model.recheckEverything() }
                        .help("Compare every message file with the index. Normally MailTrawl does this at launch and every 30 minutes.")
                }
            }

            Section {
                LabeledContent("Version") {
                    Text(AppVersion.current).textSelection(.enabled)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { model.refreshLists() }
    }
}

/// What the Contacts setting is doing, and the way out when access is denied.
private struct ContactsStatus: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        switch model.contactsState {
        case .off:
            EmptyView()
        case .asking:
            Text("Waiting for you to allow access to Contacts…").foregroundStyle(.secondary)
        case .loading:
            Text("Reading Contacts…").foregroundStyle(.secondary)
        case .loaded(let cards, let matched, _):
            Text("\(cards.formatted()) \(cards == 1 ? "contact has" : "contacts have") email addresses; \(matched.formatted()) \(matched == 1 ? "appears" : "appear") in your mail.")
                .foregroundStyle(.secondary)
                .monospacedDigit()
        case .failed(let message):
            Text("Couldn't read Contacts: \(message)").foregroundStyle(Theme.warning)
        case .denied:
            HStack(alignment: .firstTextBaseline) {
                Text("MailTrawl isn't allowed to read Contacts. Allow it in System Settings › Privacy & Security › Contacts.")
                    .foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Open System Settings") { NSWorkspace.shared.open(ContactsSource.settingsURL) }
            }
        }
    }
}

struct SyntaxHelp: View {
    private let rows: [(String, String)] = [
        ("red slippers", "both words, anywhere in the message"),
        ("\"red slippers\"", "exact phrase"),
        ("subject:slippers", "word in the subject"),
        ("subject:\"red slippers\"", "phrase in the subject"),
        ("subject:(red slippers)", "both words in the subject"),
        ("from:\"Sean Lee\"", "by name: any of that person's addresses"),
        ("from:sean@example.com", "that one address"),
        ("to:jeff  cc:bob", "recipients (to: includes cc)"),
        ("body:invoice  attachment:pdf", "body text; attachment file names"),
        ("invoic*", "words starting with “invoic”"),
        ("a OR b   a | b", "either one"),
        ("-word  -from:amazon", "exclude"),
        ("( … )", "grouping"),
        ("folder:2024  in:Archive", "folder path contains"),
        ("account:iCloud", "account name contains"),
        ("after:2020-03  before:2021", "on/after, before (YYYY, YYYY-MM, YYYY-MM-DD)"),
        ("date:2019  date:2019..2021", "within a year, month, day or range"),
        ("newer_than:2w  older_than:1y", "relative: d, w, m, y"),
        ("has:attachment", "has attachments"),
        ("is:unread  is:read  is:flagged", "status"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Search syntax").font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 5) {
                ForEach(rows, id: \.0) { row in
                    GridRow {
                        Text(row.0).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                        Text(row.1).font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            Text("Terms are combined with AND. As you type a value, MailTrawl suggests people, accounts, folders, dates and statuses. Open a result with a double-click or Return.")
                .fixedSize(horizontal: false, vertical: true)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        // A fixed width: the closing note wraps to the table's width, and
        // the popover's height is measured at that width rather than at the
        // note's narrowest (which left a tall popover with empty space).
        .frame(width: 540, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
    }
}
