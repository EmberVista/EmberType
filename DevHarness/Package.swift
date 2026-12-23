// swift-tools-version:5.9
// Dev-only test harness for EmberType's dictation text pipeline.
// Sources/ETHarness symlinks the app's real source files, so tests run the
// shipped code, not a copy. See DevHarness/README.md.
import PackageDescription

let package = Package(
    name: "ETHarness",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(path: "../LocalSpeech"),
    ],
    targets: [
        .executableTarget(
            name: "ETHarness",
            dependencies: [.product(name: "LocalSpeech", package: "LocalSpeech")]
        ),
        .executableTarget(name: "ETDriver"),
        .testTarget(name: "ETHarnessTests", dependencies: ["ETHarness", .product(name: "LocalSpeech", package: "LocalSpeech")]),
    ]
)
