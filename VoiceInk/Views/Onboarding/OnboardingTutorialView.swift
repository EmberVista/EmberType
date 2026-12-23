import SwiftUI

/// A practice take is processed locally and delivered straight to the sheet.
/// It never enters SwiftData, clipboard, power modes, enhancement or auto-send.
@MainActor
final class PracticeSession: ObservableObject {
    enum Phase { case idle, starting, recording, processing }
    @Published private(set) var phase = Phase.idle
    @Published var draft = ""
    @Published var error: String?
    private var closed = false
    private var finishRequested = false
    private let recorder = Recorder()
    private var url: URL?
    private var model: (any TranscriptionModel)?

    func toggle(whisper: WhisperState) async {
        guard !closed else { return }
        switch phase {
        case .starting:
            finishRequested = true
        case .processing:
            break
        case .recording:
            await finish(whisper)
        case .idle:
            guard NSApp.isActive, whisper.recordingState == .idle,
                  let selected = whisper.currentTranscriptionModel, selected.provider.onDevice else {
                error = "Choose an on-device speech model to practice."
                return
            }
            guard whisper.serviceRegistry.mayBegin() else { return }
            error = nil
            phase = .starting
            finishRequested = false
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("EmberType-Practice-\(UUID()).wav")
            model = selected
            url = file
            do {
                try await recorder.startRecording(toOutputFile: file)
                phase = .recording
                if closed || finishRequested { await finish(whisper) }
            } catch {
                clearRecording()
                self.error = "Couldn’t start the microphone. Check Audio input and Permissions in Settings."
            }
        }
    }

    private func finish(_ whisper: WhisperState) async {
        phase = .processing
        defer { clearRecording() }
        recorder.stopRecording()
        guard !closed, let url, let model, model.provider.onDevice else { return }
        do {
            let raw = try await whisper.serviceRegistry.transcribeDictation(audioURL: url, model: model)
            var output = TranscriptionOutputFilter.filter(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            if SpokenPunctuationProcessor.isEnabled {
                output = SpokenPunctuationProcessor.process(output, capitalizeFirstWord: true)
            } else if UserDefaults.standard.object(forKey: "IsTextFormattingEnabled") as? Bool ?? true {
                output = WhisperTextFormatter.format(output)
            }
            guard !closed else { return }
            let cleaned = WordReplacementService.shared.applyReplacements(to: output, using: whisper.modelContext)
            if cleaned.isEmpty { error = "I didn’t hear any words. Try again a little closer to the microphone." }
            else { draft += (draft.isEmpty ? "" : " ") + cleaned }
        } catch {
            self.error = "Practice couldn’t finish. Check the microphone, model and license, then try again."
        }
    }

    func close(whisper: WhisperState) async {
        closed = true
        draft = ""
        if phase == .recording { await finish(whisper) }
        if whisper.practice === self { whisper.practice = nil }
    }

    private func clearRecording() {
        if let url { try? FileManager.default.removeItem(at: url) }
        url = nil
        model = nil
        phase = .idle
    }
}

struct OnboardingTutorialView: View {
    @EnvironmentObject private var whisper: WhisperState
    @EnvironmentObject private var hotkeys: HotkeyManager
    @Environment(\.dismiss) private var dismiss
    @StateObject private var session = PracticeSession()

    private var status: String {
        switch session.phase {
        case .idle: session.draft.isEmpty ? "Try dictation" : "That’s how it works"
        case .starting: "Starting microphone…"
        case .recording: "Listening…"
        case .processing: "Transcribing on this Mac…"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Label("Practice on this Mac", systemImage: "lock").foregroundStyle(Ember.ink)
            Text(status).font(.system(size: 24, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Text("Hold \(hotkeys.dictationKey ?? "your shortcut") and say “Let’s meet at the café tomorrow.” Release to see your words here.")
                .font(.system(size: 14)).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            TextEditor(text: $session.draft).scrollContentBackground(.hidden).font(.system(size: 17))
                .padding(12).frame(height: 115).emberPanel().accessibilityLabel("Practice text")
            if let error = session.error { Text(error).foregroundStyle(Ember.ink) }
            Text("Practice skips History, the clipboard and text enhancement. Closing this sheet clears the text.")
                .foregroundStyle(Ember.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button {
                    Task { await session.toggle(whisper: whisper) }
                } label: {
                    Label(session.phase == .recording ? "Stop" : "Record a sample",
                          systemImage: session.phase == .recording ? "stop.fill" : "mic")
                }.buttonStyle(EmberButtonStyle()).disabled(session.phase == .processing || session.phase == .starting)
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(EmberButtonStyle(kind: .primary)).keyboardShortcut(.cancelAction)
            }
        }
        .padding(26).frame(width: 480).background(Ember.page)
        .onAppear { whisper.practice = session }
        .onDisappear { Task { await session.close(whisper: whisper) } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            dismiss()
        }
    }
}
