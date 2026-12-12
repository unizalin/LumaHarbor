import AdjustmentUI
import Foundation
import Localization
import XCTest
@testable import LumaHarborApp
@testable import PhotoLibraryCore
@testable import RawProcessingCore

/// Phase 2.2, end to end through `LibraryViewModel` (spec §6.2: "複製調整" /
/// "貼上調整" / "同步到所選照片"). `EditorSession.pasteAdjustments`'s own
/// field-scoping/undo contract is covered by `EditorSessionPasteAdjustmentsTests`
/// in `EditorCoreTests`; `BatchAdjustmentSyncService.syncPatch`'s own
/// fault-tolerance/undo contract is covered by `BatchAdjustmentSyncServiceTests`
/// in `PhotoLibraryCoreTests`. This file only proves the wiring: the
/// clipboard toggles, the copy/paste/sync entry points, and the selection
/// snapshot/summary/compound-undo behavior driven through the real
/// `LibraryViewModel`/`EditorSession` the way the Mac UI would.
@MainActor
final class AdjustmentClipboardWorkflowTests: AppViewModelTestCase {
    private actor AdjustmentStore {
        private var values: [PhotoID: PhotoAdjustments] = [:]
        private var failingIDs: Set<PhotoID> = []
        func set(_ id: PhotoID, _ value: PhotoAdjustments) { values[id] = value }
        func get(_ id: PhotoID) -> PhotoAdjustments { values[id] ?? .neutral }
        func markFailing(_ id: PhotoID) { failingIDs.insert(id) }
        func load(_ id: PhotoID) throws -> PhotoAdjustments {
            if failingIDs.contains(id) { throw StoreError.loadFailed }
            return values[id] ?? .neutral
        }
    }

    private enum StoreError: Error { case loadFailed }

    // MARK: - Copy: global by default, Geometry/Local Adjustments opt-in only

    func testCopyAdjustmentsDefaultsToGlobalOnlyExcludingGeometryAndLocalAdjustments() async throws {
        try seedPhotos(["DSC0001.ARW"])
        let store = AdjustmentStore()
        let services = try makeServices(
            loadAdjustments: { photo in await store.get(photo.id) },
            saveAdjustments: { adjustments, photo in await store.set(photo.id, adjustments) }
        )
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let model = await makeModel(services: services, libraryID: library.id)
        let photo = try XCTUnwrap(model.photos.first)

        model.requestSelectPhoto(photo.id)
        await waitUntilAppCondition("the photo to open") {
            await MainActor.run { model.editor.photo?.id == photo.id }
        }
        model.editor.setAdjustment(.exposure, to: 1.2)
        model.editor.updateAdjustments { $0.geometry.rotationDegrees = 90 }
        model.editor.updateAdjustments { $0.localAdjustments = [LocalAdjustment(kind: .spotHeal)] }
        model.editor.updateAdjustments { $0.brushMasks = [BrushMask(name: "private")] }

        model.copyAdjustments()

        let clipboard = try XCTUnwrap(model.adjustmentClipboard)
        XCTAssertEqual(clipboard.patch.scalarValue(for: .basicExposure), 1.2)
        XCTAssertNil(clipboard.geometry, "Geometry must not be captured unless explicitly opted in")
        XCTAssertNil(clipboard.localAdjustments, "Local Adjustments must not be captured unless explicitly opted in")
        XCTAssertNil(clipboard.brushMasks, "Adjustment brushes must follow the same explicit Local opt-in")
    }

    func testCopyAdjustmentsIncludesGeometryAndLocalAdjustmentsOnlyWhenToggledOn() async throws {
        try seedPhotos(["DSC0001.ARW"])
        let store = AdjustmentStore()
        let services = try makeServices(
            loadAdjustments: { photo in await store.get(photo.id) },
            saveAdjustments: { adjustments, photo in await store.set(photo.id, adjustments) }
        )
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let model = await makeModel(services: services, libraryID: library.id)
        let photo = try XCTUnwrap(model.photos.first)

        model.requestSelectPhoto(photo.id)
        await waitUntilAppCondition("the photo to open") {
            await MainActor.run { model.editor.photo?.id == photo.id }
        }
        model.editor.updateAdjustments { $0.geometry.rotationDegrees = 90 }
        let localAdjustments = [LocalAdjustment(kind: .linearGradient)]
        model.editor.updateAdjustments { $0.localAdjustments = localAdjustments }

        model.copyAdjustments(groups: AdjustmentSyncGroup.defaults.union([.geometry, .localAdjustments]))

        let clipboard = try XCTUnwrap(model.adjustmentClipboard)
        XCTAssertEqual(clipboard.geometry?.rotationDegrees, 90)
        XCTAssertEqual(clipboard.localAdjustments, localAdjustments)
    }

