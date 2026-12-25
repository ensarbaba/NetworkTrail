import SwiftUI
import NetworkTrailWire

/// The text and colors that the Mac app shows for a request.
extension CapturedRequest {
    /// Status code, "Cancelled" or "Failed" for a call that ended with an error and no response,
    /// "—" if finished with no code, or an ellipsis while in flight.
    var statusText: String {
        if let statusCode { return String(statusCode) }
        if let error { return error.isCancelled ? "Cancelled" : "Failed" }
        return isComplete ? "—" : "…"
    }

    /// Red for errors and 5xx, orange for 4xx, green for 2xx; secondary for 3xx, cancelled, unknown, and in flight.
    var statusColor: Color {
        if let error, !error.isCancelled { return .red }
        switch statusCode {
        case .some(200..<300): return .green
        case .some(400..<500): return .orange
        case .some(500...): return .red
        default: return .secondary
        }
    }

    /// Milliseconds below one second (`556 ms`), seconds from one second (`1.1 s`), or an em dash if unknown.
    var durationText: String {
        guard let duration else { return "—" }
        return duration < 1
            ? String(format: "%.0f ms", duration * 1000)
            : String(format: "%.1f s", duration)
    }

    /// Response body size, for example `2 kB` or `380 bytes`, or an em dash while in flight or without a body.
    var sizeText: String {
        guard let responseBody else { return "—" }
        return byteCountText(responseBody.count)
    }
}

/// A byte count, for example `2 kB` or `380 bytes`.
func byteCountText(_ count: Int) -> String {
    Int64(count).formatted(.byteCount(style: .file, spellsOutZero: false))
}

/// "Repeats the call at 20:39:32": the tooltip of a duplicate. `start` is the start of the earlier call.
func repeatsCallText(at start: Date) -> String {
    "Repeats the call at \(start.formatted(.dateTime.hour().minute().second()))"
}

/// "Paused", or "Paused · 3 new requests waiting": the subtitle and the bar while the table is paused.
func pausedText(waiting count: Int) -> String {
    switch count {
    case 0: "Paused"
    case 1: "Paused · 1 new request waiting"
    default: "Paused · \(count) new requests waiting"
    }
}

/// "1 request" or "N requests".
func requestCountText(_ count: Int) -> String {
    count == 1 ? "1 request" : "\(count) requests"
}
