import Foundation
import Observation

/// What the request table shows: every request, or the requests of one app.
public enum RequestScope: Hashable {
    case all
    case app(CapturedClient.ID)
}

/// The health filter above the request table (`SessionInsights`).
public enum HealthFilter: CaseIterable, Identifiable {
    case all
    case failed
    case slow
    case duplicates

    public var id: Self { self }
}

/// Why the listener cannot accept connections, and when the failure came. Each failed Retry gives a new date.
public struct ListenerFailure {
    public let reason: String
    public let date: Date
}

/// `SessionStore` holds live Mac UI state: connected apps, HTTP rows, selection, the search text, and the health filter.
///
/// Owns a `PulseListenerServer` and applies each `SessionEvent`. The settings are saved in `UserDefaults`.
/// SwiftUI views update when a property that they read changes.
@Observable
@MainActor
public final class SessionStore {
    /// Apps that have said hello, latest launch first.
    public var clients: [CapturedClient] = []
    /// HTTP rows from every client; the list view usually shows `filteredRequests`.
    /// Each change builds the derived lists again, so change it once for many rows.
    public var requests: [CapturedRequest] = [] {
        didSet { rebuildLists() }
    }
    /// The sidebar selection.
    public var scope: RequestScope = .all {
        didSet { rebuildLists() }
    }
    public var selectedRequestID: UUID?
    /// Search text from the toolbar: matches URL, method, or status code (case-insensitive URL/method).
    public var filterText = "" {
        didSet { rebuildLists() }
    }
    /// The active health filter. Not saved: each start shows all requests.
    public var healthFilter = HealthFilter.all {
        didSet { rebuildLists() }
    }
    /// True while the table is paused: request updates wait in `pausedUpdates` until Resume.
    /// Not saved: each start is live.
    public private(set) var isPaused = false
    /// Request updates that arrived while paused, in arrival order. A newer update of a request
    /// replaces the older one in its place.
    private var pausedUpdates: [CapturedRequest] = []
    /// Calls that were in progress at Clear. Each one sends one more update, at its end, and that update is ignored.
    private var clearedCallIDs: Set<UUID> = []
    /// The limits of the Slow and Duplicate rules. Saved on each change.
    public var healthLimits = HealthLimits.saved {
        didSet {
            healthLimits.save()
            rebuildLists()
        }
    }
    /// The hosts that the user unchecked in the Hosts popover (`CapturedRequest.hostKey`), one set for all apps.
    /// Their requests are still captured, but no view shows or counts them. Saved on each change.
    /// A new host is not in the set, so it shows: nothing is hidden until the user hides it.
    public var hiddenHosts = HiddenHostsStorage.load() {
        didSet {
            HiddenHostsStorage.save(hiddenHosts)
            rebuildLists()
        }
    }
    /// True while iPhones can find this Mac through Bonjour. Saved on each change.
    public var receivesFromIPhones = UserDefaults.standard.bool(forKey: "listener.receivesFromIPhones") {
        didSet {
            UserDefaults.standard.set(receivesFromIPhones, forKey: "listener.receivesFromIPhones")
            server?.setReceivesFromIPhones(receivesFromIPhones)
        }
    }
    /// True while the views show the real secret values. Not saved: each start masks them.
    public var showsSecrets = false
    /// Why the listener cannot accept connections, and when. Nil while it works.
    public var listenerFailure: ListenerFailure?
    /// True while the Setup Snippet sheet shows. The button in the bottom bar and the File menu set it.
    public var isShowingSetupSnippet = false
    /// True while the request inspector shows. The toolbar button and the View menu toggle it;
    /// a double-click or Return on a table row opens it.
    public var isInspectorShown = false

    private var server: PulseListenerServer?

    /// The most requests that the session keeps, and the most bytes of their bodies. Above a limit,
    /// the oldest requests go, so that the memory of the app has a limit. The Pause queue has the same limits.
    static let maxRequests = 10_000
    static let maxBodyBytes = 500 * 1024 * 1024

    public init() {}

    /// Start the listener. Second call does nothing while one is already running.
    public func startListening() {
        guard server == nil else { return }
        let server = PulseListenerServer { [weak self] event in
            self?.handle(event)
        }
        self.server = server
        server.setReceivesFromIPhones(receivesFromIPhones)
        server.start()
    }

    /// Replace the failed listener with a new one, for example after the app that held the port quit.
    public func retryListening() {
        server?.restart()
    }

