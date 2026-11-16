import XCTest
@testable import OpenAsyMacDB
import OpenAsyMacNet

/// End to end with a real database: SQLite always; PostgreSQL, MySQL and MariaDB only when an environment variable is
/// given (tools/db-test.sh starts Docker containers): OA_DB_PG="host:port:user:pass:db", OA_DB_MYSQL, OA_DB_MARIADB.
final class SQLiteIntegrationTests: XCTestCase {
    func testRoundTrip() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("oa-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let s = try await DBEngines.connect(DBConnectConfig(kind: .sqlite, file: url))
        defer { Task { await s.close() } }
        try await Workload.run(s, schema: "main")
    }
}

final class ServerIntegrationTests: XCTestCase {
    func config(_ env: String, _ kind: DBKind) throws -> DBConnectConfig {
        guard let v = ProcessInfo.processInfo.environment[env] else { throw XCTSkip("\(env) not set") }
        let p = v.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        return DBConnectConfig(kind: kind, host: p[0], port: Int(p[1])!, user: p[2], password: p[3], database: p[4])
    }

    func testPostgres() async throws {
        let s = try await DBEngines.connect(try config("OA_DB_PG", .postgres))
        defer { Task { await s.close() } }
        XCTAssertEqual(s.kind, .postgres)
        try await Workload.run(s, schema: "public")
        // Text format: jsonb, numeric and arrays as the server writes them
        let r = try await s.execute("SELECT '{\"a\": 1}'::jsonb, 12.50::numeric, ARRAY[1,2], NULL::text")
        XCTAssertEqual(r.rows[0].map(\.display), ["{\"a\": 1}", "12.50", "{1,2}", "NULL"])
        XCTAssertEqual(r.columns.map(\.type).first, "jsonb")
        // Column names on an empty result too
        let e = try await s.execute("SELECT 1 AS x WHERE false")
        XCTAssertEqual(e.columns.map(\.name), ["x"])
        // Error message and position
        do { _ = try await s.execute("SELECT nope FROM kv_orders"); XCTFail() } catch let err as DBError {
            XCTAssertEqual(err.code, "42703"); XCTAssertNotNil(err.position)
        }
        try await adminAndExplain(s, schema: "public")
    }

    func testMySQL() async throws {
        let s = try await DBEngines.connect(try config("OA_DB_MYSQL", .mysql))
        defer { Task { await s.close() } }
        XCTAssertEqual(s.kind, .mysql)
        try await Workload.run(s, schema: try await s.dialect.currentSchema(s))
        try await adminAndExplain(s, schema: try await s.dialect.currentSchema(s))
    }

    func testMariaDB() async throws {
        let s = try await DBEngines.connect(try config("OA_DB_MARIADB", .mariadb))
        defer { Task { await s.close() } }
        XCTAssertEqual(s.kind, .mariadb)
        try await Workload.run(s, schema: try await s.dialect.currentSchema(s))
    }

    /// caching_sha2_password (MySQL 8's default) without TLS: full authentication with the server's RSA key
    func testMySQLCachingSha2WithoutTLS() async throws {
        var c = try config("OA_DB_MYSQL_SHA2", .mysql)
        c.tls = .init(mode: .off)
        let s = try await DBEngines.connect(c)
        XCTAssertFalse(s.serverVersion.isEmpty)
        await s.close()
    }

    /// SSH tunnel: OA_DB_SSH="sshhost:sshport:user:pass:dbhost:dbport" (PostgreSQL, by the name the SSH server sees)
    func testPostgresOverSSH() async throws {
        guard let v = ProcessInfo.processInfo.environment["OA_DB_SSH"] else { throw XCTSkip("OA_DB_SSH not set") }
        let p = v.split(separator: ":").map(String.init)
        var c = try config("OA_DB_PG", .postgres)
        c.host = p[4]; c.port = Int(p[5])!
        c.ssh = OASSHConfig(host: p[0], port: Int(p[1])!, user: p[2], auth: .password(p[3]))
        // First connection: fingerprint not confirmed, so it stops
        var fingerprint = ""
        do { _ = try await DBEngines.connect(c); XCTFail("connected without confirmation") } catch OASSHError.unknownHost(let f) { fingerprint = f }
        XCTAssertTrue(fingerprint.hasPrefix("SHA256:"))
        c.sshTrusted = fingerprint
        let s = try await DBEngines.connect(c)
        XCTAssertEqual(s.sshFingerprint, fingerprint)
        let r = try await s.execute("SELECT 41 + 1")
        XCTAssertEqual(r.rows.first?.first?.text, "42")
        await s.close()
        // A changed fingerprint is refused
        c.sshTrusted = "SHA256:baska"
        do { _ = try await DBEngines.connect(c); XCTFail() } catch OASSHError.hostKeyChanged { }
    }

