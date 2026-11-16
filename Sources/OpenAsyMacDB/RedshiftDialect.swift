import Foundation

/// Amazon Redshift: the PostgreSQL wire protocol, a catalog from PostgreSQL 8.0. No string_agg, unnest ... WITH
/// ORDINALITY or attidentity; no indexes. Schema reading relies on information_schema and pg_table_def. DDL is
/// PostgreSQL's (IDENTITY written the Redshift way).
public struct RedshiftDialect: SQLDialect {
    let pg = PostgresDialect()
    public init() {}
    public var kind: DBKind { .redshift }
    public var transactionalDDL: Bool { true }
    public var rowIdentity: String? { nil }
    public var typeHints: [String] {
        ["integer", "bigint", "smallint", "boolean", "decimal(12,2)", "real", "double precision", "varchar(256)", "char(36)", "date",
         "timestamp", "timestamptz", "super"]
    }

    public func q(_ n: String) -> String { pg.q(n) }
    public func literal(_ v: DBValue) -> String {
        if case .binary(let d) = v { return "from_hex('" + d.map { String(format: "%02x", $0) }.joined() + "')" }
        return pg.literal(v)
    }

    public func columnDef(_ c: DBColumn, in t: DBTable) -> String {
        var s = "\(q(c.name)) \(c.type)"
        if c.autoInc { s += " IDENTITY(1,1)" }
        if !c.nullable { s += " NOT NULL" }
        if let d = c.default, !d.isEmpty, !c.autoInc { s += " DEFAULT \(d)" }
        return s
    }
    public func createTable(_ t: DBTable) -> [String] {
        var parts = t.columns.map { "  " + columnDef($0, in: t) }
        if !t.primaryKey.isEmpty { parts.append("  PRIMARY KEY (\(t.primaryKey.map(q).joined(separator: ", ")))") }
        for f in t.foreignKeys { parts.append("  " + fkClause(f)) }
        return ["CREATE TABLE \(q(t.name)) (\n\(parts.joined(separator: ",\n"))\n)"] + pg.comments(t)
    }
    public func dropTable(_ n: String) -> String { pg.dropTable(n) }
    public func renameTable(_ a: String, _ b: String) -> String { pg.renameTable(a, b) }
    /// Redshift has no indexes (sort keys are separate); no index statements are made
    public func createIndex(_ t: String, _ i: DBIndex) -> String { "-- Redshift: no index \(q(i.name))" }
    public func dropIndex(_ t: String, _ i: DBIndex) -> String { "-- Redshift: no index \(q(i.name))" }
    public func alterTable(from: DBTable, to: DBTable) -> [String] {
        // Redshift's ALTER COLUMN TYPE only grows a VARCHAR; NOT NULL does not change. Other differences use
        // PostgreSQL's syntax.
        pg.alterTable(from: from, to: to).filter { !$0.contains(" INDEX ") }
            .map { $0.replacingOccurrences(of: " USING \"[^\"]+\"::[^ ]+$", with: "", options: .regularExpression) }
    }
    public func createView(_ v: DBView) -> String { pg.createView(v) }
    public func dropView(_ n: String) -> String { pg.dropView(n) }
    public func useSchema(_ n: String) -> String? { pg.useSchema(n) }
    public func wrap(_ s: [String]) -> [String] { pg.wrap(s) }
    public func normType(_ t: String) -> String {
        pg.normType(t).replacingOccurrences(of: "^character varying", with: "varchar", options: .regularExpression)
    }
    public func normDefault(_ d: String?) -> String? { pg.normDefault(d) }

    public func currentSchema(_ s: any DBSession) async throws -> String { try await s.strings("SELECT current_schema()").first ?? "public" }

    public func listSchemas(_ s: any DBSession) async throws -> [String] {
        try await s.strings("SELECT nspname FROM pg_namespace WHERE nspname NOT LIKE 'pg\\_%' AND nspname <> 'information_schema' ORDER BY nspname")
    }

    public func listObjects(_ s: any DBSession, schema: String) async throws -> DBObjectList {
        let sch = stringLiteral(schema)
        var out = DBObjectList()
        for r in try await s.records("SELECT table_name AS n, table_type AS k FROM information_schema.tables WHERE table_schema = \(sch) ORDER BY table_name") {
            let n = (r["n"] ?? nil) ?? ""
            if ((r["k"] ?? nil) ?? "") == "VIEW" { out.views.append(.init(name: n)) } else { out.tables.append(.init(name: n)) }
        }
        // svv_table_info: estimated rows (stays empty without the privilege)
        if let est = try? await s.records("SELECT \"table\" AS t, tbl_rows AS r FROM svv_table_info WHERE \"schema\" = \(sch)") {
            let m = Dictionary(est.map { (($0["t"] ?? nil) ?? "", (($0["r"] ?? nil) ?? "").split(separator: ".").first.flatMap { Int64($0) }) }, uniquingKeysWith: { a, _ in a })
            for k in out.tables.indices { out.tables[k].rows = m[out.tables[k].name] ?? nil }
        }
        return out
    }

