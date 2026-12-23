import XCTest
import CryptoKit
@testable import ETHarness

/// A test transport only. The production transport refuses cleartext and
/// redirects. All payload construction, decoding and checks use the app code.
private final class Loopback: LicenseTransport {
    let port: UInt16
    var calls = 0
    init(port: UInt16) { self.port = port }
    func post(url: URL, body: Data, version: String?) async throws -> (Int, Data) {
        XCTAssertEqual(url.absoluteString, "https://embertype.com/api/v1/trial")
        calls += 1
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/api/v1/trial")!)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 5
        let (payload, response) = try await URLSession.shared.data(for: request)
        return (try XCTUnwrap(response as? HTTPURLResponse).statusCode, payload)
    }
}

private final class Vault: LicenseStorage {
    var record = LicenseRecord()
    var readFails = false
    var writeFails = false
    func load() throws -> LicenseRecord {
        if readFails { throw LicenseError.storage }
        return record
    }
    func save(_ value: LicenseRecord) throws {
        if writeFails { throw LicenseError.storage }
        record = value
    }
}

private final class SimulatedClock {
    var wall = 1900000000.0
    var continuous = 1000.0
    var boot = "a"
    var now: TrialClock { TrialClock(wall: wall, continuous: continuous, boot: boot) }
    func advance(_ seconds: Double) { wall += seconds; continuous += seconds }
}

private final class Issuer: TrialIssuing {
    let signer = Curve25519.Signing.PrivateKey()
    var publicKey: Data { signer.publicKey.rawRepresentation }
    var now: Int64 = 1900000000
    var first: Int64?
    var replayNonce = false
    var wrongMac = false
    var offline = false
    var calls = 0
    func request(device: String, nonce: String, priorStart: Int64?) async throws -> TrialReceipt {
        calls += 1
        if offline { throw URLError(.notConnectedToInternet) }
        let start = min(first ?? now, priorStart ?? now)
        first = start
        let params: [String: Any] = [
            "version": 1, "issued": now, "started": start, "expires": start + TrialPass.duration,
            "device": wrongMac ? "another-mac" : device, "nonce": replayNonce ? "stale" : nonce
        ]
        let payload = try JSONSerialization.data(withJSONObject: params)
        return TrialReceipt(payload: payload, signature: try signer.signature(for: payload))
    }
}

private final class Provider: LicenseProvider {
    var checkedAt = Date(timeIntervalSince1970: 1900000000)
    var activations = 0
    var validations = 0
    var removals = 0
    var fail: Error?
    var onActivate: (() async -> Void)?
    func activate(key: String, device: String) async throws -> PaidLicense {
        activations += 1
        await onActivate?()
        if let fail { throw fail }
        return PaidLicense(key: key, activationID: "seat", limit: 3, device: device, usesConditions: true,
                           expiresAt: nil, checkedAt: checkedAt)
    }
    func validate(_ saved: SavedActivation, device: String) async throws -> PaidLicense {
        validations += 1
        if let fail { throw fail }
        return PaidLicense(key: saved.key, activationID: saved.id, limit: 3, device: device,
                           usesConditions: saved.usesConditions, expiresAt: nil, checkedAt: checkedAt)
    }
    func deactivate(_ paid: PaidLicense) async throws {
        removals += 1
        if let fail { throw fail }
    }
}

@MainActor
final class EntitlementTests: XCTestCase {
    private let clock = SimulatedClock()
    private let issuer = Issuer()
    private let provider = Provider()
    private let vault = Vault()

    private func app(mac: String = "Mac A") -> LicenseViewModel {
        LicenseViewModel(storage: vault, device: LicenseDevice(platformID: mac), issuer: issuer,
                         provider: provider, clock: { [clock] in clock.now })
    }

    private func activate(_ app: LicenseViewModel) async {
        app.licenseKey = "   receipt-123\n"
        await app.validateLicense()
    }

