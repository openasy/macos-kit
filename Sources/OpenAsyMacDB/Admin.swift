import Foundation

// Users and grants, EXPLAIN. Per system: MySQL / MariaDB: accounts (user@host), schema grants (`db`.*), locking, SHOW
// GRANTS. PostgreSQL: roles (LOGIN, SUPERUSER, CREATEDB, CREATEROLE), table grants in a schema. Redshift: users
// (pg_user), table grants in a schema (has_table_privilege). SQLite: no users. Changes are shown as SQL first
// (passwords masked), then run.

public struct DBAccount: Hashable, Sendable, Identifiable {
    public var user: String
    /// MySQL: the address it may connect from ("%", "localhost", "10.0.%")
    public var host: String?
    public var locked: Bool
    /// PostgreSQL role attributes
    public var attributes: [String: Bool]
    public var id: String { host.map { "\(user)@\($0)" } ?? user }
    public init(user: String, host: String? = nil, locked: Bool = false, attributes: [String: Bool] = [:]) {
        self.user = user; self.host = host; self.locked = locked; self.attributes = attributes
    }
}

/// Grant table: object (a MySQL schema, a PostgreSQL table) × privilege
public struct DBGrantSet: Hashable, Sendable {
    public var granted: Set<String>
    public init(_ g: Set<String> = []) { granted = g }
    public static func key(_ object: String, _ priv: String) -> String { object + "|" + priv }
    public func has(_ object: String, _ priv: String) -> Bool { granted.contains(Self.key(object, priv)) }
    public mutating func set(_ object: String, _ priv: String, _ on: Bool) {
        if on { granted.insert(Self.key(object, priv)) } else { granted.remove(Self.key(object, priv)) }
    }
}

/// A statement to apply: as shown (password masked) and as run
public struct DBMaskedStatement: Hashable, Sendable {
    public var shown: String
    public var real: String
    public init(shown: String, real: String) { self.shown = shown; self.real = real }
}

public protocol DBUserAdmin: Sendable {
    var privileges: [String] { get }
    /// PostgreSQL role attributes; empty elsewhere
    var attributes: [String] { get }
    /// Grant objects are schemas in MySQL, tables in the selected schema elsewhere
    var objectsAreSchemas: Bool { get }
    func accounts(_ s: any DBSession) async throws -> [DBAccount]
    func grants(_ s: any DBSession, account: DBAccount, schema: String) async throws -> DBGrantSet
    /// The account's raw grant lines (MySQL SHOW GRANTS); empty otherwise
    func rawGrants(_ s: any DBSession, account: DBAccount) async throws -> [String]
    func changes(account: DBAccount, schema: String, objects: [String], from: DBGrantSet, to: DBGrantSet,
                 attributes: [String: Bool], newPassword: String?, lock: Bool?) -> [DBMaskedStatement]
    func create(user: String, host: String?, password: String) -> DBMaskedStatement
    func drop(_ a: DBAccount) -> String
}

public extension SQLDialect {
    /// User management on this system
    var userAdmin: (any DBUserAdmin)? {
        switch kind {
        case .mysql, .mariadb: MySQLUserAdmin(d: MySQLDialect(kind: kind))
        case .postgres: PostgresUserAdmin(d: PostgresDialect(), redshift: false)
        case .redshift: PostgresUserAdmin(d: PostgresDialect(), redshift: true)
        case .sqlite: nil
        }
    }
}

let passwordMask = "'••••••••'"

struct MySQLUserAdmin: DBUserAdmin {
    let d: MySQLDialect
    var privileges: [String] { ["SELECT", "INSERT", "UPDATE", "DELETE", "CREATE", "ALTER", "DROP", "INDEX", "REFERENCES", "CREATE VIEW", "SHOW VIEW", "TRIGGER", "EXECUTE"] }
    var attributes: [String] { [] }
    var objectsAreSchemas: Bool { true }

    func who(_ a: DBAccount) -> String { d.stringLiteral(a.user) + "@" + d.stringLiteral(a.host ?? "%") }

    func accounts(_ s: any DBSession) async throws -> [DBAccount] {
        let rows: [[String: String?]]
        do { rows = try await s.records("SELECT User AS u, Host AS h, account_locked AS l FROM mysql.user ORDER BY User, Host") } catch {
            rows = try await s.records("SELECT User AS u, Host AS h FROM mysql.user ORDER BY User, Host")
        }
        return rows.map { DBAccount(user: ($0["u"] ?? nil) ?? "", host: ($0["h"] ?? nil) ?? "%", locked: (($0["l"] ?? nil) ?? "") == "Y") }
    }

