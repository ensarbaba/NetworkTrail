#if DEBUG
import Foundation
import Network

extension NWConnection {
    /// Returns a ready connection to `endpoint`, or nil when it does not accept it.
    static func open(to endpoint: NWEndpoint, queue: DispatchQueue) async -> NWConnection? {
        let connection = NWConnection(to: endpoint, using: NetworkTrailService.parameters())
        return await connection.becomesReady(queue: queue) ? connection : nil
    }

    /// Starts the connection. When it does not become ready, the result is false and the connection is cancelled.
    func becomesReady(queue: DispatchQueue) async -> Bool {
        let states = AsyncStream<NWConnection.State> { continuation in
            stateUpdateHandler = { continuation.yield($0) }
        }
        start(queue: queue)
        for await state in states {
            switch state {
            case .ready:
                stateUpdateHandler = nil
                return true
            case .waiting, .failed, .cancelled:
                // `.waiting` means that the Mac app does not accept connections now.
                cancel()
                return false
            default:
                continue
            }
        }
        cancel()
        return false
    }

    /// Waits up to 10 s for the first packet. True when it is a server hello. A Mac that did not
    /// start this app closes the connection, and the result is false.
    /// A task cancel also closes the connection and gives false.
    func receiveServerHello() async -> Bool {
        let timeout = Task { [weak self] in
            try await Task.sleep(for: .seconds(10))
            self?.cancel()
        }
        defer { timeout.cancel() }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                receive(minimumIncompleteLength: 5, maximumLength: 65_536) { data, _, _, _ in
                    guard let data, let (packet, _) = try? PulsePacketCodec.decode(buffer: data),
                          packet.code == PulsePacketCode.serverHello.rawValue,
                          (try? JSONDecoder().decode(PulseServerHello.self, from: packet.body)) != nil else {
                        continuation.resume(returning: false)
                        return
                    }
                    continuation.resume(returning: true)
                }
            }
        } onCancel: {
            cancel()
        }
    }

    /// Read and drop incoming data. Returns when the peer closes the connection, when the network goes away, or
    /// when the task is cancelled.
    func waitUntilClosed() async {
        // Without this, a connection through a closed network interface stays open for a minute or more.
        viabilityUpdateHandler = { [weak self] isViable in
            if !isViable { self?.cancel() }
        }
        await withTaskCancellationHandler {
            var isClosed = false
            while !isClosed {
                isClosed = await withCheckedContinuation { continuation in
                    receive(minimumIncompleteLength: 1, maximumLength: 65_536) { _, _, isComplete, error in
                        continuation.resume(returning: isComplete || error != nil)
                    }
                }
            }
        } onCancel: {
            cancel()
        }
    }
}

extension NWListener {
    /// Publishes this app with Bonjour and gives each connection that a Mac opens. A colleague's Mac on the same
    /// network can connect first, so the listener continues until the stream ends.
    /// The stream ends when the listener fails, for example because iOS suspended the app.
    static func connectionsFromMacs(queue: DispatchQueue) -> AsyncStream<NWConnection> {
        AsyncStream { continuation in
            guard let listener = try? NWListener(using: NetworkTrailService.parameters()) else {
                continuation.finish()
                return
            }
            // No service name: iOS then uses the name of the iPhone.
            listener.service = Service(type: NetworkTrailService.type)
            listener.newConnectionHandler = { continuation.yield($0) }
            listener.stateUpdateHandler = { state in
                switch state {
                case .waiting(let error):
                    logBonjourError(error)
                case .failed(let error):
                    logBonjourError(error)
                    continuation.finish()
                case .cancelled:
                    continuation.finish()
                default:
                    break
                }
            }
            continuation.onTermination = { _ in listener.cancel() }
            listener.start(queue: queue)
        }
    }

    /// In the Xcode console, because the developer sees no other sign of it.
    private static func logBonjourError(_ error: NWError) {
        guard case .dns = error else { return }
        print("""
            NetworkTrail: this app cannot use Bonjour (\(error)). Allow Local Network for the app in the iPhone \
            Settings, and check NSBonjourServices and NSLocalNetworkUsageDescription in the Info.plist of the app.
            """)
    }
}
#endif
