import AppKit
import Foundation
import Localization
import SwiftUI
import XCTest
@testable import AdjustmentUI
@testable import EditorCore
@testable import LumaHarborApp
@testable import PhotoLibraryCore
import PresetCore
@testable import RawProcessingCore

/// Phase 3 Task 3.3, end to end: multi-select in the grid, drag a slider on
/// the open photo, and confirm the *other* selected photos' own sidecars
/// receive exactly the changed field -- driven entirely through
/// `LibraryViewModel`/`EditorSession` the way a real drag would, not by
/// calling `BatchAdjustmentSyncService` directly (that's already covered by
/// `BatchAdjustmentSyncServiceTests` in `PhotoLibraryCoreTests`).
@MainActor
final class BatchAdjustmentGestureIntegrationTests: AppViewModelTestCase {
    private actor AdjustmentStore {
        private var values: [PhotoID: PhotoAdjustments] = [:]
        func set(_ id: PhotoID, _ value: PhotoAdjustments) { values[id] = value }
        func get(_ id: PhotoID) -> PhotoAdjustments { values[id] ?? .neutral }
    }

    func testBrushOnlyResetKeepsTargetMasksAndRemainsLocallyUndoable() async throws {
        try seedPhotos(["S1.arw", "S2.arw"])
        let store = AdjustmentStore()
        let services = try makeServices(
            loadAdjustments: { photo in await store.get(photo.id) },
            saveAdjustments: { adjustments, photo in await store.set(photo.id, adjustments) }
        )
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let model = await makeModel(services: services, libraryID: library.id)
        let source = try XCTUnwrap(model.photos.first)
        let target = try XCTUnwrap(model.photos.last)
        var targetBefore = PhotoAdjustments.neutral
        targetBefore.brushMasks = [BrushMask(name: "S2")]
        await store.set(target.id, targetBefore)
        model.requestSelectPhoto(source.id)
        await waitUntilAppCondition("the source photo to open") {
            await MainActor.run { model.editor.photo?.id == source.id }
        }
        model.editor.updateAdjustments { $0.brushMasks = [BrushMask(name: "S1")] }
        model.toggleMultiSelect(target.id)
        model.editor.resetAll()
        XCTAssertNil(model.lastBatchTransaction)
        let unchanged = await store.get(target.id)
        XCTAssertEqual(unchanged, targetBefore)
        XCTAssertTrue(model.editor.adjustments.brushMasks.isEmpty)
        model.editor.undo()
        XCTAssertEqual(model.editor.adjustments.brushMasks.map(\.name), ["S1"])
    }

    func testDraggingASliderOnTheOpenPhotoSyncsOnlyTheChangedFieldToOtherSelectedPhotos() async throws {
        try seedPhotos(["DSC0001.ARW", "DSC0002.ARW", "DSC0003.ARW"])
        let log = ServiceCallLog()
        let store = AdjustmentStore()
        let services = try makeServices(
            loadAdjustments: { photo in await store.get(photo.id) },
            saveAdjustments: { adjustments, photo in
                await store.set(photo.id, adjustments)
                await log.recordSave(photo.id, adjustments)
            }
        )
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)

        let model = await makeModel(services: services, libraryID: library.id)
        XCTAssertEqual(model.photos.count, 3)
        let source = model.photos[0]
        let targetA = model.photos[1]
        let targetB = model.photos[2]

        // targetA already has its own unrelated edit -- the sync must not
        // clobber it.
        var targetAOwn = PhotoAdjustments.neutral
        targetAOwn.contrast = 20
        await store.set(targetA.id, targetAOwn)

        model.requestSelectPhoto(source.id)
        await waitUntilAppCondition("the source photo to open") {
            await MainActor.run { model.editor.photo?.id == source.id }
        }
        // Opening a fresh photo seeds selectedPhotoIDs to just itself --
        // cmd-clicking the other two afterward is what makes this a batch.
        model.toggleMultiSelect(targetA.id)
        model.toggleMultiSelect(targetB.id)
        XCTAssertEqual(model.selectedPhotoIDs, [source.id, targetA.id, targetB.id])

        model.editor.beginAdjustmentGesture()
        model.editor.setAdjustment(.exposure, to: 1.5)
        model.editor.endAdjustmentGesture()

        await waitUntilAppCondition("both targets to receive the synced save") {
            await log.saveCount >= 2
        }

        let savedForA = await store.get(targetA.id)
        let savedForB = await store.get(targetB.id)
        XCTAssertEqual(savedForA.exposure, 1.5, "the synced field must land on target A")
        XCTAssertEqual(savedForA.contrast, 20, "target A's own unrelated edit must survive the sync")
        XCTAssertEqual(savedForB.exposure, 1.5, "the synced field must land on target B")

