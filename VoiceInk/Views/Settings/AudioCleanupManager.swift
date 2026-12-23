import Foundation
import SwiftData

/// Audio-only cleanup leaves text available for search, copy and export.
@MainActor
final class AudioCleanupManager {
    static let shared = AudioCleanupManager()
    private var timer: Timer?
    private weak var monitored: ModelContext?
    private init() {}

    func startAutomaticCleanup(modelContext: ModelContext) {
        timer?.invalidate()
        monitored = modelContext
        timer = Timer.scheduledTimer(withTimeInterval: 86400, repeats: true) { [weak self] _ in
            Task { @MainActor in
                if let context = self?.monitored { self?.performCleanup(modelContext: context) }
            }
        }
        performCleanup(modelContext: modelContext)
    }

    func stopAutomaticCleanup() {
        timer?.invalidate()
        timer = nil
        monitored = nil
    }

    private func performCleanup(modelContext: ModelContext) {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: "IsAudioCleanupEnabled"),
              !defaults.bool(forKey: "IsTranscriptionCleanupEnabled") else { return }
        let days = defaults.integer(forKey: "AudioRetentionPeriod")
        _ = try? removeRecordings(olderThan: days > 0 ? days : 7, in: modelContext)
    }

    func eligible(olderThan days: Int, in context: ModelContext) throws -> [Transcription] {
        guard days > 0, let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: Date()) else { return [] }
        let request = FetchDescriptor<Transcription>(predicate: #Predicate {
            $0.audioFileURL != nil && $0.timestamp < cutoff
        })
        return try context.fetch(request).filter {
            !TranscriptionDelivery.inProgress.contains($0.id)
                && TranscriptionDelivery.ownedRecording($0.audioFileURL) != nil
        }
    }

    @discardableResult
    func removeRecordings(olderThan days: Int, in context: ModelContext) throws -> Int {
        let rows = try eligible(olderThan: days, in: context)
        guard !rows.isEmpty else { return 0 }
        let paths = Set(rows.compactMap(\.audioFileURL))
        for item in rows { item.audioFileURL = nil }
        try context.save()
        try TranscriptionDelivery.discardUnreferenced(paths, in: context)
        return rows.count
    }
}
