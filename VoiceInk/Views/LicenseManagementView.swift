import SwiftUI

struct LicenseManagementView: View {
    @EnvironmentObject private var license: LicenseViewModel
    @State private var confirmDeactivation = false
    var finishTitle = "Back to Home"
    var onFinish: () -> Void = {}

    private var title: String {
        switch license.licenseState {
        case .notStarted: "Try EmberType free"
        case .verifyTrial: "Check your trial"
        case .trialExpired: "Keep dictating with Pro"
        case .restorePurchase: "Verify your purchase"
        case .unavailable: "Check access on this Mac"
        case .trial: "Make EmberType yours"
        case .licensed: license.activationSucceeded ? "You’re all set" : "EmberType Pro is active"
        }
    }

    private var explanation: String {
        switch license.licenseState {
        case .notStarted:
            "Get seven days of dictation. No email, card or subscription."
        case .verifyTrial:
            "Connect to confirm the time left on this Mac. A reinstall or clock change can require this check."
        case .restorePurchase:
            "This update needs to verify the saved license once. Connect to the internet to restore it. You won’t be charged again."
        case .unavailable:
            "We couldn’t read the saved license. Your transcripts are still available in History."
        case .trialExpired:
            "Your trial has ended. Your saved transcripts are still available in History."
        case .trial:
            if let date = license.trialDeadline {
                "Your trial ends \(date.formatted(date: .abbreviated, time: .shortened))."
            } else {
                "Your seven-day trial is active."
            }
        case .licensed:
            "This Mac is unlocked. Keep dictating offline with your downloaded models."
        }
    }

