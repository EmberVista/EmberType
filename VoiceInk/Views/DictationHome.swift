import SwiftUI
import SwiftData
import AVFoundation
import KeyboardShortcuts

extension ModelProvider {
    var onDevice: Bool {
        switch self {
        case .local, .parakeet, .cohere, .nativeApple: true
        default: false
        }
    }
}

extension HotkeyManager {
    var dictationKey: String? {
        func label(_ key: HotkeyOption, _ name: KeyboardShortcuts.Name) -> String? {
            switch key {
            case .rightOption: "Right ⌥"
            case .leftOption: "Left ⌥"
            case .leftControl: "Left ⌃"
            case .rightControl: "Right ⌃"
            case .rightCommand: "Right ⌘"
            case .rightShift: "Right ⇧"
            case .fn: "Fn"
            case .none: nil
            case .custom: KeyboardShortcuts.getShortcut(for: name)?.description
            }
        }
        return label(selectedHotkey1, .toggleMiniRecorder) ?? label(selectedHotkey2, .toggleMiniRecorder2)
    }
}

struct DictationHome: View {
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var whisper: WhisperState
    @EnvironmentObject private var license: LicenseViewModel
    @EnvironmentObject private var hotkeys: HotkeyManager
    @EnvironmentObject private var enhancement: AIEnhancementService
    @ObservedObject private var devices = AudioDeviceManager.shared
    @AppStorage("EmberShowPreviews") private var previews = false
    @AppStorage("EmberShowUsage") private var showUsage = true
    @AppStorage("IsTranscriptionCleanupEnabled") private var cleanup = false
    @AppStorage("TranscriptionRetentionMinutes") private var minutes = 1440
    @AppStorage("SelectedLanguage") private var language = "en"
    @State private var microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    @State private var accessibility = AXIsProcessTrusted()
    @State private var privacy = false
    @State private var practice = false
    @State private var usage = Usage()
    @State private var usageRevision = 0
    @AppStorage("EmberTypingSpeed") private var typingSpeed = 35
    @Query(Self.latest) private var recent: [Transcription]
    let navigate: (ViewType) -> Void
    let openHistory: (UUID?) -> Void

    private static var latest: FetchDescriptor<Transcription> {
        var query = FetchDescriptor<Transcription>(sortBy: [SortDescriptor(\.timestamp, order: .reverse)])
        query.fetchLimit = 3
        return query
    }

    private var retentionOff: Bool { cleanup && minutes <= 0 }
    private var model: (any TranscriptionModel)? { whisper.currentTranscriptionModel }
    private var isLocal: Bool { model?.provider.onDevice == true }
    private var readyModel: Bool {
        guard let model else { return false }
        return whisper.usableModels.contains { $0.name == model.name }
    }
    private var micName: String? { devices.getDeviceName(deviceID: devices.getCurrentDevice()) }

    private struct Step {
        let title, message, action, icon: String
        let destination: ViewType?
        init(_ title: String, _ message: String, _ action: String, _ icon: String, _ destination: ViewType? = nil) {
            self.title = title
            self.message = message
            self.action = action
            self.icon = icon
            self.destination = destination
        }
    }

