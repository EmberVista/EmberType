import SwiftUI
import SwiftData

struct MetricsView: View {
    @EnvironmentObject private var license: LicenseViewModel

    var body: some View {
        VStack(spacing: 0) {
            EmberHeading("Usage") {
                Button("Back to Home") {
                    NotificationCenter.default.post(name: .navigateToDestination, object: nil,
                                                    userInfo: ["destination": ViewType.metrics.rawValue])
                }.buttonStyle(EmberButtonStyle(kind: .link))
            }.padding(.horizontal, 30)
            MetricsContent(licenseState: license.licenseState)
        }.background(Ember.page)
    }
}

/// Only totals cross to the UI. The comparison is the same on Home and Usage.
struct Usage: Sendable {
    var count = 0, words = 0
    var seconds = 0.0
    var failed = false
    var speakingRate: Double { seconds > 0 ? Double(words) * 60 / seconds : 0 }

    func typingSeconds(at speed: Int) -> Double {
        Double(words) * 60 / Double(min(150, max(10, speed)))
    }

    func savedSeconds(at speed: Int) -> Double {
        // The two labeled durations and their difference share whole-second
        // precision, so the estimate always agrees with the displayed values.
        max(0, typingSeconds(at: speed).rounded() - seconds.rounded())
    }

    func time(at speed: Int) -> String {
        let saved = savedSeconds(at: speed)
        let minutes = Int(saved / 60)
        if minutes < 1 { return saved > 0 ? "<1m" : "0m" }
        return minutes < 60 ? "\(minutes)m" : "\(minutes / 60)h \(minutes % 60)m"
    }
}

@ModelActor
actor UsageReader {
    func read(since start: Date? = nil) -> Usage {
        var result = Usage()
        var request = FetchDescriptor<Transcription>(sortBy: [SortDescriptor(\.timestamp)])
        if let start { request.predicate = #Predicate { $0.timestamp >= start } }
        request.propertiesToFetch = [\.text, \.duration, \.transcriptionStatus]
        request.fetchLimit = 250
        do {
            while !Task.isCancelled {
                let batch = try modelContext.fetch(request)
                for item in batch where item.isReadable {
                    result.count += 1
                    result.words += item.text.split(whereSeparator: \.isWhitespace).count
                    if item.duration.isFinite { result.seconds += max(0, item.duration) }
                }
                if batch.count < 250 { break }
                request.fetchOffset = (request.fetchOffset ?? 0) + batch.count
            }
        } catch { return Usage(failed: true) }
        return result
    }
}
