import Foundation
import OpenAsyMacData
import OpenAsyMacNet

// Shared connections: OpenAsy Database Client and OpenAsy Schema keep their connection list in one file in the app
// group container (`connections.json`); passwords are in the keychain's shared access group (service `com.openasy.db`,
// account `conn:<id>:db|ssh`). File bookmarks (SQLite, SSH key, CA, client certificate) belong to each app and cannot
// be shared: each app keeps them in its own container by connection id (OADBConnectionBookmarks); the other app asks
// for the file once on first use (the file name is in the shared record).

/// A connection in the shared record. Fields this version does not know (`extra`) are read and written back as they
/// were: a field a newer version or the other app added is not lost when this version changes the record. A missing
/// field takes its default.
public struct OADBConnection: Identifiable, Hashable, Sendable {
    public enum Tag: String, Codable, CaseIterable, Sendable { case none, test, production }
    public enum SSHAuth: String, Codable, CaseIterable, Sendable { case key, password }

    public var id: String = DBID.make()
    public var name: String = ""
    public var kind: DBKind = .postgres
    public var host: String = "localhost"
    public var port: Int = 5432
    public var user: String = ""
    public var database: String = ""
    public var defaultSchema: String = ""
    public var tag: Tag = .none
    public var readOnly = false
    public var savePassword = true
    public var tls: OATLSConfig.Mode = .off
    public var caName: String?
    public var clientCertName: String?
    public var sshEnabled = false
    public var sshHost: String = ""
    public var sshPort: Int = 22
    public var sshUser: String = ""
    public var sshAuth: SSHAuth = .key
    public var sshKeyName: String?
    /// The SQLite file's path (shown, and the starting folder when choosing it again; access is through the bookmark)
    public var filePath: String?
    public var lastUsed: Date?
    public var extra: [String: OAJSON] = [:]

    public init() {}

    public var dbAccount: String { Self.dbAccount(id) }
    public var sshAccount: String { Self.sshAccount(id) }
    public static func dbAccount(_ id: String) -> String { "conn:\(id):db" }
    public static func sshAccount(_ id: String) -> String { "conn:\(id):ssh" }
}

extension OADBConnection: Codable {
    static let known: Set<String> = ["id", "name", "kind", "host", "port", "user", "database", "defaultSchema", "tag", "readOnly",
                                     "savePassword", "tls", "caName", "clientCertName", "sshEnabled", "sshHost", "sshPort", "sshUser",
                                     "sshAuth", "sshKeyName", "filePath", "lastUsed"]

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: OAAnyKey.self)
        func v<T: Decodable>(_ k: String, _ d: T) -> T { ((try? c.decodeIfPresent(T.self, forKey: OAAnyKey(k))) ?? nil) ?? d }
        func o<T: Decodable>(_ k: String) -> T? { (try? c.decodeIfPresent(T.self, forKey: OAAnyKey(k))) ?? nil }
        func e<T: RawRepresentable>(_ k: String, _ d: T) -> T where T.RawValue == String { o(k).flatMap { T(rawValue: $0) } ?? d }
        id = try c.decode(String.self, forKey: OAAnyKey("id"))
        name = v("name", ""); kind = e("kind", .postgres); host = v("host", "localhost"); port = v("port", 5432)
        user = v("user", ""); database = v("database", ""); defaultSchema = v("defaultSchema", ""); tag = e("tag", .none)
        readOnly = v("readOnly", false); savePassword = v("savePassword", true); tls = e("tls", .off)
        caName = o("caName"); clientCertName = o("clientCertName")
        sshEnabled = v("sshEnabled", false); sshHost = v("sshHost", ""); sshPort = v("sshPort", 22); sshUser = v("sshUser", "")
        sshAuth = e("sshAuth", .key); sshKeyName = o("sshKeyName"); filePath = o("filePath")
        lastUsed = (o("lastUsed") as String?).flatMap { try? Date($0, strategy: .iso8601) }
        for k in c.allKeys where !Self.known.contains(k.stringValue) {
            extra[k.stringValue] = try? c.decode(OAJSON.self, forKey: k)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: OAAnyKey.self)
        for (k, v) in extra where !Self.known.contains(k) { try c.encode(v, forKey: OAAnyKey(k)) }
        func put<T: Encodable>(_ k: String, _ v: T?) throws { if let v { try c.encode(v, forKey: OAAnyKey(k)) } }
        try put("id", id); try put("name", name); try put("kind", kind.rawValue); try put("host", host); try put("port", port)
        try put("user", user); try put("database", database); try put("defaultSchema", defaultSchema); try put("tag", tag.rawValue)
        try put("readOnly", readOnly); try put("savePassword", savePassword); try put("tls", tls.rawValue)
        try put("caName", caName); try put("clientCertName", clientCertName)
        try put("sshEnabled", sshEnabled); try put("sshHost", sshHost); try put("sshPort", sshPort); try put("sshUser", sshUser)
        try put("sshAuth", sshAuth.rawValue); try put("sshKeyName", sshKeyName); try put("filePath", filePath)
        try put("lastUsed", lastUsed.map { $0.formatted(.iso8601) })
    }
}

