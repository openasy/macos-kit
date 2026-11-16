import Foundation

/// SQL tokenizer for syntax colouring and completion. Ranges are UTF-16 (NSString, the text view).
public enum SQLToken: Sendable, Equatable {
    case keyword, identifier, quoted, string, number, comment, op, parameter
}

public enum SQLLexer {
    public static let keywords: Set<String> = Set("""
    ADD ALL ALTER ANALYZE AND ANY AS ASC AUTO_INCREMENT BEGIN BETWEEN BIGINT BOOLEAN BY CASCADE CASE CAST CHAR CHECK COLLATE COLUMN COMMENT \
    COMMIT CONSTRAINT CREATE CROSS CURRENT_DATE CURRENT_TIMESTAMP DATABASE DATE DECIMAL DEFAULT DELETE DESC DISTINCT DROP ELSE END ESCAPE \
    EXCEPT EXISTS EXPLAIN FALSE FETCH FIRST FOREIGN FROM FULL FUNCTION GRANT GROUP HAVING IF ILIKE IN INDEX INNER INSERT INT INTEGER \
    INTERSECT INTERVAL INTO IS JOIN JSON JSONB KEY LAST LEFT LIKE LIMIT LOCK NATURAL NOT NULL NULLS NUMERIC OFFSET ON OR ORDER OUTER OVER \
    PARTITION PRAGMA PRIMARY REFERENCES RENAME REPLACE RETURNING REVOKE RIGHT ROLLBACK ROW ROWS SAVEPOINT SCHEMA SELECT SEQUENCE SET SHOW \
    SMALLINT TABLE TEMP TEMPORARY TEXT THEN TIME TIMESTAMP TIMESTAMPTZ TO TRANSACTION TRIGGER TRUE TRUNCATE UNION UNIQUE UPDATE USE USING \
    VALUES VARCHAR VIEW WHEN WHERE WINDOW WITH COUNT SUM AVG MIN MAX COALESCE NOW START USER ROLE IDENTIFIED BY
    """.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init))

    public static func tokenize(_ text: String, hashComments: Bool = false) -> [(SQLToken, NSRange)] {
        let u = Array(text.utf16)
        let n = u.count
        var out: [(SQLToken, NSRange)] = []
        var i = 0
        func isIdentStart(_ c: UInt16) -> Bool { (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95 || c > 127 }
        func isIdent(_ c: UInt16) -> Bool { isIdentStart(c) || (c >= 48 && c <= 57) || c == 36 }
        func isDigit(_ c: UInt16) -> Bool { c >= 48 && c <= 57 }
        while i < n {
            let c = u[i]
            let next: UInt16 = i + 1 < n ? u[i + 1] : 0
            let start = i
            if c == 45, next == 45 {
                while i < n, u[i] != 10 { i += 1 }
                out.append((.comment, NSRange(location: start, length: i - start)))
            } else if hashComments, c == 35 {
                while i < n, u[i] != 10 { i += 1 }
                out.append((.comment, NSRange(location: start, length: i - start)))
            } else if c == 47, next == 42 {
                i += 2
                while i < n, !(u[i] == 42 && i + 1 < n && u[i + 1] == 47) { i += 1 }
                i = min(n, i + 2)
                out.append((.comment, NSRange(location: start, length: i - start)))
            } else if c == 39 {
                i += 1
                while i < n { if u[i] == 39, i + 1 < n, u[i + 1] == 39 { i += 2 } else if u[i] == 39 { i += 1; break } else if u[i] == 92, hashComments { i += 2 } else { i += 1 } }
                out.append((.string, NSRange(location: start, length: min(i, n) - start)))
            } else if c == 34 || c == 96 {
                i += 1
                while i < n, u[i] != c { i += 1 }
                i = min(n, i + 1)
                out.append((.quoted, NSRange(location: start, length: i - start)))
            } else if isDigit(c) {
                while i < n, isDigit(u[i]) || u[i] == 46 || u[i] == 101 || u[i] == 69 { i += 1 }
                out.append((.number, NSRange(location: start, length: i - start)))
            } else if isIdentStart(c) {
                while i < n, isIdent(u[i]) { i += 1 }
                let w = String(utf16CodeUnits: Array(u[start..<i]), count: i - start).uppercased()
                out.append((keywords.contains(w) ? .keyword : .identifier, NSRange(location: start, length: i - start)))
            } else if c == 36 || c == 63 || (c == 58 && isIdentStart(next)) {
                i += 1
                while i < n, isIdent(u[i]) { i += 1 }
                out.append((.parameter, NSRange(location: start, length: i - start)))
            } else if c == 32 || c == 10 || c == 9 || c == 13 {
                i += 1
            } else {
                i += 1
                out.append((.op, NSRange(location: start, length: 1)))
            }
        }
        return out
    }

    /// The word being typed back from the cursor and, if any, the "table." qualifier in front of it
    public static func wordBefore(_ text: String, at pos: Int) -> (prefix: String, qualifier: String?, range: NSRange) {
        let ns = text as NSString
        var s = pos
        func isW(_ c: unichar) -> Bool { (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || (c >= 48 && c <= 57) || c == 95 || c > 127 }
        while s > 0, isW(ns.character(at: s - 1)) { s -= 1 }
        let prefix = ns.substring(with: NSRange(location: s, length: pos - s))
        var qual: String?
        if s > 0, ns.character(at: s - 1) == 46 {
            var q = s - 1
            while q > 0, isW(ns.character(at: q - 1)) || ns.character(at: q - 1) == 34 || ns.character(at: q - 1) == 96 { q -= 1 }
            qual = ns.substring(with: NSRange(location: q, length: s - 1 - q)).trimmingCharacters(in: CharacterSet(charactersIn: "\"`"))
        }
        return (prefix, qual, NSRange(location: s, length: pos - s))
    }

    /// Aliases in the text, "FROM t a" and "JOIN t AS a", to table names
    public static func aliases(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        let re = try! NSRegularExpression(pattern: "\\b(?:FROM|JOIN|UPDATE|INTO)\\s+(?:[\\w\"`]+\\.)?[\"`]?(\\w+)[\"`]?(?:\\s+(?:AS\\s+)?(\\w+))?", options: .caseInsensitive)
        let ns = text as NSString
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let t = ns.substring(with: m.range(at: 1))
            out[t.lowercased()] = t
            if m.range(at: 2).location != NSNotFound {
                let a = ns.substring(with: m.range(at: 2))
                if !keywords.contains(a.uppercased()) { out[a.lowercased()] = t }
            }
        }
        return out
    }
}
