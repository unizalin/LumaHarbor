import Foundation
import Localization
import PhotoLibraryCore
import RawProcessingCore

extension EditorSession {
    // MARK: - Saving

    internal func scheduleAutosave() {
        guard !isReadOnlyLibrary else {
            historyState.saveState = .failed(L10n.t("This drive is read-only, so edits can't be saved."))
            return
        }
        autosaveTask?.cancel()
        autosaveTask = Task { [weak self] in
            try? await Task.sleep(for: Self.autosaveDelay)
            guard !Task.isCancelled else { return }
            await self?.save()
        }
    }

    /// Writes the sidecar now. Also used by ⌘S and by "close photo".
    ///
    /// Only one write runs at a time, so an older value can never land after a
    /// newer one. A call made during a write waits, then writes what is on
    /// screen at that point, or nothing if the drive already has it.
    public func save() async {
        let session = saveSession
        while let running = adjustmentWrite {
            await running.task.value
            guard session == saveSession else { return }
        }
        guard let photo, let services, saveState.isDirty else { return }
        guard !isReadOnlyLibrary else {
            historyState.saveState = .failed(L10n.t("This drive is read-only, so edits can't be saved."))
            return
        }
        let adjustments = history.current
        historyState.saveState = .saving
        // Its own task, so cancelling the autosave delay can't cancel a write.
        let task = Task {
            let failure: Error?
            do {
                try await services.saveAdjustments(adjustments, photo)
                failure = nil
            } catch {
                failure = error
            }
            adjustmentWrite = nil
            guard session == saveSession else { return }
            if let failure {
                didFailToWrite(adjustments, error: failure)
            } else {
                didWrite(adjustments, for: photo.id)
            }
        }
        adjustmentWrite = (session, task)
        await task.value
    }

    /// The open photo's file changes while this is true, so no value on
    /// screen can count as saved yet.
    internal var isWritingAdjustments: Bool { adjustmentWrite?.session == saveSession }

    private func didWrite(_ adjustments: PhotoAdjustments, for photoID: PhotoID) {
        // True even if the user has moved on: this is what the file holds now.
        lastSavedAdjustments = adjustments
        // After an edit during the write, the state stays pending and the
        // autosave or flush that is waiting writes the newer value.
        guard history.current == adjustments else { return }
        autosaveTask?.cancel()
        autosaveTask = nil
        historyState.saveState = .saved(Date())
        onSaved?(photoID, !adjustments.isNeutral)
    }

    private func didFailToWrite(_ adjustments: PhotoAdjustments, error: Error) {
        if orderedSnapshotWrites, case .corruptSidecar(_, .some, _)? = error as? SidecarError {
            lastSavedAdjustments = nil
            if history.current != adjustments {
                historyState.saveState = .pending
                scheduleAutosave()
                alert = saveErrorAlert(for: error)
                return
            }
        }
        if history.current == lastSavedAdjustments {
            // Undone during the write, and the file still has the older value.
            autosaveTask?.cancel()
            autosaveTask = nil
            historyState.saveState = .unchanged
            return
        }
        // An edit during the write already has its own save on the way.
        guard saveState == .saving else { return }
        historyState.saveState = .failed(SafeErrorPresentation.message(for: error))
        alert = saveErrorAlert(for: error)
    }

    /// Writes everything the user has typed, and keeps writing until the sidecar
    /// matches what is actually on screen.
    ///
    /// Addendum §3.1: leaving a photo must not race the autosave debounce. The
    /// loop exists because the user can keep dragging while a write is in
    /// flight — reporting the first snapshot as "all saved" would lose whatever
    /// they did during it.
    ///
    /// Returns `false` when the edit is still unsaved, in which case the caller
    /// must stay exactly where it is.
    ///
    /// Overlapping calls share one flush. Two at once would keep replacing
    /// each other's save and report a failure for an edit that was written.
    @discardableResult
    public func flushPendingEdits() async -> Bool {
        while let running = activeFlushTask {
            guard await running.value else { return false }
            // An edit made after that flush finished its write needs another one.
            guard hasPendingWrites else { return true }
        }
        let task = Task {
            let flushed = await performFlush()
            // Cleared here, not by a caller, so no waiter can see a finished flush.
            activeFlushTask = nil
            return flushed
        }
        activeFlushTask = task
        return await task.value
    }

