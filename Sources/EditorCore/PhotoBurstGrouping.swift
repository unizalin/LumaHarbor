import Combine
import Foundation
import PhotoLibraryCore
import RawProcessingCore

/// Groups bursts in the rows the library grid shows.
///
/// Nothing is stored with the photos: groups follow from the capture time and
/// from how alike the photos look. In a large library only rows near the visible
/// ones are compared, so browsing does not read a whole drive.
@MainActor
public final class PhotoBurstGrouping: ObservableObject {
    public typealias PrintLoader = @Sendable (PhotoAsset) async -> ImagePrint?
    typealias Compare = @Sendable ([(PhotoAsset, PhotoAsset)]) async -> [Float?]

    @Published public private(set) var tiles: [PhotoGridTile] = []
    /// Closed and open bursts in grid order.
    @Published public private(set) var bursts: [PhotoBurst] = []
    /// Whether every row has been compared, so that no more bursts will turn up.
    @Published public private(set) var isComplete = false

    public var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            expanded = []
            forgetUnreadable()
            rebuildNeighbours()
            rebuildTiles()
            startComparing()
        }
    }

    static let rowsBefore = 60
    static let rowsAfter = 240
    /// Up to this many rows, all are compared after the visible ones.
    static let wholeLibraryRows = 2_000
    private static let pairsPerStep = 16

    private let compare: Compare
    private var photos: [PhotoAsset] = []
    private var context: AnyHashable?
    private var rows: [PhotoID: Int] = [:]
    private var chronological: [PhotoAsset] = []
    /// The photo taken after each one, where the two may belong together.
    private var following: [PhotoID: PhotoAsset] = [:]
    /// Answers stay valid for the session: a photo keeps its ID and its pixels.
    private var belongsTogether: [PhotoBurstRule.Pair: Bool] = [:]
    /// Pairs that could not be read. Tried again when the source changes.
    private var unreadable: Set<PhotoBurstRule.Pair> = []
    /// Goes up when `unreadable` is emptied. A failed read that began earlier
    /// says nothing about the source as it is now.
    private var readAttempt = 0
    /// Members of open bursts. Any member keeps its burst open when it grows.
    private var expanded: Set<PhotoID> = []
    /// Pairs of the current rows that have no answer yet.
    private var openPairCount = 0 {
        didSet {
            let isComplete = isEnabled && openPairCount == 0
            if self.isComplete != isComplete { self.isComplete = isComplete }
        }
    }
    private var focusedPhoto: PhotoID?
    private var comparing: Task<Void, Never>?

    public convenience init(isEnabled: Bool, loadPrint: @escaping PrintLoader) {
        self.init(isEnabled: isEnabled, compare: { await Self.distances($0, loadPrint: loadPrint) })
    }

    init(isEnabled: Bool, compare: @escaping Compare) {
        self.isEnabled = isEnabled
        self.compare = compare
    }

    deinit { comparing?.cancel() }

    /// - Parameter context: Changes when unreadable photos may have become
    ///   readable, for example because a drive was connected.
    public func update(photos: [PhotoAsset], context: AnyHashable? = nil) {
        if self.context != context {
            self.context = context
            forgetUnreadable()
        } else if self.photos == photos {
            return
        }
        self.photos = photos
        rebuildNeighbours()
        rebuildTiles()
        startComparing()
    }

    /// The grid reports each row that comes into view.
    public func rowAppeared(_ id: PhotoID) {
        guard rows[id] != nil, id != focusedPhoto else { return }
        focusedPhoto = id
        startComparing()
    }

    private func forgetUnreadable() {
        unreadable = []
        readAttempt += 1
    }

    public func burst(containing id: PhotoID) -> PhotoBurst? {
        bursts.first { $0.contains(id) }
    }

    /// The cell that shows a photo, which can be the cell of its burst.
    public func tileID(showing id: PhotoID) -> PhotoID? {
        guard rows[id] != nil else { return nil }
        guard let burst = burst(containing: id), !isExpanded(burst) else { return id }
        return burst.id
    }

    public func isExpanded(_ burst: PhotoBurst) -> Bool {
        burst.photos.contains { expanded.contains($0.id) }
    }

    public func setExpanded(_ isExpanded: Bool, _ burst: PhotoBurst) {
        let ids = burst.photos.map(\.id)
        if isExpanded { expanded.formUnion(ids) } else { expanded.subtract(ids) }
        rebuildTiles()
    }

    /// Ends when every pair near the visible rows has an answer.
    func waitUntilCompared() async {
        while let comparing { await comparing.value }
    }

    // MARK: - Tiles

    private func rebuildNeighbours() {
        rows = [:]
        following = [:]
        chronological = []
        for (row, photo) in photos.enumerated() { rows[photo.id] = row }
        guard isEnabled else {
            openPairCount = 0
            return
        }
        chronological = PhotoBurstRule.chronological(photos)
        for (first, second) in zip(chronological, chronological.dropFirst())
        where PhotoBurstRule.mayBelongTogether(first, second) {
            following[first.id] = second
        }
        openPairCount = following.count { isOpen(.init(first: $0.key, second: $0.value.id)) }
    }

    private func rebuildTiles() {
        guard isEnabled else {
            bursts = []
            tiles = photos.map { .photo($0, burst: nil) }
            return
        }
        var burstOf: [PhotoID: PhotoBurst] = [:]
        var run: [PhotoAsset] = []
        func endRun() {
            if run.count > 1 {
                let burst = PhotoBurst(photos: run)
                for photo in run { burstOf[photo.id] = burst }
            }
            run = []
        }
        for photo in chronological {
            if let last = run.last, following[last.id]?.id != photo.id || belongsTogether[pair(last, photo)] != true {
                endRun()
            }
            run.append(photo)
        }
        endRun()

        var shown: Set<PhotoID> = []
        var newBursts: [PhotoBurst] = []
        var newTiles: [PhotoGridTile] = []
        for photo in photos {
            guard let burst = burstOf[photo.id] else {
                newTiles.append(.photo(photo, burst: nil))
                continue
            }
            // A burst takes the place of its first row, also when the grid is
            // sorted by filename and other photos lie between its members.
            guard shown.insert(burst.id).inserted else { continue }
            newBursts.append(burst)
            if isExpanded(burst) {
                newTiles += burst.photos.map { .photo($0, burst: burst) }
            } else {
                newTiles.append(.burst(burst))
            }
        }
        if bursts != newBursts { bursts = newBursts }
        if tiles != newTiles { tiles = newTiles }
    }

    // MARK: - Comparing

    /// Prefers the preview inside the RAW file. A file without one gets its grid
    /// thumbnail now; while the drive is not connected only a cached one answers.
    nonisolated public static func loadPrint(
        of photo: PhotoAsset, url: URL?, thumbnails: ThumbnailProvider?
    ) async -> ImagePrint? {
        guard let url else {
            return await thumbnails?.cachedThumbnailData(for: photo.id).flatMap(ImagePrint.init(imageData:))
        }
        if let print = ImagePrint(rawAt: url) { return print }
        guard let data = try? await thumbnails?.thumbnailData(for: photo.id, sourceURL: url) else { return nil }
        return ImagePrint(imageData: data)
    }

    private func pair(_ first: PhotoAsset, _ second: PhotoAsset) -> PhotoBurstRule.Pair {
        .init(first: first.id, second: second.id)
    }

    private func isOpen(_ pair: PhotoBurstRule.Pair) -> Bool {
        belongsTogether[pair] == nil && !unreadable.contains(pair)
    }

    private func nextPairs() -> [(PhotoAsset, PhotoAsset)] {
        guard isEnabled, !following.isEmpty else { return [] }
        // Another list starts at its top until one of its rows appears.
        let focusRow = focusedPhoto.flatMap { rows[$0] } ?? 0
        let start = min(photos.count, max(0, focusRow - Self.rowsBefore))
        let end = min(photos.count, focusRow + Self.rowsAfter)
        let nearby = uncomparedPairs(in: photos[start..<max(start, end)], limit: Self.pairsPerStep)
        if !nearby.isEmpty || photos.count > Self.wholeLibraryRows { return nearby }
        return uncomparedPairs(in: photos[...], limit: Self.pairsPerStep)
    }

    private func uncomparedPairs(in rows: ArraySlice<PhotoAsset>, limit: Int) -> [(PhotoAsset, PhotoAsset)] {
        var pairs: [(PhotoAsset, PhotoAsset)] = []
        for photo in rows {
            guard let next = following[photo.id] else { continue }
            let pair = pair(photo, next)
            guard isOpen(pair) else { continue }
            pairs.append((photo, next))
            if pairs.count == limit { break }
        }
        return pairs
    }

    private func startComparing() {
        guard comparing == nil else { return }
        let first = nextPairs()
        guard !first.isEmpty else { return }
        comparing = Task { [weak self, compare] in
            var pairs = first
            while !pairs.isEmpty, !Task.isCancelled {
                guard let attempt = self?.readAttempt else { return }
                let distances = await compare(pairs)
                guard let self else { return }
                record(distances, for: pairs, attempt: attempt)
                pairs = nextPairs()
            }
            self?.comparing = nil
        }
    }

    private func record(_ distances: [Float?], for pairs: [(PhotoAsset, PhotoAsset)], attempt: Int) {
        var foundBurst = false
        var answered = 0
        for ((first, second), distance) in zip(pairs, distances) where distance != nil || attempt == readAttempt {
            // The rows can have changed while the photos were read.
            if following[first.id]?.id == second.id, isOpen(pair(first, second)) { answered += 1 }
            if let distance {
                let isTogether = distance <= PhotoBurstRule.maximumDistance
                belongsTogether[pair(first, second)] = isTogether
                foundBurst = foundBurst || isTogether
            } else {
                unreadable.insert(pair(first, second))
            }
        }
        if foundBurst { rebuildTiles() }
        openPairCount -= answered
    }

    /// Reads each photo once, two at a time so the grid's own thumbnails stay quick.
    nonisolated private static func distances(
        _ pairs: [(PhotoAsset, PhotoAsset)], loadPrint: @escaping PrintLoader
    ) async -> [Float?] {
        var waiting = Dictionary(pairs.flatMap { [$0.0, $0.1] }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var prints: [PhotoID: ImagePrint] = [:]
        await withTaskGroup(of: (PhotoID, ImagePrint?).self) { group in
            func addNext() {
                guard let (id, photo) = waiting.popFirst() else { return }
                group.addTask(priority: .utility) { (id, await loadPrint(photo)) }
            }
            addNext()
            addNext()
            for await (id, print) in group {
                prints[id] = print
                addNext()
            }
        }
        return pairs.map { first, second in
            guard let first = prints[first.id], let second = prints[second.id] else { return nil }
            return first.distance(to: second)
        }
    }
}
