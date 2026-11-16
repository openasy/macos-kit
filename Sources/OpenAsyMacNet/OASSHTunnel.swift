import Foundation
import Citadel
import Crypto
import NIOCore
import NIOSSH

/// SSH tunnel (Citadel and SwiftNIO SSH). A "direct TCP/IP" channel to the remote server is opened; the database driver
/// uses the channel as its own socket. No local port is opened (the sandbox needs no `network.server`). Key types:
/// Ed25519 and RSA (OpenSSH format, with a passphrase too), ECDSA (PEM "EC PRIVATE KEY"); password sign-in.
public struct OASSHConfig: Sendable, Equatable {
    public enum Auth: Sendable, Equatable {
        case password(String)
        /// The private key file's content and, if any, its passphrase
        case key(Data, passphrase: String?)
    }
    public var host: String
    public var port: Int
    public var user: String
    public var auth: Auth
    public init(host: String, port: Int = 22, user: String, auth: Auth) {
        self.host = host; self.port = port; self.user = user; self.auth = auth
    }
}

public enum OASSHError: Error, Equatable, LocalizedError {
    /// First connection: the server's fingerprint is not confirmed yet (shown to the user, stored once confirmed)
    case unknownHost(fingerprint: String)
    /// The stored fingerprint changed: no connection is made
    case hostKeyChanged(expected: String, got: String)
    case unsupportedKey(String)
    case badKey(String)

    public var errorDescription: String? {
        switch self {
        case .unknownHost(let f): "SSH host key not trusted yet: \(f)"
        case .hostKeyChanged(let e, let g): "SSH host key changed (expected \(e), got \(g))"
        case .unsupportedKey(let t): "Unsupported SSH key type: \(t)"
        case .badKey(let m): "Cannot read SSH key: \(m)"
        }
    }
}

/// The server key's fingerprint, as OpenSSH writes it: `SHA256:<base64, unpadded>`
public enum OASSHFingerprint {
    public static func of(_ key: NIOSSHPublicKey) -> String {
        let line = String(openSSHPublicKey: key)
        let parts = line.split(separator: " ")
        guard parts.count >= 2, let wire = Data(base64Encoded: String(parts[1])) else { return "SHA256:?" }
        let digest = SHA256.hash(data: wire)
        return "SHA256:" + Data(digest).base64EncodedString().replacingOccurrences(of: "=", with: "")
    }
}

/// Known hosts (like known_hosts): "host:port" to a fingerprint. JSON in the app's own folder.
public final class OAKnownHosts: @unchecked Sendable {
    private let url: URL
    private let lock = NSLock()
    public init(url: URL) { self.url = url }

    public func fingerprint(host: String, port: Int) -> String? {
        lock.withLock { load()["\(host.lowercased()):\(port)"] }
    }

    public func trust(host: String, port: Int, fingerprint: String) {
        lock.withLock {
            var all = load()
            all["\(host.lowercased()):\(port)"] = fingerprint
            if let d = try? JSONEncoder().encode(all) {
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? d.write(to: url, options: .atomic)
            }
        }
    }

    public func forget(host: String, port: Int) {
        lock.withLock {
            var all = load()
            all.removeValue(forKey: "\(host.lowercased()):\(port)")
            if let d = try? JSONEncoder().encode(all) { try? d.write(to: url, options: .atomic) }
        }
    }

    public func all() -> [String: String] { lock.withLock { load() } }

    private func load() -> [String: String] {
        guard let d = try? Data(contentsOf: url), let m = try? JSONDecoder().decode([String: String].self, from: d) else { return [:] }
        return m
    }
}

private final class FingerprintValidator: NIOSSHClientServerAuthenticationDelegate, @unchecked Sendable {
    let expected: String?
    private(set) var seen: String?
    init(expected: String?) { self.expected = expected }
    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        let f = OASSHFingerprint.of(hostKey)
        seen = f
        guard let expected else {
            validationCompletePromise.fail(OASSHError.unknownHost(fingerprint: f))
            return
        }
        if expected == f { validationCompletePromise.succeed(()) } else {
            validationCompletePromise.fail(OASSHError.hostKeyChanged(expected: expected, got: f))
        }
    }
}

