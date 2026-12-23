import Foundation
import SwiftUI
import SwiftData
import os

enum SystemAudioCaptureState: Equatable {
    case idle
    case starting
    case recording
    case stopping
    case transcribing
    case enhancing
    case completed

    var message: String {
        switch self {
        case .idle:
            return ""
        case .starting:
            return "Preparing system audio…"
        case .recording:
            return "Recording system audio..."
        case .stopping:
            return "Stopping capture..."
        case .transcribing:
            return "Transcribing audio..."
        case .enhancing:
            return "Enhancing transcription with AI..."
        case .completed:
            return "Transcription completed!"
        }
    }
}

@MainActor
class SystemAudioCaptureManager: ObservableObject {
    static let shared = SystemAudioCaptureManager()

    private let logger = Logger(subsystem: "com.embervista.embertype", category: "SystemAudioCaptureManager")

    @Published var captureState: SystemAudioCaptureState = .idle
    @Published var recordingDuration: TimeInterval = 0
    @Published var currentTranscription: Transcription?
    @Published var errorMessage: String?
    @Published var availableApps: [SystemAudioApp] = []
    @Published var selectedApp: SystemAudioApp? = SystemAudioApp.allSystemAudio

    private let recorder = SystemAudioRecorder()
    private let audioProcessor = AudioProcessor()
    private var currentTask: Task<Void, Error>?
    @Published private(set) var recordingModel: (any TranscriptionModel)?
    private var enhanceRecording = false

    private init() {
        // Bind to recorder's duration updates
        Task {
            for await _ in recorder.$recordingDuration.values {
                self.recordingDuration = recorder.recordingDuration
            }
        }
    }

    // MARK: - Permission Handling

    var hasPermission: Bool {
        recorder.hasPermission()
    }

    func requestPermission() {
        recorder.requestPermission()
    }

    func openSystemPreferences() {
        recorder.openSystemPreferences()
    }

    // MARK: - App Management

    func refreshAvailableApps() async {
        do {
            availableApps = try await recorder.getRunningApplications()
            logger.notice("Refreshed available apps: \(self.availableApps.count)")
        } catch {
            logger.error("Failed to get running applications: \(error.localizedDescription)")
            availableApps = [SystemAudioApp.allSystemAudio]
        }
    }

    // MARK: - Capture Control

    func startCapture(whisperState: WhisperState) async {
        guard captureState == .idle, whisperState.serviceRegistry.mayBegin() else { return }

        errorMessage = nil
        guard let choice = whisperState.currentTranscriptionModel,
              whisperState.usableModels.contains(where: { $0.name == choice.name }) else {
            errorMessage = "Choose a speech model before you start recording."
            return
        }
        currentTranscription = nil
        recordingModel = choice
        enhanceRecording = whisperState.enhancementService?.isEnhancementEnabled == true
        captureState = .starting

        do {
            let url = try await recorder.startCapture(app: selectedApp)
            guard captureState == .starting else { recorder.cancel(); return }
            captureState = .recording
            logger.notice("Started capture to: \(url.lastPathComponent)")
        } catch {
            recordingModel = nil
            logger.error("Failed to start capture: \(error.localizedDescription)")
            errorMessage = error.localizedDescription
            captureState = .idle
        }
    }

    func stopCapture(modelContext: ModelContext, whisperState: WhisperState) {
        guard captureState == .recording else { return }

        captureState = .stopping
        currentTask?.cancel()

        currentTask = Task {
            defer { recordingModel = nil }
            do {
                let audioURL = try await recorder.stopCapture()
                defer { if TranscriptionDelivery.immediate { TranscriptionDelivery.discardCopy(audioURL.absoluteString) } }

                try whisperState.serviceRegistry.requireActiveLicense()
                captureState = .transcribing

                guard let currentModel = recordingModel else {
                    throw TranscriptionError.noModelSelected
                }

                let serviceRegistry = TranscriptionServiceRegistry(whisperState: whisperState, modelsDirectory: whisperState.modelsDirectory)
                defer {
                    serviceRegistry.cleanup()
                }

                // Process audio to Whisper format
                let samples = try await audioProcessor.processAudioToSamples(audioURL)

                // Save processed samples
                let processedURL = audioURL.deletingLastPathComponent()
                    .appendingPathComponent("processed_\(UUID().uuidString).wav")
                try serviceRegistry.requireActiveLicense()
                var delivered = false
                defer { if !delivered { TranscriptionDelivery.discardCopy(processedURL.absoluteString) } }
                try audioProcessor.saveSamplesAsWav(samples: samples, to: processedURL)

                // Transcribe
                let transcriptionStart = Date()
                var text = try await serviceRegistry.transcribe(audioURL: processedURL, model: currentModel)
                let transcriptionDuration = Date().timeIntervalSince(transcriptionStart)

                // Filter and format
                text = TranscriptionOutputFilter.filter(text)
                text = text.trimmingCharacters(in: .whitespacesAndNewlines)

                if UserDefaults.standard.object(forKey: "IsTextFormattingEnabled") as? Bool ?? true {
                    text = WhisperTextFormatter.format(text)
                }

                text = WordReplacementService.shared.applyReplacements(to: text, using: modelContext)

                let powerModeManager = PowerModeManager.shared
                let activePowerModeConfig = powerModeManager.currentActiveConfiguration
                let powerModeName = (activePowerModeConfig?.isEnabled == true) ? activePowerModeConfig?.name : nil
                let powerModeEmoji = (activePowerModeConfig?.isEnabled == true) ? activePowerModeConfig?.emoji : nil

                let transcription = Transcription(
                    text: text,
                    duration: recordingDuration,
                    audioFileURL: processedURL.absoluteString,
                    transcriptionModelName: currentModel.displayName,
                    transcriptionDuration: transcriptionDuration,
                    powerModeName: powerModeName,
                    powerModeEmoji: powerModeEmoji
                )
                if enhanceRecording, let service = whisperState.enhancementService, service.isEnhancementEnabled, service.isConfigured {
                    captureState = .enhancing
                    try await TranscriptionDelivery.enhance(transcription, with: service, registry: serviceRegistry)
                }
                try TranscriptionDelivery.deliver(transcription, in: modelContext, registry: serviceRegistry)
                delivered = true
                currentTranscription = transcription

                TranscriptionDelivery.discardCopy(audioURL.absoluteString)

                captureState = .completed
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                captureState = .idle

            } catch {
                if Task.isCancelled {
                    logger.notice("Capture task was cancelled")
                } else {
                    logger.error("Capture failed: \(error.localizedDescription)")
                    errorMessage = error.localizedDescription
                }
                captureState = .idle
            }
        }
    }

    func cancel() {
        currentTask?.cancel()
        currentTask = nil
        recorder.cancel()
        recordingModel = nil
        captureState = .idle
        recordingDuration = 0
    }
}
