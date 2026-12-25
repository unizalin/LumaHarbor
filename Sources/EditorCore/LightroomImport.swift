import CoreGraphics
import Foundation
import PhotoLibraryCore
import PresetCore
import RawProcessingCore

/// What `LightroomImport` needs from an app.
public struct LightroomImportDependencies: Sendable {
    /// All photos of the folder, also those the grid does not show.
    public var photos: @Sendable () async throws -> [PhotoAsset]
    public var sourceURL: @Sendable (PhotoAsset) -> URL
    public var load: @Sendable (PhotoAsset) async throws -> PhotoAdjustments
    public var save: @Sendable (PhotoAdjustments, PhotoAsset) async throws -> Void
    public var readEdits: @Sendable (URL) throws -> LightroomPhotoEdits?
    public var whiteBalance: @Sendable (URL) -> RawWhiteBalanceBaseline?
    public var render: @Sendable (PhotoAsset, PhotoAdjustments, Int) async throws -> CGImage
    /// Updates the thumbnail and the edited mark after a save.
    public var didSave: @MainActor @Sendable (PhotoAsset, PhotoAdjustments) -> Void

    public init(
        photos: @escaping @Sendable () async throws -> [PhotoAsset],
        sourceURL: @escaping @Sendable (PhotoAsset) -> URL,
        load: @escaping @Sendable (PhotoAsset) async throws -> PhotoAdjustments,
        save: @escaping @Sendable (PhotoAdjustments, PhotoAsset) async throws -> Void,
        readEdits: @escaping @Sendable (URL) throws -> LightroomPhotoEdits? = LightroomSidecar.edits(besideRAW:),
        whiteBalance: @escaping @Sendable (URL) -> RawWhiteBalanceBaseline?
            = CoreImageRawDecoder.whiteBalanceBaseline(at:),
        render: @escaping @Sendable (PhotoAsset, PhotoAdjustments, Int) async throws -> CGImage,
        didSave: @escaping @MainActor @Sendable (PhotoAsset, PhotoAdjustments) -> Void
    ) {
        self.photos = photos
        self.sourceURL = sourceURL
        self.load = load
        self.save = save
        self.readEdits = readEdits
        self.whiteBalance = whiteBalance
        self.render = render
        self.didSave = didSave
    }
}

/// Brings the edits of Lightroom's `.xmp` files over to the photos of one
/// folder. Nothing changes before `start()`, and `undo()` takes it back.
@MainActor
public final class LightroomImport: ObservableObject, Identifiable {
    public struct Item: Identifiable, Sendable {
        public let photo: PhotoAsset
        let edits: LightroomPhotoEdits
        public var id: PhotoID { photo.id }
    }

    public enum Phase: Equatable, Sendable {
        case looking(done: Int, total: Int)
        case failed
        case ready
        case importing(done: Int, total: Int)
        case finished
        case undoing(done: Int, total: Int)
        case undone
    }

    private struct Change {
        let photo: PhotoAsset
        let before: PhotoAdjustments
        let after: PhotoAdjustments
    }

    public nonisolated let id = UUID()
    public let folderName: String
    @Published public private(set) var phase: Phase = .looking(done: 0, total: 0)
    /// Photos without edits in LumaHarbor.
    @Published public private(set) var ready: [Item] = []
    /// Photos that already have edits in LumaHarbor.
    @Published public private(set) var editedHere: [Item] = []
    /// File names of photos whose Lightroom file cannot be read.
    @Published public private(set) var unreadable: [String] = []
    /// Photos that have only edits which do not come over.
    @Published public private(set) var unsupportedCount = 0
    /// How many photos have each kind of edit that does not come over.
    @Published public private(set) var leftOut: [LightroomLeftOut: Int] = [:]
    /// Whether Lightroom's edits replace those made here. Off by default.
    @Published public var replacesEdits = false
    /// Photos that could not be saved, or that changed since the preview.
    @Published public private(set) var skippedCount = 0
    @Published public private(set) var importedCount = 0
    /// Photos that `undo()` left alone, because they were edited afterwards or
    /// could not be saved.
    @Published public private(set) var notUndoneCount = 0

    private let dependencies: LightroomImportDependencies
    private var changes: [Change] = []
    private var stops = false
    private var lastRender: Task<Void, Never>?

    public init(folderName: String, dependencies: LightroomImportDependencies) {
        self.folderName = folderName
        self.dependencies = dependencies
    }

    public var foundCount: Int { ready.count + editedHere.count + unreadable.count + unsupportedCount }
    public var items: [Item] { replacesEdits ? ready + editedHere : ready }

    // MARK: - Look

    private struct Found: Sendable {
        var ready: [Item] = []
        var editedHere: [Item] = []
        var unreadable: [String] = []
        var unsupportedCount = 0
        var leftOut: [LightroomLeftOut: Int] = [:]
    }

