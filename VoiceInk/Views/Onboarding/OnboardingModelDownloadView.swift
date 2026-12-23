import SwiftUI

struct OnboardingModelDownloadView: View {
    let selected: (any TranscriptionModel)?
    @EnvironmentObject private var whisper: WhisperState

    private var recommended: CoreMLSpeechModel? {
        PredefinedModels.models.first { $0.name == "parakeet-tdt-0.6b-v3" } as? CoreMLSpeechModel
    }

    var body: some View {
        if let selected {
            SetupRow(symbol: "waveform", title: selected.displayName,
                     description: selected.provider.onDevice ? "Speech is transcribed on this Mac." : "This model uses a cloud provider.",
                     complete: true) { EmptyView() }
        } else if let model = recommended {
            let ready = whisper.installedSpeechModels.contains(model.name)
            let busy = whisper.speechDownloads.contains(model.name)
            VStack(spacing: 0) {
                SetupRow(symbol: "waveform", title: model.displayName,
                         description: ready ? "Already downloaded on this Mac." : "Recommended for offline dictation in 25 languages. \(model.size) download.",
                         complete: false) {
                    Button(ready ? "Use model" : busy ? "Downloading…" : "Download") {
                        Task {
                            guard await whisper.downloadSpeechModel(model) else { return }
                            // Don't replace a choice made in Home during a download.
                            if whisper.currentTranscriptionModel == nil || whisper.currentTranscriptionModel?.name == model.name ||
                                !whisper.usableModels.contains(where: { $0.name == whisper.currentTranscriptionModel?.name }) {
                                whisper.setDefaultTranscriptionModel(model)
                            }
                        }
                    }.buttonStyle(EmberButtonStyle(kind: .primary)).disabled(!whisper.speechDownloads.isEmpty)
                }
                if busy {
                    ProgressView(value: whisper.downloadProgress[model.name] ?? 0, total: 1)
                        .tint(Ember.gold).padding(.bottom, 15).accessibilityLabel("Model download")
                }
                if let error = whisper.speechModelErrors[model.name] {
                    Text(error).font(.callout).foregroundStyle(Ember.ink).padding(.bottom, 12)
                }
            }
        }
    }
}
