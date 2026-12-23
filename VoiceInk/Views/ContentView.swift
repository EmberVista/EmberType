import SwiftUI
import SwiftData
import KeyboardShortcuts

// Stable route names are also used by the menu bar and file open notifications.
enum ViewType: String, CaseIterable, Identifiable {
    case metrics = "Dashboard"
    case transcribeAudio = "Transcribe Audio"
    case systemAudio = "System Audio"
    case history = "History"
    case models = "AI Models"
    case enhancement = "Enhancement"
    case powerMode = "Power Mode"
    case permissions = "Permissions"
    case audioInput = "Audio Input"
    case dictionary = "Dictionary"
    case shortcuts = "Shortcuts"
    case settings = "Settings"
    case usage = "Usage"
    case license = "EmberType Pro"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .metrics: "Home"
        case .transcribeAudio: "Transcribe file"
        case .systemAudio: "System audio"
        case .models: "Speech models"
        case .enhancement: "Text enhancement"
        case .audioInput: "Audio input"
        default: rawValue
        }
    }
    var icon: String {
        switch self {
        case .metrics: "house"
        case .transcribeAudio: "doc.badge.plus"
        case .systemAudio: "speaker.wave.2"
        case .history: "clock.arrow.circlepath"
        case .models: "waveform"
        case .enhancement: "wand.and.stars"
        case .powerMode: "sparkles.square.fill.on.square"
        case .permissions: "shield"
        case .audioInput: "mic"
        case .dictionary: "book"
        case .shortcuts: "keyboard"
        case .settings: "gearshape"
        case .license: "checkmark.seal"
        case .usage: "chart.bar"
        }
    }
}

struct VisualEffectView: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode
    func makeNSView(context: Context) -> NSVisualEffectView {
        let visualEffectView = NSVisualEffectView()
        visualEffectView.material = material
        visualEffectView.blendingMode = blendingMode
        visualEffectView.state = .active
        return visualEffectView
    }
    func updateNSView(_ visualEffectView: NSVisualEffectView, context: Context) {
        visualEffectView.material = material
        visualEffectView.blendingMode = blendingMode
    }
}

struct ContentView: View {
    @EnvironmentObject private var whisperState: WhisperState
    @EnvironmentObject private var license: LicenseViewModel
    @AppStorage("EmberCompactSidebar") private var compact = false
    @State private var selectedView: ViewType
    @State private var historyID: UUID?
    @State private var trialReminderDays: Int?
    @State private var hovered: ViewType?

