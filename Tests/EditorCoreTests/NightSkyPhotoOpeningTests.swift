import Foundation
import PhotoLibraryCore
import RawProcessingCore
import XCTest
@testable import EditorCore

@MainActor
final class NightSkyPhotoOpeningTests: XCTestCase {
    func testStackAndSkyEntryEligibility() {
        XCTAssertFalse(NightSkyPhotoOpening.canStack(selectionCount: 2))
        XCTAssertTrue(NightSkyPhotoOpening.canStack(selectionCount: 3))
        XCTAssertTrue(NightSkyPhotoOpening.canStack(selectionCount: 4))
        XCTAssertFalse(NightSkyPhotoOpening.canAdjustSky(stackedPhotoCount: nil, kind: .stars))
        XCTAssertFalse(NightSkyPhotoOpening.canAdjustSky(stackedPhotoCount: 3, kind: nil))
        XCTAssertFalse(NightSkyPhotoOpening.canAdjustSky(stackedPhotoCount: 3, kind: .trails))
        XCTAssertFalse(NightSkyPhotoOpening.canAdjustSky(stackedPhotoCount: 3, kind: .clean))
        XCTAssertTrue(NightSkyPhotoOpening.canAdjustSky(stackedPhotoCount: 3, kind: .stars))
    }

    func testAFileInsideAFolderIsFoundThroughBothPathsOfTheFolder() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("Photos"), link = root.appendingPathComponent("Link")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Night"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder)
        let file = folder.appendingPathComponent("Night/A.dng")
        try Data([1]).write(to: file)
        XCTAssertEqual(NightSkyPhotoOpening.relativePath(of: file, in: folder), "Night/A.dng")
        XCTAssertEqual(NightSkyPhotoOpening.relativePath(of: file, in: link), "Night/A.dng")
        XCTAssertEqual(NightSkyPhotoOpening.relativePath(of: link.appendingPathComponent("Night/A.dng"), in: folder), "Night/A.dng")
        XCTAssertNil(NightSkyPhotoOpening.relativePath(of: folder, in: folder))
        XCTAssertNil(NightSkyPhotoOpening.relativePath(of: root.appendingPathComponent("Photos2/A.dng"), in: folder))
    }

    func testANewFileBesideAnAppCopyBecomesAPhotoAndNeverStaysBehind() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PhotoDocumentStore(rootURL: root.appendingPathComponent("Documents")), url = root.appendingPathComponent("A.dng")
        let contents = Data(repeating: 7, count: 4096)
        try contents.write(to: url)
        var adjustments = PhotoAdjustments.neutral
        adjustments.exposure = 1.5
        let document = try await NightSkyPhotoOpening.moveIntoApp(url, adjustments: adjustments, store: store)
        XCTAssertEqual(try Data(contentsOf: document.workingURL), contents)
        let state = try await store.loadEditState(documentID: document.id)
        XCTAssertEqual(state.adjustments, adjustments)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))

        // Another photo is being copied into the app. It waits, but not for ever.
        try contents.write(to: url)
        let lockFile = root.appendingPathComponent("Documents/.photo-document-import.lock")
        let other = open(lockFile.path, O_RDWR)
        XCTAssertEqual(flock(other, LOCK_EX | LOCK_NB), 0)
        let release = Task.detached {
            try? await Task.sleep(for: .milliseconds(300))
            flock(other, LOCK_UN)
        }
        let second = try await NightSkyPhotoOpening.moveIntoApp(url, adjustments: nil, store: store, pause: .milliseconds(200))
        await release.value
        XCTAssertEqual(try Data(contentsOf: second.workingURL), contents)
        try contents.write(to: url)
        XCTAssertEqual(flock(other, LOCK_EX | LOCK_NB), 0)
        do {
            _ = try await NightSkyPhotoOpening.moveIntoApp(url, adjustments: nil, store: store, pause: .zero)
            XCTFail("The other import never ends.")
        } catch { XCTAssertTrue(error is NightSkyPhotoOpening.NotSaved, "\(error)") }
        close(other)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))

        // A folder that cannot be used in place of the store.
        let blocked = root.appendingPathComponent("Blocked")
        try Data([1]).write(to: blocked)
        try contents.write(to: url)
        do {
            _ = try await NightSkyPhotoOpening.moveIntoApp(url, adjustments: nil, store: PhotoDocumentStore(rootURL: blocked), pause: .zero)
            XCTFail("The photo cannot be there.")
        } catch { XCTAssertTrue(error is NightSkyPhotoOpening.NotSaved, "\(error)") }
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testSuccessiveNewPhotosKeepTheirOwnEditsWhenOpeningIsSuperseded() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PhotoDocumentStore(rootURL: root.appendingPathComponent("Documents"))
        let opening = NightSkyPhotoOpening()

        for (name, exposure) in [("A.dng", 0.5), ("B.dng", 1.0)] {
            let url = root.appendingPathComponent(name)
            let contents = Data(repeating: UInt8(exposure * 2), count: 4096)
            try contents.write(to: url)
            let creation = try await store.openInPlace(url, bookmarkData: nil)
            var adjustments = PhotoAdjustments.neutral
            adjustments.exposure = exposure
            let intent = opening.intent
            let selected = try await opening.prepare({
                if exposure == 0.5 { opening.navigationChanged() }
                try await NightSkyPhotoOpening.keep(creation, adjustments: adjustments, in: store)
                return creation.document.id
            }, for: intent)

            XCTAssertEqual(selected, exposure == 0.5 ? nil : creation.document.id)
            let reopened = try await store.committedInPlaceDocument(matching: url)
            XCTAssertEqual(reopened?.id, creation.document.id)
            let state = try await store.loadEditState(documentID: creation.document.id)
            XCTAssertEqual(state.adjustments, adjustments)
            XCTAssertEqual(try Data(contentsOf: url), contents)
        }
    }
}