    func grants(_ s: any DBSession, account: DBAccount, schema: String) async throws -> DBGrantSet {
        let g = "'" + account.user.replacingOccurrences(of: "'", with: "''") + "'@'" + (account.host ?? "%").replacingOccurrences(of: "'", with: "''") + "'"
        var set = DBGrantSet()
        for r in try await s.records("SELECT TABLE_SCHEMA AS s, PRIVILEGE_TYPE AS p FROM information_schema.SCHEMA_PRIVILEGES WHERE GRANTEE = \(d.stringLiteral(g))") {
            set.set((r["s"] ?? nil) ?? "", (r["p"] ?? nil) ?? "", true)
        }
        return set
    }

    func rawGrants(_ s: any DBSession, account: DBAccount) async throws -> [String] {
        try await s.strings("SHOW GRANTS FOR \(who(account))")
    }

    func changes(account a: DBAccount, schema: String, objects: [String], from: DBGrantSet, to: DBGrantSet,
                 attributes: [String: Bool], newPassword: String?, lock: Bool?) -> [DBMaskedStatement] {
        var out: [DBMaskedStatement] = []
        for o in objects {
            let add = privileges.filter { to.has(o, $0) && !from.has(o, $0) }
            let rem = privileges.filter { !to.has(o, $0) && from.has(o, $0) }
            if !add.isEmpty { let s = "GRANT \(add.joined(separator: ", ")) ON \(d.q(o)).* TO \(who(a))"; out.append(.init(shown: s, real: s)) }
            if !rem.isEmpty { let s = "REVOKE \(rem.joined(separator: ", ")) ON \(d.q(o)).* FROM \(who(a))"; out.append(.init(shown: s, real: s)) }
        }
        if let p = newPassword, !p.isEmpty {
            let head = "ALTER USER \(who(a)) IDENTIFIED BY "
            out.append(.init(shown: head + passwordMask, real: head + d.stringLiteral(p)))
        }
        if let lock, lock != a.locked {
            let s = "ALTER USER \(who(a)) ACCOUNT \(lock ? "LOCK" : "UNLOCK")"
            out.append(.init(shown: s, real: s))
        }
        return out
    }

    func create(user: String, host: String?, password: String) -> DBMaskedStatement {
        let head = "CREATE USER \(who(DBAccount(user: user, host: host ?? "%"))) IDENTIFIED BY "
        return .init(shown: head + passwordMask, real: head + d.stringLiteral(password))
    }

    func drop(_ a: DBAccount) -> String { "DROP USER \(who(a))" }
}

struct PostgresUserAdmin: DBUserAdmin {
    let d: PostgresDialect
    let redshift: Bool
    var privileges: [String] { redshift ? ["SELECT", "INSERT", "UPDATE", "DELETE", "REFERENCES"] : ["SELECT", "INSERT", "UPDATE", "DELETE", "TRUNCATE", "REFERENCES", "TRIGGER"] }
    var attributes: [String] { redshift ? ["CREATEDB", "CREATEUSER"] : ["LOGIN", "SUPERUSER", "CREATEDB", "CREATEROLE"] }
    var objectsAreSchemas: Bool { false }

    func accounts(_ s: any DBSession) async throws -> [DBAccount] {
        if redshift {
            return try await s.records("SELECT usename AS u, usecreatedb AS cdb, usesuper AS su FROM pg_user ORDER BY usename").map {
                DBAccount(user: ($0["u"] ?? nil) ?? "", attributes: ["CREATEDB": (($0["cdb"] ?? nil) ?? "") == "t", "CREATEUSER": (($0["su"] ?? nil) ?? "") == "t"])
            }
        }
        return try await s.records("SELECT rolname AS u, rolcanlogin AS login, rolsuper AS su, rolcreatedb AS cdb, rolcreaterole AS cr FROM pg_roles WHERE rolname !~ '^pg_' ORDER BY rolname").map { r in
            let b = { (k: String) in ((r[k] ?? nil) ?? "") == "t" }
            return DBAccount(user: (r["u"] ?? nil) ?? "", attributes:["LOGIN": b("login"), "SUPERUSER": b("su"), "CREATEDB": b("cdb"), "CREATEROLE": b("cr")])
        }
    }

