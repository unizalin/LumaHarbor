import AppKit
import XCTest
@testable import EditorCore
@testable import LumaHarborApp
import PhotoLibraryCore
import RawProcessingCore

private struct TerminationPreviewRenderer: PreviewRendering {
    func render(_ request: PreviewRequest) async throws -> PreviewImage {
        throw CancellationError()
    }
}

private actor TerminationSaveLog {
    private(set) var exposures: [Double] = []
    private var failsNextSaves: Bool

    init(fails: Bool) { failsNextSaves = fails }

    func save(_ adjustments: PhotoAdjustments) throws {
        guard !failsNextSaves else {
            throw LibraryError.sidecar(.notWritable(path: "/Volumes/SSD"))
        }
        exposures.append(adjustments.exposure)
    }
}

/// Quitting inside the autosave debounce must not drop the last edit.
@MainActor
final class LumaHarborAppDelegateTerminationTests: XCTestCase {
    private func makeModel(log: TerminationSaveLog, isReadOnly: Bool = false) -> LibraryViewModel {
        let model = LibraryViewModel()
        let renderer = TerminationPreviewRenderer()
        model.editor.attach(dependencies: EditorDependencies(
            previewScheduler: PreviewScheduler(renderer: renderer),
            previewRenderer: renderer,
            loadAdjustments: { _ in .neutral },
            saveAdjustments: { adjustments, _ in try await log.save(adjustments) }
        ))
        model.editor.open(
            photo: PhotoAsset(
                id: PhotoID(), libraryID: LibraryID(), relativePath: "fixture.ARW",
                fingerprint: FileFingerprint(fileSize: 4, edgeDigest: "fixture"), status: .ready
            ),
            sourceURL: URL(fileURLWithPath: "/fixture.ARW"),
            adjustments: .neutral,
            isReadOnly: isReadOnly
        )
        return model
    }

    /// Asks the delegate to quit and returns its immediate answer plus the
    /// deferred reply, if it asked AppKit to wait.
    private func requestQuit(
        _ delegate: LumaHarborAppDelegate
    ) async -> (NSApplication.TerminateReply, Bool?) {
        let replied = expectation(description: "deferred termination reply")
        var deferred: Bool?
        delegate.replyToTermination = { shouldQuit in
            deferred = shouldQuit
            replied.fulfill()
        }
        let answer = delegate.applicationShouldTerminate(NSApplication.shared)
        if answer != .terminateLater { replied.fulfill() }
        await fulfillment(of: [replied], timeout: 5)
        return (answer, deferred)
    }

    func testQuitWithoutPendingEditsIsImmediate() async {
        let log = TerminationSaveLog(fails: false)
        let model = makeModel(log: log)
        let delegate = LumaHarborAppDelegate()
        delegate.model = model

        let (answer, _) = await requestQuit(delegate)

        XCTAssertEqual(answer, .terminateNow)
        let saved = await log.exposures
        XCTAssertEqual(saved, [])
    }

    func testQuitWritesTheEditStillWaitingForAutosave() async {
        let log = TerminationSaveLog(fails: false)
        let model = makeModel(log: log)
        let delegate = LumaHarborAppDelegate()
        delegate.model = model
        delegate.confirmQuitWithUnsavedEdits = { _ in
            XCTFail("A successful save must not ask anything")
            return false
        }
        model.editor.setAdjustment(.exposure, to: 0.7)

        let (answer, deferred) = await requestQuit(delegate)

        XCTAssertEqual(answer, .terminateLater)
        XCTAssertEqual(deferred, true)
        let saved = await log.exposures
        XCTAssertEqual(saved, [0.7])
        XCTAssertFalse(model.editor.saveState.isDirty)
    }

    func testFailedSaveKeepsTheAppOpenWhenTheUserCancels() async {
        let model = makeModel(log: TerminationSaveLog(fails: true))
        let delegate = LumaHarborAppDelegate()
        delegate.model = model
        var shown: EditorAlert?
        delegate.confirmQuitWithUnsavedEdits = { shown = $0; return false }
        model.editor.setAdjustment(.exposure, to: 0.7)

        let (answer, deferred) = await requestQuit(delegate)

        XCTAssertEqual(answer, .terminateLater)
        XCTAssertEqual(deferred, false)
        XCTAssertNotNil(shown)
        XCTAssertNil(model.editor.alert, "The same failure must not be shown twice")
        XCTAssertEqual(model.editor.adjustments.exposure, 0.7)
        XCTAssertTrue(model.editor.saveState.isDirty)
    }

    func testReadOnlyLibraryCanStillQuitOnceTheUserAccepts() async {
        let model = makeModel(log: TerminationSaveLog(fails: false), isReadOnly: true)
        let delegate = LumaHarborAppDelegate()
        delegate.model = model
        var askCount = 0
        delegate.confirmQuitWithUnsavedEdits = { _ in askCount += 1; return true }
        model.editor.setAdjustment(.exposure, to: 0.7)

        let (answer, deferred) = await requestQuit(delegate)

        XCTAssertEqual(answer, .terminateLater)
        XCTAssertEqual(deferred, true)
        XCTAssertEqual(askCount, 1)
    }

    func testRepeatedQuitRequestsShareOneSaveAndOneReply() async {
        let log = TerminationSaveLog(fails: false)
        let model = makeModel(log: log)
        let delegate = LumaHarborAppDelegate()
        delegate.model = model
        let replied = expectation(description: "one reply")
        replied.assertForOverFulfill = true
        delegate.replyToTermination = { _ in replied.fulfill() }
        model.editor.setAdjustment(.exposure, to: 0.7)

        XCTAssertEqual(delegate.applicationShouldTerminate(NSApplication.shared), .terminateLater)
        XCTAssertEqual(delegate.applicationShouldTerminate(NSApplication.shared), .terminateLater)

        await fulfillment(of: [replied], timeout: 5)
        let saved = await log.exposures
        XCTAssertEqual(saved, [0.7])
    }
}
