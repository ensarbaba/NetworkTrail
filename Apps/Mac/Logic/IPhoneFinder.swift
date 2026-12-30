import dnssd
import Foundation
import Network

/// Finds iPhone apps on the local network with Bonjour.
///
/// The app publishes the service, and this Mac connects to it. In this direction, macOS asks one question (the
/// local network). A Mac that waits for incoming connections also gets the question of the macOS firewall.
@MainActor
final class IPhoneFinder {
    /// The apps on the network, without the apps from another Mac.
    var apps: Set<NWEndpoint> { found.subtracting(appsOfOtherMacs) }

    private var found: Set<NWEndpoint> = []
    private var appsOfOtherMacs: Set<NWEndpoint> = []
    private var browser: NWBrowser?
    private let onAccessChange: (_ isDenied: Bool) -> Void

    init(onAccessChange: @escaping (_ isDenied: Bool) -> Void) {
        self.onAccessChange = onAccessChange
    }

    /// Safe to call often: it does nothing while the browser runs. The first call makes macOS ask for the local
    /// network. When the user allows it later, the browser continues by itself.
    func start() {
        guard browser == nil else { return }
        let browser = NWBrowser(
            for: .bonjour(type: NetworkTrailService.type, domain: nil), using: NetworkTrailService.parameters()
        )
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            MainActor.assumeIsolated { self?.update(Set(results.map(\.endpoint))) }
        }
        browser.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated { self?.handle(state) }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    /// Do not connect to `app` again until it leaves the network: this Mac did not build it.
    func ignore(_ app: NWEndpoint) {
        appsOfOtherMacs.insert(app)
    }

    /// The name of the iPhone. The app cannot read it, but iOS uses it as the name of the service. The second app
    /// on the same iPhone gets a number, for example `My iPhone (2)`.
    static func deviceName(of app: NWEndpoint) -> String {
        guard case .service(let name, _, _, _) = app else { return "iPhone" }
        return name.replacing(/\ \(\d+\)$/, with: "")
    }

    static func isAccessDenied(_ state: NWBrowser.State) -> Bool {
        if case .waiting(.dns(let code)) = state { Int(code) == kDNSServiceErr_PolicyDenied } else { false }
    }

    private func update(_ services: Set<NWEndpoint>) {
        found = services
        appsOfOtherMacs.formIntersection(services)
    }

    private func handle(_ state: NWBrowser.State) {
        switch state {
        case .ready, .waiting:
            onAccessChange(Self.isAccessDenied(state))
        case .failed:
            // A failed browser stays failed. The next `start()` makes a new one.
            browser?.cancel()
            browser = nil
            update([])
        default:
            break
        }
    }
}
