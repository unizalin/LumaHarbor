import Combine
import Foundation
import PhotoLibraryCore

/// How often the edits of each photo were saved since the app started. Tiles
/// watch this, because a save does not read the photo list again.
@MainActor
public final class PhotoSaveCounts: ObservableObject {
    @Published private var counts: [PhotoID: Int] = [:]

    public init() {}

    public func photoWasSaved(_ id: PhotoID) { counts[id, default: 0] += 1 }

    public func version(of photo: PhotoAsset) -> PhotoEditVersion {
        PhotoEditVersion(of: photo, saves: counts[photo.id] ?? 0)
    }
}

/// What a tile shows. It loads again when this changes.
public struct ThumbnailRequest: Equatable, Sendable {
    public let photoID: PhotoID
    /// The user's choice for all tiles.
    let showsEdits: Bool
    public let version: PhotoEditVersion
    /// `false` for a photo without edits as well.
    public let isEdited: Bool

    @MainActor
    public init(_ photo: PhotoAsset, showsEdits: Bool, saves: PhotoSaveCounts) {
        photoID = photo.id
        self.showsEdits = showsEdits
        isEdited = showsEdits && photo.hasEdits
        version = isEdited ? saves.version(of: photo) : PhotoEditVersion()
    }

    /// Only the edits are different, so the user is probably still working on
    /// them. The picture on screen stays, and the new one waits for a pause.
    public func isNewEdit(after last: ThumbnailRequest?) -> Bool {
        last?.photoID == photoID && last?.showsEdits == showsEdits
    }

    public static let pauseAfterEdit: Duration = .seconds(1.5)
}

public enum EditedThumbnails {
    public static let settingKey = "ShowsEditedThumbnails"

    /// On unless the user turned it off.
    public static var isOn: Bool { UserDefaults.standard.object(forKey: settingKey) as? Bool ?? true }
}
