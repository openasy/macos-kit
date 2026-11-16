import Foundation
import OpenAsyMacNet
import Logging
import NIOCore
import NIOPosix
import NIOSSL
import PostgresNIO
import MySQLNIO
import SQLite3

/// One at a time: a single statement per connection at once (drivers queue too, but state must not get mixed up)
final class AsyncGate: @unchecked Sendable {
    private let lock = NSLock()
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func run<T>(_ op: () async throws -> T) async throws -> T {
        await acquire()
        defer { release() }
        return try await op()
    }

    private func acquire() async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            lock.lock()
            if busy { waiters.append(c); lock.unlock() } else { busy = true; lock.unlock(); c.resume() }
        }
    }

    private func release() {
        lock.lock()
        if waiters.isEmpty { busy = false; lock.unlock() } else { let c = waiters.removeFirst(); lock.unlock(); c.resume() }
    }
}

private let quietLogger: Logger = {
    var l = Logger(label: "com.openasy.db")
    l.logLevel = .critical
    return l
}()

/// A channel to a remote server: plain TCP or the SSH tunnel's channel
func openChannel(_ cfg: DBConnectConfig, tunnel: OASSHTunnel?) async throws -> any Channel {
    if let tunnel { return try await tunnel.channel(to: cfg.host, port: cfg.port) }
    return try await ClientBootstrap(group: MultiThreadedEventLoopGroup.singleton)
        .connectTimeout(.seconds(Int64(cfg.timeout)))
        .channelOption(ChannelOptions.socketOption(.so_keepalive), value: 1)
        .connect(host: cfg.host, port: cfg.port).get()
}

func openTunnel(_ cfg: DBConnectConfig) async throws -> OASSHTunnel? {
    guard let ssh = cfg.ssh else { return nil }
    return try await OASSHTunnel.open(ssh, trusted: cfg.sshTrusted, timeout: .seconds(Int64(cfg.timeout)))
}

// MARK: PostgreSQL + Redshift

public struct PostgresEngine: DBEngine {
    public init() {}
    public var kinds: [DBKind] { [.postgres, .redshift] }

    public func connect(_ cfg: DBConnectConfig) async throws -> any DBSession {
        try await withTimeout(cfg.timeout + 5) {
            let tunnel = try await openTunnel(cfg)
            do {
                let conn = try await Self.open(cfg, tunnel: tunnel)
                let s = PostgresSession(cfg: cfg, conn: conn, tunnel: tunnel)
                try await s.prepare()
                return s
            } catch {
                await tunnel?.close()
                throw PostgresSession.map(error)
            }
        }
    }

    static func open(_ cfg: DBConnectConfig, tunnel: OASSHTunnel?) async throws -> PostgresConnection {
        let tls: PostgresConnection.Configuration.TLS
        if let t = try cfg.tls.nio() { tls = .require(try NIOSSLContext(configuration: t)) } else { tls = .disable }
        let db = cfg.database.isEmpty ? (cfg.kind == .redshift ? "dev" : "postgres") : cfg.database
        var conf: PostgresConnection.Configuration
        var loop = MultiThreadedEventLoopGroup.singleton.next()
        if let tunnel {
            let ch = try await tunnel.channel(to: cfg.host, port: cfg.port)
            loop = ch.eventLoop   // an existing channel is used on its own event loop
            conf = .init(establishedChannel: ch, tls: tls, username: cfg.user, password: cfg.password, database: db)
        } else {
            conf = .init(host: cfg.host, port: cfg.port, username: cfg.user, password: cfg.password, database: db, tls: tls)
        }
        conf.options.connectTimeout = .seconds(Int64(cfg.timeout))
        return try await PostgresConnection.connect(on: loop, configuration: conf, id: Int.random(in: 1...Int.max), logger: quietLogger).get()
    }
}

final class PostgresSession: DBSession, @unchecked Sendable {
    let cfg: DBConnectConfig
    let conn: PostgresConnection
    let tunnel: OASSHTunnel?
    let gate = AsyncGate()
    var kind: DBKind
    var dialect: any SQLDialect
    var serverVersion = ""
    var pid = ""
    var sshFingerprint: String? { tunnel?.fingerprint }

