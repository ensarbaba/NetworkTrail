import Foundation
import Network
import Pulse

/// Mac-side end of the connections to iOS apps: decode Pulse packets, notify the UI.
///
/// Simulator apps connect to `127.0.0.1`, where only programs on this Mac can connect. For iPhone apps, this Mac
/// opens the connection (`IPhoneFinder`). `ClientVerifier` lets only the apps of this Mac send requests.
/// The packets use the Pulse `RemoteLogger` format. Inbound bytes go through `PulsePacketCodec.decode`;
/// hello/ping/resume replies go through `PulsePacketCodec.encode`.
@MainActor
final class PulseListenerServer {
    /// Version string we put in our hello reply so the phone knows we speak protocol 4.
    nonisolated static let protocolVersionString = "4.0.0"

    /// For Simulator apps, on `127.0.0.1`.
    private var listener: NWListener?
    /// True after the user selected iPhone in the setup window. Then macOS asks for the local network. Thus a
    /// developer who uses only the Simulator does not get the question.
    var looksForIPhones = false {
        didSet { startLookingForIPhones() }
    }
    private var iPhoneTask: Task<Void, Never>?
    /// The iPhone apps with a connection, or with an attempt that runs now.
    private var connectedIPhoneApps: Set<NWEndpoint> = []
    private var connections: [ObjectIdentifier: ClientConnection] = [:]
    private let onEvent: (@MainActor (SessionEvent) -> Void)?
    /// Held while this copy runs. A second copy cannot take it, so the apps do not split between two copies.
    private var instanceLock: Int32 = -1
    private static let lockPath = (NSTemporaryDirectory() as NSString).appendingPathComponent("NetworkTrail.lock")

    /// - Parameter onEvent: Called when an app connects or drops, a request row changes, or the listener
    ///   itself is ready or failed. The Mac UI (`SessionStore`) is the usual listener.
    init(onEvent: (@MainActor (SessionEvent) -> Void)? = nil) {
        self.onEvent = onEvent
    }

    /// Start accepting connections. Safe to call twice: the second call is ignored while a listener already
    /// exists, also a failed one. `restart()` replaces a failed listener.
    func start() {
        guard listener == nil else { return }
        guard takeInstanceLock() else {
            onEvent?(.listenerFailed("another copy of NetworkTrail is running"))
            return
        }
        listener = makeListener()
        startLookingForIPhones()
    }

    /// Only the copy of NetworkTrail that has the instance lock connects to iPhones.
    private func startLookingForIPhones() {
        guard looksForIPhones, instanceLock >= 0, iPhoneTask == nil else { return }
        iPhoneTask = Task { [weak self] in await self?.keepConnectingToIPhones() }
    }

    /// Every two seconds, connect to each iPhone app that has no connection.
    private func keepConnectingToIPhones() async {
        let finder = IPhoneFinder { [weak self] isDenied in
            self?.onEvent?(.localNetworkAccessChanged(isDenied: isDenied))
        }
        while !Task.isCancelled {
            finder.start()
            for app in finder.apps {
                connect(to: app, finder: finder)
            }
            try? await Task.sleep(for: .seconds(2))
        }
    }

    private func connect(to app: NWEndpoint, finder: IPhoneFinder) {
        guard connectedIPhoneApps.insert(app).inserted else { return }
        add(NWConnection(to: app, using: NetworkTrailService.parameters())) { claim in
            guard ClientVerifier.isBuiltOnThisMac(claim) else {
                Task { @MainActor in finder.ignore(app) }
                return nil
            }
            return "\(claim.deviceName) · \(IPhoneFinder.deviceName(of: app))"
        }
    }