    func grants(_ s: any DBSession, account: DBAccount, schema: String) async throws -> DBGrantSet {
        var set = DBGrantSet()
        if redshift {
            let tables = try await s.strings("SELECT table_name FROM information_schema.tables WHERE table_schema = \(d.stringLiteral(schema)) AND table_type = 'BASE TABLE'")
            for t in tables {
                for p in privileges {
                    let q = "SELECT has_table_privilege(\(d.stringLiteral(account.user)), \(d.stringLiteral(d.q(schema) + "." + d.q(t))), \(d.stringLiteral(p)))"
                    if try await s.strings(q).first == "t" { set.set(t, p, true) }
                }
            }
            return set
        }
        for r in try await s.records("SELECT table_name AS s, privilege_type AS p FROM information_schema.role_table_grants WHERE grantee = \(d.stringLiteral(account.user)) AND table_schema = \(d.stringLiteral(schema))") {
            set.set((r["s"] ?? nil) ?? "", (r["p"] ?? nil) ?? "", true)
        }
        return set
    }

    func rawGrants(_ s: any DBSession, account: DBAccount) async throws -> [String] { [] }

    func changes(account a: DBAccount, schema: String, objects: [String], from: DBGrantSet, to: DBGrantSet,
                 attributes: [String: Bool], newPassword: String?, lock: Bool?) -> [DBMaskedStatement] {
        var out: [DBMaskedStatement] = []
        let who = d.q(a.user)
        for o in objects {
            let on = "TABLE \(d.q(schema)).\(d.q(o))"
            let add = privileges.filter { to.has(o, $0) && !from.has(o, $0) }
            let rem = privileges.filter { !to.has(o, $0) && from.has(o, $0) }
            if !add.isEmpty { let s = "GRANT \(add.joined(separator: ", ")) ON \(on) TO \(who)"; out.append(.init(shown: s, real: s)) }
            if !rem.isEmpty { let s = "REVOKE \(rem.joined(separator: ", ")) ON \(on) FROM \(who)"; out.append(.init(shown: s, real: s)) }
        }
        let verb = redshift ? "ALTER USER" : "ALTER ROLE"
        for attr in self.attributes where (attributes[attr] ?? false) != (a.attributes[attr] ?? false) {
            let s = "\(verb) \(who) \((attributes[attr] ?? false) ? "" : "NO")\(attr)"
            out.append(.init(shown: s, real: s))
        }
        if let p = newPassword, !p.isEmpty {
            let head = "\(verb) \(who) PASSWORD "
            out.append(.init(shown: head + passwordMask, real: head + d.stringLiteral(p)))
        }
        if !redshift, let lock, lock == (a.attributes["LOGIN"] ?? true) {
            let s = "ALTER ROLE \(who) \(lock ? "NOLOGIN" : "LOGIN")"
            out.append(.init(shown: s, real: s))
        }
        return out
    }

    func create(user: String, host: String?, password: String) -> DBMaskedStatement {
        let head = redshift ? "CREATE USER \(d.q(user)) PASSWORD " : "CREATE ROLE \(d.q(user)) LOGIN PASSWORD "
        return .init(shown: head + passwordMask, real: head + d.stringLiteral(password))
    }

    func drop(_ a: DBAccount) -> String { redshift ? "DROP USER \(d.q(a.user))" : "DROP ROLE \(d.q(a.user))" }
}

// MARK: EXPLAIN

/// A node of a query plan (a tree). Built from the system's text output; detail lines are in `detail`.
public struct DBPlanNode: Identifiable, Hashable, Sendable {
    public var id = DBID.make()
    public var title: String
    /// Cost and row estimate ("cost=0.29..8.31 rows=1", MySQL "rows=24318 · type=ALL")
    public var estimate: String
    public var detail: [String]
    public var children: [DBPlanNode]
    public init(title: String, estimate: String = "", detail: [String] = [], children: [DBPlanNode] = []) {
        self.title = title; self.estimate = estimate; self.detail = detail; self.children = children
    }
}

public enum DBExplain {
    /// The statement that asks for the plan. `analyze`: really runs the query (suggested for read-only statements
    /// only).
    public static func sql(_ d: any SQLDialect, _ statement: String, analyze: Bool) -> String {
        switch d.kind {
        case .postgres: "EXPLAIN \(analyze ? "(ANALYZE, BUFFERS) " : "")\(statement)"
        case .redshift: "EXPLAIN \(statement)"
        case .mysql, .mariadb: analyze ? "EXPLAIN ANALYZE \(statement)" : "EXPLAIN \(statement)"
        case .sqlite: "EXPLAIN QUERY PLAN \(statement)"
        }
    }