    /// Reads the `.xmp` files. Cancelling the task stops it.
    public func look() async {
        guard case .looking = phase else { return }
        do {
            // A virtual copy has its own edits. The file belongs to the original.
            let photos = try await dependencies.photos().filter { !$0.isVirtualCopy }
            var parts: [Found] = []
            let step = 100
            for start in stride(from: 0, to: photos.count, by: step) {
                phase = .looking(done: start, total: photos.count)
                let part = Array(photos[start..<min(start + step, photos.count)])
                parts.append(try await runOffActor(priority: .userInitiated) { [dependencies] in
                    try Self.read(part, dependencies: dependencies)
                })
            }
            try Task.checkCancellation()
            ready = parts.flatMap(\.ready)
            editedHere = parts.flatMap(\.editedHere)
            unreadable = parts.flatMap(\.unreadable)
            unsupportedCount = parts.reduce(0) { $0 + $1.unsupportedCount }
            leftOut = parts.reduce(into: [:]) { $0.merge($1.leftOut, uniquingKeysWith: +) }
            phase = .ready
        } catch is CancellationError {
            return
        } catch {
            phase = .failed
        }
    }

    private nonisolated static func read(
        _ photos: [PhotoAsset], dependencies: LightroomImportDependencies
    ) throws -> Found {
        var found = Found()
        for photo in photos {
            try Task.checkCancellation()
            do {
                guard let edits = try dependencies.readEdits(dependencies.sourceURL(photo)) else { continue }
                for item in edits.leftOut { found.leftOut[item, default: 0] += 1 }
                if !edits.canBringOver {
                    found.unsupportedCount += 1
                } else if photo.hasEdits {
                    found.editedHere.append(Item(photo: photo, edits: edits))
                } else {
                    found.ready.append(Item(photo: photo, edits: edits))
                }
            } catch {
                found.unreadable.append((photo.relativePath as NSString).lastPathComponent)
            }
        }
        return found
    }

    // MARK: - Preview

    /// The photo now and with Lightroom's edits.
    public func adjustments(for item: Item) async throws -> (now: PhotoAdjustments, after: PhotoAdjustments) {
        let current = try await dependencies.load(item.photo)
        return (current, await converted(item, replacing: current))
    }

    public func image(of item: Item, with adjustments: PhotoAdjustments, pixels: Int) async throws -> CGImage {
        try await dependencies.render(item.photo, adjustments, pixels)
    }

    /// A small picture with Lightroom's edits. Renders one at a time, so that
    /// a long row does not keep the large pictures waiting.
    public func smallImage(of item: Item, pixels: Int) async -> CGImage? {
        let previous = lastRender
        let render = Task { [weak self] () -> CGImage? in
            await previous?.value
            guard !Task.isCancelled, let self, let after = try? await adjustments(for: item).after else { return nil }
            return try? await image(of: item, with: after, pixels: pixels)
        }
        lastRender = Task { _ = await render.value }
        return await withTaskCancellationHandler { await render.value } onCancel: { render.cancel() }
    }

    private func converted(_ item: Item, replacing current: PhotoAdjustments) async -> PhotoAdjustments {
        var whiteBalance: RawWhiteBalanceBaseline?
        if item.edits.needsWhiteBalance {
            let url = dependencies.sourceURL(item.photo)
            whiteBalance = try? await runOffActor(priority: .userInitiated) { [dependencies] in dependencies.whiteBalance(url) }
        }
        return item.edits.adjustments(replacing: current, whiteBalance: whiteBalance)
    }

    // MARK: - Import

    /// The photos that changed, or nil if this call did not run the import.
    public func start() async -> Set<PhotoID>? {
        guard phase == .ready else { return nil }
        let items = items
        let replacesEdits = replacesEdits
        guard !items.isEmpty else { return nil }
        for (index, item) in items.enumerated() {
            guard !stops else { break }
            phase = .importing(done: index, total: items.count)
            do {
                // Again from the file. The list can be older than the edits.
                let before = try await dependencies.load(item.photo)
                guard replacesEdits || before.isNeutral else {
                    skippedCount += 1
                    continue
                }
                let after = await converted(item, replacing: before)
                try await dependencies.save(after, item.photo)
                changes.append(Change(photo: item.photo, before: before, after: after))
                importedCount += 1
                dependencies.didSave(item.photo, after)
            } catch {
                skippedCount += 1
            }
        }
        phase = .finished
        return Set(changes.map(\.photo.id))
    }

    /// Stops after the current photo. `undo()` can take back the others.
    public func stop() { stops = true }

    /// Restores the edits from before the import, except of photos that were
    /// edited again since. Returns the photos that it restored.
    public func undo() async -> Set<PhotoID> {
        guard phase == .finished else { return [] }
        var restored: Set<PhotoID> = []
        for (index, change) in changes.enumerated() {
            phase = .undoing(done: index, total: changes.count)
            do {
                guard try await dependencies.load(change.photo) == change.after else {
                    notUndoneCount += 1
                    continue
                }
                try await dependencies.save(change.before, change.photo)
                restored.insert(change.photo.id)
                dependencies.didSave(change.photo, change.before)
            } catch {
                notUndoneCount += 1
            }
        }
        changes = []
        phase = .undone
        return restored
    }
}
