import SwiftUI

/// The picker is exploratory. Showing a model returns to its ordinary card,
/// leaving downloads, selected language and the active model under user control.
struct ModelGuideView: View {
    let guide: ModelGuide
    let showModel: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var language: String
    @State private var other: String
    @State private var goal: ModelGuide.Goal
    @State private var sample: ModelGuide.EnglishSample
    @State private var showingMethod = false

    init(guide: ModelGuide, language: String, other: String = "",
         goal: ModelGuide.Goal = .everyday, sample: ModelGuide.EnglishSample = .harder,
         showModel: @escaping (String) -> Void) {
        self.guide = guide
        self.showModel = showModel
        let primary = guide.languages[language] == nil ? "en" : language
        _language = State(initialValue: primary)
        _other = State(initialValue: other != primary && guide.languages[other] != nil ? other : "")
        _goal = State(initialValue: goal)
        _sample = State(initialValue: sample)
    }

    private var code: String { guide.testID(for: language, sample: sample) }
    private var firstLanguage: String { language == "zh" ? "Mandarin" : (guide.languages[language] ?? language) }
    private var metric: String { guide.samples[code]?.metric ?? "WER" }
    private var tested: Bool { guide.samples[language] != nil }
    private var timed: Bool { code == "test-other" && other.isEmpty }
    private var choices: [ModelGuide.Option] {
        guide.matches(language: language, other: other, goal: goal, sample: sample)
    }
    private var sampleLabel: String {
        switch code {
        case "test-other": return "99 English clips from 33 speakers"
        case "clean": return "73 English clips from one speaker"
        default:
            if let sample = guide.samples[code] {
                return "\(sample.clips) \(firstLanguage) recordings"
            }
            return "No \(firstLanguage) benchmark yet"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text("Compare local models").font(.system(size: 21, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button { showingMethod = true } label: {
                    Label("How we tested", systemImage: "info.circle")
                }.buttonStyle(EmberButtonStyle(kind: .link))
                    .popover(isPresented: $showingMethod) { method }
                Button("Done") { dismiss() }.buttonStyle(EmberButtonStyle()).keyboardShortcut(.cancelAction)
            }
            HStack(spacing: 2) {
                EmberChooser("I speak", icon: "globe", value: firstLanguage) { close in
                    LanguageChoices(options: guide.languages, code: language) { id in
                        if id == other { other = "" }
                        language = id
                        if guide.samples[id] == nil && goal == .errors { goal = .everyday }
                        close()
                    }
                }
                if !other.isEmpty {
                    Button {
                        let old = language
                        language = other
                        other = old
                        if guide.samples[language] == nil && goal == .errors { goal = .everyday }
                    } label: {
                        Image(systemName: "arrow.left.arrow.right").frame(width: 24, height: 28)
                    }.buttonStyle(EmberButtonStyle(kind: .link))
                        .accessibilityLabel("Swap languages")
                        .help("Swap languages to rank by the other language’s results.")
                } else { Divider().frame(height: 34) }
                EmberChooser("I also speak", icon: "plus.bubble", value: guide.languages[other] ?? "Add a language") { close in
                    if !other.isEmpty {
                        Button("Remove second language") { other = ""; close() }.buttonStyle(EmberButtonStyle(kind: .link))
                    }
                    LanguageChoices(options: guide.languages.filter { $0.key != language }, code: other) { id in
                        other = id
                        close()
                    }
                }
                Divider().frame(height: 34)
                EmberChooser("Sort by", icon: "arrow.up.arrow.down", value: goal.rawValue) { close in
                    ForEach(ModelGuide.Goal.allCases, id: \.self) { option in
                        Button { goal = option; close() } label: {
                            HStack {
                                Text(option.rawValue)
                                Spacer()
                                if goal == option { Image(systemName: "checkmark") }
                            }
                        }.buttonStyle(EmberButtonStyle(kind: .quiet)).disabled(option == .errors && !tested)
                    }
                }
            }.padding(5).emberPanel()
            if let option = choices.first { suggestion(option) }
            HStack(spacing: 9) {
                if language == "en" {
                    Picker("English recordings", selection: $sample) {
                        ForEach(ModelGuide.EnglishSample.allCases, id: \.self) { set in
                            Text(set.rawValue).tag(set)
                        }
                    }.labelsHidden().frame(width: 188)
                }
                Text(sampleLabel).font(.callout).foregroundStyle(Ember.secondary)
                Spacer()
                Text("\(choices.count) models").foregroundStyle(Ember.secondary).font(.callout)
            }
            VStack(spacing: 0) {
                line(nil).foregroundStyle(Ember.secondary).background(Ember.inset)
                GeometryReader { bounds in
                    let count = max(1, (bounds.size.height / 32).rounded(.down))
                    let rowHeight = max(32, bounds.size.height / count)
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(choices) { model in
                                line(model)
                                    .frame(height: rowHeight)
                                    .overlay(alignment: .top) { Divider() }
                            }
                        }.scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.viewAligned)
                    .id([language, other, goal.rawValue, sample.rawValue])
                }
            }.emberPanel(Ember.page)
            Text(footer).font(.system(size: 12)).foregroundStyle(Ember.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(22).frame(width: 754, height: 558)
        .background(Ember.page).tint(Ember.ink)
    }

    private var headline: String {
        if goal == .storage { return "Smallest download" }
        guard goal == .errors, tested else { return "A good place to start" }
        let tied = guide.accuracyNote(choices, testID: code)?.tied == true
        return (tied ? "Tied for fewest errors" : "Fewest errors") + " in this \(firstLanguage) sample"
    }

    private func suggestion(_ option: ModelGuide.Option) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text(headline)
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Ember.ink)
                Text(option.name + (option.beta ? "  ·  Beta" : "")).font(.system(size: 17, weight: .semibold))
                Text(explanation(option)).font(.system(size: 13)).foregroundStyle(Ember.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button("Show model") { showModel(option.id) }.buttonStyle(EmberButtonStyle(kind: .primary))
                .help("See its download and selection controls without changing your settings.")
        }
        .padding(.horizontal, 16).padding(.vertical, 13).emberPanel()
    }

    private func explanation(_ option: ModelGuide.Option) -> String {
        if goal == .everyday, option.key == "nano", language == "el" || other == "el" {
            return "Nano made fewer errors than both multilingual Parakeets in our Greek test. Select Greek for short phrases."
        }
        if language == "hi" || other == "hi" {
            if goal == .errors && language == "hi" {
                return "Even our best Hindi result needed frequent corrections. Check the script, names and spelling before you send."
            }
            return "On our Hindi recordings the smaller models sometimes used a different script. Check names and spelling."
        }
        if goal == .errors, let note = guide.accuracyNote(choices, testID: code) { return note.text }
        if goal == .storage, let rate = option.tests[code]?.rate, rate > 0.2 {
            return "This small model needed frequent corrections in our sample. Sort by lowest error rate to compare alternatives."
        }
        if language == "yue" || other == "yue" {
            return "Choose Cantonese for short phrases. We haven’t tested its accuracy yet."
        }
        return option.note
    }

    private func line(_ option: ModelGuide.Option?) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 5) {
                Text(option?.shortName ?? "Model").fontWeight(.medium)
                if option?.beta == true { Text("Beta").font(.caption).foregroundStyle(Ember.secondary) }
            }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Text(option?.size ?? "Download").frame(width: 82, alignment: .trailing)
            if !tested {
                Text(option.map { String($0.languages.count) } ?? "Languages")
                    .frame(width: 112, alignment: .trailing)
            } else if let option {
                measurement(option, id: code, label: firstLanguage)
            } else {
                Text(other.isEmpty ? (metric == "CER" ? "Character error" : "Word error") : firstLanguage)
                    .frame(width: 112, alignment: .trailing)
            }
            if !other.isEmpty && guide.samples[other] != nil {
                if let option { measurement(option, id: other, label: guide.languages[other] ?? other) }
                else { Text(guide.languages[other] ?? other).frame(width: 112, alignment: .trailing) }
            } else if timed {
                Text(option.map { $0.warmMS.map { "\($0) ms" } ?? "No test" } ?? "Median time")
                    .frame(width: 90, alignment: .trailing)
            }
            Group {
                if let option {
                    Button("Show") { showModel(option.id) }.buttonStyle(EmberButtonStyle(kind: .link))
                        .accessibilityLabel("Show \(option.name)")
                } else { Color.clear.frame(height: 1) }
            }.frame(width: 52, alignment: .trailing)
        }
        .font(.system(size: option == nil ? 12 : 13)).monospacedDigit()
        .frame(minHeight: option == nil ? 30 : 32, maxHeight: option == nil ? 30 : .infinity)
        .padding(.horizontal, 12)
        .background(option != nil && option?.id == choices.first?.id ? Ember.selection.opacity(0.58) : Color.clear)
    }

    private func measurement(_ option: ModelGuide.Option, id: String, label: String) -> some View {
        let value = option.tests[id]
        let kind = guide.samples[id]?.metric == "CER" ? "character" : "word"
        let details = value.map { "\($0.edits) \(kind) edits across \($0.units) reference \(kind)s" }
            ?? "We haven’t measured this combination."
        return Text(value?.percent ?? "No test")
            .foregroundStyle(value == nil ? Ember.secondary : Color.primary)
            .frame(width: 112, alignment: .trailing).help(details)
            .accessibilityLabel("\(label), \(details)")
    }

    private var footer: String {
        if !other.isEmpty {
            let otherName = other == "zh" ? "Mandarin" : guide.languages[other] ?? other
            guard let second = guide.samples[other] else {
                return "We haven’t tested \(otherName). These models support both languages. Try your own recording in Transcribe file."
            }
            let firstUnit = metric == "CER" ? "character" : "word"
            let secondUnit = second.metric == "CER" ? "character" : "word"
            let units = tested && firstUnit != secondUnit ?
                "We counted \(firstUnit) errors in \(firstLanguage) and \(secondUnit) errors in \(otherName)." :
                "We counted \(secondUnit) errors. Lower rates are better."
            return "We tested \(second.clips) \(otherName) recordings separately. \(units)"
        }
        if !tested { return "These models support \(firstLanguage). Compare them on the same short recording in Transcribe file." }
        let unit = metric == "CER" ? "characters" : "words"
        return "Lower error is better. We count changes needed per 100 reference \(unit)." +
            (timed ? " Times are for warm processing on one M4 Pro Mac." : " Your results can vary with your voice and room.")
    }

    private var method: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("How we tested").font(.headline)
            Text("On a Mac with M4 Pro and 24 GB of memory, we transcribed the same 16 kHz mono clips locally. We selected the spoken language where supported. Parakeet V3 and Ultra detect it automatically.")
            Text("FLEURS by Conneau and colleagues provided 30 different read sentences per tested language. The English audiobook sets use LibriSpeech by Panayotov and colleagues. The harder set has 1,800 words and the clean set has 1,150.")
            Text("Each insertion, deletion or substitution counts as one error. Repeated words can push the rate above 100%. We score raw speech before your dictionary or text cleanup. These small samples do not measure everyday conversations.")
            Text("We timed the harder English clips after the first one. Core ML includes opening the file. Whisper starts with decoded samples. Download sizes are approximate. No test means no measurement for this model and sample.")
            Text("Both datasets are licensed under CC BY 4.0. Audio stays on your Mac when you use a local model.")
            Link("See the results and method online", destination: URL(string: "https://embertype.com/recommended-models/#method")!)
                .foregroundStyle(Ember.ink)
        }.font(.callout).fixedSize(horizontal: false, vertical: true).frame(width: 362, alignment: .leading).padding(17)
    }
}