    init(cfg: DBConnectConfig, conn: PostgresConnection, tunnel: OASSHTunnel?) {
        self.cfg = cfg; self.conn = conn; self.tunnel = tunnel
        self.kind = cfg.kind
        self.dialect = DBEngines.dialect(for: cfg.kind)
    }

    func prepare() async throws {
        let v = try await raw("SELECT version()", max: 1).rows.first?.first?.text ?? ""
        if v.localizedCaseInsensitiveContains("redshift") {
            kind = .redshift; dialect = RedshiftDialect()
            serverVersion = v.components(separatedBy: "Redshift ").last?.split(separator: " ").first.map(String.init) ?? ""
        } else {
            serverVersion = try await raw("SHOW server_version", max: 1).rows.first?.first?.text?.split(separator: " ").first.map(String.init) ?? ""
        }
        pid = try await raw("SELECT pg_backend_pid()", max: 1).rows.first?.first?.text ?? ""
        _ = try? await raw("SET application_name = \(dialect.stringLiteral(DBEngines.applicationName))", max: 1)
    }

    func execute(_ sql: String, maxRows: Int) async throws -> DBResult {
        try await gate.run { try await raw(sql, max: maxRows) }
    }

    private func raw(_ sql: String, max: Int) async throws -> DBResult {
        let t0 = Date()
        do {
            let r = try await conn.openAsyTextQuery(sql, maxRows: max, logger: quietLogger)
            let ms = Date().timeIntervalSince(t0) * 1000
            let cols = zip(r.columns, r.typeOIDs).map { DBResultColumn(name: $0, type: PostgresDataType($1).knownSQLName?.lowercased() ?? "") }
            let rows = r.rows.map { $0.map { $0.map(DBValue.text) ?? .null } }
            var affected: Int?
            if cols.isEmpty {
                let words = r.commandTag.split(separator: " ")
                if let last = words.last, let n = Int(last), ["INSERT", "UPDATE", "DELETE", "MERGE", "COPY", "SELECT"].contains(String(words.first ?? "")) { affected = n }
            }
            return DBResult(statement: sql, columns: cols, rows: rows, affected: affected, truncated: r.truncated, ms: ms)
        } catch {
            throw Self.map(error)
        }
    }

    static func map(_ error: Error) -> Error {
        if let e = error as? PSQLError {
            if let info = e.serverInfo, let msg = info[.message] {
                var detail = msg
                if let d = info[.detail] { detail += "\n" + d }
                if let h = info[.hint] { detail += "\n" + h }
                return DBError(detail, code: info[.sqlState], position: info[.position].flatMap { Int($0) })
            }
            return DBError(String(reflecting: e.code).components(separatedBy: ".").last ?? "\(e.code)", code: nil)
        }
        if let e = error as? OASSHError { return e }
        if let e = error as? DBError { return e }
        return DBError(error.localizedDescription == "The operation couldn’t be completed." ? "\(error)" : error.localizedDescription)
    }

    func cancel() async {
        guard !pid.isEmpty else { return }
        let side = try? await PostgresEngine.open(cfg, tunnel: tunnel)
        _ = try? await side?.openAsyTextQuery("SELECT pg_cancel_backend(\(pid))", maxRows: 1, logger: quietLogger)
        try? await side?.close()
    }

    func close() async {
        try? await conn.close()
        await tunnel?.close()
    }
}

// MARK: MySQL + MariaDB

public struct MySQLEngine: DBEngine {
    public init() {}
    public var kinds: [DBKind] { [.mysql, .mariadb] }

    public func connect(_ cfg: DBConnectConfig) async throws -> any DBSession {
        try await withTimeout(cfg.timeout + 5) {
            let tunnel = try await openTunnel(cfg)
            do {
                let conn = try await Self.open(cfg, tunnel: tunnel)
                let s = MySQLSession(cfg: cfg, conn: conn, tunnel: tunnel)
                try await s.prepare()
                return s
            } catch {
                await tunnel?.close()
                throw MySQLSession.map(error)
            }
        }
    }

    static func open(_ cfg: DBConnectConfig, tunnel: OASSHTunnel?) async throws -> MySQLConnection {
        let ch = try await openChannel(cfg, tunnel: tunnel)
        let tls = try cfg.tls.nio()
        return try await MySQLConnection.connect(establishedChannel: ch, username: cfg.user, database: cfg.database,
                                                 password: cfg.password, tlsConfiguration: tls,
                                                 serverHostname: cfg.tls.mode == .verify ? cfg.host : nil, logger: quietLogger).get()
    }
}

