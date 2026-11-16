import Foundation
import NIOSSL

/// TLS mode: off, required (encrypted, certificate not checked), verify (certificate and name). An optional custom CA
/// (PEM) and a client certificate and key (PEM).
public struct OATLSConfig: Sendable, Equatable, Codable {
    public enum Mode: String, Sendable, Codable, CaseIterable { case off, require, verify }
    public var mode: Mode
    public var caPEM: Data?
    public var clientCertPEM: Data?
    public var clientKeyPEM: Data?

    public init(mode: Mode = .off, caPEM: Data? = nil, clientCertPEM: Data? = nil, clientKeyPEM: Data? = nil) {
        self.mode = mode; self.caPEM = caPEM; self.clientCertPEM = clientCertPEM; self.clientKeyPEM = clientKeyPEM
    }

    /// The SwiftNIO SSL configuration; nil when off
    public func nio() throws -> TLSConfiguration? {
        guard mode != .off else { return nil }
        var c = TLSConfiguration.makeClientConfiguration()
        c.certificateVerification = mode == .verify ? .fullVerification : .none
        if let caPEM {
            let certs = try NIOSSLCertificate.fromPEMBytes(Array(caPEM))
            c.trustRoots = .certificates(certs)
        }
        if let clientCertPEM, let clientKeyPEM {
            let certs = try NIOSSLCertificate.fromPEMBytes(Array(clientCertPEM))
            c.certificateChain = certs.map { .certificate($0) }
            c.privateKey = .privateKey(try NIOSSLPrivateKey(bytes: Array(clientKeyPEM), format: .pem))
        }
        return c
    }
}
