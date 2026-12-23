import Foundation
import AVFoundation
@main
enum Run {
    static func main() async throws {
        let language = ProcessInfo.processInfo.environment["ETHARNESS_LANGUAGE"] ?? "en"
        guard CommandLine.arguments.count > 2, await VADModelManager.shared.getModelPath() != nil else { exit(2) }
        UserDefaults.standard.register(defaults: ["SelectedLanguage": language, "IsVADEnabled": true])
        guard UserDefaults.standard.string(forKey: "SelectedLanguage") == language,
              UserDefaults.standard.bool(forKey: "IsVADEnabled") else { exit(2) }
        let context = try await WhisperContext.createContext(path: CommandLine.arguments[1])
        if CommandLine.arguments[2] == "--check-languages" {
            let file = URL(fileURLWithPath: CommandLine.arguments[1]).lastPathComponent
            let englishOnly = file.hasSuffix(".en.bin")
            let modern = file.hasPrefix("ggml-large-v3")
            let expected = englishOnly ? ["en", "en", "en", "en"] : ["en", "ja", modern ? "yue" : "auto", "auto"]
            for (code, target) in zip(["en","ja","yue","auto"],expected) {
                let actual = await context.languageForModel(code)
                guard actual == target else {
                    print("FAIL", file, code, actual, target)
                    exit(1)
                }
            }
            print("PASS", file, "language selection")
            return
        }
        let effective = await context.languageForModel(language)
        guard effective == language else { exit(2) }
        for name in CommandLine.arguments.dropFirst(2) {
            let url = URL(fileURLWithPath: name)
            let file = try AVAudioFile(forReading: url)
            let pcm = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
            try file.read(into: pcm)
            let samples = Array(UnsafeBufferPointer(start: pcm.floatChannelData![0], count: Int(pcm.frameLength)))
            let start = Date()
            guard await context.fullTranscribe(samples: samples) else { throw WhisperStateError.transcriptionFailed }
            let raw = await context.getTranscription()
            let result = ["file": url.lastPathComponent, "raw": raw, "seconds": String(Date().timeIntervalSince(start))]
            let json = try JSONSerialization.data(withJSONObject: result,options:[.sortedKeys])
            FileHandle.standardError.write(Data([10]) + json + Data([10]))
        }
    }
}