    /// Whether leaving now would drop an adjustment or snapshot of the open photo.
    public var hasPendingWrites: Bool {
        if continuousEdit != nil { return true }
        if saveState.isDirty || !unorderedSnapshotWrites.isEmpty { return true }
        guard let photoID = photo?.id else { return false }
        return snapshotWrites[photoID] != nil
    }

    private func performFlush() async -> Bool {
        guard orderedSnapshotWrites, let photoID = photo?.id else {
            // Snapshots go first, so nothing suspends between the last check
            // of the adjustments and the caller moving on.
            for write in unorderedSnapshotWrites.values { await write.value }
            return await flushPendingAdjustments()
        }
        for _ in 0..<Self.maximumFlushAttempts {
            guard await flushPendingAdjustments(), await flushSnapshotWrites(for: photoID) else { return false }
            // The user can keep editing while the snapshots are written.
            guard photo?.id == photoID, continuousEdit != nil || saveState.isDirty else { return true }
        }
        return false
    }

    private func flushPendingAdjustments() async -> Bool {
        // Leaving can come before the control reports the end of its drag.
        commitContinuousEdit()
        // The debounce is about to be redundant either way.
        autosaveTask?.cancel()
        autosaveTask = nil

        guard photo != nil, saveState.isDirty else { return true }

        if isReadOnlyLibrary {
            // Nothing can be written. Saying so here is what stops the caller
            // navigating away and dropping the edit on the floor.
            historyState.saveState = .failed(L10n.t("This drive is read-only, so edits can't be saved."))
            alert = EditorAlert(
                title: L10n.t("Couldn't save your edits"),
                message: L10n.t("This drive is read-only, so LumaHarbor can't write next to your photos."),
                nextStep: L10n.t("Unlock the drive, or copy the library somewhere writable, then try again.")
            )
            return false
        }

        // Bounded so a user who never stops dragging can't wedge the transition.
        for _ in 0..<Self.maximumFlushAttempts {
            guard saveState.isDirty else { return true }
            await save()
            if case .failed = saveState { return false }
            // A drag can go on during the write. Its value is not part of the
            // save state until it is committed.
            commitContinuousEdit()
            autosaveTask?.cancel()
            autosaveTask = nil
        }
        return !saveState.isDirty
    }

    /// Called when the drive comes back after being unplugged mid-edit.
    /// Spec §10: in-memory adjustments are kept and the save is retried.
    public func retrySaveAfterReconnect(isReadOnly: Bool) {
        isReadOnlyLibrary = isReadOnly
        guard !isReadOnly, saveState.isDirty else { return }
        Task { await save() }
    }

    internal func cancelPendingWork() {
        endFirstEdit(isInterrupted: true)
        firstEditSummary = nil
        stopCloudMeasurement()
        cloudAnchors = FirstEditLayerAnchors()
        cloudAngles = [:]
        cloudWaits = [:]
        resetSkyMask()
        settleTask?.cancel()
        autosaveTask?.cancel()
        histogramTask?.cancel()
        originalRenderTask?.cancel()
        dropCroppedOriginal()
        previewSubmissionTask?.cancel()
        focusLocationTask?.cancel()
        focusLocationTask = nil
        settleTask = nil
        autosaveTask = nil
        histogramTask = nil
        originalRenderTask = nil
        previewSubmissionTask = nil
        openingPreviewRequestID = nil
        settledPreviewRequestID = nil
    }
}
