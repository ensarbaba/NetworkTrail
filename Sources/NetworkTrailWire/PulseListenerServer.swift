import Foundation
import Network
import NetworkTrailProtocol
import Pulse

/// Mac-side listener for iOS apps: accept TCP connections, decode Pulse packets, notify the UI.
///
/// Simulator apps connect to `127.0.0.1`, where only programs on this Mac can connect. iPhones find a second
/// listener through Bonjour; it is off until the user turns it on. `ClientVerifier` lets only apps that this Mac
/// can see send requests.
/// The packets use the Pulse `RemoteLogger` format. Inbound bytes go through `PulsePacketCodec.decode`;
/// hello/ping/resume replies go through `PulsePacketCodec.encode`.
@MainActor
public final class PulseListenerServer {
    /// Version string we put in our hello reply so the phone knows we speak protocol 4.
    nonisolated static let protocolVersionString = "4.0.0"

    /// For Simulator apps, on `127.0.0.1`.
    private var listener: NWListener?
    /// For iPhones, on a free port that Bonjour publishes. Nil while `receivesFromIPhones` is false.
    private var iPhoneListener: NWListener?
    private var receivesFromIPhones = false
    private var connections: [ObjectIdentifier: ClientConnection] = [:]
    private let onEvent: (@MainActor (SessionEvent) -> Void)?
    /// Held while this copy runs. A second copy cannot take it, so the apps do not split between two copies.
    private var instanceLock: Int32 = -1
    private static let lockPath = (NSTemporaryDirectory() as NSString).appendingPathComponent("NetworkTrail.lock")

    /// - Parameter onEvent: Called when an app connects or drops, a request row changes, or the listener
    ///   itself is ready or failed. The Mac UI (`SessionStore`) is the usual listener.
    public init(onEvent: (@MainActor (SessionEvent) -> Void)? = nil) {
        self.onEvent = onEvent
    }

    /// Start accepting connections. Safe to call twice: the second call is ignored while a listener already
    /// exists, also a failed one. `restart()` replaces a failed listener.
    public func start() {
        guard listener == nil else { return }
        guard takeInstanceLock() else {
            onEvent?(.listenerFailed("another copy of NetworkTrail is running"))
            return
        }
        listener = makeListener(Self.simulatorParameters())
        updateIPhoneListener()
    }

    /// Publish the Bonjour service for iPhones, or stop it. macOS asks for access to the local network at the
    /// first publish, so it is off until the user turns it on.
    public func setReceivesFromIPhones(_ isOn: Bool) {
        receivesFromIPhones = isOn
        updateIPhoneListener()
    }

    private func updateIPhoneListener() {
        if !receivesFromIPhones {
            Self.discard(iPhoneListener)
            iPhoneListener = nil
        } else if iPhoneListener == nil, instanceLock >= 0 {
            iPhoneListener = makeListener(Self.makeParameters(), service: .init(type: NetworkTrailService.type))
        }
    }

    private func makeListener(_ parameters: NWParameters, service: NWListener.Service? = nil) -> NWListener? {
        do {
            let listener = try NWListener(using: parameters)
            listener.service = service
            let isForIPhones = service != nil
            listener.stateUpdateHandler = { [weak self] state in
                // A ready iPhone listener must not clear the failure of the Simulator listener in the UI.
                if isForIPhones, case .ready = state { return }
                Task { @MainActor in
                    self?.handleListenerState(state)
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor in
                    self?.accept(connection)
                }
            }
            listener.start(queue: .main)
            return listener
        } catch {
            onEvent?(.listenerFailed(error.localizedDescription))
            return nil
        }
    }

    /// Discard the listeners and start new ones. Use it after a failure: a failed `NWListener` stays failed
    /// when the port becomes free again, and the other copy can be gone.
    public func restart() {
        Self.discard(listener)
        listener = nil
        Self.discard(iPhoneListener)
        iPhoneListener = nil
        start()
    }

