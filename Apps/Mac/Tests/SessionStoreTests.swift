import Foundation
import Testing

/// Serialized: `SessionStore()` reads the hidden hosts and the health limits from `UserDefaults.standard`
/// (here the defaults of the test process), and a test that changes them saves them there.
@MainActor
@Suite(.serialized)
struct SessionStoreTests {
    private let appA = "com.example.A|SIM-A"
    private let appB = "com.example.B|SIM-A"

    @Test func newRowGoesOnTopAndAnUpdateReplacesItInPlace() {
        let store = makeStore()
        let a = request(app: appA, url: "https://a.com/1")
        let b = request(app: appA, url: "https://a.com/2")
        var finishedA = a
        finishedA.statusCode = 200

        store.handle(.requestUpdated(a))
        store.handle(.requestUpdated(b))
        store.handle(.requestUpdated(finishedA))

        #expect(store.requests.map(\.id) == [b.id, a.id])
        #expect(store.requests[1].statusCode == 200)
    }

    @Test func oldestRowsGoAboveTheBodyLimitAndTheNewestStays() {
        let store = makeStore()
        let megabyte = 1024 * 1024
        // `Data(count:)` memory is not touched, so these bodies use almost no real memory.
        let first = request(app: appA, url: "https://a.com/1", responseBody: Data(count: 200 * megabyte))
        let second = request(app: appA, url: "https://a.com/2", responseBody: Data(count: 200 * megabyte))
        let largest = request(app: appA, url: "https://a.com/3", responseBody: Data(count: 600 * megabyte))

        store.handle(.requestUpdated(first))
        store.handle(.requestUpdated(second))
        #expect(store.requests.count == 2)
        #expect(store.selectedRequestID == first.id)

        store.handle(.requestUpdated(largest))

        #expect(store.requests.map(\.id) == [largest.id])
        #expect(store.selectedRequestID == nil)
    }

    @Test func agentsSeeAllAppsButNoHiddenHostsAndNoPausedUpdates() {
        let store = makeStore()
        let a = request(app: appA, url: "https://a.com/1")
        let b = request(app: appB, url: "https://b.com/1")
        store.handle(.requestUpdated(a))
        store.handle(.requestUpdated(b))
        store.handle(.requestUpdated(request(app: appA, url: "https://hidden.com/1")))
        store.hiddenHosts = ["hidden.com"]
        store.scope = .app(appA)
        store.filterText = "no match"
        store.togglePause()
        store.handle(.requestUpdated(request(app: appA, url: "https://a.com/2")))

        let snapshot = store.agentSnapshot()

        #expect(snapshot.requests.map(\.id) == [b.id, a.id])
        #expect(snapshot.hiddenRequestCount == 1)
        #expect(snapshot.isPaused)
    }

    @Test func pausedUpdatesWaitUntilResume() {
        let store = makeStore()
        let row = request(app: appA, url: "https://a.com/1")

        store.togglePause()
        store.handle(.requestUpdated(row))

        #expect(store.requests.isEmpty)
        #expect(store.waitingRequestCount == 1)

        store.togglePause()

        #expect(store.requests.map(\.id) == [row.id])
        #expect(store.waitingRequestCount == 0)
    }

    @Test func resumeKeepsTheArrivalOrderAndTheLastUpdate() {
        let store = makeStore()
        let a = request(app: appA, url: "https://a.com/1")
        let b = request(app: appA, url: "https://a.com/2")
        var finishedA = a
        finishedA.statusCode = 200
        store.togglePause()
        for update in [a, b, finishedA] {
            store.handle(.requestUpdated(update))
        }

        store.togglePause()

        #expect(store.requests.map(\.id) == [b.id, a.id])
        #expect(store.requests[1].statusCode == 200)
        #expect(store.selectedRequestID == a.id)
    }

    @Test func theBodyLimitAppliesWhilePaused() {
        let store = makeStore()
        let megabyte = 1024 * 1024
        let first = request(app: appA, url: "https://a.com/1", responseBody: Data(count: 300 * megabyte))
        let second = request(app: appA, url: "https://a.com/2", responseBody: Data(count: 300 * megabyte))
        store.togglePause()
        store.handle(.requestUpdated(first))
        store.handle(.requestUpdated(second))

        #expect(store.waitingRequestCount == 1)

        store.togglePause()

        #expect(store.requests.map(\.id) == [second.id])
    }

    @Test func scopeAndHiddenHostsNarrowTheListsAndCounts() {
        let store = makeStore()
        let shownOfA = request(app: appA, url: "https://a.com/1")
        let hiddenOfA = request(app: appA, url: "https://b.com/1")
        let shownOfB = request(app: appB, url: "https://a.com/2")
        for row in [shownOfA, hiddenOfA, shownOfB] {
            store.handle(.requestUpdated(row))
        }

        store.hiddenHosts = ["b.com"]

        #expect(store.requestCounts == [appA: 1, appB: 1])

        store.scope = .app(appA)

        #expect(store.filteredRequests.map(\.id) == [shownOfA.id])
        #expect(store.visibleRequests.map(\.id) == [shownOfA.id])
        #expect(store.scopedRequests.count == 2)
    }

