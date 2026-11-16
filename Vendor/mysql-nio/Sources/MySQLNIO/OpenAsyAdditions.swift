// OpenAsy additions (VENDOR.md):
// 1) A connection over an existing channel (the SSH tunnel's direct TCP/IP channel; no local port is opened, so the
//    sandbox needs no network.server entitlement).
// 2) A general query over the text protocol: column names come with an empty result too, the rows affected are read
//    from the OK packet, binary columns (character set 63) are marked; rows after `maxRows` are not kept.
import NIOCore
import NIOConcurrencyHelpers
import Logging
import NIOSSL

extension MySQLConnection {
    public static func connect(
        establishedChannel channel: any Channel,
        username: String,
        database: String,
        password: String? = nil,
        tlsConfiguration: TLSConfiguration? = nil,
        serverHostname: String? = nil,
        logger: Logger = .init(label: "codes.vapor.mysql")
    ) -> EventLoopFuture<MySQLConnection> {
        // The pipeline can only be changed on the channel's event loop
        channel.eventLoop.flatSubmit {
            let sequence = MySQLPacketSequence()
            let done = channel.eventLoop.makePromise(of: Void.self)
            done.futureResult.whenFailure { _ in channel.close(mode: .all, promise: nil) }
            do {
                try channel.pipeline.syncOperations.addHandlers([
                    ByteToMessageHandler(MySQLPacketDecoder(sequence: sequence, logger: logger)),
                    MessageToByteHandler(MySQLPacketEncoder(sequence: sequence, logger: logger)),
                    MySQLConnectionHandler(logger: logger, state: .handshake(.init(
                        username: username, database: database, password: password,
                        tlsConfiguration: tlsConfiguration, serverHostname: serverHostname, done: done
                    )), sequence: sequence),
                ], position: .last)
            } catch {
                return channel.eventLoop.makeFailedFuture(error)
            }
            return done.futureResult.map { MySQLConnection(channel: channel, logger: logger) }
        }
    }

    public func openAsyTextQuery(_ sql: String, maxRows: Int) async throws -> OpenAsyMySQLResult {
        let cmd = OpenAsyTextQueryCommand(sql: sql, maxRows: maxRows)
        try await self.send(cmd, logger: self.logger).get()
        return cmd.result.withLockedValue { $0 }
    }
}

public struct OpenAsyMySQLResult: Sendable {
    public var columns: [String] = []
    /// MySQL column type (MYSQL_TYPE_*) and whether it is binary (character set 63: BLOB, BINARY, VARBINARY)
    public var types: [UInt8] = []
    public var binary: [Bool] = []
    public var rows: [[ByteBuffer?]] = []
    public var affectedRows: UInt64? = nil
    public var lastInsertID: UInt64? = nil
    public var truncated = false
}

private final class OpenAsyTextQueryCommand: MySQLCommand, @unchecked Sendable {
    enum State { case ready, columns(count: UInt64), rows, done }
    let sql: String
    let maxRows: Int
    var state = State.ready
    var defs: [MySQLProtocol.ColumnDefinition41] = []
    let result = NIOLockedValueBox(OpenAsyMySQLResult())

    init(sql: String, maxRows: Int) { self.sql = sql; self.maxRows = maxRows }

    func handle(packet: inout MySQLPacket, capabilities: MySQLProtocol.CapabilityFlags) throws -> MySQLCommandState {
        guard !packet.isError else {
            self.state = .done
            let err = try packet.decode(MySQLProtocol.ERR_Packet.self, capabilities: capabilities)
            throw MySQLError.server(err)
        }
        switch self.state {
        case .ready:
            if packet.isOK {
                let ok = try packet.decode(MySQLProtocol.OK_Packet.self, capabilities: capabilities)
                result.withLockedValue { $0.affectedRows = ok.affectedRows; $0.lastInsertID = ok.lastInsertID }
                self.state = .done
                return .done
            }
            let res = try packet.decode(MySQLProtocol.COM_QUERY_Response.self, capabilities: capabilities)
            self.state = .columns(count: res.columnCount)
            return .noResponse
        case .columns(let total):
            let c = try packet.decode(MySQLProtocol.ColumnDefinition41.self, capabilities: capabilities)
            defs.append(c)
            if defs.count == numericCast(total) {
                self.state = .rows
                result.withLockedValue {
                    $0.columns = defs.map(\.name)
                    $0.types = defs.map { $0.columnType.raw }
                    $0.binary = defs.map { $0.characterSet == .binary && $0.columnType.isBlobLike }
                }
            }
            return .noResponse
        case .rows:
            guard !packet.isEOF else {
                self.state = .done
                return .done
            }
            let data = try MySQLProtocol.TextResultSetRow.decode(from: &packet, columnCount: defs.count)
            result.withLockedValue {
                if $0.rows.count >= maxRows { $0.truncated = true } else { $0.rows.append(data.values) }
            }
            return .noResponse
        case .done:
            throw MySQLError.protocolError
        }
    }

    func activate(capabilities: MySQLProtocol.CapabilityFlags) throws -> MySQLCommandState {
        try .response([.encode(MySQLProtocol.COM_QUERY(query: self.sql), capabilities: capabilities)])
    }
}

extension MySQLProtocol.DataType {
    var raw: UInt8 { self.rawValue }
    var isBlobLike: Bool {
        [MySQLProtocol.DataType.tinyBlob, .mediumBlob, .longBlob, .blob, .varString, .string, .varchar].contains(self)
    }
}
