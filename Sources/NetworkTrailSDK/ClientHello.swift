#if DEBUG
import Foundation

/// First packet on each connection. Same JSON keys as the Pulse `RemoteLogger` hello,
/// so the Mac decodes it with `LoggerStore.Info.DeviceInfo` and `LoggerStore.Info.AppInfo`.
struct ClientHello: Encodable {
    struct DeviceInfo: Encodable {
        let name: String
        let model: String
        let localizedModel: String
        let systemName: String
        let systemVersion: String
    }

    struct AppInfo: Encodable {
        let bundleIdentifier: String?
        let name: String?
        let version: String?
        let build: String?
    }

    let deviceId: String
    let deviceInfo: DeviceInfo
    let appInfo: AppInfo
    /// Not in the Pulse hello. The same in every hello of this process, so the Mac app can tell a relaunch
    /// from a new connection of the same launch.
    let launchedAt: Date
    /// Not in the Pulse hello. The Mac checks that it can see this process on its own Simulators or connected
    /// iPhones before it answers: Bonjour shows the NetworkTrail of every Mac on the network.
    let processID: Int32

    var packet: Data? {
        guard let body = try? JSONEncoder().encode(self) else { return nil }
        return try? PulsePacketCodec.encode(code: PulsePacketCode.clientHello.rawValue, body: body)
    }

    /// `<bundle ID>|<Simulator ID>`: the same app on the same Simulator sends the same ID in every launch,
    /// so the Mac app keeps one row for it. Outside the Simulator there is no `SIMULATOR_UDID`,
    /// so the ID is new for each launch. The Mac app replaces it with an ID that stays the same.
    static let appID: String = {
        guard let simulatorID = ProcessInfo.processInfo.environment["SIMULATOR_UDID"] else { return UUID().uuidString }
        return appID(
            bundleID: Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName,
            simulatorID: simulatorID
        )
    }()

    static func appID(bundleID: String, simulatorID: String) -> String {
        "\(bundleID)|\(simulatorID)"
    }

    /// Set when this process builds its first hello. The sender connects at launch while the Mac app runs,
    /// so this is the launch time.
    static let launchedAt = Date()

    /// Device facts come from the `SIMULATOR_*` environment variables in the Simulator, and from `hw.machine` on an iPhone.
    static func current() -> ClientHello {
        let environment = ProcessInfo.processInfo.environment
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let model = environment["SIMULATOR_MODEL_IDENTIFIER"] ?? hardwareModel
        let info = Bundle.main.infoDictionary
        return ClientHello(
            deviceId: appID,
            deviceInfo: DeviceInfo(
                // On an iPhone, the Mac shows the name of the connected device instead.
                name: environment["SIMULATOR_DEVICE_NAME"] ?? "iPhone",
                model: model,
                localizedModel: model,
                systemName: "iOS",
                systemVersion: "\(version.majorVersion).\(version.minorVersion)"
            ),
            appInfo: AppInfo(
                bundleIdentifier: Bundle.main.bundleIdentifier,
                name: info?["CFBundleDisplayName"] as? String ?? info?["CFBundleName"] as? String,
                version: info?["CFBundleShortVersionString"] as? String,
                build: info?["CFBundleVersion"] as? String
            ),
            launchedAt: launchedAt,
            processID: getpid()
        )
    }

    /// For example `iPhone15,4`. Only for iPhones: in the Simulator, `hw.machine` is the Mac.
    private static var hardwareModel: String {
        var size = 0
        sysctlbyname("hw.machine", nil, &size, nil, 0)
        var machine = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.machine", &machine, &size, nil, 0)
        return String(cString: machine)
    }
}
#endif
