// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Dork",
    platforms: [.macOS(.v14)],
    targets: [
        // Built from vendor/ghostty; see docs/setup.md.
        .binaryTarget(name: "GhosttyKit", path: "vendor/ghostty/macos/GhosttyKit.xcframework"),
        .executableTarget(
            name: "Dork",
            dependencies: ["GhosttyKit"],
            path: "Sources/Dork",
            linkerSettings: [
                .linkedLibrary("c++"),
                .linkedFramework("Carbon"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("CoreText"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("IOKit"),
                .linkedFramework("IOSurface"),
                .linkedFramework("UniformTypeIdentifiers"),
            ]
        ),
    ]
)
