import Foundation
import Network
@testable import NetworkTrailSDK
import Pulse
import Testing

/// The SDK encodes the hello and the network events; the Mac decodes them. Both sides must agree.
struct HelloContractTests {
    @Test func macReadsTheHelloAndCreatedEventOfTheSDK() throws {
        let hello = ClientHello(
            deviceId: "com.example.Demo|SIM-A",
            deviceInfo: .init(
                name: "iPhone 17", model: "iPhone18,1", localizedModel: "iPhone18,1",
                systemName: "iOS", systemVersion: "27.0"
            ),
            appInfo: .init(bundleIdentifier: "com.example.Demo", name: "Demo", version: "1.0", build: "1"),
            launchedAt: Date(timeIntervalSince1970: 1_000),
            processID: 4242
        )
        let created = LoggerStore.Event.networkTaskCreated(.init(
            taskId: UUID(), taskType: .dataTask, createdAt: Date(),
            originalRequest: NetworkLogger.Request(URLRequest(url: URL(string: "https://example.com/users")!)),
            currentRequest: nil, label: nil, taskDescription: nil
        ))
        var events: [SessionEvent] = []
        var claims: [ClientClaim] = []
        // The `NWConnection` never starts. `close()` stops the ping timer that the hello starts.
        let connection = ClientConnection(
            connection: NWConnection(host: "127.0.0.1", port: 9, using: .tcp),
            verify: { claim in
                claims.append(claim)
                return VerifiedApp(id: claim.appID, deviceName: claim.deviceName)
            }
        ) { event in
            if case .inspector(let event) = event {
                events.append(event)
            }
        }
        defer { connection.close() }

        connection.process(data: try #require(hello.packet))
        connection.process(data: try #require(created.packet))

        guard events.count == 2,
              case .clientConnected(let client) = events[0],
              case .requestUpdated(let request) = events[1] else {
            Issue.record("Expected clientConnected and requestUpdated, got \(events)")
            return
        }
        #expect(client.id == "com.example.Demo|SIM-A")
        #expect(client.deviceName == "iPhone 17")
        #expect(client.appName == "Demo")
        #expect(client.bundleIdentifier == "com.example.Demo")
        #expect(client.systemVersion == "27.0")
        // The Mac checks the process that the hello names, and the address that the connection comes from.
        #expect(claims == [ClientClaim(
            processID: 4242, bundleIdentifier: "com.example.Demo", appID: "com.example.Demo|SIM-A", deviceName: "iPhone 17",
            peer: .hostPort(host: "127.0.0.1", port: 9)
        )])
        // `launchedAt` is not in the Pulse hello. The Mac needs it to tell a relaunch from a new connection.
        #expect(request.clientLaunchedAt == Date(timeIntervalSince1970: 1_000))
        #expect(request.url == "https://example.com/users")
    }
}
