import XCTest
@testable import PhotoLibraryCore
import PresetCore
import RawProcessingCore

/// Phase 3 Task 3.3: "Thumbnail multi-select and batch snapshot semantics."
/// `BatchAdjustmentSyncService` is the pure orchestration behind that --
/// snapshot the batch's target list and the source photo's own baseline at
/// gesture start (never re-reading live selection later), then at gesture
/// end sync only the fields that actually changed into every target's own
/// sidecar, preserving each target's own values for every other field.
final class BatchAdjustmentSyncServiceTests: XCTestCase {
    private actor Store {
        private var adjustments: [PhotoID: PhotoAdjustments]
        private(set) var saveCalls: [(PhotoID, PhotoAdjustments)] = []
        private var failingIDs: Set<PhotoID> = []

        init(_ seed: [PhotoID: PhotoAdjustments]) { adjustments = seed }

        func markFailing(_ id: PhotoID) { failingIDs.insert(id) }

        func load(_ id: PhotoID) throws -> PhotoAdjustments {
            if failingIDs.contains(id) { throw StoreError.loadFailed }
            return adjustments[id] ?? .neutral
        }

        func save(_ value: PhotoAdjustments, _ id: PhotoID) throws {
            if failingIDs.contains(id) { throw StoreError.saveFailed }
            adjustments[id] = value
            saveCalls.append((id, value))
        }

        func current(_ id: PhotoID) -> PhotoAdjustments { adjustments[id] ?? .neutral }
    }

    private enum StoreError: Error { case loadFailed, saveFailed }

    private func makeService(_ store: Store, cameraKelvin: [PhotoID: Double] = [:]) -> BatchAdjustmentSyncService {
        BatchAdjustmentSyncService(
            loadAdjustments: { try await store.load($0) },
            saveAdjustments: { try await store.save($0, $1) },
            cameraKelvin: { cameraKelvin[$0] }
        )
    }

