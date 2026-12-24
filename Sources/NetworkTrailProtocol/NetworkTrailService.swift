/// Where an iOS app finds the Mac app.
package enum NetworkTrailService {
    /// For Simulator apps. A Simulator app runs on the Mac, so `127.0.0.1` is the Mac: no Bonjour, no permission
    /// prompt, no Info.plist keys. Not the name `localhost`, which can resolve to `::1` first.
    package static let host = "127.0.0.1"
    package static let port: UInt16 = 43000
    /// The Bonjour service for iPhones. iPhone apps need `NSBonjourServices` with this type and
    /// `NSLocalNetworkUsageDescription`.
    package static let type = "_networktrail._tcp"
}
