import Foundation

/// SQLite. ALTER TABLE is limited: only adding, dropping and renaming columns are done directly. When a type,
/// nullability, default, primary key, foreign key or UNIQUE constraint changes, the table is rebuilt the way SQLite
/// recommends: new table, copy the data, drop the old one, rename the new one, indexes.
public struct SQLiteDialect: SQLDialect {
    public init() {}
    public var kind: DBKind { .sqlite }
    public var transactionalDDL: Bool { true }
    public var rowIdentity: String? { "rowid" }
    public var typeHints: [String] { ["INTEGER", "TEXT", "REAL", "NUMERIC", "BLOB"] }

    public func q(_ n: String) -> String { "\"" + n.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }

    public func literal(_ v: DBValue) -> String {
        switch v {
        case .null: "NULL"
        case .text(let s): stringLiteral(s)
        case .binary(let d): "X'" + d.map { String(format: "%02X", $0) }.joined() + "'"
        }
    }

    func inlineAutoInc(_ t: DBTable) -> String? {
        guard t.primaryKey.count == 1, let c = t.column(t.primaryKey[0]) else { return nil }
        return c.autoInc && c.type.trimmingCharacters(in: .whitespaces).lowercased() == "integer" ? c.name : nil
    }

    public func columnDef(_ c: DBColumn, in t: DBTable) -> String {
        var s = "\(q(c.name)) \(c.type.isEmpty ? "TEXT" : c.type)"
        if inlineAutoInc(t) == c.name { return s + " PRIMARY KEY AUTOINCREMENT" }
        if !c.nullable { s += " NOT NULL" }
        if let d = c.default, !d.isEmpty {
            s += d.range(of: "^[\\w.'\"-]+$", options: .regularExpression) != nil ? " DEFAULT \(d)" : " DEFAULT (\(d))"
        }
        return s
    }

    func tableBody(_ t: DBTable, name: String? = nil) -> String {
        var parts = t.columns.map { "  " + columnDef($0, in: t) }
        if !t.primaryKey.isEmpty, inlineAutoInc(t) == nil { parts.append("  PRIMARY KEY (\(t.primaryKey.map(q).joined(separator: ", ")))") }
        for i in t.indexes where i.isConstraint { parts.append("  CONSTRAINT \(q(i.name)) UNIQUE (\(i.columns.map(q).joined(separator: ", ")))") }
        for f in t.foreignKeys { parts.append("  " + fkClause(f)) }
        return "CREATE TABLE \(q(name ?? t.name)) (\n\(parts.joined(separator: ",\n"))\n)"
    }

    public func createTable(_ t: DBTable) -> [String] {
        [tableBody(t)] + t.indexes.filter { !$0.isConstraint }.map { createIndex(t.name, $0) }
    }
    public func dropTable(_ n: String) -> String { "DROP TABLE \(q(n))" }
    public func renameTable(_ a: String, _ b: String) -> String { "ALTER TABLE \(q(a)) RENAME TO \(q(b))" }
    public func createIndex(_ t: String, _ i: DBIndex) -> String {
        "CREATE \(i.unique ? "UNIQUE " : "")INDEX \(q(i.name)) ON \(q(t)) (\(i.columns.map(q).joined(separator: ", ")))"
    }
    public func dropIndex(_ t: String, _ i: DBIndex) -> String { "DROP INDEX \(q(i.name))" }
    public func createView(_ v: DBView) -> String { "CREATE VIEW \(q(v.name)) AS \(v.sql)" }
    public func dropView(_ n: String) -> String { "DROP VIEW \(q(n))" }
    public func useSchema(_ n: String) -> String? { nil }
    public func wrap(_ s: [String]) -> [String] { s.isEmpty ? s : ["PRAGMA foreign_keys = OFF", "BEGIN"] + s + ["COMMIT", "PRAGMA foreign_keys = ON"] }

    /// Whether there is a difference ALTER cannot make directly
    func needsRebuild(from: DBTable, to: DBTable) -> Bool {
        if from.primaryKey != Same.pkInSourceNames(from, to) { return true }
        for c in to.columns {
            if let s = Same.source(from, c) {
                var r = s; r.name = c.name
                if !Same.column(self, r, c) { return true }
            } else {
                if !c.nullable, c.default == nil { return true }
                if to.primaryKey.contains(c.name) { return true }
            }
        }
        let cons = { (t: DBTable) in t.indexes.filter(\.isConstraint) }
        if cons(from).count != cons(to).count || cons(to).contains(where: { i in !cons(from).contains { $0.name == i.name && Same.index(i, $0) } }) { return true }
        if from.foreignKeys.count != to.foreignKeys.count || to.foreignKeys.contains(where: { f in !from.foreignKeys.contains { Same.fk(f, $0) } }) { return true }
        return false
    }

