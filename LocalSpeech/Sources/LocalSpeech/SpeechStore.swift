import Foundation
import FluidAudio

public enum SpeechError: LocalizedError {
    case missing(SpeechModel)
    case incompleteTranscript
    case invalidAudio

    public var errorDescription: String? {
        switch self {
        case .missing(let model):
            "The files for \(model.displayName) are missing or incomplete. Download it in AI Models."
        case .incompleteTranscript:
            "The recording exceeded this model’s word limit. Retry with shorter sections or another model."
        case .invalidAudio:
            "This recording contains no readable audio."
        }
    }
}

/// New downloads belong to EmberType. Older FluidAudio versions used a shared
/// directory ending in "-coreml". Reuse only installs selected by EmberType.
public struct SpeechStore: Sendable {
    let root: URL
    let legacyRoot: URL
    let legacyModels: Set<SpeechModel>

    public init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.init(root: support.appendingPathComponent("com.embervista.EmberType/SpeechModels"),
                  legacyRoot: MLModelConfigurationUtils.defaultModelsDirectory(),
                  legacyModels: Set([SpeechModel.v2, .v3].filter {
                      UserDefaults.standard.bool(forKey: "ParakeetModelDownloaded_\($0.rawValue)")
                  }))
    }

    public init(root: URL, legacyRoot: URL, legacyModels: Set<SpeechModel>) {
        self.root = root
        self.legacyRoot = legacyRoot
        self.legacyModels = legacyModels.intersection([.v2, .v3])
    }

    func legacyDirectory(for model: SpeechModel) -> URL? {
        guard legacyModels.contains(model) else { return nil }
        let old = legacyRoot.appendingPathComponent(model.rawValue + "-coreml")
        // Both 1.1.x versions used JointDecision and the same bundle names.
        return Self.complete(old, files: SpeechModel.v2.requiredFiles) ? old : nil
    }

    private func currentDirectory(for model: SpeechModel) -> URL {
        root.appendingPathComponent(model.repo.folderName)
    }

    public func directory(for model: SpeechModel) -> URL {
        legacyDirectory(for: model) ?? currentDirectory(for: model)
    }

    public func isInstalled(_ model: SpeechModel) -> Bool {
        legacyDirectory(for: model) != nil || Self.complete(currentDirectory(for: model), files: model.requiredFiles)
    }

    private static func complete(_ directory: URL, files: Set<String>) -> Bool {
        files.allSatisfy { name in
            let url = directory.appendingPathComponent(name)
            let paths = name.hasSuffix(".mlmodelc")
                ? ["coremldata.bin", "model.mil", "weights/weight.bin"].map { url.appendingPathComponent($0) }
                : [url]
            return paths.allSatisfy { ((try? $0.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) > 0 }
        }
    }

    // ModelRegistry is process-wide. Swift initializes this once, before
    // the first download, even if multiple cards are clicked at once.
    private static let configureDownloads: Void = {
        ModelRegistry.revisionOverrides = [
            Repo.parakeetV2.remotePath: "ee09c569f73759e6d44c9bd16766f477b2b36d39",
            Repo.parakeetV3.remotePath: "7dd20fe6b1797d35f5e3307e8b1732d9a178edfe",
            Repo.parakeetUltra.remotePath: "95eaa59a39d4394f047a4dc5cce480388a60d1b6",
            Repo.cohereTranscribe2NanoCoreml.remotePath: "e7abe35295a4d6e7cea3d8c81655f7223f10b31f",
            Repo.cohereTranscribe2Coreml.remotePath: "3f6bb6d6f043ce1b3f642a1e879f3aea01ece01c",
            Repo.vad.remotePath: "b419383c55c110e2c9271fa6ee0ea83d03c70d96"
        ]
    }()

    /// The only path that contacts the model host. No recording is needed.
    public func download(_ model: SpeechModel, progress: @escaping @Sendable (Double) -> Void) async throws {
        _ = Self.configureDownloads
        if !isInstalled(model) {
            // Keep incomplete and unvalidated bundles out of the model picker,
            // even if the app quits while downloading the last dependency.
            let staging = SpeechStore(root: root.appendingPathComponent(".downloading"),
                                      legacyRoot: legacyRoot, legacyModels: [])
            let limit: Int64 = model == .cohere ? 4_500_000_000 : 700_000_000
            try await ModelHub.download(model.repo, to: staging.root, variant: model.isCohere ? "base" : nil,
                                        config: DownloadConfig(maxTotalBytes: limit)) {
                // FluidAudio reserves the second half of progress for compilation.
                progress(min(0.95, 1.9 * $0.fractionCompleted))
            }
            let pending = staging.currentDirectory(for: model)
            do {
                _ = try await SpeechEngine.load(model, from: staging)
            } catch {
                // Network failures keep resumable partial files. A broken model
                // that failed to load needs a clean download on retry.
                try? FileManager.default.removeItem(at: pending)
                throw error
            }
            try installValidatedDirectory(pending, for: model)
        }
        if !model.isCohere, vadURL == nil {
            // VAD is optional. Missing VAD must never block an otherwise usable download.
            try? await ModelHub.download(.vad, to: root)
        }
        progress(1)
    }

    func installValidatedDirectory(_ pending: URL, for model: SpeechModel) throws {
        let target = currentDirectory(for: model)
        // Cohere model folders include their precision (q8 or f16).
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: target.path) {
            _ = try FileManager.default.replaceItemAt(target, withItemAt: pending, options: .usingNewMetadataOnly)
        } else {
            try FileManager.default.moveItem(at: pending, to: target)
        }
    }

    public func remove(_ model: SpeechModel) throws {
        let directory = directory(for: model)
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    var vadURL: URL? {
        let paths = [
            root.appendingPathComponent(Repo.vad.folderName).appendingPathComponent(ModelNames.VAD.sileroVadFile),
            legacyRoot.appendingPathComponent("silero-vad-coreml/silero-vad-unified-256ms-v6.0.0.mlmodelc")
        ]
        return paths.first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("coremldata.bin").path) }
    }
}
