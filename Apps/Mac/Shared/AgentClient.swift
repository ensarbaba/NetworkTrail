import Foundation
import Network

/// Where the Mac app and `networktrail-mcp` meet: a Unix domain socket that only this macOS user can open.
enum AgentSocket {
    static let path = URL.applicationSupportDirectory
        .appending(path: "NetworkTrail/agent.sock").path(percentEncoded: false)
}

/// Sends one `AgentQuery` to the Mac app and reads the `AgentReply`.
///
/// Each query has its own connection: one line of JSON goes out, then the reply comes back until the app
/// closes the connection.
enum AgentClient {
    /// Throws when the app does not answer: it is not open, or the access for AI agents is off.
    static func ask(_ query: AgentQuery, path: String = AgentSocket.path) async throws -> AgentReply {
        let connection = NWConnection(to: .unix(path: path), using: NWParameters(tls: nil, tcp: .init()))
        defer { connection.cancel() }
        try await connection.open()
        try await connection.write(JSONEncoder().encode(query) + Data("\n".utf8))
        return try await JSONDecoder().decode(AgentReply.self, from: connection.readToEnd())
    }
}

private extension NWConnection {
    func open() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            // All states come on one serial queue. After the first result, the handler is removed.
            stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    self?.stateUpdateHandler = nil
                    continuation.resume()
                case .waiting(let error), .failed(let error):
                    // `.waiting`: nothing listens on the socket now. Do not wait until something does.
                    self?.stateUpdateHandler = nil
                    continuation.resume(throwing: error)
                default:
                    break
                }
            }
            start(queue: DispatchQueue(label: "NetworkTrail.AgentClient"))
        }
    }

    func write(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            send(content: data, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            })
        }
    }

    func readToEnd() async throws -> Data {
        var data = Data()
        while true {
            let (chunk, isComplete) = try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<(Data?, Bool), any Error>) in
                receive(minimumIncompleteLength: 1, maximumLength: 65_536) { chunk, _, isComplete, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume(returning: (chunk, isComplete))
                    }
                }
            }
            data.append(chunk ?? Data())
            if isComplete { return data }
        }
    }
}
