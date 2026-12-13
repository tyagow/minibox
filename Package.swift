// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MiniBox",
    platforms: [
        .macOS(.v14),
        .iOS(.v17)
    ],
    products: [
        .library(name: "MiniBoxSharedCore", targets: ["MiniBoxSharedCore"]),
        .library(name: "MiniBoxCore", targets: ["MiniBoxCore"]),
        .library(name: "MiniBoxCatalog", targets: ["MiniBoxCatalog"]),
        .library(name: "SnapShotTool", targets: ["SnapShotTool"]),
        .library(name: "PrismTool", targets: ["PrismTool"]),
        .library(name: "TickerTool", targets: ["TickerTool"]),
        .executable(name: "MiniBox", targets: ["MiniBoxApp"])
    ],
    targets: [
        .target(
            name: "MiniBoxSharedCore",
            dependencies: [],
            path: "Sources/MiniBoxSharedCore"
        ),
        .target(
            name: "MiniBoxCore",
            dependencies: ["MiniBoxSharedCore"],
            path: "Sources/MiniBoxCore",
            linkerSettings: [
                .linkedFramework("Carbon"),
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Speech")
            ]
        ),
        .target(
            name: "SnapShotTool",
            dependencies: ["MiniBoxCore"],
            path: "Sources/SnapShotTool",
            linkerSettings: [
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("CoreImage"),
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        ),
        .target(
            name: "PrismTool",
            dependencies: ["MiniBoxCore"],
            path: "Sources/PrismTool",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("WebKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("NaturalLanguage"),
                .linkedFramework("Carbon"),
                .linkedFramework("ApplicationServices")
            ]
        ),
        .target(
            name: "TickerTool",
            dependencies: ["MiniBoxCore"],
            path: "Sources/TickerTool",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon"),
                .linkedFramework("Network"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Speech")
            ]
        ),
        .target(
            name: "MiniBoxCatalog",
            dependencies: [
                "MiniBoxCore",
                "SnapShotTool",
                "PrismTool",
                "TickerTool"
            ],
            path: "Sources/MiniBoxCatalog"
        ),
        .executableTarget(
            name: "MiniBoxApp",
            dependencies: [
                "MiniBoxCore",
                "MiniBoxCatalog",
                "SnapShotTool",
                "PrismTool",
                "TickerTool"
            ],
            path: "Sources/MiniBoxApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        // Invisible windows, no focus and a private pasteboard while tests run.
        .target(name: "QuietTestDesk", path: "Tests/QuietTestDesk", linkerSettings: [.linkedFramework("AppKit")]),
        .testTarget(
            name: "MiniBoxTests",
            dependencies: [
                "QuietTestDesk",
                "MiniBoxSharedCore",
                "MiniBoxCore",
                "MiniBoxCatalog",
                "MiniBoxApp",
                "SnapShotTool",
                "PrismTool",
                "TickerTool"
            ],
            path: "Tests/MiniBoxTests"
        )
    ],
    swiftLanguageModes: [.v6]
)
