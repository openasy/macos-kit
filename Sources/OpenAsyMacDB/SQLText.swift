import Foundation

/// SQL text helpers: splitting into statements, the statement under the cursor, whether a query changes data.
public enum SQLText {
    /// Splits text into statements: a ";" inside quotes ('...', "...", `...`), comments (--, #, /* */) and PostgreSQL
    /// dollar quotes ($$...$$, $tag$...$tag$) does not split. Empty statements and comment-only ones are dropped. Each
    /// part comes with its position in the text (a UTF-16 range, the same unit as the editor's selection).
    public static func split(_ text: String, hashComments: Bool = true) -> [(sql: String, range: NSRange)] {
        let u = Array(text.utf16)
        let n = u.count
        var out: [(String, NSRange)] = []
        var start = 0
        var i = 0
        func ch(_ k: Int) -> UInt16 { k < n ? u[k] : 0 }
        let dash: UInt16 = 45, hash: UInt16 = 35, slash: UInt16 = 47, star: UInt16 = 42, nl: UInt16 = 10
        let sq: UInt16 = 39, dq: UInt16 = 34, bt: UInt16 = 96, bs: UInt16 = 92, dollar: UInt16 = 36, semi: UInt16 = 59

        func flush(_ end: Int) {
            let r = NSRange(location: start, length: end - start)
            let s = (text as NSString).substring(with: r)
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, !isOnlyComments(trimmed) {
                let lead = s.utf16.count - s.drop(while: { $0.isWhitespace }).utf16.count
                let trail = s.utf16.count - String(s.reversed().drop(while: { $0.isWhitespace }).reversed()).utf16.count
                out.append((trimmed, NSRange(location: start + lead, length: r.length - lead - trail)))
            }
        }

        while i < n {
            let c = u[i]
            if c == dash, ch(i + 1) == dash {
                while i < n, u[i] != nl { i += 1 }
            } else if hashComments, c == hash {
                while i < n, u[i] != nl { i += 1 }
            } else if c == slash, ch(i + 1) == star {
                i += 2
                while i < n, !(u[i] == star && ch(i + 1) == slash) { i += 1 }
                i = min(n, i + 2)
            } else if c == sq || c == dq || c == bt {
                i += 1
                while i < n {
                    if u[i] == bs, c != bt { i += 2 } else if u[i] == c, ch(i + 1) == c { i += 2 } else if u[i] == c { break } else { i += 1 }
                }
                i += 1
            } else if c == dollar {
                // $tag$ … $tag$
                var j = i + 1
                while j < n, j - i < 64, let s = Unicode.Scalar(u[j]), CharacterSet.letters.contains(s) || u[j] == 95 { j += 1 }
                if j < n, u[j] == dollar {
                    let tag = Array(u[i...j])
                    var k = j + 1
                    var found = -1
                    while k + tag.count <= n {
                        if Array(u[k..<(k + tag.count)]) == tag { found = k; break }
                        k += 1
                    }
                    i = found < 0 ? n : found + tag.count
                } else { i += 1 }
            } else if c == semi {
                flush(i)
                i += 1
                start = i
            } else { i += 1 }
        }
        if start < n { flush(n) }
        return out
    }

    static func isOnlyComments(_ s: String) -> Bool {
        var t = s
        for p in ["--[^\n]*", "#[^\n]*", "/\\*[\\s\\S]*?\\*/"] {
            t = t.replacingOccurrences(of: p, with: "", options: .regularExpression)
        }
        return t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The statement under the cursor (Run without a selection runs only that one). Whitespace after a statement and a
    /// ";" on its line count toward the statement before.
    public static func statement(at pos: Int, in text: String, hashComments: Bool = true) -> (sql: String, range: NSRange)? {
        let parts = split(text, hashComments: hashComments)
        guard !parts.isEmpty else { return nil }
        for p in parts where pos <= p.range.location + p.range.length + 1 { return p }
        return parts.last
    }

    /// Whether a statement changes data (read-only connections and the production confirmation)
    public static func isWrite(_ sql: String) -> Bool {
        let head = sql.replacingOccurrences(of: "^(\\s|--[^\n]*\n|/\\*[\\s\\S]*?\\*/)+", with: "", options: .regularExpression)
            .prefix(16).uppercased()
        let ro = ["SELECT", "WITH", "SHOW", "EXPLAIN", "DESCRIBE", "DESC", "PRAGMA", "VALUES", "TABLE"]
        return !ro.contains { head.hasPrefix($0 + " ") || head.hasPrefix($0 + "\n") || head == $0 || head.hasPrefix($0 + "(") }
    }

    /// Whether a statement controls transactions (BEGIN, COMMIT, ROLLBACK, START TRANSACTION, SAVEPOINT): the
    /// "transaction open" state in the status bar
    public enum TxStatement { case begin, commit, rollback }
    public static func transactionKind(_ sql: String) -> TxStatement? {
        let h = sql.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if h.hasPrefix("BEGIN") || h.hasPrefix("START TRANSACTION") { return .begin }
        if h.hasPrefix("COMMIT") || h.hasPrefix("END") { return .commit }
        if h.hasPrefix("ROLLBACK") && !h.contains(" TO ") { return .rollback }
        return nil
    }
}
