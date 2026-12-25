import Foundation
import XCTest
@testable import LumaHarborApp
@testable import PhotoLibraryCore

@MainActor
final class NewPhotosTests: AppViewModelTestCase {
    func testOnlyPossiblePhotosInsideTheFolderCount() {
        for (path, counts) in [
            ("/P/A.ARW", true), ("/P/Trip/A.cr3", true), ("/P/Trip", true), ("/P", true), ("/P/2026.12.25", true),
            ("/P/A.xmp", false), ("/P/A.JPG", false), ("/P/.lumaharbor/manifest.json", false),
            ("/P/.A.ARW.part", false), ("/Photos/A.ARW", false)
        ] {
            XCTAssertEqual(FolderWatcher.concerns([.init(path: path)], folder: "/P"), counts, path)
        }
        XCTAssertTrue(FolderWatcher.concerns([.init(path: "/P/A.ARW")], folder: "/"))
        // The system names a folder above when it could not keep up.
        for (path, counts) in [("/", true), ("/V", true), ("/V/P", true), ("/V/P/Trip", true), ("/V/Photos", false)] {
            XCTAssertEqual(FolderWatcher.concerns([.init(path: path, isIncomplete: true)], folder: "/V/P"), counts, path)
        }
        XCTAssertFalse(FolderWatcher.concerns([.init(path: "/V")], folder: "/V/P"))
    }

    func testTheSystemReportsFilesFromOtherApps() async throws {
        var changed: [URL] = []
        let watcher = FolderWatcher { changed.append($0) }
        try seedPhotos(["Seed.ARW"])
        watcher.watch([libraryRoot])
        // It starts a moment later.
        for number in 0..<8 where changed.isEmpty {
            try copyWithAnotherProcess("Seed.ARW", to: "Other\(number).ARW")
            for _ in 0..<100 where changed.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        }
        XCTAssertEqual(changed.first, libraryRoot)

        // Files of this process do not count.
        try await Task.sleep(for: .seconds(2))
        changed = []
        try seedPhotos(["Own.ARW"])
        try await Task.sleep(for: .seconds(2))
        XCTAssertEqual(changed, [])
    }

    private func copyWithAnotherProcess(_ name: String, to newName: String) throws {
        let copy = Process()
        copy.executableURL = URL(fileURLWithPath: "/bin/cp")
        copy.arguments = [name, newName].map { libraryRoot.appendingPathComponent($0).path }
        try copy.run()
        copy.waitUntilExit()
        XCTAssertEqual(copy.terminationStatus, 0)
    }

    func testAPhotoThatArrivesShowsUpAndLeavesTheOpenPhotoAlone() async throws {
        try seedPhotos(["A.ARW", "B.ARW"])
        let services = try makeServices()
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let model = await makeModel(services: services, libraryID: library.id)
        let open = try XCTUnwrap(model.photos.first)
        model.requestSelectPhoto(open.id)
        await waitUntilAppCondition("the photo to open") { await MainActor.run { model.editor.photo?.id == open.id } }

        try copyWithAnotherProcess("A.ARW", to: "C.ARW")
        // Different content, or it would be one photo in two places.
        try Data(repeating: 7, count: 300).write(to: libraryRoot.appendingPathComponent("C.ARW"))
        await model.refreshAvailability()
        await waitUntilAppCondition("the new photo", timeout: 15) { await MainActor.run { model.visiblePhotos.count == 3 } }
        XCTAssertEqual(model.newPhotoIDs.count, 1)
        XCTAssertEqual(model.editor.photo?.id, open.id)
        XCTAssertEqual(model.selectedPhotoID, open.id)
        XCTAssertNil(model.scanProgress, "It is found without a visible scan")
        XCTAssertNil(model.alert)

        model.showsOnlyNewPhotos = true
        await waitUntilAppCondition("only the new photo") { await MainActor.run { model.visiblePhotos.count == 1 } }
        model.dismissNewPhotos()
        await waitUntilAppCondition("every photo") { await MainActor.run { model.visiblePhotos.count == 3 } }
        XCTAssertEqual(model.newPhotoIDs, [])
    }
}
