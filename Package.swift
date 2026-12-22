// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "MailTrawl",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "MailTrawlCore", targets: ["MailTrawlCore"]),
        .executable(name: "mailtrawl-cli", targets: ["mailtrawl-cli"]),
        .executable(name: "MailTrawl", targets: ["MailTrawl"]),
    ],
    targets: [
        .target(
            name: "MailTrawlCore",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .executableTarget(name: "mailtrawl-cli", dependencies: ["MailTrawlCore"]),
        .executableTarget(name: "MailTrawl", dependencies: ["MailTrawlCore"]),
        .testTarget(name: "MailTrawlCoreTests", dependencies: ["MailTrawlCore"]),
        .testTarget(name: "MailTrawlTests", dependencies: ["MailTrawl", "MailTrawlCore"]),
    ],
    swiftLanguageModes: [.v5]
)
