import XCTest
@testable import ETHarness

private final class FixtureTransport: LicenseTransport {
    var responses = [(Int, Data)]()
    var missingVersion = false
    var calls = [(URL, [String: Any], String?)]()
    func queue(_ status: Int, _ json: [String: Any]) throws {
        responses.append((status, try JSONSerialization.data(withJSONObject: json)))
    }
    func post(url: URL, body: Data, version: String?) async throws -> (Int, Data) {
        calls.append((url, try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any]), version))
        if missingVersion, version != nil { throw LicenseRoutingError.unsupportedVersion }
        guard !responses.isEmpty else { XCTFail("Unexpected request"); throw URLError(.badServerResponse) }
        return responses.removeFirst()
    }
}

final class LicenseTransportTests: XCTestCase {
    private let wire = FixtureTransport()
    private let device = LicenseDevice(platformID: "Fixture Mac")
    private var client: PolarService {
        PolarService(organizationID: "org", transport: wire, now: { Date(timeIntervalSince1970: 1900000000) })
    }
    private var grant: [String: Any] {
        ["id":"license", "key":"fixture", "organization_id":"org", "status":"granted",
         "limit_activations":3, "expires_at":NSNull()]
    }
    private var limited: [String: Any] {
        ["id":"seat", "license_key_id":"license", "license_key":grant]
    }

    func testLimitedActivationValidationAndReleaseContract() async throws {
        try wire.queue(200, limited)
        let active = try await client.activate(key: "fixture", device: device.paid)
        XCTAssertEqual(active.activationID, "seat")
        XCTAssertEqual(active.limit, 3)
        XCTAssertEqual(wire.calls[0].0.absoluteString, "https://api.polar.sh/v1/customer-portal/license-keys/activate")
        XCTAssertEqual(wire.calls[0].2, "2026-10")
        let conditions = ["device_id":device.paid]
        XCTAssertEqual(wire.calls[0].1["conditions"] as? [String:String], conditions)
        var checked = grant
        checked["activation"] = ["id":"seat", "license_key_id":"license"]
        try wire.queue(200, checked)
        let result = try await client.validate(SavedActivation(key: "fixture", id: "seat", usesConditions: true),
                                               device: device.paid)
        XCTAssertEqual(result, active)
        XCTAssertEqual(wire.calls[1].1["conditions"] as? [String:String], conditions)
        wire.responses.append((204, Data()))
        try await client.deactivate(active)
        XCTAssertEqual(wire.calls[2].0.lastPathComponent, "deactivate")
        XCTAssertEqual(wire.calls[2].1["activation_id"] as? String, "seat")
        XCTAssertEqual(wire.calls.count, 3)
    }

    func testScopedProductsRejectUnrelatedBenefitsAndReleaseOnlyTheNewSeat() async throws {
        var scoped = client
        scoped.benefitIDs = ["individual", "team"]
        var unrelated = grant
        unrelated["benefit_id"] = "other-product"
        var response = limited
        response["license_key"] = unrelated
        try wire.queue(200, response)
        wire.responses.append((204, Data()))
        do { _ = try await scoped.activate(key: "fixture", device: device.paid); XCTFail() }
        catch { XCTAssertEqual(error as? LicenseError, .wrongProduct) }
        XCTAssertEqual(wire.calls.map { $0.0.lastPathComponent }, ["activate", "deactivate"])
        unrelated["benefit_id"] = "team"
        unrelated["limit_activations"] = 10
        response["license_key"] = unrelated
        try wire.queue(200, response)
        let paid = try await scoped.activate(key: "fixture", device: device.paid)
        XCTAssertEqual(paid.limit, 10)
        scoped.benefitIDs = ["individual"]
        unrelated["activation"] = ["id":"seat", "license_key_id":"license"]
        try wire.queue(200, unrelated)
        do { _ = try await scoped.validate(SavedActivation(key:"fixture",id:"seat"), device:device.paid); XCTFail() }
        catch { XCTAssertEqual(error as? LicenseError, .wrongProduct) }
        XCTAssertEqual(wire.calls.last?.1["benefit_id"] as? String, "individual")
        XCTAssertEqual(wire.calls.count, 4)
    }

    func testUnlimitedRequiresPositiveConfirmation() async throws {
        try wire.queue(403, ["detail":"License key does not require activation"])
        var checked = grant
        checked["limit_activations"] = NSNull()
        try wire.queue(200, checked)
        let active = try await client.activate(key: "fixture", device: device.paid)
        XCTAssertNil(active.activationID)
        XCTAssertNil(active.limit)
        XCTAssertEqual(wire.calls.map { $0.0.lastPathComponent }, ["activate", "validate"])
    }

