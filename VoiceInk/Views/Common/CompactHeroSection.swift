import SwiftUI

struct CompactHeroSection: View {
    let icon: String
    let title: String
    let description: String
    var maxDescriptionWidth: CGFloat? = nil
    var backToSettings = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            EmberHeading(title) {
                if backToSettings {
                    Button("Back to Settings") {
                        NotificationCenter.default.post(name: .navigateToDestination, object: nil, userInfo: ["destination":"Settings"])
                    }.buttonStyle(EmberButtonStyle(kind: .link))
                }
            }
            Text(description).font(.system(size: 14)).foregroundStyle(Ember.secondary)
                .frame(maxWidth: maxDescriptionWidth, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct RecordingModelBar: View {
    @EnvironmentObject private var whisper: WhisperState
    @EnvironmentObject private var enhancement: AIEnhancementService
    @EnvironmentObject private var license: LicenseViewModel

    var activeModel: (any TranscriptionModel)? = nil

    private var modelName: String {
        guard let current = activeModel ?? whisper.currentTranscriptionModel else { return "Choose a speech model" }
        return current.displayName
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "waveform").foregroundStyle(Ember.ink)
            VStack(alignment: .leading, spacing: 4) {
                Text(modelName).font(.headline)
                if let model = activeModel ?? whisper.currentTranscriptionModel {
                    Text(model.provider.onDevice ? "Transcribes on this Mac" : "Audio goes to your speech provider")
                        .font(.callout).foregroundStyle(Ember.secondary)
                }
                if enhancement.isEnhancementEnabled && enhancement.isConfigured {
                    Text("Your enhancement provider will receive the transcript and enabled context.")
                        .font(.callout).foregroundStyle(Ember.ink).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            if license.canUseApp {
                Menu {
                    let choices = whisper.usableModels
                    if !choices.isEmpty {
                        Section("Set default speech model") {
                            ForEach(choices, id: \.name) { option in
                                Button {
                                    whisper.setDefaultTranscriptionModel(option)
                                } label: {
                                    if option.name == whisper.currentTranscriptionModel?.name {
                                        Label(option.displayName, systemImage: "checkmark")
                                    } else {
                                        Label(option.displayName, systemImage: option.provider.onDevice ? "desktopcomputer" : "cloud")
                                    }
                                }
                            }
                        }
                    }
                    Button("Manage speech models…") {
                        NotificationCenter.default.post(name: .navigateToDestination, object: nil, userInfo: ["destination":"AI Models"])
                    }
                } label: {
                    Text(whisper.currentTranscriptionModel == nil ? "Choose model" : "Change model")
                        .fontWeight(.medium).foregroundStyle(Ember.ink)
                }
                .menuStyle(.borderlessButton).fixedSize()
                .help("Switch the default model without leaving this page")
            } else {
                Button("Trial or activation") { license.requestActivation() }.buttonStyle(EmberButtonStyle(kind: .primary))
            }
        }
        .padding(16).emberPanel()
    }
}
