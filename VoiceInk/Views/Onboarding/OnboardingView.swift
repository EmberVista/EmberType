import SwiftUI
import AVFoundation

struct OnboardingView: View {
    @Binding var hasCompletedOnboarding: Bool
    @EnvironmentObject private var license: LicenseViewModel
    @EnvironmentObject private var whisper: WhisperState
    @EnvironmentObject private var hotkeys: HotkeyManager
    @State private var activation = false
    @State private var microphone = AVCaptureDevice.authorizationStatus(for: .audio)
    @State private var accessibility = AXIsProcessTrusted()

    private var ready: Bool {
        microphone == .authorized && accessibility && selected != nil && hotkeys.dictationKey != nil
    }
    private var selected: (any TranscriptionModel)? {
        guard let model = whisper.currentTranscriptionModel,
              whisper.usableModels.contains(where: { $0.name == model.name }) else { return nil }
        return model
    }

    var body: some View {
        Group {
            if activation || (!license.canUseApp && license.licenseState != .notStarted) {
                VStack(spacing: 0) {
                    LicenseManagementView(finishTitle: "Continue setup") {
                        if license.canUseApp { activation = false }
                    }
                    HStack {
                        if license.licenseState == .notStarted {
                            Button("Back to setup") { activation = false }.buttonStyle(EmberButtonStyle())
                        }
                        Spacer()
                        Button("Open app") { finish() }.buttonStyle(EmberButtonStyle(kind: .link))
                    }.padding(20)
                }
            } else {
                GeometryReader { g in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            HStack {
                                EmberWordmark(width: 148)
                                Spacer()
                                if license.licenseState == .licensed { ProBadge() }
                                else if let days = license.trialDaysRemaining {
                                    Text(days == 1 ? "Last day of trial" : "\(days) days left in trial").foregroundStyle(Ember.secondary)
                                }
                            }
                            if license.canUseApp { checklist } else { welcome }
                            HStack {
                                if !license.canUseApp {
                                    Button("Already paid? Activate this Mac") {
                                        license.prepareForKey()
                                        license.returningFromCheckout = true
                                        activation = true
                                    }
                                        .buttonStyle(EmberButtonStyle(kind: .link))
                                } else {
                                    Button(ready ? "Go to Home" : "Finish setup later") { finish() }
                                        .buttonStyle(EmberButtonStyle(kind: ready ? .primary : .secondary))
                                }
                                Spacer()
                                if !license.canUseApp {
                                    Button("Explore the app first") { finish() }
                                        .buttonStyle(EmberButtonStyle(kind: .quiet))
                                } else if !ready {
                                    Text("Change models and shortcuts anytime in Home.")
                                        .font(.callout).foregroundStyle(Ember.secondary)
                                }
                            }
                            .disabled(license.isValidating)
                        }
                        .frame(maxWidth: 700).padding(.vertical, 28)
                        .frame(maxWidth: .infinity, minHeight: g.size.height)
                    }
                }
            }
        }
        .background(Ember.page.ignoresSafeArea())
        .onChange(of: license.showActivation, initial: true) { _, show in
            if show {
                activation = true
                license.showActivation = false
                NSApplication.shared.windows.first { $0.identifier?.rawValue == "com.embervista.embertype.onboardingWindow" }?.makeKeyAndOrderFront(nil)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            microphone = AVCaptureDevice.authorizationStatus(for: .audio)
            accessibility = AXIsProcessTrusted()
            license.refreshLicenseState()
        }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Dictate on your Mac").font(.system(size: 31, weight: .bold)).tracking(-0.8)
            Text("Speak in any app and see your words appear at the cursor. Download a local model during setup, then dictate offline.")
                .font(.system(size: 15)).lineSpacing(4).frame(maxWidth: 350, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            Divider().frame(width: 345)
            Text("Free for 7 days. No email or card required.").font(.headline)
            TrialStartControl {}
            Text("A \(TrialReminderRules.price) lifetime license covers up to three Macs.")
                .font(.callout).foregroundStyle(Ember.secondary)
        }
        .padding(30).frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .trailing) { EmberWave().frame(width: 282, height: 272) }
        .emberPanel()
    }

    private var checklist: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(ready ? "Ready to dictate" : "Set up dictation").font(.system(size: 27, weight: .bold))
            Text(ready ? "Try your shortcut on Home or start in any app." : "Set up a model and two permissions. You can finish these steps in any order.")
                .foregroundStyle(Ember.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) {
                OnboardingModelDownloadView(selected: selected)
                Divider()
                OnboardingPermissionsView(microphone: $microphone, accessibility: $accessibility)
            }
            .padding(.horizontal, 21).emberPanel()
            if let key = hotkeys.dictationKey {
                HStack(spacing: 8) {
                    Image(systemName: "keyboard").foregroundStyle(Ember.ink)
                    Text("Hold \(key) to talk. Release to type. Change it in Shortcuts.")
                }.font(.callout).foregroundStyle(Ember.secondary)
            }
        }
    }

    private func finish() {
        hasCompletedOnboarding = true
    }
}

struct SetupRow<Accessory: View>: View {
    let symbol: String
    let title: String
    let description: String
    let complete: Bool
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        HStack(spacing: 15) {
            Image(systemName: complete ? "checkmark.circle.fill" : symbol)
                .font(.system(size: 20, weight: .medium)).frame(width: 27)
                .foregroundStyle(Ember.ink).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 15, weight: .semibold))
                Text(description).foregroundStyle(Ember.secondary)
                    .font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            if complete { Text("Ready").foregroundStyle(Ember.ink).fontWeight(.medium) }
            else { accessory() }
        }.padding(.vertical, 20)
    }
}
