import XCTest
@testable import OpenAsyMacDB

final class EditSQLTests: XCTestCase {
    let pg = PostgresDialect(), my = MySQLDialect(), maria = MySQLDialect(kind: .mariadb), lite = SQLiteDialect(), rs = RedshiftDialect()

    func testQuoting() {
        XCTAssertEqual(pg.q("a\"b"), "\"a\"\"b\"")
        XCTAssertEqual(my.q("a`b"), "`a``b`")
        XCTAssertEqual(lite.q("sel ect"), "\"sel ect\"")
        XCTAssertEqual(pg.qualified("public", "orders"), "\"public\".\"orders\"")
        XCTAssertEqual(lite.qualified("main", "orders"), "\"orders\"")
    }

    func testLiterals() {
        XCTAssertEqual(pg.literal(.text("O'Brien")), "'O''Brien'")
        XCTAssertEqual(pg.literal(.text("a\\b")), "'a\\b'")              // standard_conforming_strings
        XCTAssertEqual(my.literal(.text("a\\b'c")), "'a\\\\b''c'")       // MySQL: backslash escapes
        XCTAssertEqual(my.literal(.null), "NULL")
        XCTAssertEqual(my.literal(.binary(Data([0, 255]))), "X'00FF'")
        XCTAssertEqual(lite.literal(.binary(Data([1, 2]))), "X'0102'")
        XCTAssertEqual(pg.literal(.binary(Data([1, 2]))), "'\\x0102'::bytea")
        XCTAssertEqual(rs.literal(.binary(Data([1]))), "from_hex('01')")
    }

    func testUpdatePerDialect() {
        let key = DBRowKey(columns: ["id"], values: [.text("10412")])
        let e = DBRowEdit.update(key: key, set: ["status": .text("delivered"), "note": .null])
        let order = ["id", "status", "note"]
        XCTAssertEqual(pg.editSQL(e, schema: "public", table: "orders", order: order),
                       "UPDATE \"public\".\"orders\" SET \"status\" = 'delivered', \"note\" = NULL WHERE \"id\" = '10412'")
        XCTAssertEqual(my.editSQL(e, schema: "shop", table: "orders", order: order),
                       "UPDATE `shop`.`orders` SET `status` = 'delivered', `note` = NULL WHERE `id` = '10412'")
        XCTAssertEqual(lite.editSQL(e, schema: "main", table: "orders", order: order),
                       "UPDATE \"orders\" SET \"status\" = 'delivered', \"note\" = NULL WHERE \"id\" = '10412'")
    }

    func testInsertAndDefaults() {
        let e = DBRowEdit.insert(values: ["customer_id": .text("2207"), "total": .text("0.00")])
        XCTAssertEqual(pg.editSQL(e, schema: "public", table: "orders", order: ["customer_id", "total"]),
                       "INSERT INTO \"public\".\"orders\" (\"customer_id\", \"total\") VALUES ('2207', '0.00')")
        XCTAssertEqual(pg.editSQL(.insert(values: [:]), schema: nil, table: "t"), "INSERT INTO \"t\" DEFAULT VALUES")
        XCTAssertEqual(my.editSQL(.insert(values: [:]), schema: nil, table: "t"), "INSERT INTO `t` () VALUES ()")
        XCTAssertEqual(lite.editSQL(.insert(values: [:]), schema: "main", table: "t"), "INSERT INTO \"t\" DEFAULT VALUES")
    }

    func testDeleteWithoutPrimaryKey() {
        let all = DBRowKey(columns: ["a", "b"], values: [.text("x"), .null], allColumns: true)
        XCTAssertEqual(my.editSQL(.delete(key: all), schema: nil, table: "t"), "DELETE FROM `t` WHERE `a` = 'x' AND `b` IS NULL LIMIT 1")
        XCTAssertEqual(maria.editSQL(.delete(key: all), schema: nil, table: "t"), "DELETE FROM `t` WHERE `a` = 'x' AND `b` IS NULL LIMIT 1")
        // PostgreSQL and SQLite with the hidden row id
        let ctid = DBRowKey(columns: ["ctid"], values: [.text("(0,3)")])
        XCTAssertEqual(pg.editSQL(.delete(key: ctid), schema: "public", table: "t"), "DELETE FROM \"public\".\"t\" WHERE \"ctid\" = '(0,3)'")
        let rowid = DBRowKey(columns: ["rowid"], values: [.text("7")])
        XCTAssertEqual(lite.editSQL(.delete(key: rowid), schema: "main", table: "t"), "DELETE FROM \"t\" WHERE \"rowid\" = '7'")
    }

    func testCompositeKeyAndInjection() {
        let key = DBRowKey(columns: ["order_id", "product_id"], values: [.text("1"), .text("2'; DROP TABLE x; --")])
        XCTAssertEqual(pg.editSQL(.delete(key: key), schema: nil, table: "order_items"),
                       "DELETE FROM \"order_items\" WHERE \"order_id\" = '1' AND \"product_id\" = '2''; DROP TABLE x; --'")
    }

