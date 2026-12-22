// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "MailTrawl",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "MailTrawlCore", targets: ["MailTrawlCore"]),
        .executable(name: "mailtrawl-cli", targets: ["mailtrawl-cli"]),
    ],
    targets: [
        .target(
            name: "MailTrawlCore",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .executableTarget(name: "mailtrawl-cli", dependencies: ["MailTrawlCore"]),
        .testTarget(name: "MailTrawlCoreTests", dependencies: ["MailTrawlCore"]),
    ],
    swiftLanguageModes: [.v5]
)