    /// W2-1: copy and paste carry `.sky` as parameters only.
    func testCopyAndPasteCarrySkyMaskToAnotherPhoto() async throws {
        try seedPhotos(["DSC0001.ARW", "DSC0002.ARW"])
        let store = AdjustmentStore()
        let services = try makeServices(
            loadAdjustments: { photo in await store.get(photo.id) },
            saveAdjustments: { adjustments, photo in await store.set(photo.id, adjustments) }
        )
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let model = await makeModel(services: services, libraryID: library.id)
        XCTAssertEqual(model.photos.count, 2)
        let source = try XCTUnwrap(model.photos.first)
        let target = try XCTUnwrap(model.photos.last)

        model.requestSelectPhoto(source.id)
        await waitUntilAppCondition("the source photo to open") {
            await MainActor.run { model.editor.photo?.id == source.id }
        }
        var combined = LocalAdjustment(kind: .sky, adjustments: .init(exposure: -0.4))
        combined.appendComponent(LocalMaskComponent(kind: .brush, operation: .add))
        model.editor.updateAdjustments { $0.localAdjustments = [combined] }
        model.copyAdjustments(groups: [.localAdjustments])
        XCTAssertEqual(model.adjustmentClipboard?.localAdjustments, [combined])

        model.requestSelectPhoto(target.id)
        await waitUntilAppCondition("the target photo to open") {
            await MainActor.run { model.editor.photo?.id == target.id }
        }
        model.pasteAdjustments()

        XCTAssertEqual(model.editor.adjustments.localAdjustments, [combined])
        XCTAssertEqual(model.editor.adjustments.localAdjustments.first?.kind, .sky)
    }

    func testMacPasteKeepsOnlyTheTargetsUnrecognizedLocalAdjustments() async throws {
        try seedPhotos(["S1.ARW", "S2.ARW", "S3.ARW"])
        let store = AdjustmentStore()
        let services = try makeServices(
            loadAdjustments: { photo in await store.get(photo.id) },
            saveAdjustments: { adjustments, photo in await store.set(photo.id, adjustments) }
        )
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let model = await makeModel(services: services, libraryID: library.id)
        let (source, firstTarget, secondTarget) = (model.photos[0], model.photos[1], model.photos[2])
        let sourceEdits = Self.localEdits(kind: .sky, unrecognizedKind: "sourceMask")
        let firstTargetEdits = Self.localEdits(kind: .brush, unrecognizedKind: "targetMask")
        let secondTargetEdits = PhotoAdjustments(localAdjustments: [LocalAdjustment(kind: .brush)])
        await store.set(source.id, sourceEdits)
        await store.set(firstTarget.id, firstTargetEdits)
        await store.set(secondTarget.id, secondTargetEdits)

        model.requestSelectPhoto(source.id)
        await waitUntilAppCondition("the source photo to open") {
            await MainActor.run { model.editor.photo?.id == source.id }
        }
        XCTAssertEqual(model.editor.adjustments.unrecognizedLocalAdjustments, sourceEdits.unrecognizedLocalAdjustments)
        model.copyAdjustments(groups: [.localAdjustments])

        for (target, before) in [(firstTarget, firstTargetEdits), (secondTarget, secondTargetEdits)] {
            model.requestSelectPhoto(target.id)
            await waitUntilAppCondition("the target photo to open") {
                await MainActor.run { model.editor.photo?.id == target.id }
            }
            model.pasteAdjustments(groups: [.localAdjustments])

            XCTAssertEqual(model.editor.adjustments.localAdjustments, sourceEdits.localAdjustments)
            XCTAssertEqual(model.editor.adjustments.unrecognizedLocalAdjustments, before.unrecognizedLocalAdjustments)
        }
    }

