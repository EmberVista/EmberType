import Foundation
import LocalSpeech

// Use exactly the same on-disk model loader, audio reader, VAD, and decoder as the app.
let args = CommandLine.arguments
let models: [String: SpeechModel] = ["v2": .v2, "v3": .v3, "ultra": .ultra, "nano": .nano, "cohere": .cohere]
guard args.count >= 3, let model = models[args[1]] else {
    FileHandle.standardError.write(Data("usage: ETHarness v2|v3|ultra|nano|cohere files...\n".utf8))
    exit(2)
}
let env = ProcessInfo.processInfo.environment
let store: SpeechStore
if let directory = env["ETHARNESS_MODELS"] {
    let root = URL(fileURLWithPath: directory)
    store = SpeechStore(root: root, legacyRoot: root, legacyModels: [.v2, .v3])
} else {
    // The CLI has its own preferences domain. Include original app caches.
    let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    store = SpeechStore(root: support.appendingPathComponent("com.embervista.EmberType/SpeechModels"),
                        legacyRoot: support.appendingPathComponent("FluidAudio/Models"), legacyModels: [.v2, .v3])
}
if env["ETHARNESS_DOWNLOAD"] == "1" {
    guard env["ETHARNESS_MODELS"] != nil else { exit(2) }
    do {
        try await store.download(model) { _ in }
    } catch {
        FileHandle.standardError.write(Data("Download failed for \(model.displayName). \(error.localizedDescription)\n".utf8))
        exit(1)
    }
}
let engine = SpeechEngine(store: store)
var failed = false
for path in args.dropFirst(2) {
    let url = URL(fileURLWithPath: path)
    var obj: [String: String] = ["file": url.lastPathComponent]
    do {
        let start = Date()
        let result = try await engine.transcribe(url, model: model, language: env["ETHARNESS_LANGUAGE"])
        obj["seconds"] = String(Date().timeIntervalSince(start))
        if env["ETHARNESS_TOKENS"] == "1" {
            print("## \(path)\n\(result.text)")
            for t in result.tokens {
                print(String(format: "%6.2f %6.2f %5.2f  %@", t.start, t.end, t.confidence, t.text))
            }
            continue
        }
        let tokens = result.tokens.map {
            SpokenPunctuationProcessor.TimedToken(text: $0.text, start: $0.start, end: $0.end)
        }
        let restored = SpokenPunctuationProcessor.restoreSpokenPunctuationWords(tokens: tokens, samples: result.samples) ?? result.text
        let filtered = TranscriptionOutputFilter.filter(restored).trimmingCharacters(in: .whitespacesAndNewlines)
        obj["raw"] = result.text
        obj["restored"] = restored
        obj["mid"] = SpokenPunctuationProcessor.process(filtered, capitalizeFirstWord: false)
        obj["start"] = SpokenPunctuationProcessor.process(filtered, capitalizeFirstWord: true)
    } catch {
        failed = true
        obj["error"] = "\(error)"
    }
    let json = try JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])
    print(String(decoding: json, as: UTF8.self))
}
if failed { exit(1) }
