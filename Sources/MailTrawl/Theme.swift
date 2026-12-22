import AppKit
import SwiftUI

/// MailTrawl's timetable palette. Red is reserved for the brand band, the year
/// route and the primary action; it never signals an error.
enum Theme {
    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let v = isDark ? dark : light
            return NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                           blue: CGFloat(v & 0xFF) / 255, alpha: 1)
        })
    }

    /// The one signal red: the top band, the year route and the primary
    /// action, identical in both appearances.
    static let band = dynamic(0xD5001C, 0xD5001C)
    static let signal = band
    /// The page ground: paper white, or near-black in Dark Mode.
    static let ground = dynamic(0xFFFFFF, 0x121314)
    /// Primary text, and the selected row's bar.
    static let ink = dynamic(0x141414, 0xEDEEEF)
    /// Text on an ink bar.
    static let onInk = dynamic(0xFFFFFF, 0x121314)
    /// Ordinary controls (checkboxes, switches, small icons): ink-grey, so
    /// red stays reserved.
    static let control = dynamic(0x2E3338, 0x8C949C)
    /// Text on the band.
    static let onBand = Color.white
    /// Ground of the Fields panel and other secondary surfaces.
    static let panel = dynamic(0xF4F5F6, 0x1C1E20)
    /// Hairline rules.
    static let rule = dynamic(0xE3E5E8, 0x2E3134)
    /// The strong rule under a year header.
    static let heavyRule = dynamic(0x141414, 0xE8E8E8)
    /// Secondary text (slate).
    static let slate = dynamic(0x5B636B, 0x9BA3AB)
    /// Inactive route segments and empty stations.
    static let track = dynamic(0xC9CED3, 0x44494E)
    /// Search-term highlight.
    static let mark = dynamic(0xFFE14D, 0x7A6200)
    /// Warnings (query problems). Never red.
    static let warning = dynamic(0xB25E00, 0xFFB340)
}

extension Font {
    /// Tabular figures: every number in MailTrawl lines up in its column.
    static func tabular(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight).monospacedDigit()
    }
}

/// The supplied brand artwork (Branding/ in the repo; copied into the app's
/// Resources by scripts/build-app.sh).
enum Branding {
    static let welcomeImage: NSImage? = Bundle.main.url(forResource: "MailTrawlWelcome", withExtension: "png")
        .flatMap { NSImage(contentsOf: $0) }

    /// The welcome illustration, or nothing when running outside the app
    /// bundle (e.g. `swift run`).
    @ViewBuilder
    static func welcome(maxWidth: CGFloat) -> some View {
        if let img = welcomeImage {
            Image(nsImage: img)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: maxWidth)
                .accessibilityHidden(true)
        }
    }
}