    private func makeListener() -> NWListener? {
        do {
            let listener = try NWListener(using: Self.simulatorParameters())
            listener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    self?.handleListenerState(state)
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor in
                    self?.add(connection) { claim in
                        ClientVerifier.isSimulatorProcess(claim) ? "Simulator · \(claim.deviceName)" : nil
                    }
                }
            }
            listener.start(queue: .main)
            return listener
        } catch {
            onEvent?(.listenerFailed(error.localizedDescription))
            return nil
        }
    }

    /// Discard the listener and start a new one. Use it after a failure: a failed `NWListener` stays failed
    /// when the port becomes free again, and the other copy can be gone.
    func restart() {
        // Without handlers, the `.cancelled` state of the old listener does not reach the UI.
        listener?.stateUpdateHandler = nil
        listener?.newConnectionHandler = nil
        listener?.cancel()
        listener = nil
        start()
    }

    private func takeInstanceLock() -> Bool {
        if instanceLock >= 0 { return true }
        let descriptor = open(Self.lockPath, O_CREAT | O_RDWR, 0o600)
        guard descriptor >= 0 else { return false }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            Darwin.close(descriptor)
            return false
        }
        instanceLock = descriptor
        return true
    }

    /// Bound to `127.0.0.1` and the fixed port, so other computers cannot connect.
    private static func simulatorParameters() -> NWParameters {
        let parameters = NetworkTrailService.parameters()
        parameters.requiredLocalEndpoint = .hostPort(
            host: .init(NetworkTrailService.host), port: .init(rawValue: NetworkTrailService.port)!
        )
        parameters.allowLocalEndpointReuse = true
        return parameters
    }

    private func handleListenerState(_ state: NWListener.State) {
        switch state {
        case .ready:
            onEvent?(.listenerReady)
        case .waiting(let error), .failed(let error):
            onEvent?(.listenerFailed(Self.reason(for: error)))
        default:
            break
        }
    }

    /// Reason for the UI. A port in use is the usual failure; its `NWError.localizedDescription` is long:
    /// "The operation couldn’t be completed. (Network.NWError error 48 - Address already in use)".
    private static func reason(for error: NWError) -> String {
        if case .posix(.EADDRINUSE) = error {
            return "port \(NetworkTrailService.port) is in use by another app"
        }
        return error.localizedDescription
    }

    /// Wrap one TCP connection as a `ClientConnection` and start reading packets.
    private func add(_ nwConnection: NWConnection, verify: @escaping ClientConnection.Verify) {
        let client = ClientConnection(connection: nwConnection, verify: verify) { [weak self] event in
            // DispatchQueue.main runs the events in order; separate Tasks do not promise an order,
            // and a "completed" event before its "created" event would show the call as running again.
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.handleClientEvent(event) }
            }
        }
        connections[ObjectIdentifier(nwConnection)] = client
        client.start()
    }

    private func handleClientEvent(_ event: ClientConnection.Event) {
        switch event {
        case .disconnected(let connection):
            connections.removeValue(forKey: ObjectIdentifier(connection))
            connectedIPhoneApps.remove(connection.endpoint)
        case .inspector(let inspectorEvent):
            onEvent?(inspectorEvent)
        }
    }
}

// MARK: - Client connection

/// One phone’s TCP stream: handshake, pings, and HTTP created/completed events.
///
/// Reads: `PulsePacketCodec.decode` until a full packet is in the buffer.
/// Writes: `PulsePacketCodec.encode` then `NWConnection.send`.
/// Progress packets (`storeEventNetworkTaskProgressUpdated`) are ignored.
/// A hello gets an answer only when `verify` gives a device name.
///
/// Runs on its own serial queue, so that decompressing and decoding a large packet does not stop the UI.
/// Only the finished events go to the main thread. All state of this class is used only on `queue`.
final class ClientConnection {
    /// Either the socket died, or we have a `SessionEvent` to forward.
    enum Event {
        case disconnected(NWConnection)
        case inspector(SessionEvent)
    }

    /// Gives the device type and name to show, or nil when the app is not an app of this Mac.
    typealias Verify = (ClientClaim) -> String?