/// The shared connection file. Both apps can be open at once: every change is a read, change and write under file
/// coordination (a record the other app wrote in between is not overwritten), then a Darwin notification is posted.
///
/// File:
/// `{"format":"openasy-db-connections","version":1,"updatedAt":"...","updatedBy":"database-client","connections":[...]}`.
/// `version` grows only with an incompatible change; a new field needs no new version (`extra`). A file from a newer
/// version is read but not written (`isReadOnly`). A file that cannot be read is not deleted but moved aside.
public final class OADBConnectionStore: @unchecked Sendable {
    public static let format = "openasy-db-connections"
    public static let version = 1
    public static let fileName = "connections.json"

    public enum Failure: Error, LocalizedError {
        case newerVersion(Int)
        public var errorDescription: String? {
            switch self { case .newerVersion(let v): "Connections were saved by a newer app version (\(v)); update this app to change them" }
        }
    }

    public let url: URL
    /// The app that last wrote the record (`database-client`, `schema`): for information only
    public let app: String
    public let notifyName: String?
    private let file: OAMacCoordinatedFile
    private let lock = NSLock()
    private var _readOnly = false
    private var observer: OAMacDarwinNotify.Observer?

    public var isReadOnly: Bool { lock.withLock { _readOnly } }

    /// `notifyName`: the name of the change notification (in the sandbox it must start with the group id); nil: no
    /// notification
    public init(directory: URL, app: String, notifyName: String?) {
        url = directory.appendingPathComponent(Self.fileName)
        self.app = app
        self.notifyName = notifyName
        file = OAMacCoordinatedFile(url: url)
    }

    /// In the app group container; in the `fallback` folder when the app is not entitled to the group (no sharing, no
    /// notification)
    public static func appGroup(_ group: String, app: String, fallback: URL) -> OADBConnectionStore {
        if let dir = OAMacAppGroup.containerURL(group) {
            return OADBConnectionStore(directory: dir, app: app, notifyName: notifyName(group))
        }
        return OADBConnectionStore(directory: fallback, app: app, notifyName: nil)
    }

    public static func notifyName(_ group: String) -> String { "\(group).connections" }

    public var isShared: Bool { notifyName != nil }

    // MARK: Reading

    public func load() -> [OADBConnection] {
        guard let d = try? file.read() else { return [] }
        return (try? decode(d)) ?? []
    }

    struct Envelope: Codable {
        var format: String?
        var version: Int?
        var updatedAt: String?
        var updatedBy: String?
        var connections: [OADBConnection]
    }

    func decode(_ d: Data) throws -> [OADBConnection] {
        let env = try JSONDecoder().decode(Envelope.self, from: d)
        let newer = (env.version ?? 1) > Self.version
        lock.withLock { _readOnly = newer }
        return env.connections
    }

    // MARK: Writing

