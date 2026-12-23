// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "SnapPin",
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "SnapPinCore", targets: ["SnapPinCore"]),
        .executable(name: "SnapPin", targets: ["SnapPin"])
    ],
    targets: [
        .target(
            name: "SnapPinCore",
            path: "Sources/SnapPinCore"
        ),
        .executableTarget(
            name: "SnapPin",
            dependencies: ["SnapPinCore"],
            path: "Sources/SnapPin",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("Vision"),
                .linkedFramework("NaturalLanguage"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("CoreImage"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        ),
        .testTarget(
            name: "SnapPinCoreTests",
            dependencies: ["SnapPinCore", "SnapPin"],
            path: "Tests/SnapPinCoreTests"
        )
    ]
)