    private var step: Step {
        if !license.canUseApp {
            switch license.licenseState {
            case .notStarted:
                return Step("Start your free trial", "Connect once to start seven days of offline dictation with a local model.", "Trial or activation", "key", .license)
            case .verifyTrial:
                return Step("Check your trial", "Connect to recover the time left on this Mac. Your history is still here.", "Check access", "clock", .license)
            case .trialExpired:
                return Step("Your trial has ended", "Your transcripts are still available. Unlock Pro to keep dictating.", "Upgrade or activate", "key", .license)
            default:
                return Step("Check your license", "Verify your purchase to resume dictation. Your history is still here.", "Check access", "key", .license)
            }
        }
        if !readyModel {
            return Step("Choose a speech model", "Download a model once to turn speech into text on this Mac.", "Choose model", "waveform", .models)
        }
        if !microphone {
            return Step("Allow microphone access", "EmberType needs to hear your voice when you start a recording.", "Set up microphone", "mic", .permissions)
        }
        if micName == nil {
            return Step("Connect a microphone", "Choose an available audio input for dictation.", "Choose microphone", "mic", .audioInput)
        }
        if !accessibility {
            return Step("Enable typing in apps", "Allow Accessibility access so EmberType can type at your cursor.", "Open permissions", "lock", .permissions)
        }
        if hotkeys.dictationKey == nil {
            return Step("Set a dictation shortcut", "Choose the key you’ll hold to dictate in any app.", "Choose shortcut", "keyboard", .shortcuts)
        }
        if !isLocal {
            return Step("Ready to dictate", "", "Switch to local", "desktopcomputer", .models)
        }
        return Step("Ready to dictate", "", "Try dictation", "mic")
    }

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    EmberHeading("Home") { privacyButton }
                    setup
                    recentSection.padding(.top, 22)
                    Spacer(minLength: 16)
                    if showUsage { usageBar }
                }
                .frame(maxWidth: 960, minHeight: max(0, geo.size.height - 20), alignment: .top)
                .padding(.horizontal, 30).padding(.bottom, 20)
                .frame(maxWidth: .infinity)
            }
        }
        .sheet(isPresented: $practice) {
            OnboardingTutorialView()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
            accessibility = AXIsProcessTrusted()
        }
        .onChange(of: license.licenseState) { _, _ in if !license.canUseApp { practice = false } }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in usageRevision += 1 }
        .task(id: [usageRevision, showUsage ? 1 : 0, retentionOff ? 1 : 0]) {
            guard showUsage, !retentionOff else { usage = Usage(); return }
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            let store = context.container
            let reader = Task.detached(priority: .utility) {
                await UsageReader(modelContainer: store).read()
            }
            let summary = await withTaskCancellationHandler(operation: { await reader.value },
                                                            onCancel: { reader.cancel() })
            if !Task.isCancelled { usage = summary }
        }
    }

    private var retentionLabel: String {
        if minutes == 60 { return "an hour" }
        if minutes == 1440 { return "one day" }
        if minutes.isMultiple(of: 1440) { return "\(minutes / 1440) days" }
        return "\(minutes) minutes"
    }

    private var privacyButton: some View {
        let status = model == nil ? "Privacy" : !isLocal ? "Cloud speech" :
            enhancement.isEnhancementEnabled ? "Enhancement on" : "On this Mac"
        return Button { privacy.toggle() } label: {
            HStack(spacing: 6) {
                Image(systemName: isLocal && !enhancement.isEnhancementEnabled ? "lock" : "info.circle")
                Text(status)
            }.foregroundStyle(Ember.secondary)
        }
        .buttonStyle(EmberButtonStyle(kind: .quiet))
        .help("Where your audio and text are processed")
        .popover(isPresented: $privacy) {
            VStack(alignment: .leading, spacing: 11) {
                Text("Dictation privacy").font(.headline)
                if let model {
                    Text(isLocal ? "\(model.displayName) transcribes on this Mac." :
                            "\(model.displayName) sends your recording to the selected transcription provider.")
                } else { Text("Choose a local model to transcribe on this Mac.") }
                Text(enhancement.isEnhancementEnabled
                     ? "Text enhancement is on. Your configured provider can receive your text and any enabled context."
                     : "Text enhancement is off. App-specific modes can change this setting.")
                Text(retentionOff ? "History is set to clear immediately." :
                     cleanup ? "History is set to clear after \(retentionLabel)." : "History is saved on this Mac.")
                Button("Review settings") { privacy = false; navigate(.settings) }.buttonStyle(EmberButtonStyle())
            }
            .fixedSize(horizontal: false, vertical: true).frame(width: 304, alignment: .leading).padding(20)
        }
    }

    private var setup: some View {
        let next = step
        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text(next.title).font(.system(size: 27, weight: .bold)).tracking(-0.6)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 10)
                if next.message.isEmpty, let key = hotkeys.dictationKey {
                    HStack(spacing: 5) {
                        Text("Hold")
                        Button { navigate(.shortcuts) } label: {
                            Text(key).font(.system(size: 13, weight: .medium)).foregroundStyle(.primary)
                                .padding(.horizontal, 8).frame(height: 24)
                                .background(Ember.raised, in: RoundedRectangle(cornerRadius: 5))
                                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Ember.line))
                        }.buttonStyle(.plain).help("Change shortcut")
                        Text("to talk. Release to type.")
                    }.font(.system(size: 14))
                    Text("Tap for hands-free. Tap again to stop.")
                        .font(.system(size: 14)).padding(.top, 4)
                } else {
                    Text(next.message).font(.system(size: 14)).lineSpacing(4)
                        .frame(maxWidth: 345, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                }
                Button {
                    if let route = next.destination { navigate(route) }
                    else { practice = true }
                } label: {
                    HStack(spacing: 7) { Image(systemName: next.icon); Text(next.action) }
                }
                .buttonStyle(EmberButtonStyle(kind: .primary))
                .disabled(whisper.recordingState != .idle)
                .padding(.top, 19)
            }
            .frame(maxWidth: .infinity, minHeight: 145, alignment: .leading)
            .padding(.horizontal, 26).padding(.vertical, 23)
            .background {
                GeometryReader { geo in
                    EmberWave().frame(width: min(geo.size.width * 0.46, max(0, geo.size.width - 375)))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            Rectangle().fill(Ember.line).frame(height: 1)
            deviceStrip
        }.emberPanel()
    }

    private var deviceStrip: some View {
        HStack(spacing: 0) {
            EmberChooser("Microphone", icon: "mic", value: micName ?? "Choose input") { close in
                chooserRow("Follow system default", selected: devices.inputMode == .systemDefault) {
                    devices.selectInputMode(.systemDefault)
                    close()
                }
                Divider()
                ForEach(devices.availableDevices, id: \.uid) { device in
                    chooserRow(device.name, selected: devices.inputMode == .custom && device.id == devices.getCurrentDevice()) {
                        devices.selectDeviceAndSwitchToCustomMode(id: device.id)
                        close()
                    }
                }
                Divider()
                Button("Audio input settings…") { close(); navigate(.audioInput) }
                    .buttonStyle(EmberButtonStyle(kind: .link))
            }
            Divider().frame(height: 37)
            EmberChooser("Speech model", icon: "waveform", value: readyModel ? model?.displayName ?? "Choose model" : "Choose model") { close in
                ForEach(whisper.usableModels, id: \.name) { option in
                    chooserRow(option.displayName, selected: option.name == model?.name) {
                        whisper.setDefaultTranscriptionModel(option)
                        close()
                    }
                }
                Divider()
                Button("Manage speech models…") { close(); navigate(.models) }
                    .buttonStyle(EmberButtonStyle(kind: .link))
            }
            Divider().frame(height: 37)
            languageMenu
        }
        .disabled(whisper.recordingState != .idle)
        .padding(.vertical, 12).padding(.horizontal, 8)
        .frame(maxWidth: .infinity).background(Ember.inset)
    }

    private func chooserRow(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).multilineTextAlignment(.leading)
                Spacer()
                if selected { Image(systemName: "checkmark").foregroundStyle(Ember.ink) }
            }.contentShape(Rectangle())
        }.buttonStyle(EmberButtonStyle(kind: .quiet)).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var languageMenu: some View {
        let langs = model?.supportedLanguages ?? [:]
        let fixed = model?.isMultilingualModel == false
        let automatic = model?.provider == .parakeet || model?.provider == .gemini
        let code = fixed ? "en" : automatic || langs[language] == nil ? "auto" : language
        let current = model == nil ? "Choose model" : code == "auto" ? "Auto-detect" : langs[code] ?? "English"
        return EmberChooser("Language", icon: "globe", value: current) { close in
            if !fixed && !automatic && !langs.isEmpty {
                LanguageChoices(options: langs, code: code) { id in
                    language = id
                    whisper.whisperPrompt.updateTranscriptionPrompt()
                    NotificationCenter.default.post(name: .languageDidChange, object: nil)
                    NotificationCenter.default.post(name: .AppSettingsDidChange, object: nil)
                    close()
                }
            } else {
                Text(model == nil ? "Select a speech model first." :
                     fixed ? "This model supports English only." : "This model detects the language automatically.")
                    .foregroundStyle(Ember.secondary).padding(.horizontal, 6)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            Button("Choose a different model…") { close(); navigate(.models) }
                .buttonStyle(EmberButtonStyle(kind: .link))
        }
    }

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 7) {
                Text("Recent transcripts").font(.system(size: 17, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if !recent.isEmpty && !retentionOff {
                    Button { previews.toggle() } label: {
                        Image(systemName: previews ? "eye" : "eye.slash").foregroundStyle(Ember.secondary)
                    }
                    .buttonStyle(EmberButtonStyle(kind: .quiet))
                    .help(previews ? "Hide transcript previews" : "Show transcript previews")
                    .accessibilityLabel(previews ? "Hide transcript previews" : "Show transcript previews")
                }
                Button { openHistory(nil) } label: {
                    HStack(spacing: 5) { Text("View history"); Image(systemName: "chevron.right").font(.caption2) }
                }.buttonStyle(EmberButtonStyle(kind: .link))
            }
            if recent.isEmpty || retentionOff {
                VStack(spacing: 10) {
                    Image(systemName: retentionOff ? "eye.slash" : "text.alignleft").font(.system(size: 23))
                    Text(retentionOff ? "History clears after each dictation." : "Your first transcript will appear here.")
                    Text(retentionOff ? "You can change this in Settings." : "Copy recent text or find a recording in History.")
                        .font(.callout)
                }
                .foregroundStyle(Ember.secondary).frame(maxWidth: .infinity, minHeight: 146)
            } else {
                ForEach(recent) { item in
                    HStack(spacing: 10) {
                        Button { openHistory(item.id) } label: {
                            HStack(spacing: 13) {
                                Image(systemName: item.recordingSymbol).font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(Ember.ink).frame(width: 34, height: 34)
                                    .background(Ember.inset, in: RoundedRectangle(cornerRadius: 9))
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.isReadable ? previews ? String(item.readableText.prefix(175)) : "Recording · \(item.timestamp.formatted(date: .omitted, time: .shortened))" :
                                            item.emptyResultTitle)
                                        .font(.system(size: 14, weight: .medium)).lineLimit(1)
                                    Text("\(item.timestamp.formatted(date: .abbreviated, time: previews ? .shortened : .omitted))  ·  \(item.shortDuration)")
                                        .font(.system(size: 12)).foregroundStyle(Ember.secondary).monospacedDigit()
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        if item.isReadable { CopyTranscriptButton(text: item.readableText, iconOnly: true) }
                    }.padding(.vertical, 8)
                    if item.id != recent.last?.id { Rectangle().fill(Ember.line).frame(height: 1) }
                }
            }
        }
    }

    private var usageBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "chart.bar").foregroundStyle(Ember.ink)
            if usage.count > 0 && !retentionOff {
                Text(usage.time(at: typingSpeed)).fontWeight(.semibold) + Text(" saved")
                Text("·")
                Text(usage.words.formatted()).fontWeight(.semibold) + Text(" words")
                Text("·")
                Text(usage.count.formatted()).fontWeight(.semibold) + Text(usage.count == 1 ? " session" : " sessions")
            } else {
                Text(usage.failed ? "Usage couldn’t load. Open Usage to retry." : "Usage is based on saved transcripts.")
            }
            Spacer()
            Button { navigate(.usage) } label: {
                HStack(spacing: 4) { Text("Usage"); Image(systemName: "chevron.right").font(.caption2) }
            }.buttonStyle(EmberButtonStyle(kind: .link))
        }
        .font(.system(size: 13)).foregroundStyle(Ember.secondary).monospacedDigit()
        .help("Estimated time saved compared with typing \(typingSpeed) words per minute")
        .padding(.top, 12).overlay(alignment: .top) { Rectangle().fill(Ember.line).frame(height: 1) }
    }
}