    func testSignedWSGIInteroperability() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let port = env["ET_TEST_PORT"].flatMap(UInt16.init),
              let material = env["ET_TEST_VERIFY_KEY"], let key = Data(base64Encoded: material) else {
            throw XCTSkip("Run python3 -B DevHarness/scripts/test-trials.py to start the loopback service")
        }
        let transport = Loopback(port: port)
        let service = TrialService(publicKey: key, transport: transport)
        func instance(_ computer: String) -> LicenseViewModel {
            LicenseViewModel(storage: vault, device: LicenseDevice(platformID: computer),
                             issuer: service, provider: provider, clock: { [clock] in clock.now })
        }
        let first = instance("fixture")
        await first.startTrial()
        XCTAssertEqual(first.trialDaysRemaining, 7)
        let receipt = try XCTUnwrap(vault.record.pass?.receipt)
        let device = LicenseDevice(platformID: "fixture").trial
        XCTAssertThrowsError(try receipt.verified(publicKey: key, device: device, nonce: "replayed"))
        XCTAssertThrowsError(try receipt.verified(publicKey: key, device: "unrelated"))
        let encoded = try JSONEncoder().encode(vault.record)
        vault.record = try JSONDecoder().decode(LicenseRecord.self, from: encoded)
        clock.advance(86400)
        XCTAssertEqual(instance("fixture").trialDaysRemaining, 6)
        XCTAssertEqual(transport.calls, 1, "A normal offline launch must not phone home")
        vault.record = LicenseRecord()
        let reinstall = instance("fixture")
        await reinstall.startTrial()
        XCTAssertEqual(reinstall.trialDaysRemaining, 6)
        clock.advance(6 * 86400)
        vault.record = LicenseRecord()
        let expired = instance("fixture")
        await expired.startTrial()
        XCTAssertEqual(expired.licenseState, .trialExpired)
        vault.record = LicenseRecord(priorStart: 1900000000 + 86400)
        let migration = instance("older")
        await migration.startTrial()
        XCTAssertEqual(migration.trialDaysRemaining, 1)
        XCTAssertEqual(transport.calls, 4)
    }

    func testExplicitConsentAndNoTrialOnNetworkFailure() async {
        let app = app()
        XCTAssertEqual(app.licenseState, .notStarted)
        XCTAssertEqual(issuer.calls, 0)
        XCTAssertFalse(app.canUseApp)
        issuer.offline = true
        await app.startTrial()
        XCTAssertFalse(app.canUseApp)
        XCTAssertNil(vault.record.pass)
        XCTAssertNotNil(app.validationMessage)
    }

    func testOfflineThroughExactSevenDayBoundaryEvenAcrossLaunches() async {
        let first = app()
        await first.startTrial()
        XCTAssertEqual(first.trialDaysRemaining, 7)
        issuer.offline = true
        clock.advance(86400)
        XCTAssertEqual(app().trialDaysRemaining, 6)
        clock.advance(6 * 86400 - 1)
        let held = app()
        XCTAssertEqual(held.trialDaysRemaining, 1)
        clock.advance(1)
        held.refreshLicenseState()
        XCTAssertEqual(held.licenseState, .trialExpired)
        clock.advance(-100)
        XCTAssertFalse(app().canUseApp)
        XCTAssertEqual(issuer.calls, 1)
    }

    func testClearedLocalStateCannotExtendPass() async {
        await app().startTrial()
        clock.advance(6 * 86400)
        issuer.now += 6 * 86400
        vault.record = LicenseRecord()
        let restored = app()
        await restored.startTrial()
        XCTAssertEqual(restored.trialDaysRemaining, 1)
        clock.advance(86400)
        issuer.now += 86400
        vault.record = LicenseRecord()
        let expired = app()
        await expired.startTrial()
        XCTAssertEqual(expired.licenseState, .trialExpired)
    }

    func testMigratedTrialCannotGainTime() async {
        vault.record.priorStart = issuer.now - 6 * 86400
        let old = app()
        XCTAssertEqual(old.licenseState, .verifyTrial)
        await old.startTrial()
        XCTAssertEqual(old.trialDaysRemaining, 1)
        clock.advance(86400)
        XCTAssertFalse(app().canUseApp)
        vault.record = LicenseRecord(priorStart: issuer.now - 8 * 86400)
        XCTAssertEqual(app().licenseState, .trialExpired)
    }

    func testRollbackIsStickyUntilAValidServerCheck() async {
        let active = app()
        await active.startTrial()
        clock.advance(3600)
        active.refreshLicenseState()
        clock.wall -= 1800
        active.refreshLicenseState()
        XCTAssertEqual(active.licenseState, .verifyTrial)
        clock.wall += 1800
        XCTAssertFalse(app().canUseApp)
        issuer.now += 3600
        await active.startTrial()
        XCTAssertTrue(active.canUseApp)
    }

    func testFrozenClockAndSuspiciousRebootNeedVerification() async {
        let active = app()
        await active.startTrial()
        clock.continuous += 3600
        XCTAssertEqual(app().licenseState, .verifyTrial)
        await active.startTrial()
        clock.boot = "b"
        clock.wall -= 60
        clock.continuous = 20
        XCTAssertEqual(app().licenseState, .verifyTrial)
    }

    func testAccidentalForwardJumpCanRecoverWithoutLosingTheTrial() async {
        let initial = app()
        await initial.startTrial()
        clock.wall += 30 * 86400
        initial.refreshLicenseState()
        XCTAssertEqual(initial.licenseState, .verifyTrial)
        clock.wall -= 30 * 86400
        XCTAssertFalse(app().canUseApp)
        await initial.startTrial()
        XCTAssertEqual(initial.trialDaysRemaining, 7)
    }

    func testImpossibleRebootAndGradualClockDriftRequireCheck() async {
        await app().startTrial()
        clock.boot = "different"
        clock.continuous = 10_000
        clock.wall += 5
        XCTAssertEqual(app().licenseState, .verifyTrial)
        issuer.now += 5
        let checked = app()
        await checked.startTrial()
        for _ in 0..<20 {
            clock.continuous += 30
            clock.wall += 10
            checked.refreshLicenseState()
        }
        XCTAssertEqual(checked.licenseState, .verifyTrial)
    }

    func testNormalRebootOfflineDoesNotRequireNetwork() async {
        await app().startTrial()
        clock.boot = "b"
        clock.wall += 86400
        clock.continuous = 30
        issuer.offline = true
        XCTAssertEqual(app().trialDaysRemaining, 6)
        XCTAssertEqual(issuer.calls, 1)
    }

    func testWrongClockOrNonceOrMacRejected() async {
        issuer.replayNonce = true
        let first = app()
        await first.startTrial()
        XCTAssertFalse(first.canUseApp)
        issuer.replayNonce = false
        issuer.wrongMac = true
        await first.startTrial()
        XCTAssertFalse(first.canUseApp)
        issuer.wrongMac = false
        clock.wall += 3600
        await first.startTrial()
        XCTAssertFalse(first.canUseApp)
        clock.wall -= 3600
        await first.startTrial()
        XCTAssertTrue(first.canUseApp)
        XCTAssertFalse(app(mac: "Mac B").canUseApp)
    }

    func testInvalidSignatureDoesNotUnlock() async throws {
        let first = app()
        await first.startTrial()
        let receipt = try XCTUnwrap(vault.record.pass?.receipt)
        let forged = TrialReceipt(payload: receipt.payload + Data([0]), signature: receipt.signature)
        XCTAssertThrowsError(try forged.verified(publicKey: issuer.publicKey, device: LicenseDevice(platformID: "Mac A").trial))
        XCTAssertThrowsError(try receipt.verified(publicKey: Issuer().publicKey, device: LicenseDevice(platformID: "Mac A").trial))
    }

    func testStorageFailureNeverCreatesTrial() async {
        vault.readFails = true
        let locked = app()
        XCTAssertEqual(locked.licenseState, .unavailable)
        await locked.startTrial()
        XCTAssertEqual(issuer.calls, 0)
        vault.readFails = false
        vault.writeFails = true
        await locked.startTrial()
        XCTAssertFalse(locked.canUseApp)
        XCTAssertNil(vault.record.pass)
    }

    func testVerifiedActivationWorksImmediatelyAndOffline() async {
        let active = app()
        await activate(active)
        XCTAssertEqual(active.licenseState, .licensed)
        XCTAssertTrue(active.licenseKey.isEmpty)
        XCTAssertEqual(vault.record.paid?.key, "receipt-123")
        XCTAssertEqual(active.activationsLimit, 3)
        XCTAssertTrue(active.deviceLabel?.hasPrefix("Mac ") == true)
        await activate(active)
        XCTAssertEqual(provider.activations, 1)
        provider.fail = URLError(.notConnectedToInternet)
        clock.advance(10 * 86400)
        let offline = app()
        await offline.revalidateIfDue()
        XCTAssertEqual(offline.licenseState, .licensed)
        XCTAssertEqual(provider.validations, 1)
        XCTAssertFalse(app(mac: "Mac B").canUseApp)
    }

    func testDeactivationReleasesSlotAndNeverRestartsTrial() async {
        let active = app()
        await active.startTrial()
        await activate(active)
        clock.advance(8 * 86400)
        provider.fail = URLError(.notConnectedToInternet)
        await active.removeLicense()
        XCTAssertEqual(app().licenseState, .licensed)
        provider.fail = nil
        await active.removeLicense()
        XCTAssertEqual(provider.removals, 2)
        XCTAssertEqual(active.licenseState, .trialExpired)
        XCTAssertNil(vault.record.paid)
        await active.startTrial()
        XCTAssertFalse(app().canUseApp)
        XCTAssertEqual(issuer.calls, 1)
    }

    func testRefundHonorsOnlyTimeRemainingOnOriginalTrial() async {
        let active = app()
        await active.startTrial()
        let deadline = active.trialDeadline
        clock.advance(2 * 86400)
        await activate(active)
        clock.advance(3 * 86400)
        provider.fail = LicenseError.inactive
        await active.revalidateIfDue()
        XCTAssertNil(vault.record.paid)
        XCTAssertEqual(active.trialDaysRemaining, 2)
        XCTAssertEqual(active.trialDeadline, deadline)
        clock.advance(2 * 86400)
        await active.startTrial()
        XCTAssertEqual(app().licenseState, .trialExpired)
        XCTAssertEqual(issuer.calls, 1)
    }

    func testDefinitiveRevocationClosesAccessAndDoesNotReset() async {
        let active = app()
        await activate(active)
        provider.fail = LicenseError.inactive
        await active.revalidateIfDue()
        XCTAssertEqual(provider.validations, 0)
        clock.advance(3 * 86400)
        await active.revalidateIfDue()
        XCTAssertEqual(active.licenseState, .trialExpired)
        XCTAssertNil(vault.record.paid)
        XCTAssertFalse(app().canUseApp)
    }

    func testFailedSaveReleasesNewActivation() async {
        let first = app()
        vault.writeFails = true
        await activate(first)
        XCTAssertFalse(first.canUseApp)
        XCTAssertEqual(provider.removals, 1)
        XCTAssertNotNil(first.validationMessage)
    }

    func testConcurrentActivationAttemptsConsumeOneSeat() async {
        let first = app()
        provider.onActivate = { [weak first] in await first?.validateLicense() }
        await activate(first)
        XCTAssertEqual(provider.activations, 1)
        XCTAssertEqual(first.licenseState, .licensed)
    }

    func testLimitFailureDoesNotReplaceCurrentTrial() async {
        let active = app()
        await active.startTrial()
        provider.fail = LicenseError.limit
        await activate(active)
        XCTAssertEqual(active.validationMessage, LicenseError.limit.errorDescription)
        XCTAssertTrue(active.validationMessage?.contains("Deactivate") == true)
        XCTAssertEqual(active.trialDaysRemaining, 7)
        XCTAssertNil(vault.record.paid)
    }

    func testLegacyKeyIsPendingUntilValidatedAndDoesNotConsumeAnotherSeat() async {
        vault.record.pending = SavedActivation(key: "old", id: "old-seat")
        let legacy = app()
        XCTAssertEqual(legacy.licenseState, .restorePurchase)
        XCTAssertFalse(legacy.canUseApp)
        provider.fail = URLError(.notConnectedToInternet)
        await legacy.revalidateIfDue()
        XCTAssertFalse(legacy.canUseApp)
        XCTAssertNotNil(vault.record.pending)
        provider.fail = nil
        await legacy.revalidateIfDue(force: true)
        XCTAssertEqual(legacy.licenseState, .licensed)
        XCTAssertEqual(vault.record.paid?.activationID, "old-seat")
        XCTAssertNil(legacy.deviceLabel)
        XCTAssertEqual(provider.activations, 0)
    }

    func testReturnLinkOnlyOpensActivation() async {
        for path in ["embertype://activate", "embertype://activate/"] {
            XCTAssertTrue(PurchaseLink.opensActivation(URL(string: path)!))
        }
        for path in ["embertype://activate?paid=true", "embertype://activate/anything", "embertype://user@activate",
                     "https://activate", "embertype://activate#key", "embertype://activate.evil.invalid"] {
            XCTAssertFalse(PurchaseLink.opensActivation(URL(string: path)!))
        }
    }
}


