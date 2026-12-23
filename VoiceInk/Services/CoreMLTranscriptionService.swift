import Foundation
import LocalSpeech

@MainActor
final class CoreMLTranscriptionService: TranscriptionService {
    private let engine = SpeechEngine()

    func loadModel(for model: CoreMLSpeechModel) async throws {
        try await engine.warm(model.checkpoint)
    }

    func transcribe(audioURL: URL, model: any TranscriptionModel) async throws -> String {
        try await transcribe(audioURL: audioURL, model: model, restoringSpokenPunctuation: false)
    }

    func transcribe(audioURL: URL, model: any TranscriptionModel, restoringSpokenPunctuation: Bool) async throws -> String {
        guard let model = model as? CoreMLSpeechModel else { throw WhisperStateError.modelLoadFailed }
        let language = UserDefaults.standard.string(forKey: "SelectedLanguage") ?? "en"
        let result = try await engine.transcribe(
            audioURL, model: model.checkpoint, language: language,
            useVAD: UserDefaults.standard.object(forKey: "IsVADEnabled") as? Bool ?? true)
        guard restoringSpokenPunctuation, !result.tokens.isEmpty else { return result.text }
        let tokens = result.tokens.map {
            SpokenPunctuationProcessor.TimedToken(text: $0.text, start: $0.start, end: $0.end)
        }
        return SpokenPunctuationProcessor.restoreSpokenPunctuationWords(tokens: tokens, samples: result.samples) ?? result.text
    }
}
