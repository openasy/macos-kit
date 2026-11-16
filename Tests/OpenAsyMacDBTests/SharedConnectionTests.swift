import XCTest
import OpenAsyMacData
@testable import OpenAsyMacDB

/// Shared connection store (Database Client and Schema): round trip, forward compatibility, concurrent writes,
/// notification, bookmarks
final class SharedConnectionTests: XCTestCase {
    var dir: URL!

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("conns-\(UUID())", isDirectory: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func sample(_ name: String = "Production") -> OADBConnection {
        var c = OADBConnection()
        c.name = name; c.kind = .mysql; c.host = "db.example.com"; c.port = 3306; c.user = "ayşe"; c.tag = .production
        c.tls = .verify; c.caName = "ca.pem"; c.sshEnabled = true; c.sshHost = "bastion"; c.sshAuth = .password
        c.lastUsed = Date(timeIntervalSince1970: 1_800_000_000)
        return c
    }

    func testRoundTripBetweenTwoApps() throws {
        let client = OADBConnectionStore(directory: dir, app: "database-client", notifyName: nil)
        let schema = OADBConnectionStore(directory: dir, app: "schema", notifyName: nil)
        XCTAssertEqual(client.load(), [])
        let c = sample()
        try client.upsert(c)
        XCTAssertEqual(schema.load(), [c])

        var edited = c
        edited.defaultSchema = "public"
        try schema.upsert(edited)
        XCTAssertEqual(client.load().first?.defaultSchema, "public")

        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: client.url)) as! [String: Any]
        XCTAssertEqual(json["format"] as? String, "openasy-db-connections")
        XCTAssertEqual(json["version"] as? Int, 1)
        XCTAssertEqual(json["updatedBy"] as? String, "schema")
        let rec = (json["connections"] as! [[String: Any]])[0]
        XCTAssertEqual(rec["lastUsed"] as? String, "2027-01-15T08:00:00Z")
        XCTAssertNil(rec["fileBookmark"], "a bookmark never enters the shared file")

