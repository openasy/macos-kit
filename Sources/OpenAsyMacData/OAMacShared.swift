import Foundation
import Security

// Sharing between apps: entitlements, the app group container, coordinated files, Darwin notifications, a free-form
// JSON value. First used by the shared connections of OpenAsy Database Client and OpenAsy Schema (OpenAsyMacDB,
// OADBConnectionStore).

/// The entitlements in the app's code signature (sandbox). Empty in an unsigned or unentitled process.
public enum OAMacEntitlements {
    public static func value(_ key: String) -> Any? {
        guard let task = SecTaskCreateFromSelf(nil) else { return nil }
        return SecTaskCopyValueForEntitlement(task, key as CFString, nil)
    }

    public static func strings(_ key: String) -> [String] {
        if let a = value(key) as? [String] { return a }
        if let s = value(key) as? String { return [s] }
        return []
    }
}

/// An app group (on macOS the id starts with the team id: `47QC6LXXDZ.com.openasy.db`). The app gives the group id in
/// Info.plist (written from the same build setting as the entitlement); the kit never makes one up.
public enum OAMacAppGroup {
    /// The groups in the `com.apple.security.application-groups` entitlement
    public static var entitled: [String] { OAMacEntitlements.strings("com.apple.security.application-groups") }

    public static func isEntitled(_ id: String) -> Bool { entitled.contains(id) }

    /// The group container (`~/Library/Group Containers/<id>`). nil without the entitlement (macOS returns a path in an
    /// unentitled process too, but the sandbox will not let it write there, so the entitlement is checked first).
    public static func containerURL(_ id: String) -> URL? {
        guard isEntitled(id), let u = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id) else { return nil }
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    /// The group id in Info.plist (`key`, for example `OADBAppGroup`); nil for an empty or unresolved (`$(...)`) value
    public static func fromInfo(_ key: String, bundle: Bundle = .main) -> String? {
        guard let v = bundle.object(forInfoDictionaryKey: key) as? String, !v.isEmpty, !v.contains("$(") else { return nil }
        return v
    }
}

/// One file two processes can read and write at once: reads and read, change, write with `NSFileCoordinator`. Writes
/// are atomic (no half-written file is read); the change body always gets the file's latest state.
public final class OAMacCoordinatedFile: @unchecked Sendable {
    public let url: URL
    public init(url: URL) { self.url = url }

    public func read() throws -> Data? {
        var coordError: NSError?
        var result: Result<Data?, Error> = .success(nil)
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &coordError) { u in
            result = Result { FileManager.default.fileExists(atPath: u.path) ? try Data(contentsOf: u) : nil }
        }
        if let coordError { throw coordError }
        return try result.get()
    }

    /// `body` gets the file's current content (nil if none) and returns the content to write (nil: leave it alone).
    @discardableResult
    public func modify(_ body: (Data?) throws -> Data?) throws -> Bool {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var coordError: NSError?
        var result: Result<Bool, Error> = .success(false)
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forMerging, error: &coordError) { u in
            result = Result {
                let current = FileManager.default.fileExists(atPath: u.path) ? try Data(contentsOf: u) : nil
                guard let next = try body(current) else { return false }
                try next.write(to: u, options: .atomic)
                return true
            }
        }
        if let coordError { throw coordError }
        return try result.get()
    }
}

/// A Darwin notification (between processes, without content). In the sandbox the name must start with the group id:
/// `<group>.<topic>`.
public enum OAMacDarwinNotify {
    public static func post(_ name: String) {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(name as CFString), nil, nil, true)
    }

    /// `handler` is called as long as the observer is kept (possibly off the main thread). The posting process gets it
    /// too.
    public static func observe(_ name: String, _ handler: @escaping @Sendable () -> Void) -> Observer { Observer(name, handler) }

    public final class Observer: @unchecked Sendable {
        let name: String
        let handler: @Sendable () -> Void

        init(_ name: String, _ handler: @escaping @Sendable () -> Void) {
            self.name = name
            self.handler = handler
            let me = Unmanaged.passUnretained(self).toOpaque()
            CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), me, { _, observer, _, _, _ in
                guard let observer else { return }
                Unmanaged<Observer>.fromOpaque(observer).takeUnretainedValue().handler()
            }, name as CFString, nil, .deliverImmediately)
        }

        deinit {
            CFNotificationCenterRemoveObserver(CFNotificationCenterGetDarwinNotifyCenter(), Unmanaged.passUnretained(self).toOpaque(),
                                               CFNotificationName(name as CFString), nil)
        }
    }
}

/// A free-form JSON value: so fields another app (or a newer version) wrote, which this version does not know, are read
/// and written back as they were.
public enum OAJSON: Codable, Hashable, Sendable {
    case null, bool(Bool), number(Double), string(String), array([OAJSON]), object([String: OAJSON])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([OAJSON].self) { self = .array(a) }
        else { self = .object(try c.decode([String: OAJSON].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .number(let n): try c.encode(n)
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }
}

/// A key by name (for records decoded from a dictionary)
public struct OAAnyKey: CodingKey, Hashable, Sendable {
    public var stringValue: String
    public var intValue: Int? { nil }
    public init(_ s: String) { stringValue = s }
    public init?(stringValue: String) { self.stringValue = stringValue }
    public init?(intValue: Int) { nil }
}
