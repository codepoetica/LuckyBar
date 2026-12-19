// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "LuckyBar",
    platforms: [.macOS(.v12)],
    targets: [
        // libproc.h is not exposed to plain Swift; CI builds through SwiftPM,
        // so the header ships as a C target. Locally swiftc takes
        // -import-objc-header Sources/LuckyBar/bridge.h instead (same content).
        .target(name: "CProcBridge", publicHeadersPath: "include"),
        .executableTarget(name: "LuckyBar", dependencies: ["CProcBridge"]),
        .executableTarget(name: "LuckyBarLoginHelper", path: "Sources/LoginHelper"),
    ]
)
