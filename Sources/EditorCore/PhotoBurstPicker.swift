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

    /// Every known burst in grid order.
    @Published private var bursts: [PhotoBurst]
    @Published private var position: Int
    @Published public private(set) var index: Int
    @Published public private(set) var failure: String?
    @Published private var flags: [PhotoID: PhotoFlag] = [:]
    @Published private var undoStep: (write: Int, photoID: PhotoID, flags: [Change])?
    /// Goes up with each step to another burst. The burst itself can also
    /// change, because it grows when more photos have been compared.
    public private(set) var visit = 0

    private let save: Save
    /// The place of the current burst among the known ones, from 1.
    public var number: Int { position + 1 }
    public var total: Int { bursts.count }
    private var saving: Task<Void, Never>?
    private var writeCount = 0
    /// The write that decides the flag of each photo.
    private var newestWrite: [PhotoID: Int] = [:]
    /// The last flag that was saved here, for when a newer one cannot be.
    private var saved: [PhotoID: PhotoFlag] = [:]

    /// - Parameter bursts: Every known burst in grid order.
    public init(burst: PhotoBurst, startingAt photoID: PhotoID? = nil, bursts: [PhotoBurst], save: @escaping Save) {
        self.index = photoID.flatMap { id in burst.photos.firstIndex { $0.id == id } } ?? 0
        self.save = save
        let position = bursts.firstIndex { $0.id == burst.id }
        self.bursts = position == nil ? bursts + [burst] : bursts
        self.position = position ?? bursts.endIndex
    }

    public var burst: PhotoBurst { bursts[position] }
    public var photo: PhotoAsset { burst.photos[index] }
    public var canGoBack: Bool { index > 0 }
    public var canGoForward: Bool { index < burst.photos.count - 1 }
    public var canUndo: Bool { undoStep != nil }
    public var hasNextBurst: Bool { position + 1 < bursts.count }

    public func flag(of photo: PhotoAsset) -> PhotoFlag { flags[photo.id] ?? photo.flag }

    /// Takes in what was found while this one is open: new bursts, and photos
    /// that joined a known one. Nothing leaves, because a flag can remove a
    /// photo from the filtered grid.
    public func add(_ found: [PhotoBurst]) {
        var places: [PhotoID: Int] = [:]
        for (place, burst) in bursts.enumerated() {
            for photo in burst.photos { places[photo.id] = place }
        }
        /// Known bursts that turned out to be part of another one.
        var joined: [Int: Int] = [:]
        func resolved(_ place: Int) -> Int {
            var place = place
            while let next = joined[place] { place = next }
            return place
        }
        var added: [Int: [PhotoAsset]] = [:]
        var before: [Int: [PhotoBurst]] = [:]
        var after: [Int: [PhotoBurst]] = [:]

        // New bursts wait until the known ones on both sides are clear.
        var waiting: [PhotoBurst] = []
        var previous: Int?
        func placeWaiting(before next: Int?) {
            guard !waiting.isEmpty else { return }
            if (previous ?? -1) < position, position < (next ?? bursts.count) {
                // A filter hides the open burst, so its side is unknown. Going to
                // a burst once too often is better than never showing it.
                after[position, default: []] += waiting
            } else if let previous {
                after[previous, default: []] += waiting
            } else if let next {
                before[next, default: []] += waiting
            }
            waiting = []
        }

        for burst in found {
            let known = Set(burst.photos.compactMap { places[$0.id] }.map(resolved))
            guard let first = known.min() else {
                waiting.append(burst)
                continue
            }
            // The open burst stays where it is when it takes in others.
            let target = known.contains(position) ? position : first
            for place in known where place != target { joined[place] = target }
            added[target, default: []] += burst.photos.filter { places[$0.id] == nil }
            placeWaiting(before: target)
            previous = target
        }
        placeWaiting(before: nil)
        guard !(joined.isEmpty && before.isEmpty && after.isEmpty && added.values.allSatisfy(\.isEmpty)) else { return }

        for place in bursts.indices where joined[place] != nil {
            let target = resolved(place)
            added[target, default: []] += bursts[place].photos + (added[place] ?? [])
        }
        var merged: [PhotoBurst] = []
        var current = 0
        for (place, burst) in bursts.enumerated() {
            merged += before[place] ?? []
            if joined[place] == nil {
                if place == position { current = merged.count }
                let new = added[place] ?? []
                merged.append(new.isEmpty ? burst : PhotoBurst(
                    photos: (burst.photos + new).sorted(by: PhotoBurstRule.isTaken(_:before:))
                ))
            }
            merged += after[place] ?? []
        }
        let shown = photo.id
        bursts = merged
        position = current
        index = burst.photos.firstIndex { $0.id == shown } ?? 0
    }

    public func goBack() { if canGoBack { index -= 1 } }
    public func goForward() { if canGoForward { index += 1 } }

    public func show(_ photo: PhotoAsset) {
        if let index = burst.photos.firstIndex(where: { $0.id == photo.id }) { self.index = index }
    }

    public func goToNextBurst() {
        guard hasNextBurst else { return }
        visit += 1
        position += 1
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
        index = burst.photos.firstIndex { $0.id == step.photoID } ?? index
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
        let before = changes.map { ($0.photo, flag(of: $0.photo)) }
        write(changes)
        undoStep = (writeCount, photo.id, before)
    }

    private func write(_ changes: [Change]) {
        writeCount += 1
        let write = writeCount
        for change in changes {
            flags[change.photo.id] = change.flag
            newestWrite[change.photo.id] = write
        }
        failure = nil
        let earlier = saving
        saving = Task { [weak self, save] in
            await earlier?.value
            let failed = await save(changes)
            self?.finish(write, changes, failed: failed)
        }
    }

    private func finish(_ write: Int, _ changes: [Change], failed: Set<PhotoID>) {
        for (photo, flag) in changes {
            if !failed.contains(photo.id) {
                saved[photo.id] = flag
            } else if newestWrite[photo.id] == write {
                // Otherwise a newer flag for this photo is still on its way.
                flags[photo.id] = saved[photo.id] ?? photo.flag
                failure = L10n.t("Couldn't save flag")
            }
        }
        // Photos that kept their old flag have nothing to undo.
        if undoStep?.write == write {
            undoStep?.flags.removeAll { failed.contains($0.photo.id) }
            if undoStep?.flags.isEmpty == true { undoStep = nil }
        }
    }
}
