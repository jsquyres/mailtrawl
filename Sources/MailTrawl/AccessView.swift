import SwiftUI
import MailTrawlCore

/// Shown when MailTrawl can't read Mail's folder: what's wrong, why, and the
/// exact steps, with buttons that go straight to the right places.
struct AccessView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            BrandBand()
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 8) {
                        Image(nsImage: NSApp.applicationIconImage)
                            .resizable()
                            .frame(width: 64, height: 64)
                            .accessibilityHidden(true)
                        Text("MailTrawl needs Full Disk Access")
                            .font(.system(size: 26, weight: .bold))
                        Text("MailTrawl searches the mail that Mail.app keeps on this Mac. macOS lets an app read Mail's folder only after you turn on Full Disk Access for it. MailTrawl only reads that folder; it never changes your mail.")
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.slate)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    VStack(alignment: .leading, spacing: 0) {
                        Step(number: 1, title: "Open Full Disk Access in System Settings") {
                            Button("Open System Settings") { model.openFullDiskAccessSettings() }
                                .buttonStyle(.borderedProminent)
                                .tint(Theme.signal)
                                .keyboardShortcut(.defaultAction)
                        }
                        Step(number: 2, title: "Turn on MailTrawl in the list",
                             detail: "If MailTrawl isn't listed, click + below the list and choose MailTrawl, or drag it in from Finder.") {
                            Button("Show MailTrawl in Finder") { model.revealAppInFinder() }
                        }
                        Step(number: 3, title: "Come back to MailTrawl",
                             detail: "MailTrawl notices the change by itself. If nothing happens within a few seconds, reopen it.") {
                            HStack(spacing: 10) {
                                HStack(spacing: 6) {
                                    ProgressView().controlSize(.small)
                                    Text("Waiting for access…").foregroundStyle(Theme.slate)
                                }
                                Button("Quit and Reopen") { model.relaunch() }
                            }
                        }
                    }
                }
                .padding(40)
                .frame(maxWidth: 640, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
        .background(Theme.ground)
        .ignoresSafeArea(.container, edges: .top)
    }
}

private struct Step<Actions: View>: View {
    let number: Int
    let title: String
    var detail: String? = nil
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(String(number))
                .font(.tabular(22, .bold))
                .foregroundStyle(Theme.ink)
                .frame(width: 22, alignment: .trailing)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.system(size: 15, weight: .semibold))
                if let detail {
                    Text(detail)
                        .foregroundStyle(Theme.slate)
                        .fixedSize(horizontal: false, vertical: true)
                }
                actions.padding(.top, 4)
            }
        }
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Rectangle().fill(Theme.rule).frame(height: 1) }
    }
}

/// The red band with only the name, for screens without a search.
struct BrandBand: View {
    var body: some View {
        HStack {
            Color.clear.frame(width: 70)
            Text("MailTrawl")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Theme.onBand)
            Spacer()
        }
        .frame(height: 30)
        .padding(.bottom, 14)
        .background(Theme.band)
        .background { WindowDragArea() }
    }
}

struct BlockedView: View {
    let title: String
    let message: String
    let detail: String?

    var body: some View {
        VStack(spacing: 0) {
            BrandBand()
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(Theme.warning)
                Text(title).font(.system(size: 22, weight: .bold))
                Text(message).foregroundStyle(Theme.slate).fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(detail)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Theme.slate)
                        .textSelection(.enabled)
                }
            }
            .padding(40)
            .frame(maxWidth: 600, alignment: .leading)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background(Theme.ground)
        .ignoresSafeArea(.container, edges: .top)
    }
}
