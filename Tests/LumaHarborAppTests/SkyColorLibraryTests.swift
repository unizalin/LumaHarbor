@testable import AdjustmentUI
import EditorCore
import Localization
import XCTest
import simd
@testable import LumaHarborApp
@testable import LumaHarborStackTrial
@testable import PhotoLibraryCore
@testable import RawProcessingCore

/// How the library opens the window for the sky colours, and what happens with
/// the new file.
@MainActor
final class SkyColorLibraryTests: AppViewModelTestCase {
    private func write(_ name: String, kind: LinearDNG.Kind = .stars) throws {
        let ahead = StarCatalog.direction(ascension: 300, declination: 32), right = simd_normalize(simd_cross(ahead, SIMD3(0, 0, 1)))
        let view = SkyView(width: 480, height: 320, turn: simd_double3x3(rows: [right, simd_cross(ahead, right), ahead]), focal: 266.7, second: 0, fourth: 0)
        let metadata = RawMetadata(pixelWidth: 480, pixelHeight: 320, cameraModel: "ILCE-7M4", focalLengthMillimeters: 20)
        try LinearDNG.write(
            MadeUpSky.stack(view, catalog: .shared, sun: SIMD3(0.8, 1, 1.5)), origin: .init(metadata: metadata, white: SIMD2(0.38, 0.38), baselineExposure: 0),
            frameCount: 12, kind: kind, to: libraryRoot.appendingPathComponent(name)
        )
    }

    private struct Renderer: PreviewRendering {
        func render(_ request: PreviewRequest) async throws -> PreviewImage {
            let context = CGContext(
                data: nil, width: 3, height: 2, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            )
            return PreviewImage(cgImage: try XCTUnwrap(context?.makeImage()), pixelSize: CGSize(width: 3, height: 2))
        }
    }

    private func model(_ services: AppServices? = nil) async throws -> LibraryViewModel {
        try seedPhotos(["DSC0.ARW", "DSC1.ARW"])
        try write("A-stack.dng")
        let services = try services ?? self.services(), library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let model = await makeModel(services: services, libraryID: library.id)
        await waitUntilAppCondition("the photos") { await MainActor.run { model.visiblePhotos.count == 3 } }
        return model
    }

    private func services() throws -> AppServices { try makeServices(previewRenderer: Renderer(), decoder: CoreImageRawDecoder()) }

    private func id(_ name: String, in model: LibraryViewModel) throws -> PhotoID { try XCTUnwrap(model.photos.first { $0.filename == name }?.id) }

    func testOnlyOneSelectedStackHasTheWindow() async throws {
        let model = try await model(), stack = try id("A-stack.dng", in: model), photo = try id("DSC0.ARW", in: model)
        XCTAssertFalse(model.canAdjustSkyColors)
        model.presentSkyColors()
        XCTAssertNil(model.skyColor)
        model.toggleMultiSelect(photo)
        XCTAssertFalse(model.canAdjustSkyColors, "Not a stack")
        model.toggleMultiSelect(stack)
        XCTAssertFalse(model.canAdjustSkyColors, "Two photos")
        model.toggleMultiSelect(photo)
        XCTAssertTrue(model.canAdjustSkyColors)
        model.presentSkyColors()
        XCTAssertEqual(model.skyColor?.url.lastPathComponent, "A-stack.dng")
        XCTAssertTrue(model.isReviewingPhotos, "No other window opens over it")
        XCTAssertFalse(model.canAdjustSkyColors)
        XCTAssertTrue(model.isStackingStars, "Quitting waits for it")
        model.endSkyColors()
        XCTAssertNil(model.skyColor)
        await model.stopStarStacks()
        await waitUntilAppCondition("the end") { await MainActor.run { !model.isStackingStars } }
        XCTAssertEqual(model.selectedPhotoIDs, [stack], "The selection stays")
    }

