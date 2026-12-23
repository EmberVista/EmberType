import SwiftUI
import SwiftData
import AppKit
import UniformTypeIdentifiers

enum ModelFilter: String, CaseIterable, Identifiable {
    case recommended = "Recommended"
    case installed = "Installed"
    case local = "All models"
    var id: String { self.rawValue }
}

struct ModelManagementView: View {
    @ObservedObject var whisperState: WhisperState
    @State private var customModelToEdit: CustomCloudModel?
    @StateObject private var customModelManager = CustomModelManager.shared
    @EnvironmentObject private var enhancementService: AIEnhancementService
    @Environment(\.modelContext) private var modelContext
    @ObservedObject private var warmupCoordinator = WhisperModelWarmupCoordinator.shared

    @State private var selectedFilter: ModelFilter = .recommended
    @State private var isShowingSettings = false
    @State private var comparing = false
    @State private var guideSelection: String?
    @AppStorage("SelectedLanguage") private var selectedLanguage = "en"
    
    // State for the unified alert
    @State private var isShowingDeleteAlert = false
    @State private var alertTitle = ""
    @State private var alertMessage = ""
    @State private var deleteActionClosure: () -> Void = {}

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                EmberHeading("Speech models") {
                    Button("Import Whisper…") { presentImportPanel() }
                        .buttonStyle(EmberButtonStyle(kind: .link))
                    Button {
                        isShowingSettings.toggle()
                    } label: {
                        Label(isShowingSettings ? "Back to models" : "Model settings", systemImage: isShowingSettings ? "chevron.left" : "slider.horizontal.3")
                    }.buttonStyle(EmberButtonStyle())
                }.padding(.bottom, -10)

