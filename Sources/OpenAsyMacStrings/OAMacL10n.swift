import Foundation
import Observation

/// A language
public struct OAMacLocale: Identifiable, Hashable, Sendable {
    public var code: String
    public var nativeName: String
    public var id: String { code }
    public var locale: Locale { Locale(identifier: code.replacingOccurrences(of: "-", with: "_")) }
    public init(_ code: String, _ nativeName: String) { self.code = code; self.nativeName = nativeName }

    /// The languages of OpenAsy's Mac apps (11)
    public static let all: [OAMacLocale] = [
        .init("tr", "Türkçe"), .init("en", "English"), .init("de", "Deutsch"), .init("es", "Español"), .init("fr", "Français"),
        .init("pt-BR", "Português (Brasil)"), .init("it", "Italiano"), .init("nl", "Nederlands"), .init("ru", "Русский"),
        .init("ja", "日本語"), .init("ko", "한국어"),
    ]
}

/// A translation: plain text or plural forms
public enum OAMacMessage: Decodable, Sendable {
    case text(String)
    case plural([String: String])
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let s = try? c.decode(String.self) { self = .text(s) } else { self = .plural(try c.decode([String: String].self)) }
    }
}

/// The language inside the app. Texts come from JSON: the kit's texts (`kit_*`), then the app's
/// `<directory>/<code>.json` over them; a missing key falls back to English. The choice is kept in `openasy.locale`;
/// `AppleLanguages` is written too so the menus (including the items the system draws) use the same language (complete
/// after a relaunch).
@Observable
public final class OAMacL10n: @unchecked Sendable {
    public private(set) var code: String
    public let available: [OAMacLocale]
    @ObservationIgnored private var tables: [String: [String: OAMacMessage]] = [:]
    @ObservationIgnored private let bundle: Bundle
    @ObservationIgnored private let directory: String
    @ObservationIgnored private let lock = NSLock()

    public init(bundle: Bundle = .main, directory: String = "i18n", forced: String? = nil) {
        self.bundle = bundle
        self.directory = directory
        let urls = bundle.urls(forResourcesWithExtension: "json", subdirectory: directory) ?? []
        let codes = Set(urls.map { $0.deletingPathExtension().lastPathComponent })
        available = OAMacLocale.all.filter { codes.isEmpty || codes.contains($0.code) }
        let saved = forced ?? UserDefaults.standard.string(forKey: "openasy.locale")
        if let saved, available.contains(where: { $0.code == saved }) { code = saved } else { code = Self.systemMatch(Set(available.map(\.code))) ?? "en" }
    }

    public var locale: Locale { (available.first { $0.code == code } ?? OAMacLocale("en", "English")).locale }

    public func select(_ c: String) {
        guard available.contains(where: { $0.code == c }) else { return }
        code = c
        UserDefaults.standard.set(c, forKey: "openasy.locale")
        UserDefaults.standard.set([c], forKey: "AppleLanguages")
    }

    /// Text; arguments `%s`, `%d`, `%1$s`
    public func t(_ key: String, _ args: CustomStringConvertible...) -> String {
        let raw: String
        switch lookup(key) {
        case .text(let s)?: raw = s
        case .plural(let f)?: raw = f["other"] ?? key
        case nil: raw = key
        }
        return Self.fill(raw, args.map { "\($0)" })
    }

    /// Plural: the form for `n`; `%d` is the number written for the locale
    public func p(_ key: String, _ n: Int, _ rest: CustomStringConvertible...) -> String {
        let raw: String
        switch lookup(key) {
        case .plural(let f)?: raw = f[OAMacPlural.category(n, code)] ?? f["other"] ?? key
        case .text(let s)?: raw = s
        case nil: raw = key
        }
        return Self.fill(raw, [int(n)] + rest.map { "\($0)" })
    }

    /// Text with named arguments (the `{name}` style of the web products)
    public func t(_ key: String, _ vars: [String: CustomStringConvertible]) -> String {
        var s: String
        switch lookup(key) {
        case .text(let v)?: s = v
        case .plural(let f)?:
            let n = (vars["n"] ?? vars["count"]).flatMap { Int("\($0)") } ?? 0
            s = f[OAMacPlural.category(n, code)] ?? f["other"] ?? key
        case nil: s = key
        }
        for (k, v) in vars {
            let text = (v as? Int).map(int) ?? "\(v)"
            s = s.replacingOccurrences(of: "{\(k)}", with: text)
        }
        return s
    }

