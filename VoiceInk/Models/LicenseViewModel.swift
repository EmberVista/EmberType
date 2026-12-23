import Foundation
import AppKit
import Combine

@MainActor
final class LicenseViewModel: ObservableObject {
    enum LicenseState: Equatable {
        case notStarted, verifyTrial, restorePurchase, unavailable
        case trial(daysRemaining: Int)
        case trialExpired, licensed
    }

    @Published private(set) var licenseState: LicenseState = .unavailable
    @Published var licenseKey = ""
    @Published private(set) var isValidating = false
    @Published var validationMessage: String?
    @Published private(set) var activationsLimit: Int?
    @Published private(set) var deviceLabel: String?
    @Published private(set) var trialDeadline: Date?
    @Published var showActivation = false
    @Published var returningFromCheckout = false
    @Published private(set) var trialFeedback = false
    @Published private(set) var verifyingTrial = false
    @Published private(set) var activationSucceeded = false

    var bringWindowForward: (() -> Void)?
    private let storage: LicenseStorage
    private let issuer: TrialIssuing
    private let provider: LicenseProvider
    private let device: LicenseDevice?
    private let clock: () -> TrialClock
    private let defaults: UserDefaults
    private var focusPurchaseOnReturn = false
    private var retryAfter: Date?
    private var pendingWrite: LicenseRecord?

    init(storage: LicenseStorage, device: LicenseDevice?, issuer: TrialIssuing, provider: LicenseProvider,
         clock: @escaping () -> TrialClock = TrialClock.now, defaults: UserDefaults = .standard) {
        self.storage = storage
        self.device = device
        self.issuer = issuer
        self.provider = provider
        self.clock = clock
        self.defaults = defaults
        refreshLicenseState()
    }

    var canUseApp: Bool {
        switch licenseState {
        case .licensed, .trial: return true
        default: return false
        }
    }

    var trialDaysRemaining: Int? {
        if case .trial(let days) = licenseState { return days }
        return nil
    }

    private var now: Date { Date(timeIntervalSince1970: clock().wall) }

    /// All admission checks refresh from the same record. Local wall time alone
    /// cannot mint an entitlement, even on first launch or after a reinstall.
    func refreshLicenseState() {
        #if DEBUG
        if let forced = debugState {
            if licenseState != forced { licenseState = forced }
            return
        }
        #endif
        do {
            guard let device else { throw LicenseError.device }
            if let pendingWrite {
                try storage.save(pendingWrite)
                self.pendingWrite = nil
            }
            var record = try storage.load()
            let original = record
            var state: LicenseState = .notStarted
            var deadline: Date?
            if let paid = record.paid, !paid.valid(on: device.paid, now: now) { record.endPurchase() }
            if record.paid != nil {
                state = .licensed
            } else if record.pending != nil {
                state = .restorePurchase
            } else if record.trialEnded {
                state = .trialExpired
            } else if var pass = record.pass {
                if let claims = try? pass.receipt.verified(publicKey: issuer.publicKey, device: device.trial) {
                    switch pass.status(now: clock(), claims: claims) {
                    case .active(let days, let until):
                        state = .trial(daysRemaining: days)
                        deadline = until
                    case .ended:
                        record.trialEnded = true
                        state = .trialExpired
                    case .checkTime: state = .verifyTrial
                    }
                    record.pass = pass
                } else {
                    state = .verifyTrial
                }
            } else if let start = record.priorStart {
                state = clock().wall >= Double(start) + Double(TrialPass.duration) ? .trialExpired : .verifyTrial
            }
            if record != original { try persistRestriction(record) }
            if licenseState == .unavailable { validationMessage = nil }
            if licenseState != state { licenseState = state }
            if activationsLimit != record.paid?.limit { activationsLimit = record.paid?.limit }
            // Historical activations used a different label in Polar. Avoid
            // suggesting the customer remove a device they can't identify.
            let label = record.paid?.usesConditions == true ? "Mac " + device.paid.prefix(6).uppercased() : nil
            if deviceLabel != label { deviceLabel = label }
            if trialDeadline != deadline { trialDeadline = deadline }
        } catch {
            licenseState = .unavailable
            validationMessage = message(for: error)
        }
    }

