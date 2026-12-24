// swift-tools-version: 6.0
import PackageDescription

let coreLibrary = "\(Context.packageDirectory)/../core/target/aarch64-apple-darwin/release"

let package = Package(
    name: "AeroBuds",
    platforms: [.macOS(.v14)],
    targets: [
        .target(
            name: "CBridge",
            path: "Sources/CBridge",
            sources: ["bt_macos.m"],
            publicHeadersPath: "include",
            // bt_macos.m does its own retain and release.
            cSettings: [.unsafeFlags(["-fno-objc-arc"])],
            linkerSettings: [.linkedFramework("IOBluetooth"), .linkedFramework("Foundation")]
        ),
        .executableTarget(
            name: "AeroBuds",
            dependencies: ["CBridge"],
            path: "Sources/AeroBuds",
            linkerSettings: [
                .unsafeFlags(["-L\(coreLibrary)", "-lbuds_core"]),
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("CoreBluetooth"),
                .linkedFramework("ServiceManagement")
            ]
        )
    ],
    swiftLanguageModes: [.v5]
)