struct EmberChooser<Content: View>: View {
    let title: String, icon: String, value: String
    let options: (@escaping () -> Void) -> Content
    @State private var opened = false
    @State private var hover = false

    init(_ title: String, icon: String, value: String, @ViewBuilder options: @escaping (@escaping () -> Void) -> Content) {
        self.title = title
        self.icon = icon
        self.value = value
        self.options = options
    }

    var body: some View {
        Button { opened = true } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) { Image(systemName: icon); Text(title) }
                    .font(.system(size: 12)).foregroundStyle(Ember.secondary)
                HStack(spacing: 7) {
                    Text(value).font(.system(size: 13.5, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .medium)).foregroundStyle(Ember.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 6).padding(.horizontal, 15)
            .background((hover || opened) ? Ember.raised : Color.clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .frame(maxWidth: .infinity)
        .buttonStyle(.plain).onHover { hover = $0 }
        .help(value).accessibilityLabel(title).accessibilityValue(value)
        .popover(isPresented: $opened, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline).padding(.horizontal, 6)
                options { opened = false }
            }.frame(width: 248, alignment: .leading).padding(13)
        }
    }
}

struct LanguageChoices: View {
    let options: [String: String]
    let code: String
    let select: (String) -> Void
    @State private var search = ""

    private var filtered: [String] {
        options.keys.filter { id in
            search.isEmpty || (options[id] ?? id).localizedCaseInsensitiveContains(search) || id.lowercased() == search.lowercased()
        }.sorted { a, b in
            if a == "auto" || b == "auto" { return a == "auto" && b != "auto" }
            return (options[a] ?? a) < (options[b] ?? b)
        }
    }
    var body: some View {
        TextField("Find language", text: $search).textFieldStyle(.roundedBorder)
        ScrollView {
            LazyVStack(spacing: 0) {
                if filtered.isEmpty { Text("No matching language").foregroundStyle(Ember.secondary).padding() }
                ForEach(filtered, id: \.self) { id in
                    Button { select(id) } label: {
                        HStack {
                            Text(options[id] ?? id)
                            Spacer()
                            if code == id { Image(systemName: "checkmark").foregroundStyle(Ember.ink) }
                        }
                    }.buttonStyle(EmberButtonStyle(kind: .quiet))
                }
            }
        }.frame(height: 208)
    }
}
