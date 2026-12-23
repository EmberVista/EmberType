import SwiftUI
import AVFoundation

struct OnboardingPermissionsView: View {
    @Binding var microphone: AVAuthorizationStatus
    @Binding var accessibility: Bool

    var body: some View {
        SetupRow(symbol: "mic", title: "Microphone", description: "Listen while you dictate. Change the input anytime on Home.",
                 complete: microphone == .authorized) {
            Button(microphone == .notDetermined ? "Allow" : "Open Settings") {
                if microphone == .notDetermined {
                    Task {
                        _ = await AVCaptureDevice.requestAccess(for: .audio)
                        microphone = AVCaptureDevice.authorizationStatus(for: .audio)
                    }
                } else { open("Microphone") }
            }
            .buttonStyle(EmberButtonStyle())
        }
        Divider()
        SetupRow(symbol: "accessibility", title: "Accessibility",
                 description: "Let EmberType type at your cursor. Turn it on in System Settings, then return here.",
                 complete: accessibility) {
            Button("Open Settings") {
                let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
                accessibility = AXIsProcessTrustedWithOptions(options)
                if !accessibility { open("Accessibility") }
            }.buttonStyle(EmberButtonStyle())
        }
    }

    private func open(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
}
