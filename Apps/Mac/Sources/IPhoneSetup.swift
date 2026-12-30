import SwiftUI

/// The steps that add NetworkTrail to an iPhone app. The Simulator snippet does not work there: an iPhone cannot
/// load a framework from the Mac.
struct IPhoneSetupSteps: View {
    @Environment(SessionStore.self) private var store
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            steps
            step(4, "Run a Debug build on the iPhone. The app shows in the sidebar.")
            Text("""
                The Mac and the iPhone each ask one time to find devices on local networks. Click Allow.
                Both must use the same Wi-Fi network, or a cable.
                """)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if store.isLocalNetworkDenied {
                HStack {
                    Label {
                        Text("macOS does not let NetworkTrail find iPhones. Turn it on in Privacy & Security > Local Network.")
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .symbolRenderingMode(.multicolor)
                    }
                    Spacer()
                    Button("Open Settings") {
                        openURL(IPhoneSetup.privacySettings)
                    }
                }
                .padding(8)
                .background(.yellow.opacity(0.15), in: .rect(cornerRadius: 6))
            }
        }
        // Now the user knows why macOS asks for the local network.
        .onAppear(perform: store.lookForIPhones)
    }

    private var steps: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 12) {
            GridRow {
                step(1, "In Xcode, click File > Add Package Dependencies… and add NetworkTrailSDK to your app.")
                CopyButton(title: "Copy URL", text: IPhoneSetup.packageURL)
            }
            GridRow {
                step(2, "Add the import and the start call to your app's launch code, for example App.init.")
                CopyButton(title: "Copy Code", text: IPhoneSetup.code)
            }
            GridRow {
                step(3, "Add the two entries to your app's Info.plist (Open As > Source Code). They are for Bonjour.")
                CopyButton(title: "Copy Entries", text: IPhoneSetup.infoPlistEntries)
            }
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        Text("\(number). \(text)")
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The texts that the developer pastes into Xcode for an iPhone app.
enum IPhoneSetup {
    static let packageURL = "https://github.com/ensarbaba/NetworkTrail"

    /// macOS has no address for the Local Network page itself.
    static let privacySettings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy")!

    /// iOS permits Bonjour only with both entries.
    static let infoPlistEntries = """
        <key>NSBonjourServices</key>
        <array>
            <string>\(NetworkTrailService.type)</string>
        </array>
        <key>NSLocalNetworkUsageDescription</key>
        <string>Sends the network requests of Debug builds to NetworkTrail on your Mac.</string>
        """

    static let code = """
        // At the top of the file:
        #if DEBUG
        import NetworkTrailSDK
        #endif

        // In App.init or application(_:didFinishLaunchingWithOptions:):
        #if DEBUG
        NetworkTrail.start()
        #endif
        """
}
