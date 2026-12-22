import Foundation
import Localization
import PhotoLibraryCore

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
    public func save() async {
        guard let photo, let services, saveState.isDirty else { return }
        guard !isReadOnlyLibrary else {
            historyState.saveState = .failed(L10n.t("This drive is read-only, so edits can't be saved."))
            return
        }
        let adjustments = history.current
        saveOperationGeneration &+= 1
        let operationGeneration = saveOperationGeneration
        let photoID = photo.id
        historyState.saveState = .saving
        do {
            try await services.saveAdjustments(adjustments, photo)
            guard operationGeneration == saveOperationGeneration,
                  self.photo?.id == photoID,
                  history.current == adjustments else { return }
            lastSavedAdjustments = adjustments
            // Only report success once the atomic write actually returned.
            if history.current == adjustments {
                historyState.saveState = .saved(Date())
            }
            onSaved?(photo.id, !adjustments.isNeutral)
        } catch {
            guard operationGeneration == saveOperationGeneration, self.photo?.id == photoID else { return }
            if orderedSnapshotWrites, case .corruptSidecar(_, .some, _)? = error as? SidecarError {
                lastSavedAdjustments = nil
                if history.current != adjustments {
                    historyState.saveState = .pending
                    scheduleAutosave()
                    alert = saveErrorAlert(for: error)
                    return
                }
            }
            guard history.current == adjustments else { return }
            historyState.saveState = .failed(SafeErrorPresentation.message(for: error))
            alert = saveErrorAlert(for: error)
        }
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
        guard await flushPendingAdjustments() else { return false }
        return await flushSnapshotWrites(for: photoID)
    }

    private func flushPendingAdjustments() async -> Bool {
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
            switch saveState {
            case .failed:
                return false
            case .saved, .unchanged:
                return true
            case .pending, .saving:
                // `save()` only reports success when the snapshot it wrote is
                // still current; anything else means the edit moved under us.
                continue
            }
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
        resetSkyMask()
        settleTask?.cancel()
        autosaveTask?.cancel()
        histogramTask?.cancel()
        originalRenderTask?.cancel()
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
