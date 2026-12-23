import SwiftUI

struct CoreMLModelCardRowView: View {
    let model: CoreMLSpeechModel
    @ObservedObject var whisperState: WhisperState
    let deleteAction: () -> Void
    @State private var showingLanguages = false

    private var isCurrent: Bool { whisperState.currentTranscriptionModel?.name == model.name }
    private var isInstalled: Bool { whisperState.installedSpeechModels.contains(model.name) }
    private var downloading: Bool { whisperState.speechDownloads.contains(model.name) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(model.displayName).font(.system(size: 15, weight: .semibold))
                if model.checkpoint.isCohere {
                    Text("Beta")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                actions
            }
            HStack(spacing: 12) {
                if model.isMultilingualModel {
                    Button {
                        showingLanguages.toggle()
                    } label: {
                        Label("\(model.checkpoint.languages.count) languages", systemImage: "globe")
                    }
                    .buttonStyle(.link)
                    .popover(isPresented: $showingLanguages) {
                        Text(model.supportedLanguages.filter { $0.key != "auto" }.values.sorted().joined(separator: ", "))
                            .frame(width: 260, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding()
                    }
                } else {
                    Label("English only", systemImage: "globe")
                }
                Label(model.size, systemImage: "internaldrive")
                if model.checkpoint == .v3 || model.checkpoint == .ultra {
                    Label("Auto-detect", systemImage: "character.bubble")
                }
            }
            .font(.callout)
            .foregroundStyle(Ember.secondary)
            Text(model.description)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if downloading {
                let fraction = whisperState.downloadProgress[model.name] ?? 0
                ProgressView(value: fraction) {
                    Text(fraction >= 0.95 ? "Preparing model…" : "Downloading \(Int(fraction * 100))%")
                        .font(.caption)
                }
            }
            if let error = whisperState.speechModelErrors[model.name] {
                Text(error).font(.caption).foregroundStyle(.red).textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(CardBackground(isSelected: isCurrent, useAccentGradientWhenSelected: isCurrent))
    }

    @ViewBuilder private var actions: some View {
        if isInstalled {
            if isCurrent {
                Label("In use", systemImage: "checkmark.circle.fill")
                    .font(.callout.bold()).foregroundStyle(Ember.ink)
            } else {
                Button("Use model") { whisperState.setDefaultTranscriptionModel(model) }
                    .buttonStyle(EmberButtonStyle()).disabled(whisperState.recordingState != .idle)
            }
            Menu {
                Button("Show in Finder") { whisperState.showSpeechModelInFinder(model) }
                Button("Delete Model", role: .destructive, action: deleteAction)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 20)
            .accessibilityLabel("Manage \(model.displayName)")
        } else {
            Button {
                Task {
                    guard await whisperState.downloadSpeechModel(model) else { return }
                    if whisperState.currentTranscriptionModel == nil {
                        whisperState.setDefaultTranscriptionModel(model)
                    }
                }
            } label: {
                Label(downloading ? "Downloading…" : whisperState.currentTranscriptionModel == nil ? "Download and use" : "Download", systemImage: "arrow.down.circle")
            }
            .buttonStyle(EmberButtonStyle(kind: whisperState.currentTranscriptionModel == nil && model.checkpoint == .v3 ? .primary : .secondary))
            .disabled(!whisperState.speechDownloads.isEmpty)
        }
    }
}