    func testTheNewPhotoOpensWithItsBrightness() async throws {
        let model = try await model()
        model.toggleMultiSelect(try id("A-stack.dng", in: model))
        model.presentSkyColors()
        let session = try XCTUnwrap(model.skyColor)
        await session.open()
        XCTAssertEqual(session.phase, .ready)
        session.save()
        await waitUntilAppCondition("the new file", timeout: 60) { await MainActor.run { model.skyColor == nil } }
        guard case .finished(let url) = session.phase else { return XCTFail("\(session.phase)") }
        XCTAssertEqual(url.lastPathComponent, "A" + L10n.t("-sky") + ".dng")
        await waitUntilAppCondition("the photo in the editor", timeout: 30) {
            await MainActor.run { model.editor.photo?.filename == url.lastPathComponent }
        }
        XCTAssertGreaterThan(model.editor.adjustments.exposure, 0)
        XCTAssertFalse(model.editor.adjustments.isNeutral)
        XCTAssertNil(model.alert)
        XCTAssertEqual(model.photos.first { $0.filename == "A-stack.dng" }?.metadata.stackedPhotoCount, 12)
        // It is a stack, too, and its window says what to do instead.
        XCTAssertTrue(model.canAdjustSkyColors)
    }

    func testTheNewPhotoGetsItsBrightnessAlsoInAFolderThatTheUserLeft() async throws {
        let services = try services(), service = services.libraryService
        let elsewhere = supportDirectory.appendingPathComponent("Other")
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        let other = try await service.addLibrary(at: elsewhere, displayName: "Other")
        let model = try await model(services), first = try XCTUnwrap(model.selectedLibraryID)
        XCTAssertNotEqual(first, other.id)
        XCTAssertTrue(model.libraries.contains { $0.id == other.id })
        model.toggleMultiSelect(try id("A-stack.dng", in: model))
        model.presentSkyColors()
        let session = try XCTUnwrap(model.skyColor)
        await session.open()
        let finish = session.didFinish
        session.didFinish = {
            finish($0, $1)
            model.requestSelectLibrary(other.id)
        }
        session.save()
        let name = "A" + L10n.t("-sky") + ".dng"
        await waitUntilAppCondition("the brightness", timeout: 60) {
            let photos = (try? await service.photos(inLibrary: first)) ?? []
            return photos.first { $0.filename == name }?.hasEdits == true
        }
        let photos = try await service.photos(inLibrary: first), new = try XCTUnwrap(photos.first { $0.filename == name })
        let edits = try await service.readAdjustments(for: new)
        XCTAssertGreaterThan(edits.exposure, 0)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(model.selectedLibraryID, other.id, "The user stays where they are")
        XCTAssertNil(model.selectedPhotoID)
        XCTAssertNil(model.alert)
    }

    /// Starts on one folder and saves into another one, as after a stack.
    func testTheNewPhotoOpensAlsoWhenAnotherFolderIsOnScreen() async throws {
        let services = try services(), elsewhere = supportDirectory.appendingPathComponent("Other")
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        let other = try await services.libraryService.addLibrary(at: elsewhere, displayName: "Other")
        let model = try await model(services), first = try XCTUnwrap(model.selectedLibraryID)
        model.toggleMultiSelect(try id("A-stack.dng", in: model))
        model.presentSkyColors()
        let session = try XCTUnwrap(model.skyColor)
        model.requestSelectLibrary(other.id)
        await waitUntilAppCondition("the other folder") { await MainActor.run { model.selectedLibraryID == other.id } }
        await session.open()
        session.save()
        let name = "A" + L10n.t("-sky") + ".dng"
        await waitUntilAppCondition("the photo in the editor", timeout: 60) { await MainActor.run { model.editor.photo?.filename == name } }
        XCTAssertEqual(model.selectedLibraryID, first)
        XCTAssertGreaterThan(model.editor.adjustments.exposure, 0)
        XCTAssertNil(model.alert)
    }

