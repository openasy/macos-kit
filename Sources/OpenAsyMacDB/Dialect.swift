import Foundation

/// A database system's SQL rules: quoting, literals, schema reading, DDL and data editing SQL. Schema reading and DDL
/// use each system's own catalog queries.
public protocol SQLDialect: Sendable {
    var kind: DBKind { get }
    /// `#` line comments (MySQL and MariaDB only)
    var hashComments: Bool { get }
    /// Whether DDL can be rolled back in a transaction (PostgreSQL and SQLite yes; MySQL no: implicit COMMIT)
    var transactionalDDL: Bool { get }
    /// A hidden column that identifies a row in a table without a primary key (PostgreSQL ctid, SQLite rowid); nil if
    /// none
    var rowIdentity: String? { get }
    /// Types suggested in the editor
    var typeHints: [String] { get }

    /// Quotes an identifier: "name", `name`
    func q(_ name: String) -> String
    /// A schema-qualified name ("main" is not written on SQLite)
    func qualified(_ schema: String?, _ name: String) -> String
    /// A value as SQL: NULL, 'O''Brien', X'00ff'
    func literal(_ v: DBValue) -> String

    // Schema reading
    func currentSchema(_ s: any DBSession) async throws -> String
    func listSchemas(_ s: any DBSession) async throws -> [String]
    func listObjects(_ s: any DBSession, schema: String) async throws -> DBObjectList
    func introspect(_ s: any DBSession, schema: String) async throws -> DBIntrospected
    /// One table (the structure view); by default filtered from introspect
    func describe(_ s: any DBSession, schema: String, table: String) async throws -> DBTable?
    /// The CREATE statement of a view or table
    func createSQL(_ s: any DBSession, schema: String, table: String) async throws -> String

    // DDL
    func columnDef(_ c: DBColumn, in t: DBTable) -> String
    func createTable(_ t: DBTable) -> [String]
    func dropTable(_ name: String) -> String
    func renameTable(_ from: String, _ to: String) -> String
    func createIndex(_ table: String, _ i: DBIndex) -> String
    func dropIndex(_ table: String, _ i: DBIndex) -> String
    /// Statements that take a table from its old state to its new one (columns, keys, indexes, foreign keys, comments)
    func alterTable(from: DBTable, to: DBTable) -> [String]
    func createView(_ v: DBView) -> String
    func dropView(_ name: String) -> String
    func useSchema(_ name: String) -> String?
    /// How statements are wrapped when applied (PostgreSQL BEGIN/COMMIT, SQLite foreign keys off plus a transaction)
    func wrap(_ statements: [String]) -> [String]
    func normType(_ t: String) -> String
    func normDefault(_ d: String?) -> String?
}

// MARK: Shared implementations

public extension SQLDialect {
    var hashComments: Bool { false }
    func qualified(_ schema: String?, _ name: String) -> String {
        guard let schema, !schema.isEmpty, kind != .sqlite || schema != "main" else { return q(name) }
        return q(schema) + "." + q(name)
    }

    func describe(_ s: any DBSession, schema: String, table: String) async throws -> DBTable? {
        try await introspect(s, schema: schema).tables.first { $0.name == table }
    }

    /// A foreign key definition (for CREATE TABLE and ADD)
    func fkClause(_ f: DBForeignKey) -> String {
        var s = "CONSTRAINT \(q(f.name)) FOREIGN KEY (\(f.columns.map(q).joined(separator: ", "))) REFERENCES \(q(f.refTable)) (\(f.refColumns.map(q).joined(separator: ", ")))"
        if f.onDelete != .noAction { s += " ON DELETE \(f.onDelete.rawValue)" }
        if f.onUpdate != .noAction { s += " ON UPDATE \(f.onUpdate.rawValue)" }
        return s
    }

    /// A standard string literal: 'O''Brien'
    func stringLiteral(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "''") + "'" }
}

/// Turns several statements into a script (preview, save, copy)
public func scriptText(_ statements: [String]) -> String {
    statements.map { $0.replacingOccurrences(of: ";\\s*$", with: "", options: .regularExpression) + ";" }.joined(separator: "\n\n")
        + (statements.isEmpty ? "" : "\n")
}

// MARK: Data editing

/// The key that identifies an edited row: the primary key, a hidden row id (ctid, rowid) or all columns
public struct DBRowKey: Hashable, Sendable {
    public var columns: [String]
    public var values: [DBValue]
    /// Identified by all columns: there may be several identical rows (MySQL adds LIMIT 1)
    public var allColumns: Bool
    public init(columns: [String], values: [DBValue], allColumns: Bool = false) {
        self.columns = columns; self.values = values; self.allColumns = allColumns
    }
}

/// A pending change. A column not in an insert takes its default (DEFAULT).
public enum DBRowEdit: Hashable, Sendable {
    case update(key: DBRowKey, set: [String: DBValue])
    case insert(values: [String: DBValue])
    case delete(key: DBRowKey)
}

