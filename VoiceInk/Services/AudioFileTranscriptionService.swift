import Foundation
import SwiftUI
import AVFoundation
import SwiftData
import os

@MainActor
class AudioTranscriptionService: ObservableObject {
    @Published var isTranscribing = false
    @Published var currentError: TranscriptionError?

    private let modelContext: ModelContext
    private let enhancementService: AIEnhancementService?
    private let whisperState: WhisperState
    private let promptDetectionService = PromptDetectionService()
    private let logger = Logger(subsystem: "com.embervista.embertype", category: "AudioTranscriptionService")
    private let serviceRegistry: TranscriptionServiceRegistry
    
    enum TranscriptionError: Error {
        case noAudioFile
        case transcriptionFailed
        case modelNotLoaded
        case invalidAudioFormat
    }
    
    init(modelContext: ModelContext, whisperState: WhisperState) {
        self.modelContext = modelContext
        self.whisperState = whisperState
        self.enhancementService = whisperState.enhancementService
        self.serviceRegistry = TranscriptionServiceRegistry(whisperState: whisperState, modelsDirectory: whisperState.modelsDirectory)
    }
    
    func retranscribeAudio(from url: URL, using model: any TranscriptionModel) async throws -> Transcription {
        try serviceRegistry.requireActiveLicense()
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw TranscriptionError.noAudioFile
        }
        
        let enhance = enhancementService?.isEnhancementEnabled == true
        isTranscribing = true
        currentError = nil
        defer {
            isTranscribing = false
            serviceRegistry.cleanup()
        }
        
        do {
            let transcriptionStart = Date()
            var text = try await serviceRegistry.transcribeDictation(audioURL: url, model: model)
            let transcriptionDuration = Date().timeIntervalSince(transcriptionStart)
            text = TranscriptionOutputFilter.filter(text)
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)

            let powerModeManager = PowerModeManager.shared
            let activePowerModeConfig = powerModeManager.currentActiveConfiguration
            let powerModeName = (activePowerModeConfig?.isEnabled == true) ? activePowerModeConfig?.name : nil
            let powerModeEmoji = (activePowerModeConfig?.isEnabled == true) ? activePowerModeConfig?.emoji : nil

            if SpokenPunctuationProcessor.isEnabled {
                // Re-transcribing a dictation: no cursor to fit into, so start as a sentence.
                text = SpokenPunctuationProcessor.process(text, capitalizeFirstWord: true)
            } else if UserDefaults.standard.object(forKey: "IsTextFormattingEnabled") as? Bool ?? true {
                text = WhisperTextFormatter.format(text)
            }

            text = WordReplacementService.shared.applyReplacements(to: text, using: modelContext)
            logger.notice("✅ Word replacements applied")

            let audioAsset = AVURLAsset(url: url)
            let duration = CMTimeGetSeconds(try await audioAsset.load(.duration))
            let transcription = Transcription(
                text: text,
                duration: duration,
                transcriptionModelName: model.displayName,
                transcriptionDuration: transcriptionDuration,
                powerModeName: powerModeName,
                powerModeEmoji: powerModeEmoji
            )
            if enhance, let service = enhancementService, service.isEnhancementEnabled, service.isConfigured {
                let result = promptDetectionService.analyzeText(text, with: service)
                await promptDetectionService.applyDetectionResult(result, to: service)
                do {
                    try await TranscriptionDelivery.enhance(transcription, with: service, registry: serviceRegistry,
                                                           input: result.processedText)
                } catch {
                    await promptDetectionService.restoreOriginalSettings(result, to: service)
                    throw error
                }
                await promptDetectionService.restoreOriginalSettings(result, to: service)
            }
            try Task.checkCancellation()
            var delivered = false
            defer { if !delivered { TranscriptionDelivery.discardCopy(transcription.audioFileURL) } }
            if !TranscriptionDelivery.immediate {
                let recordings = TranscriptionDelivery.recordings
                try FileManager.default.createDirectory(at: recordings, withIntermediateDirectories: true)
                let copy = recordings.appendingPathComponent("retranscribed_\(UUID().uuidString).wav")
                try FileManager.default.copyItem(at: url, to: copy)
                transcription.audioFileURL = copy.absoluteString
            }
            try TranscriptionDelivery.deliver(transcription, in: modelContext, registry: serviceRegistry)
            delivered = true
            return transcription
        } catch {
            logger.error("❌ Transcription failed: \(error.localizedDescription)")
            currentError = .transcriptionFailed
            throw error
        }
    }
}
