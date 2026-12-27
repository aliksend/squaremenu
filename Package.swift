// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "SquareMenu",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "SquareMenu",
            path: "Sources/SquareMenu",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("EventKit"),
                .linkedFramework("SwiftUI"),
            ]
        ),
    ]
)
