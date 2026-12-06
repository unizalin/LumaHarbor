import Foundation

/// Pairs a system folder selection with dismissal of the sheet that hosted it.
/// UIKit can deliver the selection after SwiftUI has already called onDismiss.
public struct FolderPickerHandoff {
    public enum Event {
        case picked(URL)
        case dismissed
        case cancelled
    }

    public let id = UUID()

    private enum State {
        case waiting
        case picked(URL)
        case dismissed
        case finished
    }

    private var state: State = .waiting

    public init() {}

    public mutating func receive(_ event: Event) -> URL? {
        switch (state, event) {
        case (.waiting, .picked(let url)):
            state = .picked(url)
        case (.waiting, .dismissed):
            state = .dismissed
        case (.picked(let url), .dismissed), (.dismissed, .picked(let url)):
            state = .finished
            return url
        case (_, .cancelled):
            state = .finished
        default:
            break
        }
        return nil
    }
}
