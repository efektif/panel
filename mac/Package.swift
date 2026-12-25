// swift-tools-version:5.9
import PackageDescription

// PanelCore holds everything that needs no Apple framework, so `swift test`
// also runs on Linux. The app itself builds on macOS only.
var targets: [Target] = [
    .target(name: "PanelCore", path: "Sources/PanelCore"),
    .testTarget(name: "PanelCoreTests", dependencies: ["PanelCore"], path: "Tests/PanelCoreTests"),
]

#if os(macOS)
targets.append(
    .executableTarget(
        name: "Panel",
        dependencies: ["PanelCore"],
        path: "Sources/Panel",
        linkerSettings: [
            .linkedFramework("AppKit"),
            .linkedFramework("SwiftUI"),
            .linkedFramework("Security"),
            .linkedFramework("Carbon"),
            .linkedLibrary("sqlite3"),
            .linkedFramework("EventKit"),
            .linkedFramework("IOKit"),
        ]
    )
)
#endif

let package = Package(name: "Panel", platforms: [.macOS(.v14)], targets: targets)