public final class OASSHTunnel: @unchecked Sendable {
    public let client: SSHClient
    public let fingerprint: String

    private init(client: SSHClient, fingerprint: String) { self.client = client; self.fingerprint = fingerprint }

    /// Connects. `trusted`: a fingerprint confirmed earlier (without it the connection stops with `unknownHost` and the
    /// UI asks).
    public static func open(_ cfg: OASSHConfig, trusted: String?, timeout: TimeAmount = .seconds(15)) async throws -> OASSHTunnel {
        let auth = try authMethod(cfg)
        let validator = FingerprintValidator(expected: trusted)
        var settings = SSHClientSettings(host: cfg.host, port: cfg.port, authenticationMethod: { auth }, hostKeyValidator: .custom(validator))
        settings.connectTimeout = timeout
        do {
            let client = try await SSHClient.connect(to: settings)
            return OASSHTunnel(client: client, fingerprint: validator.seen ?? trusted ?? "")
        } catch {
            // Citadel may wrap the validator's error in its own: rebuild it from the fingerprint we saw
            if let seen = validator.seen {
                if trusted == nil { throw OASSHError.unknownHost(fingerprint: seen) }
                if let t = trusted, t != seen { throw OASSHError.hostKeyChanged(expected: t, got: seen) }
            }
            throw error
        }
    }

    /// A channel to the remote target (the database server, by the name the SSH server sees). The channel reads and
    /// writes ByteBuffers.
    public func channel(to host: String, port: Int) async throws -> any Channel {
        let origin = try SocketAddress(ipAddress: "127.0.0.1", port: 0)
        return try await client.createDirectTCPIPChannel(
            using: SSHChannelType.DirectTCPIP(targetHost: host, targetPort: port, originatorAddress: origin)
        ) { ch in ch.eventLoop.makeSucceededVoidFuture() }
    }

    public func close() async {
        try? await client.close()
    }

    static func authMethod(_ cfg: OASSHConfig) throws -> SSHAuthenticationMethod {
        switch cfg.auth {
        case .password(let p):
            return .passwordBased(username: cfg.user, password: p)
        case .key(let data, let passphrase):
            guard let text = String(data: data, encoding: .utf8) else { throw OASSHError.badKey("not text") }
            let pass = passphrase.flatMap { $0.isEmpty ? nil : Data($0.utf8) }
            if text.contains("BEGIN EC PRIVATE KEY") || text.contains("BEGIN PRIVATE KEY") {
                if let k = try? P256.Signing.PrivateKey(pemRepresentation: text) { return .p256(username: cfg.user, privateKey: k) }
                if let k = try? P384.Signing.PrivateKey(pemRepresentation: text) { return .p384(username: cfg.user, privateKey: k) }
                if let k = try? P521.Signing.PrivateKey(pemRepresentation: text) { return .p521(username: cfg.user, privateKey: k) }
            }
            let type: SSHKeyType
            do { type = try SSHKeyDetection.detectPrivateKeyType(from: text) } catch { throw OASSHError.badKey("\(error)") }
            do {
                switch type.rawValue {
                case "ssh-ed25519":
                    return .ed25519(username: cfg.user, privateKey: try Curve25519.Signing.PrivateKey(sshEd25519: text, decryptionKey: pass))
                case "ssh-rsa":
                    return .rsa(username: cfg.user, privateKey: try Insecure.RSA.PrivateKey(sshRsa: text, decryptionKey: pass))
                default:
                    throw OASSHError.unsupportedKey(type.rawValue)
                }
            } catch let e as OASSHError { throw e } catch { throw OASSHError.badKey("\(error)") }
        }
    }
}
