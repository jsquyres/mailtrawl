// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "MailTrawl",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "MailTrawlCore", targets: ["MailTrawlCore"]),
    ],
    targets: [
        .target(
            name: "MailTrawlCore",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .testTarget(name: "MailTrawlCoreTests", dependencies: ["MailTrawlCore"]),
    ],
    swiftLanguageModes: [.v5]
)
