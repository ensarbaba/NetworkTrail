#if os(macOS)
import Foundation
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
        #expect(!ClientVerifier.isSimulatorProcess(claim()))
    }

    @Test func onlyTheMacWithTheSourceFileBuiltTheApp() {
        #expect(ClientVerifier.isBuiltOnThisMac(claim(sourceFile: #filePath)))
        #expect(!ClientVerifier.isBuiltOnThisMac(claim(sourceFile: "/Users/colleague/Demo/App.swift")))
    }

    private func claim(sourceFile: String = "") -> ClientClaim {
        ClientClaim(processID: getpid(), bundleIdentifier: "x", deviceName: "x", sourceFile: sourceFile)
    }
}
#endif