        try client.remove(c.id)
        XCTAssertEqual(schema.load(), [])
    }

    /// A field a newer version added and a value this version does not know: read, and the field is not lost when the
    /// record changes
    func testUnknownFieldsSurviveAndMissingFieldsDefault() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let raw = """
        {"format":"openasy-db-connections","version":1,"connections":[
          {"id":"a1","name":"Local","kind":"cockroach","tag":"staging","color":"#ff0000","schema":{"migrations":"db/migrations"}}
        ]}
        """
        let store = OADBConnectionStore(directory: dir, app: "database-client", notifyName: nil)
        try Data(raw.utf8).write(to: store.url)
        var c = try XCTUnwrap(store.load().first)
        XCTAssertEqual(c.kind, .postgres)       // unknown system, so the default
        XCTAssertEqual(c.tag, .none)
        XCTAssertEqual(c.port, 5432)            // missing field, so the default
        XCTAssertEqual(c.extra["color"], .string("#ff0000"))
        c.name = "Local 2"
        try store.upsert(c)
        let rec = ((try JSONSerialization.jsonObject(with: Data(contentsOf: store.url)) as! [String: Any])["connections"] as! [[String: Any]])[0]
        XCTAssertEqual(rec["name"] as? String, "Local 2")
        XCTAssertEqual(rec["color"] as? String, "#ff0000")
        XCTAssertEqual((rec["schema"] as? [String: Any])?["migrations"] as? String, "db/migrations")
    }

    func testNewerSchemaIsReadOnly() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = OADBConnectionStore(directory: dir, app: "database-client", notifyName: nil)
        let raw = Data(#"{"format":"openasy-db-connections","version":2,"connections":[{"id":"x","name":"Future"}]}"#.utf8)
        try raw.write(to: store.url)
        XCTAssertEqual(store.load().map(\.name), ["Future"])
        XCTAssertTrue(store.isReadOnly)
        XCTAssertThrowsError(try store.upsert(sample()))
        XCTAssertEqual(try Data(contentsOf: store.url), raw, "a newer version's file is not changed")
    }

    func testCorruptFileIsKeptAside() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = OADBConnectionStore(directory: dir, app: "database-client", notifyName: nil)
        try Data("{bozuk".utf8).write(to: store.url)
        XCTAssertEqual(store.load(), [])
        try store.upsert(sample())
        XCTAssertEqual(store.load().count, 1)
        let aside = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasPrefix("connections.corrupt-") }
        XCTAssertEqual(aside.count, 1)
    }

    /// Two "apps" (two stores, separate threads) write at once: no record is lost
    func testConcurrentWritesDoNotLoseRecords() throws {
        let a = OADBConnectionStore(directory: dir, app: "database-client", notifyName: nil)
        let b = OADBConnectionStore(directory: dir, app: "schema", notifyName: nil)
        let n = 40
        DispatchQueue.concurrentPerform(iterations: n * 2) { i in
            var c = OADBConnection()
            c.id = "c\(i)"
            c.name = "Connection \(i)"
            do { try (i % 2 == 0 ? a : b).upsert(c) } catch { XCTFail("\(error)") }
        }
        // Both sides change the same record in turn: the last write stays, the other records are kept
        DispatchQueue.concurrentPerform(iterations: 20) { i in
            do {
                try (i % 2 == 0 ? a : b).update { list in
                    if let j = list.firstIndex(where: { $0.id == "c0" }) { list[j].port += 1 }
                }
            } catch { XCTFail("\(error)") }
        }
        let all = a.load()
        XCTAssertEqual(all.count, n * 2)
        XCTAssertEqual(Set(all.map(\.id)).count, n * 2)
        XCTAssertEqual(all.first { $0.id == "c0" }?.port, 5432 + 20)
    }

    /// Darwin notifications cross processes; here they are tested with two stores in one process
    func testChangeNotification() throws {
        let name = "test.openasy.\(UUID().uuidString).connections"
        let a = OADBConnectionStore(directory: dir, app: "database-client", notifyName: name)
        let b = OADBConnectionStore(directory: dir, app: "schema", notifyName: name)
        let got = expectation(description: "change notification")
        got.assertForOverFulfill = false
        a.observe { got.fulfill() }
        try b.upsert(sample())
        wait(for: [got], timeout: 3)
        XCTAssertEqual(a.load().count, 1)
    }

    func testNoWriteWhenNothingChanged() throws {
        let s = OADBConnectionStore(directory: dir, app: "database-client", notifyName: nil)
        try s.upsert(sample())
        let before = try FileManager.default.attributesOfItem(atPath: s.url.path)[.modificationDate] as? Date
        Thread.sleep(forTimeInterval: 0.05)
        try s.update { _ in }
        let after = try FileManager.default.attributesOfItem(atPath: s.url.path)[.modificationDate] as? Date
        XCTAssertEqual(before, after)
    }

    func testBookmarksArePerAppAndPrunable() {
        let url = dir.appendingPathComponent("connection-bookmarks.json")
        let bm = OADBConnectionBookmarks(url: url)
        bm.set("a", .file, Data([1, 2]))
        bm.set("a", .sshKey, Data([3]))
        bm.set("b", .ca, Data([4]))
        let again = OADBConnectionBookmarks(url: url)
        XCTAssertEqual(again.get("a", .file), Data([1, 2]))
        XCTAssertEqual(again.all("a").count, 2)
        again.set("a", .sshKey, nil)
        XCTAssertEqual(again.all("a").keys.sorted { $0.rawValue < $1.rawValue }, [.file])
        again.prune(keeping: ["a"])
        XCTAssertNil(OADBConnectionBookmarks(url: url).get("b", .ca))
        again.remove("a")
        XCTAssertTrue(OADBConnectionBookmarks(url: url).all("a").isEmpty)
    }

    func testAppGroupFallsBackWithoutEntitlement() {
        // The test process is not sandboxed and has no group entitlement: the store falls back to the given folder,
        // without notifications
        let s = OADBConnectionStore.appGroup("47QC6LXXDZ.com.openasy.db", app: "database-client", fallback: dir)
        XCTAssertFalse(s.isShared)
        XCTAssertEqual(s.url.deletingLastPathComponent().standardizedFileURL, dir.standardizedFileURL)
        XCTAssertEqual(OADBConnectionStore.notifyName("G"), "G.connections")
    }
}
