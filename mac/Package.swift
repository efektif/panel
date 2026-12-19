// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Panel",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Panel",
            path: "Sources/Panel",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Security"),
                .linkedLibrary("sqlite3"),
                .linkedFramework("EventKit"),
                .linkedFramework("IOKit"),
            ]
        )
    ]
)
