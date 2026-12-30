// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MacCleaner",
    platforms: [.macOS(.v14)],
    targets: [
        // Scan and delete logic. No UI, so it is unit-testable.
        .target(name: "CleanerCore", path: "Sources/CleanerCore"),
        .executableTarget(name: "MacCleaner", dependencies: ["CleanerCore"], path: "Sources/MacCleaner"),
        .testTarget(name: "CleanerCoreTests", dependencies: ["CleanerCore"], path: "Tests/CleanerCoreTests"),
    ]
)
