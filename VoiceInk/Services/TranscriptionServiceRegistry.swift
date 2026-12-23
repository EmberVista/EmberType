import Foundation
import SwiftUI
import os

@MainActor
class TranscriptionServiceRegistry {
    private let whisperState: WhisperState
    private let modelsDirectory: URL
    private let logger = Logger(subsystem: "com.embervista.embertype", category: "TranscriptionServiceRegistry")

    private(set) lazy var localTranscriptionService = LocalTranscriptionService(
        modelsDirectory: modelsDirectory,
        whisperState: whisperState
    )
    private(set) lazy var cloudTranscriptionService = CloudTranscriptionService(modelContext: whisperState.modelContext)
    private(set) lazy var nativeAppleTranscriptionService = NativeAppleTranscriptionService()
    private(set) lazy var coreMLTranscriptionService = CoreMLTranscriptionService()

    init(whisperState: WhisperState, modelsDirectory: URL) {
        self.whisperState = whisperState
        self.modelsDirectory = modelsDirectory
    }

    func service(for provider: ModelProvider) -> TranscriptionService {
        switch provider {
        case .local:
            return localTranscriptionService
        case .parakeet, .cohere:
            return coreMLTranscriptionService
        case .nativeApple:
            return nativeAppleTranscriptionService
        default:
            return cloudTranscriptionService
        }
    }

    func transcribe(audioURL: URL, model: any TranscriptionModel, presentLicense: Bool = true) async throws -> String {
        try requireActiveLicense(presentLicense: presentLicense)
        let service = service(for: model.provider)
        let text = try await service.transcribe(audioURL: audioURL, model: model)
        try requireActiveLicense(presentLicense: presentLicense)
        return text
    }

    func transcribeDictation(audioURL: URL, model: any TranscriptionModel) async throws -> String {
        if SpokenPunctuationProcessor.isEnabled, model.provider == .parakeet {
            try requireActiveLicense()
            let text = try await coreMLTranscriptionService.transcribe(
                audioURL: audioURL, model: model, restoringSpokenPunctuation: true
            )
            try requireActiveLicense()
            return text
        }
        return try await transcribe(audioURL: audioURL, model: model)
    }

    /// Gate before capture, before and after inference, and at delivery. Background
    /// warmups must never steal focus or present a purchase screen.
    func requireActiveLicense(presentLicense: Bool = true) throws {
        if MinimumVersion.isUpdateRequired {
            if presentLicense { NotificationCenter.default.post(name: .updateRequired, object: nil) }
            throw TranscriptionError.updateRequired
        }
        whisperState.licenseViewModel.refreshLicenseState()
        guard whisperState.licenseViewModel.canUseApp else {
            if presentLicense { whisperState.licenseViewModel.requestActivation() }
            throw TranscriptionError.trialExpired
        }
    }

    @discardableResult
    func mayBegin() -> Bool {
        do {
            try requireActiveLicense()
            return true
        } catch { return false }
    }

    func cleanup() {
        // Drop the loaded checkpoint. In-flight calls retain their own service.
        coreMLTranscriptionService = CoreMLTranscriptionService()
    }
}