    func testBatchAdjustmentSyncKeepsOnlyEachTargetsUnrecognizedLocalAdjustments() async throws {
        try seedPhotos(["S1.ARW", "S2.ARW", "S3.ARW"])
        let services = try makeServices()
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let model = await makeModel(services: services, libraryID: library.id)
        let (source, firstTarget, secondTarget) = (model.photos[0], model.photos[1], model.photos[2])
        let sourceEdits = Self.localEdits(kind: .sky, unrecognizedKind: "sourceMask")
        let firstTargetEdits = Self.localEdits(kind: .brush, unrecognizedKind: "targetMask")
        let secondTargetEdits = PhotoAdjustments(localAdjustments: [LocalAdjustment(kind: .brush)])
        for (photo, edits) in [(source, sourceEdits), (firstTarget, firstTargetEdits), (secondTarget, secondTargetEdits)] {
            try await services.libraryService.saveAdjustments(edits, for: photo)
        }

        let transaction = await model.syncSettings(
            groups: [.localAdjustments], sourceID: source.id, targetIDs: [firstTarget.id, secondTarget.id]
        )

        for (target, before) in [(firstTarget, firstTargetEdits), (secondTarget, secondTargetEdits)] {
            XCTAssertEqual(transaction?.results[target.id], .success)
            let saved = try await services.libraryService.adjustments(for: target)
            XCTAssertEqual(saved.localAdjustments, sourceEdits.localAdjustments)
            XCTAssertEqual(saved.unrecognizedLocalAdjustments, before.unrecognizedLocalAdjustments)
        }
    }

    private static func localEdits(kind: LocalAdjustmentKind, unrecognizedKind: String) -> PhotoAdjustments {
        var edits = PhotoAdjustments(localAdjustments: [LocalAdjustment(kind: kind)])
        edits.unrecognizedLocalAdjustments = [UnrecognizedLocalAdjustment(
            position: 0, kind: unrecognizedKind, payload: .object(["kind": .string(unrecognizedKind)])
        )]
        return edits
    }

    func testLocalOptInClipboardReplacesLocalAndBrushMasksIncludingExplicitEmptyArrays() async throws {
        try seedPhotos(["DSC0001.ARW", "DSC0002.ARW"])
        let store = AdjustmentStore()
        let services = try makeServices(
            loadAdjustments: { photo in await store.get(photo.id) },
            saveAdjustments: { adjustments, photo in await store.set(photo.id, adjustments) }
        )
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let model = await makeModel(services: services, libraryID: library.id)
        let source = model.photos[0]
        let target = model.photos[1]
        let sourceMask = BrushMask(name: "source")
        let targetMask = BrushMask(name: "target")
        let sourceGradient = LocalAdjustment(kind: .linearGradient, adjustments: Self.localColorGradingPatch)

        model.requestSelectPhoto(source.id)
        await waitUntilAppCondition("the source photo to open") {
            await MainActor.run { model.editor.photo?.id == source.id }
        }
        model.editor.updateAdjustments {
            $0.localAdjustments = [sourceGradient]
            $0.brushMasks = [sourceMask]
        }
        model.copyAdjustments(groups: [.localAdjustments])
        let clipboard = try XCTUnwrap(model.adjustmentClipboard)
        XCTAssertEqual(clipboard.localAdjustments, [sourceGradient])
        XCTAssertEqual(clipboard.brushMasks, [sourceMask])

        model.requestSelectPhoto(target.id)
        await waitUntilAppCondition("the target photo to open") {
            await MainActor.run { model.editor.photo?.id == target.id }
        }
        model.editor.updateAdjustments {
            $0.localAdjustments = [LocalAdjustment(kind: .spotHeal)]
            $0.brushMasks = [targetMask]
        }
        model.pasteAdjustments()
        XCTAssertEqual(model.editor.adjustments.localAdjustments, clipboard.localAdjustments)
        XCTAssertEqual(model.editor.adjustments.brushMasks, [sourceMask])

        // An opted-in empty source is a deliberate clear, not "not selected".
        model.requestSelectPhoto(source.id)
        await waitUntilAppCondition("the source photo to reopen") {
            await MainActor.run { model.editor.photo?.id == source.id }
        }
        model.editor.updateAdjustments {
            $0.localAdjustments = []
            $0.brushMasks = []
        }
        model.copyAdjustments(groups: [.localAdjustments])
        let emptyClipboard = try XCTUnwrap(model.adjustmentClipboard)
        XCTAssertEqual(emptyClipboard.localAdjustments, [])
        XCTAssertEqual(emptyClipboard.brushMasks, [])
    }

