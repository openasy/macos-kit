// OpenAsy addition (VENDOR.md): the general query a database client needs. Results come as text (as the server writes
// them: numeric, timestamptz, jsonb, arrays ...); column names come with an empty result too, and the command tag
// ("UPDATE 3") gives the rows affected. Rows after `maxRows` are read but not kept (truncated).
import NIOCore
import NIOConcurrencyHelpers
import Logging

public struct OpenAsyTextResult: Sendable {
    public var columns: [String]
    public var typeOIDs: [UInt32]
    public var rows: [[String?]]
    public var commandTag: String
    public var truncated: Bool
}

extension PostgresConnection {
    public func openAsyTextQuery(_ sql: String, maxRows: Int, logger: Logger) async throws -> OpenAsyTextResult {
        let stream = try await self.queryStream(PostgresQuery(unsafeSQL: sql), logger: logger).get()
        let box = NIOLockedValueBox<(rows: [[String?]], truncated: Bool)>(([], false))
        try await stream.onRow { row in
            box.withLockedValue { st in
                if st.rows.count >= maxRows { st.truncated = true; return }
                var out: [String?] = []
                out.reserveCapacity(row.count)
                for cell in row { out.append(cell.bytes.map { String(buffer: $0) }) }
                st.rows.append(out)
            }
        }.get()
        let st = box.withLockedValue { $0 }
        return OpenAsyTextResult(
            columns: stream.rowDescription.map(\.name),
            typeOIDs: stream.rowDescription.map(\.dataType.rawValue),
            rows: st.rows,
            commandTag: stream.commandTag,
            truncated: st.truncated
        )
    }
}
