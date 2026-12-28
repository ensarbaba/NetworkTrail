import Foundation
@testable import NetworkTrailSDK
import Pulse
import Testing

struct PulseNetworkMessageCodecTests {
    @Test func roundTripKeepsRequestResponseAndBodies() throws {
        let event = makeEvent(
            requestBody: Data(#"{"hello":"NetworkTrail"}"#.utf8),
            responseBody: Data(#"{"ok":true}"#.utf8)
        )

        let decoded = try PulseNetworkMessageCodec.decode(PulseNetworkMessageCodec.encode(event))

        #expect(decoded.taskId == event.taskId)
        #expect(decoded.createdAt == event.createdAt)
        #expect(decoded.originalRequest.httpMethod == "POST")
        #expect(decoded.originalRequest.url == event.originalRequest.url)
        #expect(decoded.originalRequest.headers?["Content-Type"] == "application/json")
        #expect(decoded.response?.statusCode == 201)
        #expect(decoded.requestBody == event.requestBody)
        #expect(decoded.responseBody == event.responseBody)
    }

    @Test func roundTripWithoutBodiesDecodesNilBodies() throws {
        let event = makeEvent(requestBody: nil, responseBody: nil)

        let decoded = try PulseNetworkMessageCodec.decode(PulseNetworkMessageCodec.encode(event))

        #expect(decoded.requestBody == nil)
        #expect(decoded.responseBody == nil)
    }

    @Test func roundTripThroughPacketFraming() throws {
        let event = makeEvent(requestBody: nil, responseBody: Data("pong".utf8))
        let packet = try PulsePacketCodec.encode(
            code: PulsePacketCode.storeEventNetworkTaskCompleted.rawValue,
            body: PulseNetworkMessageCodec.encode(event)
        )

        let (decodedPacket, size) = try PulsePacketCodec.decode(buffer: packet)
        let decoded = try PulseNetworkMessageCodec.decode(decodedPacket.body)

        #expect(size == packet.count)
        #expect(decodedPacket.code == PulsePacketCode.storeEventNetworkTaskCompleted.rawValue)
        #expect(decoded.responseBody == Data("pong".utf8))
    }

    @Test func lengthAboveTheLimitIsNotAPacket() {
        // The first bytes of an HTTP request: the code is "P", and the length is "OST " (1.3 GB).
        #expect(throws: PulsePacketParsingError.unsupportedContentSize) {
            _ = try PulsePacketCodec.decode(buffer: Data("POST / HTTP/1.1\r\n\r\n".utf8))
        }
    }

    @Test func incompletePacketNeedsMoreData() throws {
        let packet = try PulsePacketCodec.encode(code: PulsePacketCode.ping.rawValue, body: Data("ping".utf8))

        #expect(throws: PulsePacketParsingError.notEnoughData) {
            _ = try PulsePacketCodec.decode(buffer: packet.dropLast())
        }
    }

    @Test func decompressionStopsAboveTheLimit() throws {
        let compressed = try (Data(count: 1_000) as NSData).compressed(using: .lzfse) as Data
        #expect(try compressed.decompressedLZFSE(limit: 1_000) == Data(count: 1_000))
        #expect(throws: PulsePacketParsingError.unsupportedContentSize) {
            _ = try compressed.decompressedLZFSE(limit: 999)
        }
    }

    private func makeEvent(requestBody: Data?, responseBody: Data?) -> LoggerStore.Event.NetworkTaskCompleted {
        let url = URL(string: "https://example.com/post")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let response = HTTPURLResponse(url: url, statusCode: 201, httpVersion: nil, headerFields: nil)!
        return LoggerStore.Event.NetworkTaskCompleted(
            taskId: UUID(),
            taskType: .dataTask,
            createdAt: Date(timeIntervalSince1970: 1_000),
            originalRequest: NetworkLogger.Request(request),
            currentRequest: NetworkLogger.Request(request),
            response: NetworkLogger.Response(response),
            error: nil,
            requestBody: requestBody,
            responseBody: responseBody,
            metrics: nil,
            label: nil,
            taskDescription: nil
        )
    }
}
