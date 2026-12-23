import Foundation

struct LicenseRecord: Codable, Equatable {
    var pass: TrialPass?
    var priorStart: Int64?
    var trialEnded = false
    var pending: SavedActivation?
    var paid: PaidLicense?

    mutating func unlock(_ verified: PaidLicense) {
        paid = verified
        pending = nil
        // A refund can only resume time already left on a signed trial.
        // Never issue another seven days or remove an existing expiry.
        if pass == nil { trialEnded = true }
    }

    mutating func endPurchase() {
        paid = nil
        pending = nil
        if pass == nil { trialEnded = true }
    }
}

protocol LicenseStorage {
    func load() throws -> LicenseRecord
    func save(_ record: LicenseRecord) throws
}

struct LicenseDevice {
    let trial: String
    let paid: String

    init(platformID: String) {
        trial = LicenseRules.sha256("com.embervista.EmberType.trial.v1." + platformID)
        paid = LicenseRules.sha256("com.embervista.EmberType.polar.v1." + platformID)
    }
}