    init(initialView: ViewType = .metrics) {
        _selectedView = State(initialValue: initialView)
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: compact ? 74 : 204)
                .background(Ember.sidebar.ignoresSafeArea())
            Rectangle().fill(Ember.line).frame(width: 1).ignoresSafeArea()
            VStack(spacing: 0) {
                if let days = trialReminderDays, selectedView == .metrics, license.trialDaysRemaining != nil {
                    TrialReminderView(daysRemaining: days, onBuy: {
                        trialReminderDays = nil
                        go(.license)
                    }, onLater: { trialReminderDays = nil })
                }
                detail
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Ember.page.ignoresSafeArea())
        }
        .tint(Ember.ink)
        .frame(minWidth: 900, idealWidth: 982, maxWidth: .infinity, minHeight: 618, idealHeight: 738, maxHeight: .infinity)
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
        .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) { _ in
            if license.trialDaysRemaining != nil { license.refreshLicenseState() }
        }
        .onChange(of: license.showActivation, initial: true) { _, requested in
            if requested { go(.license); license.showActivation = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: .navigateToDestination)) { notification in
            if let name = notification.userInfo?["destination"] as? String, let route = ViewType(rawValue: name) {
                go(route)
            }
        }
    }

    private func go(_ route: ViewType) {
        if route != .history { historyID = nil }
        selectedView = route
    }

    private func refresh() {
        license.refreshLicenseState()
        if license.consumeCheckoutReturn() || license.showActivation { go(.license) }
        guard selectedView == .metrics, trialReminderDays == nil, whisperState.recordingState == .idle,
              license.trialDaysRemaining != nil, license.takeTrialReminderIfDue() else { return }
        trialReminderDays = license.trialDaysRemaining
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                if !compact {
                    Button { go(.metrics) } label: {
                        EmberWordmark(width: license.licenseState == .licensed ? 100 : 116)
                    }
                    .buttonStyle(.plain).accessibilityLabel("EmberType Home")
                    if license.licenseState == .licensed { ProBadge() }
                }
                Spacer(minLength: 0)
                Button { compact.toggle() } label: {
                    Image(systemName: "sidebar.left").foregroundStyle(Ember.secondary).font(.system(size: 14))
                }
                .buttonStyle(EmberButtonStyle(kind: .quiet))
                .help(compact ? "Expand sidebar" : "Collapse sidebar")
                .accessibilityLabel(compact ? "Expand sidebar" : "Collapse sidebar")
                .keyboardShortcut("s", modifiers: [.command, .control])
                if compact { Spacer(minLength: 0) }
            }
            .padding(.leading, compact ? 0 : 5)
            .frame(height: 58)
            VStack(spacing: 3) {
                item(.metrics).keyboardShortcut("1")
                item(.history).keyboardShortcut("2")
                item(.transcribeAudio).keyboardShortcut("3")
                item(.systemAudio).keyboardShortcut("4")
            }
            Group {
                if compact { Divider().padding(.horizontal, 10) }
                else {
                    Text("Customize").font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Ember.secondary).padding(.leading, 10)
                }
            }
            .padding(.top, 23).padding(.bottom, 8)
            VStack(spacing: 3) {
                item(.models).keyboardShortcut("5")
                item(.dictionary)
                item(.enhancement)
            }
            Spacer(minLength: 12)
            VStack(spacing: 3) {
                item(.shortcuts)
                item(.settings)
                Divider().padding(.vertical, 6).padding(.horizontal, 4)
                item(.license)
            }
            .padding(.bottom, 13)
        }
        .padding(.horizontal, 10)
    }

    private var licenseTitle: String {
        switch license.licenseState {
        case .licensed: "License"
        case .trial: "Upgrade"
        case .trialExpired: "Unlock Pro"
        case .notStarted: "Trial & license"
        default: "Activate"
        }
    }

    private func item(_ route: ViewType) -> some View {
        let title = route == .license ? licenseTitle : route.title
        let selected = selectedView == route || (route == .settings && [.audioInput, .permissions, .powerMode].contains(selectedView))
        let accent = selected || (route == .license && license.licenseState != .licensed)
        return Button {
            go(route)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: selected && route == .metrics ? "house.fill" : route.icon)
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 20)
                    .foregroundStyle(accent ? Ember.ink : Ember.secondary)
                if !compact {
                    Text(title).lineLimit(1).font(.system(size: 13.5, weight: selected ? .semibold : .regular))
                    Spacer(minLength: 0)
                    if route == .license, let days = license.trialDaysRemaining {
                        Text(days == 1 ? "< 1 day" : "\(days)d left")
                            .font(.system(size: 11, weight: .medium)).foregroundStyle(Ember.secondary)
                    }
                }
            }
            .foregroundStyle(accent ? Ember.ink : .primary)
            .padding(.horizontal, compact ? 0 : 10)
            .frame(maxWidth: .infinity, minHeight: 37)
            .background(selected ? Ember.selection : hovered == route ? Color.primary.opacity(0.055) : .clear,
                        in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { over in
            if over { hovered = route } else if hovered == route { hovered = nil }
        }
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private var detail: some View {
        switch selectedView {
        case .metrics:
            DictationHome(navigate: go) { id in
                historyID = id
                go(.history)
            }
        case .models: ModelManagementView(whisperState: whisperState)
        case .enhancement: EnhancementSettingsView()
        case .transcribeAudio: AudioTranscribeView()
        case .systemAudio: SystemAudioCaptureView()
        case .history: TranscriptionHistoryView(initialID: historyID, embedded: true)
        case .audioInput: AudioInputSettingsView()
        case .dictionary: DictionarySettingsView(whisperPrompt: whisperState.whisperPrompt)
        case .powerMode: PowerModeView()
        case .settings: SettingsView()
        case .shortcuts: SettingsView(shortcutsOnly: true)
        case .license: LicenseManagementView { go(.metrics) }
        case .permissions: PermissionsView()
        case .usage: MetricsView()
        }
    }
}