    func testFiltersAndPaging() {
        let f = [DBFilter(column: "status", op: .eq, value: "shipped"), DBFilter(column: "note", op: .isNull),
                 DBFilter(column: "name", op: .contains, value: "50%")]
        XCTAssertEqual(pg.filterSQL(f), "\"status\" = 'shipped' AND \"note\" IS NULL AND CAST(\"name\" AS TEXT) ILIKE '%50\\%%' ESCAPE '\\'")
        XCTAssertEqual(my.filterSQL(f), "`status` = 'shipped' AND `note` IS NULL AND `name` LIKE '%50\\%%'")
        XCTAssertEqual(pg.selectPage(schema: "public", table: "orders", filters: [], sort: ("id", false), limit: 500, offset: 1000, withRowIdentity: true),
                       "SELECT ctid::text AS \"__openasy_rowid\", * FROM \"public\".\"orders\" ORDER BY \"id\" DESC LIMIT 500 OFFSET 1000")
        XCTAssertEqual(lite.selectPage(schema: "main", table: "t", filters: [], sort: nil, limit: 10, offset: 0, withRowIdentity: true),
                       "SELECT rowid AS \"__openasy_rowid\", * FROM \"t\" LIMIT 10 OFFSET 0")
        XCTAssertEqual(my.selectPage(schema: "s", table: "t", filters: [], sort: nil, limit: 10, offset: 0, withRowIdentity: true),
                       "SELECT * FROM `s`.`t` LIMIT 10 OFFSET 0")
    }
}

final class DDLTests: XCTestCase {
    func orders() -> DBTable {
        DBTable(name: "orders", columns: [
            DBColumn(name: "id", type: "integer", nullable: false, autoInc: true, was: "id"),
            DBColumn(name: "status", type: "varchar(20)", nullable: false, default: "'new'", was: "status"),
            DBColumn(name: "note", type: "text", was: "note"),
        ], primaryKey: ["id"], indexes: [DBIndex(name: "orders_status_idx", columns: ["status"], unique: false)], was: "orders")
    }

    func testPostgresAlter() {
        let from = orders()
        var to = from
        to.columns[1].type = "varchar(32)"
        to.columns[2].name = "remark"           // rename (was = note)
        to.columns.append(DBColumn(name: "shipped_at", type: "timestamptz"))
        to.indexes = []
        let s = PostgresDialect().alterTable(from: from, to: to)
        XCTAssertEqual(s, [
            "DROP INDEX \"orders_status_idx\"",
            "ALTER TABLE \"orders\" ALTER COLUMN \"status\" TYPE varchar(32) USING \"status\"::varchar(32)",
            "ALTER TABLE \"orders\" RENAME COLUMN \"note\" TO \"remark\"",
            "ALTER TABLE \"orders\" ADD COLUMN \"shipped_at\" timestamptz",
        ])
    }

    func testMySQLAlter() {
        var from = orders()
        from.columns[0].type = "int"
        var to = from
        to.columns[1].type = "varchar(32)"
        to.columns.removeLast()
        let s = MySQLDialect().alterTable(from: from, to: to)
        XCTAssertEqual(s, ["ALTER TABLE `orders`\n  CHANGE COLUMN `status` `status` varchar(32) NOT NULL DEFAULT 'new',\n  DROP COLUMN `note`"])
    }

    func testSQLiteRebuildOnTypeChange() {
        var from = orders()
        from.columns[0].autoInc = false
        var to = from
        to.columns[1].type = "TEXT"
        let s = SQLiteDialect().alterTable(from: from, to: to)
        XCTAssertEqual(s.first?.hasPrefix("CREATE TABLE \"_openasy_new_orders\""), true)
        XCTAssertTrue(s.contains("INSERT INTO \"_openasy_new_orders\" (\"id\", \"status\", \"note\") SELECT \"id\", \"status\", \"note\" FROM \"orders\""))
        XCTAssertTrue(s.contains("ALTER TABLE \"_openasy_new_orders\" RENAME TO \"orders\""))
        XCTAssertEqual(s.last, "CREATE INDEX \"orders_status_idx\" ON \"orders\" (\"status\")")
    }

    func testSQLiteSimpleAddColumn() {
        let from = orders()
        var to = from
        to.columns.append(DBColumn(name: "x", type: "INTEGER"))
        XCTAssertEqual(SQLiteDialect().alterTable(from: from, to: to), ["ALTER TABLE \"orders\" ADD COLUMN \"x\" INTEGER"])
    }

