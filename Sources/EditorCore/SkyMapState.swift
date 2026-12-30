import Foundation
import Localization
import RawProcessingCore

/// The map of the stars over the photo in the editor. It is worked out again
/// every time and never saved, so neither edits nor exports know about it.
@MainActor
public final class SkyMapState: ObservableObject {
    public enum Status: Equatable, Sendable {
        /// Not a stack of the night sky, so there is no map.
        case unavailable
        /// There is one, but nobody asked for it yet.
        case available
        case looking
        case shown(SkyChart)
        /// Too few stars, or clouds.
        case unknown
    }

    @Published public private(set) var status = Status.unavailable
    /// The user's choice stays on for the next photo.
    @Published public var isOn = false { didSet { if isOn != oldValue { look() } } }

    private let recognizer: SkyRecognizer
    private let names: SkyNames
    private var url: URL?
    private var task: Task<Void, Never>?

    public init(recognizer: SkyRecognizer = SkyRecognizer()) {
        self.recognizer = recognizer
        names = SkyNames(language: L10n.languageCode)
    }

    /// - Parameter url: The photo in the editor, `nil` when there is none.
    /// - Parameter isStack: What the library knows. Other photos are not opened for this.
    public func use(_ url: URL?, isStack: Bool) {
        let url = isStack ? url : nil
        guard url != self.url else { return }
        self.url = url
        task?.cancel()
        status = .unavailable
        guard let url else { return }
        task = Task { [weak self] in
            // The library does not know whether the stars are points or trails.
            let kind = await Task.detached(priority: .utility) { StackKind(url) }.value
            guard let self, !Task.isCancelled, self.url == url, kind == .stars || kind == .clean else { return }
            self.status = .available
            self.look()
        }
    }

    private func look() {
        guard isOn, status == .available, let url else { return }
        status = .looking
        let recognizer = recognizer, names = names
        task = Task { [weak self] in
            let chart = try? await runOffActor(priority: .userInitiated) { () -> SkyChart? in
                guard let photo = try? NightSkyPhoto(url), !Task.isCancelled, let sky = photo.recognize(SkyNotes(url), with: recognizer) else { return nil }
                return SkyChart(sky.view, names: names, catalog: recognizer.catalog)
            }
            guard let self, !Task.isCancelled, self.url == url else { return }
            self.status = chart.map(Status.shown) ?? .unknown
        }
    }

    /// Ends when nothing is left to do.
    func waitUntilIdle() async {
        await task?.value
        await task?.value
    }
}