final class MySQLSession: DBSession, @unchecked Sendable {
    let cfg: DBConnectConfig
    let conn: MySQLConnection
    let tunnel: OASSHTunnel?
    let gate = AsyncGate()
    var kind: DBKind
    var dialect: any SQLDialect
    var serverVersion = ""
    var connectionID = ""
    var sshFingerprint: String? { tunnel?.fingerprint }

    init(cfg: DBConnectConfig, conn: MySQLConnection, tunnel: OASSHTunnel?) {
        self.cfg = cfg; self.conn = conn; self.tunnel = tunnel
        self.kind = cfg.kind
        self.dialect = MySQLDialect(kind: cfg.kind)
    }

    func prepare() async throws {
        let v = try await raw("SELECT VERSION(), CONNECTION_ID()", max: 1).rows.first
        let ver = v?.first?.text ?? ""
        kind = ver.localizedCaseInsensitiveContains("mariadb") ? .mariadb : .mysql
        dialect = MySQLDialect(kind: kind)
        serverVersion = ver.split(separator: "-").first.map(String.init) ?? ver
        connectionID = v?.dropFirst().first?.text ?? ""
        _ = try? await raw("SET NAMES utf8mb4", max: 1)
    }

    func execute(_ sql: String, maxRows: Int) async throws -> DBResult {
        try await gate.run { try await raw(sql, max: maxRows) }
    }

    static let typeNames: [UInt8: String] = [
        0x00: "decimal", 0x01: "tinyint", 0x02: "smallint", 0x03: "int", 0x04: "float", 0x05: "double", 0x06: "null", 0x07: "timestamp",
        0x08: "bigint", 0x09: "mediumint", 0x0a: "date", 0x0b: "time", 0x0c: "datetime", 0x0d: "year", 0x0f: "varchar", 0x10: "bit",
        0xf5: "json", 0xf6: "decimal", 0xf7: "enum", 0xf8: "set", 0xf9: "tinyblob", 0xfa: "mediumblob", 0xfb: "longblob", 0xfc: "blob",
        0xfd: "varchar", 0xfe: "char", 0xff: "geometry",
    ]

    private func raw(_ sql: String, max: Int) async throws -> DBResult {
        let t0 = Date()
        do {
            let r = try await conn.openAsyTextQuery(sql, maxRows: max)
            let ms = Date().timeIntervalSince(t0) * 1000
            let cols = r.columns.enumerated().map { i, n in
                DBResultColumn(name: n, type: r.binary[i] ? "binary" : (Self.typeNames[r.types[i]] ?? ""))
            }
            let rows = r.rows.map { row in
                row.enumerated().map { i, b -> DBValue in
                    guard var b else { return .null }
                    if r.binary[i] { return .binary(Data(b.readBytes(length: b.readableBytes) ?? [])) }
                    return .text(b.readString(length: b.readableBytes) ?? "")
                }
            }
            return DBResult(statement: sql, columns: cols, rows: rows, affected: cols.isEmpty ? r.affectedRows.map { Int($0) } : nil,
                            truncated: r.truncated, ms: ms)
        } catch {
            throw Self.map(error)
        }
    }

    static func map(_ error: Error) -> Error {
        if let e = error as? MySQLError {
            switch e {
            case .server(let p): return DBError(p.errorMessage, code: "\(p.errorCode.rawValue)")
            default: return DBError(e.description)
            }
        }
        if let e = error as? OASSHError { return e }
        if let e = error as? DBError { return e }
        return DBError("\(error)")
    }

    func cancel() async {
        guard !connectionID.isEmpty, let side = try? await MySQLEngine.open(cfg, tunnel: tunnel) else { return }
        _ = try? await side.openAsyTextQuery("KILL QUERY \(connectionID)", maxRows: 1)
        try? await side.close().get()
    }

    func close() async {
        try? await conn.close().get()
        await tunnel?.close()
    }
}

// MARK: SQLite

public struct SQLiteEngine: DBEngine {
    public init() {}
    public var kinds: [DBKind] { [.sqlite] }
    public func connect(_ cfg: DBConnectConfig) async throws -> any DBSession {
        guard let url = cfg.file else { throw DBError("No SQLite file") }
        return try SQLiteSession(url: url, readOnly: cfg.readOnly)
    }
}

