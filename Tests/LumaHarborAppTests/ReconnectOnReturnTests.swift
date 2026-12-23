import Foundation
import RawProcessingCore
import XCTest
@testable import LumaHarborApp
@testable import PhotoLibraryCore

/// A drive that is connected after launch opens when the user returns to the app.
@MainActor
final class ReconnectOnReturnTests: AppViewModelTestCase {
    private final class Drive: FolderAccessResolving, @unchecked Sendable {
        private final class Unplugged: FolderAccessHandle {
            let url: URL
            init(url: URL) { self.url = url }
            var isStale: Bool { false }
            var isReachable: Bool { false }
            func stop() {}
        }
        private let lock = NSLock()
        private var connected = false
        func connect() { lock.withLock { connected = true } }

        func resolve(bookmarkData: Data) throws -> any FolderAccessHandle {
            let access = try SystemFolderAccessResolver().resolve(bookmarkData: bookmarkData)
            guard !lock.withLock({ connected }) else { return access }
            defer { access.stop() }
            return Unplugged(url: access.url)
        }
        func grant(url: URL) -> any FolderAccessHandle { SystemFolderAccessResolver().grant(url: url) }
    }

    func testTheOpenLibraryReconnectsAndCanBeEdited() async throws {
        try seedPhotos(["A.ARW"])
        let earlier = try makeServices()
        let library = try await addLibrary(earlier)
        await runScan(earlier, libraryID: library.id)

        let drive = Drive()
        let services = try makeServices(folderAccessResolver: drive)
        try await services.libraryService.restoreLibraries()
        let model = LibraryViewModel()
        await model.attachForTesting(services: services)
        await model.selectForTesting(libraryID: library.id)
        await model.refreshAvailability()
        XCTAssertEqual(model.selectedLibrary?.isOnline, false)

        drive.connect()
        await model.refreshAvailability()
        XCTAssertEqual(model.selectedLibrary?.connectionState, .ready)
        let photo = try XCTUnwrap(model.photos.first)
        try await services.libraryService.saveAdjustments(PhotoAdjustments(exposure: 1), for: photo)
    }

    func testALibraryThatIsNotOpenReconnectsToo() async throws {
        try seedPhotos(["A.ARW"])
        let library = try await addLibrary(try makeServices())
        let drive = Drive()
        let services = try makeServices(folderAccessResolver: drive)
        try await services.libraryService.restoreLibraries()
        let model = LibraryViewModel()
        await model.attachForTesting(services: services)
        drive.connect()
        await model.refreshAvailability()
        XCTAssertEqual(model.libraries.first { $0.id == library.id }?.isOnline, true)
        XCTAssertNil(model.selectedLibraryID)
    }
}
