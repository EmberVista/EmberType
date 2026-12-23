import SwiftUI

struct TranscriptionDetailView: View {
    let transcription: Transcription
    let onDelete: () -> Void
    let onNew: (UUID) -> Void
    @State private var original = false
    @State private var details = false
    @AppStorage("EmberReaderSize") private var size = 16.0

    private var recording: URL? {
        guard let path = transcription.audioFileURL, let url = URL(string: path),
              url.isFileURL, FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }
    private var text: String { original ? transcription.text : transcription.readableText }

    private var canUseText: Bool {
        transcription.isReadable && text.contains { !$0.isWhitespace }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(transcription.timestamp.formatted(date: .abbreviated, time: .shortened))
                        .font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
                    HStack(spacing: 6) {
                        if let model = transcription.transcriptionModelName { Text(model).lineLimit(1) }
                        if transcription.isReadable {
                            Text("·")
                            Text("\(text.split(whereSeparator: \.isWhitespace).count.formatted()) words").fixedSize()
                        }
                    }.font(.system(size: 12)).foregroundStyle(Ember.secondary)
                }
                Spacer(minLength: 2)
                Button { details.toggle() } label: { Image(systemName: "info.circle") }
                    .buttonStyle(EmberButtonStyle(kind: .quiet))
                    .accessibilityLabel("Recording details").help("Recording details")
                    .popover(isPresented: $details) {
                        TranscriptionMetadataView(transcription: transcription).frame(width: 304, height: 388)
                    }
                Menu {
                    Button("Larger text") { size = min(24, size + 2) }.disabled(size >= 24)
                    Button("Smaller text") { size = max(12, size - 2) }.disabled(size <= 12)
                    Divider()
                    Button("Export CSV…") { EmberTypeCSVExportService().exportTranscriptionsToCSV(transcriptions: [transcription]) }
                    if let recording {
                        Button("Reveal audio in Finder") { NSWorkspace.shared.activateFileViewerSelecting([recording]) }
                    }
                    Divider()
                    Button("Delete transcript…", role: .destructive, action: onDelete)
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("Text size, export and delete").accessibilityLabel("More transcript actions")
                if canUseText { AnimatedSaveButton(textToSave: text).id(original) }
                if canUseText { CopyTranscriptButton(text: text).id(original) }
            }
            .padding(.horizontal, 22).padding(.vertical, 20)
            if transcription.readableText != transcription.text {
                Picker("Version", selection: $original) {
                    Text("Enhanced").tag(false)
                    Text("Original").tag(true)
                }
                .labelsHidden().pickerStyle(.segmented).fixedSize().padding(.leading, 22).padding(.bottom, 12)
            }
            Divider().padding(.horizontal, 22)
            ScrollView {
                if !text.contains(where: { !$0.isWhitespace }) {
                    let busy = TranscriptionDelivery.inProgress.contains(transcription.id)
                    VStack(spacing: 10) {
                        Label(transcription.emptyResultTitle, systemImage: busy ? "waveform" : "text.bubble")
                            .font(.headline)
                        if !busy, recording != nil {
                            Text("Play the recording or choose Retranscribe to try another speech model.")
                                .font(.callout).multilineTextAlignment(.center)
                        }
                    }
                    .foregroundStyle(Ember.secondary).frame(maxWidth: .infinity).padding(24)
                } else {
                    Text(verbatim: text)
                        .font(.system(size: max(12, min(24, size))))
                        .lineSpacing(7).textSelection(.enabled)
                        .frame(maxWidth: 720, alignment: .leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 24).padding(.vertical, 23)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            if let recording {
                AudioPlayerView(url: recording, onNew: onNew)
                    .padding(.horizontal, 20).padding(.bottom, 18)
            } else {
                Label("No saved audio for this transcript", systemImage: "waveform.slash")
                    .font(.callout).foregroundStyle(Ember.secondary).padding(20)
            }
        }
    }
}
