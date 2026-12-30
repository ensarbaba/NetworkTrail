#if DEBUG
import Combine
import Foundation
import Network
import Pulse

/// Sends captured `URLSession` events to the NetworkTrail Mac app.
///
/// A Simulator app connects to `127.0.0.1`, which is the Mac. An iPhone app publishes a Bonjour service, and each
/// NetworkTrail on the network connects to it. Only the Mac that built the app answers the hello.
/// Packets use the Pulse `RemoteLogger` format, so the Mac reads them the same way.
/// `NetworkTrail` owns the task that calls `run()`, and cancels that task to stop.
actor MacSender {
    /// Bytes of packets kept while the Mac app is not connected. The oldest packets go first.
    private static let maxPendingBytes = 20 * 1024 * 1024
    /// Events that wait while the sender encodes the previous event. The oldest events go first.
    private static let maxBufferedEvents = 100
    /// Wait before the next connection attempt. The Mac app can start after the iOS app.
    private static let retryDelay: Duration = .seconds(2)
    /// Queue for the `NWConnection` callbacks. The callbacks only feed async streams.
    private static let networkQueue = DispatchQueue(label: "NetworkTrail.MacSender")

    private let hello: ClientHello
    /// Set only while the connection is ready.
    private var connection: NWConnection?
    private var pendingPackets: [Data] = []
    private var pendingBytes = 0

    init(hello: ClientHello) {
        self.hello = hello
    }

    /// The events of `store` from now on. They wait in the stream until `run(_:)` reads them, so a request that
    /// the app sends directly after `NetworkTrail.start()` is not lost.
    static func events(of store: LoggerStore) -> AsyncStream<LoggerStore.Event> {
        AsyncStream(bufferingPolicy: .bufferingNewest(maxBufferedEvents)) { continuation in
            let subscription = store.events.sink { continuation.yield($0) }
            continuation.onTermination = { _ in subscription.cancel() }
        }
    }

    /// Forward the network events and keep the connection open, until the task is cancelled.
    func run(_ events: AsyncStream<LoggerStore.Event>) async {
        async let forwarding: Void = forward(events)
        async let connecting: Void = keepConnected()
        _ = await (forwarding, connecting)
    }

    private func forward(_ events: AsyncStream<LoggerStore.Event>) async {
        for await event in events {
            if let packet = event.packet {
                send(packet)
            }
        }
    }

    /// Connect to the Mac and use the connection until it closes. Then repeat.
    private func keepConnected() async {
        while !Task.isCancelled {
            #if targetEnvironment(simulator)
            let mac = NWEndpoint.hostPort(
                host: .init(NetworkTrailService.host), port: .init(rawValue: NetworkTrailService.port)!
            )
            if let connection = await NWConnection.open(to: mac, queue: Self.networkQueue) {
                await use(connection)
            }
            #else
            for await connection in NWListener.connectionsFromMacs(queue: Self.networkQueue)
            where await connection.becomesReady(queue: Self.networkQueue) {
                await use(connection)
            }
            #endif
            try? await Task.sleep(for: Self.retryDelay)
        }
    }

    /// Say hello. When the Mac answers, send the waiting packets and wait until the connection closes.
    private func use(_ candidate: NWConnection) async {
        defer { candidate.cancel() }
        candidate.send(content: hello.packet, completion: .contentProcessed { _ in })
        guard await candidate.receiveServerHello() else { return }
        connection = candidate
        let packets = pendingPackets
        pendingPackets.removeAll()
        pendingBytes = 0
        packets.forEach(send)
        await candidate.waitUntilClosed()
        connection = nil
    }

    private func send(_ packet: Data) {
        guard let connection else {
            pendingPackets.append(packet)
            pendingBytes += packet.count
            while pendingBytes > Self.maxPendingBytes, !pendingPackets.isEmpty {
                pendingBytes -= pendingPackets.removeFirst().count
            }
            return
        }
        connection.send(content: packet, completion: .contentProcessed { _ in })
    }
}
#endif
