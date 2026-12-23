import SwiftUI
import SwiftData

struct TranscriptionResultView: View {
    let transcription: Transcription
    @State private var original = false

    private var text: String { original ? transcription.text : transcription.readableText }

    private var hasText: Bool { text.contains { !$0.isWhitespace } }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Transcript").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    HStack(spacing: 8) {
                        if let model = transcription.transcriptionModelName { Text(model).lineLimit(1) }
                        Text(transcription.shortDuration).monospacedDigit()
                    }.font(.callout).foregroundStyle(Ember.secondary)
                }
                Spacer()
                if hasText && transcription.isReadable {
                    AnimatedSaveButton(textToSave: text).id(original)
                    CopyTranscriptButton(text: text).id(original)
                }
            }
            if hasText && transcription.modelContext == nil {
                Label("Copy or save this text before leaving. It won’t appear in History.", systemImage: "clock.badge.xmark")
                    .font(.callout).foregroundStyle(Ember.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if transcription.readableText != transcription.text {
                Picker("Version", selection: $original) {
                    Text("Enhanced").tag(false)
                    Text("Original").tag(true)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
            }
            Divider()
            ScrollView {
                if hasText {
                    Text(verbatim: text)
                        .textSelection(.enabled).font(.system(size: 16)).lineSpacing(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Label(transcription.emptyResultTitle, systemImage: "text.bubble")
                        .foregroundStyle(Ember.secondary).padding(24)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(20)
    }
}