    public func alterTable(from: DBTable, to: DBTable) -> [String] {
        var out: [String] = []
        let plain = { (t: DBTable) in t.indexes.filter { !$0.isConstraint } }
        if needsRebuild(from: from, to: to) {
            let tmp = "_openasy_new_\(to.name)"
            let pairs = to.columns.compactMap { c in Same.source(from, c).map { (c, $0) } }
            out.append(tableBody(to, name: tmp))
            if !pairs.isEmpty {
                out.append("INSERT INTO \(q(tmp)) (\(pairs.map { q($0.0.name) }.joined(separator: ", "))) SELECT \(pairs.map { q($0.1.name) }.joined(separator: ", ")) FROM \(q(from.name))")
            }
            out.append("DROP TABLE \(q(from.name))")
            out.append("ALTER TABLE \(q(tmp)) RENAME TO \(q(to.name))")
            for i in plain(to) { out.append(createIndex(to.name, i)) }
            return out
        }
        for i in plain(from) where !plain(to).contains(where: { $0.name == i.name && Same.index(i, $0) }) { out.append("DROP INDEX \(q(i.name))") }
        for c in to.columns {
            let s = Same.source(from, c)
            if let s, s.name != c.name { out.append("ALTER TABLE \(q(to.name)) RENAME COLUMN \(q(s.name)) TO \(q(c.name))") }
            if s == nil { out.append("ALTER TABLE \(q(to.name)) ADD COLUMN \(columnDef(c, in: to))") }
        }
        for f in from.columns where Same.isDropped(from, to, f) { out.append("ALTER TABLE \(q(to.name)) DROP COLUMN \(q(f.name))") }
        for i in plain(to) where !plain(from).contains(where: { $0.name == i.name && Same.index(i, $0) }) { out.append(createIndex(to.name, i)) }
        return out
    }

