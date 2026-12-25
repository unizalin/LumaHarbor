import CryptoKit
import Foundation
import RawProcessingCore

/// How the thumbnails of edited photos are made.
public struct EditedThumbnailSource: Sendable {
    /// Renders exactly like the editor.
    let renderer: any PreviewRendering
    /// Reads the saved edits of a photo.
    let loadAdjustments: @Sendable (PhotoAsset) async throws -> PhotoAdjustments

    public init(
        renderer: any PreviewRendering,
        loadAdjustments: @escaping @Sendable (PhotoAsset) async throws -> PhotoAdjustments
    ) {
        self.renderer = renderer
        self.loadAdjustments = loadAdjustments
    }
}

/// Changes whenever the edits of a photo may have changed, so that they are
/// compared with its thumbnail again.
public struct PhotoEditVersion: Hashable, Sendable {
    var lastEditAt: Date?
    var saves: Int
    /// The file can be replaced by another one with the same name.
    var fingerprint: FileFingerprint?

    /// For a photo that is shown without edits.
    public init() { saves = 0 }

    /// - Parameter saves: How often the photo was saved since the list was read.
    public init(of photo: PhotoAsset, saves: Int = 0) {
        lastEditAt = photo.lastEditAt
        self.saves = saves
        fingerprint = photo.fingerprint
    }
}

/// A stored thumbnail together with what it shows.
struct EditedThumbnail {
    /// Identifies the edits and the file they were applied to.
    let content: Data
    let jpeg: Data

    init(content: Data, jpeg: Data) {
        self.content = content
        self.jpeg = jpeg
    }

    init?(stored data: Data) {
        guard data.count > SHA256.byteCount else { return nil }
        // A copy, because a slice keeps the whole file in memory.
        content = Data(data.prefix(SHA256.byteCount))
        jpeg = Data(data.dropFirst(SHA256.byteCount))
    }

    var stored: Data { content + jpeg }

    static func content(of adjustments: PhotoAdjustments, in photo: PhotoAsset) throws -> Data {
        var hash = SHA256()
        hash.update(data: try SidecarCoding.encode(adjustments))
        hash.update(data: try SidecarCoding.encode(photo.fingerprint))
        return Data(hash.finalize())
    }
}