    private static func discard(_ listener: NWListener?) {
        // Without handlers, the `.cancelled` state of the old listener does not reach the UI.
        listener?.stateUpdateHandler = nil
        listener?.newConnectionHandler = nil
        listener?.cancel()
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
        let parameters = makeParameters()
        parameters.requiredLocalEndpoint = .hostPort(
            host: .init(NetworkTrailService.host), port: .init(rawValue: NetworkTrailService.port)!
        )
        parameters.allowLocalEndpointReuse = true
        return parameters
    }

    /// Plain TCP on a free port, with keepalive so a dead peer is noticed even when no data flows.
    private static func makeParameters() -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 4
        return NWParameters(tls: nil, tcp: tcp)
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

    /// Wrap one accepted TCP connection as a `ClientConnection` and start reading packets.
    private func accept(_ nwConnection: NWConnection) {
        let client = ClientConnection(connection: nwConnection) { [weak self] event in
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
/// A hello gets an answer only when `verify` finds the process (`ClientVerifier`).
///
/// Runs on its own serial queue, so that decompressing and decoding a large packet does not stop the UI.
/// Only the finished events go to the main thread. All state of this class is used only on `queue`.
final class ClientConnection {
    /// Either the socket died, or we have a `SessionEvent` to forward.
    enum Event {
        case disconnected(NWConnection)
        case inspector(SessionEvent)
    }

    private let connection: NWConnection
    private let queue = DispatchQueue(label: "NetworkTrail.ClientConnection")
    private let onEvent: (Event) -> Void
    private let verify: (ClientClaim) -> String?
    private var buffer = Data()
    private var clientID: String?
    private var clientLaunchedAt: Date?
    /// The start of each call in flight. Pulse gives a completed event the date of its end.
    private var startDates: [UUID: Date] = [:]
    private var pingTimer: DispatchSourceTimer?
    private var isClosed = false

    init(
        connection: NWConnection,
        verify: @escaping (ClientClaim) -> String? = ClientVerifier.verify,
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
        connection.start(queue: queue)
        receive()
    }

    /// The only exit path, for every reason the connection ends: stop the pings, cancel the socket,
    /// and report the disconnect. Runs once; later calls do nothing.
    func close() {
        guard !isClosed else { return }
        isClosed = true
        pingTimer?.cancel()
        connection.cancel()
        if let clientID {
            onEvent(.inspector(.clientDisconnected(clientID)))
        }
        onEvent(.disconnected(connection))
    }

    private func handleState(_ state: NWConnection.State) {
        switch state {
        case .failed, .cancelled:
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
               let clientID, let clientLaunchedAt {
                startDates[event.taskId] = event.createdAt
                let request = CapturedRequest(
                    id: event.taskId,
                    clientID: clientID,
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
               let clientID, let clientLaunchedAt {
                let status = event.response?.statusCode
                let duration = event.metrics?.taskInterval.duration
                let request = CapturedRequest(
                    id: event.taskId,
                    clientID: clientID,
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
        }
        guard let hello = try? JSONDecoder().decode(ClientHello.self, from: body) else { return }
        // An iPhone app says hello to every NetworkTrail that Bonjour finds. Only the Mac that sees the process
        // answers; the SDK sends no request before that answer. A rejected hello gets no row.
        guard let processID = hello.processID,
              let bundleIdentifier = hello.appInfo.bundleIdentifier,
              let deviceName = verify(ClientClaim(
                  processID: processID, bundleIdentifier: bundleIdentifier, deviceName: hello.deviceInfo.name,
                  peer: connection.endpoint
              )) else {
            close()
            return
        }
        clientID = hello.deviceId
        clientLaunchedAt = hello.launchedAt
        let client = CapturedClient(
            id: hello.deviceId,
            deviceName: deviceName,
            appName: hello.appInfo.name ?? "App",
            bundleIdentifier: hello.appInfo.bundleIdentifier ?? "—",
            systemVersion: hello.deviceInfo.systemVersion
        )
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