    /// Holds back what is written for the photos with these names, so that
    /// the order does not depend on the speed of the computer.
    private actor Held {
        private var names: Set<String>
        private var waiting: [(name: String, goOn: CheckedContinuation<Void, Never>)] = []
        /// Cannot be written at all.
        private var failing: Set<String>

        init(_ names: String..., failing: Set<String> = []) {
            self.names = Set(names)
            self.failing = failing
        }

        func repair() { failing = [] }

        func pass(_ name: String) async throws {
            if failing.contains(name) { throw CocoaError(.fileWriteNoPermission) }
            guard names.contains(name) else { return }
            await withCheckedContinuation { waiting.append((name, $0)) }
        }

        func isHolding(_ name: String) -> Bool { waiting.contains { $0.name == name } }

        func release(_ name: String) {
            names.remove(name)
            for one in waiting where one.name == name { one.goOn.resume() }
            waiting.removeAll { $0.name == name }
        }
    }

    /// A library with the stack, and what the window does when it has saved.
    private func saving(_ held: Held, stackIsOpen: Bool = false) async throws -> (LibraryViewModel, AppServices, other: LibraryID, save: (String, Double) throws -> Void) {
        let services = try makeServices(willSaveAdjustments: { try await held.pass($0.filename) }, previewRenderer: Renderer(), decoder: CoreImageRawDecoder())
        let elsewhere = supportDirectory.appendingPathComponent("Other")
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try Data(repeating: 0x31, count: 256).write(to: elsewhere.appendingPathComponent("DSC9.ARW"))
        let other = try await services.libraryService.addLibrary(at: elsewhere, displayName: "Other")
        await runScan(services, libraryID: other.id)
        let model = try await model(services), stack = libraryRoot.appendingPathComponent("A-stack.dng")
        if stackIsOpen {
            model.requestSelectPhoto(try id("A-stack.dng", in: model))
            await waitUntilAppCondition("the stack in the editor") { await MainActor.run { model.editor.photo?.filename == "A-stack.dng" } }
        } else {
            model.toggleMultiSelect(try id("A-stack.dng", in: model))
        }
        model.presentSkyColors()
        let finish = try XCTUnwrap(model.skyColor).didFinish
        return (model, services, other.id, { name, exposure in
            let url = stack.deletingLastPathComponent().appendingPathComponent(name)
            try FileManager.default.copyItem(at: stack, to: url)
            var bright = PhotoAdjustments.neutral
            bright.exposure = exposure
            finish(url, bright)
        })
    }

    /// After this a new photo that opens by itself was asked for.
    private func wouldHaveAsked(_ model: LibraryViewModel) async {
        await model.brightening?.value
        await model.newPhotoOpening?.value
    }

    private func hold(_ held: Held, _ name: String) async { await waitUntilAppCondition("\(name) is being written", timeout: 30) { await held.isHolding(name) } }

    private func exposure(_ name: String, _ services: AppServices) async throws -> Double? {
        for library in await services.libraryService.knownLibraries() {
            if let photo = try await services.libraryService.photos(inLibrary: library.id).first(where: { $0.filename == name }) {
                return try await services.libraryService.readAdjustments(for: photo).exposure
            }
        }
        return nil
    }

    func testTwoNewPhotosBothGetTheirBrightness() async throws {
        let held = Held("One.dng"), (model, services, _, save) = try await saving(held)
        try save("One.dng", 1)
        await hold(held, "One.dng")
        let first = model.newPhotoOpening
        try save("Two.dng", 2)
        await waitUntilAppCondition("the second one was found", timeout: 30) { await MainActor.run { model.newPhotoOpening != first } }
        await held.release("One.dng")
        await waitUntilAppCondition("the last one in the editor", timeout: 30) { await MainActor.run { model.editor.photo?.filename == "Two.dng" } }
        XCTAssertEqual(model.editor.adjustments.exposure, 2)
        let one = try await exposure("One.dng", services)
        XCTAssertEqual(one, 1)
        XCTAssertNil(model.alert)
    }

    func testTheNewPhotoDoesNotReplaceThePhotoThatWasChosenBeforeItWasFound() async throws { try await chooseAPhoto(isFound: false) }