    func testMissingLimitOrActivationNeverImpliesUnlimited() async throws {
        var incomplete = grant
        incomplete.removeValue(forKey: "limit_activations")
        for response in [grant, incomplete, ["status":"granted"], [:]] {
            try wire.queue(403, ["detail":"License key does not require activation"])
            try wire.queue(200, response)
            do { _ = try await client.activate(key: "fixture", device: device.paid); XCTFail("Unexpected access") }
            catch {}
        }
    }

    func testWrongOrganizationOrKeyRevocationAndExpirationDenied() async throws {
        for (name, value) in [("organization_id","other"), ("key","other"), ("status","revoked"),
                              ("status","disabled"), ("expires_at","broken"), ("expires_at","2026-01-01T00:00:00.000000Z")] {
            var nested = grant
            nested[name] = value
            var reply = limited
            reply["license_key"] = nested
            try wire.queue(200, reply)
            do { _ = try await client.activate(key: "fixture", device: device.paid); XCTFail("Unexpected access") }
            catch {}
        }
    }

    func testUnknownGrantStatusCannotUnlockOrSignalARevocation() async throws {
        var unknown = grant
        unknown["status"] = "indeterminate"
        var reply = limited
        reply["license_key"] = unknown
        try wire.queue(200, reply)
        do { _ = try await client.activate(key: "fixture", device: device.paid); XCTFail() }
        catch { XCTAssertEqual(error as? LicenseError, .unverified) }
    }

    func testBadActivationBindingAndServerFailure() async throws {
        var wrong = limited
        wrong["license_key_id"] = "other"
        try wire.queue(200, wrong)
        do { _ = try await client.activate(key: "fixture", device: device.paid); XCTFail() }
        catch { XCTAssertEqual(error as? LicenseError, .unverified) }
        var check = grant
        check["activation"] = ["id":"other", "license_key_id":"license"]
        try wire.queue(200, check)
        do { _ = try await client.validate(SavedActivation(key:"fixture", id:"seat"), device: device.paid); XCTFail() }
        catch { XCTAssertEqual(error as? LicenseError, .unverified) }
        wire.responses.append((404, Data("<html>not found</html>".utf8)))
        do { _ = try await client.validate(SavedActivation(key:"fixture", id:"seat"), device: device.paid); XCTFail() }
        catch { XCTAssertEqual(error as? LicenseError, .unavailable) }
    }

    func testRejectedAndRateLimitedNeverEchoPrivateResponses() async throws {
        for (code, expected) in [(403,LicenseError.limit), (429,.rateLimited), (500,.unavailable), (404,.unavailable)] {
            try wire.queue(code, ["detail":"Activation limit reached for private-data"])
            do { _ = try await client.activate(key:"fixture", device: device.paid); XCTFail() }
            catch {
                XCTAssertEqual(error as? LicenseError, expected)
                XCTAssertFalse(error.localizedDescription.contains("private-data"))
            }
        }
    }

    func testVersionRoutingDistinguishesLicenseDenials() throws {
        func check(_ message: String, requested: String? = "2026-10", served: String? = nil, status: Int = 404) throws {
            let data = try JSONSerialization.data(withJSONObject: ["detail": message])
            try PrivateLicenseTransport.checkRoute(status: status, requested: requested, served: served, data: data)
        }
        XCTAssertThrowsError(try check("Unknown API version"))
        XCTAssertThrowsError(try check("Not Found"))
        XCTAssertNoThrow(try check("Not Found", served: "2026-10"))
        XCTAssertNoThrow(try check("Not Found", requested: nil))
        let denial = try JSONSerialization.data(withJSONObject: ["error":"ResourceNotFound", "detail":"Not Found"])
        XCTAssertNoThrow(try PrivateLicenseTransport.checkRoute(status: 404, requested: "2026-10",
                                                                served: nil, data: denial))
        XCTAssertNoThrow(try check("License key is no longer active."))
        XCTAssertNoThrow(try check("Activation not found"))
        XCTAssertNoThrow(try check("Not Found", status: 403))
        XCTAssertNoThrow(try check("Not Found", status: 500))
    }

