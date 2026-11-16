import Foundation
import Compression

// Backups, JSON stores, security-scoped bookmarks, recent files.

/// ZIP (for backup files only): written uncompressed (stored), read stored or deflated. CRC-32 is checked.
public enum OAMacZip {
    public enum Failure: Error, Equatable { case notZip, noEntry, crc, unsupported(Int), corrupt }

    static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
        return c
    }
    public static func crc32(_ d: Data) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        for b in d { c = table[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
        return c ^ 0xFFFF_FFFF
    }

    static func dosTime(_ date: Date) -> (UInt16, UInt16) {
        let c = Calendar(identifier: .gregorian).dateComponents(in: .current, from: date)
        let t = UInt16((c.hour ?? 0) << 11 | (c.minute ?? 0) << 5 | ((c.second ?? 0) / 2))
        let d = UInt16(max(0, (c.year ?? 1980) - 1980) << 9 | (c.month ?? 1) << 5 | (c.day ?? 1))
        return (t, d)
    }

    public static func write(entries: [(String, Data)], date: Date = Date()) -> Data {
        var out = Data(), central = Data()
        func u16(_ v: UInt16, _ d: inout Data) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u32(_ v: UInt32, _ d: inout Data) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        let (t, d) = dosTime(date)
        for (name, data) in entries {
            let nameData = Data(name.utf8)
            let crc = crc32(data)
            let offset = UInt32(out.count)
            u32(0x04034b50, &out); u16(20, &out); u16(0x0800, &out); u16(0, &out); u16(t, &out); u16(d, &out)
            u32(crc, &out); u32(UInt32(data.count), &out); u32(UInt32(data.count), &out); u16(UInt16(nameData.count), &out); u16(0, &out)
            out.append(nameData); out.append(data)
            u32(0x02014b50, &central); u16(20, &central); u16(20, &central); u16(0x0800, &central); u16(0, &central); u16(t, &central); u16(d, &central)
            u32(crc, &central); u32(UInt32(data.count), &central); u32(UInt32(data.count), &central); u16(UInt16(nameData.count), &central)
            u16(0, &central); u16(0, &central); u16(0, &central); u16(0, &central); u32(0, &central); u32(offset, &central)
            central.append(nameData)
        }
        let cdOffset = UInt32(out.count)
        out.append(central)
        u32(0x06054b50, &out); u16(0, &out); u16(0, &out); u16(UInt16(entries.count), &out); u16(UInt16(entries.count), &out)
        u32(UInt32(central.count), &out); u32(cdOffset, &out); u16(0, &out)
        return out
    }

    /// Reads the named entry (from the local headers; for files with data descriptors the central directory is read)
    public static func read(_ zip: Data, entry: String) throws -> Data {
        let b = [UInt8](zip)
        func u16(_ o: Int) -> Int { o + 1 < b.count ? Int(b[o]) | Int(b[o + 1]) << 8 : 0 }
        func u32(_ o: Int) -> Int { o + 3 < b.count ? u16(o) | u16(o + 2) << 16 : 0 }
        guard b.count > 22, u32(0) == 0x04034b50 else { throw Failure.notZip }
        // Central directory
        var eocd = b.count - 22
        while eocd >= 0, u32(eocd) != 0x06054b50 { eocd -= 1 }
        guard eocd >= 0 else { throw Failure.corrupt }
        var p = u32(eocd + 16)
        for _ in 0..<u16(eocd + 10) {
            guard u32(p) == 0x02014b50 else { throw Failure.corrupt }
            let method = u16(p + 10), crc = UInt32(u32(p + 16)), csize = u32(p + 20), usize = u32(p + 24)
            let nlen = u16(p + 28), xlen = u16(p + 30), clen = u16(p + 32), local = u32(p + 42)
            let name = String(decoding: b[(p + 46)..<(p + 46 + nlen)], as: UTF8.self)
            p += 46 + nlen + xlen + clen
            guard name == entry else { continue }
            let start = local + 30 + u16(local + 26) + u16(local + 28)
            guard start + csize <= b.count else { throw Failure.corrupt }
            let raw = Data(b[start..<(start + csize)])
            let data: Data
            switch method {
            case 0: data = raw
            case 8: data = try inflate(raw, size: usize)
            default: throw Failure.unsupported(method)
            }
            guard crc32(data) == crc else { throw Failure.crc }
            return data
        }
        throw Failure.noEntry
    }

    static func inflate(_ d: Data, size: Int) throws -> Data {
        guard size > 0 else { return Data() }
        var out = Data(count: size)
        let n = out.withUnsafeMutableBytes { dst in
            d.withUnsafeBytes { src in
                compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, size, src.bindMemory(to: UInt8.self).baseAddress!, d.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard n == size else { throw Failure.corrupt }
        return out
    }
}

/// Backup file: one backup.json inside a ZIP (`<Name> backup <date>.<app>-backup`):
/// `{"format":"<app>-backup","version":1,"createdAt":<ms>,"appVersion":"...","data":{...}}`. Passwords are never in a
/// backup.
public struct OAMacBackup<T: Codable> {
    public let product: String
    public let version: Int
    public init(product: String, version: Int = 1) { self.product = product; self.version = version }
    public var format: String { "\(product)-backup" }
    public var fileExtension: String { "\(product)-backup" }

    struct Envelope: Codable { var format: String; var version: Int; var createdAt: Int64; var appVersion: String; var data: T }

    public func encode(_ data: T, appVersion: String, date: Date = Date()) throws -> Data {
        let env = Envelope(format: format, version: version, createdAt: Int64(date.timeIntervalSince1970 * 1000), appVersion: appVersion, data: data)
        let e = JSONEncoder()
        e.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
        return OAMacZip.write(entries: [("backup.json", try e.encode(env))], date: date)
    }

    public enum Failure: Error, LocalizedError {
        case wrongFormat(String), newerVersion(Int)
        public var errorDescription: String? {
            switch self {
            case .wrongFormat(let f): "Not a backup of this app (\(f))"
            case .newerVersion(let v): "Backup version \(v) is newer than this app"
            }
        }
    }

    public func decode(_ zip: Data) throws -> (data: T, createdAt: Date) {
        let json = try OAMacZip.read(zip, entry: "backup.json")
        let env = try JSONDecoder().decode(Envelope.self, from: json)
        guard env.format == format else { throw Failure.wrongFormat(env.format) }
        guard env.version <= version else { throw Failure.newerVersion(env.version) }
        return (env.data, Date(timeIntervalSince1970: TimeInterval(env.createdAt) / 1000))
    }

    /// "OpenAsy Database Client backup 2026-11-15.database-client-backup"
    public func fileName(prefix: String, date: Date = Date()) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        return "\(prefix) \(f.string(from: date)).\(fileExtension)"
    }
}

/// One JSON file (Application Support/<App>/<name>.json); atomic writes
public final class OAMacJsonStore<T: Codable>: @unchecked Sendable {
    public let url: URL
    private let lock = NSLock()
    public init(product: String, name: String) {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(product, isDirectory: true)
        url = base.appendingPathComponent(name + ".json")
    }
    public init(url: URL) { self.url = url }

    public func load() -> T? {
        lock.withLock {
            guard let d = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode(T.self, from: d)
        }
    }

    public func save(_ v: T) {
        lock.withLock {
            let e = JSONEncoder()
            e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            guard let d = try? e.encode(v) else { return }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? d.write(to: url, options: .atomic)
        }
    }
}

/// A security-scoped bookmark (to read a file the user picked in the sandbox again after a restart)
public enum OAMacBookmark {
    public static func make(_ url: URL) -> Data? {
        try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    /// The URL from a bookmark; access is started, and `stopAccessingSecurityScopedResource` must be called when done.
    /// A fresh bookmark comes back in `refreshed` when the old one is stale.
    public static func resolve(_ data: Data) -> (url: URL, refreshed: Data?)? {
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        _ = url.startAccessingSecurityScopedResource()
        return (url, stale ? make(url) : nil)
    }
}

/// Writing to a place the user picked: the sandbox may not allow a side file (a temporary copy), so the file is written
/// directly.
public enum OAMacWrite {
    public static func toUserFile(_ data: Data, _ url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        try data.write(to: url, options: [])
    }
}
