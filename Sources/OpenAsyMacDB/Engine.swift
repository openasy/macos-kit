import Foundation
import OpenAsyMacNet

// The pluggable engine layer. Each database system comes in three parts: DBEngine connects (driver, SSH tunnel, TLS)
// and returns a DBSession; DBSession runs, stops and closes statements; SQLDialect does quoting, literals, schema
// reading (introspection), DDL and data editing SQL. The UI only knows these protocols; a new system (DuckDB, SQL
// Server ...) is added with DBEngines.register, without touching the UI.

public enum DBKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case postgres, redshift, mysql, mariadb, sqlite
    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .postgres: "PostgreSQL"
        case .redshift: "Redshift"
        case .mysql: "MySQL"
        case .mariadb: "MariaDB"
        case .sqlite: "SQLite"
        }
    }

    /// The short label in the sidebar
    public var badge: String {
        switch self {
        case .postgres: "PG"
        case .redshift: "RS"
        case .mysql: "MySQL"
        case .mariadb: "MariaDB"
        case .sqlite: "SQLite"
        }
    }

    public var defaultPort: Int {
        switch self {
        case .postgres: 5432
        case .redshift: 5439
        case .mysql, .mariadb: 3306
        case .sqlite: 0
        }
    }

    public var isFile: Bool { self == .sqlite }
}

/// A cell value. The server's text form is kept (numeric, timestamptz, jsonb ...); binary data is kept apart.
public enum DBValue: Hashable, Sendable {
    case null
    case text(String)
    case binary(Data)

    public var isNull: Bool { if case .null = self { true } else { false } }

    /// How it shows in the grid and in exports (NULL is also painted)
    public var display: String {
        switch self {
        case .null: "NULL"
        case .text(let s): s
        case .binary(let d): "0x" + d.prefix(64).map { String(format: "%02x", $0) }.joined() + (d.count > 64 ? "…" : "")
        }
    }

    public var text: String? {
        switch self {
        case .null: nil
        case .text(let s): s
        case .binary(let d): "0x" + d.map { String(format: "%02x", $0) }.joined()
        }
    }
}

public struct DBResultColumn: Hashable, Sendable {
    public var name: String
    /// The type name the driver reports ("int4", "varchar", "INTEGER"); empty if unknown
    public var type: String
    public init(name: String, type: String = "") { self.name = name; self.type = type }
}

public struct DBResult: Sendable {
    public var statement: String
    public var columns: [DBResultColumn]
    public var rows: [[DBValue]]
    /// Rows changed (INSERT, UPDATE, DELETE); nil for a result set
    public var affected: Int?
    /// `maxRows` was exceeded: only the first rows were kept
    public var truncated: Bool
    public var ms: Double

    public init(statement: String, columns: [DBResultColumn] = [], rows: [[DBValue]] = [], affected: Int? = nil, truncated: Bool = false, ms: Double = 0) {
        self.statement = statement; self.columns = columns; self.rows = rows; self.affected = affected; self.truncated = truncated; self.ms = ms
    }

    public var isResultSet: Bool { !columns.isEmpty }
}

/// An error the server returned: the message and, if any, the SQL state and the position in the statement
public struct DBError: Error, LocalizedError, Sendable, Equatable {
    public var message: String
    public var code: String?
    /// 1-based character position (PostgreSQL "position")
    public var position: Int?
    public init(_ message: String, code: String? = nil, position: Int? = nil) { self.message = message; self.code = code; self.position = position }
    public var errorDescription: String? { message }
}

/// Connection settings (passwords are in the clear here; when saved, they are only in the keychain)
public struct DBConnectConfig: Sendable {
    public var kind: DBKind
    public var host: String
    public var port: Int
    public var user: String
    public var password: String?
    public var database: String
    public var tls: OATLSConfig
    public var ssh: OASSHConfig?
    /// The SSH server's confirmed fingerprint
    public var sshTrusted: String?
    /// The SQLite file (may be a new file)
    public var file: URL?
    public var readOnly: Bool
    public var timeout: TimeInterval

