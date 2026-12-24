import Combine
import Foundation
import Localization
import PhotoLibraryCore

/// Goes through the photos of one burst after another and flags them.
///
/// It keeps its own copy of the photos: a filter such as "No Flag" removes a
/// photo from the grid at the moment it gets a flag.
@MainActor
public final class PhotoBurstPicker: ObservableObject, Identifiable {
    public typealias Change = (photo: PhotoAsset, flag: PhotoFlag)
    /// Saves in order and returns the photos that could not be saved.
    public typealias Save = @MainActor ([Change]) async -> Set<PhotoID>

    @Published public private(set) var burst: PhotoBurst
    @Published public private(set) var index: Int
    @Published public private(set) var failure: String?
    @Published private var flags: [PhotoID: PhotoFlag] = [:]
    @Published private var undoStep: (index: Int, flags: [Change])?
    @Published private var upcoming: [PhotoBurst]

    private let save: Save
    private var visited: Set<PhotoID>
    /// The place of the current burst among the known ones, from 1.
    public private(set) var number: Int
    public var total: Int { number + upcoming.count }
    private var saving: Task<Void, Never>?
    /// The last flag that was saved here, for when a newer one cannot be.
    private var saved: [PhotoID: PhotoFlag] = [:]

    /// - Parameter bursts: Every known burst in grid order.
    public init(burst: PhotoBurst, startingAt photoID: PhotoID? = nil, bursts: [PhotoBurst], save: @escaping Save) {
        self.burst = burst
        self.index = photoID.flatMap { id in burst.photos.firstIndex { $0.id == id } } ?? 0
        self.save = save
        let position = bursts.firstIndex { $0.id == burst.id } ?? bursts.endIndex
        self.upcoming = Array(bursts[min(position + 1, bursts.endIndex)...])
        self.number = position + 1
        // Earlier bursts count as visited: "next" only goes forward.
        self.visited = Set(bursts[..<position].flatMap(\.photos).map(\.id) + burst.photos.map(\.id))
    }

    public var photo: PhotoAsset { burst.photos[index] }
    public var canGoBack: Bool { index > 0 }
    public var canGoForward: Bool { index < burst.photos.count - 1 }
    public var canUndo: Bool { undoStep != nil }
    public var hasNextBurst: Bool { !upcoming.isEmpty }

    public func flag(of photo: PhotoAsset) -> PhotoFlag { flags[photo.id] ?? photo.flag }

    /// Bursts found while this one is open.
    public func add(_ bursts: [PhotoBurst]) {
        let known = visited.union(upcoming.flatMap(\.photos).map(\.id))
        let new = bursts.filter { burst in !burst.photos.contains { known.contains($0.id) } }
        if !new.isEmpty { upcoming += new }
    }

    public func goBack() { if canGoBack { index -= 1 } }
    public func goForward() { if canGoForward { index += 1 } }

    public func show(_ photo: PhotoAsset) {
        if let index = burst.photos.firstIndex(where: { $0.id == photo.id }) { self.index = index }
    }

    public func goToNextBurst() {
        guard !upcoming.isEmpty else { return }
        number += 1
        burst = upcoming.removeFirst()
        visited.formUnion(burst.photos.map(\.id))
        index = 0
        undoStep = nil
        failure = nil
    }

    /// Flags the current photo. Pick and Reject go on to the next one.
    public func setFlag(_ flag: PhotoFlag) {
        apply([(photo, flag)])
        if flag != .none { goForward() }
    }

    public func pickOnlyCurrent() {
        let current = photo.id
        apply(burst.photos.map { ($0, $0.id == current ? .pick : .reject) })
    }

    public func undo() {
        guard let step = undoStep else { return }
        undoStep = nil
        write(step.flags)
        index = step.index
    }

    /// Ends when every flag has been saved.
    public func finishSaving() async {
        while let task = saving {
            await task.value
            if saving == task { saving = nil }
        }
    }

    private func apply(_ changes: [Change]) {
        let changes = changes.filter { flag(of: $0.photo) != $0.flag }
        guard !changes.isEmpty else { return }
        undoStep = (index, changes.map { ($0.photo, flag(of: $0.photo)) })
        write(changes)
    }

    private func write(_ changes: [Change]) {
        for change in changes { flags[change.photo.id] = change.flag }
        failure = nil
        let earlier = saving
        saving = Task { [weak self, save] in
            await earlier?.value
            let failed = await save(changes)
            guard let self else { return }
            for (photo, flag) in changes {
                if !failed.contains(photo.id) {
                    saved[photo.id] = flag
                } else if flags[photo.id] == flag {
                    // Otherwise a newer flag for this photo is still on its way.
                    flags[photo.id] = saved[photo.id] ?? photo.flag
                }
            }
            guard !failed.isEmpty else { return }
            undoStep = nil
            failure = L10n.t("Couldn't save flag")
        }
    }
}
