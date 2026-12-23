import SwiftUI
import UniformTypeIdentifiers

struct AnimatedSaveButton: View {
    let textToSave: String
    @State private var saved = false
    @State private var failed = false
    @State private var reset: Task<Void, Never>?

    var body: some View {
        Menu {
            Button("Plain text (.txt)…") { save(markdown: false) }
            Button("Markdown (.md)…") { save(markdown: true) }
        } label: {
            Label(saved ? "Saved" : "Save", systemImage: saved ? "checkmark" : "square.and.arrow.down")
                .fontWeight(.medium)
        }
        .menuStyle(.borderlessButton).fixedSize().disabled(textToSave.isEmpty)
        .help("Save a copy as plain text or Markdown")
        .alert("Couldn’t save the transcript", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Choose a writable folder or copy the text before leaving.")
        }
        .onDisappear { reset?.cancel() }
    }

    private func save(markdown: Bool) {
        let panel = NSSavePanel()
        let ext = markdown ? "md" : "txt"
        panel.allowedContentTypes = [UTType(filenameExtension: ext) ?? .plainText]
        // No private transcript text in proposed filenames, logs or Recents.
        let stamp = Date.now.formatted(.iso8601.year().month().day().dateSeparator(.dash))
        panel.nameFieldStringValue = "EmberType \(stamp).\(ext)"
        panel.title = "Save transcript"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let result = markdown ? "# Transcript\n\n\(stamp)\n\n\(textToSave)\n" : textToSave
            try result.write(to: url, atomically: true, encoding: .utf8)
            saved = true
            reset?.cancel()
            reset = Task { @MainActor in
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                saved = false
            }
        } catch { failed = true }
    }
}