final class SQLiteSession: DBSession, @unchecked Sendable {
    let kind = DBKind.sqlite
    let dialect: any SQLDialect = SQLiteDialect()
    let serverVersion: String
    let sshFingerprint: String? = nil
    let url: URL
    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "com.openasy.sqlite")

    init(url: URL, readOnly: Bool) throws {
        self.url = url
        let flags = readOnly ? SQLITE_OPEN_READONLY : (SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)
        var h: OpaquePointer?
        let rc = sqlite3_open_v2(url.path, &h, flags | SQLITE_OPEN_FULLMUTEX, nil)
        guard rc == SQLITE_OK, let h else {
            let msg = h.map { String(cString: sqlite3_errmsg($0)) } ?? "open failed"
            sqlite3_close(h)
            throw DBError(msg, code: "\(rc)")
        }
        db = h
        serverVersion = String(cString: sqlite3_libversion())
        sqlite3_busy_timeout(h, 5000)
        sqlite3_exec(h, "PRAGMA foreign_keys = ON", nil, nil, nil)
    }

    func execute(_ sql: String, maxRows: Int) async throws -> DBResult {
        try await withCheckedThrowingContinuation { cont in
            queue.async { [self] in
                do { cont.resume(returning: try run(sql, maxRows: maxRows)) } catch { cont.resume(throwing: error) }
            }
        }
    }

    private func run(_ sql: String, maxRows: Int) throws -> DBResult {
        guard let db else { throw DBError("closed") }
        let t0 = Date()
        var result = DBResult(statement: sql)
        var rest = sql
        // When several statements are given, all run, and the result of the one with a result set is returned
        while !rest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            var stmt: OpaquePointer?
            var tail: UnsafePointer<CChar>?
            let consumed: Int = try rest.withCString { base in
                guard sqlite3_prepare_v2(db, base, -1, &stmt, &tail) == SQLITE_OK else { throw err(db) }
                return tail.map { $0 - base } ?? strlen(base)
            }
            let utf8 = Array(rest.utf8)
            rest = String(decoding: utf8[min(consumed, utf8.count)...], as: UTF8.self)
            guard let stmt else { continue }
            defer { sqlite3_finalize(stmt) }
            let n = Int(sqlite3_column_count(stmt))
            var cols: [DBResultColumn] = []
            for i in 0..<n {
                let name = String(cString: sqlite3_column_name(stmt, Int32(i)))
                let decl = sqlite3_column_decltype(stmt, Int32(i)).map { String(cString: $0) } ?? ""
                cols.append(DBResultColumn(name: name, type: decl.lowercased()))
            }
            var rows: [[DBValue]] = []
            var truncated = false
            while true {
                let rc = sqlite3_step(stmt)
                if rc == SQLITE_DONE { break }
                guard rc == SQLITE_ROW else { throw err(db) }
                if rows.count >= maxRows { truncated = true; continue }
                var row: [DBValue] = []
                row.reserveCapacity(n)
                for i in 0..<Int32(n) {
                    switch sqlite3_column_type(stmt, i) {
                    case SQLITE_NULL: row.append(.null)
                    case SQLITE_BLOB:
                        let len = Int(sqlite3_column_bytes(stmt, i))
                        row.append(.binary(len > 0 ? Data(bytes: sqlite3_column_blob(stmt, i), count: len) : Data()))
                    default:
                        row.append(.text(sqlite3_column_text(stmt, i).map { String(cString: $0) } ?? ""))
                    }
                }
                rows.append(row)
            }
            if n > 0 || result.columns.isEmpty {
                result = DBResult(statement: sql, columns: cols, rows: rows, affected: n == 0 ? Int(sqlite3_changes(db)) : nil, truncated: truncated)
            }
        }
        result.ms = Date().timeIntervalSince(t0) * 1000
        return result
    }

    private func err(_ db: OpaquePointer) -> DBError {
        DBError(String(cString: sqlite3_errmsg(db)), code: "\(sqlite3_extended_errcode(db))")
    }

    func cancel() async { if let db { sqlite3_interrupt(db) } }

    func close() async {
        queue.sync {
            if let db { sqlite3_close_v2(db) }
            db = nil
        }
    }
}