    func testCopyAdjustmentsDoesNothingWithoutAnOpenPhoto() async throws {
        try seedPhotos(["DSC0001.ARW"])
        let services = try makeServices()
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let model = await makeModel(services: services, libraryID: library.id)

        model.copyAdjustments()

        XCTAssertNil(model.adjustmentClipboard)
    }

    // MARK: - Paste: applies only the clipboard's fields, one undo entry

    func testPasteAdjustmentsAppliesOnlyTheClipboardsFieldsPreservingTheOpenPhotosOtherFields() async throws {
        try seedPhotos(["DSC0001.ARW", "DSC0002.ARW"])
        let store = AdjustmentStore()
        let services = try makeServices(
            loadAdjustments: { photo in await store.get(photo.id) },
            saveAdjustments: { adjustments, photo in await store.set(photo.id, adjustments) }
        )
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let model = await makeModel(services: services, libraryID: library.id)
        let source = model.photos[0]
        let target = model.photos[1]

        model.requestSelectPhoto(source.id)
        await waitUntilAppCondition("the source photo to open") {
            await MainActor.run { model.editor.photo?.id == source.id }
        }
        model.editor.setAdjustment(.exposure, to: 1.5)
        model.copyAdjustments()

        model.requestSelectPhoto(target.id)
        await waitUntilAppCondition("the target photo to open") {
            await MainActor.run { model.editor.photo?.id == target.id }
        }
        model.editor.setAdjustment(.saturation, to: 40)
        model.editor.updateAdjustments { $0.presence.texture = 25 }
        XCTAssertTrue(model.editor.canUndo)
        model.editor.undo()
        model.editor.undo()
        XCTAssertFalse(model.editor.canUndo)
        model.editor.setAdjustment(.saturation, to: 40)

        model.editor.updateAdjustments { $0.presence.texture = 25 }
        model.pasteAdjustments(groups: [.basicTone])

        XCTAssertEqual(model.editor.adjustments.exposure, 1.5, "the copied field must land on the target")
        XCTAssertEqual(model.editor.adjustments.saturation, 0, "neutral values overwrite targets in checked groups")
        XCTAssertEqual(model.editor.adjustments.presence.texture, 25)

        model.editor.undo()
        XCTAssertEqual(model.editor.adjustments.exposure, 0, "one paste, however many fields it touches, must be exactly one undo entry")
        XCTAssertEqual(model.editor.adjustments.saturation, 40)
    }

    func testPasteAdjustmentsDoesNothingWithNothingCopiedYet() async throws {
        try seedPhotos(["DSC0001.ARW"])
        let services = try makeServices()
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let model = await makeModel(services: services, libraryID: library.id)
        let photo = try XCTUnwrap(model.photos.first)

        model.requestSelectPhoto(photo.id)
        await waitUntilAppCondition("the photo to open") {
            await MainActor.run { model.editor.photo?.id == photo.id }
        }

        model.pasteAdjustments()

        XCTAssertFalse(model.editor.canUndo)
    }

    // MARK: - Sync to Selected Photos: selection snapshot, partial failure, summary, compound undo

