import Foundation

// A schema definition independent of the database system, with the same fields as the schema engine's model (the same
// JSON): tables, columns, indexes, foreign keys, views. `was` is an object's name when it was read from the database: a
// rename then comes out as RENAME instead of drop and add (no data is lost).

public enum DBFkAction: String, Codable, Sendable, CaseIterable {
    case noAction = "NO ACTION", restrict = "RESTRICT", cascade = "CASCADE", setNull = "SET NULL", setDefault = "SET DEFAULT"

    /// From the catalog's spelling ("CASCADE", "SET_NULL", "c", "a" ...)
    public static func parse(_ v: String?) -> DBFkAction {
        let s = (v ?? "").uppercased().replacingOccurrences(of: "_", with: " ")
        return DBFkAction(rawValue: s) ?? .noAction
    }
}

public struct DBColumn: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    /// In the dialect's spelling: "VARCHAR(120)", "bigint", "INTEGER"
    public var type: String
    public var nullable: Bool
    /// A raw SQL expression: "'new'", "0", "CURRENT_TIMESTAMP"; nil if none
    public var `default`: String?
    public var autoInc: Bool
    /// A dialect-specific extra (MySQL "ON UPDATE CURRENT_TIMESTAMP")
    public var extra: String?
    public var comment: String?
    public var was: String?

    public init(id: String = DBID.make(), name: String, type: String, nullable: Bool = true, default: String? = nil,
                autoInc: Bool = false, extra: String? = nil, comment: String? = nil, was: String? = nil) {
        self.id = id; self.name = name; self.type = type; self.nullable = nullable; self.default = `default`
        self.autoInc = autoInc; self.extra = extra; self.comment = comment; self.was = was
    }
}

public struct DBIndex: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var columns: [String]
    public var unique: Bool
    /// PostgreSQL and SQLite: the index of a UNIQUE constraint (dropped with DROP CONSTRAINT)
    public var constraint: Bool?
    public init(id: String = DBID.make(), name: String, columns: [String], unique: Bool, constraint: Bool? = nil) {
        self.id = id; self.name = name; self.columns = columns; self.unique = unique; self.constraint = constraint
    }
    public var isConstraint: Bool { constraint ?? false }
}

public struct DBForeignKey: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var columns: [String]
    public var refTable: String
    public var refColumns: [String]
    public var onDelete: DBFkAction
    public var onUpdate: DBFkAction
    public init(id: String = DBID.make(), name: String, columns: [String], refTable: String, refColumns: [String],
                onDelete: DBFkAction = .noAction, onUpdate: DBFkAction = .noAction) {
        self.id = id; self.name = name; self.columns = columns; self.refTable = refTable; self.refColumns = refColumns
        self.onDelete = onDelete; self.onUpdate = onUpdate
    }
}

public struct DBTable: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var columns: [DBColumn]
    public var primaryKey: [String]
    /// The primary key constraint's name (PostgreSQL: "orders_pkey")
    public var pkName: String?
    public var indexes: [DBIndex]
    public var foreignKeys: [DBForeignKey]
    public var comment: String?
    public var was: String?

    public init(id: String = DBID.make(), name: String, columns: [DBColumn] = [], primaryKey: [String] = [], pkName: String? = nil,
                indexes: [DBIndex] = [], foreignKeys: [DBForeignKey] = [], comment: String? = nil, was: String? = nil) {
        self.id = id; self.name = name; self.columns = columns; self.primaryKey = primaryKey; self.pkName = pkName
        self.indexes = indexes; self.foreignKeys = foreignKeys; self.comment = comment; self.was = was
    }

    public func column(_ name: String) -> DBColumn? { columns.first { $0.name == name } }
}

public struct DBView: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var sql: String
    public init(id: String = DBID.make(), name: String, sql: String) { self.id = id; self.name = name; self.sql = sql }
}

/// A schema as it was read
public struct DBIntrospected: Codable, Sendable, Hashable {
    public var tables: [DBTable]
    public var views: [DBView]
    public init(tables: [DBTable] = [], views: [DBView] = []) { self.tables = tables; self.views = views }
}

/// The object list in the sidebar (a quick read: name plus estimated row count)
public struct DBObjectList: Sendable, Hashable {
    public struct Item: Sendable, Hashable, Identifiable {
        public var name: String
        /// The catalog's estimated row count (PostgreSQL reltuples, MySQL TABLE_ROWS); nil if unknown
        public var rows: Int64?
        public var id: String { name }
        public init(name: String, rows: Int64? = nil) { self.name = name; self.rows = rows }
    }
    public var tables: [Item]
    public var views: [Item]
    public var functions: [Item]
    public init(tables: [Item] = [], views: [Item] = [], functions: [Item] = []) {
        self.tables = tables; self.views = views; self.functions = functions
    }
}

public enum DBID {
    public static func make() -> String {
        String(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(16))
    }
}

// MARK: Comparison helpers (used by the dialects' alterTable)

enum Same {
    static func list(_ a: [String], _ b: [String]) -> Bool { a == b }
    static func fk(_ a: DBForeignKey, _ b: DBForeignKey) -> Bool {
        a.columns == b.columns && a.refTable == b.refTable && a.refColumns == b.refColumns && a.onDelete == b.onDelete && a.onUpdate == b.onUpdate
    }
    static func index(_ a: DBIndex, _ b: DBIndex) -> Bool { a.unique == b.unique && a.columns == b.columns }
    static func column(_ d: any SQLDialect, _ a: DBColumn, _ b: DBColumn) -> Bool {
        d.normType(a.type) == d.normType(b.type) && a.nullable == b.nullable && d.normDefault(a.default) == d.normDefault(b.default)
            && a.autoInc == b.autoInc && (a.extra ?? "").lowercased() == (b.extra ?? "").lowercased() && (a.comment ?? "") == (b.comment ?? "")
    }
    /// A target column's counterpart in the source: `was` (a rename) or the same name
    static func source(_ from: DBTable, _ c: DBColumn) -> DBColumn? {
        from.columns.first { $0.name == (c.was ?? c.name) } ?? from.columns.first { $0.name == c.name }
    }
    static func isDropped(_ from: DBTable, _ to: DBTable, _ f: DBColumn) -> Bool {
        !to.columns.contains { source(from, $0) == f }
    }
    /// The target's primary key in the source's names
    static func pkInSourceNames(_ from: DBTable, _ to: DBTable) -> [String] {
        to.primaryKey.map { n in to.column(n).flatMap { source(from, $0)?.name } ?? n }
    }
}
