import Foundation
import SwiftUI
import AVFoundation
import SwiftData
import AppKit
import KeyboardShortcuts
import os

// MARK: - Recording State Machine
enum RecordingState: Equatable {
    case idle
    case recording
    case transcribing
    case enhancing
    case busy
}

@MainActor
class WhisperState: NSObject, ObservableObject {
    @Published var recordingState: RecordingState = .idle
    @Published var isModelLoaded = false
    @Published var loadedLocalModel: WhisperModel?
    @Published var currentTranscriptionModel: (any TranscriptionModel)?
    @Published var isModelLoading = false
    @Published var availableModels: [WhisperModel] = []
    @Published var allAvailableModels: [any TranscriptionModel] = PredefinedModels.models
    @Published var clipboardMessage = ""
    @Published var miniRecorderError: String?
    @Published var shouldCancelRecording = false


    @Published var recorderType: String = UserDefaults.standard.string(forKey: "RecorderType") ?? "mini" {
        didSet {
            if isMiniRecorderVisible {
                if oldValue == "notch" {
                    notchWindowManager?.hide()
                    notchWindowManager = nil
                } else {
                    miniWindowManager?.hide()
                    miniWindowManager = nil
                }
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 50_000_000)
                    showRecorderPanel()
                }
            }
            UserDefaults.standard.set(recorderType, forKey: "RecorderType")
        }
    }
    
    @Published var isMiniRecorderVisible = false {
        didSet {
            if isMiniRecorderVisible {
                showRecorderPanel()
            } else {
                hideRecorderPanel()
            }
        }
    }
    
    var whisperContext: WhisperContext?
    weak var practice: PracticeSession?
    let recorder = Recorder()
    var recordedFile: URL? = nil
    let whisperPrompt = WhisperPrompt()
    
    // Prompt detection service for trigger word handling
    private let promptDetectionService = PromptDetectionService()
    
    let modelContext: ModelContext
    
    internal var serviceRegistry: TranscriptionServiceRegistry!
    
    private var modelUrl: URL? {
        let possibleURLs = [
            Bundle.main.url(forResource: "ggml-base.en", withExtension: "bin", subdirectory: "Models"),
            Bundle.main.url(forResource: "ggml-base.en", withExtension: "bin"),
            Bundle.main.bundleURL.appendingPathComponent("Models/ggml-base.en.bin")
        ]
        
        for url in possibleURLs {
            if let url = url, FileManager.default.fileExists(atPath: url.path) {
                return url
            }
        }
        return nil
    }
    
    private enum LoadError: Error {
        case couldNotLocateModel
    }
    
    let modelsDirectory: URL
    let recordingsDirectory: URL
    let enhancementService: AIEnhancementService?
    let licenseViewModel: LicenseViewModel
    let logger = Logger(subsystem: "com.embervista.embertype", category: "WhisperState")
    var notchWindowManager: NotchWindowManager?
    var miniWindowManager: MiniWindowManager?
    
    // For model progress tracking
    var modelTransfers: [String: UUID] = [:]
    @Published var downloadProgress: [String: Double] = [:]
    @Published var speechDownloads = Set<String>()
    @Published var speechModelErrors: [String: String] = [:]
    @Published var installedSpeechModels = Set<String>()
    
    init(modelContext: ModelContext, enhancementService: AIEnhancementService? = nil, licenseViewModel: LicenseViewModel) {
        self.modelContext = modelContext
        let appSupportDirectory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("com.embervista.EmberType")

        self.modelsDirectory = appSupportDirectory.appendingPathComponent("WhisperModels")
        self.recordingsDirectory = appSupportDirectory.appendingPathComponent("Recordings")

        self.enhancementService = enhancementService
        self.licenseViewModel = licenseViewModel
        
        super.init()
        
        // Configure the session manager
        if let enhancementService = enhancementService {
            PowerModeSessionManager.shared.configure(whisperState: self, enhancementService: enhancementService)
        }

        // Initialize the transcription service registry
        self.serviceRegistry = TranscriptionServiceRegistry(whisperState: self, modelsDirectory: self.modelsDirectory)
        
        setupNotifications()
        createModelsDirectoryIfNeeded()
        createRecordingsDirectoryIfNeeded()
        loadAvailableModels()
        refreshSpeechModels()
        loadCurrentTranscriptionModel()
        refreshAllAvailableModels()

        #if DEBUG
        installDebugDictationHook()
        #endif
    }
    
    private func createRecordingsDirectoryIfNeeded() {
        do {
            try FileManager.default.createDirectory(at: recordingsDirectory, withIntermediateDirectories: true, attributes: nil)
        } catch {
            logger.error("Error creating recordings directory: \(error.localizedDescription)")
        }
    }
    
    func toggleRecord(powerModeId: UUID? = nil) async {
        if recordingState == .recording {
            await recorder.stopRecording()
            if let recordedFile {
                if !shouldCancelRecording {
                    let audioAsset = AVURLAsset(url: recordedFile)
                    let duration = (try? CMTimeGetSeconds(await audioAsset.load(.duration))) ?? 0.0

                    let transcription = Transcription(
                        text: "",
                        duration: duration,
                        audioFileURL: recordedFile.absoluteString,
                        transcriptionStatus: .pending
                    )
                    if TranscriptionDelivery.immediate {
                        defer { TranscriptionDelivery.discardCopy(recordedFile.absoluteString) }
                        await transcribeAudio(on: transcription)
                        return
                    }
                    TranscriptionDelivery.inProgress.insert(transcription.id)
                    defer { TranscriptionDelivery.inProgress.remove(transcription.id) }
                    modelContext.insert(transcription)
                    try? modelContext.save()
                    NotificationCenter.default.post(name: .transcriptionCreated, object: transcription)

                    await transcribeAudio(on: transcription)
                } else {
                    await MainActor.run {
                        recordingState = .idle
                    }
                    await cleanupModelResources()
                }
            } else {
                logger.error("❌ No recorded file found after stopping recording")
                await MainActor.run {
                    recordingState = .idle
                }
            }
        } else {
            guard serviceRegistry.mayBegin() else { return }
            guard currentTranscriptionModel != nil else {
                await MainActor.run {
                    NotificationManager.shared.showNotification(
                        title: "No AI Model Selected",
                        type: .error
                    )
                }
                return
            }
            shouldCancelRecording = false
            requestRecordPermission { [self] granted in
                if granted {
                    Task {
                        do {
                            // --- Prepare permanent file URL ---
                            let fileName = "\(UUID().uuidString).wav"
                            let permanentURL = self.recordingsDirectory.appendingPathComponent(fileName)
                            self.recordedFile = permanentURL

                            try self.serviceRegistry.requireActiveLicense()
                            try await self.recorder.startRecording(toOutputFile: permanentURL)

                            await MainActor.run {
                                self.recordingState = .recording
                            }

                            // Detect and apply Power Mode for current app/website in background
                            Task {
                                await ActiveWindowService.shared.applyConfiguration(powerModeId: powerModeId)
                                guard self.recordingState == .recording, self.recordedFile == permanentURL,
                                      let enhancement = self.enhancementService, enhancement.isEnhancementEnabled else { return }
                                enhancement.captureClipboardContext()
                                await enhancement.captureScreenContext()
                            }

                            // Load the model independently of optional enhancement context.
                            Task.detached { [weak self] in
                                guard let self = self else { return }

                                // Only load model if it's a local model and not already loaded
                                if let model = await self.currentTranscriptionModel, model.provider == .local {
                                    if let localWhisperModel = await self.availableModels.first(where: { $0.name == model.name }),
                                       await self.whisperContext == nil {
                                        do {
                                            try await self.loadModel(localWhisperModel)
                                        } catch {
                                            await self.logger.error("❌ Model loading failed: \(error.localizedDescription)")
                                        }
                                    }
                                } else if let speechModel = await self.currentTranscriptionModel as? CoreMLSpeechModel {
                                    try? await self.serviceRegistry.coreMLTranscriptionService.loadModel(for: speechModel)
                                }

                            }

                        } catch {
                            self.logger.error("❌ Failed to start recording: \(error.localizedDescription)")
                            await NotificationManager.shared.showNotification(title: "Recording failed to start", type: .error)
                            await self.dismissMiniRecorder()
                            // Do not remove the file on a failed start, to preserve all recordings.
                            self.recordedFile = nil
                        }
                    }
                } else {
                    logger.error("❌ Recording permission denied.")
                }
            }
        }
    }
    
    private func requestRecordPermission(response: @escaping (Bool) -> Void) {
        response(true)
    }
    
    private func transcribeAudio(on transcription: Transcription) async {
        guard let urlString = transcription.audioFileURL, let url = URL(string: urlString) else {
            logger.error("❌ Invalid audio file URL in transcription object.")
            await MainActor.run {
                recordingState = .idle
            }
            transcription.enhancedText = nil
            transcription.aiRequestSystemMessage = nil
            transcription.aiRequestUserMessage = nil
            transcription.text = "Transcription Failed: Invalid audio file URL"
            transcription.transcriptionStatus = TranscriptionStatus.failed.rawValue
            try? modelContext.save()
            return
        }

        if shouldCancelRecording {
            await MainActor.run {
                recordingState = .idle
            }
            await cleanupModelResources()
            return
        }

        await MainActor.run {
            recordingState = .transcribing
        }

        // Play stop sound when transcription starts with a small delay
        Task {
            let isSystemMuteEnabled = UserDefaults.standard.bool(forKey: "isSystemMuteEnabled")
            if isSystemMuteEnabled {
                try? await Task.sleep(nanoseconds: 200_000_000) // 200 milliseconds delay
            }
            await MainActor.run {
                SoundManager.shared.playStopSound()
            }
        }

        defer {
            if shouldCancelRecording {
                Task {
                    await cleanupModelResources()
                }
            }
        }

        logger.notice("🔄 Starting transcription...")
        
        var finalPastedText: String?
        var cursorSurroundings: CursorContextService.Surroundings?
        var fitsMidSentence = false
        var promptDetectionResult: PromptDetectionService.PromptDetectionResult?

        do {
            guard let model = currentTranscriptionModel else {
                throw WhisperStateError.transcriptionFailed
            }

            let transcriptionStart = Date()
            var text = try await serviceRegistry.transcribeDictation(audioURL: url, model: model)
            text = TranscriptionOutputFilter.filter(text)
            let transcriptionDuration = Date().timeIntervalSince(transcriptionStart)

            let powerModeManager = PowerModeManager.shared
            let activePowerModeConfig = powerModeManager.currentActiveConfiguration
            let powerModeName = (activePowerModeConfig?.isEnabled == true) ? activePowerModeConfig?.name : nil
            let powerModeEmoji = (activePowerModeConfig?.isEnabled == true) ? activePowerModeConfig?.emoji : nil

            if await checkCancellationAndCleanup() { return }

            text = text.trimmingCharacters(in: .whitespacesAndNewlines)

            if SpokenPunctuationProcessor.isEnabled {
                // The user controls punctuation and paragraphs, so automatic formatting is skipped.
                cursorSurroundings = CursorContextService.surroundingText()
                let position = CursorContextService.position(after: cursorSurroundings?.before)
                text = SpokenPunctuationProcessor.process(text, capitalizeFirstWord: position == .sentenceStart)
            } else {
                if UserDefaults.standard.object(forKey: "IsTextFormattingEnabled") as? Bool ?? true {
                    text = WhisperTextFormatter.format(text)
                }
                // Inserting into the middle of a sentence: fit the text in at paste time.
                let surroundings = CursorContextService.surroundingText()
                if CursorContextService.position(after: surroundings?.before) == .midSentence {
                    cursorSurroundings = surroundings
                    fitsMidSentence = true
                }
            }

            text = WordReplacementService.shared.applyReplacements(to: text, using: modelContext)

            let audioAsset = AVURLAsset(url: url)
            let actualDuration = (try? CMTimeGetSeconds(await audioAsset.load(.duration))) ?? 0.0
            
            try serviceRegistry.requireActiveLicense()
            transcription.text = text
            transcription.duration = actualDuration
            transcription.transcriptionModelName = model.displayName
            transcription.transcriptionDuration = transcriptionDuration
            transcription.powerModeName = powerModeName
            transcription.powerModeEmoji = powerModeEmoji
            finalPastedText = text
            
            if let enhancementService, enhancementService.isEnhancementEnabled, enhancementService.isConfigured {
                let detectionResult = promptDetectionService.analyzeText(text, with: enhancementService)
                promptDetectionResult = detectionResult
                await promptDetectionService.applyDetectionResult(detectionResult, to: enhancementService)
            }

            if let enhancementService = enhancementService,
               enhancementService.isEnhancementEnabled,
               enhancementService.isConfigured {
                if await checkCancellationAndCleanup() { return }

                await MainActor.run { self.recordingState = .enhancing }
                try serviceRegistry.requireActiveLicense()
                let textForAI = promptDetectionResult?.processedText ?? text
                
                do {
                    let (enhancedText, enhancementDuration, promptName) = try await enhancementService.enhance(textForAI)
                    transcription.enhancedText = enhancedText
                    transcription.aiEnhancementModelName = enhancementService.getAIService()?.currentModel
                    transcription.promptName = promptName
                    transcription.enhancementDuration = enhancementDuration
                    transcription.aiRequestSystemMessage = enhancementService.lastSystemMessageSent
                    transcription.aiRequestUserMessage = enhancementService.lastUserMessageSent
                    finalPastedText = enhancedText
                } catch {
                    transcription.enhancedText = nil
                    NotificationManager.shared.showNotification(title: "Enhancement unavailable. Using the original dictation.", type: .error)
                  
                    if await checkCancellationAndCleanup() { return }
                }
            }

            try serviceRegistry.requireActiveLicense()
            transcription.transcriptionStatus = TranscriptionStatus.completed.rawValue

        } catch {
            let errorDescription = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            let recoverySuggestion = (error as? LocalizedError)?.recoverySuggestion ?? ""
            let fullErrorText = recoverySuggestion.isEmpty ? errorDescription : "\(errorDescription) \(recoverySuggestion)"

            transcription.enhancedText = nil
            transcription.aiRequestSystemMessage = nil
            transcription.aiRequestUserMessage = nil
            transcription.text = "Transcription Failed: \(fullErrorText)"
            transcription.transcriptionStatus = TranscriptionStatus.failed.rawValue
        }

        // The in-memory result is still pasted when History is disabled.
        let complete = transcription.transcriptionStatus == TranscriptionStatus.completed.rawValue
        if transcription.modelContext != nil {
            try? modelContext.save()
            TranscriptionDelivery.inProgress.remove(transcription.id)
            if complete {
                NotificationCenter.default.post(name: .transcriptionCompleted, object: transcription)
            }
        }

        if await checkCancellationAndCleanup() { return }

        if var textToPaste = finalPastedText, complete {
            // After AI enhancement too, which may have added its own period.
            if fitsMidSentence {
                textToPaste = SpokenPunctuationProcessor.fitMidSentence(textToPaste)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                guard (try? self.serviceRegistry.requireActiveLicense()) != nil else { return }
                var leading = ""
                var trailing = (UserDefaults.standard.object(forKey: "AppendTrailingSpace") as? Bool ?? true) ? " " : ""
                if let cursorSurroundings {
                    // Spoken punctuation mode or a mid-sentence insert: fit the text into what's already there.
                    if CursorContextService.needsLeadingSpace(before: cursorSurroundings.before, text: textToPaste) { leading = " " }
                    if !CursorContextService.needsTrailingSpace(after: cursorSurroundings.after, text: textToPaste) { trailing = "" }
                }
                let autoSend = PowerModeManager.shared.currentActiveConfiguration?.isAutoSendEnabled == true
                CursorPaster.pasteAtCursor(leading + textToPaste + trailing, autoSend: autoSend)
            }
        }

        if let result = promptDetectionResult,
           let enhancementService = enhancementService,
           result.shouldEnableAI {
            await promptDetectionService.restoreOriginalSettings(result, to: enhancementService)
        }

        await self.dismissMiniRecorder()

        shouldCancelRecording = false
    }

    func getEnhancementService() -> AIEnhancementService? {
        return enhancementService
    }
    
    private func checkCancellationAndCleanup() async -> Bool {
        if shouldCancelRecording {
            await cleanupModelResources()
            return true
        }
        return false
    }

    private func cleanupAndDismiss() async {
        await dismissMiniRecorder()
    }

    #if DEBUG
    /// Dev-only (DevHarness/scripts/e2e-app.py): with the `-debugDictationHook`
    /// launch argument, an audio file path posted as a distributed notification
    /// runs through the same transcribe → process → paste path as a recording.
    static let debugDictateFileNotification = Notification.Name("com.embervista.EmberType.debug.dictateFile")

    private func installDebugDictationHook() {
        guard CommandLine.arguments.contains("-debugDictationHook") else { return }
        DistributedNotificationCenter.default().addObserver(forName: Self.debugDictateFileNotification, object: nil, queue: .main) { [weak self] note in
            guard let self, let path = note.object as? String else { return }
            Task { @MainActor in
                let transcription = Transcription(text: "", duration: 0,
                                                  audioFileURL: URL(fileURLWithPath: path).absoluteString,
                                                  transcriptionStatus: .pending)
                self.modelContext.insert(transcription)
                try? self.modelContext.save()
                await self.transcribeAudio(on: transcription)
                DistributedNotificationCenter.default().postNotificationName(
                    Notification.Name("com.embervista.EmberType.debug.dictateFileDone"),
                    object: transcription.text, userInfo: nil, deliverImmediately: true)
            }
        }
    }
    #endif
}
