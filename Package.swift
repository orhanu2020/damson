// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Damson",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Damson", targets: ["DamsonApp"])
    ],
    dependencies: [
        .package(url: "https://github.com/hummingbird-project/hummingbird.git", from: "2.20.0"),
        .package(url: "https://github.com/hummingbird-project/hummingbird-websocket.git", from: "2.8.0"),
        .package(url: "https://github.com/apple/swift-http-types.git", from: "1.0.0"),
        .package(url: "https://github.com/apple/swift-log.git", from: "1.5.0"),
    ],
    targets: [
        // Tiny shared utilities (locking, app paths). No dependencies.
        .target(name: "DamsonSupport"),
        // Vendor-agnostic model layer: neutral types, LLMProvider protocol, Claude + Ollama adapters.
        .target(name: "DamsonProviders", dependencies: ["DamsonSupport"]),
        // SQLite event/task store and Keychain wrapper.
        .target(name: "DamsonStore", dependencies: ["DamsonSupport"]),
        // Tool protocol, policy gate (Observe/Change approvals), shell/files/web/browser/MCP tools.
        .target(name: "DamsonTools", dependencies: ["DamsonSupport", "DamsonProviders"]),
        // Orchestrator: classifier, planner, scheduler, helper agents, reporter, event bus, engine.
        .target(name: "DamsonCore", dependencies: ["DamsonSupport", "DamsonProviders", "DamsonStore", "DamsonTools"]),
        // Headless app model: projects, company, chat, approvals, settings. No UI. Used by the SwiftUI app and the web server.
        .target(name: "DamsonService", dependencies: ["DamsonSupport", "DamsonProviders", "DamsonStore", "DamsonTools", "DamsonCore"]),
        // Local web server: the browser UI's API (REST + WebSocket) on 127.0.0.1, with session, Host and Origin checks.
        .target(name: "DamsonServer", dependencies: [
            "DamsonSupport", "DamsonTools", "DamsonCore", "DamsonService",
            .product(name: "Hummingbird", package: "hummingbird"),
            .product(name: "HummingbirdWebSocket", package: "hummingbird-websocket"),
            .product(name: "HTTPTypes", package: "swift-http-types"),
            .product(name: "Logging", package: "swift-log"),
        ], resources: [.copy("Resources/web-placeholder")]),
        // Voice: wake word, speech-to-text, text-to-speech, conversation controller.
        .target(name: "DamsonVoice", dependencies: ["DamsonSupport"]),
        // SwiftUI: chat, Kanban board, settings, approvals, menu bar.
        .target(name: "DamsonUI", dependencies: ["DamsonSupport", "DamsonProviders", "DamsonStore", "DamsonTools", "DamsonCore", "DamsonService", "DamsonVoice"]),
        .executableTarget(name: "DamsonApp", dependencies: ["DamsonUI"]),
        .testTarget(
            name: "DamsonTests",
            dependencies: ["DamsonSupport", "DamsonProviders", "DamsonStore", "DamsonTools", "DamsonCore", "DamsonService", "DamsonServer", "DamsonVoice",
                           .product(name: "HummingbirdTesting", package: "hummingbird"),
                           .product(name: "HummingbirdWSTesting", package: "hummingbird-websocket"),
                           .product(name: "HummingbirdWSClient", package: "hummingbird-websocket"),
                           .product(name: "HTTPTypes", package: "swift-http-types")]
        ),
    ]
)
