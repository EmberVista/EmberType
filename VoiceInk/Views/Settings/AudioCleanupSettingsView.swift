import SwiftUI
import SwiftData

struct AudioCleanupSettingsView: View {
    @Environment(\.modelContext) private var context
    @AppStorage("IsTranscriptionCleanupEnabled") private var transcriptCleanup = false
    @AppStorage("TranscriptionRetentionMinutes") private var minutes = 1440
    @AppStorage("IsAudioCleanupEnabled") private var audioCleanup = false
    @AppStorage("AudioRetentionPeriod") private var days = 7
    @State private var pending: Change?
    @State private var result: String?

    private enum Change: Identifiable {
        case transcripts(Int), audio(Int)
        var id: String {
            switch self {
            case .transcripts(let minutes): "transcripts-\(minutes)"
            case .audio(let days): "audio-\(days)"
            }
        }
        var description: String {
            switch self {
            case .transcripts(0):
                "This removes all completed transcripts and their saved recordings. New results won’t be saved in History. Export anything you need first."
            case .transcripts(let value):
                "EmberType will remove transcripts older than \(value == 60 ? "one hour" : AudioCleanupSettingsView.period(value / 1440)) and their recordings, including existing history."
            case .audio(let value):
                "EmberType will remove saved recordings older than \(AudioCleanupSettingsView.period(value)), including existing audio. You can still read and export the text."
            }
        }
    }

    private static func period(_ days: Int) -> String { days == 1 ? "one day" : "\(days) days" }

    private var history: Binding<Int> {
        Binding(get: { transcriptCleanup ? minutes : -1 }, set: { value in
            result = nil
            if value == -1 {
                transcriptCleanup = false
            } else if transcriptCleanup, value >= minutes {
                minutes = value
            } else {
                pending = .transcripts(value)
            }
        })
    }

    private var recordings: Binding<Int> {
        Binding(get: { audioCleanup ? days : -1 }, set: { value in
            result = nil
            if value == -1 {
                audioCleanup = false
            } else if audioCleanup, value >= days {
                days = value
            } else {
                pending = .audio(value)
            }
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("Keep transcripts and audio", selection: history) {
                Text("Until I delete them").tag(-1)
                Text("7 days").tag(10080)
                Text("3 days").tag(4320)
                Text("1 day").tag(1440)
                Text("1 hour").tag(60)
                Text("Don’t save to History").tag(0)
            }
            .pickerStyle(.menu)
            if !transcriptCleanup {
                Picker("Delete audio sooner", selection: recordings) {
                    Text("Off").tag(-1)
                    ForEach([1, 3, 7, 14, 30], id: \.self) { value in
                        Text(value == 1 ? "After 1 day" : "After \(value) days").tag(value)
                    }
                }.pickerStyle(.menu)
            }
            Text(transcriptCleanup && minutes == 0
                 ? "Temporary audio is removed after transcription. Copy or save file and system audio results before leaving the page."
                 : "History stays on this Mac. Deleting audio keeps the text, but removes playback and retranscription. Imported source files stay untouched.")
                .font(.callout).foregroundStyle(Ember.secondary).fixedSize(horizontal: false, vertical: true)
            if transcriptCleanup || audioCleanup {
                Button("Run cleanup now…") {
                    pending = transcriptCleanup ? .transcripts(minutes) : .audio(days)
                }.buttonStyle(EmberButtonStyle())
            }
            if let result { Text(result).font(.callout).foregroundStyle(Ember.secondary) }
        }
        .alert(item: $pending) { change in
            Alert(title: Text("Apply cleanup to existing history?"),
                  message: Text(change.description + " This can’t be undone. Imported source files stay untouched."),
                  primaryButton: .destructive(Text("Apply cleanup")) { apply(change) },
                  secondaryButton: .cancel())
        }
    }

    private func apply(_ change: Change) {
        let count: Int?
        switch change {
        case .audio(let value):
            days = value
            audioCleanup = true
            count = try? AudioCleanupManager.shared.removeRecordings(olderThan: value, in: context)
            announce(count)
        case .transcripts(let value):
            minutes = value
            audioCleanup = false
            transcriptCleanup = true
            Task {
                let removed = await TranscriptionAutoCleanupService.shared.runManualCleanup(modelContext: context)
                announce(removed)
            }
        }
    }

    private func announce(_ count: Int?) {
        guard let count else {
            result = "Cleanup couldn’t finish. Check your storage and try again."
            return
        }
        result = count == 0 ? "Nothing needed removing." : "Cleanup finished for \(count) \(count == 1 ? "entry" : "entries")."
    }
}
