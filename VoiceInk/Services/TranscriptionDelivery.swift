import Foundation
import SwiftData

/// The source file chosen by the user is never a retention target. Only a
/// generated copy directly inside EmberType's own recordings folder qualifies.
enum TranscriptionDelivery {
    @MainActor static var inProgress = Set<UUID>()

    static var retentionMinutes: Int {
        // Match the Settings default even if the picker has never been opened.
        max(0, UserDefaults.standard.object(forKey: "TranscriptionRetentionMinutes") as? Int ?? 1440)
    }

    static var immediate: Bool {
        let defaults = UserDefaults.standard
        return defaults.bool(forKey: "IsTranscriptionCleanupEnabled")
            && retentionMinutes == 0
    }

    static var recordings: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("com.embervista.EmberType").appendingPathComponent("Recordings")
    }

    static func ownedRecording(_ path: String?) -> URL? {
        guard let path, let url = URL(string: path), url.isFileURL, url.pathExtension.lowercased() == "wav",
              url.deletingLastPathComponent().standardizedFileURL.path == recordings.standardizedFileURL.path,
              url.resolvingSymlinksInPath().deletingLastPathComponent().standardizedFileURL.path ==
                recordings.resolvingSymlinksInPath().standardizedFileURL.path else { return nil }
        return url
    }

    static func discardCopy(_ path: String?) {
        if let url = ownedRecording(path), FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    // Called only after committing database changes. Old imported entries can
    // share a recording, so deletion of one must preserve the other.
    @MainActor
    static func discardUnreferenced(_ paths: Set<String>, in context: ModelContext) throws {
        let owned = paths.filter { ownedRecording($0) != nil }
        guard !owned.isEmpty else { return }
        var descriptor = FetchDescriptor<Transcription>(predicate: #Predicate { $0.audioFileURL != nil })
        descriptor.propertiesToFetch = [\.audioFileURL]
        let referenced = Set(try context.fetch(descriptor).compactMap(\.audioFileURL))
        var failure: Error?
        for path in owned.subtracting(referenced) {
            guard let url = ownedRecording(path), FileManager.default.fileExists(atPath: url.path) else { continue }
            do { try FileManager.default.removeItem(at: url) } catch { failure = error }
        }
        if let failure { throw failure }
    }

    /// An optional provider failure can fall back to the local transcript.
    /// Cancellation, entitlement and storage errors are handled separately.
    @MainActor
    static func enhance(_ item: Transcription, with service: AIEnhancementService,
                        registry: TranscriptionServiceRegistry, input: String? = nil) async throws {
        try Task.checkCancellation()
        try registry.requireActiveLicense()
        guard service.isEnhancementEnabled, service.isConfigured else { return }
        do {
            let (text, duration, name) = try await service.enhance(input ?? item.text)
            item.enhancedText = text
            item.enhancementDuration = duration
            item.promptName = name
            item.aiEnhancementModelName = service.getAIService()?.currentModel
            item.aiRequestSystemMessage = service.lastSystemMessageSent
            item.aiRequestUserMessage = service.lastUserMessageSent
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            NotificationManager.shared.showNotification(title: "Enhancement unavailable. Showing the original transcript.", type: .error)
        }
    }

    /// Imports, system recordings and retries can display their result without
    /// ever inserting it into History when immediate cleanup is selected.
    @MainActor
    static func deliver(_ item: Transcription, in context: ModelContext, registry: TranscriptionServiceRegistry) throws {
        try Task.checkCancellation()
        try registry.requireActiveLicense()
        item.transcriptionStatus = TranscriptionStatus.completed.rawValue
        if immediate {
            discardCopy(item.audioFileURL)
            item.audioFileURL = nil
            return
        }
        context.insert(item)
        do { try context.save() }
        catch {
            context.delete(item)
            throw error
        }
        NotificationCenter.default.post(name: .transcriptionCreated, object: item)
        NotificationCenter.default.post(name: .transcriptionCompleted, object: item)
    }
}
