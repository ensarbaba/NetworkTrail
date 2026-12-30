import Network

/// Where an iOS app and the Mac app find each other.
enum NetworkTrailService {
    /// For Simulator apps. A Simulator app runs on the Mac, so `127.0.0.1` is the Mac: no Bonjour, no permission
    /// prompt, no Info.plist keys. Not the name `localhost`, which can resolve to `::1` first.
    static let host = "127.0.0.1"
    static let port: UInt16 = 43000
    /// For iPhone apps: the app publishes this Bonjour service, and the Mac connects to it.
    static let type = "_networktrail._tcp"

    /// Plain TCP. The keepalive finds a peer that went away without a goodbye in about 10 s, for example a Mac
    /// that sleeps.
    static func parameters() -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 4
        tcp.keepaliveInterval = 2
        tcp.keepaliveCount = 3
        return NWParameters(tls: nil, tcp: tcp)
    }
}
