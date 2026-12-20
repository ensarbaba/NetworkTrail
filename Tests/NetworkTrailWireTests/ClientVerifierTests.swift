#if os(macOS)
import Foundation
import Network
@testable import NetworkTrailWire
import Testing

struct ClientVerifierTests {
    @Test func macProcessIsNotASimulatorApp() {
        #expect(!ClientVerifier.isSimulatorApp(
            executablePath: "/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder",
            bundleIdentifier: "com.apple.finder"
        ))
    }

    @Test func simulatorAppWithTheSameBundleIDMatches() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let appURL = root.appendingPathComponent(
            "CoreSimulator/Devices/D/data/Containers/Bundle/Application/A/Demo.app"
        )
        try FileManager.default.createDirectory(at: appURL, withIntermediateDirectories: true)
        let plist: [String: String] = [
            "CFBundleIdentifier": "com.example.Demo",
            "CFBundleExecutable": "Demo",
        ]
        let plistData = try PropertyListSerialization.data(
            fromPropertyList: plist,
            format: .xml,
            options: 0
        )
        try plistData.write(to: appURL.appendingPathComponent("Info.plist"))
        try Data().write(to: appURL.appendingPathComponent("Demo"))
        let executablePath = appURL.appendingPathComponent("Demo").path
        #expect(ClientVerifier.isSimulatorApp(
            executablePath: executablePath,
            bundleIdentifier: "com.example.Demo"
        ))
        #expect(!ClientVerifier.isSimulatorApp(
            executablePath: executablePath,
            bundleIdentifier: "com.example.Other"
        ))
    }

    @Test func thisTestProcessIsNotASimulatorApp() {
        #expect(!ClientVerifier.isSimulatorProcess(ClientClaim(
            processID: getpid(),
            bundleIdentifier: "x",
            deviceName: "x",
            peer: .hostPort(host: "127.0.0.1", port: 9)
        )))
    }

    @Test func onlyConnectedPhysicalDevicesAreAsked() {
        let json = """
        {"result":{"devices":[
          {"identifier":"A","deviceProperties":{"name":"Ensar"},"hardwareProperties":{"reality":"physical"},"connectionProperties":{"tunnelState":"connected"}},
          {"identifier":"B","deviceProperties":{"name":"Other"},"hardwareProperties":{"reality":"physical"},"connectionProperties":{"tunnelState":"unavailable"}},
          {"identifier":"C","deviceProperties":{"name":"iPhone 18 Pro"},"hardwareProperties":{"reality":"simulated"},"connectionProperties":{"tunnelState":"connected"}}
        ]}}
        """
        #expect(ClientVerifier.connectedPhysicalDevices(in: Data(json.utf8)) == [
            ClientVerifier.ConnectedDevice(identifier: "A", name: "Ensar"),
        ])
    }

    @Test func executableAndAppPathsMatchByPrefix() throws {
        let executableJSON = """
        {"result":{"runningProcesses":[{"executable":"file:///private/var/containers/Bundle/Application/D671/Demo.app/Demo","processIdentifier":12201}]}}
        """
        let appJSON = """
        {"result":{"apps":[{"url":"file:///private/var/containers/Bundle/Application/D671/Demo.app/","bundleIdentifier":"com.example.Demo"}]}}
        """
        let executablePath = try #require(ClientVerifier.executablePath(in: Data(executableJSON.utf8)))
        let appPath = try #require(ClientVerifier.appPath(in: Data(appJSON.utf8)))
        #expect(executablePath == "/private/var/containers/Bundle/Application/D671/Demo.app/Demo")
        #expect(appPath == "/private/var/containers/Bundle/Application/D671/Demo.app")
        #expect(executablePath.hasPrefix(appPath))
    }

    @Test func emptyResultsGiveNil() {
        #expect(ClientVerifier.executablePath(in: Data(#"{"result":{"runningProcesses":[]}}"#.utf8)) == nil)
        #expect(ClientVerifier.appPath(in: Data(#"{"result":{"apps":[]}}"#.utf8)) == nil)
    }

    @Test func connectionFromThisMacIsThisMac() {
        #expect(ClientVerifier.isThisMac(.hostPort(host: "127.0.0.1", port: 9)))
        #expect(ClientVerifier.isThisMac(.hostPort(host: "::1", port: 9)))
        #expect(ClientVerifier.isThisMac(.hostPort(host: "::ffff:127.0.0.1", port: 9)))
    }

    @Test func connectionFromAnotherAddressIsNotThisMac() {
        #expect(!ClientVerifier.isThisMac(.hostPort(host: "203.0.113.7", port: 9)))
        #expect(!ClientVerifier.isThisMac(.hostPort(host: "2001:db8::7", port: 9)))
    }
}
#endif
