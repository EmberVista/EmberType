import CoreML
import FluidAudio
import Foundation

public struct SpeechResult: Sendable {
    public struct Token: Sendable {
        public let text: String
        public let start: TimeInterval
        public let end: TimeInterval
        public let confidence: Float
    }

    public let text: String
    public let tokens: [Token]
    public let samples: [Float]
}

/// Each engine owns one loaded checkpoint. Capturing the task before awaiting
/// lets recording warmup and transcription share the same Core ML load.
public actor SpeechEngine {
    enum Backend: Sendable {
        case parakeet(AsrManager)
        case cohere(CoherePipeline.LoadedModels)
    }

    private let store: SpeechStore
    private var loaded: (model: SpeechModel, task: Task<Backend, Error>)?
    private var vad: VadManager?

    public init(store: SpeechStore = .init()) { self.store = store }

    public func warm(_ model: SpeechModel) async throws {
        _ = try await backend(for: model)
    }

    private func backend(for model: SpeechModel) async throws -> Backend {
        if let loaded, loaded.model == model { return try await loaded.task.value }
        let task = Task { try await Self.load(model, from: store) }
        loaded = (model, task)
        do {
            return try await task.value
        } catch {
            if loaded?.task == task { loaded = nil }
            throw error
        }
    }

    static func load(_ model: SpeechModel, from store: SpeechStore) async throws -> Backend {
        guard store.isInstalled(model) else { throw SpeechError.missing(model) }
        let url = store.directory(for: model)
        let models: AsrModels
        switch model {
        case .cohere, .nano:
            let models = try await CoherePipeline.loadModels(
                encoderDir: url, decoderDir: url, vocabDir: url,
                model: model == .nano ? .transcribe2Nano : .transcribe2, wordTimestamps: false)
            return .cohere(models)
        case .v3 where store.legacyDirectory(for: model) != nil:
            models = try loadLegacyV3(from: url)
        case .v3: models = try AsrModels.loadLocal(from: url, version: .v3)
        case .v2: models = try AsrModels.loadLocal(from: url, version: .v2)
        case .ultra: models = try AsrModels.loadLocal(from: url, version: .ultra)
        }
        return .parakeet(AsrManager(models: models))
    }

    // 1.1.x shipped V3 with JointDecision, before JointDecisionv3 added top-K
    // outputs. Automatic detection does not need top-K. Load the original
    // components in place, even on the first launch without a connection.
    private static func loadLegacyV3(from directory: URL) throws -> AsrModels {
        typealias Files = ModelNames.ASR
        let configuration = AsrModels.defaultConfiguration()
        let cpu = MLModelConfiguration()
        cpu.computeUnits = .cpuOnly
        let data = try Data(contentsOf: directory.appendingPathComponent(Files.vocabularyFile))
        let vocabulary = try JSONDecoder().decode([Int: String].self, from: data)
        guard (0..<AsrModelVersion.v3.blankId).allSatisfy({ vocabulary[$0] != nil }) else {
            throw SpeechError.missing(.v3)
        }
        return try AsrModels(
            encoder: MLModel(contentsOf: directory.appendingPathComponent(Files.encoderFile), configuration: configuration),
            preprocessor: MLModel(contentsOf: directory.appendingPathComponent(Files.preprocessorFile), configuration: cpu),
            decoder: MLModel(contentsOf: directory.appendingPathComponent(Files.decoderFile), configuration: configuration),
            joint: MLModel(contentsOf: directory.appendingPathComponent(Files.jointFile), configuration: configuration),
            configuration: configuration, vocabulary: vocabulary, version: .v3)
    }

    public func transcribe(_ url: URL, model: SpeechModel, language: String? = nil, useVAD: Bool = true) async throws -> SpeechResult {
        let backend = try await backend(for: model)
        let samples = try AudioConverter().resampleAudioFile(url)
        guard !samples.isEmpty else { throw SpeechError.invalidAudio }
        try Task.checkCancellation()
        switch backend {
        case .parakeet(let manager):
            var audio = samples
            if useVAD, samples.count >= 20 * 16_000, let detector = voiceDetector(),
               let segments = try? await detector.segmentSpeechAudio(audio), !segments.isEmpty {
                audio = segments.flatMap { $0 }
            }
            Self.trimSilentPartialFrame(&audio)
            var state = try TdtDecoderState()
            let result = try await manager.transcribe(audio, decoderState: &state)
            // Spoken punctuation measures the speech between token emissions.
            // FluidAudio now reports a model duration and compensates for one
            // 80 ms emission frame. Reconstruct the intervals used by 1.1.
            let timings = result.tokenTimings ?? []
            let frame: TimeInterval = 0.08
            let tokens = timings.enumerated().map { index, token in
                let start = token.startTime + frame
                let next = index + 1 < timings.count ? timings[index + 1].startTime + frame : start + frame
                return SpeechResult.Token(text: token.token, start: start, end: max(start + frame, next),
                                          confidence: token.confidence)
            }
            return SpeechResult(text: result.text, tokens: tokens, samples: audio)
        case .cohere(let models):
            let result = try await CoherePipeline().transcribeLong(
                audio: samples, models: models,
                language: language.flatMap(CohereAsrConfig.Language.init(rawValue:)),
                transcriptMode: .verbatim, chunking: .pauseAligned(maxSeconds: 20), skipSilentWindows: true)
            guard result.cappedWindows == 0 else { throw SpeechError.incompleteTranscript }
            return SpeechResult(text: result.text, tokens: [], samples: [])
        }
    }

    // The encoder pads a partial final frame to 80 ms. Avoid adding a
    // blank frame for a silent tail. Never trim a nonzero sample.
    static func trimSilentPartialFrame(_ audio: inout [Float]) {
        let remainder = audio.count % 1_280
        if audio.count > 16_000 + remainder, remainder > 0, audio.suffix(remainder).allSatisfy({ $0 == 0 }) {
            audio.removeLast(remainder)
        }
    }

    private func voiceDetector() -> VadManager? {
        if let vad { return vad }
        guard let url = store.vadURL,
              let model = try? MLModel(contentsOf: url, configuration: AsrModels.defaultConfiguration()) else { return nil }
        let manager = VadManager(config: VadConfig(defaultThreshold: 0.7), vadModel: model)
        vad = manager
        return manager
    }
}
