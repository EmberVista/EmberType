import AppKit
import LocalSpeech

extension WhisperState {
    func refreshSpeechModels() {
        let store = SpeechStore()
        installedSpeechModels = Set(SpeechModel.allCases.filter { store.isInstalled($0) }.map(\.rawValue))
    }

    @discardableResult
    func downloadSpeechModel(_ model: CoreMLSpeechModel) async -> Bool {
        let name = model.name
        guard speechDownloads.isEmpty else { return false }
        if installedSpeechModels.contains(name), SpeechStore().isInstalled(model.checkpoint) { return true }
        speechModelErrors[name] = nil
        speechDownloads.insert(name)
        downloadProgress[name] = 0
        defer {
            speechDownloads.remove(name)
            downloadProgress[name] = nil
        }
        do {
            try await SpeechStore().download(model.checkpoint) { [weak self] fraction in
                Task { @MainActor in
                    guard let self, self.speechDownloads.contains(name) else { return }
                    self.downloadProgress[name] = max(self.downloadProgress[name] ?? 0, fraction)
                }
            }
            installedSpeechModels.insert(name)
            return true
        } catch {
            speechModelErrors[name] = "Download failed. \(error.localizedDescription)"
            return false
        }
    }

    func deleteSpeechModel(_ model: CoreMLSpeechModel) {
        guard !speechDownloads.contains(model.name) else { return }
        do {
            try SpeechStore().remove(model.checkpoint)
            UserDefaults.standard.removeObject(forKey: "ParakeetModelDownloaded_\(model.name)")
            installedSpeechModels.remove(model.name)
            speechModelErrors[model.name] = nil
            if currentTranscriptionModel?.name == model.name {
                serviceRegistry.cleanup()
                currentTranscriptionModel = nil
                UserDefaults.standard.removeObject(forKey: "CurrentTranscriptionModel")
            }
        } catch {
            speechModelErrors[model.name] = "Couldn’t delete the model. \(error.localizedDescription)"
        }
    }

    func showSpeechModelInFinder(_ model: CoreMLSpeechModel) {
        NSWorkspace.shared.activateFileViewerSelecting([SpeechStore().directory(for: model.checkpoint)])
    }
}