    public func normType(_ t: String) -> String {
        t.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
    }
    public func normDefault(_ d: String?) -> String? {
        d.map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "^\\((.*)\\)$", with: "$1", options: .regularExpression).lowercased() }
    }

    // MARK: Schema reading

    public func currentSchema(_ s: any DBSession) async throws -> String { "main" }
    public func listSchemas(_ s: any DBSession) async throws -> [String] { ["main"] }

    public func listObjects(_ s: any DBSession, schema: String) async throws -> DBObjectList {
        var out = DBObjectList()
        for r in try await s.records("SELECT name, type FROM sqlite_schema WHERE type IN ('table', 'view') AND name NOT LIKE 'sqlite_%' ORDER BY name") {
            let n = (r["name"] ?? nil) ?? ""
            if ((r["type"] ?? nil) ?? "") == "view" { out.views.append(.init(name: n)) } else { out.tables.append(.init(name: n)) }
        }
        // Row count: counted directly in small files (SQLite has no catalog estimate)
        for k in out.tables.indices {
            if let c = try? await s.strings("SELECT COUNT(*) FROM \(q(out.tables[k].name))").first { out.tables[k].rows = Int64(c) }
        }
        return out
    }

    public func introspect(_ s: any DBSession, schema: String) async throws -> DBIntrospected {
        var tables: [DBTable] = []
        for row in try await s.records("SELECT name, sql FROM sqlite_schema WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name") {
            if let t = try await table(s, name: (row["name"] ?? nil) ?? "", sql: (row["sql"] ?? nil) ?? "") { tables.append(t) }
        }
        // Foreign keys without a target column: the target table's primary key
        for ti in tables.indices {
            for fi in tables[ti].foreignKeys.indices where tables[ti].foreignKeys[fi].refColumns.isEmpty {
                tables[ti].foreignKeys[fi].refColumns = tables.first { $0.name == tables[ti].foreignKeys[fi].refTable }?.primaryKey ?? []
            }
        }
        let views = try await s.records("SELECT name, sql FROM sqlite_schema WHERE type = 'view' ORDER BY name").map {
            DBView(name: ($0["name"] ?? nil) ?? "", sql: (($0["sql"] ?? nil) ?? "").replacingOccurrences(of: "^[\\s\\S]*?\\bAS\\b\\s*", with: "", options: [.regularExpression, .caseInsensitive]))
        }
        return DBIntrospected(tables: tables, views: views)
    }

    public func describe(_ s: any DBSession, schema: String, table name: String) async throws -> DBTable? {
        guard let sql = try await s.strings("SELECT sql FROM sqlite_schema WHERE type = 'table' AND name = \(stringLiteral(name))").first else { return nil }
        var t = try await table(s, name: name, sql: sql)
        if let tt = t {
            for fi in tt.foreignKeys.indices where tt.foreignKeys[fi].refColumns.isEmpty {
                let ref = try await describePK(s, tt.foreignKeys[fi].refTable)
                t!.foreignKeys[fi].refColumns = ref
            }
        }
        return t
    }

    func describePK(_ s: any DBSession, _ name: String) async throws -> [String] {
        try await s.records("PRAGMA table_info(\(q(name)))").filter { Int(($0["pk"] ?? nil) ?? "0") ?? 0 > 0 }
            .sorted { Int(($0["pk"] ?? nil) ?? "0")! < Int(($1["pk"] ?? nil) ?? "0")! }.map { ($0["name"] ?? nil) ?? "" }
    }

    func table(_ s: any DBSession, name: String, sql: String) async throws -> DBTable? {
        let cols = try await s.records("PRAGMA table_info(\(q(name)))")
        let pk = cols.filter { (Int(($0["pk"] ?? nil) ?? "0") ?? 0) > 0 }
            .sorted { (Int(($0["pk"] ?? nil) ?? "0") ?? 0) < (Int(($1["pk"] ?? nil) ?? "0") ?? 0) }.map { ($0["name"] ?? nil) ?? "" }
        let auto = sql.range(of: "AUTOINCREMENT", options: .caseInsensitive) != nil
        let columns = cols.map { c -> DBColumn in
            let n = (c["name"] ?? nil) ?? "", ty = (c["type"] ?? nil) ?? ""
            let intPk = pk.count == 1 && pk[0] == n && ty.lowercased() == "integer"
            return DBColumn(name: n, type: ty, nullable: ((c["notnull"] ?? nil) ?? "0") == "0" && !intPk,
                            default: c["dflt_value"] ?? nil, autoInc: auto && pk.count == 1 && pk[0] == n, was: n)
        }
        var indexes: [DBIndex] = []
        for ix in try await s.records("PRAGMA index_list(\(q(name)))") {
            let origin = (ix["origin"] ?? nil) ?? ""
            if origin == "pk" { continue }
            let iname = (ix["name"] ?? nil) ?? ""
            let info = try await s.records("PRAGMA index_info(\(q(iname)))").sorted { (Int(($0["seqno"] ?? nil) ?? "0") ?? 0) < (Int(($1["seqno"] ?? nil) ?? "0") ?? 0) }
            let colsOf = info.map { ($0["name"] ?? nil) ?? "" }
            let constraint = origin == "u"
            indexes.append(DBIndex(name: constraint ? "\(name)_\(colsOf.joined(separator: "_"))_key" : iname, columns: colsOf,
                                   unique: ((ix["unique"] ?? nil) ?? "0") == "1", constraint: constraint ? true : nil))
        }
        var byId: [Int: [[String: String?]]] = [:]
        for f in try await s.records("PRAGMA foreign_key_list(\(q(name)))") { byId[Int((f["id"] ?? nil) ?? "0") ?? 0, default: []].append(f) }
        let fks = byId.keys.sorted().map { id -> DBForeignKey in
            let rows = byId[id]!.sorted { (Int(($0["seq"] ?? nil) ?? "0") ?? 0) < (Int(($1["seq"] ?? nil) ?? "0") ?? 0) }
            let ref = (rows[0]["table"] ?? nil) ?? ""
            return DBForeignKey(name: "fk_\(name)_\(ref)_\(id)", columns: rows.map { ($0["from"] ?? nil) ?? "" }, refTable: ref,
                                refColumns: rows.compactMap { $0["to"] ?? nil }.filter { !$0.isEmpty },
                                onDelete: .parse(rows[0]["on_delete"] ?? nil), onUpdate: .parse(rows[0]["on_update"] ?? nil))
        }
        return DBTable(name: name, columns: columns, primaryKey: pk, indexes: indexes, foreignKeys: fks, was: name)
    }

    public func createSQL(_ s: any DBSession, schema: String, table: String) async throws -> String {
        var out = try await s.strings("SELECT sql FROM sqlite_schema WHERE name = \(stringLiteral(table))").first ?? ""
        let idx = try await s.strings("SELECT sql FROM sqlite_schema WHERE type = 'index' AND tbl_name = \(stringLiteral(table)) AND sql IS NOT NULL")
        if !out.isEmpty { out += ";" }
        for i in idx { out += "\n\n" + i + ";" }
        return out + "\n"
    }
}
