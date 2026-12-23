import Foundation
import IOKit
import Security

/// A single update commits a grant and its activation ID together. Never
/// interpret a locked Keychain, decode error or failed write as a new user.
final class LicenseManager: LicenseStorage {
    static let shared = LicenseManager(service: "com.embervista.EmberType", defaults: .standard)
    private let account = "embertype.license.entitlement.v2"
    private let service: String
    private let defaults: UserDefaults

    init(service: String, defaults: UserDefaults) {
        self.service = service
        self.defaults = defaults
    }

    private func query(_ identifier: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: identifier,
            kSecUseDataProtectionKeychain as String: true,
            kSecAttrSynchronizable as String: false
        ]
    }

    private func read(_ identifier: String) throws -> Data? {
        var search = query(identifier)
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(search as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw LicenseError.storage }
        return data
    }

    func load() throws -> LicenseRecord {
        if let data = try read(account) {
            guard let record = try? JSONDecoder().decode(LicenseRecord.self, from: data) else {
                throw LicenseError.storage
            }
            return record
        }
        return try migrateLegacy()
    }

    func save(_ record: LicenseRecord) throws {
        let data = try JSONEncoder().encode(record)
        var attributes = query(account)
        let changes = [kSecValueData as String: data]
        var status = SecItemUpdate(attributes as CFDictionary, changes as CFDictionary)
        if status == errSecItemNotFound {
            attributes[kSecValueData as String] = data
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(attributes as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw LicenseError.storage }
    }

    private func migrateLegacy() throws -> LicenseRecord {
        func legacy(_ name: String) throws -> String? {
            guard let data = try read("embertype.license." + name) else { return nil }
            guard let value = String(data: data, encoding: .utf8) else { throw LicenseError.storage }
            return value.isEmpty ? nil : value
        }
        var record = LicenseRecord()
        var legacyStart = try legacy("trialStartDate")
        let key = try legacy("key") ?? defaults.string(forKey: "EmberTypeLicense")
        let id = try legacy("activationId") ?? defaults.string(forKey: "EmberTypeActivationId")
        var oldDateKey: String?
        // The old format used a device-specific salt. Avoid even reading a
        // serial on clean installs where no old obfuscated date exists.
        if legacyStart == nil && !defaults.bool(forKey: "LicenseKeychainMigrationCompleted"),
           defaults.dictionaryRepresentation().keys.contains(where: { key in
               guard let bytes = Data(base64Encoded: key) else { return false }
               return String(data: bytes, encoding: .utf8)?.contains("EmberTypeTrialStartDate") == true
           }) {
            let salt = Obfuscator.getDeviceIdentifier()
            let name = Obfuscator.encode("EmberTypeTrialStartDate", salt: salt)
            if let encoded = defaults.string(forKey: name) {
                legacyStart = Obfuscator.decode(encoded, salt: salt)
                oldDateKey = name
            }
        }
        if let legacyStart {
            if let seconds = Double(legacyStart), seconds.isFinite, seconds > 0, seconds < 1e12 {
                record.priorStart = Int64(seconds)
            } else {
                record.trialEnded = true
            }
        }
        if let key, !LicenseRules.cleaned(key).isEmpty {
            record.trialEnded = true
            // Retired local grants never qualify. A saved real Polar seat is
            // always eligible for online verification, independent of prefix.
            if !LicenseRules.isRetiredMasterKey(storedKey: key, activationId: id) ||
                (id?.isEmpty == false && id != LicenseRules.masterKeyActivationId) {
                // A legacy credential is a migration hint. Confirm the Polar
                // entitlement once before granting offline access.
                record.pending = SavedActivation(key: LicenseRules.cleaned(key), id: id)
            }
        }
        // Commit before removing anything. Keep the original start as a floor
        // for downgrade/reinstall, never the old standalone grant.
        try save(record)
        for name in ["key", "activationId"] {
            SecItemDelete(query("embertype.license." + name) as CFDictionary)
        }
        for name in ["EmberTypeLicense", "EmberTypeActivationId", "EmberTypeMasterKeyBackup",
                     "EmberTypeLicenseRequiresActivation", "EmberTypeLicenseLastChecked", "EmberTypeActivationsLimit"] {
            defaults.removeObject(forKey: name)
        }
        if let oldDateKey { defaults.removeObject(forKey: oldDateKey) }
        defaults.set(true, forKey: "LicenseKeychainMigrationCompleted")
        return record
    }

    func hasVerifiedPurchase() -> Bool {
        guard let mac = Self.device, let data = try? read(account),
              let record = try? JSONDecoder().decode(LicenseRecord.self, from: data) else { return false }
        return record.paid?.valid(on: mac.paid, now: Date()) == true
    }

    static let device: LicenseDevice? = {
        let platform = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        guard platform != 0 else { return nil }
        defer { IOObjectRelease(platform) }
        guard let value = IORegistryEntryCreateCFProperty(platform, "IOPlatformUUID" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? String, let uuid = UUID(uuidString: value),
              uuid.uuidString != "00000000-0000-0000-0000-000000000000" else { return nil }
        return LicenseDevice(platformID: uuid.uuidString.lowercased())
    }()
}

extension LicenseViewModel {
    convenience init() {
        let encoded = Bundle.main.object(forInfoDictionaryKey: "EmberTrialPublicKey") as? String ?? ""
        let configured = Bundle.main.object(forInfoDictionaryKey: "EmberPolarBenefits") as? String ?? ""
        let benefits = Set(configured.split(whereSeparator: { $0 == "," || $0.isWhitespace }).map(String.init))
        self.init(storage: LicenseManager.shared, device: LicenseManager.device,
                  issuer: TrialService(publicKey: Data(base64Encoded: encoded) ?? Data()),
                  provider: PolarService(organizationID: Secrets.polarOrganizationId, benefitIDs: benefits))
    }
}
