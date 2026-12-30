import SwiftUI

/// "All Requests", then one row for each app. The selection sets `SessionStore.scope`.
struct SidebarView: View {
    @Environment(SessionStore.self) private var store

    var body: some View {
        let clients = store.sortedClients
        // Without the requests to hidden hosts, the same as the table.
        let requestCounts = store.requestCounts
        let totalCount = requestCounts.values.reduce(0, +)
        List(selection: scopeSelection) {
            Label("All Requests", systemImage: "list.bullet")
                .badge(totalCount)
                .help(requestCountText(totalCount))
                .tag(RequestScope.all)
            if !clients.isEmpty {
                Section("Apps") {
                    ForEach(clients) { client in
                        let count = requestCounts[client.id, default: 0]
                        AppRow(client: client)
                            .badge(count)
                            .help("\(client.isConnected ? "Connected" : "Disconnected") · iOS \(client.systemVersion) · \(requestCountText(count))")
                            .tag(RequestScope.app(client.id))
                            .contextMenu {
                                Button("Remove App and Its Requests") {
                                    store.removeApp(client.id)
                                }
                                .disabled(client.isConnected)
                            }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .frame(minWidth: 220)
    }

    /// `List` can set an empty selection (Command-click). The scope then stays as it is.
    private var scopeSelection: Binding<RequestScope?> {
        Binding(
            get: { store.scope },
            set: { newValue in
                if let newValue {
                    store.scope = newValue
                }
            }
        )
    }
}

/// One app in the sidebar: a green dot while connected, a gray dot after it disconnects.
/// The line below the name says if the app runs on an iPhone or in a Simulator.
private struct AppRow: View {
    let client: CapturedClient

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 1) {
                Text(client.appName)
                Text(client.deviceName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: "circle.fill")
                .font(.system(size: 8))
                .foregroundStyle(client.isConnected ? .green : .secondary)
                .accessibilityLabel(client.isConnected ? "Connected" : "Disconnected")
        }
        .foregroundStyle(client.isConnected ? .primary : .secondary)
    }
}
