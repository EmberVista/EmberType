import Foundation

/// The same counts feed the in-app guide and the private website. All lookups
/// are local. A missing measurement never inherits a score from another language.
struct ModelGuide: Decodable {
    struct Test: Decodable {
        let edits: Int
        let units: Int
        var rate: Double { Double(edits) / Double(units) }
        var percent: String {
            rate.formatted(.percent.precision(.fractionLength(2)))
        }
    }

    struct Sample: Decodable {
        let config: String
        let clips: Int
        let seconds: Double
        let metric: String
    }

    struct Option: Decodable, Identifiable {
        let id: String
        let key: String
        let name: String
        let mb: Int
        let note: String
        let languages: Set<String>
        let tests: [String: Test]
        let warmMS: Int?
        var beta: Bool { key == "nano" || key == "cohere" }
        var size: String {
            mb < 1000 ? "\(mb) MB" : (Double(mb) / 1000).formatted(.number.precision(.fractionLength(1))) + " GB"
        }
        var shortName: String {
            key == "turbo" ? "Whisper Turbo Q5" : name
        }
    }

    enum Goal: String, CaseIterable {
        case everyday = "Everyday use"
        case errors = "Lowest error rate"
        case storage = "Smallest download"
    }

    enum EnglishSample: String, CaseIterable {
        case phrases = "Read sentences"
        case harder = "Harder audiobook clips"
        case clean = "Clean audiobook clips"
    }

    let schema: Int
    let languages: [String: String]
    let samples: [String: Sample]
    let models: [Option]
    static let bundled = load(Bundle.main.url(forResource: "ModelComparison", withExtension: "json"))

    static func load(_ url: URL?) -> ModelGuide? {
        guard let url, url.isFileURL, let data = try? Data(contentsOf: url),
              let guide = try? JSONDecoder().decode(Self.self, from: data), guide.schema == 1,
              guide.languages["en"] != nil, !guide.models.isEmpty,
              Set(guide.models.map(\.id)).count == guide.models.count,
              guide.models.allSatisfy({ model in
                  model.mb > 0 && !model.languages.isEmpty &&
                  model.tests.allSatisfy { code, result in
                      result.units > 0 && result.edits >= 0 &&
                      (["clean", "test-other"].contains(code) ? model.languages.contains("en")
                        : model.languages.contains(code) && guide.samples[code] != nil)
                  }
              }) else { return nil }
        return guide
    }

    var languageCodes: [String] {
        languages.keys.sorted { (languages[$0] ?? $0).localizedStandardCompare(languages[$1] ?? $1) == .orderedAscending }
    }

    func testID(for language: String, sample: EnglishSample) -> String {
        guard language == "en" else { return language }
        switch sample {
        case .phrases: return "en"
        case .harder: return "test-other"
        case .clean: return "clean"
        }
    }

    /// Only compare results from the same sample. Use integer counts for ties,
    /// since neighboring results can round to the same display percentage.
    func accuracyNote(_ options: [Option], testID: String) -> (tied: Bool, text: String)? {
        guard let first = options.first, let result = first.tests[testID] else { return nil }
        let others = options.dropFirst().filter { $0.tests[testID]?.units == result.units }
        let peers = others.filter { $0.tests[testID]?.edits == result.edits }
        let unit = samples[testID]?.metric == "CER" ? "characters" : "words"
        let count = result.units.formatted()
        if !peers.isEmpty {
            let names = peers.map(\.shortName).joined(separator: " and ")
            return (true, "Tied with \(names). Each needed \(result.edits) edits across \(count) \(unit).")
        }
        guard let next = others.first, let second = next.tests[testID], second.edits > result.edits else { return nil }
        let delta = second.edits - result.edits
        if delta == 1 { return (false, "Just one edit separated it from \(next.shortName) across \(count) \(unit). Try both on your own voice.") }
        return (false, "It needed \(delta) fewer edits than \(next.shortName) across \(count) \(unit) in this test.")
    }

    func matches(language: String, other: String = "", goal: Goal = .everyday,
                 sample: EnglishSample = .phrases) -> [Option] {
        let options = models.filter {
            $0.languages.contains(language) && (other.isEmpty || $0.languages.contains(other))
        }
        let code = testID(for: language, sample: sample)
        let preferEnglish = language == "en" && (other.isEmpty || other == "en")
        // Sorts are stable. Keep the editorial order on ties, favoring the
        // English-only download if the user selected English alone.
        let ordered = preferEnglish ? options.sorted { $0.languages.count == 1 && $1.languages.count != 1 } : options
        switch goal {
        case .everyday:
            // In the Greek sample both multilingual Parakeets missed >30%.
            // Prefer the compact Nano or, for language pairs it lacks, Turbo.
            if language == "el" || other == "el" {
                let rank = ["nano": 0, "turbo": 1]
                return options.sorted { (rank[$0.key] ?? 2) < (rank[$1.key] ?? 2) }
            }
            return options
        case .storage:
            return ordered.sorted { $0.mb < $1.mb }
        case .errors:
            return options.sorted {
                ($0.tests[code]?.rate ?? .infinity) < ($1.tests[code]?.rate ?? .infinity)
            }
        }
    }
}
