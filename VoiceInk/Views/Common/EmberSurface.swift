import SwiftUI

/// Shared warm neutrals keep the wordmark and waveform consistent across
/// light, dark and increased-contrast appearances.
enum Ember {
    static let page = dynamic(0xffffff, 0x181818)
    static let sidebar = dynamic(0xf4f4f3, 0x212121)
    static let raised = dynamic(0xffffff, 0x303030)
    static let panel = dynamic(0xf9f8f6, 0x21201f)
    static let inset = dynamic(0xf5f5f4, 0x242424)
    static let line = dynamic(0xe2e1df, 0x393837)
    static let secondary = dynamic(0x636260, 0xb4b2ae)
    static let ink = dynamic(0x905309, 0xffb84f)
    static let gold = DesignTokens.accent
    static let selection = dynamic(0xf5e6cf, 0x3a3023)

    private static func dynamic(_ day: Int, _ night: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let value = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? night : day
            return NSColor(srgbRed: CGFloat(value >> 16) / 255,
                           green: CGFloat((value >> 8) & 255) / 255,
                           blue: CGFloat(value & 255) / 255, alpha: 1)
        })
    }
}

struct EmberWordmark: View {
    let width: CGFloat
    var body: some View {
        LinearGradient(stops: [.init(color: .primary, location: 0.55),
                               .init(color: Ember.gold, location: 0.55)],
                       startPoint: .leading, endPoint: .trailing)
            .mask(Image("EmberTypeLogo").resizable().interpolation(.high).scaledToFit())
            .frame(width: width, height: width / 5)
            .fixedSize().accessibilityLabel("EmberType")
    }
}

struct EmberButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, quiet, link }
    var kind: Kind = .secondary
    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, kind: kind)
    }

    private struct Face: View {
        let configuration: ButtonStyle.Configuration
        let kind: Kind
        @Environment(\.isEnabled) private var enabled
        @State private var hovering = false
        private var compact: Bool { kind == .quiet || kind == .link }
        private var background: Color {
            switch kind {
            case .primary: return Ember.gold
            case .secondary: return Ember.raised
            case .quiet, .link: return .clear
            }
        }
        var body: some View {
            configuration.label
                .font(.system(size: compact ? 13 : 13.5, weight: compact ? .medium : .semibold))
                .foregroundStyle(kind == .primary ? Color.black : kind == .link ? Ember.ink : Color.primary)
                .padding(.horizontal, compact ? 6 : 14)
                .frame(minHeight: compact ? 28 : 35)
                .background(background)
                .background(hovering && enabled ? Color.primary.opacity(0.065) : .clear)
                .overlay {
                    if kind == .secondary {
                        RoundedRectangle(cornerRadius: 8).strokeBorder(Ember.line)
                    }
                }
                .overlay {
                    if !compact && hovering && enabled { Color.black.opacity(0.06) }
                }
                .clipShape(RoundedRectangle(cornerRadius: compact ? 6 : 8, style: .continuous))
                .contentShape(Rectangle())
                .brightness(configuration.isPressed ? -0.09 : 0)
                .opacity(enabled ? 1 : 0.5)
                .onHover { hovering = $0 }
        }
    }
}

struct EmberHeading<Trailing: View>: View {
    let title: String
    @ViewBuilder let trailing: Trailing

    init(_ title: String, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 10) {
            Text(title).font(.system(size: 19, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            trailing
        }
        .frame(minHeight: 58)
    }
}

struct EmberPanel: ViewModifier {
    var background: Color
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        content.background(background).clipShape(shape).overlay(shape.strokeBorder(Ember.line))
    }
}

extension View {
    func emberPanel(_ background: Color = Ember.panel) -> some View {
        modifier(EmberPanel(background: background))
    }
}

