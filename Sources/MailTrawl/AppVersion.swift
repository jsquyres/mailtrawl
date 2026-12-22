import AppKit

/// Which MailTrawl this is: "0.1.0" for a release, and
/// "0.1.0-dev (a2d0c94, modified)" for any other build.
enum AppVersion {
    static let current = text(Bundle.main.infoDictionary)

    /// `scripts/build-app.sh` records it under a key of our own, because
    /// macOS wants nothing but numbers in the usual ones.
    static func text(_ info: [String: Any]?) -> String {
        info?["MailTrawlVersion"] as? String ?? "unknown"
    }

    /// The standard panel adds the build number in parentheses, which would
    /// only repeat the version: leave it empty.
    static func aboutOptions(_ version: String) -> [NSApplication.AboutPanelOptionKey: Any] {
        [.applicationVersion: version, .version: ""]
    }

    @MainActor static func showAbout() {
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(options: aboutOptions(current))
    }
}
