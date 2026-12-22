import SwiftUI
import MailTrawlCore

/// The selected message, enough to confirm it's the right one before
/// opening it in Mail.
struct PreviewPane: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Group {
            switch model.preview {
            case .none:
                placeholder("Select a message to see it here.\nReturn or double-click opens it in Mail.")
            case .loading:
                if let hit = model.hit(model.selection) {
                    ScrollView { header(hit: hit, message: nil).padding(24) }
                } else {
                    Color.clear
                }
            case .message(let m):
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if let hit = model.hit(model.selection) { header(hit: hit, message: m) }
                        Rectangle().fill(Theme.rule).frame(height: 1).padding(.vertical, 16)
                        MessageBody(text: m.body, terms: model.highlightTerms)
                            .equatable()
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            case .notDownloaded:
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if let hit = model.hit(model.selection) { header(hit: hit, message: nil) }
                        Text("Mail hasn't downloaded this message's text yet. Open it in Mail to download it.")
                            .foregroundStyle(Theme.slate)
                    }
                    .padding(24)
                }
            case .unavailable(let why):
                placeholder(why)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.ground)
    }

    private func placeholder(_ s: String) -> some View {
        Text(s)
            .multilineTextAlignment(.center)
            .foregroundStyle(Theme.slate)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func header(hit: SearchHit, message m: ParsedMessage?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(Highlight.display(hit.subject.isEmpty ? "(no subject)" : hit.subject))
                .font(.system(size: 20, weight: .bold))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)

            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 4) {
                row("From", m?.from.map(\.display).joined(separator: ", ") ?? hit.fromDisplay)
                if let m, !m.to.isEmpty { row("To", m.to.map(\.display).joined(separator: ", ")) }
                if let m, !m.cc.isEmpty { row("Cc", m.cc.map(\.display).joined(separator: ", ")) }
                row("Date", DateText.full(hit.date))
                row("Folder", "\(hit.accountName) · \(hit.folder)")
                if let m, !m.attachmentNames.isEmpty {
                    row("Files", m.attachmentNames.joined(separator: ", "))
                }
            }

            HStack(spacing: 8) {
                Button {
                    model.open(hit.id)
                } label: {
                    Label("Open in Mail", systemImage: "arrow.up.forward.app")
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.signal)
                .keyboardShortcut("o", modifiers: .command)
                .disabled(hit.mailURL == nil)
                .help(hit.mailURL == nil ? "This message has no Message-ID, so Mail can't open it directly." : "Open in Mail (⌘O)")
                Button("Copy Link") { model.copyMessageLink(hit.id) }
                    .disabled(hit.mailURL == nil)
            }
            .padding(.top, 2)
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label.uppercased())
                .font(.system(size: 10.5, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(Theme.slate)
                .gridColumnAlignment(.trailing)
            Text(value)
                .font(.system(size: 12.5))
                .textSelection(.enabled)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The message text with links and marked search terms. Separate from the
/// pane, and compared by its inputs, so that marking up a long message is
/// redone only when the message or the terms change, not on every model
/// update (indexing progress, typing, arrowing through suggestions).
private struct MessageBody: View, Equatable {
    let text: String
    let terms: [String]

    var body: some View {
        Text(Highlight.attributed(text.isEmpty ? "(This message has no text.)" : text, terms, links: true))
            .font(.system(size: 13.5))
            .lineSpacing(3)
            .textSelection(.enabled)
            .frame(maxWidth: 560, alignment: .leading)
    }
}