    // On a failed restriction write, stay locked and flush it before the next
    // read. A failed activation write is handled separately and never unlocks.
    private func persistRestriction(_ record: LicenseRecord) throws {
        do { try storage.save(record) }
        catch {
            pendingWrite = record
            licenseState = .unavailable
            throw LicenseError.storage
        }
    }

    func startTrial() async {
        guard !isValidating else { return }
        refreshLicenseState()
        guard licenseState == .notStarted || licenseState == .verifyTrial, let device else { return }
        isValidating = true
        verifyingTrial = true
        trialFeedback = true
        defer { isValidating = false; verifyingTrial = false }
        validationMessage = nil
        do {
            var record = try storage.load()
            let nonce = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
            let receipt = try await issuer.request(device: device.trial, nonce: nonce, priorStart: record.priorStart)
            let claims = try receipt.verified(publicKey: issuer.publicKey, device: device.trial, nonce: nonce)
            guard record.priorStart.map({ claims.started <= $0 }) ?? true else { throw LicenseError.unverified }
            record.priorStart = claims.started
            if claims.issued >= claims.expires {
                record.trialEnded = true
                record.pass = nil
            } else {
                record.pass = try TrialPass(receipt: receipt, claims: claims, now: clock())
            }
            try storage.save(record)
            refreshLicenseState()
        } catch {
            validationMessage = message(for: error)
        }
    }

    func openPurchaseLink(source: PurchaseLink.Source) {
        guard licenseState != .licensed, !isValidating else { return }
        trialFeedback = false
        validationMessage = nil
        returningFromCheckout = NSWorkspace.shared.open(PurchaseLink.url(source: source))
        focusPurchaseOnReturn = returningFromCheckout
        if !returningFromCheckout { validationMessage = "Couldn’t open checkout. Set a default browser and try again." }
    }

    func consumeCheckoutReturn() -> Bool {
        defer { focusPurchaseOnReturn = false }
        return focusPurchaseOnReturn && returningFromCheckout && licenseState != .licensed
    }

    func prepareForKey() {
        validationMessage = nil
        trialFeedback = false
    }

    func pastePurchaseKey(_ text: String?) {
        guard !isValidating else { return }
        prepareForKey()
        licenseKey = text.flatMap(LicenseRules.purchaseKey) ?? ""
        if licenseKey.isEmpty {
            validationMessage = "Copy just the license key from your Polar purchase, then paste it here."
        }
    }

    func requestActivation(fromCheckout: Bool = false) {
        if fromCheckout, licenseState != .licensed {
            prepareForKey()
            returningFromCheckout = true
            focusPurchaseOnReturn = false
        }
        showActivation = true
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
        bringWindowForward?()
    }

    /// Serializes activation, restore, deactivation and revalidation. A double
    /// click cannot consume two seats or overwrite an in-flight response.
    func validateLicense() async {
        guard !isValidating else { return }
        refreshLicenseState()
        guard licenseState != .licensed, licenseState != .unavailable, let device else { return }
        prepareForKey()
        guard let key = LicenseRules.purchaseKey(licenseKey) else {
            validationMessage = "Paste just the license key from Polar, including the dashes."
            return
        }
        isValidating = true
        defer { isValidating = false }
        validationMessage = nil
        do {
            var record = try storage.load()
            let paid: PaidLicense
            var newSeat = false
            if LicenseRules.isMasterKey(key) {
                paid = grant(key, device: device)
            } else if let existing = record.pending, existing.key == key, existing.id != nil {
                do { paid = try await provider.validate(existing, device: device.paid) }
                catch LicenseError.notFound {
                    paid = try await provider.activate(key: key, device: device.paid)
                    newSeat = paid.activationID != nil
                }
            } else {
                paid = try await provider.activate(key: key, device: device.paid)
                newSeat = paid.activationID != nil
            }
            guard paid.valid(on: device.paid, now: now), paid.key == key || paid.isGrant else {
                throw LicenseError.unverified
            }
            record.unlock(paid)
            do { try storage.save(record) }
            catch {
                if newSeat {
                    do { try await provider.deactivate(paid) }
                    catch {
                        validationMessage = "Polar activated this Mac, but Keychain couldn’t save it. Free this Mac in Polar before retrying."
                        return
                    }
                }
                throw LicenseError.storage
            }
            finishActivation()
        } catch {
            validationMessage = message(for: error)
        }
    }

