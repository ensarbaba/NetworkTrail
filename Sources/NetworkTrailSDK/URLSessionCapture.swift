#if DEBUG
import Foundation
import Pulse
import PulseProxy

/// Turns on the `URLSession` capture of Pulse, without its double recording of some response bodies.
///
/// iOS holds the first data of a `text/plain` response, or of a response without a content type, to detect
/// the type. Then it calls `_didReceiveData:` again with the same data. Pulse 5.2.3 records both calls.
/// The task has no response while iOS holds the data, so such a call goes past Pulse.
enum URLSessionCapture {
    /// Swizzles `URLSession`. Must run only once per process.
    static func enable(logger: NetworkLogger? = nil) {
        // The class and the method that Pulse swizzles.
        let selector = NSSelectorFromString("_didReceiveData:")
        let method = NSClassFromString("__NSCFURLLocalSessionConnection")
            .flatMap { class_getInstanceMethod($0, selector) }
        let systemIMP = method.map(method_getImplementation)

        NetworkLogger.enableProxy(logger: logger)

        guard let method, let systemIMP else { return }
        typealias ReceiveData = @convention(c) (AnyObject, Selector, AnyObject) -> Void
        let system = unsafeBitCast(systemIMP, to: ReceiveData.self)
        let pulse = unsafeBitCast(method_getImplementation(method), to: ReceiveData.self)
        let receiveData: @convention(block) (AnyObject, AnyObject) -> Void = { connection, data in
            // Read the response before the call: the second delivery can come from inside the first.
            let task = connection.value(forKey: "task") as? URLSessionTask
            let receive = task?.response == nil ? system : pulse
            receive(connection, selector, data)
        }
        method_setImplementation(method, imp_implementationWithBlock(receiveData))
    }
}
#endif
