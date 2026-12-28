import Foundation
import Testing

@MainActor
struct AgentServerTests {
    /// In `/tmp`: a socket path can have at most 103 bytes, and the temporary folder of the user is long.
    private let folder = "/tmp/nt-\(UUID().uuidString.prefix(8))"
    private var path: String { folder + "/agent.sock" }

    @Test func answersAQueryWithALargeReply() async throws {
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let text = String(repeating: "é", count: 300_000)
        let server = AgentServer(path: path) { query in
            AgentReply(text: query.arguments.search == "x" ? text : "wrong query")
        }
        server.start()
        defer { server.stop() }

        let query = AgentQuery(tool: .listRequests, arguments: .init(search: "x"))
        let reply = try await askWhenReady(query)

        #expect(reply.text == text)
        #expect(try mode(of: path) == 0o600)
        #expect(try mode(of: folder) == 0o700)
    }

    @Test func replacesTheSocketFileOfACrash() async throws {
        defer { try? FileManager.default.removeItem(atPath: folder) }
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try Data().write(to: URL(filePath: path))
        let server = AgentServer(path: path) { _ in AgentReply(text: "ok") }
        server.start()
        defer { server.stop() }

        #expect(try await askWhenReady(AgentQuery(tool: .listApps)).text == "ok")
    }

    @Test func aStoppedServerDoesNotAnswer() async throws {
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let server = AgentServer(path: path) { _ in AgentReply(text: "ok") }
        server.start()
        _ = try await askWhenReady(AgentQuery(tool: .listApps))
        server.stop()

        await #expect(throws: (any Error).self) {
            try await AgentClient.ask(AgentQuery(tool: .listApps), path: path)
        }
    }

    /// The listener needs a moment after `start()`.
    private func askWhenReady(_ query: AgentQuery) async throws -> AgentReply {
        for _ in 0..<50 {
            if let reply = try? await AgentClient.ask(query, path: path) { return reply }
            try await Task.sleep(for: .milliseconds(20))
        }
        return try await AgentClient.ask(query, path: path)
    }

    private func mode(of path: String) throws -> Int? {
        try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int
    }
}