    func testTheNewPhotoDoesNotReplaceThePhotoThatWasChosenWhileItWasWritten() async throws { try await chooseAPhoto(isFound: true) }

    private func chooseAPhoto(isFound: Bool) async throws {
        let held = Held("New.dng"), (model, services, _, save) = try await saving(held), chosen = try id("DSC0.ARW", in: model)
        try save("New.dng", 1)
        if isFound { await hold(held, "New.dng") }
        model.requestSelectPhoto(chosen)
        await hold(held, "New.dng")
        await waitUntilAppCondition("the photo that was chosen") { await MainActor.run { model.editor.photo?.id == chosen } }
        await held.release("New.dng")
        await wouldHaveAsked(model)
        await model.applyingSelections?.value
        XCTAssertEqual(model.selectedPhotoID, chosen)
        XCTAssertEqual(model.editor.photo?.id, chosen)
        let value = try await exposure("New.dng", services)
        XCTAssertEqual(value, 1)
        XCTAssertNil(model.alert)
    }

    /// The edits of the open photo are still being written when the user has
    /// already gone to another folder.
    func testTheNewPhotoDoesNotOpenInAnotherFolder() async throws {
        let held = Held("New.dng", "A-stack.dng"), (model, services, other, save) = try await saving(held, stackIsOpen: true)
        try save("New.dng", 1)
        await hold(held, "New.dng")
        model.editor.setAdjustment(.exposure, to: 1)
        model.requestSelectLibrary(other)
        await hold(held, "A-stack.dng")
        await held.release("New.dng")
        await wouldHaveAsked(model)
        XCTAssertNotEqual(model.selectedLibraryID, other, "The edits are not written yet")
        await held.release("A-stack.dng")
        await model.applyingSelections?.value
        XCTAssertEqual(model.selectedLibraryID, other)
        XCTAssertNil(model.selectedPhotoID)
        let values = [try await exposure("New.dng", services), try await exposure("A-stack.dng", services)]
        XCTAssertEqual(values, [1, 1])
        XCTAssertNil(model.alert)
    }

    func testTheNewPhotoDoesNotOpenWhenItsFolderWasRemoved() async throws {
        let held = Held("New.dng"), (model, _, other, save) = try await saving(held), first = try XCTUnwrap(model.selectedLibraryID)
        try save("New.dng", 1)
        await hold(held, "New.dng")
        await model.removeLibrary(first)
        XCTAssertEqual(model.selectedLibraryID, other)
        await held.release("New.dng")
        await wouldHaveAsked(model)
        await model.applyingSelections?.value
        XCTAssertNil(model.selectedPhotoID)
        XCTAssertNil(model.alert, "Nobody asks for it any more")
    }

    /// Its last edits are still being written.
    func testTheNewPhotoDoesNotOpenWhileItsFolderIsBeingRemoved() async throws {
        let held = Held("New.dng", "A-stack.dng"), (model, _, other, save) = try await saving(held, stackIsOpen: true), first = try XCTUnwrap(model.selectedLibraryID)
        try save("New.dng", 1)
        await hold(held, "New.dng")
        model.editor.setAdjustment(.exposure, to: 1)
        let asked = model.applyingSelections, removing = Task { await model.removeLibrary(first) }
        await hold(held, "A-stack.dng")
        await held.release("New.dng")
        await wouldHaveAsked(model)
        XCTAssertEqual(model.applyingSelections, asked, "It does not even ask")
        await held.release("A-stack.dng")
        await removing.value
        await model.applyingSelections?.value
        XCTAssertEqual(model.selectedLibraryID, other)
        XCTAssertNil(model.selectedPhotoID)
        XCTAssertNil(model.alert)
    }