    /// Turns the result into a tree
    public static func parse(_ d: any SQLDialect, _ r: DBResult) -> [DBPlanNode] {
        switch d.kind {
        case .postgres, .redshift: return parseIndented(r.rows.compactMap { $0.first?.text })
        case .sqlite: return parseSQLite(r)
        case .mysql, .mariadb:
            // EXPLAIN ANALYZE as one text column (a tree), EXPLAIN as a table
            if r.columns.count == 1, let text = r.rows.first?.first?.text { return parseIndented(text.components(separatedBy: "\n")) }
            return parseMySQLTable(r)
        }
    }

    /// PostgreSQL and MySQL tree text: lines starting with "->" are nodes, nested by indentation; the rest is detail
    static func parseIndented(_ lines: [String]) -> [DBPlanNode] {
        struct Frame { var indent: Int; var node: DBPlanNode }
        var roots: [DBPlanNode] = []
        var stack: [Frame] = []
        func popTo(_ indent: Int) {
            while let last = stack.last, last.indent >= indent {
                stack.removeLast()
                if stack.isEmpty { roots.append(last.node) } else { stack[stack.count - 1].node.children.append(last.node) }
            }
        }
        for line in lines where !line.trimmingCharacters(in: .whitespaces).isEmpty {
            let indent = line.prefix { $0 == " " }.count
            var body = line.trimmingCharacters(in: .whitespaces)
            let isNode = body.hasPrefix("->") || stack.isEmpty
            if isNode {
                if body.hasPrefix("->") { body = String(body.dropFirst(2)).trimmingCharacters(in: .whitespaces) }
                var title = body, est = ""
                if let r = body.range(of: "  (") ?? body.range(of: " (cost=") ?? body.range(of: " (actual") {
                    title = String(body[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
                    est = String(body[r.lowerBound...]).trimmingCharacters(in: CharacterSet(charactersIn: " ()"))
                }
                popTo(indent)
                stack.append(Frame(indent: indent, node: DBPlanNode(title: title, estimate: est)))
            } else if !stack.isEmpty {
                stack[stack.count - 1].node.detail.append(body)
            }
        }
        popTo(-1)
        return roots
    }

    static func parseSQLite(_ r: DBResult) -> [DBPlanNode] {
        let idI = r.columns.firstIndex { $0.name == "id" } ?? 0
        let parI = r.columns.firstIndex { $0.name == "parent" } ?? 1
        let detI = r.columns.firstIndex { $0.name == "detail" } ?? 3
        var nodes: [String: DBPlanNode] = [:]
        var parent: [String: String] = [:]
        var order: [String] = []
        for row in r.rows where row.count > max(idI, parI, detI) {
            let id = row[idI].text ?? "", p = row[parI].text ?? "0"
            nodes[id] = DBPlanNode(title: row[detI].text ?? "")
            parent[id] = p
            order.append(id)
        }
        func build(_ id: String) -> DBPlanNode {
            var n = nodes[id]!
            n.children = order.filter { parent[$0] == id }.map(build)
            return n
        }
        return order.filter { parent[$0] == "0" || nodes[parent[$0] ?? ""] == nil }.map(build)
    }

    static func parseMySQLTable(_ r: DBResult) -> [DBPlanNode] {
        let names = r.columns.map { $0.name.lowercased() }
        func v(_ row: [DBValue], _ k: String) -> String? { names.firstIndex(of: k).flatMap { row[$0].text } }
        return r.rows.map { row in
            let title = [v(row, "select_type"), v(row, "table")].compactMap { $0 }.joined(separator: " · ")
            let est = [v(row, "type").map { "type=\($0)" }, v(row, "rows").map { "rows=\($0)" }, v(row, "filtered").map { "filtered=\($0)%" }]
                .compactMap { $0 }.joined(separator: " · ")
            let detail = [v(row, "key").map { "key: \($0)" }, v(row, "possible_keys").map { "possible_keys: \($0)" }, v(row, "extra").map { "Extra: \($0)" }]
                .compactMap { $0 }
            return DBPlanNode(title: title.isEmpty ? "?" : title, estimate: est, detail: detail)
        }
    }
}
