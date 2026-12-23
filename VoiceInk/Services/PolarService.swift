import Foundation

struct PaidLicense: Codable, Equatable {
    let key: String
    let activationID: String?
    let limit: Int?
    let device: String
    let usesConditions: Bool
    let expiresAt: Date?
    var checkedAt: Date

    var isGrant: Bool { activationID == LicenseRules.masterKeyActivationId }

    func valid(on mac: String, now: Date) -> Bool {
        guard mac == device, !key.isEmpty, expiresAt.map({ now < $0 }) ?? true else { return false }
        if isGrant { return LicenseRules.isMasterKey(key) }
        if let limit { return limit > 0 && activationID?.isEmpty == false }
        return activationID == nil
    }
}

struct SavedActivation: Codable, Equatable {
    let key: String
    let id: String?
    var usesConditions = false
}

protocol LicenseProvider {
    func activate(key: String, device: String) async throws -> PaidLicense
    func validate(_ saved: SavedActivation, device: String) async throws -> PaidLicense
    func deactivate(_ paid: PaidLicense) async throws
}

/// Polar's customer portal endpoints use the customer's key. No access token
/// or customer name is needed. Never log response bodies, including errors.
struct PolarService: LicenseProvider {
    let organizationID: String
    // Explicitly scope purchases in organizations with multiple products.
    // An empty set preserves the original single-product configuration.
    var benefitIDs: Set<String> = []
    var transport: LicenseTransport = PrivateLicenseTransport()
    var now: () -> Date = Date.init

    private struct Activation: Decodable {
        let id: String
        let license_key_id: String
    }

    private struct Grant: Decodable {
        let id, organization_id, key, status: String
        let benefit_id: String?
        let limit_activations: Int?
        let expires_at: String?
        let activation: Activation?