        let savedIDs = Set(await log.savedAdjustments.map(\.0))
        XCTAssertFalse(savedIDs.contains(source.id), "the source photo saves through its own normal autosave path, not the batch sync's writes")
    }

    /// Every way to change a global adjustment reaches the other selected
    /// photos, not only a drag.
    func testButtonsAndPageResetsReachTheOtherSelectedPhotos() async throws {
        let (model, store, target) = try await openSelectionOfTwo()
        let window = showPanels {
            BasicAdjustmentPanel(editor: model.editor)
            ColorGradingAdjustmentPanel(editor: model.editor)
        }
        defer { window.close() }

        // Three quick taps: a later one must not get lost while an earlier
        // one is still saving.
        let increase = "\(L10n.t("Increase")) \(AdjustmentKind.exposure.displayName)"
        for _ in 0..<3 { try await press(increase, in: window) }
        await model.finishBatchWork()
        var saved = await store.get(target.id)
        XCTAssertGreaterThan(model.editor.adjustments.exposure, 0)
        XCTAssertEqual(saved.exposure, model.editor.adjustments.exposure)

        try await press("\(L10n.t("Increase")) \(L10n.t("Balance"))", in: window)
        await model.finishBatchWork()
        saved = await store.get(target.id)
        XCTAssertNotEqual(saved.colorGrading.balance, PhotoAdjustments().colorGrading.balance)
        XCTAssertEqual(saved.colorGrading.balance, model.editor.adjustments.colorGrading.balance)

        model.editor.resetInspectorPage(.light)
        await model.finishBatchWork()
        saved = await store.get(target.id)
        XCTAssertEqual(saved.exposure, 0)
        XCTAssertNotEqual(saved.colorGrading.balance, PhotoAdjustments().colorGrading.balance, "another page")

        model.editor.undo()
        await model.finishBatchWork()
        saved = await store.get(target.id)
        XCTAssertGreaterThan(saved.exposure, 0, "one undo restores the other photo too")
        XCTAssertEqual(saved.exposure, model.editor.adjustments.exposure)
        model.editor.close()
    }

    /// A crop belongs to one photo, but lens correction is synced. So a reset
    /// of the whole tab must clear it on the other selected photos too.
    func testGeometryResetClearsLensCorrectionOnTheOtherSelectedPhotos() async throws {
        let (model, store, target) = try await openSelectionOfTwo()
        let ownGeometry = try await changeGeometryAndLens(model, store, target)

        model.editor.resetInspectorDomain(.geometry)
        await model.finishBatchWork()
        var saved = await store.get(target.id)
        XCTAssertTrue(model.editor.adjustments.lensCorrection.isIdentity)
        XCTAssertTrue(model.editor.adjustments.geometry.isIdentity)
        XCTAssertTrue(saved.lensCorrection.isIdentity)
        XCTAssertEqual(saved.geometry, ownGeometry, "its own flip stays")

        model.editor.undo()
        await model.finishBatchWork()
        saved = await store.get(target.id)
        XCTAssertEqual(model.editor.adjustments.lensCorrection.distortionAmount, 20)
        XCTAssertTrue(model.editor.adjustments.geometry.flipVertical)
        XCTAssertEqual(saved.lensCorrection.distortionAmount, 20, "one undo restores both photos")
        model.editor.close()
    }

    /// Each section of the Mac's Geometry tab has its own Reset in its menu.
    /// It leaves the other sections alone.
    func testTheResetOfAGeometrySectionLeavesTheOtherSectionsAlone() async throws {
        let (model, store, target) = try await openSelectionOfTwo()
        let ownGeometry = try await changeGeometryAndLens(model, store, target)
        model.editor.updateAdjustments { $0.geometry.straightenDegrees = 3 }

        model.editor.updateAdjustmentsWithAutoSync(isReset: true, GeometrySection.lensCorrection.reset)
        await model.finishBatchWork()
        var saved = await store.get(target.id)
        XCTAssertTrue(model.editor.adjustments.lensCorrection.isIdentity)
        XCTAssertTrue(saved.lensCorrection.isIdentity, "lens correction is synced")
        XCTAssertTrue(model.editor.adjustments.geometry.flipVertical)
        XCTAssertEqual(model.editor.adjustments.geometry.straightenDegrees, 3)

        model.editor.updateAdjustmentsWithAutoSync(isReset: true, GeometrySection.rotateAndFlip.reset)
        await model.finishBatchWork()
        saved = await store.get(target.id)
        XCTAssertFalse(model.editor.adjustments.geometry.flipVertical)
        XCTAssertEqual(model.editor.adjustments.geometry.straightenDegrees, 3)
        XCTAssertEqual(saved.geometry, ownGeometry, "a flip belongs to one photo")

        model.editor.undo()
        XCTAssertTrue(model.editor.adjustments.geometry.flipVertical, "one undo takes one reset back")
        model.editor.close()
    }

    /// The other photo has a flip of its own. The open photo gets a flip, and
    /// both photos get lens correction.
    private func changeGeometryAndLens(
        _ model: LibraryViewModel, _ store: AdjustmentStore, _ target: PhotoAsset
    ) async throws -> GeometryAdjustments {
        var own = PhotoAdjustments.neutral
        own.geometry.flipHorizontal = true
        await store.set(target.id, own)
        model.editor.updateAdjustments { $0.geometry.flipVertical = true }
        model.editor.updateAdjustmentsWithAutoSync {
            $0.lensCorrection.mode = .manual
            $0.lensCorrection.distortionAmount = 20
        }
        await model.finishBatchWork()
        let saved = await store.get(target.id)
        XCTAssertEqual(saved.lensCorrection.distortionAmount, 20)
        return own.geometry
    }

    /// Reset of the Local tab changes masks, and masks belong to one photo.
    func testLocalResetLeavesTheOtherSelectedPhotosAlone() async throws {
        let (model, store, target) = try await openSelectionOfTwo()
        var own = PhotoAdjustments.neutral
        own.exposure = 0.5
        own.localAdjustments = [LocalAdjustment(kind: .radialGradient)]
        await store.set(target.id, own)
        model.editor.updateAdjustments { $0.localAdjustments = own.localAdjustments }

        model.editor.resetInspectorDomain(.local)
        await model.finishBatchWork()

        XCTAssertTrue(model.editor.adjustments.localAdjustments.isEmpty)
        let saved = await store.get(target.id)
        XCTAssertEqual(saved, own)
        XCTAssertNil(model.lastBatchTransaction)
        model.editor.close()
    }

    /// Switches, menus, Kelvin steps and the curve resets reach the other
    /// selected photos like a drag does.
    func testPanelControlsThatAreNotSlidersReachTheOtherSelectedPhotos() async throws {
        let (model, store, target) = try await openSelectionOfTwo()
        model.editor.setWhiteBalanceBaselineForTesting(.init(temperatureKelvin: 5500, tint: 0))
        let window = showPanels {
            RenderingProfilePanel(editor: model.editor)
            BasicAdjustmentPanel(editor: model.editor)
            CurveAdjustmentPanel(editor: model.editor)
            ColorAdjustmentPanel(editor: model.editor)
        }
        defer { window.close() }

        try await press(role: .checkBox, in: window)
        await model.finishBatchWork()
        var saved = await store.get(target.id)
        XCTAssertTrue(model.editor.adjustments.monochrome.isEnabled)
        XCTAssertTrue(saved.monochrome.isEnabled)

        try await chooseMenuItem(L10n.t("Vivid"), in: window)
        await model.finishBatchWork()
        saved = await store.get(target.id)
        XCTAssertEqual(model.editor.adjustments.renderingProfile.profileID, "lumaharbor.vivid")
        XCTAssertEqual(saved.renderingProfile, model.editor.adjustments.renderingProfile)

        try await press("\(L10n.t("Increase")) \(AdjustmentKind.temperature.displayName)", in: window)
        await model.finishBatchWork()
        saved = await store.get(target.id)
        XCTAssertNotEqual(model.editor.adjustments.temperature, 0)
        XCTAssertEqual(model.lastBatchTransaction?.modifiedFieldIDs, [.basicTemperature])
        // The cameras recorded 5500 K and 4500 K; the panel now shows 5550 K.
        XCTAssertEqual(4500 + saved.temperature * WhiteBalancePresentation.kelvinPerStoredUnit, 5550, accuracy: 0.001)

        // Back at 5500 K the open photo has no temperature edit left, but this
        // is a step and not a reset, so the other photo also becomes 5500 K.
        try await press("\(L10n.t("Decrease")) \(AdjustmentKind.temperature.displayName)", in: window)
        await model.finishBatchWork()
        saved = await store.get(target.id)
        XCTAssertEqual(model.editor.adjustments.temperature, 0)
        XCTAssertEqual(4500 + saved.temperature * WhiteBalancePresentation.kelvinPerStoredUnit, 5500, accuracy: 0.001)
        model.editor.undo()
        await model.finishBatchWork()
        saved = await store.get(target.id)
        XCTAssertEqual(4500 + saved.temperature * WhiteBalancePresentation.kelvinPerStoredUnit, 5550, accuracy: 0.001)

        try await press("\(L10n.t("Reset")) \(AdjustmentKind.temperature.displayName)", in: window)
        await model.finishBatchWork()
        saved = await store.get(target.id)
        XCTAssertEqual(model.editor.adjustments.temperature, 0)
        XCTAssertEqual(saved.temperature, 0, "back to its own camera value")

        let curve = AdvancedToneCurve(points: [.init(x: 0, y: 0), .init(x: 0.5, y: 0.6), .init(x: 1, y: 1)])
        for button in ["Reset Channel", "Reset All"] {
            model.editor.updateAdjustmentsWithAutoSync { $0.advancedToneCurve = curve }
            await model.finishBatchWork()
            saved = await store.get(target.id)
            XCTAssertEqual(saved.advancedToneCurve, curve, button)
            try await press(L10n.t(button), in: window)
            await model.finishBatchWork()
            saved = await store.get(target.id)
            XCTAssertTrue(model.editor.adjustments.advancedToneCurve.isIdentity, button)
            XCTAssertTrue(saved.advancedToneCurve.isIdentity, button)
        }
        XCTAssertTrue(saved.monochrome.isEnabled, "the other controls stay as they were")
        model.editor.close()
    }

    /// Two photos are selected and the first one is open.
    private func openSelectionOfTwo() async throws -> (LibraryViewModel, AdjustmentStore, PhotoAsset) {
        try seedPhotos(["DSC0001.ARW", "DSC0002.ARW"])
        let store = AdjustmentStore()
        let services = try makeServices(
            loadAdjustments: { photo in await store.get(photo.id) },
            saveAdjustments: { adjustments, photo in await store.set(photo.id, adjustments) },
            cameraKelvin: { $0.lastPathComponent == "DSC0001.ARW" ? 5500 : 4500 }
        )
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let model = await makeModel(services: services, libraryID: library.id)
        let source = model.photos[0]
        model.requestSelectPhoto(source.id)
        await waitUntilAppCondition("the source photo to open") {
            await MainActor.run { model.editor.photo?.id == source.id }
        }
        model.toggleMultiSelect(model.photos[1].id)
        return (model, store, model.photos[1])
    }

    private func showPanels<Panels: View>(@ViewBuilder _ panels: () -> Panels) -> NSWindow {
        NSApplication.shared.accessibilitySetValue(
            true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 900),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.contentView = NSHostingView(rootView: ScrollView(content: panels).frame(width: 360, height: 900))
        window.orderFront(nil)
        return window
    }

    private func chooseMenuItem(_ title: String, in window: NSWindow) async throws {
        func find(_ view: NSView) -> NSPopUpButton? {
            if let menu = view as? NSPopUpButton, menu.itemTitles.contains(title) { return menu }
            return view.subviews.lazy.compactMap(find).first
        }
        let menu = try XCTUnwrap(window.contentView.flatMap(find), "No menu with \(title)")
        menu.menu?.performActionForItem(at: menu.indexOfItem(withTitle: title))
        try await Task.sleep(for: .milliseconds(20))
    }

    private func press(
        _ label: String? = nil, role: NSAccessibility.Role? = nil, in window: NSWindow
    ) async throws {
        func find(_ root: Any) -> NSObject? {
            guard let node = root as? NSObject else { return nil }
            func value(_ key: String) -> Any? {
                node.responds(to: NSSelectorFromString(key)) ? node.value(forKey: key) : nil
            }
            if label == nil || value("accessibilityLabel") as? String == label
                || value("accessibilityTitle") as? String == label,
               role == nil || value("accessibilityRole") as? String == role?.rawValue,
               node.responds(to: NSSelectorFromString("accessibilityPerformPress")) { return node }
            for child in value("accessibilityChildren") as? [Any] ?? [] {
                if let match = find(child) { return match }
            }
            return nil
        }
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            window.contentView?.layoutSubtreeIfNeeded()
            if let button = window.contentView.flatMap(find) {
                _ = button.perform(NSSelectorFromString("accessibilityPerformPress"))
                try await Task.sleep(for: .milliseconds(20))
                return
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("No button \(label ?? role?.rawValue ?? "")")
    }

    /// Without a genuine multi-selection (just the one open photo), a drag
    /// must never spuriously "sync to itself" or touch any other photo.
    func testDraggingWithNoOtherPhotosSelectedNeverTriggersABatchSync() async throws {
        try seedPhotos(["DSC0001.ARW", "DSC0002.ARW"])
        let log = ServiceCallLog()
        let services = try makeServices(
            saveAdjustments: { adjustments, photo in await log.recordSave(photo.id, adjustments) }
        )
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)

        let model = await makeModel(services: services, libraryID: library.id)
        let source = try XCTUnwrap(model.photos.first)
        let other = try XCTUnwrap(model.photos.last)

        model.requestSelectPhoto(source.id)
        await waitUntilAppCondition("the source photo to open") {
            await MainActor.run { model.editor.photo?.id == source.id }
        }

        model.editor.beginAdjustmentGesture()
        model.editor.setAdjustment(.exposure, to: 1.5)
        model.editor.endAdjustmentGesture()

        // Give any stray batch-sync Task a chance to (incorrectly) run.
        try? await Task.sleep(for: .milliseconds(150))

        let saved = await log.savedAdjustments
        XCTAssertFalse(saved.contains { $0.0 == other.id }, "a photo that was never multi-selected must never receive a sync write")
    }

    /// Independent review of Task 3.3: a reset (context menu, double-click,
    /// or "Reset All") on one of the ten basic sliders is just as much an
    /// edit to that field as a drag is -- it must sync to a batch's other
    /// selected photos the same way, end to end through
    /// `LibraryViewModel`/`EditorSession`, not just at the `EditorSession`
    /// unit level.
    func testResettingASliderOnTheOpenPhotoSyncsTheResetToOtherSelectedPhotos() async throws {
        try seedPhotos(["DSC0001.ARW", "DSC0002.ARW", "DSC0003.ARW"])
        let log = ServiceCallLog()
        let store = AdjustmentStore()
        let services = try makeServices(
            loadAdjustments: { photo in await store.get(photo.id) },
            saveAdjustments: { adjustments, photo in
                await store.set(photo.id, adjustments)
                await log.recordSave(photo.id, adjustments)
            }
        )
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)

        let model = await makeModel(services: services, libraryID: library.id)
        let source = model.photos[0]
        let targetA = model.photos[1]
        let targetB = model.photos[2]

        model.requestSelectPhoto(source.id)
        await waitUntilAppCondition("the source photo to open") {
            await MainActor.run { model.editor.photo?.id == source.id }
        }
        model.toggleMultiSelect(targetA.id)
        model.toggleMultiSelect(targetB.id)

        // A prior drag put exposure at 1.5 everywhere in the batch -- this
        // is the same setup `testDraggingASliderOnTheOpenPhotoSyncsOnlyThe
        // ChangedFieldToOtherSelectedPhotos` already proves works.
        model.editor.beginAdjustmentGesture()
        model.editor.setAdjustment(.exposure, to: 1.5)
        model.editor.endAdjustmentGesture()
        await waitUntilAppCondition("both targets to receive the initial synced save") {
            await log.saveCount >= 2
        }

        model.editor.resetAdjustment(.exposure)

        await waitUntilAppCondition("both targets to receive the reset sync") {
            await log.saveCount >= 4
        }

        let savedForA = await store.get(targetA.id)
        let savedForB = await store.get(targetB.id)
        XCTAssertEqual(savedForA.exposure, 0, "the reset must sync to target A, the same as a drag back to 0 would")
        XCTAssertEqual(savedForB.exposure, 0, "the reset must sync to target B, the same as a drag back to 0 would")
    }

    // MARK: - Task 3.4: compound batch undo

    /// End to end, through `LibraryViewModel`, not by calling
    /// `BatchAdjustmentSyncService.undo(_:)` directly (already exhaustively
    /// covered by `BatchAdjustmentSyncServiceTests`'s full-success/
    /// partial-failure/revert-write-failure cases) -- this proves the
    /// wiring: `lastBatchTransaction` is captured after a real sync,
    /// `undoLastBatchTransaction()` reverts every target's own sidecar, and
    /// the transaction is consumed so a second undo has nothing left to do.
    func testUndoLastBatchTransactionRevertsEveryTargetAndClearsTheTransaction() async throws {
        try seedPhotos(["DSC0001.ARW", "DSC0002.ARW", "DSC0003.ARW"])
        let log = ServiceCallLog()
        let store = AdjustmentStore()
        let services = try makeServices(
            loadAdjustments: { photo in await store.get(photo.id) },
            saveAdjustments: { adjustments, photo in
                await store.set(photo.id, adjustments)
                await log.recordSave(photo.id, adjustments)
            }
        )
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)

        let model = await makeModel(services: services, libraryID: library.id)
        let source = model.photos[0]
        let targetA = model.photos[1]
        let targetB = model.photos[2]

        // targetA already has its own unrelated edit -- the undo must not
        // clobber it, same as the original sync doesn't.
        var targetAOwn = PhotoAdjustments.neutral
        targetAOwn.contrast = 20
        await store.set(targetA.id, targetAOwn)

        model.requestSelectPhoto(source.id)
        await waitUntilAppCondition("the source photo to open") {
            await MainActor.run { model.editor.photo?.id == source.id }
        }
        model.toggleMultiSelect(targetA.id)
        model.toggleMultiSelect(targetB.id)

        model.editor.beginAdjustmentGesture()
        model.editor.setAdjustment(.exposure, to: 1.5)
        model.editor.endAdjustmentGesture()
        await waitUntilAppCondition("both targets to receive the synced save") {
            await log.saveCount >= 2
        }
        XCTAssertNotNil(model.lastBatchTransaction, "a sync that actually changed something must be undoable")

        let summary = await model.undoLastBatchTransaction()

        XCTAssertEqual(summary?.affected, 2)
        XCTAssertEqual(summary?.failed, 0)
        XCTAssertEqual(summary?.skipped, 0)
        let revertedA = await store.get(targetA.id)
        let revertedB = await store.get(targetB.id)
        XCTAssertEqual(revertedA.exposure, 0, "target A's exposure must come back to what it was before the sync")
        XCTAssertEqual(revertedA.contrast, 20, "target A's own unrelated edit must survive the undo")
        XCTAssertEqual(revertedB.exposure, 0)
        XCTAssertNil(model.lastBatchTransaction, "a compound batch undo is one-shot -- it must consume the transaction")

        // A second undo has nothing left to revert.
        let secondSummary = await model.undoLastBatchTransaction()
        XCTAssertNil(secondSummary)
    }

    /// Independent review of Task 3.4: `lastBatchTransaction` is
    /// deliberately one-shot, not a stack (`CURRENT.md`'s own documented
    /// scope boundary) -- a second sync silently replaces the first as
    /// "the thing Undo Batch Sync will revert." This locks that exact
    /// behavior in as a real, tested contract rather than an unverified
    /// claim: undoing after two consecutive syncs must revert only the
    /// second one, leaving the first's own sync results on the targets
    /// untouched.
    func testUndoLastBatchTransactionOnlyRevertsTheMostRecentOfTwoConsecutiveSyncs() async throws {
        try seedPhotos(["DSC0001.ARW", "DSC0002.ARW", "DSC0003.ARW"])
        let log = ServiceCallLog()
        let store = AdjustmentStore()
        let services = try makeServices(
            loadAdjustments: { photo in await store.get(photo.id) },
            saveAdjustments: { adjustments, photo in
                await store.set(photo.id, adjustments)
                await log.recordSave(photo.id, adjustments)
            }
        )
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)

        let model = await makeModel(services: services, libraryID: library.id)
        let source = model.photos[0]
        let targetA = model.photos[1]
        let targetB = model.photos[2]

        model.requestSelectPhoto(source.id)
        await waitUntilAppCondition("the source photo to open") {
            await MainActor.run { model.editor.photo?.id == source.id }
        }
        model.toggleMultiSelect(targetA.id)
        model.toggleMultiSelect(targetB.id)

        model.editor.beginAdjustmentGesture()
        model.editor.setAdjustment(.exposure, to: 1.5)
        model.editor.endAdjustmentGesture()
        await waitUntilAppCondition("the first sync to land on both targets") {
            await log.saveCount >= 2
        }

        model.editor.beginAdjustmentGesture()
        model.editor.setAdjustment(.contrast, to: 20)
        model.editor.endAdjustmentGesture()
        await waitUntilAppCondition("the second sync to land on both targets") {
            await log.saveCount >= 4
        }

        let summary = await model.undoLastBatchTransaction()

        XCTAssertEqual(summary?.affected, 2, "only the second sync's own targets are reverted")
        let revertedA = await store.get(targetA.id)
        let revertedB = await store.get(targetB.id)
        XCTAssertEqual(revertedA.contrast, 0, "the second sync (contrast) must be undone")
        XCTAssertEqual(revertedB.contrast, 0)
        XCTAssertEqual(revertedA.exposure, 1.5, "the first sync (exposure) is not this undo's transaction -- it must survive untouched")
        XCTAssertEqual(revertedB.exposure, 1.5)
    }

    /// Independent review of Task 3.4's own independent-review fix round,
    /// Finding 4: a partial failure inside `undo(_:)` must not discard the
    /// only record of what's still safe to revert. Keeping
    /// `lastBatchTransaction` around lets "Undo Batch Sync" be chosen again
    /// once the underlying problem clears, retrying just the target that
    /// failed -- the target that already reverted successfully must not be
    /// touched a second time.
    func testUndoLastBatchTransactionKeepsTheTransactionForRetryAfterAPartialFailure() async throws {
        try seedPhotos(["DSC0001.ARW", "DSC0002.ARW", "DSC0003.ARW"])
        let log = ServiceCallLog()
        let store = AdjustmentStore()
        actor FailureSwitch {
            private var failingID: PhotoID?
            func fail(for id: PhotoID) { failingID = id }
            func clear() { failingID = nil }
            func shouldFail(_ id: PhotoID) -> Bool { failingID == id }
        }
        struct SimulatedWriteFailure: Error {}
        let failureSwitch = FailureSwitch()
        let services = try makeServices(
            loadAdjustments: { photo in await store.get(photo.id) },
            saveAdjustments: { adjustments, photo in
                guard await !failureSwitch.shouldFail(photo.id) else { throw SimulatedWriteFailure() }
                await store.set(photo.id, adjustments)
                await log.recordSave(photo.id, adjustments)
            }
        )
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)

        let model = await makeModel(services: services, libraryID: library.id)
        let source = model.photos[0]
        let targetA = model.photos[1]
        let targetB = model.photos[2]

        model.requestSelectPhoto(source.id)
        await waitUntilAppCondition("the source photo to open") {
            await MainActor.run { model.editor.photo?.id == source.id }
        }
        model.toggleMultiSelect(targetA.id)
        model.toggleMultiSelect(targetB.id)

        model.editor.beginAdjustmentGesture()
        model.editor.setAdjustment(.exposure, to: 1.5)
        model.editor.endAdjustmentGesture()
        await waitUntilAppCondition("both targets to receive the synced save") {
            await log.saveCount >= 2
        }

        // Target B's own revert write will fail this first attempt.
        await failureSwitch.fail(for: targetB.id)
        let firstSummary = await model.undoLastBatchTransaction()

        XCTAssertEqual(firstSummary?.affected, 1, "target A must still revert normally")
        XCTAssertEqual(firstSummary?.failed, 1, "target B's revert write failed")
        XCTAssertNotNil(model.lastBatchTransaction, "a partial failure must stay retryable, not be discarded")
        let afterFirstA = await store.get(targetA.id)
        XCTAssertEqual(afterFirstA.exposure, 0, "A already reverted")
        let afterFirstB = await store.get(targetB.id)
        XCTAssertEqual(afterFirstB.exposure, 1.5, "B's failed revert must leave it exactly as the original sync left it")

        // The underlying problem clears; the user retries.
        await failureSwitch.clear()
        let secondSummary = await model.undoLastBatchTransaction()

        XCTAssertEqual(secondSummary?.affected, 1, "target B is now revertible")
        XCTAssertEqual(secondSummary?.skipped, 1, "target A was already reverted on the first attempt -- its synced field no longer matches what the sync wrote, so the retry must not touch it again")
        XCTAssertNil(model.lastBatchTransaction, "a fully-clean retry finally consumes the transaction")
        let afterSecondB = await store.get(targetB.id)
        XCTAssertEqual(afterSecondB.exposure, 0, "B must now be reverted too")
    }

    /// Independent review of Task 3.4's own independent-review fix round,
    /// Finding 4: a second call to `undoLastBatchTransaction()` made while
    /// the first is still running (a double-click on "Undo Batch Sync"
    /// before the menu has re-disabled itself) must be ignored outright,
    /// not started as its own, redundant revert of the same transaction.
    func testUndoLastBatchTransactionIgnoresASecondCallWhileTheFirstIsStillRunning() async throws {
        try seedPhotos(["DSC0001.ARW", "DSC0002.ARW"])
        let log = ServiceCallLog()
        let store = AdjustmentStore()
        actor Gate {
            private var armed = false
            private var hasArrived = false
            private var arrivedContinuation: CheckedContinuation<Void, Never>?
            private var isReleased = false
            private var releaseContinuation: CheckedContinuation<Void, Never>?

            func arm() { armed = true }

            /// A no-op before `arm()` -- lets the setup sync's own save
            /// through untouched; only pauses once armed, right before the
            /// two concurrent undo calls this test drives.
            func passThroughOrPause() async {
                guard armed else { return }
                hasArrived = true
                arrivedContinuation?.resume()
                arrivedContinuation = nil
                guard !isReleased else { return }
                await withCheckedContinuation { releaseContinuation = $0 }
            }

            func waitForArrival() async {
                guard !hasArrived else { return }
                await withCheckedContinuation { arrivedContinuation = $0 }
            }

            func release() {
                isReleased = true
                releaseContinuation?.resume()
                releaseContinuation = nil
            }
        }
        let gate = Gate()
        let services = try makeServices(
            loadAdjustments: { photo in await store.get(photo.id) },
            saveAdjustments: { adjustments, photo in
                await gate.passThroughOrPause()
                await store.set(photo.id, adjustments)
                await log.recordSave(photo.id, adjustments)
            }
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
        model.toggleMultiSelect(target.id)

        model.editor.beginAdjustmentGesture()
        model.editor.setAdjustment(.exposure, to: 1.5)
        model.editor.endAdjustmentGesture()
        await waitUntilAppCondition("the target to receive the synced save") {
            await log.saveCount >= 1
        }

        await gate.arm()
        async let firstSummary = model.undoLastBatchTransaction()
        await gate.waitForArrival() // the first call is now paused inside its own revert save.

        let secondSummary = await model.undoLastBatchTransaction()
        XCTAssertNil(secondSummary, "a second call while the first is still running must be ignored, not started as its own revert")

        await gate.release()
        let firstResult = await firstSummary
        XCTAssertEqual(firstResult?.affected, 1, "the one call that was actually allowed to run must still succeed")
        let reverted = await store.get(target.id)
        XCTAssertEqual(reverted.exposure, 0)
    }

    /// Independent review of the Task 3.4 follow-up round itself, Finding 1:
    /// `undoLastBatchTransaction()` reads `lastBatchTransaction` into a
    /// local, awaits `batchSyncService.undo(_:)`, then writes back to
    /// `lastBatchTransaction` based on the outcome -- with no check that
    /// `lastBatchTransaction` is still the *same* transaction it started
    /// with. A brand-new, completely unrelated batch sync that lands while
    /// the first undo is still in flight replaces `lastBatchTransaction`
    /// with its own transaction; the first undo's completion must not then
    /// stomp on it.
    func testUndoLastBatchTransactionDoesNotClobberAnUnrelatedTransactionThatLandsWhileItIsInFlight() async throws {
        try seedPhotos(["DSC0001.ARW", "DSC0002.ARW", "DSC0003.ARW", "DSC0004.ARW"])
        let log = ServiceCallLog()
        let store = AdjustmentStore()
        actor Gate {
            private var armedFor: PhotoID?
            private var hasArrived = false
            private var arrivedContinuation: CheckedContinuation<Void, Never>?
            private var isReleased = false
            private var releaseContinuation: CheckedContinuation<Void, Never>?

            func arm(for id: PhotoID) { armedFor = id }

            /// A no-op for any photo other than the armed one -- lets every
            /// other save (the setup syncs, T2's own sync) through
            /// untouched.
            func passThroughOrPause(_ id: PhotoID) async {
                guard armedFor == id else { return }
                hasArrived = true
                arrivedContinuation?.resume()
                arrivedContinuation = nil
                guard !isReleased else { return }
                await withCheckedContinuation { releaseContinuation = $0 }
            }

            func waitForArrival() async {
                guard !hasArrived else { return }
                await withCheckedContinuation { arrivedContinuation = $0 }
            }

            func release() {
                isReleased = true
                releaseContinuation?.resume()
                releaseContinuation = nil
            }
        }
        let gate = Gate()
        let services = try makeServices(
            loadAdjustments: { photo in await store.get(photo.id) },
            saveAdjustments: { adjustments, photo in
                await gate.passThroughOrPause(photo.id)
                await store.set(photo.id, adjustments)
                await log.recordSave(photo.id, adjustments)
            }
        )
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)

        let model = await makeModel(services: services, libraryID: library.id)
        let sourceA = model.photos[0]
        let targetB = model.photos[1]
        let sourceC = model.photos[2]
        let targetD = model.photos[3]

        // T1: A (source) -> B, an ordinary batch sync.
        model.requestSelectPhoto(sourceA.id)
        await waitUntilAppCondition("A to open") {
            await MainActor.run { model.editor.photo?.id == sourceA.id }
        }
        model.toggleMultiSelect(targetB.id)
        model.editor.beginAdjustmentGesture()
        model.editor.setAdjustment(.exposure, to: 1.5)
        model.editor.endAdjustmentGesture()
        await waitUntilAppCondition("B to receive T1's synced save") {
            await log.saveCount >= 1
        }
        let t1ID = try XCTUnwrap(model.lastBatchTransaction?.id)

        // Start undoing T1, but pause it right as it's about to write B's
        // reverted value back.
        await gate.arm(for: targetB.id)
        async let firstUndoSummary = model.undoLastBatchTransaction()
        await gate.waitForArrival() // T1's own undo is now paused mid-write.

        // While T1's undo is still in flight, an entirely unrelated batch
        // sync (T2: C -> D) completes normally. Waits on D's own save
        // specifically -- not a raw save count -- since switching away from
        // A also flushes A's own pending autosave through the same log,
        // which would otherwise satisfy a plain count too early, before D
        // (and therefore T2's own `endBatchGesture`) has actually landed.
        model.requestSelectPhoto(sourceC.id)
        await waitUntilAppCondition("C to open") {
            await MainActor.run { model.editor.photo?.id == sourceC.id }
        }
        model.toggleMultiSelect(targetD.id)
        model.editor.beginAdjustmentGesture()
        model.editor.setAdjustment(.contrast, to: 20)
        model.editor.endAdjustmentGesture()
        await waitUntilAppCondition("D to receive T2's synced save") {
            await log.savedAdjustments.contains { $0.0 == targetD.id }
        }
        let t2ID = try XCTUnwrap(model.lastBatchTransaction?.id)
        XCTAssertNotEqual(t1ID, t2ID, "T2 must be its own, distinct transaction")

        // Now let T1's undo finish.
        await gate.release()
        let firstResult = await firstUndoSummary
        XCTAssertEqual(firstResult?.failed, 0, "T1's own undo must still succeed once released")

        XCTAssertEqual(
            model.lastBatchTransaction?.id, t2ID,
            "T1's undo completing after T2 landed must not clobber T2 -- it must still be the thing 'Undo Batch Sync' would revert next"
        )
    }

    func testOneAutoSyncUndoRestoresTheSourceAndSuccessfulTargets() async throws {
        try await checkOneAutoSyncUndo()
    }

    func testOneAutoSyncUndoRestoresSuccessfulTargetsAfterPartialSyncFailure() async throws {
        try await checkOneAutoSyncUndo(failedTarget: true)
    }

    func testOneAutoSyncUndoPreservesLaterTargetEdits() async throws {
        try await checkOneAutoSyncUndo(editAfterSync: true)
    }

    private func checkOneAutoSyncUndo(failedTarget: Bool = false, editAfterSync: Bool = false) async throws {
        try seedPhotos(["S1.ARW", "S2.ARW", "S3.ARW"])
        let store = AdjustmentStore()
        let services = try makeServices(
            loadAdjustments: { photo in await store.get(photo.id) },
            saveAdjustments: { adjustments, photo in
                if failedTarget && photo.relativePath == "S3.ARW" {
                    throw CocoaError(.fileWriteNoPermission)
                }
                await store.set(photo.id, adjustments)
            }
        )
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let model = await makeModel(services: services, libraryID: library.id)
        let source = try XCTUnwrap(model.photos.first { $0.relativePath == "S1.ARW" })
        let target = try XCTUnwrap(model.photos.first { $0.relativePath == "S2.ARW" })
        let other = try XCTUnwrap(model.photos.first { $0.relativePath == "S3.ARW" })
        await store.set(target.id, PhotoAdjustments(exposure: 0.75, contrast: 10))
        await store.set(other.id, PhotoAdjustments(exposure: -0.5))
        model.requestSelectPhoto(source.id)
        await waitUntilAppCondition("source photo to open") {
            await MainActor.run { model.editor.photo?.id == source.id }
        }
        model.toggleMultiSelect(target.id)
        model.toggleMultiSelect(other.id)
        model.editor.beginAdjustmentGesture()
        model.editor.previewContinuousEdit { $0.exposure = 1.0 }
        model.editor.previewContinuousEdit { $0.exposure = 1.5 }
        model.editor.commitContinuousEdit()
        model.editor.endAdjustmentGesture()
        await waitUntilAppCondition("sync transaction to finish") {
            await MainActor.run { model.lastBatchTransaction != nil }
        }
        if editAfterSync { await store.set(other.id, PhotoAdjustments(exposure: 2)) }

        // This is the same action as Cmd-Z when the photo editor has focus.
        let delegate = LumaHarborAppDelegate()
        delegate.mainMenuProvider = { nil }
        delegate.firstResponderProvider = { nil }
        delegate.model = model
        delegate.undo(nil)
        XCTAssertEqual(model.editor.adjustments.exposure, 0)
        await waitUntilAppCondition("one undo to restore the successful target") {
            let saved = await store.get(target.id)
            return saved.exposure == 0.75 && saved.contrast == 10
        }
        await waitUntilAppCondition("the compound undo to finish") {
            await MainActor.run { model.lastBatchTransaction == nil }
        }
        let otherResult = await store.get(other.id)
        XCTAssertEqual(otherResult.exposure, editAfterSync ? 2 : -0.5)
    }

    // MARK: - A drag that pauses longer than the interrupted-gesture timeout

    private struct PausedDrag {
        let model: LibraryViewModel
        let store: AdjustmentStore
        let log: ServiceCallLog
        let source: PhotoID
        let targets: [PhotoID]

        func targetExposures() async -> [Double] {
            var values: [Double] = []
            for id in targets { values.append(await store.get(id).exposure) }
            return values
        }

        func targetWrites() async -> Int {
            await log.savedAdjustments.filter { targets.contains($0.0) }.count
        }
    }

    /// Drags to `values` with two other photos selected, then holds still
    /// until the timeout has committed the drag.
    private func makePausedDrag(values: [Double]) async throws -> PausedDrag {
        try seedPhotos(["S1.ARW", "S2.ARW", "S3.ARW", "S4.ARW"])
        let log = ServiceCallLog()
        let store = AdjustmentStore()
        let services = try makeServices(
            loadAdjustments: { photo in await store.get(photo.id) },
            saveAdjustments: { adjustments, photo in
                await store.set(photo.id, adjustments)
                await log.recordSave(photo.id, adjustments)
            }
        )
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let model = await makeModel(services: services, libraryID: library.id)
        let ids = model.photos.map(\.id)
        let drag = PausedDrag(model: model, store: store, log: log, source: ids[0], targets: [ids[1], ids[2]])
        await store.set(ids[1], PhotoAdjustments(exposure: 0.75, contrast: 10))
        await store.set(ids[2], PhotoAdjustments(exposure: -0.5))
        model.requestSelectPhoto(ids[0])
        await waitUntilAppCondition("source photo to open") {
            await MainActor.run { model.editor.photo?.id == ids[0] }
        }
        model.toggleMultiSelect(ids[1])
        model.toggleMultiSelect(ids[2])
        model.editor.beginAdjustmentGesture()
        for value in values { model.editor.previewContinuousEdit { $0.exposure = value } }
        await waitUntilAppCondition("the paused drag to be committed") {
            await MainActor.run { model.editor.continuousEdit == nil }
        }
        await model.pendingBatchOperation?.value
        return drag
    }

    private func continueAndRelease(_ model: LibraryViewModel, at exposure: Double) async {
        model.editor.previewContinuousEdit { $0.exposure = exposure - 0.1 }
        model.editor.previewContinuousEdit { $0.exposure = exposure }
        model.editor.commitContinuousEdit()
        model.editor.endAdjustmentGesture()
        await model.pendingBatchOperation?.value
    }

    func testTargetsGetTheReleasedValueWhenADragContinuesAfterAPause() async throws {
        let drag = try await makePausedDrag(values: [1.0])
        let model = drag.model
        let paused = await drag.targetExposures()
        XCTAssertEqual(paused, [1.0, 1.0])

        await continueAndRelease(model, at: 1.5)

        XCTAssertEqual(model.editor.adjustments.exposure, 1.5)
        let released = await drag.targetExposures()
        XCTAssertEqual(released, [1.5, 1.5])
        let writes = await drag.targetWrites()
        XCTAssertEqual(writes, 4, "Each target is written once for the pause and once for the release")

        model.editor.undo()
        await model.pendingBatchOperation?.value
        XCTAssertEqual(model.editor.adjustments.exposure, 1.0)
        let afterFirstUndo = await drag.targetExposures()
        XCTAssertEqual(afterFirstUndo, [1.0, 1.0])

        model.editor.undo()
        await model.pendingBatchOperation?.value
        XCTAssertEqual(model.editor.adjustments.exposure, 0)
        let afterSecondUndo = await drag.targetExposures()
        XCTAssertEqual(afterSecondUndo, [0.75, -0.5])
        let contrast = await drag.store.get(drag.targets[0]).contrast
        XCTAssertEqual(contrast, 10)
    }

    func testTargetsGetTheReleasedValueWhenTheDragPausedBackAtItsStart() async throws {
        let drag = try await makePausedDrag(values: [1.0, 0])
        let paused = await drag.targetWrites()
        XCTAssertEqual(paused, 0)

        await continueAndRelease(drag.model, at: 1.5)

        let released = await drag.targetExposures()
        XCTAssertEqual(released, [1.5, 1.5])
    }

    func testReleasingAPausedDragWithoutMovingSyncsOnlyOnce() async throws {
        let drag = try await makePausedDrag(values: [1.0])

        drag.model.editor.commitContinuousEdit()
        drag.model.editor.endAdjustmentGesture()
        await drag.model.pendingBatchOperation?.value

        let writes = await drag.targetWrites()
        XCTAssertEqual(writes, 2)
    }

    func testAPausedDragDoesNotSyncAgainAfterTheSelectionChanged() async throws {
        let drag = try await makePausedDrag(values: [1.0])
        drag.model.toggleMultiSelect(drag.targets[1])

        await continueAndRelease(drag.model, at: 1.5)

        XCTAssertEqual(drag.model.editor.adjustments.exposure, 1.5)
        let values = await drag.targetExposures()
        XCTAssertEqual(values, [1.0, 1.0])
        let writes = await drag.targetWrites()
        XCTAssertEqual(writes, 2)
    }

    func testAPausedDragDoesNotSyncAfterAnotherPhotoOpened() async throws {
        let drag = try await makePausedDrag(values: [1.0])
        let model = drag.model
        let next = try XCTUnwrap(model.photos.last?.id)
        model.requestSelectPhoto(next)
        await waitUntilAppCondition("the next photo to open") {
            await MainActor.run { model.editor.photo?.id == next }
        }
        // Even with several photos selected again, this drag started elsewhere.
        for id in drag.targets { model.toggleMultiSelect(id) }

        await continueAndRelease(model, at: 1.5)

        let values = await drag.targetExposures()
        XCTAssertEqual(values, [1.0, 1.0])
    }

    func testUndoLastBatchTransactionWithNothingToUndoReturnsNil() async throws {
        try seedPhotos(["DSC0001.ARW"])
        let services = try makeServices()
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let model = await makeModel(services: services, libraryID: library.id)

        let summary = await model.undoLastBatchTransaction()

        XCTAssertNil(summary)
    }
}
