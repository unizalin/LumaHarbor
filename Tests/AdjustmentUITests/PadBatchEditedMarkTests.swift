import AdjustmentUI
import EditorCore
import Foundation
import PhotoLibraryCore
import RawProcessingCore
import XCTest

// The iPad app has no test target. A symbolic link next to this file compiles
// its batch coordinator here, and these are the names that the app gives.
typealias PadLibraryModel = LibraryBrowserSession
typealias PadEditorModel = PhotoDocumentEditor

@MainActor
final class PadBatchEditedMarkTests: XCTestCase {
    /// The selection keeps photos that a filter hides or that are on a page
    /// which is not loaded. Their mark was missing until the next start.
    func testABatchMarksAppPhotosThatTheListDoesNotContain() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }

        let documents = PhotoDocumentStore(rootURL: root.appendingPathComponent("Documents", isDirectory: true))
        let service = try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: root.appendingPathComponent("Index")),
            indexedEditStore: documents
        )
        let ownEdits = PhotoAdjustments(saturation: 20)
        var copies: [PhotoDocument] = []
        for (name, edits) in [
            ("Source", PhotoAdjustments(exposure: 1)), ("Shown", .neutral), ("Hidden", .neutral), ("Retouched", ownEdits),
        ] {
            let original = root.appendingPathComponent("\(name).ARW")
            try Data(name.utf8).write(to: original)
            let copy = try await documents.importCopy(of: original, bookmarkData: nil)
            await documents.finalizeCreation(copy)
            try await documents.saveAdjustments(edits, documentID: copy.document.id)
            copies.append(copy.document)
        }
        try await service.refreshAppStorageProjection { [copies] in copies }
        let ids = copies.map { PhotoID($0.id) }

        let library = PadLibraryModel(dependencies: .live(service: service))
        library.start()
        try await waitForPhotos(4, in: library)
        library.updateSearchText("Shown")
        try await waitForPhotos(1, in: library)

        let coordinator = PadBatchAdjustmentCoordinator(
            library: library, libraryService: service, documentStore: documents
        )
        let transaction = await coordinator.syncSettings(
            groups: [.basicTone], sourceID: ids[0], targetIDs: Set(ids.dropFirst())
        )
        XCTAssertEqual(transaction?.results.values.filter { $0 == .success }.count, 3)
        XCTAssertEqual(library.photos.map(\.hasEdits), [true], "in the list")
        let synced = try await editedMarks(of: ids, in: service)
        XCTAssertEqual(synced, [true, true, true, true])

        let summary = await coordinator.undoLastTransaction()
        XCTAssertEqual(summary?.affected, 3)
        XCTAssertEqual(library.photos.map(\.hasEdits), [false], "in the list")
        let undone = try await editedMarks(of: ids, in: service)
        XCTAssertEqual(undone, [true, false, false, true], "The last photo keeps its own edits")

        library.updateSearchText("")
        try await waitForPhotos(4, in: library)
        XCTAssertEqual(Set(library.photos.filter(\.hasEdits).map(\.id)), [ids[0], ids[3]])

        // Hidden only after the batch: the undo has to remove the mark.
        await coordinator.syncSettings(groups: [.basicTone], sourceID: ids[0], targetIDs: Set(ids.dropFirst()))
        XCTAssertEqual(library.photos.filter(\.hasEdits).count, 4)
        library.updateSearchText("Shown")
        try await waitForPhotos(1, in: library)
        await coordinator.undoLastTransaction()
        let undoneOutOfSight = try await editedMarks(of: ids, in: service)
        XCTAssertEqual(undoneOutOfSight, [true, false, false, true])
    }

    /// What every page that is loaded from now on shows.
    private func editedMarks(of ids: [PhotoID], in service: PhotoLibraryService) async throws -> [Bool?] {
        let index = await service.indexStore
        return try ids.map { try index.photo(id: $0)?.hasEdits }
    }

    private func waitForPhotos(_ count: Int, in library: PadLibraryModel) async throws {
        for _ in 0..<500 {
            if library.loadState == .loaded, library.photos.count == count { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("The list has \(library.photos.count) photos, not \(count)")
    }
}