/// Decorative, deterministic waveform. This is never a live microphone meter.
struct EmberWave: View {
    @AppStorage("EmberShowGrid") private var showGrid = true
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { context, size in
            if showGrid {
                var grid = Path()
                for x in stride(from: size.width, through: 0, by: -22) {
                    grid.move(to: .init(x: x, y: 0))
                    grid.addLine(to: .init(x: x, y: size.height))
                }
                for y in stride(from: CGFloat(0), through: size.height, by: 22) {
                    grid.move(to: .init(x: 0, y: y))
                    grid.addLine(to: .init(x: size.width, y: y))
                }
                context.stroke(grid, with: .color((scheme == .dark ? Color.white : Ember.ink).opacity(0.085)), lineWidth: 0.7)
            }
            let tint = Gradient(colors: [Ember.gold, Color(red: 1, green: 0.76, blue: 0.41), Ember.gold])
            let pitch = size.width / 52
            for i in 0...50 {
                let t = Double(i) / 50
                func peak(_ c: Double, _ width: Double) -> Double { exp(-pow((t - c) / width, 2)) }
                let energy = 0.035 + 0.16 * peak(0.21, 0.07) + 0.36 * peak(0.365, 0.042)
                    + 0.96 * peak(0.53, 0.085) + 0.54 * peak(0.679, 0.041)
                    + 0.25 * peak(0.78, 0.046) + 0.08 * peak(0.9, 0.04)
                let jitter = abs((sin(Double(i) * 17.17 + 37) * 731.05).truncatingRemainder(dividingBy: 1))
                let amplitude = energy * (0.52 + 0.47 * jitter) * (0.72 + 0.28 * abs(cos(Double(i) * 5)))
                let height = max(4, size.height * amplitude * 0.83)
                let rect = CGRect(x: pitch * CGFloat(i + 1), y: (size.height - height) / 2, width: max(2.5, pitch * 0.49), height: height)
                var bar = context
                bar.opacity = min(1, 0.49 + 0.6 * energy)
                bar.fill(Path(roundedRect: rect, cornerRadius: 2), with: .linearGradient(tint,
                         startPoint: .init(x: 0, y: rect.minY), endPoint: .init(x: 0, y: rect.maxY)))
            }
        }
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.21),
                                     .init(color: .black, location: 0.86), .init(color: .clear, location: 1)],
                             startPoint: .leading, endPoint: .trailing))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct CopyTranscriptButton: View {
    let text: String
    var iconOnly = false
    @State private var feedback: String?
    @State private var reset: Task<Void, Never>?

    var body: some View {
        Button {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            feedback = pasteboard.setString(text, forType: .string) ? "Copied" : "Try again"
            reset?.cancel()
            reset = Task { @MainActor in
                do { try await Task.sleep(for: .seconds(1.6)) } catch { return }
                feedback = nil
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: feedback == "Copied" ? "checkmark" : "doc.on.doc")
                if !iconOnly { Text(feedback ?? "Copy") }
            }
        }
        .buttonStyle(EmberButtonStyle(kind: iconOnly ? .quiet : .primary))
        .disabled(text.isEmpty)
        .accessibilityLabel(feedback ?? "Copy transcript")
        .help(feedback ?? "Copy transcript")
        .onDisappear { reset?.cancel(); feedback = nil }
    }
}

extension Transcription {
    var readableText: String {
        if let enhancedText, enhancedText.contains(where: { !$0.isWhitespace }), !enhancedText.hasPrefix("Enhancement failed:") { return enhancedText }
        return text
    }

    var isReadable: Bool {
        transcriptionStatus != TranscriptionStatus.failed.rawValue && readableText.contains { !$0.isWhitespace }
    }

    // A saved pending flag can survive a crash. Only the current process
    // knows which microphone jobs are still working on a recording.
    @MainActor var emptyResultTitle: String {
        if transcriptionStatus == TranscriptionStatus.failed.rawValue { return "Transcription failed" }
        if TranscriptionDelivery.inProgress.contains(id) { return "Transcribing…" }
        if transcriptionStatus == TranscriptionStatus.pending.rawValue { return "Transcription interrupted" }
        return "No transcript available"
    }

    var recordingSymbol: String {
        if audioFileURL?.contains("transcribed_") == true { return "doc.waveform" }
        if audioFileURL?.contains("processed_") == true { return "speaker.wave.2" }
        return "mic"
    }

    var shortDuration: String {
        let seconds = duration.isFinite ? Int(max(0, min(duration, 1e9))) : 0
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