    func testSyncOptedInCropAndCombinedLocalAdjustmentsAndUndoOnEveryTarget() async throws {
        try seedPhotos(["S1.arw", "S2.arw", "S3.arw", "S4.jpg"])
        let services = try makeServices()
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let model = await makeModel(services: services, libraryID: library.id)
        XCTAssertEqual(model.photos.count, 3, "JPEG must be excluded by the RAW library scanner")
        let source = try XCTUnwrap(model.photos.first)
        let targets = Array(model.photos.dropFirst())
        XCTAssertEqual(targets.count, 2)
        var firstBefore = PhotoAdjustments.neutral
        firstBefore.geometry.rotationDegrees = 90
        firstBefore.localAdjustments = [LocalAdjustment(kind: .radialGradient)]
        var secondBefore = PhotoAdjustments.neutral
        secondBefore.geometry.flipHorizontal = true
        secondBefore.brushMasks = [BrushMask(name: "S3")]
        for (target, adjustments) in zip(targets, [firstBefore, secondBefore]) {
            try await services.libraryService.saveAdjustments(adjustments, for: target)
        }

        model.requestSelectPhoto(source.id)
        await waitUntilAppCondition("the source photo to open") {
            await MainActor.run { model.editor.photo?.id == source.id }
        }
        let crop = GeometryAdjustments(
            crop: NormalizedCropRect(x: 0.1, y: 0.2, width: 0.5, height: 0.5),
            cropAspectRatio: .custom(width: 3, height: 2)
        )
        var combined = LocalAdjustment(kind: .linearGradient, adjustments: Self.localColorGradingPatch)
        combined.appendComponent(LocalMaskComponent(kind: .radialGradient, operation: .subtract))
        combined.appendComponent(LocalMaskComponent(kind: .luminanceRange, operation: .intersect))
        let local = [combined, LocalAdjustment(kind: .spotHeal)]
        let brushes = [BrushMask(name: "S1")]
        model.editor.updateAdjustments {
            $0.geometry = crop
            $0.localAdjustments = local
            $0.brushMasks = brushes
        }
        for target in targets { model.toggleMultiSelect(target.id) }

        let transaction = await model.syncSettings(
            groups: [.geometry, .localAdjustments], sourceID: source.id, targetIDs: model.selectedPhotoIDs
        )
        for (target, size) in zip(targets, [CGSize(width: 6000, height: 4000), CGSize(width: 4000, height: 3000)]) {
            XCTAssertEqual(transaction?.results[target.id], .success)
            let saved = try await services.libraryService.adjustments(for: target)
            XCTAssertEqual(saved.geometry, crop)
            XCTAssertEqual(saved.localAdjustments, local)
            XCTAssertEqual(saved.brushMasks, brushes)
            XCTAssertEqual(GeometryRenderer.appliedPixelSize(of: size, geometry: saved.geometry),
                           CGSize(width: size.width / 2, height: size.height / 2))
        }

        let summary = await model.undoLastBatchTransaction()
        XCTAssertEqual(summary?.affected, 2)
        for (target, before) in zip(targets, [firstBefore, secondBefore]) {
            let restored = try await services.libraryService.adjustments(for: target)
            XCTAssertEqual(restored, before)
        }
        XCTAssertEqual(model.editor.adjustments.geometry, crop, "Explicit sync never edits its source")
    }

    func testSyncPartialGradientColorsReplacesTargetSwatchesAndUndoRestoresThem() async throws {
        try seedPhotos(["P1.arw", "P2.arw"])
        let services = try makeServices()
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let model = await makeModel(services: services, libraryID: library.id)
        let source = try XCTUnwrap(model.photos.first)
        let target = try XCTUnwrap(model.photos.last)
        XCTAssertNotEqual(source.id, target.id)

        var targetBefore = PhotoAdjustments.neutral
        targetBefore.localAdjustments = [LocalAdjustment(kind: .linearGradient, adjustments: LocalAdjustmentPatch(
            gradientColors: .init(start: nil, end: .init(hue: 200, saturation: 0.6))
        ))]
        try await services.libraryService.saveAdjustments(targetBefore, for: target)

        model.requestSelectPhoto(source.id)
        await waitUntilAppCondition("the source photo to open") {
            await MainActor.run { model.editor.photo?.id == source.id }
        }
        let startOnly = [LocalAdjustment(kind: .linearGradient, adjustments: LocalAdjustmentPatch(
            gradientColors: .init(start: .init(hue: 30, saturation: 0.5), end: nil)
        ))]
        model.editor.updateAdjustments { $0.localAdjustments = startOnly }
        model.toggleMultiSelect(target.id)

        let transaction = await model.syncSettings(
            groups: [.localAdjustments], sourceID: source.id, targetIDs: model.selectedPhotoIDs
        )
        XCTAssertEqual(transaction?.results[target.id], .success)
        let synced = try await services.libraryService.adjustments(for: target)
        XCTAssertEqual(synced.localAdjustments, startOnly)
        XCTAssertNil(synced.localAdjustments.first?.adjustments.gradientColors?.end,
                     "Sync replaces the target's swatches; it must not merge the old end color")

        let summary = await model.undoLastBatchTransaction()
        XCTAssertEqual(summary?.affected, 1)
        let restored = try await services.libraryService.adjustments(for: target)
        XCTAssertEqual(restored, targetBefore)
    }

    private static let localColorGradingPatch = LocalAdjustmentPatch(
        colorOverlay: LocalColorOverlay(hue: 215, saturation: 0.4),
        clarity: 10, dehaze: 15, sharpness: 20, noiseReduction: 25,
        splitToning: .init(shadowHue: 234, shadowSaturation: 62, highlightHue: 32, highlightSaturation: 40, balance: 25),
        gradientColors: .init(start: .init(hue: 31, saturation: 0.5), end: .init(hue: 232, saturation: 0.75))
    )

