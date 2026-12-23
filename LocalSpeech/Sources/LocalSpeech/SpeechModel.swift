import FluidAudio
import Foundation

/// Raw values are persisted in preferences and Power Modes. Never infer a
/// checkpoint from a substring or silently substitute a different model.
public enum SpeechModel: String, CaseIterable, Sendable {
    case v2 = "parakeet-tdt-0.6b-v2"
    case v3 = "parakeet-tdt-0.6b-v3"
    case ultra = "parakeet-ultra"
    case nano = "cohere-transcribe-2.0-nano"
    case cohere = "cohere-transcribe-2.0"

    public var displayName: String {
        switch self {
        case .v2: "Parakeet V2"
        case .v3: "Parakeet V3"
        case .ultra: "Parakeet Ultra"
        case .nano: "Cohere Transcribe 2 Nano"
        case .cohere: "Cohere Transcribe 2"
        }
    }

    public var languages: Set<String> {
        switch self {
        case .v2: ["en"]
        case .v3, .ultra:
            ["bg", "hr", "cs", "da", "nl", "en", "et", "fi", "fr", "de", "el", "hu", "it",
             "lv", "lt", "mt", "pl", "pt", "ro", "sk", "sl", "es", "sv", "ru", "uk"]
        case .nano, .cohere: Set(CohereAsrConfig.Language.allCases.map(\.rawValue))
        }
    }

    public var isCohere: Bool { self == .nano || self == .cohere }

    var repo: Repo {
        switch self {
        case .v2: .parakeetV2
        case .v3: .parakeetV3
        case .ultra: .parakeetUltra
        case .nano: .cohereTranscribe2NanoCoreml
        case .cohere: .cohereTranscribe2Coreml
        }
    }

    var requiredFiles: Set<String> {
        switch self {
        case .v2: return ModelNames.ASR.requiredModels.union([ModelNames.ASR.vocabularyFile])
        case .v3, .ultra:
            return ModelNames.ASR.requiredModelsV3().union([ModelNames.ASR.vocabularyFile])
        case .nano, .cohere:
            // "base" omits the optional word-alignment head and its tokenizer.
            typealias Files = ModelNames.CohereTranscribe
            let files = self == .nano ? Files.requiredModelsNanoWithWordTimestamps : Files.requiredModelsWithWordTimestamps
            return files.subtracting([Files.alignmentHeadCompiledFile, Files.alignmentTokenizer])
        }
    }
}