    func testCreateTablePerDialect() {
        let t = orders()
        XCTAssertEqual(PostgresDialect().createTable(t).first,
                       "CREATE TABLE \"orders\" (\n  \"id\" integer GENERATED BY DEFAULT AS IDENTITY NOT NULL,\n  \"status\" varchar(20) NOT NULL DEFAULT 'new',\n  \"note\" text,\n  CONSTRAINT \"orders_pkey\" PRIMARY KEY (\"id\")\n)")
        XCTAssertEqual(SQLiteDialect().createTable(t).first,
                       "CREATE TABLE \"orders\" (\n  \"id\" integer PRIMARY KEY AUTOINCREMENT,\n  \"status\" varchar(20) NOT NULL DEFAULT 'new',\n  \"note\" text\n)")
        XCTAssertTrue(MySQLDialect().createTable(t).first!.contains("`id` integer NOT NULL AUTO_INCREMENT"))
        XCTAssertTrue(RedshiftDialect().createTable(t).first!.contains("\"id\" integer IDENTITY(1,1) NOT NULL"))
    }

    func testDiffRiskAndScript() {
        let d = PostgresDialect()
        let target = DBIntrospected(tables: [orders(), DBTable(name: "legacy", columns: [DBColumn(name: "x", type: "int")])])
        var changed = orders()
        changed.columns.removeLast()
        let source = DBIntrospected(tables: [changed, DBTable(name: "reviews", columns: [DBColumn(name: "id", type: "int")])])
        let c = DBDiff.compare(d, source: source, target: target)
        XCTAssertEqual(c.map(\.kind), [.alterTable, .createTable, .dropTable])
        XCTAssertEqual(c[0].risk, .high)
        XCTAssertFalse(c[2].selected)
        let script = DBDiff.script(d, schema: "public", changes: c)
        XCTAssertEqual(script.first, "SET search_path TO \"public\"")
        XCTAssertEqual(script[1], "BEGIN")
        XCTAssertFalse(script.contains("DROP TABLE \"legacy\""))
    }
}

final class SQLTextTests: XCTestCase {
    func testSplit() {
        let s = "SELECT 'a;b'; -- yorum; \nSELECT $$x;y$$;\n/* ; */ SELECT \"c;d\"\n"
        XCTAssertEqual(SQLText.split(s).map(\.sql), ["SELECT 'a;b'", "-- yorum; \nSELECT $$x;y$$", "/* ; */ SELECT \"c;d\""])
    }

    func testStatementAt() {
        let s = "SELECT 1;\nSELECT 2;"
        XCTAssertEqual(SQLText.statement(at: 3, in: s)?.sql, "SELECT 1")
        XCTAssertEqual(SQLText.statement(at: 14, in: s)?.sql, "SELECT 2")
        let r = SQLText.statement(at: 14, in: s)!.range
        XCTAssertEqual((s as NSString).substring(with: r), "SELECT 2")
    }

    func testIsWrite() {
        XCTAssertFalse(SQLText.isWrite("  -- x\nselect 1"))
        XCTAssertFalse(SQLText.isWrite("WITH a AS (SELECT 1) SELECT * FROM a"))
        XCTAssertTrue(SQLText.isWrite("update t set a = 1"))
        XCTAssertTrue(SQLText.isWrite("DROP TABLE x"))
    }

    func testLexerAndAliases() {
        let t = SQLLexer.tokenize("SELECT o.id FROM orders o -- c\nWHERE x = 'y'")
        XCTAssertEqual(t.first?.0, .keyword)
        XCTAssertTrue(t.contains { $0.0 == .comment })
        XCTAssertTrue(t.contains { $0.0 == .string })
        XCTAssertEqual(SQLLexer.aliases("SELECT * FROM orders o JOIN customers AS c ON 1")["o"], "orders")
        XCTAssertEqual(SQLLexer.aliases("SELECT * FROM orders o JOIN customers AS c ON 1")["c"], "customers")
        let w = SQLLexer.wordBefore("SELECT o.st", at: 11)
        XCTAssertEqual(w.prefix, "st")
        XCTAssertEqual(w.qualifier, "o")
    }

    func testExplainParse() {
        let lines = ["Hash Join  (cost=1.0..2.0 rows=10 width=4)", "  Hash Cond: (a.id = b.id)", "  ->  Seq Scan on a  (cost=0.00..1.00 rows=10 width=4)", "  ->  Hash  (cost=1..1 rows=1 width=4)", "        ->  Seq Scan on b  (cost=0..1 rows=1 width=4)"]
        let r = DBResult(statement: "", columns: [DBResultColumn(name: "QUERY PLAN")], rows: lines.map { [.text($0)] })
        let tree = DBExplain.parse(PostgresDialect(), r)
        XCTAssertEqual(tree.count, 1)
        XCTAssertEqual(tree[0].title, "Hash Join")
        XCTAssertEqual(tree[0].detail, ["Hash Cond: (a.id = b.id)"])
        XCTAssertEqual(tree[0].children.map(\.title), ["Seq Scan on a", "Hash"])
        XCTAssertEqual(tree[0].children[1].children.first?.title, "Seq Scan on b")
    }
}