    /// MySQL through an SSH tunnel (a connection over the channel): OA_DB_SSH and OA_DB_MYSQL_VIA_SSH="dbhost:dbport"
    func testMySQLOverSSH() async throws {
        guard let v = ProcessInfo.processInfo.environment["OA_DB_SSH"], let m = ProcessInfo.processInfo.environment["OA_DB_MYSQL_VIA_SSH"] else { throw XCTSkip("OA_DB_SSH not set") }
        let p = v.split(separator: ":").map(String.init), mm = m.split(separator: ":").map(String.init)
        var c = try config("OA_DB_MYSQL", .mysql)
        c.host = mm[0]; c.port = Int(mm[1])!
        c.ssh = OASSHConfig(host: p[0], port: Int(p[1])!, user: p[2], auth: .password(p[3]))
        do { _ = try await DBEngines.connect(c) } catch OASSHError.unknownHost(let f) { c.sshTrusted = f }
        let s = try await DBEngines.connect(c)
        let r = try await s.execute("SELECT 6 * 7")
        XCTAssertEqual(r.rows.first?.first?.text, "42")
        await s.close()
    }

    /// MariaDB ed25519 (client_ed25519) authentication is not in MySQLNIO: the connection must stop with a clear error
    func testMariaDBEd25519Unsupported() async throws {
        let c = try config("OA_DB_MARIADB_ED25519", .mariadb)
        do {
            let s = try await DBEngines.connect(c)
            await s.close()
            XCTFail("ed25519 worked unexpectedly (support may have been added: update this test)")
        } catch {
            XCTAssertFalse("\(error)".isEmpty)
            print("ed25519 error: \(error)")
        }
    }

    func testCancel() async throws {
        let s = try await DBEngines.connect(try config("OA_DB_PG", .postgres))
        defer { Task { await s.close() } }
        let t = Task { try await s.execute("SELECT pg_sleep(10)") }
        try await Task.sleep(nanoseconds: 500_000_000)
        await s.cancel()
        do { _ = try await t.value; XCTFail("did not stop") } catch let e as DBError { XCTAssertEqual(e.code, "57014") }
    }

    func adminAndExplain(_ s: any DBSession, schema: String) async throws {
        let admin = try XCTUnwrap(s.dialect.userAdmin)
        let accounts = try await admin.accounts(s)
        XCTAssertFalse(accounts.isEmpty)
        let plan = try await s.execute(DBExplain.sql(s.dialect, "SELECT * FROM kv_orders WHERE id = 1", analyze: false))
        XCTAssertFalse(DBExplain.parse(s.dialect, plan).isEmpty)
    }
}

