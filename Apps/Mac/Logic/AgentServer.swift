import Foundation
import Network

/// Answers the queries of `networktrail-mcp` on a Unix domain socket.
///
/// Only programs of this macOS user can connect: the folder has mode 0700 and the socket 0600.
/// Start it only in the copy of NetworkTrail that holds the listener: `start()` replaces the socket file.
@MainActor
final class AgentServer {
    /// A query is a short line of JSON. A longer one is not from `networktrail-mcp`.
    nonisolated private static let maxQueryBytes = 65_536

    private let path: String
    private let answer: @MainActor (AgentQuery) async -> AgentReply
    private let onFailure: @MainActor (String) -> Void
    private var listener: NWListener?

    init(
        path: String = AgentSocket.path,
        answer: @escaping @MainActor (AgentQuery) async -> AgentReply,
        onFailure: @escaping @MainActor (String) -> Void = { _ in }
    ) {
        self.path = path
        self.answer = answer
        self.onFailure = onFailure
    }

    func start() {
        guard listener == nil else { return }
        do {
            let folder = (path as NSString).deletingLastPathComponent
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder)
            // A socket file that a crash left makes the bind fail.
            unlink(path)
            let parameters = NWParameters(tls: nil, tcp: .init())
            parameters.requiredLocalEndpoint = .unix(path: path)
            let listener = try NWListener(using: parameters)
            listener.stateUpdateHandler = { [weak self, path] state in
                switch state {
                case .ready:
                    chmod(path, 0o600)
                case .waiting(let error), .failed(let error):
                    Task { @MainActor in self?.fail(error) }
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor in self?.accept(connection) }
            }
            listener.start(queue: .main)
            self.listener = listener
        } catch {
            fail(error)
        }
    }

    func stop() {
        guard let listener else { return }
        listener.stateUpdateHandler = nil
        listener.newConnectionHandler = nil
        listener.cancel()
        self.listener = nil
        unlink(path)
    }

    private func fail(_ error: any Error) {
        stop()
        onFailure(error.localizedDescription)
    }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: .main)
        receive(from: connection, buffer: Data())
    }

    /// Read until the end of the line, answer, and close.
    private func receive(from connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: Self.maxQueryBytes) { [weak self] data, _, isComplete, error in
            let buffer = buffer + (data ?? Data())
            Task { @MainActor in
                guard let self else { return connection.cancel() }
                if let end = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                    await self.reply(to: buffer[..<end], on: connection)
                } else if isComplete || error != nil || buffer.count > Self.maxQueryBytes {
                    connection.cancel()
                } else {
                    self.receive(from: connection, buffer: buffer)
                }
            }
        }
    }

    private func reply(to line: Data, on connection: NWConnection) async {
        let reply: AgentReply
        if let query = try? JSONDecoder().decode(AgentQuery.self, from: line) {
            reply = await answer(query)
        } else {
            reply = AgentReply(text: "NetworkTrail cannot read this query. Update NetworkTrail.", isError: true)
        }
        let data = try? JSONEncoder().encode(reply)
        connection.send(content: data, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}
