#if os(macOS)
import Darwin
import Foundation
import Network

/// What a hello says about its sender, and where its connection comes from.
struct ClientClaim: Equatable {
    let processID: Int32
    let bundleIdentifier: String
    let appID: String
    let deviceName: String
    let peer: NWEndpoint
}

/// An app that this Mac sees on one of its devices.
struct VerifiedApp: Equatable {
    /// `<bundle ID>|<device ID>`, the same in every launch, so the app keeps one row.
    let id: String
    let deviceName: String
}

/// Decides whether a hello comes from an app on this Mac: in one of its Simulators, or on an iPhone that is
/// connected to it. Bonjour shows the NetworkTrail of every Mac on the network, and the app says hello to each
/// of them. Only its own Mac can see its process.
enum ClientVerifier {
    /// Nil when this Mac does not see the process.
    static func verify(_ claim: ClientClaim) -> VerifiedApp? {
        if isThisMac(claim.peer) && isSimulatorProcess(claim) {
            return VerifiedApp(id: claim.appID, deviceName: claim.deviceName)
        }
        return iPhoneApp(claim)
    }

    /// A Simulator app runs on this Mac, so it connects from one of this Mac's addresses. A Simulator app on
    /// another Mac connects from that Mac's address, also when its process ID is the same.
    static func isThisMac(_ peer: NWEndpoint) -> Bool {
        guard case .hostPort(let host, _) = peer else { return false }
        switch host {
        case .ipv4(let address): return localAddresses().contains(address.rawValue)
        case .ipv6(let address):
            return localAddresses().contains(address.asIPv4?.rawValue ?? withoutScope(address.rawValue))
        default: return false
        }
    }

    /// The IPv4 and IPv6 addresses of this Mac's interfaces, loopback included.
    static func localAddresses() -> Set<Data> {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return [] }
        defer { freeifaddrs(first) }
        var addresses: Set<Data> = []
        var current = first
        while let pointer = current {
            current = pointer.pointee.ifa_next
            guard let address = pointer.pointee.ifa_addr else { continue }
            switch Int32(address.pointee.sa_family) {
            case AF_INET:
                var ipv4 = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
                addresses.insert(Data(bytes: &ipv4, count: MemoryLayout<in_addr>.size))
            case AF_INET6:
                var ipv6 = address.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee.sin6_addr }
                addresses.insert(withoutScope(Data(bytes: &ipv6, count: MemoryLayout<in6_addr>.size)))
            default:
                break
            }
        }
        return addresses
    }

    /// Older macOS versions write the interface index into bytes 2 and 3 of a link-local (`fe80::`) address from
    /// `getifaddrs`. Clear them so the address compares equal to the same address from Network.framework.
    static func withoutScope(_ address: Data) -> Data {
        var bytes = [UInt8](address)
        guard bytes.count == 16, bytes[0] == 0xfe, bytes[1] & 0xc0 == 0x80 else { return address }
        bytes[2] = 0
        bytes[3] = 0
        return Data(bytes)
    }

    /// A Simulator app is a process of this Mac. Its executable is in a Simulator device folder.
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

    /// Asks each iPhone that is connected to this Mac whether it runs the process. Each `devicectl` call takes
    /// about 0.3 s. A locked iPhone or a Mac without Xcode gives no answer, so the hello gets none.
    /// The ID in the hello of an iPhone app is new in each launch, because the app cannot read the ID of its iPhone.
    private static func iPhoneApp(_ claim: ClientClaim) -> VerifiedApp? {
        guard let list = devicectl(["list", "devices"]) else { return nil }
        for device in connectedPhysicalDevices(in: list) {
            guard let processes = devicectl([
                      "device", "info", "processes", "--device", device.identifier,
                      "--filter", "processIdentifier == \(claim.processID)",
                  ]),
                  let executable = executablePath(in: processes),
                  let apps = devicectl([
                      "device", "info", "apps", "--device", device.identifier,
                      "--bundle-id", claim.bundleIdentifier, "--include-all-apps",
                  ]),
                  let app = appPath(in: apps),
                  executable.hasPrefix(app) else { continue }
            return VerifiedApp(id: "\(claim.bundleIdentifier)|\(device.identifier)", deviceName: device.name)
        }
        return nil
    }

    struct ConnectedDevice: Equatable {
        let identifier: String
        let name: String
    }

    static func connectedPhysicalDevices(in json: Data) -> [ConnectedDevice] {
        struct Output: Decodable {
            struct Result: Decodable { let devices: [Device] }
            struct Device: Decodable {
                struct Hardware: Decodable { let reality: String? }
                struct Connection: Decodable { let tunnelState: String? }
                struct Properties: Decodable { let name: String? }
                let identifier: String
                let hardwareProperties: Hardware?
                let connectionProperties: Connection?
                let deviceProperties: Properties?
            }
            let result: Result
        }
        guard let output = try? JSONDecoder().decode(Output.self, from: json) else { return [] }
        return output.result.devices
            .filter { $0.hardwareProperties?.reality == "physical" && $0.connectionProperties?.tunnelState == "connected" }
            .map { ConnectedDevice(identifier: $0.identifier, name: $0.deviceProperties?.name ?? "iPhone") }
    }

    static func executablePath(in json: Data) -> String? {
        struct Output: Decodable {
            struct Result: Decodable { let runningProcesses: [Process] }
            struct Process: Decodable { let executable: URL? }
            let result: Result
        }
        return (try? JSONDecoder().decode(Output.self, from: json))?.result.runningProcesses.first?.executable?.path
    }

    static func appPath(in json: Data) -> String? {
        struct Output: Decodable {
            struct Result: Decodable { let apps: [App] }
            struct App: Decodable { let url: URL? }
            let result: Result
        }
        return (try? JSONDecoder().decode(Output.self, from: json))?.result.apps.first?.url?.path
    }

    /// Runs `xcrun devicectl` and returns its JSON, or nil when it fails or takes more than 5 s.
    private static func devicectl(_ arguments: [String]) -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["devicectl"] + arguments + ["--json-output", "-", "--timeout", "5", "--quiet"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? data : nil
    }
}
#endif
