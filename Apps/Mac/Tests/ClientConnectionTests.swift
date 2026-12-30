import Foundation
import Network
import Pulse
import Testing

/// Feeds bytes to `ClientConnection.process(data:)` as the TCP receive loop does.
struct ClientConnectionTests {
    private let appID = "com.example.Demo|SIM-A"

    @Test func packetInTwoChunksGivesOneEvent() throws {
        let recorder = Recorder()
        defer { recorder.connection.close() }
        let hello = try helloPacket()

        recorder.connection.process(data: hello.prefix(hello.count / 2))
        #expect(recorder.events.isEmpty)
        #expect(!recorder.isClosed)

        recorder.connection.process(data: hello.dropFirst(hello.count / 2))
        #expect(recorder.events.count == 1)
        #expect(recorder.events.first?.connectedClient?.id == appID)
    }

    @Test func twoPacketsInOneChunkGiveTwoEvents() throws {
        let recorder = Recorder()
        defer { recorder.connection.close() }
        let id = UUID()

        recorder.connection.process(data: try helloPacket() + createdPacket(id: id, at: Date()))

        #expect(recorder.events.count == 2)
        #expect(recorder.events.first?.connectedClient?.id == appID)
        #expect(recorder.events.last?.updatedRequest?.id == id)
    }

    @Test func tooLargePacketClosesTheConnection() throws {
        let recorder = Recorder()
        defer { recorder.connection.close() }

        recorder.connection.process(data: try helloPacket())
        // The code is "P", and the length is "OST " (1.3 GB).
        recorder.connection.process(data: Data("POST / HTTP/1.1\r\n\r\n".utf8))

        #expect(recorder.isClosed)
        #expect(recorder.events.last?.disconnectedID == appID)
    }

    @Test func finishedCallKeepsTheStartOfItsCreatedEvent() throws {
        let recorder = Recorder()
        defer { recorder.connection.close() }
        let id = UUID()
        let taskStart = Date(timeIntervalSince1970: 1_000)
        let resumed = Date(timeIntervalSince1970: 1_001)
        let ended = Date(timeIntervalSince1970: 1_003)

        recorder.connection.process(data: try helloPacket())
        recorder.connection.process(data: try createdPacket(id: id, at: resumed))
        recorder.connection.process(data: try completedPacket(id: id, at: ended, taskStart: taskStart))

        let finished = try #require(recorder.events.last?.updatedRequest)
        #expect(finished.isComplete)
        #expect(finished.createdAt == resumed)
    }

    @Test func finishedCallWithoutCreatedEventStartsAtTaskIntervalStart() throws {
        let recorder = Recorder()
        defer { recorder.connection.close() }
        let taskStart = Date(timeIntervalSince1970: 1_000)
        let ended = Date(timeIntervalSince1970: 1_003)

        recorder.connection.process(data: try helloPacket())
        recorder.connection.process(data: try completedPacket(id: UUID(), at: ended, taskStart: taskStart))

        let finished = try #require(recorder.events.last?.updatedRequest)
        #expect(finished.createdAt == taskStart)
    }

    @Test func helloThatNoDeviceRunsGetsNoRowAndCloses() throws {
        let recorder = Recorder()
        recorder.answer = nil
        defer { recorder.connection.close() }

        recorder.connection.process(data: try helloPacket() + createdPacket(id: UUID(), at: Date()))

        #expect(recorder.events.isEmpty)
        #expect(recorder.isClosed)
    }

    @Test func iPhoneAppKeepsItsIDInEachLaunch() throws {
        var ids: [String?] = []
        for launch in ["RANDOM-1", "RANDOM-2"] {
            let recorder = Recorder()
            recorder.answer = VerifiedApp(id: "com.example.Demo|PHONE-A", deviceName: "My iPhone")
            defer { recorder.connection.close() }

            recorder.connection.process(data: try helloPacket(id: launch))

            ids.append(recorder.events.first?.connectedClient?.id)
        }
        #expect(ids == ["com.example.Demo|PHONE-A", "com.example.Demo|PHONE-A"])
    }

    // MARK: - Packets

    /// The JSON keys of the hello that the Mac decodes.
    private func helloPacket(id: String = "com.example.Demo|SIM-A") throws -> Data {
        let json = """
        {"deviceId": "\(id)",
         "deviceInfo": {"name": "iPhone 17", "model": "iPhone18,1", "localizedModel": "iPhone18,1",
                        "systemName": "iOS", "systemVersion": "27.0"},
         "appInfo": {"bundleIdentifier": "com.example.Demo", "name": "Demo"},
         "launchedAt": 0, "processID": 4242}
        """
        return try PulsePacketCodec.encode(code: PulsePacketCode.clientHello.rawValue, body: Data(json.utf8))
    }

    private func createdPacket(id: UUID, at date: Date) throws -> Data {
        let event = LoggerStore.Event.NetworkTaskCreated(
            taskId: id, taskType: .dataTask, createdAt: date,
            originalRequest: urlRequest, currentRequest: nil, label: nil, taskDescription: nil
        )
        return try PulsePacketCodec.encode(
            code: PulsePacketCode.storeEventNetworkTaskCreated.rawValue,
            body: JSONEncoder().encode(event)
        )
    }

    /// Pulse gives a completed event the date of its end (`at`).
    private func completedPacket(id: UUID, at date: Date, taskStart: Date) throws -> Data {
        let metrics = NetworkLogger.Metrics(
            taskInterval: DateInterval(start: taskStart, end: date), redirectCount: 0, transactions: []
        )
        let event = LoggerStore.Event.NetworkTaskCompleted(
            taskId: id, taskType: .dataTask, createdAt: date,
            originalRequest: urlRequest, currentRequest: nil, response: nil, error: nil,
            requestBody: nil, responseBody: nil, metrics: metrics, label: nil, taskDescription: nil
        )
        return try PulsePacketCodec.encode(
            code: PulsePacketCode.storeEventNetworkTaskCompleted.rawValue,
            body: PulseNetworkMessageCodec.encode(event)
        )
    }

    private var urlRequest: NetworkLogger.Request {
        NetworkLogger.Request(URLRequest(url: URL(string: "https://example.com/users")!))
    }
}

/// Records what a `ClientConnection` reports. Its `NWConnection` never starts.
/// Close the connection at the end of a test: that stops the ping timer that a hello starts.
private final class Recorder {
    var events: [SessionEvent] = []
    var isClosed = false
    var answer: VerifiedApp? = VerifiedApp(id: "com.example.Demo|SIM-A", deviceName: "iPhone 17")

    lazy var connection = ClientConnection(
        connection: NWConnection(host: "127.0.0.1", port: 9, using: .tcp),
        verify: { [unowned self] _ in answer }
    ) { [unowned self] event in
        switch event {
        case .inspector(let event): events.append(event)
        case .disconnected: isClosed = true
        }
    }
}

private extension SessionEvent {
    var connectedClient: CapturedClient? {
        if case .clientConnected(let client) = self { client } else { nil }
    }

    var updatedRequest: CapturedRequest? {
        if case .requestUpdated(let request) = self { request } else { nil }
    }

    var disconnectedID: String? {
        if case .clientDisconnected(let client) = self { client.id } else { nil }
    }
}