                if isShowingSettings {
                    LanguageSelectionView(whisperState: whisperState, displayMode: .full, whisperPrompt: whisperState.whisperPrompt)
                    Divider()
                    ModelSettingsView(whisperPrompt: whisperState.whisperPrompt)
                } else {
                    defaultModelSection
                    availableModelsSection
                }
            }
            .padding(.horizontal, 28).padding(.bottom, 28)
        }
        .onAppear { whisperState.refreshSpeechModels() }
        .sheet(isPresented: $comparing) {
            if let guide = ModelGuide.bundled {
                ModelGuideView(guide: guide, language: selectedLanguage) { id in
                    selectedFilter = .local
                    guideSelection = id
                    comparing = false
                }
            }
        }
        .frame(minWidth: 600, minHeight: 500)
        .background(Ember.page)
        .alert(isPresented: $isShowingDeleteAlert) {
            Alert(
                title: Text(alertTitle),
                message: Text(alertMessage),
                primaryButton: .destructive(Text("Delete"), action: deleteActionClosure),
                secondaryButton: .cancel()
            )
        }
    }
    
    private var defaultModelSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            let remote = whisperState.currentTranscriptionModel?.provider.onDevice == false
            Label(remote ? "Cloud speech" : "On-device speech", systemImage: remote ? "cloud" : "lock")
                .font(.callout).foregroundStyle(Ember.ink)
            if let model = whisperState.currentTranscriptionModel {
                Text(model.displayName).font(.system(size: 20, weight: .semibold))
                Text(remote ? "Audio goes to your speech provider. Choose a downloaded model to dictate offline." : "Your current model. Switch between installed models on Home.")
                    .frame(maxWidth: 390, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                    .font(.system(size: 13)).foregroundStyle(Ember.secondary)
            } else {
                Text("Start with Parakeet V3").font(.system(size: 20, weight: .semibold))
                Text("A good starting point for 25 languages. Download once, then dictate offline.")
                    .font(.system(size: 13)).foregroundStyle(Ember.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(19).background(alignment: .trailing) {
            EmberWave().frame(width: 165, height: 112)
        }.emberPanel()
    }

    private var availableModelsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 4) {
                ForEach(ModelFilter.allCases, id: \.self) { filter in
                    Button { guideSelection = nil; selectedFilter = filter } label: {
                        Text(filter.rawValue).font(.system(size: 13, weight: .medium))
                            .foregroundStyle(selectedFilter == filter ? Ember.ink : Color.primary)
                            .padding(.vertical, 8).padding(.horizontal, 13)
                            .background(selectedFilter == filter ? Ember.selection : Color.clear, in: RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selectedFilter == filter ? .isSelected : [])
                }
                Spacer(minLength: 4)
                if ModelGuide.bundled != nil {
                    Button { comparing = true } label: {
                        Label("Compare models", systemImage: "chart.bar.xaxis")
                    }.buttonStyle(EmberButtonStyle(kind: .link))
                }
            }
            if guideSelection != nil {
                HStack {
                    Text("From your comparison").foregroundStyle(Ember.secondary)
                    Spacer()
                    Button("Show all models") { guideSelection = nil }.buttonStyle(EmberButtonStyle(kind: .link))
                }
            }
            if filteredModels.isEmpty {
                Text("No models installed yet. Choose Recommended to download your first model.")
                    .foregroundStyle(Ember.secondary).padding(16)
            }
            LazyVStack(spacing: 11) {
                    ForEach(filteredModels, id: \.id) { model in
                        let isWarming = (model as? LocalModel).map { localModel in
                            warmupCoordinator.isWarming(modelNamed: localModel.name)
                        } ?? false

                        ModelCardRowView(
                            model: model,
                            whisperState: whisperState, 
                            isDownloaded: whisperState.availableModels.contains { $0.name == model.name },
                            isCurrent: whisperState.currentTranscriptionModel?.name == model.name,
                            downloadProgress: whisperState.downloadProgress,
                            modelURL: whisperState.availableModels.first { $0.name == model.name }?.url,
                            isWarming: isWarming,
                            deleteAction: {
                                if let speech = model as? CoreMLSpeechModel {
                                    alertTitle = "Delete \(speech.displayName)?"
                                    alertMessage = "You can download the model again. Your recordings and transcripts will stay on this Mac."
                                    deleteActionClosure = { whisperState.deleteSpeechModel(speech) }
                                    isShowingDeleteAlert = true
                                } else if let customModel = model as? CustomCloudModel {
                                    alertTitle = "Delete Custom Model"
                                    alertMessage = "Are you sure you want to delete the custom model '\(customModel.displayName)'?"
                                    deleteActionClosure = {
                                        customModelManager.removeCustomModel(withId: customModel.id)
                                        whisperState.refreshAllAvailableModels()
                                    }
                                    isShowingDeleteAlert = true
                                } else if let downloadedModel = whisperState.availableModels.first(where: { $0.name == model.name }) {
                                    alertTitle = "Delete Model"
                                    alertMessage = "Are you sure you want to delete the model '\(downloadedModel.name)'?"
                                    deleteActionClosure = {
                                        Task {
                                            await whisperState.deleteModel(downloadedModel)
                                        }
                                    }
                                    isShowingDeleteAlert = true
                                }
                            },
                            setDefaultAction: {
                                whisperState.setDefaultTranscriptionModel(model)
                            },
                            downloadAction: {
                                if let localModel = model as? LocalModel {
                                    Task { await whisperState.downloadModel(localModel) }
                                }
                            },
                            editAction: model.provider == .custom ? { customModel in
                                customModelToEdit = customModel
                            } : nil
                        )
                    }
                    
            }
        }
    }

    private var filteredModels: [any TranscriptionModel] {
        if let guideSelection, let model = whisperState.allAvailableModels.first(where: { $0.name == guideSelection }) {
            return [model]
        }
        switch selectedFilter {
        case .recommended:
            let order = ["parakeet-tdt-0.6b-v3", "parakeet-ultra", "cohere-transcribe-2.0-nano",
                         "parakeet-tdt-0.6b-v2", "cohere-transcribe-2.0", "ggml-large-v3-turbo-q5_0", "ggml-base.en"]
            return order.compactMap { name in whisperState.allAvailableModels.first { $0.name == name } }
        case .installed:
            return whisperState.usableModels.filter { $0.provider.onDevice && $0.provider != .nativeApple }
        case .local:
            return whisperState.allAvailableModels.filter { $0.provider == .local || $0.provider == .nativeApple || $0 is CoreMLSpeechModel }
        }
    }

    // MARK: - Import Panel
    private func presentImportPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.init(filenameExtension: "bin")!]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.resolvesAliases = true
        panel.title = "Select a Whisper ggml .bin model"
        if panel.runModal() == .OK, let url = panel.url {
            Task { @MainActor in
                await whisperState.importLocalModel(from: url)
            }
        }
    }
}
