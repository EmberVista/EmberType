import SwiftUI

/// Shared by setup and the main window. Clipboard access is user-initiated,
/// and a separate confirmation is required before sending the key to Polar.
struct LicenseView: View {
    @EnvironmentObject private var license: LicenseViewModel
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 9) {
                Image(systemName: "key.horizontal").foregroundStyle(Ember.ink)
                Text(license.returningFromCheckout ? "Activate your purchase" : "Already paid?")
                    .font(.system(size: 17, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                if license.returningFromCheckout {
                    Button("Back") { license.returningFromCheckout = false; license.prepareForKey() }
                        .buttonStyle(EmberButtonStyle(kind: .quiet))
                }
            }
            Text(license.returningFromCheckout
                 ? "Copy your key from Polar’s confirmation page. Choose Paste key here, then Activate Mac."
                 : "Copy your key from Polar’s confirmation page or sign in to Polar with your checkout email.")
                .foregroundStyle(Ember.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    SecureField("License key", text: $license.licenseKey)
                        .textFieldStyle(.plain).focused($focused)
                        .onSubmit(activate)
                        .accessibilityLabel("EmberType license key")
                    Button("Paste key") {
                        license.pastePurchaseKey(NSPasteboard.general.string(forType: .string))
                        focused = true
                    }.buttonStyle(EmberButtonStyle(kind: .link))
                }
                .padding(.leading, 11).padding(.trailing, 4).frame(height: 36)
                .background(Ember.inset, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(focused ? Ember.ink : Ember.line))
                .disabled(license.isValidating || license.licenseState == .unavailable)
                Button(action: activate) {
                    Text(license.isValidating && !license.verifyingTrial ? "Checking…" : "Activate Mac")
                }
                .buttonStyle(EmberButtonStyle(kind: .primary))
                .disabled(license.licenseState == .unavailable || license.isValidating || LicenseRules.cleaned(license.licenseKey).isEmpty)
            }
            if !license.trialFeedback { LicenseFeedback() }
            Link(destination: PurchaseLink.portal) {
                HStack(spacing: 5) {
                    Text("Find my key or manage devices")
                    Image(systemName: "arrow.up.right").font(.caption)
                }
            }.foregroundStyle(Ember.ink)
        }
        .padding(22).emberPanel(Ember.page)
        .onChange(of: license.returningFromCheckout, initial: true) { _, entering in
            if entering { focused = true }
        }
    }

    private func activate() {
        guard !license.isValidating else { return }
        Task { await license.validateLicense() }
    }
}

struct LicenseFeedback: View {
    @EnvironmentObject private var license: LicenseViewModel
    var body: some View {
        if let message = license.validationMessage {
            Label(message, systemImage: "exclamationmark.circle")
                .font(.callout).foregroundStyle(Ember.ink).fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
        }
    }
}
