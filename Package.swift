// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MiniBox",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "MiniBoxCore", targets: ["MiniBoxCore"]),
        .library(name: "MiniBoxCatalog", targets: ["MiniBoxCatalog"]),
        .library(name: "SnapShotTool", targets: ["SnapShotTool"]),
        .library(name: "PrismTool", targets: ["PrismTool"]),
        .library(name: "DigestTool", targets: ["DigestTool"]),
        .library(name: "TickerTool", targets: ["TickerTool"]),
        .executable(name: "MiniBox", targets: ["MiniBoxApp"])
    ],
    targets: [
        .target(
            name: "MiniBoxCore",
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
            name: "DigestTool",
            dependencies: ["MiniBoxCore"],
            path: "Sources/DigestTool",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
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
                "DigestTool",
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
                "DigestTool",
                "TickerTool"
            ],
            path: "Sources/MiniBoxApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .testTarget(
            name: "MiniBoxTests",
            dependencies: [
                "MiniBoxCore",
                "MiniBoxCatalog",
                "SnapShotTool",
                "PrismTool",
                "DigestTool",
                "TickerTool"
            ],
            path: "Tests/MiniBoxTests"
        )
    ],
    swiftLanguageModes: [.v6]
)
