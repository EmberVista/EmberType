import XCTest
@testable import LocalSpeech

final class SpeechModelTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var old: URL { root.appendingPathComponent("legacy") }
    private var store: SpeechStore { SpeechStore(root: root, legacyRoot: old, legacyModels: [.v2, .v3]) }

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
    }

    private func write(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([1]).write(to: url)
    }

    private func makeFixture(_ directory: URL, files: Set<String>) throws {
        for file in files {
            let url = directory.appendingPathComponent(file)
            if file.hasSuffix(".mlmodelc") {
                for part in ["model.mil", "coremldata.bin", "weights/weight.bin"] {
                    try write(url.appendingPathComponent(part))
                }
            } else {
                try write(url)
            }
        }
    }

    func testStableIdentifiersAndSeparateCaches() {
        XCTAssertEqual(SpeechModel(rawValue: "parakeet-tdt-0.6b-v2"), .v2)
        XCTAssertEqual(SpeechModel(rawValue: "parakeet-tdt-0.6b-v3"), .v3)
        XCTAssertNil(SpeechModel(rawValue: "unknown-v2"))
        XCTAssertEqual(Set(SpeechModel.allCases.map { store.directory(for: $0) }).count, 5)
        XCTAssertEqual(Set(SpeechModel.allCases.filter(\.isCohere)), [.nano, .cohere])
    }

    func testLanguageCoverage() {
        XCTAssertEqual(SpeechModel.v2.languages, ["en"])
        XCTAssertEqual(SpeechModel.v3.languages.count, 25)
        XCTAssertEqual(SpeechModel.v3.languages, SpeechModel.ultra.languages)
        XCTAssertFalse(SpeechModel.ultra.languages.contains("ja"))
        XCTAssertEqual(SpeechModel.nano.languages.count, 14)
        XCTAssertEqual(SpeechModel.nano.languages, SpeechModel.cohere.languages)
        XCTAssertTrue(SpeechModel.nano.languages.isSuperset(of: ["ar", "ja", "zh", "ko", "vi"]))
    }

    func testOldV3CanLoadWithoutNewJointFileOrRedownload() throws {
        let path = old.appendingPathComponent("parakeet-tdt-0.6b-v3-coreml")
        try makeFixture(path, files: SpeechModel.v2.requiredFiles)
        XCTAssertEqual(store.directory(for: .v3).path, path.path)
        XCTAssertTrue(store.isInstalled(.v3))
        XCTAssertFalse(store.isInstalled(.ultra))
        let clean = SpeechStore(root: root, legacyRoot: old, legacyModels: [])
        XCTAssertFalse(clean.isInstalled(.v3))
        try clean.remove(.v3)
        XCTAssertTrue(store.isInstalled(.v3))
    }

    func testPartialWeightsAreNotInstalled() throws {
        let path = store.directory(for: .nano)
        try makeFixture(path, files: SpeechModel.nano.requiredFiles)
        XCTAssertTrue(store.isInstalled(.nano))
        let weights = path.appendingPathComponent("cohere_encoder_v3.mlmodelc/weights/weight.bin")
        try FileManager.default.moveItem(at: weights, to: weights.appendingPathExtension("partial"))
        XCTAssertFalse(store.isInstalled(.nano))
        try Data().write(to: weights)
        XCTAssertFalse(store.isInstalled(.nano))
    }

    func testFirstInstallCreatesPrecisionFoldersForCohere() throws {
        for model in [SpeechModel.nano, .cohere] {
            let pending = root.appendingPathComponent(".downloading").appendingPathComponent(model.repo.folderName)
            try makeFixture(pending, files: model.requiredFiles)
            try store.installValidatedDirectory(pending, for: model)
            XCTAssertTrue(store.isInstalled(model))
        }
    }

    func testDownloadOnlyAppearsAfterValidationAndReplacesPartialInstall() throws {
        let target = store.directory(for: .nano)
        try write(target.appendingPathComponent("orphan.partial"))
        let pending = root.appendingPathComponent(".downloading").appendingPathComponent(target.lastPathComponent)
        try makeFixture(pending, files: SpeechModel.nano.requiredFiles)
        XCTAssertFalse(store.isInstalled(.nano))
        try store.installValidatedDirectory(pending, for: .nano)
        XCTAssertTrue(store.isInstalled(.nano))
        XCTAssertFalse(FileManager.default.fileExists(atPath: pending.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.appendingPathComponent("orphan.partial").path))
    }

    func testDeletingOneModelPreservesOthers() throws {
        for model in SpeechModel.allCases {
            try makeFixture(store.directory(for: model), files: model.requiredFiles)
        }
        try store.remove(.ultra)
        for model in SpeechModel.allCases { XCTAssertEqual(store.isInstalled(model), model != .ultra) }
    }

    func testMissingModelFailsLocally() async {
        do {
            try await SpeechEngine(store: store).warm(.cohere)
            XCTFail("Unexpected fallback")
        } catch SpeechError.missing(.cohere) {
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
        } catch { XCTFail("Unexpected error \(error)") }
    }

    func testOnlyDigitalSilenceIsTrimmed() {
        var audio = [Float](repeating: 0, count: 16 * 1_280 + 27)
        audio[audio.count - 1] = 0.00001
        SpeechEngine.trimSilentPartialFrame(&audio)
        XCTAssertEqual(audio.count, 16 * 1_280 + 27)
        audio[audio.count - 1] = 0
        SpeechEngine.trimSilentPartialFrame(&audio)
        XCTAssertEqual(audio.count, 16 * 1_280)
        var short = [Float](repeating: 0, count: 16_001)
        SpeechEngine.trimSilentPartialFrame(&short)
        XCTAssertEqual(short.count, 16_001)
    }
}