    private actor Interleaver {
        private var hasArrived = false
        private var arrivedContinuation: CheckedContinuation<Void, Never>?
        private var isReleased = false
        private var releaseContinuation: CheckedContinuation<Void, Never>?

        /// Called from inside the paused operation: signals arrival,
        /// then suspends until `release()`.
        func arriveAndWaitForRelease() async {
            hasArrived = true
            arrivedContinuation?.resume()
            arrivedContinuation = nil
            guard !isReleased else { return }
            await withCheckedContinuation { releaseContinuation = $0 }
        }

        /// Called from the test: suspends until `arriveAndWaitForRelease()`
        /// has actually been entered by the other task.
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

    // MARK: - Temperature

    /// The stored value is relative to what each camera recorded, so the same
    /// Kelvin value is a different stored value on each photo.
    private func kelvin(_ adjustments: PhotoAdjustments, camera: Double) -> Double {
        camera + adjustments.temperature * WhiteBalancePresentation.kelvinPerStoredUnit
    }

    func testTemperatureEditGivesEveryTargetTheSameKelvinAndUndoRestoresEachOne() async throws {
        let source = PhotoID(), edited = PhotoID(), untouched = PhotoID()
        var own = PhotoAdjustments.neutral
        own.temperature = 3.25
        own.contrast = 20
        let store = Store([edited: own, untouched: .neutral])
        let service = makeService(store, cameraKelvin: [source: 6237, edited: 4612, untouched: 5946])
        var after = PhotoAdjustments.neutral
        after.temperature = 50 / WhiteBalancePresentation.kelvinPerStoredUnit
        after.tint = 4

        let transaction = await service.commitGesture(
            .init(sourcePhotoID: source, targetPhotoIDs: [edited, untouched], sourceBaseline: .neutral), sourceAfter: after,
            isReset: false
        )

        XCTAssertEqual(transaction.results, [edited: .success, untouched: .success])
        let first = await store.current(edited), second = await store.current(untouched)
        XCTAssertEqual(kelvin(first, camera: 4612), 6287, accuracy: 0.001)
        XCTAssertEqual(kelvin(second, camera: 5946), 6287, accuracy: 0.001)
        XCTAssertEqual([first.tint, second.tint], [4, 4])
        XCTAssertEqual(first.contrast, 20)

        let undone = await service.undo(transaction)
        XCTAssertEqual(undone.affected, 2)
        let restored = [await store.current(edited), await store.current(untouched)]
        XCTAssertEqual(restored, [own, .neutral])
    }

    func testTemperatureResetReturnsEveryTargetToItsOwnCameraValue() async {
        let source = PhotoID(), target = PhotoID()
        var warm = PhotoAdjustments.neutral
        warm.temperature = 10
        let store = Store([target: warm])
        // A reset does not need the files.
        let service = makeService(store)

        let transaction = await service.commitGesture(
            .init(sourcePhotoID: source, targetPhotoIDs: [target], sourceBaseline: warm), sourceAfter: .neutral,
            isReset: true
        )

        XCTAssertEqual(transaction.results[target], .success)
        let reset = await store.current(target)
        XCTAssertEqual(reset, .neutral)
        _ = await service.undo(transaction)
        let restored = await store.current(target)
        XCTAssertEqual(restored, warm)
    }

    func testSyncSettingsCopiesTheKelvinOfAPhotoWithoutATemperatureEdit() async {
        let source = PhotoID(), target = PhotoID()
        let store = Store([:])
        let service = makeService(store, cameraKelvin: [source: 6237, target: 4612])

        let transaction = await service.syncPatch(
            .extracting([.basicTemperature, .basicTint], from: .neutral), sourcePhotoID: source, targetPhotoIDs: [target]
        )

        XCTAssertEqual(transaction.results[target], .success)
        let synced = await store.current(target)
        XCTAssertEqual(kelvin(synced, camera: 4612), 6237, accuracy: 0.001)
    }

    /// While the source file is read for its Kelvin value, a newer operation
    /// must not write to a target that the older one overwrites afterwards.
    func testReadingTheSourceFileAlreadyReservesTheTargets() async throws {
        let source = PhotoID(), target = PhotoID()
        let store = Store([:])
        var exposed = PhotoAdjustments.neutral
        exposed.exposure = 1
        let earlier = await makeService(store).syncPatch(
            .extracting([.basicExposure], from: exposed), sourcePhotoID: source, targetPhotoIDs: [target]
        )
        let interleaver = Interleaver()
        let service = BatchAdjustmentSyncService(
            loadAdjustments: { try await store.load($0) },
            saveAdjustments: { try await store.save($0, $1) },
            cameraKelvin: { id in
                if id == source { await interleaver.arriveAndWaitForRelease() }
                return 5500
            }
        )
        var warm = exposed
        warm.temperature = 2
        let sync = Task { [warm] in
            await service.syncPatch(
                .extracting([.basicTemperature], from: warm), sourcePhotoID: source, targetPhotoIDs: [target]
            )
        }
        await interleaver.waitForArrival()
        let undo = await service.undo(earlier)
        await interleaver.release()
        let synced = await sync.value

        XCTAssertEqual(undo.failed, 1, "it backs off, so it can be tried again")
        XCTAssertEqual(synced.results[target], .success)
        let retried = await service.undo(earlier)
        XCTAssertEqual(retried.affected, 1, "the target is free again")
        let current = await store.current(target)
        XCTAssertEqual([current.exposure, current.temperature], [0, 2])
    }

    func testUndoSkipsATargetWhoseTemperatureWasEditedAfterTheSync() async throws {
        let source = PhotoID(), later = PhotoID(), plain = PhotoID(), unselected = PhotoID()
        var own = PhotoAdjustments.neutral
        own.temperature = 7
        let store = Store([unselected: own, plain: own])
        let service = makeService(store, cameraKelvin: [source: 5500, later: 5000, plain: 4500, unselected: 4000])
        var warm = PhotoAdjustments.neutral
        warm.temperature = 1_000 / WhiteBalancePresentation.kelvinPerStoredUnit
        let transaction = await service.syncPatch(
            .extracting([.basicTemperature], from: warm), sourcePhotoID: source, targetPhotoIDs: [later, plain]
        )
        var edited = await store.current(later)
        XCTAssertEqual(kelvin(edited, camera: 5000), 6500, accuracy: 0.001)
        edited.temperature += 1
        try await store.save(edited, later)

        let summary = await service.undo(transaction)

        XCTAssertEqual([summary.affected, summary.skipped, summary.failed], [1, 1, 0])
        let result = [await store.current(later), await store.current(plain), await store.current(unselected)]
        XCTAssertEqual(result, [edited, own, own])
    }

    /// The panel stops at 2000 K and 50000 K. So do the other photos.
    func testTheEndsOfTheKelvinRangeReachEveryTarget() async {
        let source = PhotoID(), target = PhotoID()
        let store = Store([:])
        let service = makeService(store, cameraKelvin: [source: 6237, target: 4612])
        for end in [WhiteBalancePresentation.minimumKelvin, WhiteBalancePresentation.maximumKelvin] {
            var after = PhotoAdjustments.neutral
            after.temperature = (end - 6237) / WhiteBalancePresentation.kelvinPerStoredUnit
            _ = await service.syncPatch(
                .extracting([.basicTemperature], from: after), sourcePhotoID: source, targetPhotoIDs: [target]
            )
            let synced = await store.current(target)
            XCTAssertEqual(kelvin(synced, camera: 4612), end, accuracy: 0.001)
        }
    }

    func testAPhotoWhoseCameraValueCannotBeReadFailsWithoutAPartialWrite() async {
        let source = PhotoID(), readable = PhotoID(), missing = PhotoID(), damaged = PhotoID()
        var after = PhotoAdjustments.neutral
        after.temperature = 2
        after.exposure = 1
        let patch = AdjustmentPatch.extracting([.basicTemperature, .basicExposure], from: after)
        let store = Store([:])
        let targets: Set = [readable, missing, damaged]

        let transaction = await makeService(store, cameraKelvin: [source: 5500, readable: 5000, damaged: 0])
            .syncPatch(patch, sourcePhotoID: source, targetPhotoIDs: targets)
        XCTAssertEqual(transaction.results[readable], .success)
        for id in [missing, damaged] {
            guard case .failure = transaction.results[id] else { return XCTFail("must report the failure") }
        }
        let written = await store.saveCalls.map(\.0)
        XCTAssertEqual(written, [readable])

        let noSource = await makeService(store, cameraKelvin: [readable: 5000])
            .syncPatch(patch, sourcePhotoID: source, targetPhotoIDs: [readable])
        XCTAssertNotEqual(noSource.results[readable], .success)

        // Other fields do not need the files.
        let exposure = await makeService(store)
            .syncPatch(.extracting([.basicExposure], from: after), sourcePhotoID: source, targetPhotoIDs: targets)
        XCTAssertTrue(exposure.results.values.allSatisfy { $0 == .success })
    }

    // MARK: - Gesture start snapshots selected targets

    func testBeginGestureSnapshotsTheTargetListExcludingTheSourcePhoto() async {
        let source = PhotoID()
        let targetA = PhotoID()
        let targetB = PhotoID()
        let service = makeService(Store([:]))

        // Selection sets sometimes include the currently-open photo itself
        // (it's still "selected" in the grid) -- the source is never its
        // own sync target.
        await service.beginGesture(sourcePhotoID: source, targetPhotoIDs: [source, targetA, targetB], sourceBaseline: .neutral)

        let hasGesture = await service.hasActiveGesture
        XCTAssertTrue(hasGesture)
        let targets = await service.currentTargetPhotoIDs
        XCTAssertEqual(Set(targets), [targetA, targetB])
    }

    func testCommitGestureWithNoActiveGestureReturnsNil() async {
        let service = makeService(Store([:]))
        let result = await service.commitGesture(sourceAfter: .neutral)
        XCTAssertNil(result)
    }

    func testCommitGestureClearsTheActiveGestureSoAnUnrelatedSecondCommitReturnsNil() async {
        let source = PhotoID()
        let target = PhotoID()
        let service = makeService(Store([target: .neutral]))
        var baseline = PhotoAdjustments.neutral
        baseline.exposure = 0
        var after = baseline
        after.exposure = 1

        await service.beginGesture(sourcePhotoID: source, targetPhotoIDs: [target], sourceBaseline: baseline)
        _ = await service.commitGesture(sourceAfter: after)

        let second = await service.commitGesture(sourceAfter: after)
        XCTAssertNil(second, "a commit with no preceding beginGesture must not silently re-sync the last gesture")
    }

    // MARK: - Selection changes mid-drag do not change the current batch target list

    func testSelectionChangesAfterBeginGestureDoNotChangeTheFrozenTargetList() async {
        let source = PhotoID()
        let targetA = PhotoID()
        let targetB = PhotoID()
        let targetC = PhotoID()
        let store = Store([targetA: .neutral, targetB: .neutral, targetC: .neutral])
        let service = makeService(store)
        let baseline = PhotoAdjustments.neutral
        var after = baseline
        after.exposure = 1

        var liveSelection: Set<PhotoID> = [targetA, targetB]
        await service.beginGesture(sourcePhotoID: source, targetPhotoIDs: liveSelection, sourceBaseline: baseline)
        // The user's selection in the grid changes mid-drag -- this must
        // never retarget an already-started gesture.
        liveSelection = [targetC]

        let transaction = await service.commitGesture(sourceAfter: after)

        XCTAssertEqual(Set(transaction?.targetPhotoIDs ?? []), [targetA, targetB])
        let saveCalls = await store.saveCalls
        XCTAssertEqual(Set(saveCalls.map(\.0)), [targetA, targetB], "only the targets frozen at begin-time may ever be written to")
    }

    func testConsecutiveGesturesEachUseTheirOwnFrozenTargetList() async {
        let source = PhotoID()
        let targetA = PhotoID()
        let targetB = PhotoID()
        let store = Store([targetA: .neutral, targetB: .neutral])
        let service = makeService(store)
        var first = PhotoAdjustments.neutral
        first.exposure = 1

        await service.beginGesture(sourcePhotoID: source, targetPhotoIDs: [targetA], sourceBaseline: .neutral)
        let firstTransaction = await service.commitGesture(sourceAfter: first)
        XCTAssertEqual(Set(firstTransaction?.targetPhotoIDs ?? []), [targetA])

        var second = first
        second.contrast = 20
        await service.beginGesture(sourcePhotoID: source, targetPhotoIDs: [targetB], sourceBaseline: first)
        let secondTransaction = await service.commitGesture(sourceAfter: second)
        XCTAssertEqual(Set(secondTransaction?.targetPhotoIDs ?? []), [targetB])

        let saveCalls = await store.saveCalls
        XCTAssertEqual(saveCalls.map(\.0), [targetA, targetB], "each gesture's own writes must stay scoped to its own frozen targets")
    }

    // MARK: - Only modified field IDs are synchronized

    func testCommitGestureWithNoActualChangeWritesNothing() async {
        let source = PhotoID()
        let target = PhotoID()
        let store = Store([target: .neutral])
        let service = makeService(store)

        await service.beginGesture(sourcePhotoID: source, targetPhotoIDs: [target], sourceBaseline: .neutral)
        let transaction = await service.commitGesture(sourceAfter: .neutral)

        XCTAssertEqual(transaction?.modifiedFieldIDs, [])
        let saveCalls = await store.saveCalls
        XCTAssertTrue(saveCalls.isEmpty)
    }

    func testSyncPatchReplacesBrushMasksAndUndoHonorsConflictGuard() async throws {
        let source = PhotoID()
        let target = PhotoID()
        let oldMask = BrushMask(name: "old")
        let newMask = BrushMask(name: "new")
        let store = Store([target: PhotoAdjustments(brushMasks: [oldMask])])
        let service = makeService(store)

        let transaction = await service.syncPatch(
            AdjustmentPatch(), sourcePhotoID: source, targetPhotoIDs: [target], brushMasks: [newMask]
        )
        XCTAssertTrue(transaction.brushMasksChanged)
        let syncedMasks = await store.current(target).brushMasks
        XCTAssertEqual(syncedMasks, [newMask])

        // An unrelated target edit after sync makes the brush field stale;
        // guarded undo must leave that newer value untouched.
        try await store.save(PhotoAdjustments(brushMasks: [BrushMask(name: "newer")]), target)
        let summary = await service.undo(transaction)
        XCTAssertEqual(summary.skipped, 1)
        let currentNames = await store.current(target).brushMasks.map(\.name)
        XCTAssertEqual(currentNames, ["newer"])
    }

    func testAutoSyncAndUndoKeepTheTargetsSpatialAdjustments() async throws {
        let source = PhotoID()
        let target = PhotoID()
        let sourceMask = BrushMask(name: "source")
        let targetMask = BrushMask(name: "target")
        var targetOwn = PhotoAdjustments.neutral
        targetOwn.localAdjustments = [LocalAdjustment(kind: .brush)]
        targetOwn.brushMasks = [targetMask]
        let store = Store([target: targetOwn])
        let service = makeService(store)
        var after = PhotoAdjustments.neutral
        after.brushMasks = [sourceMask]
        after.exposure = 1.5
        after.localAdjustments = [LocalAdjustment(kind: .radialGradient)]
        after.geometry.rotationDegrees = 90

        await service.beginGesture(sourcePhotoID: source, targetPhotoIDs: [target], sourceBaseline: .neutral)
        let committed = await service.commitGesture(sourceAfter: after)
        let transaction = try XCTUnwrap(committed)
        XCTAssertFalse(transaction.brushMasksChanged)
        let synced = await store.current(target)
        XCTAssertEqual(synced.brushMasks, [targetMask])
        XCTAssertEqual(synced.geometry, targetOwn.geometry)
        XCTAssertEqual(synced.exposure, 1.5)
        XCTAssertEqual(synced.localAdjustments, targetOwn.localAdjustments)

        let undo = await service.undo(transaction)
        XCTAssertEqual(undo.affected, 1)
        let reverted = await store.current(target)
        XCTAssertEqual(reverted.brushMasks, [targetMask])
        XCTAssertEqual(reverted.localAdjustments, targetOwn.localAdjustments)
    }

    func testCommitGestureSyncsOnlyTheModifiedFieldsPreservingEachTargetsOwnOtherValues() async throws {
        let source = PhotoID()
        let target = PhotoID()
        var targetOwn = PhotoAdjustments.neutral
        targetOwn.contrast = 20 // the target's own, unrelated edit
        let store = Store([target: targetOwn])
        let service = makeService(store)

        var baseline = PhotoAdjustments.neutral
        baseline.exposure = 0
        var after = baseline
        after.exposure = 1.5 // the only field this drag actually changed

        await service.beginGesture(sourcePhotoID: source, targetPhotoIDs: [target], sourceBaseline: baseline)
        let committed = await service.commitGesture(sourceAfter: after)
        let transaction = try XCTUnwrap(committed)

        XCTAssertEqual(transaction.modifiedFieldIDs, [.basicExposure])
        let updated = await store.current(target)
        XCTAssertEqual(updated.exposure, 1.5, "the synced field must land at the source's own new value")
        XCTAssertEqual(updated.contrast, 20, "a field this drag never touched must keep the target's own value")
    }

    func testCommitGestureRecordsBeforeAndAfterPatchesPerTarget() async throws {
        let source = PhotoID()
        let target = PhotoID()
        var targetOwn = PhotoAdjustments.neutral
        targetOwn.exposure = -0.5 // the target's own prior exposure, about to be overwritten
        let store = Store([target: targetOwn])
        let service = makeService(store)

        let baseline = PhotoAdjustments.neutral
        var after = baseline
        after.exposure = 2.0

        await service.beginGesture(sourcePhotoID: source, targetPhotoIDs: [target], sourceBaseline: baseline)
        let committed = await service.commitGesture(sourceAfter: after)
        let transaction = try XCTUnwrap(committed)

        XCTAssertEqual(transaction.before[target]?.basic?.exposure, -0.5, "before must record the target's own prior value, not the source's")
        XCTAssertEqual(transaction.after[target]?.basic?.exposure, 2.0)
        XCTAssertEqual(transaction.results[target], .success)
    }

    func testCommitGestureContinuesToOtherTargetsWhenOneFailsAndRecordsTheFailure() async throws {
        let source = PhotoID()
        let goodTarget = PhotoID()
        let badTarget = PhotoID()
        let store = Store([goodTarget: .neutral, badTarget: .neutral])
        await store.markFailing(badTarget)
        let service = makeService(store)

        let baseline = PhotoAdjustments.neutral
        var after = baseline
        after.exposure = 1

        await service.beginGesture(sourcePhotoID: source, targetPhotoIDs: [goodTarget, badTarget], sourceBaseline: baseline)
        let committed = await service.commitGesture(sourceAfter: after)
        let transaction = try XCTUnwrap(committed)

        XCTAssertEqual(transaction.results[goodTarget], .success)
        if case .failure? = transaction.results[badTarget] {
            // expected
        } else {
            XCTFail("expected .failure for the target whose save throws, got \(String(describing: transaction.results[badTarget]))")
        }
        let updatedGood = await store.current(goodTarget)
        XCTAssertEqual(updatedGood.exposure, 1, "a failure on one target must not stop the others from syncing")
    }

    // MARK: - Task 3.4: compound batch undo (revert = write `before[id]` back)

    func testUndoRevertsEveryTargetToItsOwnPriorValueOnFullSuccess() async throws {
        let source = PhotoID()
        let targetA = PhotoID()
        let targetB = PhotoID()
        var targetAOwn = PhotoAdjustments.neutral
        targetAOwn.exposure = -0.5
        targetAOwn.contrast = 20 // unrelated field, must survive the undo too
        let store = Store([targetA: targetAOwn, targetB: .neutral])
        let service = makeService(store)

        let baseline = PhotoAdjustments.neutral
        var after = baseline
        after.exposure = 1.5

        await service.beginGesture(sourcePhotoID: source, targetPhotoIDs: [targetA, targetB], sourceBaseline: baseline)
        let committed = await service.commitGesture(sourceAfter: after)
        let transaction = try XCTUnwrap(committed)

        let summary = await service.undo(transaction)

        XCTAssertEqual(summary.affected, 2)
        XCTAssertEqual(summary.failed, 0)
        XCTAssertEqual(summary.skipped, 0)
        let revertedA = await store.current(targetA)
        XCTAssertEqual(revertedA.exposure, -0.5, "target A's own prior exposure must come back")
        XCTAssertEqual(revertedA.contrast, 20, "an unrelated field must survive the undo, same as it survived the original sync")
        let revertedB = await store.current(targetB)
        XCTAssertEqual(revertedB.exposure, 0)
    }

    /// Partial failure: a target the original sync never actually wrote to
    /// (its own load/save was already broken) has nothing to revert --
    /// undo must not touch it, and must not count it as a failure of its
    /// own.
    private func syncLuminance40(to target: PhotoID, in store: Store) async -> (BatchAdjustmentSyncService, BatchAdjustmentTransaction) {
        let service = makeService(store)
        let transaction = await service.syncPatch(
            AdjustmentPatch(noiseReduction: NoiseReductionPatch(luminanceAmount: 40)),
            sourcePhotoID: PhotoID(), targetPhotoIDs: [target]
        )
        return (service, transaction)
    }

    func testUndoRestoresTheOldNoiseReductionLook() async throws {
        let target = PhotoID()
        let old = PhotoAdjustments(noiseReduction: NoiseReduction(
            luminanceAmount: 30, colorAmount: 10, algorithmVersion: NoiseReduction.legacyAlgorithmVersion
        ))
        let store = Store([target: old])
        let (service, transaction) = await syncLuminance40(to: target, in: store)
        let synced = await store.current(target)
        XCTAssertEqual(synced.noiseReduction, NoiseReduction(luminanceAmount: 40, colorAmount: 10))

        let summary = await service.undo(transaction)
        XCTAssertEqual(summary.affected, 1)
        let restored = await store.current(target)
        XCTAssertEqual(restored, old)
    }

    func testUndoKeepsALaterColorNoiseReductionEditOnTheCurrentAlgorithm() async throws {
        let target = PhotoID()
        let store = Store([target: PhotoAdjustments(noiseReduction: NoiseReduction(
            luminanceAmount: 30, colorAmount: 10, algorithmVersion: NoiseReduction.legacyAlgorithmVersion
        ))])
        let (service, transaction) = await syncLuminance40(to: target, in: store)
        var edited = await store.current(target)
        edited.noiseReduction.colorAmount = 50
        try await store.save(edited, target)

        let summary = await service.undo(transaction)
        XCTAssertEqual(summary.affected, 1)
        let restored = await store.current(target)
        XCTAssertEqual(restored.noiseReduction, NoiseReduction(luminanceAmount: 30, colorAmount: 50))
    }

    /// Pasting an old edit and then changing its color must not block undo.
    func testUndoOfAPastedOldNoiseReductionSurvivesAnUnrelatedChange() async throws {
        let target = PhotoID()
        let store = Store([target: .neutral])
        let service = makeService(store)
        let old = PhotoAdjustments(noiseReduction: NoiseReduction(
            luminanceAmount: 30, algorithmVersion: NoiseReduction.legacyAlgorithmVersion
        ))
        let transaction = await service.syncPatch(
            .extracting([.noiseReductionLuminanceAmount], from: old), sourcePhotoID: PhotoID(), targetPhotoIDs: [target]
        )
        var edited = await store.current(target)
        XCTAssertEqual(edited.noiseReduction, old.noiseReduction)
        edited.noiseReduction.colorAmount = 50
        try await store.save(edited, target)

        let summary = await service.undo(transaction)
        XCTAssertEqual(summary.affected, 1)
        let restored = await store.current(target)
        XCTAssertEqual(restored.noiseReduction, NoiseReduction(colorAmount: 50))
    }

    func testUndoSkipsTargetsThatFailedTheOriginalSync() async throws {
        let source = PhotoID()
        let goodTarget = PhotoID()
        let badTarget = PhotoID()
        let store = Store([goodTarget: .neutral, badTarget: .neutral])
        await store.markFailing(badTarget)
        let service = makeService(store)

        let baseline = PhotoAdjustments.neutral
        var after = baseline
        after.exposure = 1

        await service.beginGesture(sourcePhotoID: source, targetPhotoIDs: [goodTarget, badTarget], sourceBaseline: baseline)
        let committed = await service.commitGesture(sourceAfter: after)
        let transaction = try XCTUnwrap(committed)

        let summary = await service.undo(transaction)

        XCTAssertEqual(summary.affected, 1, "only the target the original sync actually wrote to needs reverting")
        XCTAssertEqual(summary.skipped, 1, "a target the original sync never touched must not be touched by undo either")
        XCTAssertEqual(summary.failed, 0)
    }

    /// Undo after partial failure, the other direction: the revert write
    /// itself can fail (e.g. the target became unwritable in between) --
    /// tallied distinctly from `skipped`, and the target's sidecar must be
    /// left exactly as the original sync left it, never half-written.
    func testUndoTalliesFailedWhenTheTargetBecomesUnwritableBeforeTheRevertRuns() async throws {
        let source = PhotoID()
        let target = PhotoID()
        let store = Store([target: .neutral])
        let service = makeService(store)

        let baseline = PhotoAdjustments.neutral
        var after = baseline
        after.exposure = 1

        await service.beginGesture(sourcePhotoID: source, targetPhotoIDs: [target], sourceBaseline: baseline)
        let committed = await service.commitGesture(sourceAfter: after)
        let transaction = try XCTUnwrap(committed)
        await store.markFailing(target)

        let summary = await service.undo(transaction)

        XCTAssertEqual(summary.affected, 0)
        XCTAssertEqual(summary.failed, 1)
        let unchanged = await store.current(target)
        XCTAssertEqual(unchanged.exposure, 1, "a failed undo write must leave the target exactly as the original sync left it")
    }

    /// Independent review of Task 3.4: `undo(_:)` merged `before[target]`
    /// back onto the target's *current* adjustments without ever checking
    /// whether the target's synced fields still held what the sync wrote --
    /// a target edited (directly, or by a later batch sync) on the very
    /// same field between the original sync and this undo would have that
    /// later, deliberate edit silently discarded.
    func testUndoDoesNotOverwriteAFieldTheTargetHasBeenEditedOnSinceTheSync() async throws {
        let source = PhotoID()
        let target = PhotoID()
        let store = Store([target: .neutral])
        let service = makeService(store)

        let baseline = PhotoAdjustments.neutral
        var after = baseline
        after.exposure = 1.5

        await service.beginGesture(sourcePhotoID: source, targetPhotoIDs: [target], sourceBaseline: baseline)
        let committed = await service.commitGesture(sourceAfter: after)
        let transaction = try XCTUnwrap(committed)

        // The user opens the target directly and edits the very same field
        // the sync touched, after the sync but before the undo.
        var manuallyEdited = PhotoAdjustments.neutral
        manuallyEdited.exposure = 2.5
        try await store.save(manuallyEdited, target)

        let summary = await service.undo(transaction)

        XCTAssertEqual(summary.affected, 0, "the target must not be reverted once it's been edited on the synced field since the sync")
        XCTAssertEqual(summary.skipped, 1)
        let current = await store.current(target)
        XCTAssertEqual(current.exposure, 2.5, "the user's later manual edit must survive the undo")
    }

    /// The same protection, but scoped to only the field that actually
    /// conflicts -- a target edited on an *unrelated* field since the sync
    /// must still have the synced field reverted normally.
    func testUndoStillRevertsWhenTheTargetWasOnlyEditedOnAnUnrelatedFieldSinceTheSync() async throws {
        let source = PhotoID()
        let target = PhotoID()
        let store = Store([target: .neutral])
        let service = makeService(store)

        let baseline = PhotoAdjustments.neutral
        var after = baseline
        after.exposure = 1.5

        await service.beginGesture(sourcePhotoID: source, targetPhotoIDs: [target], sourceBaseline: baseline)
        let committed = await service.commitGesture(sourceAfter: after)
        let transaction = try XCTUnwrap(committed)

        // An unrelated field edited on the target since the sync -- must not
        // block the revert of the field the sync actually touched.
        var edited = PhotoAdjustments.neutral
        edited.exposure = 1.5 // still exactly what the sync wrote
        edited.contrast = 20 // the target's own, unrelated new edit
        try await store.save(edited, target)

        let summary = await service.undo(transaction)

        XCTAssertEqual(summary.affected, 1)
        XCTAssertEqual(summary.skipped, 0)
        let current = await store.current(target)
        XCTAssertEqual(current.exposure, 0, "the synced field must still revert when untouched since the sync")
        XCTAssertEqual(current.contrast, 20, "an unrelated later edit must survive the undo")
    }

    /// Independent review of Task 3.4's own independent-review fix round,
    /// Finding 2: `commitGesture`/`undo` each run a target's own
    /// `load → merge → save` cycle across several `await` points -- actor
    /// isolation guarantees only one call's *unsuspended* code runs at a
    /// time, not that a whole such cycle is atomic against another call
    /// into this same actor that starts while the first is suspended. A
    /// rendezvous (`Interleaver` below) deterministically forces the
    /// interleaving a real timing race would only sometimes produce: a
    /// second batch sync (T2) is paused *inside* its own `loadAdjustments`
    /// call for `target`, `undo` (of an earlier transaction T1, sharing the
    /// same target) is driven to completion while T2 is still suspended
    /// there, then T2 is released to finish. Without `targetsInFlight`,
    /// `undo`'s own load would have raced ahead of T2's paused one, read
    /// the pre-T2 value, and its later `saveAdjustments` would have landed
    /// *after* T2's own save -- silently erasing T2's result.
    func testUndoDoesNotRaceAConcurrentCommitGestureOnTheSameTarget() async throws {
        let source = PhotoID()
        let target = PhotoID()
        let store = Store([target: .neutral])

        // T1: an ordinary, ungated sync that produces the transaction this
        // test will later undo.
        let setupService = makeService(store)
        let baseline = PhotoAdjustments.neutral
        var afterT1 = baseline
        afterT1.exposure = 1.5
        await setupService.beginGesture(sourcePhotoID: source, targetPhotoIDs: [target], sourceBaseline: baseline)
        let committedT1 = await setupService.commitGesture(sourceAfter: afterT1)
        let transaction = try XCTUnwrap(committedT1)

        // A second service instance sharing the same store/target, standing
        // in for "another in-flight batch sync (T2)" -- gated so its own
        // load for `target` pauses on command.
        let interleaver = Interleaver()
        let service = BatchAdjustmentSyncService(
            loadAdjustments: { id in
                if id == target { await interleaver.arriveAndWaitForRelease() }
                return try await store.load(id)
            },
            saveAdjustments: { value, id in try await store.save(value, id) },
            cameraKelvin: { _ in nil }
        )
        var afterT2 = afterT1
        afterT2.contrast = 20 // a field T1 never touched
        await service.beginGesture(sourcePhotoID: source, targetPhotoIDs: [target], sourceBaseline: afterT1)

        let t2Task = Task { await service.commitGesture(sourceAfter: afterT2) }
        await interleaver.waitForArrival() // T2 is now paused inside its own load for `target`.

        let undoSummary = await service.undo(transaction)

        await interleaver.release()
        let t2Result = await t2Task.value
        let t2Transaction = try XCTUnwrap(t2Result)

        XCTAssertEqual(undoSummary.affected, 0, "undo must back off rather than race T2's in-flight write")
        XCTAssertEqual(undoSummary.failed, 1)
        XCTAssertEqual(t2Transaction.results[target], .success, "T2 itself must still complete normally once released")
        let final = await store.current(target)
        XCTAssertEqual(final.contrast, 20, "T2's own sync must land")
        XCTAssertEqual(final.exposure, 1.5, "T1's value (T2's own baseline) must survive -- not clobbered by undo racing in")
    }

    func testUndoOfATransactionWithNoModifiedFieldsIsANoOp() async throws {
        let source = PhotoID()
        let target = PhotoID()
        let service = makeService(Store([target: .neutral]))

        await service.beginGesture(sourcePhotoID: source, targetPhotoIDs: [target], sourceBaseline: .neutral)
        let committed = await service.commitGesture(sourceAfter: .neutral) // no actual change
        let transaction = try XCTUnwrap(committed)

        let summary = await service.undo(transaction)

        XCTAssertEqual(summary.affected, 0)
        XCTAssertEqual(summary.failed, 0)
        XCTAssertEqual(summary.skipped, 0)
    }

    // MARK: - Phase 2.2: syncPatch (explicit "Sync to Selected Photos", spec §6.2)

    /// `syncPatch` is the explicit-action sibling of `commitGesture` -- given
    /// an already-built patch (e.g. a copied `AdjustmentClipboard`'s global
    /// fields) instead of a diffed gesture, it must still only touch exactly
    /// the patch's own fields on each target, preserving everything else
    /// that target already had.
    func testSyncPatchWritesExactlyThePatchedFieldToEveryTargetAndKeepsTheirOwnOtherFields() async {
        let source = PhotoID()
        let targetA = PhotoID()
        let targetB = PhotoID()
        var targetAOwn = PhotoAdjustments.neutral
        targetAOwn.contrast = 20
        let store = Store([targetA: targetAOwn, targetB: .neutral])
        let service = makeService(store)

        var patchSource = PhotoAdjustments.neutral
        patchSource.exposure = 1.5
        let patch = AdjustmentPatch.extracting([.basicExposure], from: patchSource)

        _ = await service.syncPatch(patch, sourcePhotoID: source, targetPhotoIDs: [targetA, targetB])

        let savedA = await store.current(targetA)
        let savedB = await store.current(targetB)
        XCTAssertEqual(savedA.exposure, 1.5)
        XCTAssertEqual(savedA.contrast, 20, "target A's own unrelated edit must survive the sync")
        XCTAssertEqual(savedB.exposure, 1.5)
    }

    /// One target failing to load/save must not stop the others, the same
    /// fault-tolerance `commitGesture` already has.
    func testSyncPatchContinuesToOtherTargetsWhenOneFails() async {
        let source = PhotoID()
        let targetA = PhotoID()
        let targetB = PhotoID()
        let store = Store([targetA: .neutral, targetB: .neutral])
        await store.markFailing(targetA)
        let service = makeService(store)

        var patchSource = PhotoAdjustments.neutral
        patchSource.exposure = 1.5
        let patch = AdjustmentPatch.extracting([.basicExposure], from: patchSource)

        let transaction = await service.syncPatch(patch, sourcePhotoID: source, targetPhotoIDs: [targetA, targetB])

        if case .failure = transaction.results[targetA] {} else {
            XCTFail("target A must be reported as a failure, not silently dropped")
        }
        XCTAssertEqual(transaction.results[targetB], .success, "target B must still succeed despite target A's failure")
        let savedB = await store.current(targetB)
        XCTAssertEqual(savedB.exposure, 1.5)
    }

    /// `syncPatch` never treats `sourcePhotoID` as its own target, mirroring
    /// `beginGesture`'s own defensive exclusion.
    func testSyncPatchExcludesTheSourcePhotoFromItsOwnTargetList() async {
        let source = PhotoID()
        let target = PhotoID()
        let service = makeService(Store([target: .neutral]))
        let patch = AdjustmentPatch.extracting([.basicExposure], from: .neutral)

        let transaction = await service.syncPatch(patch, sourcePhotoID: source, targetPhotoIDs: [source, target])

        XCTAssertEqual(Set(transaction.targetPhotoIDs), [target])
    }

    /// W2-1: a sky mask syncs as parameters; each target rebuilds its own
    /// coarse mask from its own file at render time.
    func testSpatialSyncCarriesSkyMasksAndUndoRestoresTargets() async throws {
        let source = PhotoID()
        let target = PhotoID()
        let sky = LocalAdjustment(kind: .sky, opacity: 80, adjustments: .init(exposure: -0.4))
        var combined = LocalAdjustment(kind: .radialGradient, adjustments: .init(exposure: 1))
        combined.appendComponent(LocalMaskComponent(kind: .sky, operation: .intersect))
        let store = Store([target: .neutral])
        let service = makeService(store)

        let transaction = await service.syncPatch(
            AdjustmentPatch(), sourcePhotoID: source, targetPhotoIDs: [target],
            geometry: nil, localAdjustments: [sky, combined]
        )
        XCTAssertEqual(transaction.results, [target: .success])
        let synced = await store.current(target)
        XCTAssertEqual(synced.localAdjustments, [sky, combined])
        XCTAssertEqual(synced.localAdjustments.last?.components?.last?.kind, .sky)

        _ = await service.undo(transaction)
        let restored = await store.current(target)
        XCTAssertTrue(restored.localAdjustments.isEmpty)
    }

    func testSpatialSyncKeepsEachLocalAdjustmentsBlendVersion() async throws {
        let source = PhotoID()
        let target = PhotoID()
        var legacy = LocalAdjustment(kind: .radialGradient, opacity: 50, adjustments: .init(exposure: 1))
        legacy.blendVersion = LocalAdjustment.legacyBlendVersion
        let linear = LocalAdjustment(kind: .brush, opacity: 30)
        let store = Store([target: .neutral])
        let service = makeService(store)

        let transaction = await service.syncPatch(
            AdjustmentPatch(), sourcePhotoID: source, targetPhotoIDs: [target],
            geometry: nil, localAdjustments: [legacy, linear]
        )
        XCTAssertEqual(transaction.results, [target: .success])
        let synced = await store.current(target)
        XCTAssertEqual(
            synced.localAdjustments.map(\.blendVersion),
            [LocalAdjustment.legacyBlendVersion, LocalAdjustment.currentBlendVersion]
        )
    }

    /// The transaction `syncPatch` returns must be revertible through the
    /// exact same `undo(_:)` a gesture-produced transaction uses -- no
    /// second undo code path for the explicit-action case.
    func testSpatialOnlySyncCanClearLocalAdjustmentsAndUndoSkipsASubsequentCropEdit() async throws {
        let source = PhotoID()
        let firstTarget = PhotoID()
        let secondTarget = PhotoID()
        var before = PhotoAdjustments.neutral
        before.localAdjustments = [LocalAdjustment(kind: .spotHeal)]
        let crop = GeometryAdjustments(crop: NormalizedCropRect(x: 0, y: 0, width: 0.5, height: 0.5))
        let store = Store([firstTarget: before, secondTarget: before])
        let service = makeService(store)

        let transaction = await service.syncPatch(
            AdjustmentPatch(), sourcePhotoID: source, targetPhotoIDs: [firstTarget, secondTarget],
            geometry: crop, localAdjustments: []
        )
        XCTAssertEqual(transaction.results, [firstTarget: .success, secondTarget: .success])
        let synced = await store.current(firstTarget)
        XCTAssertEqual(synced.geometry, crop)
        XCTAssertTrue(synced.localAdjustments.isEmpty)

        var later = synced
        later.geometry.flipHorizontal = true
        try await store.save(later, secondTarget)
        let summary = await service.undo(transaction)
        XCTAssertEqual(summary.affected, 1)
        XCTAssertEqual(summary.skipped, 1)
        XCTAssertEqual(summary.failed, 0)
        let firstRestored = await store.current(firstTarget)
        let secondRestored = await store.current(secondTarget)
        XCTAssertEqual(firstRestored, before)
        XCTAssertEqual(secondRestored, later)
    }

    func testSyncPatchTransactionIsUndoableTheSameWayAGestureCommitIs() async {
        let source = PhotoID()
        let target = PhotoID()
        var targetOwn = PhotoAdjustments.neutral
        targetOwn.exposure = 0.2
        let store = Store([target: targetOwn])
        let service = makeService(store)

        var patchSource = PhotoAdjustments.neutral
        patchSource.exposure = 1.5
        let patch = AdjustmentPatch.extracting([.basicExposure], from: patchSource)

        let transaction = await service.syncPatch(patch, sourcePhotoID: source, targetPhotoIDs: [target])
        let afterSync = await store.current(target)
        XCTAssertEqual(afterSync.exposure, 1.5)

        let summary = await service.undo(transaction)

        XCTAssertEqual(summary.affected, 1)
        XCTAssertEqual(summary.failed, 0)
        let afterUndo = await store.current(target)
        XCTAssertEqual(afterUndo.exposure, 0.2, "undo must restore the target's own pre-sync value")
    }
}