    /// Apply one `SessionEvent` from the listener: ready/fail, device join/leave, or insert/replace a request.
    func handle(_ event: SessionEvent) {
        switch event {
        case .listenerReady:
            listenerFailure = nil
        case .listenerFailed(let message):
            listenerFailure = ListenerFailure(reason: message, date: .now)
        case .clientConnected(let client):
            clients.removeAll { $0.id == client.id }
            clients.insert(client, at: 0)
        case .clientDisconnected(let client):
            // Compares the whole value, with `connectedAt`: a newer connection of the same app is not equal.
            if let index = clients.firstIndex(of: client) {
                clients[index].isConnected = false
            }
        case .requestUpdated(let request):
            if clearedCallIDs.remove(request.id) != nil { return }
            if isPaused {
                if let index = pausedUpdates.firstIndex(where: { $0.id == request.id }) {
                    pausedUpdates[index] = request
                } else {
                    pausedUpdates.append(request)
                }
                removeOldestPausedUpdates()
            } else {
                apply([request])
            }
        }
    }

    /// Insert each new row on top, or replace the row with the same ID. Then remove the oldest rows
    /// until the table is within `maxRequests` and `maxBodyBytes`; the newest row always stays.
    /// A removed row that the inspector shows is no longer selected.
    /// The changes go to a copy, and `requests` changes once, so the derived lists are built once.
    private func apply(_ updates: [CapturedRequest]) {
        var rows = requests
        for request in updates {
            if let index = rows.firstIndex(where: { $0.id == request.id }) {
                rows[index] = request
            } else {
                rows.insert(request, at: 0)
            }
            if selectedRequestID == nil, isShown(request) {
                selectedRequestID = request.id
            }
        }
        var bodyBytes = rows.reduce(0) { $0 + Self.bodySize(of: $1) }
        while rows.count > 1, rows.count > Self.maxRequests || bodyBytes > Self.maxBodyBytes {
            let removed = rows.removeLast()
            bodyBytes -= Self.bodySize(of: removed)
            if removed.id == selectedRequestID {
                selectedRequestID = nil
            }
        }
        requests = rows
    }

    /// The same limits for the updates that wait for Resume. The table does not change while paused.
    private func removeOldestPausedUpdates() {
        var bodyBytes = pausedUpdates.reduce(0) { $0 + Self.bodySize(of: $1) }
        while pausedUpdates.count > 1, pausedUpdates.count > Self.maxRequests || bodyBytes > Self.maxBodyBytes {
            bodyBytes -= Self.bodySize(of: pausedUpdates.removeFirst())
        }
    }

    private static func bodySize(of request: CapturedRequest) -> Int {
        (request.requestBody?.count ?? 0) + (request.responseBody?.count ?? 0)
    }

    /// Pause: the table, its counts, and running rows stop changing. Resume: the waiting updates apply in order.
    public func togglePause() {
        if isPaused {
            apply(pausedUpdates)
            pausedUpdates.removeAll()
        }
        isPaused.toggle()
    }

    /// Number of new requests in `scope` that wait for Resume. Updates of rows in the table
    /// and requests to hidden hosts do not count.
    public var waitingRequestCount: Int {
        let shownIDs = Set(requests.map(\.id))
        return pausedUpdates.filter { !shownIDs.contains($0.id) && isInScope($0) && isShown($0) }.count
    }

    /// Remove a disconnected app and its requests. If the sidebar showed that app, it shows all requests.
    /// Not for a connected app: its next requests would have no row in the sidebar.
    public func removeApp(_ id: CapturedClient.ID) {
        if selectedRequest?.clientID == id {
            selectedRequestID = nil
        }
        clients.removeAll { $0.id == id }
        requests.removeAll { $0.clientID == id }
        pausedUpdates.removeAll { $0.clientID == id }
        if scope == .app(id) {
            scope = .all
        }
    }

    /// The app with this ID, if it is in the session.
    public func client(id: CapturedClient.ID) -> CapturedClient? {
        clients.first { $0.id == id }
    }

    /// Apps in sidebar order: connected apps first, then disconnected apps. Each group keeps latest launch first.
    public var sortedClients: [CapturedClient] {
        clients.filter(\.isConnected) + clients.filter { !$0.isConnected }
    }

    /// Show every request of the selected app: clear the search text and the health filter, and show all hosts.
    /// The app stays selected.
    public func clearFilters() {
        filterText = ""
        healthFilter = .all
        hiddenHosts = []
    }

    /// Remove the requests in `scope`, and the updates of `scope` that wait for Resume. The app rows stay.
    /// A removed call that is still in progress does not come back when it finishes.
    public func clearRequests() {
        for request in requests + pausedUpdates where isInScope(request) && !request.isComplete {
            clearedCallIDs.insert(request.id)
        }
        requests.removeAll(where: isInScope)
        pausedUpdates.removeAll(where: isInScope)
        if selectedRequest == nil {
            selectedRequestID = nil
        }
    }