    func testSyncSettingsOverwritesNeutralValuesOnlyInCheckedGroupsAndReportsASummary() async throws {
        try seedPhotos(["DSC0001.ARW", "DSC0002.ARW", "DSC0003.ARW"])
        let store = AdjustmentStore()
        var targetAOwn = PhotoAdjustments.neutral
        targetAOwn.contrast = 20
        targetAOwn.presence.texture = 25
        let services = try makeServices(
            loadAdjustments: { photo in try await store.load(photo.id) },
            saveAdjustments: { adjustments, photo in await store.set(photo.id, adjustments) }
        )
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let model = await makeModel(services: services, libraryID: library.id)
        let source = model.photos[0]
        let targetA = model.photos[1]
        let targetB = model.photos[2]
        await store.set(targetA.id, targetAOwn)

        model.requestSelectPhoto(source.id)
        await waitUntilAppCondition("the source photo to open") {
            await MainActor.run { model.editor.photo?.id == source.id }
        }
        model.editor.setAdjustment(.exposure, to: 1.5)
        model.copyAdjustments()
        model.toggleMultiSelect(targetA.id)
        model.toggleMultiSelect(targetB.id)
        XCTAssertEqual(model.selectedPhotoIDs, [source.id, targetA.id, targetB.id])

        let transaction = await model.syncSettings(
            groups: [.basicTone], sourceID: source.id, targetIDs: model.selectedPhotoIDs
        )

        XCTAssertNotNil(transaction)
        XCTAssertEqual(Set(transaction?.targetPhotoIDs ?? []), [targetA.id, targetB.id], "the source photo must never be its own sync target")
        let savedA = await store.get(targetA.id)
        let savedB = await store.get(targetB.id)
        XCTAssertEqual(savedA.exposure, 1.5)
        XCTAssertEqual(savedA.contrast, 0)
        XCTAssertEqual(savedA.presence.texture, 25)
        XCTAssertEqual(savedB.exposure, 1.5)
        XCTAssertNotNil(model.alert, "a completed sync must surface a success/failure/skipped summary")
        XCTAssertNotNil(model.lastBatchTransaction, "the sync must be undoable through the existing compound batch undo")
    }

    func testSyncAdjustmentsToSelectedPhotosContinuesWhenOneTargetFailsAndStillProducesACompoundUndo() async throws {
        try seedPhotos(["DSC0001.ARW", "DSC0002.ARW", "DSC0003.ARW"])
        let store = AdjustmentStore()
        let services = try makeServices(
            loadAdjustments: { photo in try await store.load(photo.id) },
            saveAdjustments: { adjustments, photo in await store.set(photo.id, adjustments) }
        )
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let model = await makeModel(services: services, libraryID: library.id)
        let source = model.photos[0]
        let targetA = model.photos[1]
        let targetB = model.photos[2]
        await store.markFailing(targetA.id)

        model.requestSelectPhoto(source.id)
        await waitUntilAppCondition("the source photo to open") {
            await MainActor.run { model.editor.photo?.id == source.id }
        }
        model.editor.setAdjustment(.exposure, to: 1.5)
        model.copyAdjustments()
        model.toggleMultiSelect(targetA.id)
        model.toggleMultiSelect(targetB.id)

        let result = await model.syncSettings(
            groups: [.basicTone], sourceID: source.id, targetIDs: model.selectedPhotoIDs
        )
        let transaction = try XCTUnwrap(result)

        if case .failure = transaction.results[targetA.id] {} else {
            XCTFail("target A must be reported as a failure, not silently skipped or half-applied")
        }
        XCTAssertEqual(transaction.results[targetB.id], .success, "target B must still succeed despite target A's failure")
        let savedB = await store.get(targetB.id)
        XCTAssertEqual(savedB.exposure, 1.5)

        let summary = await model.undoLastBatchTransaction()
        XCTAssertEqual(summary?.affected, 1, "only the one target that actually succeeded can be reverted")
    }

