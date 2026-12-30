#if os(macOS)
import Darwin
import Foundation

/// What a hello says about its sender.
struct ClientClaim: Equatable {
    let processID: Int32
    let bundleIdentifier: String
    /// The name of the Simulator, or only `iPhone` or `iPad` from a real device.
    let deviceName: String
    /// The source file that starts NetworkTrail in the app.
    let sourceFile: String
}

/// Decides whether a hello comes from an app of this Mac.
enum ClientVerifier {
    /// For an iPhone app. A colleague's NetworkTrail on the same network also finds the app, but only the Mac that
    /// built it has the file. This check needs no permission, also for a file in `~/Documents`, and no Xcode.
    static func isBuiltOnThisMac(_ claim: ClientClaim) -> Bool {
        FileManager.default.fileExists(atPath: claim.sourceFile)
    }

    /// For a hello on `127.0.0.1`, where each program on this Mac can connect. A Simulator app is a process of this
    /// Mac. Its executable is in a Simulator device folder.
    static func isSimulatorProcess(_ claim: ClientClaim) -> Bool {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(claim.processID, &buffer, UInt32(buffer.count)) > 0 else { return false }
        return isSimulatorApp(executablePath: String(cString: buffer), bundleIdentifier: claim.bundleIdentifier)
    }

    static func isSimulatorApp(executablePath: String, bundleIdentifier: String) -> Bool {
        guard executablePath.contains("/CoreSimulator/Devices/") else { return false }
        let appURL = URL(fileURLWithPath: executablePath).deletingLastPathComponent()
        guard appURL.pathExtension == "app" else { return false }
        return Bundle(url: appURL)?.bundleIdentifier == bundleIdentifier
    }
}
#endif
