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
