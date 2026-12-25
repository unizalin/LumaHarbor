import PhotoLibraryCore
import XCTest
@testable import EditorCore

@MainActor
final class ThumbnailRequestTests: XCTestCase {
    private func photo(hasEdits: Bool) -> PhotoAsset {
        PhotoAsset(
            id: PhotoID(), libraryID: LibraryID(), relativePath: "A.ARW",
            fingerprint: FileFingerprint(fileSize: 1, edgeDigest: "a"), hasEdits: hasEdits
        )
    }

    func testOnlyTheTileOfTheSavedPhotoLoadsAgain() {
        let saves = PhotoSaveCounts(), first = photo(hasEdits: true), second = photo(hasEdits: true)
        let before = [first, second].map { ThumbnailRequest($0, showsEdits: true, saves: saves) }
        saves.photoWasSaved(first.id)
        let after = [first, second].map { ThumbnailRequest($0, showsEdits: true, saves: saves) }
        XCTAssertNotEqual(before[0], after[0])
        XCTAssertEqual(before[1], after[1])
        XCTAssertTrue(after[0].isNewEdit(after: before[0]))
        XCTAssertFalse(after[0].isNewEdit(after: nil))
        XCTAssertFalse(after[1].isNewEdit(after: before[0]), "Another photo in the same tile")
    }

    func testSavesDoNotMatterWhileTheOriginalIsShown() {
        let saves = PhotoSaveCounts(), edited = photo(hasEdits: true)
        let shown = ThumbnailRequest(edited, showsEdits: true, saves: saves)
        let before = ThumbnailRequest(edited, showsEdits: false, saves: saves)
        saves.photoWasSaved(edited.id)
        XCTAssertEqual(ThumbnailRequest(edited, showsEdits: false, saves: saves), before)
        XCTAssertFalse(before.isEdited)
        XCTAssertFalse(before.isNewEdit(after: shown), "The user turned it off, so it changes at once")
    }

    func testAResetPhotoGoesBackToItsOriginal() {
        let saves = PhotoSaveCounts()
        var photo = photo(hasEdits: true)
        let before = ThumbnailRequest(photo, showsEdits: true, saves: saves)
        photo.hasEdits = false
        let after = ThumbnailRequest(photo, showsEdits: true, saves: saves)
        XCTAssertFalse(after.isEdited)
        XCTAssertTrue(after.isNewEdit(after: before))
    }
}