    /// A change on the latest state of the list (read, change, write, coordinated). Returns the list written.
    @discardableResult
    public func update(_ body: (inout [OADBConnection]) -> Void) throws -> [OADBConnection] {
        var out: [OADBConnection] = []
        try file.modify { current in
            var list: [OADBConnection] = []
            var rewrite = current == nil
            if let current, !current.isEmpty {
                do {
                    list = try decode(current)
                    if let v = (try? JSONDecoder().decode(Envelope.self, from: current))?.version, v > Self.version { throw Failure.newerVersion(v) }
                } catch let f as Failure {
                    throw f
                } catch {
                    // A broken file must not be lost: it is moved aside and the list starts empty
                    lock.withLock { _readOnly = false }
                    let aside = url.deletingLastPathComponent().appendingPathComponent("connections.corrupt-\(Int(Date().timeIntervalSince1970)).json")
                    try? current.write(to: aside)
                    rewrite = true
                }
            }
            let before = list
            body(&list)
            out = list
            guard rewrite || list != before else { return nil }
            let env = Envelope(format: Self.format, version: Self.version, updatedAt: Date().formatted(.iso8601), updatedBy: app, connections: list)
            let e = JSONEncoder()
            e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            return try e.encode(env)
        }
        if let notifyName { OAMacDarwinNotify.post(notifyName) }
        return out
    }

    @discardableResult
    public func upsert(_ c: OADBConnection) throws -> [OADBConnection] {
        try update { list in
            if let i = list.firstIndex(where: { $0.id == c.id }) { list[i] = c } else { list.append(c) }
        }
    }

    @discardableResult
    public func remove(_ id: String) throws -> [OADBConnection] { try update { $0.removeAll { $0.id == id } } }

    @discardableResult
    public func replaceAll(_ all: [OADBConnection]) throws -> [OADBConnection] { try update { $0 = all } }

    // MARK: Notification

    /// `onChange` is called when the other app (or another window of this app) changes the file (possibly off the main
    /// thread). Without a notification (a store that is not shared) it is never called.
    public func observe(_ onChange: @escaping @Sendable () -> Void) {
        guard let notifyName else { return }
        observer = OAMacDarwinNotify.observe(notifyName, onChange)
    }
}

/// File bookmarks: per app (a security-scoped bookmark does not resolve in another app), by connection id. In the app's
/// own container: `Application Support/<App>/connection-bookmarks.json`.
public final class OADBConnectionBookmarks: @unchecked Sendable {
    public enum Slot: String, Codable, CaseIterable, Sendable { case file, sshKey, ca, clientCert, clientKey }

    private let store: OAMacJsonStore<[String: [String: Data]]>
    private let lock = NSLock()
    private var map: [String: [String: Data]]

    public init(url: URL) {
        store = OAMacJsonStore(url: url)
        map = store.load() ?? [:]
    }

    public convenience init(product: String) {
        self.init(url: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(product, isDirectory: true).appendingPathComponent("connection-bookmarks.json"))
    }

    public func get(_ id: String, _ slot: Slot) -> Data? { lock.withLock { map[id]?[slot.rawValue] } }

    public func all(_ id: String) -> [Slot: Data] {
        lock.withLock {
            Dictionary(uniqueKeysWithValues: (map[id] ?? [:]).compactMap { k, v in Slot(rawValue: k).map { ($0, v) } })
        }
    }

    public func set(_ id: String, _ slot: Slot, _ data: Data?) {
        lock.withLock {
            var m = map[id] ?? [:]
            m[slot.rawValue] = data
            map[id] = m.isEmpty ? nil : m
            store.save(map)
        }
    }

    /// Replaces all bookmarks of a connection (slots not given are removed)
    public func setAll(_ id: String, _ slots: [Slot: Data]) {
        lock.withLock {
            let m = Dictionary(uniqueKeysWithValues: slots.map { ($0.key.rawValue, $0.value) })
            guard map[id] ?? [:] != m else { return }
            map[id] = m.isEmpty ? nil : m
            store.save(map)
        }
    }

    public func remove(_ id: String) { setAll(id, [:]) }

    /// Bookmarks of connections no longer in the shared list are removed
    public func prune(keeping ids: Set<String>) {
        lock.withLock {
            let before = map.count
            map = map.filter { ids.contains($0.key) }
            if map.count != before { store.save(map) }
        }
    }
}
