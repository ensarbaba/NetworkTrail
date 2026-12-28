import Foundation
import Testing

struct AgentSnapshotTests {
    private let app = CapturedClient(
        id: "com.example.A|SIM-A", deviceName: "iPhone", appName: "A", bundleIdentifier: "com.example.A", systemVersion: "27.0"
    )

    @Test func listAppsCountsTheRequestsOfEachApp() throws {
        let json = try object(snapshot([request(), request()]).reply(to: AgentQuery(tool: .listApps)))
        let apps = try #require(json["apps"] as? [[String: Any]])
        #expect(apps.count == 1)
        #expect(apps[0]["id"] as? String == app.id)
        #expect(apps[0]["requestCount"] as? Int == 2)
    }

    @Test func listRequestsFiltersAndHasNoBodies() throws {
        let failed = request(url: "https://a.com/login", status: 401, response: #"{"error":"locked"}"#)
        let snapshot = snapshot([failed, request(url: "https://a.com/feed", duration: 3)])

        for (arguments, path) in [
            (AgentQuery.Arguments(failed: true), "login"), (.init(status: 401), "login"),
            (.init(search: "LOGIN"), "login"), (.init(slow: true), "feed"),
        ] {
            let reply = snapshot.reply(to: AgentQuery(tool: .listRequests, arguments: arguments))
            let rows = try #require(try object(reply)["requests"] as? [[String: Any]])
            #expect(rows.map { $0["url"] as? String } == ["https://a.com/\(path)"])
            #expect(!reply.text.contains("locked"))
        }
    }

    @Test func listRequestsKeepsTheLimitAndGivesTheFullCount() throws {
        let reply = snapshot([request(), request(), request()])
            .reply(to: AgentQuery(tool: .listRequests, arguments: .init(limit: 2)))
        let json = try object(reply)
        #expect((json["requests"] as? [Any])?.count == 2)
        #expect(json["matchCount"] as? Int == 3)
    }

    @Test func secretsAreMaskedInEachAnswer() {
        var secret = request(url: "https://a.com/x?token=S3CRET", response: #"{"password":"S3CRET","url":"https://a.com/x?token=S3CRET"}"#)
        secret.requestHeaders = ["Authorization": "Bearer S3CRET"]
        secret.statusCode = nil
        secret.error = CapturedError(
            domain: NSURLErrorDomain, code: -1001, debugDescription: "NSErrorFailingURLKey=https://a.com/x?token=S3CRET"
        )
        let snapshot = snapshot([secret])

        #expect(!snapshot.reply(to: AgentQuery(tool: .listRequests)).text.contains("S3CRET"))
        let detail = snapshot.reply(to: AgentQuery(tool: .getRequest, arguments: .init(id: secret.id.uuidString)))
        #expect(!detail.isError)
        #expect(!detail.text.contains("S3CRET"))
    }

    @Test func searchDoesNotFindASecretValue() throws {
        let reply = snapshot([request(url: "https://a.com/x?token=S3CRET")])
            .reply(to: AgentQuery(tool: .listRequests, arguments: .init(search: "S3C")))
        #expect(try object(reply)["matchCount"] as? Int == 0)
    }

    @Test func aLongBodyIsCutWithANote() throws {
        let long = request(response: String(repeating: "a", count: 20_000))
        let reply = snapshot([long]).reply(to: AgentQuery(tool: .getRequest, arguments: .init(id: long.id.uuidString)))
        let body = try #require(try object(reply)["responseBody"] as? [String: Any])
        #expect((body["text"] as? String)?.count == 16_384)
        #expect(body["note"] as? String == "Only the first 16384 of 20000 bytes.")
    }

    @Test func unknownIDsAreErrors() {
        let snapshot = snapshot([request()])
        #expect(snapshot.reply(to: AgentQuery(tool: .getRequest, arguments: .init(id: "x"))).isError)
        #expect(snapshot.reply(to: AgentQuery(tool: .listRequests, arguments: .init(app: "x"))).isError)
    }

    private func snapshot(_ requests: [CapturedRequest]) -> AgentSnapshot {
        AgentSnapshot(clients: [app], requests: requests, hiddenRequestCount: 0, isPaused: false, healthLimits: .defaults)
    }

    private func object(_ reply: AgentReply) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: Data(reply.text.utf8)) as? [String: Any])
    }

    private func request(
        url: String = "https://a.com/1", status: Int = 200, duration: TimeInterval = 0.1, response: String? = nil
    ) -> CapturedRequest {
        CapturedRequest(
            id: UUID(), clientID: app.id, clientLaunchedAt: .now, createdAt: .now, method: "GET", url: url,
            statusCode: status, duration: duration, requestHeaders: [:], responseHeaders: [:],
            requestBody: nil, responseBody: response.map { Data($0.utf8) }, error: nil, isComplete: true
        )
    }
}
