import XCTest
import NIOSSL
@testable import OpenAsyMacNet

final class NetTests: XCTestCase {
    func testKnownHosts() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("kh-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let k = OAKnownHosts(url: url)
        XCTAssertNil(k.fingerprint(host: "Bastion", port: 22))
        k.trust(host: "Bastion", port: 22, fingerprint: "SHA256:abc")
        XCTAssertEqual(OAKnownHosts(url: url).fingerprint(host: "bastion", port: 22), "SHA256:abc")
        k.forget(host: "bastion", port: 22)
        XCTAssertNil(k.fingerprint(host: "bastion", port: 22))
    }

    func testTLSModes() throws {
        XCTAssertNil(try OATLSConfig(mode: .off).nio())
        XCTAssertEqual(try OATLSConfig(mode: .require).nio()?.certificateVerification, CertificateVerification.none)
        XCTAssertEqual(try OATLSConfig(mode: .verify).nio()?.certificateVerification, .fullVerification)
    }

    func testKeyParsingRejectsGarbage() {
        XCTAssertThrowsError(try OASSHTunnel.authMethod(OASSHConfig(host: "h", user: "u", auth: .key(Data("not a key".utf8), passphrase: nil))))
    }

    /// Shared access group: the query goes to the data protection keychain and the group; without the entitlement the
    /// group is not used
    func testKeychainAccessGroupQuery() {
        let shared = OAKeychain(service: "com.openasy.db", accessGroup: "47QC6LXXDZ.com.openasy.db", entitled: true)
        let q = shared.base("conn:x:db")
        XCTAssertEqual(q[kSecAttrAccessGroup as String] as? String, "47QC6LXXDZ.com.openasy.db")
        XCTAssertEqual(q[kSecUseDataProtectionKeychain as String] as? Bool, true)
        XCTAssertEqual(q[kSecAttrSynchronizable as String] as? Bool, false)
        XCTAssertTrue(shared.isShared)

        // The test process has no entitlement: the public initializer drops the group (otherwise -34018
        // errSecMissingEntitlement)
        let plain = OAKeychain(service: "com.openasy.db", accessGroup: "47QC6LXXDZ.com.openasy.db")
        XCTAssertFalse(plain.isShared)
        XCTAssertNil(plain.base("a")[kSecAttrAccessGroup as String])
        XCTAssertNil(plain.base("a")[kSecUseDataProtectionKeychain as String])
        XCTAssertTrue(OAKeychain.entitledGroups.isEmpty)

        // A group forced in an unentitled process: the write fails, nothing crashes
        XCTAssertFalse(shared.set("x", for: "conn:test:\(UUID())"))
    }

    /// Round trip without a group (login keychain) and moving from an old service
    func testKeychainRoundTripAndMove() {
        let account = "conn:test-\(UUID()):db"
        let old = OAKeychain(service: "com.openasy.kittest.old")
        let new = OAKeychain(service: "com.openasy.kittest.new")
        defer { old.delete(account); new.delete(account) }
        XCTAssertTrue(old.set("gizli", for: account))
        XCTAssertEqual(old.get(account), "gizli")
        XCTAssertTrue(new.move(account, from: old))
        XCTAssertEqual(new.get(account), "gizli")
        XCTAssertNil(old.get(account))
        XCTAssertTrue(new.move(account, from: old), "succeeds when there is nothing to move")
        XCTAssertTrue(new.set(nil, for: account))
        XCTAssertFalse(new.has(account))
    }
}
