import Foundation
import PhotoLibraryCore

/// Photos taken right after each other that show the same scene, oldest first.
public struct PhotoBurst: Identifiable, Equatable, Sendable {
    public let photos: [PhotoAsset]

    init(photos: [PhotoAsset]) {
        precondition(photos.count > 1)
        self.photos = photos
    }

    public var id: PhotoID { photos[0].id }

    /// The photo that stands for the burst in the grid.
    public var cover: PhotoAsset {
        photos.first { $0.flag == .pick } ?? photos.first { $0.flag != .reject } ?? photos[0]
    }

    public func count(of flag: PhotoFlag) -> Int { photos.count { $0.flag == flag } }

    public func contains(_ id: PhotoID) -> Bool { photos.contains { $0.id == id } }
}

/// One cell of the library grid.
public enum PhotoGridTile: Identifiable, Equatable, Sendable {
    /// `burst` is set when the photo is shown on its own because its burst is open.
    case photo(PhotoAsset, burst: PhotoBurst?)
    case burst(PhotoBurst)

    /// A closed burst keeps the identity of its first photo, so opening it
    /// adds cells and replaces none.
    public var id: PhotoID {
        switch self {
        case .photo(let photo, _): return photo.id
        case .burst(let burst): return burst.id
        }
    }

    public var photos: [PhotoAsset] {
        switch self {
        case .photo(let photo, _): return [photo]
        case .burst(let burst): return burst.photos
        }
    }
}

enum PhotoBurstRule {
    /// Capture times are whole seconds, so this is up to seven real seconds.
    static let maximumGap: TimeInterval = 6
    /// Measured on 104 photos of one trip: shots of one pose within the time
    /// limit are at most 0.42 apart, a changed pose or framing starts at 0.47.
    static let maximumDistance: Float = 0.44

    struct Pair: Hashable, Sendable {
        let first: PhotoID
        let second: PhotoID
    }

    static func isCandidate(_ photo: PhotoAsset) -> Bool {
        photo.metadata.captureDate != nil && !photo.isVirtualCopy
            && photo.status != .unsupported && photo.status != .failed
            // It has the time of a photo, but it is a result of its own.
            && photo.metadata.stackedPhotoCount == nil
    }

    /// Candidates of each camera in each source, oldest first. Two cameras can
    /// take turns, so their photos must not come between each other.
    static func chronological(_ photos: [PhotoAsset]) -> [PhotoAsset] {
        photos.filter(isCandidate).sorted { lhs, rhs in
            if lhs.libraryID != rhs.libraryID { return lhs.libraryID.rawValue.uuidString < rhs.libraryID.rawValue.uuidString }
            let (left, right) = (lhs.metadata.cameraModel ?? "", rhs.metadata.cameraModel ?? "")
            return left == right ? isTaken(lhs, before: rhs) : left < right
        }
    }

    static func isTaken(_ lhs: PhotoAsset, before rhs: PhotoAsset) -> Bool {
        let (left, right) = (lhs.metadata.captureDate ?? .distantPast, rhs.metadata.captureDate ?? .distantPast)
        return left == right ? lhs.relativePath < rhs.relativePath : left < right
    }

    /// Whether two chronological neighbours are close enough in time to be compared.
    static func mayBelongTogether(_ first: PhotoAsset, _ second: PhotoAsset) -> Bool {
        guard first.libraryID == second.libraryID,
              (first.metadata.cameraModel ?? "") == (second.metadata.cameraModel ?? ""),
              let start = first.metadata.captureDate, let end = second.metadata.captureDate else { return false }
        return end.timeIntervalSince(start) <= maximumGap
    }
}