/// No network, credentials or orders. Exercise the actual view model and Polar
/// parser with disposable seat grants, including the intended team limits.
private final class FixtureLicenseSeats: LicenseTransport {
    enum State { case preparing, granted, outage, revoked }
    let cap: Int
    var state = State.preparing
    var seats = [String: String]()
    var issued = 0

    init(_ cap: Int) { self.cap = cap }

    func post(url: URL, body: Data, version: String?) async throws -> (Int, Data) {
        func response(_ status: Int, _ object: [String: Any]) throws -> (Int, Data) {
            (status, try JSONSerialization.data(withJSONObject: object))
        }
        let args = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(args["key"] as? String, "receipt-123")
        XCTAssertEqual(args["organization_id"] as? String, "org")
        switch state {
        case .preparing: return try response(404, ["detail":"Not found", "error":"ResourceNotFound"])
        case .outage: return try response(404, ["detail":"Not Found"])
        case .revoked: return try response(404, ["detail":"License key is no longer active."])
        case .granted: break
        }
        var grant: [String: Any] = [
            "id":"grant", "key":"receipt-123", "organization_id":"org", "status":"granted",
            "limit_activations":cap, "benefit_id":"plan-\(cap)", "expires_at":NSNull()
        ]
        let device = (args["conditions"] as? [String: String])?["device_id"]
        switch url.lastPathComponent {
        case "activate":
            guard seats.count < cap else {
                return try response(403, ["detail":"License key activation limit already reached"])
            }
            issued += 1
            let id = "seat-\(issued)"
            seats[id] = try XCTUnwrap(device)
            return try response(200, ["id":id, "license_key_id":"grant", "license_key":grant])
        case "validate":
            let id = try XCTUnwrap(args["activation_id"] as? String)
            guard let owner = seats[id], owner == device else {
                return try response(404, ["detail":"Activation not found"])
            }
            grant["activation"] = ["id":id, "license_key_id":"grant"]
            return try response(200, grant)
        case "deactivate":
            let id = try XCTUnwrap(args["activation_id"] as? String)
            XCTAssertNotNil(seats.removeValue(forKey: id))
            return (204, Data())
        default: XCTFail("Unexpected route"); throw LicenseError.unavailable
        }
    }
}

