#if DEBUG
import Foundation
#if canImport(UIKit)
import UIKit
#endif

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
    /// Not in the Pulse hello. For a Simulator app, the Mac checks that the process runs in one of its Simulators
    /// before it answers.
    let processID: Int32
    /// Not in the Pulse hello. For an iPhone app, the Mac checks that it has this file before it answers.
    let sourceFile: String

    var packet: Data? {
        guard let body = try? JSONEncoder().encode(self) else { return nil }
        return try? PulsePacketCodec.encode(code: PulsePacketCode.clientHello.rawValue, body: body)
    }

    /// `<bundle ID>|<device ID>`: the same app on the same device sends the same ID in every launch, so the Mac app
    /// keeps one row for it.
    @MainActor
    static let appID = appID(
        bundleID: Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName,
        deviceID: deviceID
    )

    static func appID(bundleID: String, deviceID: String) -> String {
        "\(bundleID)|\(deviceID)"
    }

    @MainActor
    private static var deviceID: String {
        if let simulatorID = ProcessInfo.processInfo.environment["SIMULATOR_UDID"] { return simulatorID }
        #if canImport(UIKit)
        if let vendorID = UIDevice.current.identifierForVendor { return vendorID.uuidString }
        #endif
        return UUID().uuidString
    }

    /// Set when this process builds its first hello, in `NetworkTrail.start()`, so this is the launch time.
    static let launchedAt = Date()

    /// Device facts come from the `SIMULATOR_*` environment variables in the Simulator, and from `hw.machine` on a real device.
    @MainActor
    static func current(sourceFile: String) -> ClientHello {
        let environment = ProcessInfo.processInfo.environment
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let model = environment["SIMULATOR_MODEL_IDENTIFIER"] ?? hardwareModel
        let info = Bundle.main.infoDictionary
        return ClientHello(
            deviceId: appID,
            deviceInfo: DeviceInfo(
                // An app cannot read the name of the device, only its type. The Mac gets the name from Bonjour.
                name: environment["SIMULATOR_DEVICE_NAME"] ?? deviceType(ofModel: model),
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
            processID: getpid(),
            sourceFile: sourceFile
        )
    }

    static func deviceType(ofModel model: String) -> String {
        model.hasPrefix("iPad") ? "iPad" : "iPhone"
    }

    /// For example `iPhone15,4` or `iPad16,3`. Only for real devices: in the Simulator, `hw.machine` is the Mac.
    private static var hardwareModel: String {
        var size = 0
        sysctlbyname("hw.machine", nil, &size, nil, 0)
        var machine = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.machine", &machine, &size, nil, 0)
        return String(cString: machine)
    }
}
#endif
