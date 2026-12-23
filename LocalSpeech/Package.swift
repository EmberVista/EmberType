// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "LocalSpeech",
    platforms: [.macOS(.v14)],
    products: [.library(name: "LocalSpeech", targets: ["LocalSpeech"])],
    dependencies: [
        // ASR and VAD only. Do not link unrelated TTS and diarization components.
        .package(url: "https://github.com/FluidInference/FluidAudio", exact: "0.18.8", traits: [])
    ],
    targets: [.target(name: "LocalSpeech", dependencies: ["FluidAudio"])]
)
