import Foundation
import XCTest
@testable import EditorCore
@testable import PhotoLibraryCore

@MainActor
final class LibraryUpdaterTests: XCTestCase {
    /// A folder that answers what the test tells it to.
    @MainActor
    private final class Folder {
        let id = LibraryID()
        var changes: [LibraryFolderChange] = []
        var looks = 0
        var scans = 0
        var shown: [LibraryScanResult] = []
        var whenShown: () -> Void = {}
        var existing: Set<PhotoID>?
        var whenAsked: () -> Void = {}
        var result: LibraryScanResult?
        var scanGate: AsyncStream<Void>.Continuation?
        var holdsScan = false

        func updater(pollInterval: Duration? = nil) -> LibraryUpdater {
            let updater = LibraryUpdater(pollInterval: pollInterval, dependencies: .init(
                change: { _ in
                    self.looks += 1
                    return self.changes.isEmpty ? .none : self.changes.removeFirst()
                },
                scan: { _ in
                    self.scans += 1
                    if self.holdsScan {
                        let (stream, continuation) = AsyncStream<Void>.makeStream()
                        self.scanGate = continuation
                        for await _ in stream { break }
                    }
                    return self.result
                },
                existingPhotos: { ids, _ in
                    self.whenAsked()
                    return self.existing ?? ids
                },
                didScan: {
                    self.shown.append($0)
                    self.whenShown()
                }
            ))
            updater.settlingInterval = .milliseconds(10)
            return updater
        }

        func finished(added: [PhotoID] = [], arriving: Int = 0, cancelled: Bool = false) -> LibraryScanResult {
            LibraryScanResult(
                libraryID: id, indexedCount: 0, failedCount: 0, ambiguousCount: 0, movedCount: 0,
                wasCancelled: cancelled, completedAt: Date(), addedPhotoIDs: added, arrivingCount: arriving
            )
        }
    }