/// The same work on every system: create a table, read it (introspection), edit data, change the structure, drop it
enum Workload {
    static func run(_ s: any DBSession, schema: String) async throws {
        let d = s.dialect
        for t in ["kv_items", "kv_orders"] { _ = try? await s.execute(d.dropTable(t)) }
        var orders = DBTable(name: "kv_orders", columns: [
            DBColumn(name: "id", type: d.kind == .sqlite ? "INTEGER" : "integer", nullable: false, autoInc: true),
            DBColumn(name: "status", type: "varchar(20)", nullable: false, default: "'new'"),
            DBColumn(name: "note", type: "text"),
        ], primaryKey: ["id"], indexes: [DBIndex(name: "kv_orders_status_idx", columns: ["status"], unique: false)])
        for sql in d.createTable(orders) { _ = try await s.execute(sql) }
        let items = DBTable(name: "kv_items", columns: [DBColumn(name: "order_id", type: "integer", nullable: false), DBColumn(name: "qty", type: "integer")],
                            foreignKeys: [DBForeignKey(name: "kv_items_order_fk", columns: ["order_id"], refTable: "kv_orders", refColumns: ["id"], onDelete: .cascade)])
        for sql in d.createTable(items) { _ = try await s.execute(sql) }

        // Schema reading
        let objs = try await d.listObjects(s, schema: schema)
        XCTAssertTrue(objs.tables.map(\.name).contains("kv_orders"))
        let read0 = try await d.describe(s, schema: schema, table: "kv_orders")
        let read = try XCTUnwrap(read0)
        XCTAssertEqual(read.columns.map(\.name), ["id", "status", "note"])
        XCTAssertEqual(read.primaryKey, ["id"])
        XCTAssertTrue(read.columns[0].autoInc)
        XCTAssertEqual(read.indexes.map(\.name), ["kv_orders_status_idx"])
        let ri = try await d.describe(s, schema: schema, table: "kv_items")
        let readItems = try XCTUnwrap(ri)
        XCTAssertEqual(readItems.foreignKeys.first?.refTable, "kv_orders")
        XCTAssertEqual(readItems.foreignKeys.first?.onDelete, .cascade)

        // Data editing: insert, update, delete (in a transaction)
        let order = ["id", "status", "note"]
        _ = try await s.execute(d.editSQL(.insert(values: ["status": .text("paid"), "note": .text("O'Brien \\ kapı")]), schema: schema, table: "kv_orders", order: order))
        _ = try await s.execute(d.editSQL(.insert(values: [:]), schema: schema, table: "kv_orders"))
        var r = try await s.execute(d.selectPage(schema: schema, table: "kv_orders", filters: [], sort: ("id", true), limit: 10, offset: 0, withRowIdentity: false))
        XCTAssertEqual(r.rows.count, 2)
        XCTAssertEqual(r.rows[0][2].text, "O'Brien \\ kapı")
        XCTAssertEqual(r.rows[1][1].text, "new")
        let id1 = r.rows[0][0]
        let u = try await s.execute(d.editSQL(.update(key: DBRowKey(columns: ["id"], values: [id1]), set: ["note": .null, "status": .text("shipped")]), schema: schema, table: "kv_orders", order: order))
        XCTAssertEqual(u.affected, 1)
        r = try await s.execute(d.selectPage(schema: schema, table: "kv_orders", filters: [DBFilter(column: "note", op: .isNull)], sort: nil, limit: 10, offset: 0, withRowIdentity: false))
        XCTAssertEqual(r.rows.count, 2)
        r = try await s.execute(d.selectPage(schema: schema, table: "kv_orders", filters: [DBFilter(column: "status", op: .contains, value: "ship")], sort: nil, limit: 10, offset: 0, withRowIdentity: false))
        XCTAssertEqual(r.rows.count, 1)
        let del = try await s.execute(d.editSQL(.delete(key: DBRowKey(columns: ["id"], values: [id1])), schema: schema, table: "kv_orders"))
        XCTAssertEqual(del.affected, 1)

        // Transaction: roll back
        _ = try await s.execute(d.kind == .mysql || d.kind == .mariadb ? "START TRANSACTION" : "BEGIN")
        _ = try await s.execute(d.editSQL(.insert(values: ["status": .text("tx")]), schema: schema, table: "kv_orders"))
        _ = try await s.execute("ROLLBACK")
        let cnt = try await s.strings(d.countSQL(schema: schema, table: "kv_orders", filters: []))
        XCTAssertEqual(cnt.first, "1")

        // Structure change: add a column, change a type, rename
        orders = read
        var to = orders
        to.columns[1].type = "varchar(40)"
        to.columns[2].name = "remark"
        to.columns.append(DBColumn(name: "qty", type: "integer"))
        let alter = d.alterTable(from: orders, to: to)
        XCTAssertFalse(alter.isEmpty)
        for sql in d.transactionalDDL ? d.wrap(alter) : alter where !sql.hasPrefix("PRAGMA foreign_keys") || d.kind == .sqlite { _ = try await s.execute(sql) }
        let after0 = try await d.describe(s, schema: schema, table: "kv_orders")
        let after = try XCTUnwrap(after0)
        XCTAssertEqual(after.columns.map(\.name), ["id", "status", "remark", "qty"])
        XCTAssertEqual(d.normType(after.columns[1].type), d.normType("varchar(40)"))
        // Diff: the same state gives no changes
        XCTAssertTrue(DBDiff.compare(d, source: DBIntrospected(tables: [after]), target: DBIntrospected(tables: [after])).isEmpty)

        let create = try await d.createSQL(s, schema: schema, table: "kv_orders")
        XCTAssertTrue(create.contains("kv_orders"))
        // Tables are left (later checks use them); the next run drops them first
    }
}
