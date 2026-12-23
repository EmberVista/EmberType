import Foundation
import SwiftData
import OSLog

@MainActor
final class TranscriptionAutoCleanupService {
    static let shared = TranscriptionAutoCleanupService()

    private let logger = Logger(subsystem: "com.embervista.embertype", category: "TranscriptionAutoCleanupService")
    private var modelContext: ModelContext?
    private var timer: Timer?
    private var enabled: Bool { UserDefaults.standard.bool(forKey: "IsTranscriptionCleanupEnabled") }

    private init() {}

    func startMonitoring(modelContext: ModelContext) {
        stopMonitoring()
        self.modelContext = modelContext
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let context = self.modelContext, self.enabled, !TranscriptionDelivery.immediate else { return }
                _ = self.sweep(modelContext: context)
            }
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(completed(_:)), name: .transcriptionCompleted, object: nil
        )
        if enabled { _ = sweep(modelContext: modelContext) }
    }

    func stopMonitoring() {
        timer?.invalidate()
        timer = nil
        modelContext = nil
        NotificationCenter.default.removeObserver(self, name: .transcriptionCompleted, object: nil)
    }

    @discardableResult
    func runManualCleanup(modelContext: ModelContext) async -> Int? {
        sweep(modelContext: modelContext)
    }

    @objc private func completed(_ notification: Notification) {
        guard enabled, let modelContext else { return }
        _ = sweep(modelContext: modelContext)
    }

    private func sweep(modelContext: ModelContext) -> Int? {
        guard enabled else { return 0 }
        let cutoff = Date().addingTimeInterval(-TimeInterval(TranscriptionDelivery.retentionMinutes) * 60)
        do {
            let descriptor = FetchDescriptor<Transcription>(predicate: #Predicate { $0.timestamp < cutoff })
            let rows = try modelContext.fetch(descriptor).filter { item in
                // Earlier file imports sometimes have "pending" with completed
                // text. Protect live work as well as unfinished recordings.
                !TranscriptionDelivery.inProgress.contains(item.id)
                    && !(item.transcriptionStatus == TranscriptionStatus.pending.rawValue && item.text.isEmpty)
            }
            guard !rows.isEmpty else { return 0 }
            let paths = Set(rows.compactMap(\.audioFileURL))
            for item in rows { modelContext.delete(item) }
            try modelContext.save()
            try TranscriptionDelivery.discardUnreferenced(paths, in: modelContext)
            return rows.count
        } catch {
            logger.error("Could not finish the selected transcript retention policy.")
            return nil
        }
    }
}