    /// It was saved while the app was already going to another folder.
    func testANewPhotoOfTheOldFolderIsNotChosenInTheNewOne() async throws {
        let held = Held("New.dng", "A-stack.dng"), (model, _, other, save) = try await saving(held, stackIsOpen: true)
        model.editor.setAdjustment(.exposure, to: 1)
        model.requestSelectLibrary(other)
        await hold(held, "A-stack.dng")
        try save("New.dng", 1)
        await hold(held, "New.dng")
        await held.release("A-stack.dng")
        await model.applyingSelections?.value
        XCTAssertEqual(model.selectedLibraryID, other)
        await held.release("New.dng")
        await wouldHaveAsked(model)
        await model.applyingSelections?.value
        XCTAssertNil(model.selectedPhotoID)
        XCTAssertNil(model.alert)
    }

    /// The edits in the other folder cannot be written, so the user stays
    /// there. Much later the new photo does not open by surprise.
    func testTheNewPhotoIsForgottenWhenTheUserHasToStay() async throws {
        let held = Held(failing: ["DSC9.ARW"]), (model, services, other, save) = try await saving(held), first = try XCTUnwrap(model.selectedLibraryID)
        model.requestSelectLibrary(other)
        await waitUntilAppCondition("the other folder") { await MainActor.run { model.photos.map(\.filename) == ["DSC9.ARW"] } }
        model.requestSelectPhoto(try id("DSC9.ARW", in: model))
        await waitUntilAppCondition("its photo") { await MainActor.run { model.editor.photo?.filename == "DSC9.ARW" } }
        model.editor.setAdjustment(.exposure, to: 1)
        try save("New.dng", 1)
        await model.applyingSelections?.value
        XCTAssertEqual(model.selectedLibraryID, other)
        for _ in 0..<600 {
            if try await exposure("New.dng", services) == 1 { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        await held.repair()
        await model.removeLibrary(other)
        XCTAssertEqual(model.selectedLibraryID, first)
        await waitUntilAppCondition("the new photo in the grid", timeout: 30) { await MainActor.run { model.photos.contains { $0.filename == "New.dng" } } }
        await wouldHaveAsked(model)
        await model.applyingSelections?.value
        XCTAssertNil(model.selectedPhotoID)
    }

    /// The stack works in the background while the window is open.
    func testAStackThatFinishesDoesNotReplaceTheNewPhoto() async throws {
        let held = Held(), services = try makeServices(willSaveAdjustments: { try await held.pass($0.filename) }, previewRenderer: Renderer(), decoder: CoreImageRawDecoder())
        let model = try await model(services)
        for name in ["DSC0.ARW", "DSC1.ARW", "A-stack.dng"] { model.toggleMultiSelect(try id(name, in: model)) }
        model.presentStarStack()
        let stackIsReady = try XCTUnwrap(model.starStack).didFinish
        model.isShowingStarStack = false
        model.clearSelection()
        model.toggleMultiSelect(try id("A-stack.dng", in: model))
        model.presentSkyColors()
        let isSaved = try XCTUnwrap(model.skyColor).didFinish, stack = libraryRoot.appendingPathComponent("A-stack.dng")
        let new = libraryRoot.appendingPathComponent("New.dng"), other = libraryRoot.appendingPathComponent("Other.dng")
        for url in [new, other] { try FileManager.default.copyItem(at: stack, to: url) }
        var bright = PhotoAdjustments.neutral
        bright.exposure = 1
        isSaved(new, bright)
        stackIsReady(StarStackOutcome(url: other, frameCount: 3))
        await waitUntilAppCondition("the new photo in the editor", timeout: 30) { await MainActor.run { model.editor.photo?.filename == "New.dng" } }
        XCTAssertEqual(model.editor.adjustments.exposure, 1)
    }

    /// The photos of the old folder can still be clicked until the edits are
    /// written.
    func testAPhotoOfTheOldFolderIsNotChosenInTheNewOne() async throws {
        let held = Held("A-stack.dng"), (model, _, other, _) = try await saving(held, stackIsOpen: true), late = try id("DSC0.ARW", in: model)
        model.endSkyColors()
        model.editor.setAdjustment(.exposure, to: 1)
        model.requestSelectLibrary(other)
        await hold(held, "A-stack.dng")
        model.requestSelectPhoto(late)
        await held.release("A-stack.dng")
        await model.applyingSelections?.value
        XCTAssertEqual(model.selectedLibraryID, other)
        XCTAssertNil(model.selectedPhotoID)
        XCTAssertNil(model.alert)
    }

    func testEveryStepOfTheWindowHasAWayOut() async throws {
        let model = try await model()
        model.toggleMultiSelect(try id("A-stack.dng", in: model))
        model.presentSkyColors()
        let session = try XCTUnwrap(model.skyColor)
        var closed = 0
        let window = SkyColorWindow(session: session) { closed += 1 }
        XCTAssertNil(window.main, "Nothing to save while it reads")
        XCTAssertEqual(window.leave.title, L10n.t("Cancel"))
        window.leave.run()
        XCTAssertEqual(closed, 1)
        await session.open()
        XCTAssertEqual(session.phase, .ready)
        XCTAssertEqual(window.main?.title, L10n.t("Save and Start Editing"))
        XCTAssertEqual(window.main?.isEnabled, true)
        window.main?.run()
        XCTAssertEqual(session.phase, .saving)
        XCTAssertEqual(window.main?.isEnabled, false)
        window.leave.run()
        XCTAssertEqual(session.phase, .ready, "Cancelling goes back to the choices")
        XCTAssertEqual(closed, 1)
        window.leave.run()
        XCTAssertEqual(closed, 2)
        await session.closeAndWait()

        let nothing = SkyColorSession(url: libraryRoot.appendingPathComponent("DSC0.ARW"), renderer: Renderer())
        await nothing.open()
        let failed = SkyColorWindow(session: nothing) { closed += 1 }
        XCTAssertEqual(failed.leave.title, L10n.t("Close"))
        XCTAssertNil(failed.main)
        failed.leave.run()
        XCTAssertEqual(closed, 3)
    }

    func testTheMapStaysOnThePhotoWhenTheUserZooms() {
        var viewport = CanvasViewportState(scale: 1, offset: .zero, mode: .fit)
        let frame = CGRect(x: 20, y: 40, width: 600, height: 400), size = CGSize(width: 640, height: 480)
        XCTAssertEqual(EditorView.zoomed(frame, viewport, in: size), frame)
        (viewport.scale, viewport.offset) = (2, CGSize(width: 30, height: -10))
        // As `scaleEffect` around the middle, then `offset`.
        XCTAssertEqual(EditorView.zoomed(frame, viewport, in: size), CGRect(x: -250, y: -170, width: 1200, height: 800))
    }

    func testTheMapChangesNeitherTheEditsNorTheExport() async throws {
        let model = try await model(), id = try id("A-stack.dng", in: model)
        model.requestSelectPhoto(id)
        await waitUntilAppCondition("the editor") { await MainActor.run { model.editor.photo?.id == id } }
        model.editor.setAdjustment(.exposure, to: 1.5)
        let photo = try XCTUnwrap(model.editor.photo), url = libraryRoot.appendingPathComponent("A-stack.dng")
        func export(_ name: String) async throws -> Data {
            let folder = libraryRoot.deletingLastPathComponent().appendingPathComponent(name)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var options = MacExportOptions.default
            options.format = .tiff
            model.export(photo: photo, to: folder, options: options)
            await waitUntilAppCondition("the export", timeout: 30) { await MainActor.run { model.exportState?.isFinished == true } }
            return try Data(contentsOf: URL(fileURLWithPath: XCTUnwrap(model.exportState?.resultPath)))
        }
        let edits = model.editor.adjustments, without = try await export("off")
        model.skyMap.use(url, isStack: true)
        model.skyMap.isOn = true
        await waitUntilAppCondition("the map", timeout: 60) {
            await MainActor.run { if case .shown = model.skyMap.status { return true } else { return false } }
        }
        XCTAssertEqual(model.editor.adjustments, edits)
        let with = try await export("on")
        XCTAssertEqual(with, without)
        XCTAssertGreaterThan(with.count, 480 * 320 * 3)
    }
}