extension EntitlementTests {
    func testClipboardAndManualEntryRejectMistakesLocally() async {
        let client = app()
        for input in ["", "a@b.example", "https://example.invalid/key", "www.example.invalid", "ab\ncd", "a b",
                      "embertype://activate", "license/checkout", String(repeating: "x", count: 257)] {
            client.licenseKey = "previous-key"
            client.pastePurchaseKey(input)
            XCTAssertTrue(client.licenseKey.isEmpty)
            XCTAssertNotNil(client.validationMessage)
            client.licenseKey = input
            await client.validateLicense()
            XCTAssertNotNil(client.validationMessage)
        }
        client.pastePurchaseKey(nil)
        XCTAssertTrue(client.licenseKey.isEmpty)
        XCTAssertEqual(provider.activations, 0)
        client.pastePurchaseKey(" \tMixed-Case-123\n")
        XCTAssertEqual(client.licenseKey, "Mixed-Case-123")
        XCTAssertNil(client.validationMessage)
    }

    func testIntendedPlansFromTrialToReleaseReassignmentAndRevocation() async throws {
        for capacity in [3, 5, 10] {
            let wire = FixtureLicenseSeats(capacity)
            let service = PolarService(organizationID: "org", benefitIDs: ["plan-3","plan-5","plan-10"],
                                       transport: wire, now: { [clock] in Date(timeIntervalSince1970: clock.wall) })
            let vaults = (0...capacity).map { _ in Vault() }
            let issuer = Issuer()
            issuer.now = Int64(clock.wall)
            func launch(_ index: Int) -> LicenseViewModel {
                LicenseViewModel(storage: vaults[index], device: LicenseDevice(platformID: "Mac \(index)"),
                                 issuer: issuer, provider: service, clock: { [clock] in clock.now })
            }
            let first = launch(0)
            await first.startTrial()
            first.returningFromCheckout = true
            await activate(first)
            XCTAssertEqual(first.licenseState, .trial(daysRemaining: 7))
            XCTAssertTrue(first.validationMessage?.contains("buy again") == true)
            XCTAssertTrue(wire.seats.isEmpty)
            wire.state = .granted
            await activate(first)
            XCTAssertTrue(first.activationSucceeded)
            XCTAssertFalse(first.returningFromCheckout)
            XCTAssertEqual(first.activationsLimit, capacity)
            for index in 1..<capacity {
                let mac = launch(index)
                await activate(mac)
                XCTAssertEqual(mac.licenseState, .licensed)
                XCTAssertEqual(mac.activationsLimit, capacity)
            }
            let extra = launch(capacity)
            await activate(extra)
            XCTAssertFalse(extra.canUseApp)
            XCTAssertEqual(extra.validationMessage, LicenseError.limit.errorDescription)
            XCTAssertEqual(wire.issued, capacity)
            let reopened = launch(0)
            await reopened.revalidateIfDue(force: true)
            XCTAssertEqual(reopened.licenseState, .licensed)
            XCTAssertEqual(wire.issued, capacity)
            await launch(1).removeLicense()
            XCTAssertEqual(wire.seats.count, capacity - 1)
            XCTAssertFalse(launch(1).canUseApp)
            await activate(extra)
            XCTAssertEqual(extra.licenseState, .licensed)
            XCTAssertEqual(wire.seats.count, capacity)
            clock.advance(8 * 86400)
            wire.state = .outage
            await reopened.revalidateIfDue(force: true)
            XCTAssertEqual(launch(0).licenseState, .licensed)
            // A payment event by itself cannot revoke a still-granted benefit.
            wire.state = .granted
            await reopened.revalidateIfDue(force: true)
            XCTAssertEqual(launch(0).licenseState, .licensed)
            wire.state = .revoked
            await reopened.revalidateIfDue(force: true)
            XCTAssertEqual(launch(0).licenseState, .trialExpired)
            XCTAssertNil(vaults[0].record.paid)
            XCTAssertFalse(launch(0).canUseApp)
        }
    }
}
