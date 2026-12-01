// swift-tools-version: 6.0
import PackageDescription

// Pure Swift package: no third-party dependencies.
// `swift test` runs on macOS; the iOS app links both libraries.
let package = Package(
    name: "ByltaKit",
    defaultLocalization: "sv",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "ByltaEngine", targets: ["ByltaEngine"]),
        .library(name: "SMHIClient", targets: ["SMHIClient"]),
    ],
    targets: [
        // Rule engine + Bayesian learning. Foundation only, no UI, no networking.
        .target(name: "ByltaEngine"),
        // SMHI snow1g forecast + metobs observations -> engine input types.
        .target(name: "SMHIClient", dependencies: ["ByltaEngine"]),
        // Simulation study for the paper (paper/): writes CSVs that the LaTeX figures plot.
        // Run: swift run -c debug ByltaSim ../paper/data
        .executableTarget(name: "ByltaSim", dependencies: ["ByltaEngine"]),
        // Golden test vectors for the Android (Kotlin) port: swift run ByltaGolden ../android/engine/src/test/resources/golden.json
        .executableTarget(name: "ByltaGolden", dependencies: ["ByltaEngine"]),
        .testTarget(name: "ByltaEngineTests", dependencies: ["ByltaEngine"]),
        .testTarget(
            name: "SMHIClientTests",
            dependencies: ["SMHIClient"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
