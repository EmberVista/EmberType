import Foundation
import CryptoKit
import Darwin

/// Wall time for comparison with the signed expiry. Continuous time includes
/// sleep, and is comparable between processes in the same macOS boot session.
struct TrialClock: Codable, Equatable {
    let wall: Double
    let continuous: Double
    let boot: String

    static func now() -> Self {
        var scale = mach_timebase_info_data_t()
        mach_timebase_info(&scale)
        let ticks = Double(mach_continuous_time()) * Double(scale.numer) / Double(scale.denom)
        return Self(wall: Date().timeIntervalSince1970, continuous: ticks / 1e9, boot: bootID)
    }

    private static let bootID: String = {
        var buf = [CChar](repeating: 0, count: 64)
        var length = buf.count
        guard sysctlbyname("kern.bootsessionuuid", &buf, &length, nil, 0) == 0 else {
            // Keep monotonic checks within this process if the OS withholds a boot ID.
            return UUID().uuidString
        }
        return String(cString: buf)
    }()
}

struct TrialReceipt: Codable, Equatable {
    let payload: Data
    let signature: Data

    struct Claims: Decodable {
        let version: Int
        let device, nonce: String
        let started, issued, expires: Int64
    }

    func verified(publicKey: Data, device: String, nonce: String? = nil) throws -> Claims {
        guard payload.count <= 1024, signature.count == 64,
              let verifier = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey),
              verifier.isValidSignature(signature, for: payload),
              let claims = try? JSONDecoder().decode(Claims.self, from: payload),
              claims.version == 1, claims.device == device,
              nonce == nil || nonce == claims.nonce,
              claims.started >= 0, claims.started <= claims.issued, claims.issued < 1 << 53,
              claims.expires == claims.started + TrialPass.duration else {
            throw LicenseError.unverified
        }
        return claims
    }
}

/// Only a server-signed, Mac-bound receipt can admit a trial. Local bookkeeping
/// can reduce remaining time or require a fresh signature, never add time.
struct TrialPass: Codable, Equatable {
    static let duration: Int64 = 7 * 86400
    let receipt: TrialReceipt
    private(set) var last: TrialClock
    private(set) var serverTime: Double
    private(set) var needsVerification = false

    init(receipt: TrialReceipt, claims: TrialReceipt.Claims, now: TrialClock) throws {
        guard abs(Double(claims.issued) - now.wall) <= 300 else { throw LicenseError.clock }
        self.receipt = receipt
        last = now
        serverTime = Double(claims.issued)
    }

    enum Status: Equatable {
        case active(days: Int, until: Date)
        case checkTime
        case ended
    }

    mutating func status(now: TrialClock, claims: TrialReceipt.Claims) -> Status {
        if serverTime >= Double(claims.expires) { return .ended }
        if needsVerification { return .checkTime }
        let wallStep = now.wall - last.wall
        let sameBoot = now.boot == last.boot
        // After a restart, the current uptime is a lower bound on elapsed
        // time. Within the same boot it is an independent clock for all seven
        // days, including sleep and time when EmberType was closed.
        let elapsed = sameBoot ? now.continuous - last.continuous : now.continuous
        // Remember an anomaly even if the user later restores the wall clock.
        guard wallStep >= (sameBoot ? -30 : 0), elapsed >= 0, wallStep >= elapsed - 330,
              !sameBoot || wallStep <= elapsed + 330,
              serverTime >= Double(claims.issued),
              now.wall >= serverTime + elapsed - 330,
              !sameBoot || now.wall <= serverTime + elapsed + 330 else {
            needsVerification = true
            return .checkTime
        }
        // Never accrue extra time from a series of small wall-clock changes.
        // An accidental forward jump should ask for a check, not irreversibly
        // expire a valid trial.
        serverTime += sameBoot ? elapsed : max(elapsed, wallStep)
        last = now
        let remaining = Double(claims.expires) - serverTime
        guard remaining > 0 else { return .ended }
        return .active(days: Int(ceil(remaining / 86400)), until: Date(timeIntervalSince1970: now.wall + remaining))
    }
}

protocol TrialIssuing {
    var publicKey: Data { get }
    func request(device: String, nonce: String, priorStart: Int64?) async throws -> TrialReceipt
}
