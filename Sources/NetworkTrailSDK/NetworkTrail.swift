#if DEBUG
/// Debug-only API: captures `URLSession` traffic and sends it to the NetworkTrail Mac app.
///
/// Pulse captures the traffic (`PulseProxy`), and `MacSender` sends it to NetworkTrail on the Mac that built the app.
@MainActor
public enum NetworkTrail {
    /// `URLSessionCapture.enable()` swizzles `URLSession` and must run only once per process.
    private static var isProxyEnabled = false
    private static var senderTask: Task<Void, Never>?

    /// Start capture and sending. Safe to call again, also after `stop()`.
    ///
    /// - Parameter sourceFile: Do not set it. It is the path of the file that contains this call. Only the Mac that
    ///   built the app has this file, so an iPhone app does not send its requests to the Mac of a colleague.
    public static func start(sourceFile: String = #filePath) {
        if senderTask == nil {
            // Before the capture starts, and not in the task: the task runs later.
            let events = MacSender.events(of: .shared)
            let sender = MacSender(hello: .current(sourceFile: sourceFile))
            senderTask = Task { await sender.run(events) }
        }
        if !isProxyEnabled {
            URLSessionCapture.enable()
            isProxyEnabled = true
        }
    }

    /// Stop sending to the Mac app. The `URLSession` capture keeps running in this process.
    public static func stop() {
        senderTask?.cancel()
        senderTask = nil
    }
}
#endif
