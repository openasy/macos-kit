import Foundation

/// The difference between two schemas. `source` is the wanted state, `target` the current one (the side that changes).
/// Every difference is a change the user picks one by one; a script is made from the picked ones. Dropping objects that
/// are in the target but not in the source is not picked by default.
public struct DBChange: Identifiable, Hashable, Sendable {
    public enum Kind: String, Sendable { case createTable, dropTable, alterTable, createView, dropView, replaceView }
    public enum Risk: Int, Sendable, Comparable {
        case low, medium, high
        public static func < (a: Risk, b: Risk) -> Bool { a.rawValue < b.rawValue }
    }
    public enum Detail: Hashable, Sendable {
        case addColumn(String), dropColumn(String), renameColumn(from: String, to: String)
        case changeColumn(String, from: String, to: String), primaryKey(from: String, to: String)
        case addIndex(String), dropIndex(String), addFk(String), dropFk(String), comment
        case renameTable(from: String, to: String)
    }
    public var id: String
    public var kind: Kind
    /// The object's name in the wanted state
    public var object: String
    public var details: [Detail]
    public var risk: Risk
    public var sql: [String]
    public var selected: Bool
    /// Both sides' definitions, for showing them side by side
    public var sourceTable: DBTable?
    public var targetTable: DBTable?
    public var sourceView: DBView?
    public var targetView: DBView?
}

public enum DBDiff {
    static func colSummary(_ c: DBColumn) -> String {
        [c.type, c.nullable ? "NULL" : "NOT NULL", c.default.map { "DEFAULT \($0)" } ?? "", c.autoInc ? "AUTO" : "", c.extra ?? ""]
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    static func tableDetails(_ d: any SQLDialect, _ from: DBTable, _ to: DBTable) -> [DBChange.Detail] {
        var out: [DBChange.Detail] = []
        if from.name != to.name { out.append(.renameTable(from: from.name, to: to.name)) }
        for c in to.columns {
            guard let s = Same.source(from, c) else { out.append(.addColumn(c.name)); continue }
            if s.name != c.name { out.append(.renameColumn(from: s.name, to: c.name)) }
            var r = s; r.name = c.name
            if !Same.column(d, r, c) { out.append(.changeColumn(c.name, from: colSummary(s), to: colSummary(c))) }
        }
        for f in from.columns where Same.isDropped(from, to, f) { out.append(.dropColumn(f.name)) }
        if from.primaryKey != Same.pkInSourceNames(from, to) {
            out.append(.primaryKey(from: from.primaryKey.joined(separator: ", "), to: to.primaryKey.joined(separator: ", ")))
        }
        for i in from.indexes where !to.indexes.contains(where: { $0.name == i.name && Same.index(i, $0) }) { out.append(.dropIndex(i.name)) }
        for i in to.indexes where !from.indexes.contains(where: { $0.name == i.name && Same.index(i, $0) }) { out.append(.addIndex(i.name)) }
        for f in from.foreignKeys where !to.foreignKeys.contains(where: { $0.name == f.name && Same.fk(f, $0) }) { out.append(.dropFk(f.name)) }
        for f in to.foreignKeys where !from.foreignKeys.contains(where: { $0.name == f.name && Same.fk(f, $0) }) { out.append(.addFk(f.name)) }
        if (from.comment ?? "") != (to.comment ?? "") { out.append(.comment) }
        return out
    }

    static func risk(_ details: [DBChange.Detail]) -> DBChange.Risk {
        if details.contains(where: { if case .dropColumn = $0 { true } else { false } }) { return .high }
        if details.contains(where: {
            switch $0 { case .changeColumn, .primaryKey, .dropFk, .addFk: true; default: false }
        }) { return .medium }
        return .low
    }

    /// Sorts by foreign key dependency: a referenced table is created first
    public static func byDependency(_ tables: [DBTable]) -> [DBTable] {
        let names = Set(tables.map(\.name))
        var done = Set<String>()
        var out: [DBTable] = []
        func visit(_ t: DBTable, _ stack: inout Set<String>) {
            if done.contains(t.name) || stack.contains(t.name) { return }
            stack.insert(t.name)
            for f in t.foreignKeys where names.contains(f.refTable) && f.refTable != t.name {
                if let dep = tables.first(where: { $0.name == f.refTable }) { visit(dep, &stack) }
            }
            done.insert(t.name)
            out.append(t)
        }
        for t in tables { var s = Set<String>(); visit(t, &s) }
        return out
    }

    static func norm(_ s: String) -> String {
        s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .replacingOccurrences(of: ";\\s*$", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces).lowercased()
    }

    public static func compare(_ d: any SQLDialect, source: DBIntrospected, target: DBIntrospected) -> [DBChange] {
        var out: [DBChange] = []
        var matched = Set<String>()
        var created: [DBTable] = []
        for t in source.tables {
            guard let cur = target.tables.first(where: { $0.name == (t.was ?? t.name) }) ?? target.tables.first(where: { $0.name == t.name }) else {
                created.append(t); continue
            }
            matched.insert(cur.name)
            let details = tableDetails(d, cur, t)
            if details.isEmpty { continue }
            var sql: [String] = []
            if cur.name != t.name { sql.append(d.renameTable(cur.name, t.name)) }
            var renamed = cur; renamed.name = t.name
            sql += d.alterTable(from: renamed, to: t)
            out.append(DBChange(id: "t:\(t.name)", kind: .alterTable, object: t.name, details: details, risk: risk(details), sql: sql,
                                selected: true, sourceTable: t, targetTable: cur))
        }
        for t in byDependency(created) {
            out.append(DBChange(id: "t:\(t.name)", kind: .createTable, object: t.name, details: [], risk: .low, sql: d.createTable(t),
                                selected: true, sourceTable: t))
        }
        for t in target.tables where !matched.contains(t.name) {
            out.append(DBChange(id: "d:\(t.name)", kind: .dropTable, object: t.name, details: [], risk: .high, sql: [d.dropTable(t.name)],
                                selected: false, targetTable: t))
        }
        for v in source.views {
            if let cur = target.views.first(where: { $0.name == v.name }) {
                if norm(cur.sql) != norm(v.sql) {
                    out.append(DBChange(id: "v:\(v.name)", kind: .replaceView, object: v.name, details: [], risk: .low,
                                        sql: [d.dropView(v.name), d.createView(v)], selected: true, sourceView: v, targetView: cur))
                }
            } else {
                out.append(DBChange(id: "v:\(v.name)", kind: .createView, object: v.name, details: [], risk: .low, sql: [d.createView(v)],
                                    selected: true, sourceView: v))
            }
        }
        for v in target.views where !source.views.contains(where: { $0.name == v.name }) {
            out.append(DBChange(id: "dv:\(v.name)", kind: .dropView, object: v.name, details: [], risk: .medium, sql: [d.dropView(v.name)],
                                selected: false, targetView: v))
        }
        return out
    }

    /// The script for the picked changes (selecting the target schema plus the dialect's wrapping)
    public static func script(_ d: any SQLDialect, schema: String?, changes: [DBChange]) -> [String] {
        let body = changes.filter(\.selected).flatMap(\.sql)
        if body.isEmpty { return [] }
        let use = schema.flatMap { d.useSchema($0) }
        return (use.map { [$0] } ?? []) + d.wrap(body)
    }
}
