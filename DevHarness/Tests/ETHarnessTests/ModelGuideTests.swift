import Foundation
import LocalSpeech
import XCTest
@testable import ETHarness

final class ModelGuideTests: XCTestCase {
    private func guide() throws -> ModelGuide {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        return try XCTUnwrap(ModelGuide.load(root.appendingPathComponent("VoiceInk/Resources/ModelComparison.json")))
    }

    func testTheGuideUsesRealLanguagesAndOnlyLocalModels() throws {
        let data = try guide()
        XCTAssertEqual(data.models.count, 13)
        XCTAssertEqual(data.languageCodes.count, 100)
        XCTAssertEqual(data.samples.count, 17)
        let measured = data.models.reduce(0) { total, model in
            total + model.tests.keys.filter { data.samples[$0] != nil }.count
        }
        XCTAssertEqual(measured, 155)
        XCTAssertEqual(data.models.filter { !$0.tests.isEmpty }.count, 13)
        for model in data.models where !model.tests.isEmpty {
            let expected = model.languages.intersection(Set(data.samples.keys))
            XCTAssertEqual(expected, Set(model.tests.keys).intersection(data.samples.keys))
        }
        XCTAssertEqual(data.samples.values.reduce(0) { $0 + $1.clips }, 510)
        for checkpoint in SpeechModel.allCases {
            let option = try XCTUnwrap(data.models.first { $0.id == checkpoint.rawValue })
            XCTAssertEqual(option.languages, checkpoint.languages)
            XCTAssertEqual(option.beta, checkpoint.isCohere)
        }
        XCTAssertTrue(data.models.allSatisfy { $0.id.hasPrefix("ggml-") || SpeechModel(rawValue: $0.id) != nil })
        XCTAssertTrue(data.models.allSatisfy { $0.languages.isSubset(of: Set(data.languageCodes)) })
        XCTAssertEqual(data.matches(language: "en").first?.key, "v3")
        XCTAssertEqual(data.matches(language: "ja").first?.key, "nano")
        XCTAssertEqual(data.matches(language: "hi").first?.key, "turbo")
        XCTAssertEqual(data.matches(language: "el").first?.key, "nano")
        XCTAssertEqual(data.matches(language: "el", other: "uk").first?.key, "turbo")
        XCTAssertEqual(Set(data.matches(language: "yue").map(\.key)), ["turbo", "large3", "turbo_full"])
        XCTAssertTrue(data.matches(language: "unknown").isEmpty)
    }

    func testLanguagePairsNeverShowUnsupportedCheckpoints() throws {
        let data = try guide()
        let pair = data.matches(language: "ja", other: "es")
        XCTAssertTrue(pair.contains(where: { $0.key == "nano" }))
        XCTAssertFalse(pair.contains(where: { $0.key == "v2" || $0.key == "v3" }))
        XCTAssertEqual(data.matches(language: "en", other: "hi", goal: .storage).first?.key, "tiny")
        XCTAssertEqual(data.matches(language: "en", goal: .storage).first?.key, "tiny_en")
        for code in data.languageCodes {
            let supported = data.matches(language: code, other: "en")
            XCTAssertFalse(supported.isEmpty)
            XCTAssertTrue(supported.allSatisfy { $0.languages.contains(code) && $0.languages.contains("en") })
        }
    }

    func testUnmeasuredDoesNotBecomeZeroOrInheritEnglishEvidence() throws {
        let data = try guide()
        let options = data.matches(language: "sv", goal: .errors, sample: .harder)
        XCTAssertNil(data.samples["sv"])
        XCTAssertTrue(options.allSatisfy { $0.tests["sv"] == nil })
        XCTAssertEqual(data.testID(for: "sv", sample: .harder), "sv")
        XCTAssertEqual(data.testID(for: "fr", sample: .clean), "fr")
        XCTAssertEqual(data.samples["zh"]?.metric, "CER")
        XCTAssertEqual(data.samples["ja"]?.metric, "CER")
        XCTAssertEqual(data.samples["ko"]?.metric, "WER")
        XCTAssertEqual(data.samples["zh"]?.config, "cmn_hans_cn")
        XCTAssertNil(ModelGuide.load(URL(string: "https://example.invalid")))
    }

    func testTiesAndSmallMarginsUseTheSelectedSampleOnly() throws {
        let guide = try guide()
        let clean = guide.matches(language: "en", goal: .errors, sample: .clean)
        let tie = try XCTUnwrap(guide.accuracyNote(clean, testID: "clean"))
        XCTAssertTrue(tie.tied)
        XCTAssertTrue(tie.text.contains("Cohere Transcribe 2"))
        let russian = guide.matches(language: "ru", goal: .errors)
        XCTAssertTrue(guide.accuracyNote(russian, testID: "ru")?.tied == true)
        let spanish = guide.matches(language: "es", other: "ja", goal: .errors)
        let margin = try XCTUnwrap(guide.accuracyNote(spanish, testID: "es"))
        XCTAssertFalse(margin.tied)
        XCTAssertTrue(margin.text.contains("one edit"))
        XCTAssertTrue(guide.accuracyNote(spanish, testID: "ja")?.text.contains("characters") == true)
        XCTAssertNil(guide.accuracyNote(spanish, testID: "sv"))
        XCTAssertNil(guide.accuracyNote([], testID: "clean"))
        let smaller = guide.matches(language: "en", goal: .storage)
        XCTAssertNil(guide.accuracyNote(Array(smaller.prefix(1)), testID: "clean"))
    }

    func testExactEnglishCountsAndTimeOnHarderSet() throws {
        let data = try guide()
        let options = data.matches(language: "en", goal: .errors, sample: .harder)
        XCTAssertEqual(options.first?.key, "cohere")
        let test = try XCTUnwrap(options.first?.tests["test-other"])
        XCTAssertEqual(test.edits, 56)
        XCTAssertEqual(test.units, 1800)
        XCTAssertEqual(options.first?.warmMS, 602)
        XCTAssertEqual(options.filter { $0.tests["clean"]?.units == 1150 }.count, 13)
        XCTAssertEqual(options.filter { $0.warmMS ?? 0 > 0 }.count, 13)
        XCTAssertEqual(options.filter { $0.tests["test-other"]?.units == 1800 }.count, 13)
        XCTAssertEqual(data.testID(for: "en", sample: .phrases), "en")
    }

    func testErrorsSortOnlyWithinMatchingSamplesAndMissingResultsComeLast() throws {
        let data = try guide()
        for code in data.samples.keys {
            let options = data.matches(language: code, goal: .errors)
            let scores = options.map { $0.tests[code]?.rate ?? .infinity }
            XCTAssertEqual(scores, scores.sorted())
            XCTAssertEqual(Set(options.compactMap { $0.tests[code]?.units }).count, 1)
            XCTAssertTrue(options.first?.tests[code]?.rate.isFinite == true)
        }
    }
}