    func testSyncAdjustmentsToSelectedPhotosDoesNothingWithOnlyTheSourceSelected() async throws {
        try seedPhotos(["DSC0001.ARW"])
        let store = AdjustmentStore()
        let services = try makeServices(
            loadAdjustments: { photo in try await store.load(photo.id) },
            saveAdjustments: { adjustments, photo in await store.set(photo.id, adjustments) }
        )
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let model = await makeModel(services: services, libraryID: library.id)
        let source = try XCTUnwrap(model.photos.first)

        model.requestSelectPhoto(source.id)
        await waitUntilAppCondition("the source photo to open") {
            await MainActor.run { model.editor.photo?.id == source.id }
        }
        model.editor.setAdjustment(.exposure, to: 1.5)
        model.copyAdjustments()

        let transaction = await model.syncSettings(
            groups: [.basicTone], sourceID: source.id, targetIDs: model.selectedPhotoIDs
        )

        XCTAssertNil(transaction, "with no other photo selected there is nothing to sync to")
        XCTAssertNil(model.lastBatchTransaction)
    }

    func testLibrarySyncUsesSavedSourceAndReportsOnlyTargets() async throws {
        try seedPhotos(["S1.ARW", "S2.ARW"])
        let services = try makeServices()
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let model = await makeModel(services: services, libraryID: library.id)
        let source = model.photos[0]
        let target = model.photos[1]
        try await services.libraryService.saveAdjustments(PhotoAdjustments(exposure: 2), for: source)

        model.toggleMultiSelect(source.id)
        model.toggleMultiSelect(target.id)
        XCTAssertNil(model.editor.photo)
        XCTAssertNil(model.adjustmentClipboard)
        let transaction = await model.syncSettings(
            groups: [.basicTone], sourceID: source.id, targetIDs: model.selectedPhotoIDs
        )
        XCTAssertEqual(transaction?.results[target.id], .success)
        let synced = try await services.libraryService.adjustments(for: target)
        XCTAssertEqual(synced.exposure, 2)
        XCTAssertEqual(model.alert?.message, "1 \(L10n.t("synced"))")
    }

    func testBatchUndoKeepsTheOpenTargetsUnsavedEditToASyncedField() async throws {
        try seedPhotos(["S1.ARW", "S2.ARW"])
        let services = try makeServices()
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let model = await makeModel(services: services, libraryID: library.id)
        let source = model.photos[0]
        let target = model.photos[1]
        try await services.libraryService.saveAdjustments(PhotoAdjustments(exposure: 2), for: source)
        let transaction = await model.syncSettings(groups: [.basicTone], sourceID: source.id, targetIDs: [target.id])
        XCTAssertEqual(transaction?.results[target.id], .success)

        model.requestSelectPhoto(target.id)
        await waitUntilAppCondition("target to open") {
            await MainActor.run { model.editor.photo?.id == target.id }
        }
        model.editor.setAdjustment(.exposure, to: 1.5)
        let summary = await model.undoLastBatchTransaction()
        XCTAssertEqual(summary?.skipped, 1)
        let saved = try await services.libraryService.adjustments(for: target)
        XCTAssertEqual(saved.exposure, 1.5)
        XCTAssertEqual(model.editor.adjustments.exposure, 1.5)
    }

    func testMacAndPadClipboardProduceTheSamePatchForTheSameGroups() async throws {
        try seedPhotos(["S1.ARW"])
        let services = try makeServices()
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let model = await makeModel(services: services, libraryID: library.id)
        let photo = try XCTUnwrap(model.photos.first)
        model.requestSelectPhoto(photo.id)
        await waitUntilAppCondition("the photo to open") {
            await MainActor.run { model.editor.photo?.id == photo.id }
        }
        model.editor.setAdjustment(.exposure, to: 2)
        model.editor.updateAdjustments {
            $0.presence.texture = 30
            $0.geometry.rotationDegrees = 90
        }
        let groups: Set<AdjustmentSyncGroup> = [.basicTone, .geometry, .localAdjustments]
        model.copyAdjustments(groups: groups)
        let pad = PadAdjustmentClipboard.copying(from: model.editor.adjustments, groups: groups)
        XCTAssertEqual(model.adjustmentClipboard, pad)
        XCTAssertEqual(pad.patch.scalarValue(for: .basicContrast), 0)
        XCTAssertFalse(pad.patch.contains(.presenceTexture))
        XCTAssertEqual(pad.geometry?.rotationDegrees, 90)
        XCTAssertEqual(pad.brushMasks, [])
    }
}
