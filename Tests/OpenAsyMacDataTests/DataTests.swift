import XCTest
@testable import OpenAsyMacData

final class DataTests: XCTestCase {
    struct Payload: Codable, Equatable { var names: [String]; var n: Int }

    func testZipRoundTripAndCRC() throws {
        let z = OAMacZip.write(entries: [("a.txt", Data("merhaba".utf8)), ("b.json", Data("{}".utf8))])
        XCTAssertEqual(try OAMacZip.read(z, entry: "a.txt"), Data("merhaba".utf8))
        XCTAssertEqual(OAMacZip.crc32(Data("123456789".utf8)), 0xCBF43926)
        XCTAssertThrowsError(try OAMacZip.read(z, entry: "missing"))
        XCTAssertThrowsError(try OAMacZip.read(Data("x".utf8), entry: "a"))
    }

    func testBackupEnvelope() throws {
        let c = OAMacBackup<Payload>(product: "database-client")
        let zip = try c.encode(Payload(names: ["ş", "ğ"], n: 2), appVersion: "2.0.0", date: Date(timeIntervalSince1970: 1))
        let json = String(decoding: try OAMacZip.read(zip, entry: "backup.json"), as: UTF8.self)
        XCTAssertTrue(json.contains("\"format\":\"database-client-backup\""))
        XCTAssertTrue(json.contains("\"createdAt\":1000"))
        XCTAssertEqual(try c.decode(zip).data, Payload(names: ["ş", "ğ"], n: 2))
        XCTAssertThrowsError(try OAMacBackup<Payload>(product: "schema").decode(zip))
        XCTAssertTrue(c.fileName(prefix: "OpenAsy Database Client backup").hasSuffix(".database-client-backup"))
    }

    func testJsonStore() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("kit-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let s = OAMacJsonStore<Payload>(url: url)
        XCTAssertNil(s.load())
        s.save(Payload(names: [], n: 3))
        XCTAssertEqual(s.load()?.n, 3)
    }

    func testCoordinatedFileModify() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("kit-\(UUID())/c.txt")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let f = OAMacCoordinatedFile(url: url)
        XCTAssertNil(try f.read())
        DispatchQueue.concurrentPerform(iterations: 50) { _ in
            do {
                try OAMacCoordinatedFile(url: url).modify { d in
                    let n = d.flatMap { Int(String(decoding: $0, as: UTF8.self)) } ?? 0
                    return Data(String(n + 1).utf8)
                }
            } catch { XCTFail("\(error)") }
        }
        XCTAssertEqual(try f.read().map { String(decoding: $0, as: UTF8.self) }, "50")
        XCTAssertFalse(try f.modify { _ in nil }, "nil: the file is left alone")
    }

    func testJSONValueRoundTrip() throws {
        let raw = #"{"a":[1,2.5,"x",true,null,{"b":false}]}"#
        let v = try JSONDecoder().decode([String: OAJSON].self, from: Data(raw.utf8))
        XCTAssertEqual(v["a"], .array([.number(1), .number(2.5), .string("x"), .bool(true), .null, .object(["b": .bool(false)])]))
        XCTAssertEqual(try JSONDecoder().decode([String: OAJSON].self, from: JSONEncoder().encode(v)), v)
    }

    func testAppGroupNeedsEntitlement() {
        // The test process carries no group entitlement: no container is given (macOS returns a path in an unentitled
        // process too; the kit checks the entitlement first)
        XCTAssertFalse(OAMacAppGroup.isEntitled("47QC6LXXDZ.com.openasy.db"))
        XCTAssertNil(OAMacAppGroup.containerURL("47QC6LXXDZ.com.openasy.db"))
        XCTAssertNil(OAMacAppGroup.fromInfo("OADBAppGroupYok"))
    }
}
