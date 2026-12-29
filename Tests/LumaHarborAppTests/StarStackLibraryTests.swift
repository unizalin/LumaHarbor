import EditorCore
import XCTest
import simd
@testable import AdjustmentUI
@testable import LumaHarborApp
@testable import LumaHarborStackTrial
@testable import PhotoLibraryCore
@testable import RawProcessingCore

/// How the library opens the stacking window and what happens with the finished file.
@MainActor
final class StarStackLibraryTests: AppViewModelTestCase {
    /// The photos of the test library are no real ones, so the night is drawn.
    private struct Reader: StackFrameReading {
        static let scene = NightScene(width: 480, height: 320, frames: 4, seconds: 90, starCount: 1100, lines: [])

        func metadata(of url: URL) throws -> RawMetadata {
            RawMetadata(pixelWidth: Self.scene.width, pixelHeight: Self.scene.height, cameraModel: "ILCE-7M4", isoSpeed: 3200)
        }
        func isStacked(_ url: URL) -> Bool { false }
        func frame(at url: URL, halfSize: Bool) throws -> StackImage {
            let image = Self.scene.render(Int(url.deletingPathExtension().lastPathComponent.dropFirst(3))!)
            return halfSize ? image.shrunk(by: 2) : image
        }
        func origin(of url: URL) throws -> LinearDNG.Origin {
            LinearDNG.Origin(metadata: try metadata(of: url), white: SIMD2(0.38, 0.38), baselineExposure: 0.4)
        }
        func sky(in url: URL) async throws -> StackPlane? { nil }
    }

    private func model() async throws -> LibraryViewModel {
        try seedPhotos((0..<4).map { "DSC\($0).ARW" })
        let services = try makeServices()
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let model = await makeModel(services: services, libraryID: library.id)
        model.starStacker = StarStacker(reader: Reader())
        await waitUntilAppCondition("the photos") { await MainActor.run { model.visiblePhotos.count == 4 } }
        return model
    }

    private func select(_ count: Int, in model: LibraryViewModel) {
        for photo in model.visiblePhotos.prefix(count) { model.toggleMultiSelect(photo.id) }
    }

    /// Opens the window, waits for the choices and presses the button.
    private func stack(_ model: LibraryViewModel) async throws -> StarStackSession {
        model.presentStarStack()
        let session = try XCTUnwrap(model.starStack)
        await session.analyse()
        XCTAssertEqual(session.phase, .ready)
        XCTAssertTrue(session.canStart)
        session.start()
        return session
    }

    private func finish(_ session: StarStackSession) async throws -> StarStackOutcome {
        await waitUntilAppCondition("the finished stack", timeout: 60) {
            await MainActor.run { if case .finished = session.phase { true } else { false } }
        }
        guard case .finished(let outcome) = session.phase else { throw CancellationError() }
        return outcome
    }

    func testThreeSelectedPhotosCanBeStacked() async throws {
        let model = try await model()
        select(2, in: model)
        XCTAssertFalse(model.canStackStars)
        model.presentStarStack()
        XCTAssertNil(model.starStack)

        model.toggleMultiSelect(model.visiblePhotos[2].id)
        XCTAssertTrue(model.canStackStars)
        model.presentStarStack()
        XCTAssertEqual(model.starStack?.items.count, 3)
        XCTAssertTrue(model.isShowingStarStack)
        XCTAssertTrue(model.isReviewingPhotos, "No other window opens over it")

        model.endStarStack()
        XCTAssertNil(model.starStack)
        XCTAssertFalse(model.isReviewingPhotos)
        XCTAssertEqual(model.selectedPhotoIDs.count, 3, "The selection stays")
    }

    func testTheFinishedStackIsSelectedAndCanBeOpened() async throws {
        let model = try await model()
        select(4, in: model)
        let session = try await stack(model), outcome = try await finish(session)

        XCTAssertFalse(model.isShowingStarStack)
        XCTAssertEqual(outcome.url.deletingLastPathComponent().standardizedFileURL, libraryRoot.standardizedFileURL)
        await waitUntilAppCondition("the stack in the grid", timeout: 15) { await MainActor.run { model.visiblePhotos.count == 5 } }
        let photo = try XCTUnwrap(model.photos.first { $0.filename == outcome.url.lastPathComponent })
        await waitUntilAppCondition("the stack to be selected") { await MainActor.run { model.selectedPhotoIDs == [photo.id] } }
        XCTAssertNil(model.selectedPhotoID, "It is not opened on its own")

        XCTAssertTrue(model.isStarStackInLibrary)
        model.openStarStack()
        XCTAssertNil(model.starStack)
        await waitUntilAppCondition("the stack to open") { await MainActor.run { model.selectedPhotoID == photo.id } }
    }