        enum Keys: String, CodingKey {
            case id, organization_id, key, status, benefit_id, limit_activations, expires_at, activation
        }

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: Keys.self)
            id = try fields.decode(String.self, forKey: .id)
            organization_id = try fields.decode(String.self, forKey: .organization_id)
            key = try fields.decode(String.self, forKey: .key)
            status = try fields.decode(String.self, forKey: .status)
            benefit_id = try fields.decodeIfPresent(String.self, forKey: .benefit_id)
            // A missing field is a malformed response, never an unlimited grant.
            limit_activations = try fields.decode(Int?.self, forKey: .limit_activations)
            expires_at = try fields.decode(String?.self, forKey: .expires_at)
            activation = try fields.decodeIfPresent(Activation.self, forKey: .activation)
        }
    }

    private struct Result: Decodable {
        let id, license_key_id: String
        let license_key: Grant
    }

    private func call(_ action: String, key: String, fields: [String: Any]) async throws -> Data {
        guard !organizationID.isEmpty else { throw LicenseError.unconfigured }
        var body = fields
        body["organization_id"] = organizationID
        body["key"] = key
        let url = URL(string: "https://api.polar.sh/v1/customer-portal/license-keys/\(action)")!
        let payload = try JSONSerialization.data(withJSONObject: body)
        let (status, data): (Int, Data)
        do {
            (status, data) = try await transport.post(url: url, body: payload, version: "2026-10")
        } catch LicenseRoutingError.unsupportedVersion {
            // Installed clients can outlive a quarterly API version. Never
            // replay a timeout, rejection, rate limit or known license error.
            (status, data) = try await transport.post(url: url, body: payload, version: nil)
        }
        if status == (action == "deactivate" ? 204 : 200) { return data }
        if status == 429 { throw LicenseError.rateLimited }
        guard (400...499).contains(status),
              let error = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LicenseError.unavailable
        }
        let detail = [error["detail"], error["error"], error["type"]].compactMap { $0 as? String }
            .joined(separator: " ").lowercased()
        // A generic 404 may be an API outage or a missing route. Only an
        // explicit license decision can invalidate a working offline purchase.
        guard !detail.contains("api version"), !detail.contains("polar-version"),
              !detail.contains("route not found") else { throw LicenseError.unavailable }
        if status == 403 || status == 404 {
            if detail.contains("license key does not match given benefit") { throw LicenseError.wrongProduct }
            if detail.contains("license key is no longer active") || detail.contains("license key is not active")
                || detail.contains("license key does not match required conditions")
                || (detail.contains("license") && (detail.contains("revoked") || detail.contains("disabled")
                    || detail.contains("expired"))) {
                throw LicenseError.inactive
            }
        }
        if status == 404 {
            let tags = [error["error"], error["type"]].compactMap { ($0 as? String)?.lowercased() }
            guard tags.contains("resourcenotfound") || tags.contains("resource_not_found")
                || detail.contains("license key not found") || detail.contains("activation not found")
                || detail.contains("license key does not exist") else { throw LicenseError.unavailable }
            throw LicenseError.notFound
        }
        if action == "activate" && (detail.contains("does not require activation")
            || detail.contains("no activation limit") || detail.contains("doesn't require activation")
            || detail.contains("does not support activations") || detail.contains("activations are not enabled")) {
            throw LicenseError.activationNotRequired
        }
        if action == "activate" && (detail.contains("activation limit") || detail.contains("maximum activations")
                                   || detail.contains("activations limit")) {
            throw LicenseError.limit
        }
        if action == "activate" && status == 403 { throw LicenseError.rejected }
        throw LicenseError.unverified
    }

    func activate(key: String, device: String) async throws -> PaidLicense {
        do {
            let data = try await call("activate", key: key, fields: [
                "label": "EmberType • Mac \(device.prefix(6).uppercased())",
                "conditions": ["device_id": device]
            ])
            let result = try JSONDecoder().decode(Result.self, from: data)
            guard result.license_key_id == result.license_key.id,
                  !result.id.isEmpty, result.license_key.limit_activations != nil else {
                throw LicenseError.unverified
            }
            let purchase = try verified(result.license_key, key: key, device: device, activationID: result.id, bound: true)
            guard accepted(result.license_key) else {
                // The seat belongs to a different product in the same organization.
                // Release only the new, positively verified seat we just created.
                try await deactivate(purchase)
                throw LicenseError.wrongProduct
            }
            return purchase
        } catch LicenseError.activationNotRequired {
            // An error string can never unlock Pro. Require a complete, granted
            // and explicitly unlimited response from the validation endpoint.
            return try await validate(SavedActivation(key: key, id: nil), device: device)
        }
    }

    func validate(_ saved: SavedActivation, device: String) async throws -> PaidLicense {
        var fields: [String: Any] = [:]
        if let id = saved.id { fields["activation_id"] = id }
        if benefitIDs.count == 1 { fields["benefit_id"] = benefitIDs.first }
        if saved.usesConditions { fields["conditions"] = ["device_id": device] }
        let data = try await call("validate", key: saved.key, fields: fields)
        let grant = try JSONDecoder().decode(Grant.self, from: data)
        guard grant.activation?.id == saved.id,
              grant.activation.map({ $0.license_key_id == grant.id }) ?? true else {
            throw LicenseError.unverified
        }
        let purchase = try verified(grant, key: saved.key, device: device, activationID: saved.id, bound: saved.usesConditions)
        guard accepted(grant) else { throw LicenseError.wrongProduct }
        return purchase
    }

    private func accepted(_ grant: Grant) -> Bool {
        benefitIDs.isEmpty || grant.benefit_id.map(benefitIDs.contains) == true
    }

    private func verified(_ grant: Grant, key: String, device: String, activationID: String?, bound: Bool) throws -> PaidLicense {
        guard grant.organization_id == organizationID, grant.key == key, !grant.id.isEmpty else {
            throw LicenseError.unverified
        }
        switch grant.status {
        case "granted": break
        case "disabled", "revoked": throw LicenseError.inactive
        default: throw LicenseError.unverified
        }
        var expiration: Date?
        if let string = grant.expires_at {
            let format = ISO8601DateFormatter()
            format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            guard let date = format.date(from: string) ?? ISO8601DateFormatter().date(from: string) else {
                throw LicenseError.unverified
            }
            guard date > now() else { throw LicenseError.inactive }
            expiration = date
        }
        let paid = PaidLicense(key: key, activationID: activationID, limit: grant.limit_activations, device: device,
                               usesConditions: bound, expiresAt: expiration, checkedAt: now())
        guard paid.valid(on: device, now: now()), !paid.isGrant else { throw LicenseError.unverified }
        return paid
    }

    func deactivate(_ paid: PaidLicense) async throws {
        guard let id = paid.activationID, !paid.isGrant else { return }
        _ = try await call("deactivate", key: paid.key, fields: ["activation_id": id])
    }
}

enum LicenseError: Error, LocalizedError {
    case notFound, inactive, rejected, limit, activationNotRequired, rateLimited, wrongProduct
    case unavailable, unverified, storage, device, clock, unconfigured

    var errorDescription: String? {
        switch self {
        case .notFound: return "We couldn’t find that key. If you just paid, wait a minute, refresh your Polar purchase and copy the full key. You don’t need to buy again."
        case .inactive: return "This license is no longer active. Check the purchase in Polar or contact support."
        case .rejected: return "Polar couldn’t activate this Mac. Check the license and available devices in Polar."
        case .limit: return "All your Mac activations are in use. Deactivate a Mac in EmberType and try again. If you no longer have that Mac, contact support."
        case .wrongProduct: return "Choose the license key for EmberType in your Polar purchases."
        case .rateLimited: return "Too many attempts. Wait a minute and try again."
        case .unavailable: return "We couldn’t reach the service. Check your connection and try again."
        case .activationNotRequired, .unverified: return "We couldn’t verify the response. Try again or contact support."
        case .storage: return "Unlock your Mac’s login keychain and try again. Your history is still available."
        case .device: return "We couldn’t identify this Mac. Restart EmberType or contact support."
        case .clock: return "Set Date & Time to automatic in System Settings, then check the trial again."
        case .unconfigured: return "Trial setup isn’t configured in this build. Contact EmberType support."
        }
    }
}