    public func introspect(_ s: any DBSession, schema: String) async throws -> DBIntrospected { try await introspect(s, schema: schema, only: nil) }
    public func describe(_ s: any DBSession, schema: String, table: String) async throws -> DBTable? {
        try await introspect(s, schema: schema, only: table).tables.first
    }

    func introspect(_ s: any DBSession, schema: String, only: String?) async throws -> DBIntrospected {
        let sch = stringLiteral(schema)
        let one = only.map { " AND table_name = \(stringLiteral($0))" } ?? ""
        var map: [String: DBTable] = [:]
        var order: [String] = []
        for t in try await s.strings("SELECT table_name FROM information_schema.tables WHERE table_schema = \(sch) AND table_type = 'BASE TABLE'\(one) ORDER BY table_name") {
            map[t] = DBTable(name: t, was: t); order.append(t)
        }
        for c in try await s.records("""
            SELECT table_name AS t, column_name AS n, data_type AS ty, character_maximum_length AS len, numeric_precision AS p, numeric_scale AS sc,
                   is_nullable AS nu, column_default AS d
            FROM information_schema.columns WHERE table_schema = \(sch)\(one) ORDER BY table_name, ordinal_position
            """) {
            let tn = (c["t"] ?? nil) ?? ""
            guard map[tn] != nil else { continue }
            var ty = pg.shortType((c["ty"] ?? nil) ?? "")
            if let len = c["len"] ?? nil, !len.isEmpty, ty.hasPrefix("varchar") || ty.hasPrefix("char") { ty += "(\(len))" }
            if ty == "numeric", let p = c["p"] ?? nil, let sc = c["sc"] ?? nil { ty = "numeric(\(p),\(sc))" }
            let d = c["d"] ?? nil
            let ident = d.map { $0.lowercased().contains("identity") } ?? false
            let n = (c["n"] ?? nil) ?? ""
            map[tn]!.columns.append(DBColumn(name: n, type: ty, nullable: ((c["nu"] ?? nil) ?? "") == "YES", default: ident ? nil : d, autoInc: ident, was: n))
        }
        for r in try await s.records("""
            SELECT tc.table_name AS t, tc.constraint_name AS n, tc.constraint_type AS ty, kcu.column_name AS c
            FROM information_schema.table_constraints tc
            JOIN information_schema.key_column_usage kcu ON kcu.constraint_name = tc.constraint_name AND kcu.table_schema = tc.table_schema
            WHERE tc.table_schema = \(sch) AND tc.constraint_type IN ('PRIMARY KEY', 'UNIQUE')\(one.replacingOccurrences(of: "table_name", with: "tc.table_name"))
            ORDER BY tc.table_name, tc.constraint_name, kcu.ordinal_position
            """) {
            let tn = (r["t"] ?? nil) ?? ""
            guard map[tn] != nil else { continue }
            let col = (r["c"] ?? nil) ?? "", n = (r["n"] ?? nil) ?? ""
            if ((r["ty"] ?? nil) ?? "") == "PRIMARY KEY" { map[tn]!.primaryKey.append(col); map[tn]!.pkName = n } else if let k = map[tn]!.indexes.firstIndex(where: { $0.name == n }) {
                map[tn]!.indexes[k].columns.append(col)
            } else { map[tn]!.indexes.append(DBIndex(name: n, columns: [col], unique: true, constraint: true)) }
        }
        var views: [DBView] = []
        if only == nil {
            views = try await s.records("SELECT viewname AS n, definition AS d FROM pg_views WHERE schemaname = \(sch) ORDER BY viewname").map {
                DBView(name: ($0["n"] ?? nil) ?? "", sql: (($0["d"] ?? nil) ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        return DBIntrospected(tables: order.compactMap { map[$0] }, views: views)
    }

    public func createSQL(_ s: any DBSession, schema: String, table: String) async throws -> String {
        guard let t = try await describe(s, schema: schema, table: table) else { return "" }
        return scriptText(createTable(t))
    }
}
