import Foundation

/// A list of requests, newest first, that cannot grow without a limit.
struct RequestLog {
    /// The most requests, and the most bytes of their bodies. Above a limit, the oldest requests go.
    static let maxRequests = 10_000
    static let maxBodyBytes = 500 * 1024 * 1024

    private(set) var requests: [CapturedRequest] = []

    /// Add `updates` in arrival order, then remove the oldest requests above a limit.
    mutating func add(_ updates: [CapturedRequest]) {
        for request in updates {
            addOrReplace(request)
        }
        removeOldest()
    }

    mutating func removeAll(where shouldRemove: (CapturedRequest) -> Bool) {
        requests.removeAll(where: shouldRemove)
    }

    func contains(_ id: CapturedRequest.ID) -> Bool {
        requests.contains { $0.id == id }
    }

    /// A call sends two updates with one ID: at its start and at its end. The second one replaces the first.
    private mutating func addOrReplace(_ request: CapturedRequest) {
        if let index = requests.firstIndex(where: { $0.id == request.id }) {
            requests[index] = request
        } else {
            requests.insert(request, at: 0)
        }
    }

    /// The newest request always stays, also when its body alone is above the limit.
    private mutating func removeOldest() {
        var bodyBytes = requests.reduce(0) { $0 + Self.bodySize(of: $1) }
        while requests.count > 1, requests.count > Self.maxRequests || bodyBytes > Self.maxBodyBytes {
            bodyBytes -= Self.bodySize(of: requests.removeLast())
        }
    }

    private static func bodySize(of request: CapturedRequest) -> Int {
        (request.requestBody?.count ?? 0) + (request.responseBody?.count ?? 0)
    }
}