    /// Quitting right after Cancel once could leave the hidden file behind.
    func testQuittingWaitsForAStackThatWasCancelled() async throws {
        let model = try await model()
        select(4, in: model)
        let session = try await stack(model)
        XCTAssertTrue(model.isStackingStars)
        model.endStarStack()
        XCTAssertNil(model.starStack)
        XCTAssertTrue(model.isStackingStars, "It has not ended yet")
        await model.stopStarStacks()
        XCTAssertNotEqual(session.phase, .ready)
        await waitUntilAppCondition("the end") { await MainActor.run { !model.isStackingStars } }
        let files = try FileManager.default.contentsOfDirectory(atPath: libraryRoot.path)
        XCTAssertEqual(files.filter { $0.hasSuffix(".tmp") || $0.hasSuffix(".dng") }, [])
    }

    func testAStackInAnotherLibraryAppearsThere() async throws {
        try seedPhotos((0..<4).map { "DSC\($0).ARW" })
        let services = try makeServices(), library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let root = libraryRoot.deletingLastPathComponent().appendingPathComponent("Nights-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let nights = try await services.libraryService.addLibrary(at: root, displayName: "Nights")
        let model = await makeModel(services: services, libraryID: library.id)
        model.starStacker = StarStacker(reader: Reader())
        await waitUntilAppCondition("the photos") { await MainActor.run { model.visiblePhotos.count == 4 } }
        select(4, in: model)
        model.presentStarStack()
        let session = try XCTUnwrap(model.starStack)
        await session.analyse()
        session.useFolder(root)
        session.start()
        let outcome = try await finish(session)

        XCTAssertEqual(outcome.url.deletingLastPathComponent().resolvingSymlinksInPath().path, root.resolvingSymlinksInPath().path)
        XCTAssertTrue(model.isStarStackInLibrary)
        await waitUntilAppCondition("the stack in the other library", timeout: 15) {
            (try? await services.libraryService.photos(inLibrary: nights.id))?.count == 1
        }
    }

    /// Escape and Return run the action that a button had at first. Escape once
    /// closed the window during the work instead of going back to the choices.
    func testEscapeAndReturnFollowTheCurrentStep() async throws {
        let model = try await model()
        select(4, in: model)
        model.presentStarStack()
        let session = try XCTUnwrap(model.starStack)
        await session.analyse()
        XCTAssertTrue(session.canStart)
        var cancelled = 0, hidden = 0
        let window = StarStackWindow(
            session: session, loadThumbnail: { _ in nil }, chooseFolder: {}, hide: { hidden += 1 }, cancel: { cancelled += 1 }
        )
        let escape = window.leave, enter = try XCTUnwrap(window.main)

        enter.run()
        XCTAssertEqual(session.phase, .stacking)
        enter.run()
        XCTAssertEqual(hidden, 1)
        escape.run()
        XCTAssertEqual(cancelled, 0, "The window stays")
        XCTAssertEqual(window.main?.isEnabled, false, "There is nothing left to continue")
        await waitUntilAppCondition("the choices") { await MainActor.run { session.phase == .ready } }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: libraryRoot.path).filter { $0.hasSuffix(".dng") }, [])
        escape.run()
        XCTAssertEqual(cancelled, 1)
    }

    func testAnotherSelectionMadeMeanwhileStays() async throws {
        let model = try await model()
        select(4, in: model)
        let session = try await stack(model)
        model.isShowingStarStack = false
        model.toggleMultiSelect(model.visiblePhotos[0].id)
        let selection = model.selectedPhotoIDs
        _ = try await finish(session)

        await waitUntilAppCondition("the stack in the grid", timeout: 15) { await MainActor.run { model.visiblePhotos.count == 5 } }
        XCTAssertEqual(model.selectedPhotoIDs, selection)
    }
}