    @Test func healthFilterAndSearchNarrowTheTable() {
        let store = makeStore()
        let failed = request(app: appA, url: "https://a.com/users", status: 500)
        let succeeded = request(app: appA, url: "https://a.com/orders", status: 200)
        store.handle(.requestUpdated(failed))
        store.handle(.requestUpdated(succeeded))

        store.healthFilter = .failed

        #expect(store.filteredRequests.map(\.id) == [failed.id])

        store.healthFilter = .all
        store.filterText = "  /orders "

        #expect(store.filteredRequests.map(\.id) == [succeeded.id])
    }

    @Test func clearAndRemoveAppKeepOtherApps() {
        let store = makeStore()
        store.handle(.clientConnected(client(appA)))
        let connectionOfB = client(appB)
        store.handle(.clientConnected(connectionOfB))
        let rowOfA = request(app: appA, url: "https://a.com/1")
        let rowOfB = request(app: appB, url: "https://a.com/2")
        store.handle(.requestUpdated(rowOfA))
        store.handle(.requestUpdated(rowOfB))

        store.scope = .app(appA)
        store.clearRequests()

        #expect(store.requests.map(\.id) == [rowOfB.id])
        #expect(store.clients.count == 2)

        store.scope = .app(appB)
        store.handle(.clientDisconnected(connectionOfB))
        store.removeApp(appB)

        #expect(store.clients.map(\.id) == [appA])
        #expect(store.requests.isEmpty)
        #expect(store.scope == .all)
    }

    @Test(arguments: [false, true])
    func callInProgressAtClearDoesNotComeBack(isPaused: Bool) {
        let store = makeStore()
        let started = request(app: appA, url: "https://a.com/1")
        var finished = started
        finished.statusCode = 200
        finished.isComplete = true
        if isPaused { store.togglePause() }

        store.handle(.requestUpdated(started))
        store.clearRequests()
        store.handle(.requestUpdated(finished))
        if isPaused { store.togglePause() }

        #expect(store.requests.isEmpty)
    }

    @Test func lateDisconnectOfAnOldConnectionKeepsTheAppConnected() {
        let store = makeStore()
        let old = client(appA, connectedAt: Date(timeIntervalSince1970: 1_000))
        let new = client(appA, connectedAt: Date(timeIntervalSince1970: 1_002))
        store.handle(.clientConnected(old))
        store.handle(.clientConnected(new))

        store.handle(.clientDisconnected(old))
        #expect(store.clients.map(\.isConnected) == [true])

        store.handle(.clientDisconnected(new))
        #expect(store.clients.map(\.isConnected) == [false])
    }

    @Test func displayAndCopiesMaskSecretsUntilShowSecrets() async {
        let store = makeStore()
        var row = request(app: appA, url: "https://a.com/1", status: 200, responseBody: Data(#"{"token":"SECRET-3"}"#.utf8))
        row.requestHeaders = ["X-Api-Key": "SECRET-1"]
        row.requestBody = Data(#"{"password":"SECRET-2"}"#.utf8)

        #expect(await store.displayed(row) == row.redacted())
        #expect(await !store.curlCommand(for: row).contains("SECRET"))
        #expect(await !store.requestAndResponseText(of: row).contains("SECRET"))

        store.showsSecrets = true

        #expect(await store.displayed(row) == row)
        #expect(await store.curlCommand(for: row).contains("SECRET-2"))
        #expect(await store.requestAndResponseText(of: row).contains("SECRET-3"))
    }

    /// A store without the hidden hosts and the health limits that an earlier test saved.
    private func makeStore() -> SessionStore {
        let store = SessionStore()
        store.hiddenHosts = []
        store.healthLimits = .defaults
        return store
    }

    private func request(app: String, url: String, status: Int? = nil, responseBody: Data? = nil) -> CapturedRequest {
        CapturedRequest(
            id: UUID(), clientID: app, clientLaunchedAt: Date(), createdAt: Date(),
            method: "GET", url: url, statusCode: status, duration: nil,
            requestHeaders: [:], responseHeaders: [:], requestBody: nil, responseBody: responseBody,
            error: nil, isComplete: status != nil
        )
    }

    private func client(_ id: String, connectedAt: Date = Date()) -> CapturedClient {
        CapturedClient(
            id: id, deviceName: "iPhone", appName: id, bundleIdentifier: id, systemVersion: "27.0",
            connectedAt: connectedAt
        )
    }
}
