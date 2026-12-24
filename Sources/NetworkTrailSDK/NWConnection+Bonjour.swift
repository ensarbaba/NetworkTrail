#if DEBUG
import Foundation
import Network
import NetworkTrailProtocol

extension NWConnection {
    /// Returns a ready connection to `endpoint`, or nil when it does not accept it.
    static func open(to endpoint: NWEndpoint, queue: DispatchQueue) async -> NWConnection? {
        let connection = NWConnection(to: endpoint, using: .tcp)
        let states = AsyncStream<NWConnection.State> { continuation in
            connection.stateUpdateHandler = { continuation.yield($0) }
        }
        connection.start(queue: queue)
        for await state in states {
            switch state {
            case .ready:
                connection.stateUpdateHandler = nil
                return connection
            case .waiting, .failed, .cancelled:
                // `.waiting` means that the Mac app does not accept connections now.
                connection.cancel()
                return nil
            default:
                continue
            }
        }
        connection.cancel()
        return nil
    }

    /// Waits up to 10 s for the first packet: an iPhone check on the Mac takes about 1 s. True when it is a server
    /// hello. A Mac that does not see this process closes the connection, and the result is false.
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

    /// Read and drop incoming data. Returns when the peer closes the connection or the task is cancelled.
    func waitUntilClosed() async {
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

extension NWBrowser {
    /// The NetworkTrail Mac apps that Bonjour finds in `duration`. Empty when none runs. It always uses the
    /// full time: the first result can be the Mac of a colleague, and that Mac does not answer.
    static func networkTrailServices(queue: DispatchQueue, duration: Duration = .seconds(2)) async -> [NWEndpoint] {
        let browser = NWBrowser(for: .bonjour(type: NetworkTrailService.type, domain: nil), using: .tcp)
        let results = AsyncStream<Set<NWBrowser.Result>> { continuation in
            browser.browseResultsChangedHandler = { results, _ in continuation.yield(results) }
            browser.stateUpdateHandler = { state in
                switch state {
                case .failed, .cancelled: continuation.finish()
                default: break
                }
            }
        }
        browser.start(queue: queue)
        let stop = Task {
            try? await Task.sleep(for: duration)
            browser.cancel()
        }
        defer {
            stop.cancel()
            browser.cancel()
        }
        var endpoints: [NWEndpoint] = []
        for await current in results {
            endpoints = current.map(\.endpoint)
        }
        return endpoints
    }
}
#endif
