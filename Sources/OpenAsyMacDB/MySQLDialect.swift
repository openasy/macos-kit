import Foundation

/// MySQL and MariaDB. Schema changes cannot be rolled back in a transaction (DDL makes an implicit COMMIT).
public struct MySQLDialect: SQLDialect {
    public let kind: DBKind
    public init(kind: DBKind = .mysql) { self.kind = kind }
    public var hashComments: Bool { true }
    public var transactionalDDL: Bool { false }
    public var rowIdentity: String? { nil }
    public var typeHints: [String] {
        ["INT", "BIGINT", "TINYINT(1)", "SMALLINT", "DECIMAL(12,2)", "FLOAT", "DOUBLE", "VARCHAR(255)", "CHAR(36)", "TEXT", "MEDIUMTEXT",
         "JSON", "DATE", "DATETIME", "TIMESTAMP", "TIME", "BLOB", "ENUM('a','b')"]
    }

    public func q(_ n: String) -> String { "`" + n.replacingOccurrences(of: "`", with: "``") + "`" }

    /// In a MySQL string literal the backslash is an escape character too (while NO_BACKSLASH_ESCAPES is off)
    public func literal(_ v: DBValue) -> String {
        switch v {
        case .null: return "NULL"
        case .text(let s): return "'" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "''") + "'"
        case .binary(let d): return d.isEmpty ? "''" : "X'" + d.map { String(format: "%02X", $0) }.joined() + "'"
        }
    }

    public func stringLiteral(_ s: String) -> String { literal(.text(s)) }

    // MARK: DDL

    public func columnDef(_ c: DBColumn, in t: DBTable) -> String {
        var s = "\(q(c.name)) \(c.type)"
        s += c.nullable ? " NULL" : " NOT NULL"
        if let d = c.default, !d.isEmpty { s += " DEFAULT \(d)" }
        if let e = c.extra, !e.isEmpty { s += " \(e)" }
        if c.autoInc { s += " AUTO_INCREMENT" }
        if let cm = c.comment, !cm.isEmpty { s += " COMMENT \(stringLiteral(cm))" }
        return s
    }

    func indexDef(_ i: DBIndex) -> String {
        "\(i.unique ? "UNIQUE " : "")INDEX \(q(i.name)) (\(i.columns.map(q).joined(separator: ", ")))"
    }

    public func createTable(_ t: DBTable) -> [String] {
        var parts = t.columns.map { "  " + columnDef($0, in: t) }
        if !t.primaryKey.isEmpty { parts.append("  PRIMARY KEY (\(t.primaryKey.map(q).joined(separator: ", ")))") }
        for i in t.indexes { parts.append("  " + indexDef(i)) }
        for f in t.foreignKeys { parts.append("  " + fkClause(f)) }
        let cm = (t.comment ?? "").isEmpty ? "" : " COMMENT = \(stringLiteral(t.comment!))"
        return ["CREATE TABLE \(q(t.name)) (\n\(parts.joined(separator: ",\n"))\n)\(cm)"]
    }

    public func dropTable(_ n: String) -> String { "DROP TABLE \(q(n))" }
    public func renameTable(_ a: String, _ b: String) -> String { "RENAME TABLE \(q(a)) TO \(q(b))" }
    public func createIndex(_ t: String, _ i: DBIndex) -> String {
        "CREATE \(i.unique ? "UNIQUE " : "")INDEX \(q(i.name)) ON \(q(t)) (\(i.columns.map(q).joined(separator: ", ")))"
    }
    public func dropIndex(_ t: String, _ i: DBIndex) -> String { "DROP INDEX \(q(i.name)) ON \(q(t))" }
    public func createView(_ v: DBView) -> String { "CREATE VIEW \(q(v.name)) AS \(v.sql)" }
    public func dropView(_ n: String) -> String { "DROP VIEW \(q(n))" }
    public func useSchema(_ n: String) -> String? { "USE \(q(n))" }
    // As Workbench does: foreign key checks are off for a while, against ordering problems
    public func wrap(_ s: [String]) -> [String] { s.isEmpty ? s : ["SET FOREIGN_KEY_CHECKS = 0"] + s + ["SET FOREIGN_KEY_CHECKS = 1"] }

    public func alterTable(from: DBTable, to: DBTable) -> [String] {
        var out: [String] = []
        let t = q(to.name)
        let fkDrop = from.foreignKeys.filter { f in !to.foreignKeys.contains { $0.name == f.name && Same.fk(f, $0) } }
        let fkAdd = to.foreignKeys.filter { f in !from.foreignKeys.contains { $0.name == f.name && Same.fk(f, $0) } }
        if !fkDrop.isEmpty { out.append("ALTER TABLE \(q(from.name))\n  " + fkDrop.map { "DROP FOREIGN KEY \(q($0.name))" }.joined(separator: ",\n  ")) }

        var parts: [String] = []
        for i in from.indexes where !to.indexes.contains(where: { $0.name == i.name && Same.index(i, $0) }) { parts.append("DROP INDEX \(q(i.name))") }
        let pkTo = Same.pkInSourceNames(from, to)
        let pkChanged = from.primaryKey != pkTo || zip(to.primaryKey, pkTo).contains { $0 != $1 }
        if pkChanged, !from.primaryKey.isEmpty { parts.append("DROP PRIMARY KEY") }
        var prev: String?
        for c in to.columns {
            if let s = Same.source(from, c) {
                var renamed = s; renamed.name = c.name
                if s.name != c.name || !Same.column(self, renamed, c) { parts.append("CHANGE COLUMN \(q(s.name)) \(columnDef(c, in: to))") }
            } else {
                parts.append("ADD COLUMN \(columnDef(c, in: to)) \(prev.map { "AFTER \(q($0))" } ?? "FIRST")")
            }
            prev = c.name
        }
        for f in from.columns where Same.isDropped(from, to, f) { parts.append("DROP COLUMN \(q(f.name))") }
        if pkChanged, !to.primaryKey.isEmpty { parts.append("ADD PRIMARY KEY (\(to.primaryKey.map(q).joined(separator: ", ")))") }
        for i in to.indexes where !from.indexes.contains(where: { $0.name == i.name && Same.index(i, $0) }) { parts.append("ADD \(indexDef(i))") }
        if (from.comment ?? "") != (to.comment ?? "") { parts.append("COMMENT = \(stringLiteral(to.comment ?? ""))") }
        if !parts.isEmpty { out.append("ALTER TABLE \(t)\n  " + parts.joined(separator: ",\n  ")) }
        if !fkAdd.isEmpty { out.append("ALTER TABLE \(t)\n  " + fkAdd.map { "ADD \(fkClause($0))" }.joined(separator: ",\n  ")) }
        return out
    }

    public func normType(_ t: String) -> String {
        var s = t.trimmingCharacters(in: .whitespaces).lowercased()
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .replacingOccurrences(of: ",\\s+", with: ",", options: .regularExpression)
        let rules: [(String, String)] = [("^integer\\b", "int"), ("^bool(ean)?$", "tinyint(1)"),
                                         ("^(smallint|mediumint|int|bigint)\\(\\d+\\)", "$1"), ("^tinyint\\((?!1\\))\\d+\\)", "tinyint")]
        for (p, r) in rules { s = s.replacingOccurrences(of: p, with: r, options: .regularExpression) }
        return s
    }

    public func normDefault(_ d: String?) -> String? {
        guard var s = d?.trimmingCharacters(in: .whitespaces) else { return nil }
        s = s.replacingOccurrences(of: "^\\((.*)\\)$", with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: "^(current_timestamp|now)(\\(\\))?$", with: "current_timestamp", options: [.regularExpression, .caseInsensitive])
        return s.lowercased()
    }

    /// information_schema.COLUMN_DEFAULT to a raw SQL expression (MySQL returns it unquoted, MariaDB quoted)
    func defaultOf(_ v: String?, type: String, extra: String) -> String? {
        guard let s = v, s != "NULL" else { return nil }
        let numeric = s.range(of: "^(tinyint|smallint|mediumint|int|integer|bigint|decimal|numeric|float|double|real|bit|year)\\b", options: [.regularExpression, .caseInsensitive]) != nil
        let numType = type.range(of: "^(tinyint|smallint|mediumint|int|integer|bigint|decimal|numeric|float|double|real|bit|year)\\b", options: [.regularExpression, .caseInsensitive]) != nil
        _ = numeric
        if s.hasPrefix("'") || numType || extra.range(of: "DEFAULT_GENERATED", options: .caseInsensitive) != nil
            || s.range(of: "^(current_timestamp|now|curdate|uuid)\\b", options: [.regularExpression, .caseInsensitive]) != nil { return s }
        if s.range(of: "^b'[01]+'$", options: .regularExpression) != nil { return s }
        return stringLiteral(s)
    }

    // MARK: Schema reading

    public func currentSchema(_ s: any DBSession) async throws -> String {
        try await s.strings("SELECT DATABASE()").first ?? ""
    }

    public func listSchemas(_ s: any DBSession) async throws -> [String] {
        try await s.strings("SELECT SCHEMA_NAME FROM information_schema.SCHEMATA WHERE SCHEMA_NAME NOT IN ('mysql', 'information_schema', 'performance_schema', 'sys') ORDER BY SCHEMA_NAME")
    }

    public func listObjects(_ s: any DBSession, schema: String) async throws -> DBObjectList {
        let sch = stringLiteral(schema)
        var out = DBObjectList()
        for r in try await s.records("SELECT TABLE_NAME AS n, TABLE_TYPE AS k, TABLE_ROWS AS r FROM information_schema.TABLES WHERE TABLE_SCHEMA = \(sch) ORDER BY TABLE_NAME") {
            let n = (r["n"] ?? nil) ?? ""
            if ((r["k"] ?? nil) ?? "") == "VIEW" { out.views.append(.init(name: n)) } else { out.tables.append(.init(name: n, rows: (r["r"] ?? nil).flatMap { Int64($0) })) }
        }
        out.functions = try await s.strings("SELECT ROUTINE_NAME FROM information_schema.ROUTINES WHERE ROUTINE_SCHEMA = \(sch) ORDER BY ROUTINE_NAME").map { .init(name: $0) }
        return out
    }

    public func introspect(_ s: any DBSession, schema: String) async throws -> DBIntrospected { try await introspect(s, schema: schema, only: nil) }

    public func describe(_ s: any DBSession, schema: String, table: String) async throws -> DBTable? {
        try await introspect(s, schema: schema, only: table).tables.first
    }

    func introspect(_ s: any DBSession, schema: String, only: String?) async throws -> DBIntrospected {
        let sch = stringLiteral(schema)
        let one = only.map { " AND TABLE_NAME = \(stringLiteral($0))" } ?? ""
        let oneK = only.map { " AND k.TABLE_NAME = \(stringLiteral($0))" } ?? ""
        var map: [String: DBTable] = [:]
        var order: [String] = []
        for r in try await s.records("SELECT TABLE_NAME AS t, TABLE_COMMENT AS c FROM information_schema.TABLES WHERE TABLE_SCHEMA = \(sch) AND TABLE_TYPE = 'BASE TABLE'\(one) ORDER BY TABLE_NAME") {
            let t = (r["t"] ?? nil) ?? ""
            map[t] = DBTable(name: t, comment: (r["c"] ?? nil).flatMap { $0.isEmpty ? nil : $0 }, was: t)
            order.append(t)
        }
        for c in try await s.records("SELECT TABLE_NAME AS t, COLUMN_NAME AS n, COLUMN_TYPE AS ty, IS_NULLABLE AS nu, COLUMN_DEFAULT AS d, EXTRA AS ex, COLUMN_COMMENT AS cm FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = \(sch)\(one) ORDER BY TABLE_NAME, ORDINAL_POSITION") {
            let tn = (c["t"] ?? nil) ?? ""
            guard map[tn] != nil else { continue }
            let extra = (c["ex"] ?? nil) ?? ""
            var rest = extra.replacingOccurrences(of: "auto_increment|DEFAULT_GENERATED", with: "", options: [.regularExpression, .caseInsensitive]).trimmingCharacters(in: .whitespaces)
            rest = rest.replacingOccurrences(of: "^on update", with: "ON UPDATE", options: [.regularExpression, .caseInsensitive])
                .replacingOccurrences(of: "current_timestamp(\\(\\))?", with: "CURRENT_TIMESTAMP", options: [.regularExpression, .caseInsensitive])
            let ty = (c["ty"] ?? nil) ?? ""
            let name = (c["n"] ?? nil) ?? ""
            map[tn]!.columns.append(DBColumn(
                name: name, type: ty, nullable: ((c["nu"] ?? nil) ?? "") == "YES",
                default: defaultOf(c["d"] ?? nil, type: ty, extra: extra),
                autoInc: extra.range(of: "auto_increment", options: .caseInsensitive) != nil,
                extra: rest.isEmpty ? nil : rest, comment: (c["cm"] ?? nil).flatMap { $0.isEmpty ? nil : $0 }, was: name))
        }
        for r in try await s.records("SELECT TABLE_NAME AS t, INDEX_NAME AS i, NON_UNIQUE AS nu, COLUMN_NAME AS c FROM information_schema.STATISTICS WHERE TABLE_SCHEMA = \(sch)\(one) ORDER BY TABLE_NAME, INDEX_NAME, SEQ_IN_INDEX") {
            let tn = (r["t"] ?? nil) ?? ""
            guard map[tn] != nil else { continue }
            let iname = (r["i"] ?? nil) ?? "", col = (r["c"] ?? nil) ?? ""
            if iname == "PRIMARY" { map[tn]!.primaryKey.append(col); continue }
            if let k = map[tn]!.indexes.firstIndex(where: { $0.name == iname }) { map[tn]!.indexes[k].columns.append(col) } else {
                map[tn]!.indexes.append(DBIndex(name: iname, columns: [col], unique: ((r["nu"] ?? nil) ?? "1") == "0"))
            }
        }
        for r in try await s.records("""
            SELECT k.TABLE_NAME AS t, k.CONSTRAINT_NAME AS n, k.COLUMN_NAME AS c, k.REFERENCED_TABLE_NAME AS rt, k.REFERENCED_COLUMN_NAME AS rc,
                   r.UPDATE_RULE AS up, r.DELETE_RULE AS del
            FROM information_schema.KEY_COLUMN_USAGE k JOIN information_schema.REFERENTIAL_CONSTRAINTS r
              ON r.CONSTRAINT_SCHEMA = k.CONSTRAINT_SCHEMA AND r.CONSTRAINT_NAME = k.CONSTRAINT_NAME AND r.TABLE_NAME = k.TABLE_NAME
            WHERE k.TABLE_SCHEMA = \(sch) AND k.REFERENCED_TABLE_NAME IS NOT NULL\(oneK)
            ORDER BY k.TABLE_NAME, k.CONSTRAINT_NAME, k.ORDINAL_POSITION
            """) {
            let tn = (r["t"] ?? nil) ?? ""
            guard map[tn] != nil else { continue }
            let n = (r["n"] ?? nil) ?? ""
            if let k = map[tn]!.foreignKeys.firstIndex(where: { $0.name == n }) {
                map[tn]!.foreignKeys[k].columns.append((r["c"] ?? nil) ?? "")
                map[tn]!.foreignKeys[k].refColumns.append((r["rc"] ?? nil) ?? "")
            } else {
                map[tn]!.foreignKeys.append(DBForeignKey(name: n, columns: [(r["c"] ?? nil) ?? ""], refTable: (r["rt"] ?? nil) ?? "",
                                                         refColumns: [(r["rc"] ?? nil) ?? ""], onDelete: .parse(r["del"] ?? nil), onUpdate: .parse(r["up"] ?? nil)))
            }
        }
        var views: [DBView] = []
        if only == nil {
            views = try await s.records("SELECT TABLE_NAME AS n, VIEW_DEFINITION AS d FROM information_schema.VIEWS WHERE TABLE_SCHEMA = \(sch) ORDER BY TABLE_NAME").map {
                DBView(name: ($0["n"] ?? nil) ?? "", sql: ($0["d"] ?? nil) ?? "")
            }
        }
        return DBIntrospected(tables: order.compactMap { map[$0] }, views: views)
    }

    public func createSQL(_ s: any DBSession, schema: String, table: String) async throws -> String {
        let r = try await s.execute("SHOW CREATE TABLE \(qualified(schema, table))")
        return r.rows.first.flatMap { $0.count > 1 ? $0[1].text : nil } ?? ""
    }
}
