/// The Bonjour service of the Mac app. The Mac app listens on a free port that Bonjour publishes, so no other
/// program can take it. Simulator apps need no Info.plist keys; iPhone apps need `NSBonjourServices` with this
/// type and `NSLocalNetworkUsageDescription`.
package enum NetworkTrailService {
    package static let type = "_networktrail._tcp"
}
