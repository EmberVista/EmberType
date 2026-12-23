import Foundation
import SwiftData
import os

enum CloudTranscriptionError: Error, LocalizedError {
    case unsupportedProvider
    case missingAPIKey
    case invalidAPIKey
    case audioFileNotFound
    case apiRequestFailed(statusCode: Int)
    case networkError(Error)
    case noTranscriptionReturned
    case dataEncodingError
    
    var errorDescription: String? {
        switch self {
        case .unsupportedProvider:
            return "The model provider is not supported by this service."
        case .missingAPIKey:
            return "API key for this service is missing. Please configure it in the settings."
        case .invalidAPIKey:
            return "The provided API key is invalid."
        case .audioFileNotFound:
            return "The audio file to transcribe could not be found."
        // A provider may echo words, audio metadata or credentials in an
        // error body. Keep diagnostics useful without persisting that content.
        case .apiRequestFailed(401), .apiRequestFailed(403):
            return "The transcription service denied access. Check the API key and model permissions."
        case .apiRequestFailed(413):
            return "This audio is too large for the provider. Try a shorter clip or a local model."
        case .apiRequestFailed(429):
            return "The provider’s usage limit was reached. Try again later or choose a local model."
        case .apiRequestFailed(504):
            return "The transcription service timed out. Try again or choose a local model."
        case .apiRequestFailed(let statusCode):
            return "The transcription service returned error \(statusCode). Try again or choose a local model."
        case .networkError(let error):
            return "A network error occurred: \(error.localizedDescription)"
        case .noTranscriptionReturned:
            return "The API returned an empty or invalid response."
        case .dataEncodingError:
            return "Failed to encode the request body."
        }
    }
}

class CloudTranscriptionService: TranscriptionService {
    private let modelContext: ModelContext

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    private lazy var groqService = GroqTranscriptionService()
    private lazy var elevenLabsService = ElevenLabsTranscriptionService()
    private lazy var deepgramService = DeepgramTranscriptionService()
    private lazy var mistralService = MistralTranscriptionService()
    private lazy var geminiService = GeminiTranscriptionService()
    private lazy var openAICompatibleService = OpenAICompatibleTranscriptionService()
    private lazy var sonioxService = SonioxTranscriptionService(modelContext: modelContext)
    
    func transcribe(audioURL: URL, model: any TranscriptionModel) async throws -> String {
        var text: String
        
        switch model.provider {
        case .groq:
            text = try await groqService.transcribe(audioURL: audioURL, model: model)
        case .elevenLabs:
            text = try await elevenLabsService.transcribe(audioURL: audioURL, model: model)
        case .deepgram:
            text = try await deepgramService.transcribe(audioURL: audioURL, model: model)
        case .mistral:
            text = try await mistralService.transcribe(audioURL: audioURL, model: model)
        case .gemini:
            text = try await geminiService.transcribe(audioURL: audioURL, model: model)
        case .soniox:
            text = try await sonioxService.transcribe(audioURL: audioURL, model: model)
        case .custom:
            guard let customModel = model as? CustomCloudModel else {
                throw CloudTranscriptionError.unsupportedProvider
            }
            text = try await openAICompatibleService.transcribe(audioURL: audioURL, model: customModel)
        default:
            throw CloudTranscriptionError.unsupportedProvider
        }
        
        return text
    }

    

} 