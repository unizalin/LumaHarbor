import Combine
import Foundation
import PhotoLibraryCore

/// Keeps the library in step with its folders: it looks for changes, scans a
/// folder that changed, and remembers which photos are new.
///
/// Looking at a folder opens no photo. A scan runs quietly and never while the
/// user scans the same folder.
@MainActor
public final class LibraryUpdater: ObservableObject {
    public struct Dependencies {
        /// Whether a folder changed since its last scan.
        public var change: (LibraryID) async -> LibraryFolderChange
        /// Scans a folder. `nil` when it did not complete.
        public var scan: (LibraryID) async -> LibraryScanResult?
        /// Which photos the library still has.
        public var existingPhotos: (Set<PhotoID>, LibraryID) async -> Set<PhotoID>
        /// Shows the result. The new photos are already marked.
        public var didScan: (LibraryScanResult) async -> Void

        public init(
            change: @escaping (LibraryID) async -> LibraryFolderChange,
            scan: @escaping (LibraryID) async -> LibraryScanResult?,
            existingPhotos: @escaping (Set<PhotoID>, LibraryID) async -> Set<PhotoID>,
            didScan: @escaping (LibraryScanResult) async -> Void
        ) {
            self.change = change
            self.scan = scan
            self.existingPhotos = existingPhotos
            self.didScan = didScan
        }
    }

    public enum Status: Equatable {
        case updating, updated, upToDate
    }

    @Published public private(set) var newPhotos: [LibraryID: Set<PhotoID>] = [:]
    @Published public private(set) var status: [LibraryID: Status] = [:]

    /// How soon to look again at files that are still being written.
    var settlingInterval: Duration = .seconds(3)
    var updatedInterval: Duration = .seconds(60)
    /// Looks at the folders again and again. Without it only `check` does.
    private let pollInterval: Duration?
    private let dependencies: Dependencies
    private var tasks: [LibraryID: Task<Void, Never>] = [:]
    private var working: Set<LibraryID> = []
    private var needsAnotherLook: Set<LibraryID> = []
    private var paused: Set<LibraryID> = []
    private var isActive = true

    public init(pollInterval: Duration?, dependencies: Dependencies) {
        self.pollInterval = pollInterval
        self.dependencies = dependencies
    }

    deinit {
        for task in tasks.values { task.cancel() }
    }

    /// Looks at a folder now.
    public func check(_ id: LibraryID) {
        guard isActive, !paused.contains(id) else { return }
        guard !working.contains(id) else {
            needsAnotherLook.insert(id)
            return
        }
        look(at: id, after: nil)
    }

    /// Stops looking while the app is in the background. A running scan goes on.
    public func setActive(_ isActive: Bool) {
        self.isActive = isActive
        guard !isActive else { return }
        for (id, task) in tasks where !working.contains(id) {
            task.cancel()
            tasks[id] = nil
        }
    }

    /// The user stopped a scan, so none starts on its own until they scan again.
    public func pause(_ id: LibraryID) { paused.insert(id) }

    /// The user started a scan.
    public func resume(_ id: LibraryID) { paused.remove(id) }

    public func remove(_ id: LibraryID) {
        tasks.removeValue(forKey: id)?.cancel()
        working.remove(id)
        needsAnotherLook.remove(id)
        paused.remove(id)
        newPhotos[id] = nil
        status[id] = nil
    }

    /// Call when any scan of the folder has completed.
    public func record(_ result: LibraryScanResult) async {
        let id = result.libraryID
        guard !result.wasCancelled else { return }
        var ids = newPhotos[id] ?? []
        if !ids.isEmpty { ids = await dependencies.existingPhotos(ids, id) }
        // The marks can have been cleared meanwhile.
        ids = ids.intersection(newPhotos[id] ?? []).union(result.addedPhotoIDs)
        if (newPhotos[id] ?? []) != ids { newPhotos[id] = ids.isEmpty ? nil : ids }
    }

    public func clearNewPhotos(in ids: [LibraryID]) {
        for id in ids where newPhotos[id] != nil { newPhotos[id] = nil }
    }

    public func isNew(_ photo: PhotoAsset) -> Bool {
        newPhotos[photo.libraryID]?.contains(photo.id) == true
    }

    private func look(at id: LibraryID, after delay: Duration?) {
        tasks[id]?.cancel()
        tasks[id] = Task { [weak self] in
            if let delay { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled, let self else { return }
            working.insert(id)
            needsAnotherLook.remove(id)
            let next = await update(id)
            // The folder was removed meanwhile.
            guard !Task.isCancelled else { return }
            working.remove(id)
            tasks[id] = nil
            guard isActive, !paused.contains(id) else { return }
            if needsAnotherLook.remove(id) != nil {
                look(at: id, after: .zero)
            } else if let next {
                look(at: id, after: next)
            }
        }
    }

    /// When to look again.
    private func update(_ id: LibraryID) async -> Duration? {
        let start = ContinuousClock.now
        let change = await dependencies.change(id)
        // A slow folder is looked at less often.
        let poll = pollInterval.map { max($0, start.duration(to: .now) * 20) }
        guard !Task.isCancelled else { return nil }
        switch change {
        case .none:
            if status[id] != .updated { status[id] = .upToDate }
            return poll
        case .settling:
            return settlingInterval
        case .unavailable:
            status[id] = nil
            return poll
        case .changed:
            guard !paused.contains(id) else { return nil }
            status[id] = .updating
            let result = await dependencies.scan(id)
            guard !Task.isCancelled else { return nil }
            guard let result, !result.wasCancelled else {
                status[id] = nil
                return poll
            }
            await record(result)
            guard !Task.isCancelled else { return nil }
            await dependencies.didScan(result)
            showUpdated(id)
            return result.arrivingCount > 0 ? settlingInterval : poll
        }
    }

    private func showUpdated(_ id: LibraryID) {
        status[id] = .updated
        Task { [weak self, updatedInterval] in
            try? await Task.sleep(for: updatedInterval)
            if self?.status[id] == .updated { self?.status[id] = .upToDate }
        }
    }
}
