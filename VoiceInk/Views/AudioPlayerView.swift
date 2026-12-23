import SwiftUI
import AVFoundation

extension TimeInterval {
    func formatTiming() -> String {
        guard isFinite, self > 0, self < 1e10 else { return "0s" }
        if self < 1 { return String(format: "%.0fms", self * 1000) }
        if self < 60 { return String(format: "%.1fs", self) }
        return "\(Int(self) / 60)m \(Int(self) % 60)s"
    }

    var playbackTime: String {
        let seconds = isFinite ? Int(max(0, min(self, 1e9))) : 0
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

enum WaveformGenerator {
    /// Read one window per bar, bounded independently of the recording length.
    static func samples(from url: URL, count: Int = 120) async -> [CGFloat] {
        guard let file = try? AVAudioFile(forReading: url), file.length > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4096) else { return [] }
        let stride = max(1, file.length / Int64(count))
        var peaks = [Float]()
        for i in 0..<count {
            guard !Task.isCancelled else { return [] }
            file.framePosition = min(Int64(i) * stride, file.length - 1)
            do { try file.read(into: buffer, frameCount: AVAudioFrameCount(min(4096, stride))) }
            catch { return [] }
            guard let data = buffer.floatChannelData?[0] else { return [] }
            var maxValue: Float = 0
            for index in 0..<Int(buffer.frameLength) { maxValue = max(maxValue, abs(data[index])) }
            peaks.append(maxValue)
        }
        let top = max(0.001, peaks.max() ?? 0)
        return peaks.map { CGFloat(sqrt($0 / top)) }
    }
}

@MainActor
final class AudioPlayerManager: ObservableObject {
    private var player: AVAudioPlayer?
    private var clock: Task<Void, Never>?
    @Published private(set) var playing = false
    @Published private(set) var current: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0
    @Published private(set) var samples = [CGFloat]()
    @Published private(set) var problem: String?
    @Published var rate: Float = 1 { didSet { player?.rate = rate } }

    func load(_ url: URL) async {
        do {
            let audio = try AVAudioPlayer(contentsOf: url)
            audio.enableRate = true
            audio.rate = rate
            player = audio
            duration = audio.duration
            samples = await WaveformGenerator.samples(from: url)
        } catch { problem = "This recording couldn’t be opened." }
    }

    func toggle() {
        guard !playing else { pause(); return }
        if current >= duration { seek(0) }
        guard let player, player.play() else { problem = "Couldn’t play this audio."; return }
        problem = nil
        playing = true
        clock?.cancel()
        clock = Task { @MainActor [weak self, weak player] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                guard let self, let player else { return }
                current = player.currentTime
                if !player.isPlaying { pause(); seek(0); return }
            }
        }
    }

    func seek(_ time: TimeInterval) {
        current = min(max(time, 0), duration)
        player?.currentTime = current
    }

    func pause() {
        clock?.cancel()
        player?.pause()
        playing = false
    }
}

