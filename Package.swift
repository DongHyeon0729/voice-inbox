// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "VoiceInbox",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "VoiceInbox"),
        .testTarget(name: "VoiceInboxTests", dependencies: ["VoiceInbox"])
    ]
)
