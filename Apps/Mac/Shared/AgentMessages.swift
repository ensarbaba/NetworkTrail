import Foundation

/// One tool call of an AI agent, as `networktrail-mcp` sends it to the Mac app.
struct AgentQuery: Codable, Equatable, Sendable {
    /// The raw value is the MCP tool name.
    enum Tool: String, Codable, CaseIterable, Sendable {
        case listApps = "list_apps"
        case listRequests = "list_requests"
        case getRequest = "get_request"
    }

    /// The arguments of all tools. Each tool reads only its own arguments.
    struct Arguments: Codable, Equatable, Sendable {
        /// `list_requests`: the `id` of an app from `list_apps`.
        var app: String?
        /// `list_requests`: text in the URL, without regard to case.
        var search: String?
        /// `list_requests`: an exact status code.
        var status: Int?
        /// `list_requests`: true for only the failed calls.
        var failed: Bool?
        /// `list_requests`: true for only the slow calls.
        var slow: Bool?
        /// `list_requests`: the most rows in the reply.
        var limit: Int?
        /// `get_request`: the `id` of a call from `list_requests`.
        var id: String?

        init(
            app: String? = nil, search: String? = nil, status: Int? = nil, failed: Bool? = nil,
            slow: Bool? = nil, limit: Int? = nil, id: String? = nil
        ) {
            self.app = app
            self.search = search
            self.status = status
            self.failed = failed
            self.slow = slow
            self.limit = limit
            self.id = id
        }
    }

    var tool: Tool
    var arguments: Arguments

    init(tool: Tool, arguments: Arguments = Arguments()) {
        self.tool = tool
        self.arguments = arguments
    }
}

/// The answer of the Mac app: JSON text for the agent, or an error message.
struct AgentReply: Codable, Equatable, Sendable {
    var text: String
    var isError: Bool

    init(text: String, isError: Bool = false) {
        self.text = text
        self.isError = isError
    }
}