    private var canStart: Bool {
        license.licenseState == .notStarted || license.licenseState == .verifyTrial
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 19) {
                EmberHeading("Trial & license") {
                    Link(destination: URL(string: "https://embertype.com/docs/#license-help")!) {
                        Label("Get help", systemImage: "questionmark.circle")
                    }
                    .foregroundStyle(Ember.ink)
                }
                .padding(.bottom, -10)
                if license.returningFromCheckout && license.licenseState != .licensed && license.licenseState != .unavailable {
                    LicenseView()
                    HStack(alignment: .top, spacing: 13) {
                        Image(systemName: "envelope").font(.title2).foregroundStyle(Ember.ink)
                        VStack(alignment: .leading, spacing: 7) {
                            Text("Need your key?").font(.headline)
                            Text("Sign in to Polar with your checkout email. Open your EmberType purchase and copy the license key.")
                                .foregroundStyle(Ember.secondary).fixedSize(horizontal: false, vertical: true)
                            Text("No key yet? Wait a minute and refresh the purchase in Polar. You won’t need to pay again.").font(.callout).foregroundStyle(Ember.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(22).emberPanel()
                } else {
                    accessSummary
                }
                if license.licenseState == .licensed {
                    activated
                } else if !license.returningFromCheckout && license.licenseState != .unavailable {
                    LicenseView()
                }

                if license.licenseState == .licensed || license.licenseState == .unavailable {
                    LicenseFeedback()
                }
                if canStart && !license.returningFromCheckout {
                    HStack {
                        Text("Prefer to buy now?").foregroundStyle(Ember.secondary)
                        Button("Buy Pro for \(TrialReminderRules.price)") { license.openPurchaseLink(source: .licenseView) }
                            .buttonStyle(EmberButtonStyle(kind: .link))
                        Text("Lifetime license for up to three Macs").foregroundStyle(Ember.secondary)
                    }
                }
                Link("How EmberType handles your data", destination: URL(string: "https://embertype.com/privacy/")!)
                    .font(.callout).foregroundStyle(Ember.secondary)
            }
            .frame(maxWidth: 760)
            .padding(.horizontal, 30).padding(.bottom, 28)
            .frame(maxWidth: .infinity)
        }
        .background(Ember.page)
        .alert("Deactivate this Mac?", isPresented: $confirmDeactivation) {
            Button("Cancel", role: .cancel) {}
            Button("Deactivate Mac", role: .destructive) { Task { await license.removeLicense() } }
        } message: {
            Text("Keep your key to activate again. Pro will stop on this Mac. Any remaining trial time, transcripts and models stay here.")
        }
        .onDisappear {
            if !license.isValidating { license.licenseKey = "" }
            license.returningFromCheckout = false
        }
    }

    private var accessSummary: some View {
        VStack(alignment: .leading, spacing: 13) {
            if license.licenseState == .licensed {
                Label("Active on this Mac", systemImage: "checkmark.seal.fill")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Ember.ink)
            }
            Text(title).font(.system(size: 26, weight: .bold)).tracking(-0.5)
                .accessibilityAddTraits(.isHeader)
            Text(explanation).font(.system(size: 14)).foregroundStyle(Ember.secondary)
                .frame(maxWidth: 378, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            if canStart {
                TrialStartControl { onFinish() }
            } else if license.licenseState == .restorePurchase {
                Button("Verify saved license") {
                    Task { await license.revalidateIfDue(force: true) }
                }.buttonStyle(EmberButtonStyle(kind: .primary)).disabled(license.isValidating)
            } else if license.licenseState == .unavailable {
                Button("Try again") { license.refreshLicenseState() }.buttonStyle(EmberButtonStyle(kind: .primary))
            } else if license.licenseState == .licensed {
                Button(finishTitle, action: onFinish).buttonStyle(EmberButtonStyle(kind: .primary))
            } else if !license.returningFromCheckout {
                purchaseButton
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(25)
        .background { GeometryReader { g in
            EmberWave().frame(width: g.size.width * 0.35, height: min(185, g.size.height))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        }}
        .emberPanel()
    }

    private var purchaseButton: some View {
        VStack(alignment: .leading, spacing: 9) {
            Button {
                license.openPurchaseLink(source: license.licenseState == .trialExpired ? .trialExpired : .licenseView)
            } label: {
                HStack(spacing: 7) {
                    Text("Buy Pro for \(TrialReminderRules.price)")
                    Image(systemName: "arrow.up.right").font(.system(size: 11, weight: .semibold))
                }
            }
            .buttonStyle(EmberButtonStyle(kind: .primary)).disabled(license.isValidating)
            Text("Your lifetime license covers up to three Macs.").foregroundStyle(Ember.secondary).font(.callout)
            Text("After checkout, copy your key from Polar and return here to activate.")
                .font(.callout).foregroundStyle(Ember.secondary)
        }
    }

    private var activated: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Label("Device management", systemImage: "desktopcomputer").font(.headline)
                Spacer()
                Link("Manage in Polar ↗", destination: PurchaseLink.portal).foregroundStyle(Ember.ink)
            }
            Divider()
            if let limit = license.activationsLimit {
                Text("Your license covers up to \(limit) \(limit == 1 ? "Mac" : "Macs"). Deactivate a Mac to free its slot before switching devices.")
                    .foregroundStyle(Ember.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Text(license.deviceLabel ?? "This Mac").fontWeight(.medium)
                Spacer()
                if license.isValidating { ProgressView().controlSize(.small) }
                Button("Deactivate this Mac…") { confirmDeactivation = true }
                    .buttonStyle(EmberButtonStyle()).disabled(license.isValidating)
            }
        }
        .padding(22).emberPanel(Ember.page)
    }
}

struct TrialStartControl: View {
    @EnvironmentObject private var license: LicenseViewModel
    var onStart: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Connect once for setup. A coded Mac identifier checks trial eligibility. No audio or transcripts are sent. Reinstalling or changing the clock may require another check.")
                .font(.system(size: 12.5)).foregroundStyle(Ember.secondary)
                .frame(maxWidth: 370, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            Button {
                Task {
                    await license.startTrial()
                    if license.canUseApp { onStart() }
                }
            } label: {
                Text(license.verifyingTrial ? "Checking…" :
                     license.licenseState == .notStarted ? "Start 7-day free trial" : "Check trial")
            }.buttonStyle(EmberButtonStyle(kind: .primary)).disabled(license.isValidating)
            if license.trialFeedback { LicenseFeedback().frame(maxWidth: 370, alignment: .leading) }
        }
    }
}
