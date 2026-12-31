import Combine
import Sparkle
import SwiftUI

/// NetworkTrail updates itself from its GitHub releases with Sparkle. The feed is `SUFeedURL` in `Info.plist`.
enum Updates {
    /// `AppDelegate` starts it. Nil in a Debug build: an update would replace the build that the developer tests.
    #if DEBUG
    static let controller: SPUStandardUpdaterController? = nil
    #else
    /// On the second start, Sparkle asks the user if it can check for updates.
    static let controller: SPUStandardUpdaterController? = SPUStandardUpdaterController(
        startingUpdater: false,
        updaterDelegate: nil,
        userDriverDelegate: nil
    )
    #endif
}

/// Settings: the answer to Sparkle's question, so that the user can change it.
struct UpdateSettingsSection: View {
    let updater: SPUUpdater
    @State private var checksForUpdates = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Check for updates automatically", isOn: $checksForUpdates)
                .onChange(of: checksForUpdates) { _, isOn in
                    // A new value restarts the schedule of Sparkle, so write only a change of the user.
                    if updater.automaticallyChecksForUpdates != isOn {
                        updater.automaticallyChecksForUpdates = isOn
                    }
                }
                // Sends the saved value first. Later, the user can also answer the question of Sparkle.
                .onReceive(updater.publisher(for: \.automaticallyChecksForUpdates)) { checksForUpdates = $0 }
            Text("Asks GitHub for a new version one time each day.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.leading, 20)
        }
    }
}
