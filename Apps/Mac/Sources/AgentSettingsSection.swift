import SwiftUI

/// Settings: the switch for the MCP server, and the texts that add it to an AI client.
struct AgentSettingsSection: View {
    @Environment(SessionStore.self) private var store

    /// The MCP server inside this copy of NetworkTrail. The AI client starts it.
    private static let serverPath = Bundle.main.bundleURL
        .appending(path: "Contents/Helpers/networktrail-mcp").path(percentEncoded: false)
    private static let json = """
        {
          "mcpServers": {
            "networktrail": {
              "command": "\(serverPath)"
            }
          }
        }
        """

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Enable MCP Server", isOn: Bindable(store).allowsAgents)
            VStack(alignment: .leading, spacing: 8) {
                secondaryText("AI agents on this Mac can read the captured requests and responses, and can send them to their AI provider. NetworkTrail masks values with secret names, such as tokens and passwords, but not other personal data.")
                if let failure = store.agentFailure {
                    Text("AI agents cannot connect: \(failure)")
                        .font(.callout)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if store.allowsAgents {
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                        // `--scope user`: for all projects, not only for the current folder.
                        row("Claude Code", button: "Copy Command",
                            text: "claude mcp add --scope user networktrail -- \"\(Self.serverPath)\"")
                        row("Codex", button: "Copy Command", text: "codex mcp add networktrail -- \"\(Self.serverPath)\"")
                        row("Cursor", button: "Copy JSON", text: Self.json)
                        row("Manual", button: "Copy JSON", text: Self.json)
                    }
                    secondaryText("Paste a command into Terminal. Paste the JSON into ~/.cursor/mcp.json for Cursor, or into the MCP settings of another client. Then start a new session in the client.")
                }
            }
            .padding(.leading, 20)
        }
    }

    private func row(_ client: String, button: String, text: String) -> some View {
        GridRow {
            Text(client)
            CopyButton(title: button, text: text)
                .accessibilityHint("For \(client)")
        }
    }

    private func secondaryText(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