    private func wait(_ what: String, until condition: () -> Bool) async throws {
        for _ in 0..<400 where !condition() { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(condition(), what)
    }

    /// Long enough for another look, if one were planned.
    private func pause() async throws { try await Task.sleep(for: .milliseconds(80)) }

    func testAFolderIsScannedOnlyWhenItChanged() async throws {
        let folder = Folder()
        let updater = folder.updater()
        updater.check(folder.id)
        try await wait("the first look") { updater.status[folder.id] == .upToDate }
        XCTAssertEqual(folder.scans, 0)

        let photo = PhotoID()
        folder.changes = [.changed]
        folder.result = folder.finished(added: [photo])
        updater.check(folder.id)
        try await wait("the scan") { updater.status[folder.id] == .updated }
        XCTAssertEqual(folder.scans, 1)
        XCTAssertEqual(folder.shown.count, 1)
        XCTAssertEqual(updater.newPhotos, [folder.id: [photo]])
        try await pause()
        XCTAssertEqual(folder.looks, 2, "Without an interval only a check looks again")
    }

    func testFilesThatAreStillCopiedAreLookedAtAgain() async throws {
        let folder = Folder()
        folder.changes = [.settling, .settling, .changed]
        folder.result = folder.finished(arriving: 1)
        let updater = folder.updater()
        updater.check(folder.id)
        try await wait("the scan and one more look") { folder.scans == 1 && folder.looks >= 4 }
    }

    func testAnUnreachableFolderIsNeverScanned() async throws {
        let folder = Folder()
        folder.changes = [.unavailable]
        let updater = folder.updater()
        updater.check(folder.id)
        try await wait("the look") { folder.looks == 1 }
        try await pause()
        XCTAssertEqual(folder.scans, 0)
        XCTAssertNil(updater.status[folder.id])
    }

    func testAChangeDuringAScanIsNotLost() async throws {
        let folder = Folder()
        folder.changes = [.changed]
        folder.holdsScan = true
        folder.result = folder.finished()
        let updater = folder.updater()
        updater.check(folder.id)
        try await wait("the scan") { folder.scanGate != nil }
        updater.check(folder.id)
        updater.check(folder.id)
        XCTAssertEqual(folder.looks, 1)
        folder.scanGate?.finish()
        try await wait("one more look") { folder.looks == 2 }
        try await pause()
        XCTAssertEqual(folder.looks, 2)
    }

    func testTheUsersScanTakesThePlaceOfAQuietOne() async throws {
        for stops in [true, false] {
            let folder = Folder()
            folder.changes = [.changed]
            folder.holdsScan = true
            folder.result = folder.finished(added: [PhotoID()])
            let updater = folder.updater()
            updater.check(folder.id)
            try await wait("the scan") { folder.scanGate != nil }
            stops ? updater.pause(folder.id) : updater.resume(folder.id)
            XCTAssertNil(updater.status[folder.id])
            try await pause()
            XCTAssertEqual(folder.shown.count, 1, "It was complete, so it counts")
            XCTAssertEqual(updater.newPhotos[folder.id]?.count, 1)
            XCTAssertNil(updater.status[folder.id])
            updater.check(folder.id)
            try await pause()
            XCTAssertEqual(folder.looks, stops ? 1 : 2)
        }
    }

    func testAFolderThatIsRemovedDuringItsScanLeavesNothingBehind() async throws {
        for removesWhileShown in [true, false] {
            let folder = Folder()
            folder.changes = [.changed]
            folder.holdsScan = true
            folder.result = folder.finished(added: [PhotoID()])
            let updater = folder.updater()
            folder.whenShown = { updater.remove(folder.id) }
            updater.check(folder.id)
            try await wait("the scan") { folder.scanGate != nil }
            if !removesWhileShown { updater.remove(folder.id) }
            folder.scanGate?.finish()
            try await pause()
            XCTAssertEqual(folder.shown.count, removesWhileShown ? 1 : 0)
            XCTAssertTrue(updater.status.isEmpty)
            XCTAssertTrue(updater.newPhotos.isEmpty)
        }
    }

    func testNothingRunsWhileInactiveOrPaused() async throws {
        let folder = Folder()
        let updater = folder.updater(pollInterval: .milliseconds(10))
        updater.check(folder.id)
        try await wait("repeated looks") { folder.looks > 2 }
        updater.setActive(false)
        try await pause()
        var looks = folder.looks
        updater.check(folder.id)
        try await pause()
        XCTAssertEqual(folder.looks, looks)

        updater.setActive(true)
        XCTAssertEqual(updater.status[folder.id], .upToDate)
        updater.leave(folder.id)
        XCTAssertNil(updater.status[folder.id], "Not known for a drive that is away")
        updater.check(folder.id)
        try await wait("a look") { updater.status[folder.id] == .upToDate }
        updater.pause(folder.id)
        XCTAssertNil(updater.status[folder.id], "Not known after the user stopped a scan")
        looks = folder.looks
        updater.check(folder.id)
        try await pause()
        XCTAssertEqual(folder.looks, looks)
        updater.resume(folder.id)
        updater.check(folder.id)
        try await wait("looks again") { folder.looks > looks }

        updater.remove(folder.id)
        try await pause()
        looks = folder.looks
        try await pause()
        XCTAssertEqual(folder.looks, looks)
    }

    func testMarksFollowThePhotos() async throws {
        let folder = Folder()
        let updater = folder.updater()
        let first = PhotoID(), second = PhotoID()
        await updater.record(folder.finished(added: [first]))
        await updater.record(folder.finished(added: [second], cancelled: true))
        XCTAssertEqual(updater.newPhotos[folder.id], [first])
        folder.existing = []
        await updater.record(folder.finished(added: [second]))
        XCTAssertEqual(updater.newPhotos[folder.id], [second], "The first photo is gone")
        updater.clearNewPhotos(in: [folder.id])
        XCTAssertTrue(updater.newPhotos.isEmpty)

        // The folder is removed while the older marks are checked.
        await updater.record(folder.finished(added: [first]))
        folder.whenAsked = { updater.remove(folder.id) }
        await updater.record(folder.finished(added: [second]))
        XCTAssertTrue(updater.newPhotos.isEmpty)
    }
}
