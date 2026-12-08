// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "FoldDisplayHost",
    platforms: [.macOS(.v14)],
    targets: [
        // Declares the private CGVirtualDisplay classes so Swift can call them.
        .target(name: "CVD", path: "Sources/CVD"),
        .executableTarget(
            name: "fold-display",
            dependencies: ["CVD"],
            path: "Sources/fold-display"
        ),
        .executableTarget(
            name: "spike-capture",
            dependencies: ["CVD"],
            path: "Sources/spike-capture"
        ),
    ],
    swiftLanguageVersions: [.v5]
)