    public init(kind: DBKind, host: String = "", port: Int = 0, user: String = "", password: String? = nil, database: String = "",
                tls: OATLSConfig = OATLSConfig(), ssh: OASSHConfig? = nil, sshTrusted: String? = nil, file: URL? = nil,
                readOnly: Bool = false, timeout: TimeInterval = 15) {
        self.kind = kind; self.host = host; self.port = port == 0 ? kind.defaultPort : port; self.user = user; self.password = password
        self.database = database; self.tls = tls; self.ssh = ssh; self.sshTrusted = sshTrusted; self.file = file; self.readOnly = readOnly
        self.timeout = timeout
    }
}

public protocol DBSession: AnyObject, Sendable {
    var kind: DBKind { get }
    var dialect: any SQLDialect { get }
    /// "16.4", "8.4.3", "3.46.0"
    var serverVersion: String { get }
    /// The server's fingerprint when an SSH tunnel is used
    var sshFingerprint: String? { get }
    /// Runs one statement. No more than `maxRows` rows are kept (`truncated`).
    func execute(_ sql: String, maxRows: Int) async throws -> DBResult
    /// Stops the running statement (PostgreSQL pg_cancel_backend, MySQL KILL QUERY, SQLite sqlite3_interrupt)
    func cancel() async
    func close() async
}

public extension DBSession {
    func execute(_ sql: String) async throws -> DBResult { try await execute(sql, maxRows: 1_000_000) }
    /// The values of the first column (catalog queries)
    func strings(_ sql: String) async throws -> [String] { try await execute(sql).rows.compactMap { $0.first?.text } }
    /// Result rows by name (lowercase keys)
    func records(_ sql: String) async throws -> [[String: String?]] {
        let r = try await execute(sql)
        let keys = r.columns.map { $0.name.lowercased() }
        return r.rows.map { row in Dictionary(uniqueKeysWithValues: zip(keys, row.map(\.text))) }
    }
}

public protocol DBEngine: Sendable {
    /// The systems this engine connects to
    var kinds: [DBKind] { get }
    func connect(_ config: DBConnectConfig) async throws -> any DBSession
}

/// Engine registry
public enum DBEngines {
    nonisolated(unsafe) private static var engines: [any DBEngine] = [PostgresEngine(), MySQLEngine(), SQLiteEngine()]
    private static let lock = NSLock()
    /// What the server sees as the client (PostgreSQL `application_name`); the app sets its own name at launch
    nonisolated(unsafe) public static var applicationName = "OpenAsy"

    public static func register(_ e: any DBEngine) { lock.withLock { engines.insert(e, at: 0) } }

    public static func engine(for kind: DBKind) -> (any DBEngine)? { lock.withLock { engines.first { $0.kinds.contains(kind) } } }

    public static var supported: [DBKind] { DBKind.allCases.filter { engine(for: $0) != nil } }

    public static func connect(_ config: DBConnectConfig) async throws -> any DBSession {
        guard let e = engine(for: config.kind) else { throw DBError("No engine for \(config.kind.displayName)") }
        return try await e.connect(config)
    }

    public static func dialect(for kind: DBKind) -> any SQLDialect {
        switch kind {
        case .postgres: PostgresDialect()
        case .redshift: RedshiftDialect()
        case .mysql, .mariadb: MySQLDialect(kind: kind)
        case .sqlite: SQLiteDialect()
        }
    }
}

/// Timeout: a connection attempt must not hang
func withTimeout<T: Sendable>(_ seconds: TimeInterval, _ op: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { g in
        g.addTask { try await op() }
        g.addTask {
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            throw DBError("Connection timed out after \(Int(seconds)) s", code: "timeout")
        }
        let r = try await g.next()!
        g.cancelAll()
        return r
    }
}