    private let connection: NWConnection
    private let queue = DispatchQueue(label: "NetworkTrail.ClientConnection")
    private let onEvent: (Event) -> Void
    private let verify: Verify
    private var buffer = Data()
    private var client: CapturedClient?
    private var clientLaunchedAt: Date?
    /// The start of each call in flight. Pulse gives a completed event the date of its end.
    private var startDates: [UUID: Date] = [:]
    private var pingTimer: DispatchSourceTimer?
    private var isClosed = false

    init(
        connection: NWConnection,
        verify: @escaping Verify,
        onEvent: @escaping (Event) -> Void
    ) {
        self.connection = connection
        self.verify = verify
        self.onEvent = onEvent
    }

    /// Start the Network.framework connection and the receive loop.
    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            self?.handleState(state)
        }
        // Not viable: for example, the cable was disconnected. The state changes only a minute or more later.
        connection.viabilityUpdateHandler = { [weak self] isViable in
            if !isViable { self?.close() }
        }
        connection.start(queue: queue)
        receive()
        // Without a hello, the attempt ends, and `PulseListenerServer` tries again. This is necessary for the first
        // iPhone app: directly after the user allows the local network, macOS can find the app but still blocks the
        // connection for a moment. A blocked connection stays in `.preparing` and does not continue.
        queue.asyncAfter(deadline: .now() + 5) { [weak self] in
            if let self, self.client == nil { self.close() }
        }
    }

    /// The only exit path, for every reason the connection ends: stop the pings, cancel the socket,
    /// and report the disconnect. Runs once; later calls do nothing.
    func close() {
        guard !isClosed else { return }
        isClosed = true
        pingTimer?.cancel()
        connection.cancel()
        if let client {
            onEvent(.inspector(.clientDisconnected(client)))
        }
        onEvent(.disconnected(connection))
    }

    private func handleState(_ state: NWConnection.State) {
        switch state {
        case .waiting, .failed, .cancelled:
            // `.waiting`: the iPhone does not accept the connection now.
            close()
        default:
            break
        }
    }

    /// Keep reading TCP chunks until the connection ends.
    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_535) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                self.process(data: data)
            }
            if isComplete || error != nil {
                self.close()
            } else {
                self.receive()
            }
        }
    }

    /// Append bytes, then `PulsePacketCodec.decode` as many complete packets as we can.
    /// An incomplete packet stays in `buffer` for the next chunk.
    /// A packet that is too large or corrupt closes the connection.
    func process(data: Data) {
        buffer.append(data)
        do {
            while true {
                let (packet, size) = try PulsePacketCodec.decode(buffer: buffer)
                handle(packet: packet)
                buffer.removeFirst(size)
            }
        } catch PulsePacketParsingError.notEnoughData {
            // Wait for the next chunk.
        } catch {
            close()
        }
        if buffer.isEmpty { buffer = Data() }
    }

    /// Handshake, heartbeat, and HTTP rows. Unknown codes and progress updates fall through `default` and are ignored.
    ///
    /// Method and URL come from `originalRequest`: what the app asked for, before any redirect.
    /// Headers come from `currentRequest`: what was sent, including `httpAdditionalHeaders` of the session.
    private func handle(packet: PulsePacket) {
        guard let code = PulsePacketCode(rawValue: packet.code) else { return }
        switch code {
        case .clientHello:
            handleClientHello(packet.body)
        case .ping:
            send(code: .ping)
        case .storeEventNetworkTaskCreated:
            if let event = try? JSONDecoder().decode(LoggerStore.Event.NetworkTaskCreated.self, from: packet.body),
               let client, let clientLaunchedAt {
                startDates[event.taskId] = event.createdAt
                let request = CapturedRequest(
                    id: event.taskId,
                    clientID: client.id,
                    clientLaunchedAt: clientLaunchedAt,
                    createdAt: event.createdAt,
                    method: event.originalRequest.httpMethod ?? "GET",
                    url: event.originalRequest.url?.absoluteString ?? "",
                    statusCode: nil,
                    duration: nil,
                    requestHeaders: (event.currentRequest ?? event.originalRequest).headers ?? [:],
                    responseHeaders: [:],
                    requestBody: nil,
                    responseBody: nil,
                    error: nil,
                    isComplete: false
                )
                onEvent(.inspector(.requestUpdated(request)))
            }
        case .storeEventNetworkTaskCompleted:
            if let event = try? PulseNetworkMessageCodec.decode(packet.body),
               let client, let clientLaunchedAt {
                let status = event.response?.statusCode
                let duration = event.metrics?.taskInterval.duration
                let request = CapturedRequest(
                    id: event.taskId,
                    clientID: client.id,
                    clientLaunchedAt: clientLaunchedAt,
                    createdAt: startDates.removeValue(forKey: event.taskId)
                        ?? event.metrics?.taskInterval.start ?? event.createdAt,
                    method: event.originalRequest.httpMethod ?? "GET",
                    url: event.originalRequest.url?.absoluteString ?? "",
                    statusCode: status,
                    duration: duration,
                    requestHeaders: (event.currentRequest ?? event.originalRequest).headers ?? [:],
                    responseHeaders: event.response?.headers ?? [:],
                    requestBody: event.requestBody,
                    responseBody: event.responseBody,
                    error: event.error.map {
                        CapturedError(domain: $0.domain, code: $0.code, debugDescription: $0.debugDescription)
                    },
                    isComplete: true
                )
                onEvent(.inspector(.requestUpdated(request)))
            }
        default:
            // Includes storeEventNetworkTaskProgressUpdated (upload/download bytes). Not shown in v1 UI.
            break
        }
    }

    /// Handshake: phone hello → we list the device, send our hello, tell it to resume events, then ping.
    private func handleClientHello(_ body: Data) {
        struct ClientHello: Codable {
            let version: String?
            let deviceId: String
            let deviceInfo: LoggerStore.Info.DeviceInfo
            let appInfo: LoggerStore.Info.AppInfo
            let launchedAt: Date
            let processID: Int32?
            /// Nil from an app that runs with an older SDK.
            let sourceFile: String?
        }
        guard let hello = try? JSONDecoder().decode(ClientHello.self, from: body) else { return }
        // The SDK sends no request before our answer. A rejected hello gets no row.
        guard let processID = hello.processID,
              let bundleIdentifier = hello.appInfo.bundleIdentifier,
              let deviceName = verify(ClientClaim(
                  processID: processID, bundleIdentifier: bundleIdentifier, deviceName: hello.deviceInfo.name,
                  sourceFile: hello.sourceFile ?? ""
              )) else {
            close()
            return
        }
        clientLaunchedAt = hello.launchedAt
        let client = CapturedClient(
            id: hello.deviceId,
            deviceName: deviceName,
            appName: hello.appInfo.name ?? "App",
            bundleIdentifier: hello.appInfo.bundleIdentifier ?? "—",
            systemVersion: hello.deviceInfo.systemVersion
        )
        self.client = client
        onEvent(.inspector(.clientConnected(client)))

        let response = PulseServerHello(version: PulseListenerServer.protocolVersionString)
        send(code: .serverHello, entity: response)
        send(code: .resume)
        startPingLoop()
    }

    /// Heartbeat: encode a ping packet every two seconds so the phone knows the Mac is still here.
    private func startPingLoop() {
        pingTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 2, repeating: 2)
        timer.setEventHandler { [weak self] in self?.send(code: .ping) }
        timer.resume()
        pingTimer = timer
    }

    private func send(code: PulsePacketCode) {
        send(code: code, body: Data())
    }

    private func send<T: Encodable>(code: PulsePacketCode, entity: T) {
        guard let body = try? JSONEncoder().encode(entity) else { return }
        send(code: code, body: body)
    }

    /// Reply path: `PulsePacketCodec.encode` then write on this TCP connection.
    private func send(code: PulsePacketCode, body: Data) {
        guard let data = try? PulsePacketCodec.encode(code: code.rawValue, body: body) else { return }
        connection.send(content: data, completion: .contentProcessed { _ in })
    }
}