    func testRetiredVersionUsesCurrentOnceAndStillRequiresGrant() async throws {
        wire.missingVersion = true
        var check = grant
        check["activation"] = ["id":"seat", "license_key_id":"license"]
        try wire.queue(200, check)
        let saved = SavedActivation(key: "fixture", id: "seat", usesConditions: true)
        let active = try await client.validate(saved, device: device.paid)
        XCTAssertEqual(active.activationID, "seat")
        XCTAssertEqual(wire.calls.count, 2)
        XCTAssertEqual(wire.calls.first?.2, "2026-10")
        XCTAssertNil(wire.calls.last?.2)
        XCTAssertEqual(wire.calls[0].0, wire.calls[1].0)
        XCTAssertEqual(NSDictionary(dictionary: wire.calls[0].1), NSDictionary(dictionary: wire.calls[1].1))
        try wire.queue(404, ["detail":"License key is no longer active."])
        do { _ = try await client.validate(saved, device: device.paid); XCTFail() }
        catch { XCTAssertEqual(error as? LicenseError, .inactive) }
        XCTAssertEqual(wire.calls.count, 4)
        try wire.queue(404, ["detail":"API version unavailable"])
        do { _ = try await client.validate(saved, device: device.paid); XCTFail() }
        catch { XCTAssertEqual(error as? LicenseError, .unavailable) }
        XCTAssertEqual(wire.calls.count, 6)
    }

    func testCurrentPolarErrorsRequireAnExplicitLicenseDecision() async throws {
        let examples: [(Int, [String: String], LicenseError)] = [
            (404, ["detail":"Not Found"], .unavailable),
            (404, ["detail":"Service unavailable"], .unavailable),
            (404, ["detail":"Not found", "error":"ResourceNotFound"], .notFound),
            (404, ["detail":"Activation not found"], .notFound),
            (404, ["detail":"License key does not match required conditions"], .inactive),
            (404, ["detail":"License key does not match given benefit."], .wrongProduct),
            (404, ["detail":"License key has expired."], .inactive),
            (403, ["detail":"License key is no longer active. This license key can not be activated."], .inactive),
            (403, ["detail":"License key activation limit already reached"], .limit),
            (403, ["detail":"API version expired"], .unavailable)
        ]
        for (status, body, expected) in examples {
            try wire.queue(status, body)
            do { _ = try await client.activate(key: "fixture", device: device.paid); XCTFail() }
            catch { XCTAssertEqual(error as? LicenseError, expected) }
        }
        XCTAssertEqual(wire.calls.count, examples.count)
    }

    func testCurrentUnlimitedReplyStillRequiresACompleteGrant() async throws {
        let detail = "This license key does not support activations. Use the /validate endpoint instead to check license validity."
        try wire.queue(403, ["detail": detail])
        try wire.queue(200, grant)
        do { _ = try await client.activate(key: "fixture", device: device.paid); XCTFail() }
        catch { XCTAssertEqual(error as? LicenseError, .unverified) }
        var unlimited = grant
        unlimited["limit_activations"] = NSNull()
        try wire.queue(403, ["detail": detail])
        try wire.queue(200, unlimited)
        let paid = try await client.activate(key: "fixture", device: device.paid)
        XCTAssertNil(paid.limit)
        XCTAssertNil(paid.activationID)
        XCTAssertEqual(wire.calls.map { $0.0.lastPathComponent }, ["activate", "validate", "activate", "validate"])
    }

    func testTrialSendsOnlyItsOwnPseudonymNonceAndOptionalLegacyStart() async throws {
        let client = TrialService(publicKey: Data(repeating: 1, count: 32), transport: wire)
        for prior: Int64? in [nil, 1900000000] {
            try wire.queue(200, ["payload":"", "signature":""])
            _ = try await client.request(device: device.trial, nonce: "n", priorStart: prior)
            let call = try XCTUnwrap(wire.calls.last)
            XCTAssertEqual(call.0.absoluteString, "https://embertype.com/api/v1/trial")
            XCTAssertEqual(Set(call.1.keys), prior == nil ? ["device","nonce"] : ["device","nonce","prior_start"])
            XCTAssertEqual(call.1["device"] as? String, device.trial)
            XCTAssertNil(call.2)
            XCTAssertNotEqual(device.trial, device.paid)
        }
    }

    func testNoTrialRequestWithMissingPublicKey() async throws {
        let client = TrialService(publicKey: Data(), transport: wire)
        do { _ = try await client.request(device: device.trial, nonce: "n", priorStart: nil); XCTFail() }
        catch { XCTAssertEqual(error as? LicenseError, .unconfigured) }
        XCTAssertTrue(wire.calls.isEmpty)
    }
}
