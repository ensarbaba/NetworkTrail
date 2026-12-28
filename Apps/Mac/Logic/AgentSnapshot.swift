import Foundation

/// The session at one moment, and the answers to an AI agent from it.
///
/// `SessionStore` makes it on the main actor. The answers filter and mask many requests, so they run off it.
/// Secrets are always masked, also while Show Secrets is on.
struct AgentSnapshot: Sendable {
    static let defaultLimit = 50
    static let maxLimit = 200

    var clients: [CapturedClient]
    /// Newest first, without the requests to hidden hosts.
    var requests: [CapturedRequest]
    /// Number of requests to hidden hosts. The agent gets only this number.
    var hiddenRequestCount: Int
    var isPaused: Bool
    var healthLimits: HealthLimits

    func reply(to query: AgentQuery) -> AgentReply {
        switch query.tool {
        case .listApps: Self.json(listApps())
        case .listRequests: listRequests(query.arguments)
        case .getRequest: getRequest(query.arguments)
        }
    }

    private func listApps() -> AppList {
        let counts = requests.reduce(into: [:]) { $0[$1.clientID, default: 0] += 1 }
        return AppList(apps: clients.map { client in
            App(
                id: client.id, name: client.appName, device: client.deviceName, system: client.systemVersion,
                isConnected: client.isConnected, requestCount: counts[client.id, default: 0]
            )
        }, isPaused: isPaused)
    }

    private func listRequests(_ arguments: AgentQuery.Arguments) -> AgentReply {
        if let app = arguments.app, !clients.contains(where: { $0.id == app }) {
            return AgentReply(text: "No app has the id \(app). Use list_apps to get the ids.", isError: true)
        }
        // The health rules use the real requests of all apps, the same as the All Requests row of the window.
        let insights = SessionInsights(requests: requests, limits: healthLimits)
        let search = arguments.search.flatMap { $0.isEmpty ? nil : $0 }
        let matches = requests.filter { request in
            (arguments.app == nil || request.clientID == arguments.app)
                && (arguments.status == nil || request.statusCode == arguments.status)
                && (arguments.failed != true || insights.failed.contains(request.id))
                && (arguments.slow != true || insights.slow.contains(request.id))
                // The masked URL: a search in the real one lets an agent find out a secret value.
                && (search.map { request.redactingURL().url.localizedCaseInsensitiveContains($0) } ?? true)
        }
        let limit = min(max(arguments.limit ?? Self.defaultLimit, 1), Self.maxLimit)
        return Self.json(RequestList(
            requests: matches.prefix(limit).map { Row($0.redactingURL(), insights: insights) },
            matchCount: matches.count,
            hiddenHostRequestCount: hiddenRequestCount,
            isPaused: isPaused
        ))
    }

    private func getRequest(_ arguments: AgentQuery.Arguments) -> AgentReply {
        guard let id = arguments.id.flatMap(UUID.init(uuidString:)),
              let request = requests.first(where: { $0.id == id }) else {
            return AgentReply(
                text: "No request has this id. Use list_requests to get the ids. NetworkTrail removes old requests.",
                isError: true
            )
        }
        return Self.json(Detail(request.redacted()))
    }

    private static func json(_ value: some Encodable) -> AgentReply {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(value) else {
            return AgentReply(text: "NetworkTrail cannot encode the answer.", isError: true)
        }
        return AgentReply(text: String(decoding: data, as: UTF8.self))
    }
}

// MARK: - JSON for the agent

private struct AppList: Encodable {
    let apps: [App]
    let isPaused: Bool
}

private struct App: Encodable {
    let id: String
    let name: String
    let device: String
    let system: String
    let isConnected: Bool
    let requestCount: Int
}

private struct RequestList: Encodable {
    let requests: [Row]
    /// All matches, also those above the limit.
    let matchCount: Int
    let hiddenHostRequestCount: Int
    let isPaused: Bool
}

private struct Row: Encodable {
    let id: UUID
    let app: String
    let startedAt: Date
    let method: String
    let url: String
    let status: Int?
    let durationMs: Int?
    let error: String?
    let isComplete: Bool
    let isFailed: Bool
    let isSlow: Bool
    let isDuplicate: Bool

    init(_ request: CapturedRequest, insights: SessionInsights) {
        id = request.id
        app = request.clientID
        startedAt = request.createdAt
        method = request.method
        url = request.url
        status = request.statusCode
        durationMs = request.durationMs
        error = request.error.map { Failure($0).title }
        isComplete = request.isComplete
        isFailed = insights.failed.contains(request.id)
        isSlow = insights.slow.contains(request.id)
        isDuplicate = insights.duplicates[request.id] != nil
    }
}

private struct Detail: Encodable {
    let id: UUID
    let app: String
    let startedAt: Date
    let method: String
    let url: String
    let status: Int?
    let durationMs: Int?
    let isComplete: Bool
    let requestHeaders: [String: String]
    let requestBody: Body?
    let responseHeaders: [String: String]
    let responseBody: Body?
    let error: Failure?

    init(_ request: CapturedRequest) {
        id = request.id
        app = request.clientID
        startedAt = request.createdAt
        method = request.method
        url = request.url
        status = request.statusCode
        durationMs = request.durationMs
        isComplete = request.isComplete
        requestHeaders = request.requestHeaders
        requestBody = Body(request.requestBody)
        responseHeaders = request.responseHeaders
        responseBody = Body(request.responseBody)
        error = request.error.map(Failure.init)
    }
}

/// Only the name and the code. The message and the user info of the app can contain the real URL, with its secret values.
private struct Failure: Encodable {
    let title: String
    let domain: String
    let code: Int

    init(_ error: CapturedError) {
        title = CapturedError(domain: error.domain, code: error.code, debugDescription: "").title
        domain = error.domain
        code = error.code
    }
}

private struct Body: Encodable {
    /// The text as sent, cut at `RequestResponseTextBuilder.bodyLimit`. Nil for an image or binary data.
    let text: String?
    /// Why `text` is missing or not complete.
    let note: String?

    /// Nil when there is no body.
    init?(_ data: Data?) {
        let byteCount = data?.count ?? 0
        switch BodyContent(data: data) {
        case .empty:
            return nil
        case .json(_, raw: let full), .text(let full):
            let start = full.prefix(utf8Limit: RequestResponseTextBuilder.bodyLimit)
            text = start
            note = start.utf8.count < full.utf8.count
                ? "Only the first \(start.utf8.count) of \(full.utf8.count) bytes." : nil
        case .image(let image):
            text = nil
            note = "\(image.format.rawValue) image, \(image.pixelWidth) × \(image.pixelHeight) px, \(byteCount) bytes. Not included."
        case .binary:
            text = nil
            note = "Binary data, \(byteCount) bytes. Not included."
        }
    }
}

private extension CapturedRequest {
    var durationMs: Int? {
        duration.map { Int(($0 * 1000).rounded()) }
    }
}