    public func has(_ key: String) -> Bool { lookup(key) != nil }

    public func int(_ n: Int) -> String { n.formatted(.number.locale(locale)) }
    public func int64(_ n: Int64) -> String { n.formatted(.number.locale(locale)) }
    /// Short number: 3.1B / 24k
    public func compact(_ n: Int64) -> String { n.formatted(.number.notation(.compactName).locale(locale)) }
    public func ms(_ v: Double) -> String { v < 10 ? v.formatted(.number.precision(.fractionLength(1)).locale(locale)) + " ms" : int(Int(v.rounded())) + " ms" }
    public func dateTime(_ d: Date) -> String { d.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale)) }

    private func lookup(_ key: String) -> OAMacMessage? {
        for c in [code, "en"] { if let m = table(c)[key] { return m } }
        return nil
    }

    private func table(_ c: String) -> [String: OAMacMessage] {
        lock.lock(); defer { lock.unlock() }
        if let t = tables[c] { return t }
        var merged: [String: OAMacMessage] = [:]
        if let url = Bundle.module.url(forResource: c, withExtension: "json", subdirectory: "Strings"),
           let d = try? Data(contentsOf: url), let kit = try? JSONDecoder().decode([String: OAMacMessage].self, from: d) { merged = kit }
        if let url = bundle.url(forResource: c, withExtension: "json", subdirectory: directory),
           let d = try? Data(contentsOf: url), let p = try? JSONDecoder().decode([String: OAMacMessage].self, from: d) {
            merged.merge(p) { _, n in n }
        }
        tables[c] = merged
        return merged
    }

    public static func fill(_ s: String, _ args: [String]) -> String {
        guard s.contains("%") else { return s }
        var out = "", next = 0
        var i = s.startIndex
        while i < s.endIndex {
            let ch = s[i]
            guard ch == "%" else { out.append(ch); i = s.index(after: i); continue }
            var j = s.index(after: i)
            if j < s.endIndex, s[j] == "%" { out.append("%"); i = s.index(after: j); continue }
            var digits = ""
            while j < s.endIndex, s[j].isNumber { digits.append(s[j]); j = s.index(after: j) }
            var pos: Int?
            if j < s.endIndex, s[j] == "$", let n = Int(digits) { pos = n - 1; j = s.index(after: j); digits = "" }
            if digits.isEmpty, j < s.endIndex, "sd@".contains(s[j]) {
                let idx = pos ?? next
                if pos == nil { next += 1 }
                out += idx < args.count ? args[idx] : ""
                i = s.index(after: j)
            } else { out.append(ch); i = s.index(after: i) }
        }
        return out
    }

    static func systemMatch(_ codes: Set<String>) -> String? {
        for pref in Locale.preferredLanguages {
            let lang = Locale(identifier: pref).language.languageCode?.identifier ?? ""
            if lang == "pt", codes.contains("pt-BR") { return "pt-BR" }
            if codes.contains(lang) { return lang }
        }
        return nil
    }
}

/// CLDR plural rules (11 languages)
public enum OAMacPlural {
    public static func category(_ n: Int, _ code: String) -> String {
        let lang = code.split(separator: "-").first.map(String.init) ?? code
        switch lang {
        case "ja", "ko": return "other"
        case "fr", "pt": return n == 0 || n == 1 ? "one" : "other"
        case "ru":
            let m10 = n % 10, m100 = n % 100
            if m10 == 1 && m100 != 11 { return "one" }
            if (2...4).contains(m10) && !(12...14).contains(m100) { return "few" }
            return "many"
        default: return n == 1 ? "one" : "other"
        }
    }
}

/// How a shortcut is written (macOS: ⌘S); used in app texts
public enum OAMacShortcut {
    public static func text(_ key: String, command: Bool = true, shift: Bool = false, option: Bool = false, control: Bool = false) -> String {
        (control ? "⌃" : "") + (option ? "⌥" : "") + (shift ? "⇧" : "") + (command ? "⌘" : "") + key
    }
}
