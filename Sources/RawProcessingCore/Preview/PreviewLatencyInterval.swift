import os

/// Carries a signpost between the editor, scheduler, and display. Dropped
/// requests and buffered results close with a distinct outcome.
package final class PreviewLatencyInterval: Sendable {
    private static let signposter = OSSignposter(subsystem: "LumaHarbor", category: "PreviewLatency")
    private let name: StaticString
    private let interval: OSAllocatedUnfairLock<OSSignpostIntervalState?>
    package let id: OSSignpostID

    package static func begin(_ name: StaticString, id: OSSignpostID? = nil) -> PreviewLatencyInterval? {
        guard signposter.isEnabled else { return nil }
        return PreviewLatencyInterval(name: name, id: id ?? signposter.makeSignpostID())
    }

    private init(name: StaticString, id: OSSignpostID) {
        self.name = name
        self.id = id
        interval = OSAllocatedUnfairLock(initialState: Self.signposter.beginInterval(name, id: id))
    }

    package func end(_ outcome: String) {
        interval.withLock { state in
            guard let current = state else { return }
            state = nil
            Self.signposter.endInterval(name, current, "\(outcome, privacy: .public)")
        }
    }

    deinit { end("discarded") }
}