struct AudioPlayerView: View {
    let url: URL
    let onNew: (UUID) -> Void
    @EnvironmentObject private var whisper: WhisperState
    @Environment(\.modelContext) private var context
    @StateObject private var audio = AudioPlayerManager()
    @State private var retrying = false
    @State private var failure: String?
    @State private var retrySheet = false
    @State private var temporaryResult: Transcription?
    @State private var retryModel = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 11) {
                Button(action: audio.toggle) {
                    Image(systemName: audio.playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 14)).frame(width: 34, height: 34)
                        .foregroundStyle(.black).background(Ember.gold, in: Circle())
                }
                .buttonStyle(.plain).disabled(audio.duration == 0)
                .accessibilityLabel(audio.playing ? "Pause" : "Play").help(audio.playing ? "Pause" : "Play")
                waveform
                Menu {
                    ForEach([Float(0.75), 1, 1.25, 1.5, 2], id: \.self) { rate in
                        Button("\(rate.formatted())×") { audio.rate = rate }
                    }
                } label: { Text("\(audio.rate.formatted())×").fontWeight(.medium).monospacedDigit() }
                .menuStyle(.borderlessButton).fixedSize().help("Playback speed")
            }
            HStack {
                Text("\(audio.current.playbackTime) / \(audio.duration.playbackTime)")
                    .foregroundStyle(Ember.secondary).font(.callout).monospacedDigit()
                Spacer()
                if retrying { ProgressView().controlSize(.small) }
                Button {
                    guard whisper.serviceRegistry.mayBegin() else { return }
                    audio.pause()
                    retryModel = whisper.currentTranscriptionModel?.name ?? ""
                    retrySheet = true
                } label: {
                    Label(retrying ? "Transcribing…" : "Retranscribe…", systemImage: "arrow.clockwise")
                }
                .buttonStyle(EmberButtonStyle(kind: .link)).disabled(retrying)
            }
            if let message = failure ?? audio.problem {
                Text(message).foregroundStyle(Ember.ink).font(.callout)
            }
        }
        .padding(.horizontal, 16).padding(.top, 15).padding(.bottom, 9).emberPanel()
        .task(id: url) { await audio.load(url) }
        .onDisappear { audio.pause() }
        .sheet(isPresented: $retrySheet) { options }
        .sheet(item: $temporaryResult) { item in
            VStack(alignment: .trailing) {
                TranscriptionResultView(transcription: item)
                Button("Done") { temporaryResult = nil }.keyboardShortcut(.defaultAction)
            }
            .padding(20).frame(width: 520, height: 370).background(Ember.page)
        }
    }

    private var waveform: some View {
        GeometryReader { g in
            Canvas { context, size in
                let width = size.width / CGFloat(max(1, audio.samples.count))
                let progress = audio.current / max(0.001, audio.duration)
                for (i, value) in audio.samples.enumerated() {
                    let height = max(3, value * size.height)
                    let x = CGFloat(i) * width
                    let rect = CGRect(x: x, y: (size.height - height) / 2, width: max(0.8, width * 0.58), height: height)
                    context.fill(Path(roundedRect: rect, cornerRadius: 1),
                                 with: .color(x <= progress * size.width ? Ember.gold : Ember.secondary.opacity(0.68)))
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { point in
                audio.seek(point.location.x / max(1, g.size.width) * audio.duration)
            })
        }
        .frame(height: 35)
        .accessibilityElement()
        .accessibilityLabel("Playback position")
        .accessibilityValue("\(audio.current.playbackTime) of \(audio.duration.playbackTime)")
        .accessibilityAdjustableAction { direction in audio.seek(audio.current + (direction == .increment ? 5 : -5)) }
    }

    private var options: some View {
        let models = whisper.usableModels
        let selected = models.first { $0.name == retryModel }
        return VStack(alignment: .leading, spacing: 15) {
            Text("Retranscribe recording").font(.title2.bold())
            Text(TranscriptionDelivery.immediate
                 ? "Copy or save the new text before closing it. Your original recording stays unchanged."
                 : "This creates a separate transcript. Your original and default speech model stay unchanged.")
                .foregroundStyle(Ember.secondary).fixedSize(horizontal: false, vertical: true)
            Picker("Speech model", selection: $retryModel) {
                if selected == nil { Text("Choose model").tag(retryModel) }
                ForEach(models, id: \.name) { model in Text(model.displayName).tag(model.name) }
            }
            if let selected {
                Label(selected.provider.onDevice ? "Speech stays on this Mac." : "Audio will be sent to \(selected.displayName).",
                      systemImage: selected.provider.onDevice ? "lock" : "cloud")
                    .font(.callout)
            }
            if whisper.enhancementService?.isEnhancementEnabled == true {
                Text("Text enhancement is on. Your provider may receive the transcript.").font(.callout)
            }
            HStack {
                Spacer()
                Button("Cancel") { retrySheet = false }.keyboardShortcut(.cancelAction)
                Button("Retranscribe") {
                    guard let selected else { return }
                    retrySheet = false
                    retranscribe(selected)
                }.buttonStyle(EmberButtonStyle(kind: .primary)).disabled(selected == nil)
            }
        }
        .padding(24).frame(width: 408).background(Ember.page)
    }

    private func retranscribe(_ model: any TranscriptionModel) {
        guard !retrying else { return }
        retrying = true
        failure = nil
        Task {
            defer { retrying = false }
            do {
                let service = AudioTranscriptionService(modelContext: context, whisperState: whisper)
                let result = try await service.retranscribeAudio(from: url, using: model)
                if result.modelContext == nil { temporaryResult = result } else { onNew(result.id) }
            } catch { failure = error.localizedDescription }
        }
    }
}