    /// True when Clear has something to remove: rows in `scope`, or new requests that wait for Resume.
    public var canClear: Bool {
        !scopedRequests.isEmpty || waitingRequestCount > 0
    }

    // The derived lists. Each view reads them often, so `rebuildLists()` builds them once for each change
    // of an input (`requests`, `scope`, `hiddenHosts`, `healthFilter`, `filterText`, `healthLimits`).
    // With 10,000 rows, building them on each read took about 150 ms for each new request.

    /// Rows in `scope`, also the requests to hidden hosts. Clear removes all of them.
    public private(set) var scopedRequests: [CapturedRequest] = []
    /// Rows in `scope` without the requests to hidden hosts, before the health filter and `filterText`.
    public private(set) var visibleRequests: [CapturedRequest] = []
    /// Failed, slow, and duplicate requests in `visibleRequests`, before `filterText`.
    public private(set) var insights = SessionInsights(requests: [], limits: .defaults)
    /// `visibleRequests` narrowed by `healthFilter` and `filterText`.
    public private(set) var filteredRequests: [CapturedRequest] = []
    /// Number of requests of each app, without the requests to hidden hosts.
    public private(set) var requestCounts: [CapturedClient.ID: Int] = [:]

    private func rebuildLists() {
        // The host filter parses each URL, so it runs once, before the cheap scope filter.
        let shown = requests.filter(isShown)
        scopedRequests = requests.filter(isInScope)
        visibleRequests = shown.filter(isInScope)
        requestCounts = shown.reduce(into: [:]) { counts, request in
            counts[request.clientID, default: 0] += 1
        }
        let insights = SessionInsights(requests: visibleRequests, limits: healthLimits)
        self.insights = insights
        var rows = visibleRequests
        if healthFilter != .all {
            rows = rows.filter { request in
                switch healthFilter {
                case .all: true
                case .failed: insights.failed.contains(request.id)
                case .slow: insights.slow.contains(request.id)
                case .duplicates: insights.duplicates[request.id] != nil
                }
            }
        }
        let trimmed = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            rows = rows.filter {
                $0.url.localizedCaseInsensitiveContains(trimmed)
                    || $0.method.localizedCaseInsensitiveContains(trimmed)
                    || ($0.statusCode.map(String.init) ?? "").contains(trimmed)
            }
        }
        filteredRequests = rows
    }

    private func isInScope(_ request: CapturedRequest) -> Bool {
        guard case .app(let id) = scope else { return true }
        return request.clientID == id
    }

    /// False when the user hid the host of `request`. Without hidden hosts, the URL is not parsed.
    private func isShown(_ request: CapturedRequest) -> Bool {
        hiddenHosts.isEmpty || !hiddenHosts.contains(request.hostKey)
    }

    /// `request` as the inspector shows and copies it: secret values masked unless `showsSecrets` is true.
    /// The health rules, the duplicates, and the search use the real request.
    /// The masking reads the full bodies, so it runs off the main thread.
    public func displayed(_ request: CapturedRequest) async -> CapturedRequest {
        guard !showsSecrets else { return request }
        return await Task.detached(priority: .userInitiated) { request.redacted() }.value
    }

    /// Like `displayed(_:)`, but only the URL is masked: for table rows, which show no headers or bodies.
    public func displayedRow(_ request: CapturedRequest) -> CapturedRequest {
        showsSecrets ? request : request.redactingURL()
    }

    /// The text of Copy as cURL, with masked secrets as in `displayed(_:)`.
    public func curlCommand(for request: CapturedRequest) async -> String {
        let displayedRequest = await displayed(request)
        return await Task.detached(priority: .userInitiated) { CurlBuilder.make(from: displayedRequest) }.value
    }

    /// The text of Copy Request and Response: `request` and its response as HTTP message text, with its app
    /// and with masked secrets as in `displayed(_:)`.
    public func requestAndResponseText(of request: CapturedRequest) async -> String {
        let app = client(id: request.clientID)
        let displayedRequest = await displayed(request)
        return await Task.detached(priority: .userInitiated) {
            RequestResponseTextBuilder.make(from: displayedRequest, client: app)
        }.value
    }

    /// The request that the inspector shows, if any. Nil while its host is hidden.
    public var selectedRequest: CapturedRequest? {
        guard let selectedRequestID else { return nil }
        return requests.first { $0.id == selectedRequestID && isShown($0) }
    }
}

/// The hidden hosts in `UserDefaults`, so that they stay hidden after NetworkTrail starts again.
/// Not `@AppStorage`: `SessionStore` filters the requests with them, so the store holds them.
enum HiddenHostsStorage {
    private static let key = "hostFilter.hiddenHosts"

    static func load() -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
    }

    static func save(_ hosts: Set<String>) {
        UserDefaults.standard.set(hosts.sorted(), forKey: key)
    }
}
