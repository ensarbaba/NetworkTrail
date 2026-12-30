import Foundation
import Pulse
import Testing
@testable import NetworkTrailSDK

struct MacSenderTests {
    /// An app can send a request directly after `NetworkTrail.start()`, before the sender runs.
    @Test func eventsBeforeTheSenderRunsAreKept() async throws {
        let store = try LoggerStore(storeURL: URL(fileURLWithPath: "/dev/null"), options: [.create, .inMemory])
        let events = MacSender.events(of: store)

        store.events.send(.networkTaskCreated(.init(
            taskId: UUID(), taskType: .dataTask, createdAt: Date(),
            originalRequest: .init(URLRequest(url: URL(string: "https://example.com/launch")!)),
            currentRequest: nil, label: nil, taskDescription: nil
        )))

        var iterator = events.makeAsyncIterator()
        guard case .networkTaskCreated(let event) = await iterator.next() else {
            Issue.record("no event")
            return
        }
        #expect(event.originalRequest.url?.path == "/launch")
    }
}
