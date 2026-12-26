import Foundation
import Network
@testable import NetworkTrailSDK
import Pulse
import Testing

struct URLSessionCaptureTests {
    /// iOS and macOS deliver the first data of a `text/plain` response two times. The capture keeps it one time.
    @Test func plainTextBodyIsRecordedOneTime() async throws {
        let (bodies, continuation) = AsyncStream.makeStream(of: Data?.self)
        var configuration = NetworkLogger.Configuration()
        configuration.willHandleEvent = { event in
            if case .networkTaskCompleted(let task) = event { continuation.yield(task.responseBody) }
            return nil
        }
        URLSessionCapture.enable(logger: NetworkLogger(configuration: configuration))

        let server = try await PlainTextServer.start(body: "hello")
        defer { server.cancel() }
        let port = try #require(server.port)
        let url = try #require(URL(string: "http://127.0.0.1:\(port)/"))
        let (body, _) = try await URLSession.shared.data(from: url)

        #expect(body == Data("hello".utf8))
        #expect(await bodies.first { _ in true } == Data("hello".utf8))
    }
}

/// Answers each connection with one `text/plain` response.
private enum PlainTextServer {
    static func start(body: String) async throws -> NWListener {
        let response = "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)"
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { _, _, _, _ in
                connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in })
            }
        }
        await withCheckedContinuation { ready in
            listener.stateUpdateHandler = { if case .ready = $0 { ready.resume() } }
            listener.start(queue: .global())
        }
        return listener
    }
}