    func revalidateIfDue(force: Bool = false) async {
        guard !isValidating, let device else { return }
        #if DEBUG
        if debugState != nil { return }
        #endif
        refreshLicenseState()
        guard licenseState == .licensed || licenseState == .restorePurchase,
              force || retryAfter.map({ $0 <= now || $0.timeIntervalSince(now) > 300 }) ?? true else { return }
        do {
            var record = try storage.load()
            let restoring = record.pending != nil
            let saved: SavedActivation
            if let paid = record.paid {
                guard !paid.isGrant, force || LicenseRules.isRevalidationDue(lastChecked: paid.checkedAt, now: now) else { return }
                saved = SavedActivation(key: paid.key, id: paid.activationID, usesConditions: paid.usesConditions)
            } else if let pending = record.pending {
                saved = pending
            } else { return }
            isValidating = true
            defer { isValidating = false }
            retryAfter = now.addingTimeInterval(300)
            do {
                let verified: PaidLicense
                if LicenseRules.isMasterKey(saved.key) {
                    verified = grant(saved.key, device: device)
                } else {
                    verified = try await provider.validate(saved, device: device.paid)
                }
                guard verified.valid(on: device.paid, now: now) else { throw LicenseError.unverified }
                record.unlock(verified)
                try storage.save(record)
                retryAfter = nil
                validationMessage = nil
                refreshLicenseState()
            } catch let error as LicenseError where error == .notFound || error == .inactive || error == .wrongProduct {
                record.endPurchase()
                try persistRestriction(record)
                refreshLicenseState()
                validationMessage = "The saved license is no longer active. Activate this Mac again with your current key."
            } catch {
                // An outage never revokes a verified offline purchase.
                if restoring { validationMessage = message(for: error) }
            }
        } catch {
            validationMessage = message(for: error)
        }
    }

    func removeLicense() async {
        guard !isValidating else { return }
        isValidating = true
        defer { isValidating = false }
        do {
            var record = try storage.load()
            guard let paid = record.paid else { return }
            if !paid.isGrant && paid.activationID != nil {
                do { try await provider.deactivate(paid) }
                catch LicenseError.notFound { /* already removed in Polar */ }
                catch LicenseError.inactive { /* already inactive */ }
            }
            record.endPurchase()
            try persistRestriction(record)
            licenseKey = ""
            activationSucceeded = false
            validationMessage = nil
            refreshLicenseState()
        } catch {
            validationMessage = message(for: error)
        }
    }

    private func grant(_ key: String, device: LicenseDevice) -> PaidLicense {
        PaidLicense(key: key.uppercased(), activationID: LicenseRules.masterKeyActivationId, limit: nil,
                    device: device.paid, usesConditions: false, expiresAt: nil, checkedAt: now)
    }

    private func finishActivation() {
        refreshLicenseState()
        guard licenseState == .licensed else { return }
        licenseKey = ""
        activationSucceeded = true
        returningFromCheckout = false
        validationMessage = nil
        retryAfter = nil
    }

    private func message(for error: Error) -> String {
        if let error = error as? LicenseError { return error.localizedDescription }
        if error is URLError { return LicenseError.unavailable.localizedDescription }
        return LicenseError.unverified.localizedDescription
    }

    func takeTrialReminderIfDue() -> Bool {
        refreshLicenseState()
        guard TrialReminderRules.shouldShow(
            trialDaysRemaining: trialDaysRemaining,
            lastShown: defaults.object(forKey: TrialReminderRules.lastShownKey) as? Date,
            now: now
        ) else { return false }
        defaults.set(now, forKey: TrialReminderRules.lastShownKey)
        return true
    }

    #if DEBUG
    private var debugState: LicenseState? {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "-forceTrialDays"), i + 1 < args.count, let days = Int(args[i + 1]) {
            return days > 0 ? .trial(daysRemaining: days) : .trialExpired
        }
        if args.contains("-forceLicensed") { return .licensed }
        if args.contains("-forceTrial") { return .trial(daysRemaining: 7) }
        if args.contains("-forceExpired") { return .trialExpired }
        return nil
    }
    #endif
}
