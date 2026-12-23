import XCTest
@testable import ETHarness

final class LicenseRulesTests: XCTestCase {
    func testSha256MatchesKnownVector() {
        XCTAssertEqual(LicenseRules.sha256("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    // Keys in the pre-1.1.1 format, which was published in the public source.
    func testOldFormatMasterKeysNoLongerUnlock() {
        for key in ["EMBER-MASTER-TEST", "EMBER-MASTER-BETA999", "ember-master-sample", " EMBER-MASTER-X\n"] {
            XCTAssertFalse(LicenseRules.isMasterKey(key), key)
            XCTAssertTrue(LicenseRules.isRetiredMasterKey(storedKey: key, activationId: "master-key-activation"), key)
            XCTAssertTrue(LicenseRules.isRetiredMasterKey(storedKey: key, activationId: nil), key)
        }
    }

    func testPolarKeysAreNeverTreatedAsMasterKeys() {
        let polarKey = "ET-3F2A1B4C-5D6E-4F70-8A9B-0C1D2E3F4A5B"
        XCTAssertFalse(LicenseRules.isMasterKey(polarKey))
        XCTAssertFalse(LicenseRules.isRetiredMasterKey(storedKey: polarKey, activationId: "6f1c2d3e-4b5a-4c6d-8e7f-9a0b1c2d3e4f"))
        XCTAssertFalse(LicenseRules.isRetiredMasterKey(storedKey: polarKey, activationId: nil))
    }

    func testInvalidAndEmptyInputsCannotActivate() {
        for input in ["", " ", "invalid-test-key", "TEST-0000-0000"] {
            XCTAssertFalse(LicenseRules.isMasterKey(input))
        }
    }

    func testPastedWhitespaceIsTrimmedButCaseAndDashesKept() {
        XCTAssertEqual(LicenseRules.cleaned("  ET-abC-123 \n"), "ET-abC-123")
    }

    func testRevalidationSchedule() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(LicenseRules.isRevalidationDue(lastChecked: nil, now: now))
        XCTAssertFalse(LicenseRules.isRevalidationDue(lastChecked: now.addingTimeInterval(-2 * 86_400), now: now))
        XCTAssertTrue(LicenseRules.isRevalidationDue(lastChecked: now.addingTimeInterval(-3 * 86_400), now: now))
        // A check dated in the future (clock moved back) doesn't postpone the next one.
        XCTAssertTrue(LicenseRules.isRevalidationDue(lastChecked: now.addingTimeInterval(86_400), now: now))
    }
}