/// Table data filter (the Data tab)
public struct DBFilter: Hashable, Sendable, Codable, Identifiable {
    public enum Op: String, Codable, Sendable, CaseIterable {
        case eq = "=", ne = "<>", lt = "<", gt = ">", le = "<=", ge = ">=", contains = "contains", notContains = "not contains"
        case isNull = "IS NULL", notNull = "IS NOT NULL"
        public var needsValue: Bool { self != .isNull && self != .notNull }
        /// The short form in the UI
        public var symbol: String {
            switch self {
            case .eq: "="
            case .ne: "≠"
            case .lt: "<"
            case .gt: ">"
            case .le: "≤"
            case .ge: "≥"
            case .contains: "∋"
            case .notContains: "∌"
            case .isNull: "NULL"
            case .notNull: "NOT NULL"
            }
        }
    }
    public var id: String
    public var column: String
    public var op: Op
    public var value: String
    public init(id: String = DBID.make(), column: String, op: Op = .eq, value: String = "") {
        self.id = id; self.column = column; self.op = op; self.value = value
    }
}

public extension SQLDialect {
    func whereClause(_ key: DBRowKey) -> String {
        zip(key.columns, key.values).map { c, v in
            v.isNull ? "\(q(c)) IS NULL" : "\(q(c)) = \(literal(v))"
        }.joined(separator: " AND ")
    }

    /// The SQL of a pending change; columns by name, so the preview is always the same
    func editSQL(_ e: DBRowEdit, schema: String?, table: String, order: [String] = []) -> String {
        let t = qualified(schema, table)
        func sorted(_ m: [String: DBValue]) -> [(String, DBValue)] {
            m.sorted { a, b in
                let ia = order.firstIndex(of: a.key) ?? Int.max, ib = order.firstIndex(of: b.key) ?? Int.max
                return ia == ib ? a.key < b.key : ia < ib
            }
        }
        switch e {
        case .update(let key, let set):
            let sets = sorted(set).map { "\(q($0.0)) = \(literal($0.1))" }.joined(separator: ", ")
            return "UPDATE \(t) SET \(sets) WHERE \(whereClause(key))" + limitOne(key)
        case .insert(let values):
            let pairs = sorted(values)
            if pairs.isEmpty { return insertDefaults(t) }
            return "INSERT INTO \(t) (\(pairs.map { q($0.0) }.joined(separator: ", "))) VALUES (\(pairs.map { literal($0.1) }.joined(separator: ", ")))"
        case .delete(let key):
            return "DELETE FROM \(t) WHERE \(whereClause(key))" + limitOne(key)
        }
    }

    func limitOne(_ key: DBRowKey) -> String {
        key.allColumns && (kind == .mysql || kind == .mariadb) ? " LIMIT 1" : ""
    }

    func insertDefaults(_ t: String) -> String {
        kind == .mysql || kind == .mariadb ? "INSERT INTO \(t) () VALUES ()" : "INSERT INTO \(t) DEFAULT VALUES"
    }

    /// The filter's WHERE part (nil if empty)
    func filterSQL(_ filters: [DBFilter]) -> String? {
        let parts = filters.filter { !$0.column.isEmpty }.map { f -> String in
            let c = q(f.column)
            switch f.op {
            case .isNull: return "\(c) IS NULL"
            case .notNull: return "\(c) IS NOT NULL"
            case .contains, .notContains:
                let pat = stringLiteral("%" + f.value.replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_") + "%")
                let lhs = kind == .postgres || kind == .redshift ? "CAST(\(c) AS TEXT)" : c
                let like = kind == .postgres ? "ILIKE" : "LIKE"
                let esc = kind == .mysql || kind == .mariadb ? "" : " ESCAPE '\\'"
                return "\(lhs) \(f.op == .notContains ? "NOT " : "")\(like) \(pat)\(esc)"
            default:
                return "\(c) \(f.op.rawValue) \(literal(.text(f.value)))"
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " AND ")
    }

    /// A page of table data. In a table without a primary key the hidden row id is selected too.
    func selectPage(schema: String?, table: String, filters: [DBFilter], sort: (column: String, ascending: Bool)?,
                    limit: Int, offset: Int, withRowIdentity: Bool) -> String {
        var cols = "*"
        if withRowIdentity, let rid = rowIdentity {
            cols = kind == .postgres ? "\(rid)::text AS \(q(DBRowIdentity.column)), *" : "\(rid) AS \(q(DBRowIdentity.column)), *"
        }
        var s = "SELECT \(cols) FROM \(qualified(schema, table))"
        if let w = filterSQL(filters) { s += " WHERE \(w)" }
        if let sort { s += " ORDER BY \(q(sort.column)) \(sort.ascending ? "ASC" : "DESC")" }
        s += " LIMIT \(limit) OFFSET \(offset)"
        return s
    }

    func countSQL(schema: String?, table: String, filters: [DBFilter]) -> String {
        var s = "SELECT COUNT(*) FROM \(qualified(schema, table))"
        if let w = filterSQL(filters) { s += " WHERE \(w)" }
        return s
    }
}

public enum DBRowIdentity {
    /// The column name of the hidden row id in the page query (not shown in the grid)
    public static let column = "__openasy_rowid"
}
