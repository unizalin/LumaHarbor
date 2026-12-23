import Foundation
import Localization
import PhotoLibraryCore
import PresetCore
import RawProcessingCore

extension EditorSession {
    // MARK: - Snapshots & Professional Preview

    /// Captures the current adjustments as a new snapshot (spec §6.6).
    public func createSnapshot(name: String) {
        guard !snapshotEditingSuspended, let photo else { return }
        activeBrushMaskGesture = nil
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let snapshotName = trimmed.isEmpty
            ? String(format: L10n.t("Snapshot %d"), snapshots.count + 1)
            : trimmed
        let snapshot = EditSnapshot(name: snapshotName, adjustments: history.current)
        snapshots.append(snapshot)
        invalidateEyedropperInteraction()
        persistSnapshots(for: photo)
    }

    /// Renames an existing snapshot by ID.
    public func renameSnapshot(id: UUID, newName: String) {
        guard !snapshotEditingSuspended, let photo,
              let index = snapshots.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        activeBrushMaskGesture = nil
        snapshots[index].name = trimmed
        persistSnapshots(for: photo)
    }

    /// Duplicates an existing snapshot.
    public func duplicateSnapshot(id: UUID) {
        guard !snapshotEditingSuspended, let photo,
              let snapshot = snapshots.first(where: { $0.id == id }) else { return }
        activeBrushMaskGesture = nil
        let copy = EditSnapshot(
            name: "\(snapshot.name) \(L10n.t("Copy"))",
            adjustments: snapshot.adjustments
        )
        snapshots.append(copy)
        persistSnapshots(for: photo)
    }

    /// Deletes a snapshot by ID.
    public func deleteSnapshot(id: UUID) {
        guard !snapshotEditingSuspended, let photo,
              let index = snapshots.firstIndex(where: { $0.id == id }) else { return }
        activeBrushMaskGesture = nil
        snapshots.remove(at: index)
        if comparisonSnapshot?.id == id {
            setComparisonSnapshot(nil)
        }
        persistSnapshots(for: photo)
    }

    /// Restores adjustments from a snapshot in a single compound undo transaction (spec §6.6).
    public func restoreSnapshot(id: UUID) {
        guard !snapshotEditingSuspended, let snapshot = snapshots.first(where: { $0.id == id }) else { return }
        updateAdjustments { adjustments in
            adjustments = snapshot.adjustments
        }
    }

    /// Updates preview options (highlight/shadow clipping, gamut warning, soft proof).
    /// Purely preview state; never saved to sidecar or export.
    public func setPreviewOptions(_ options: ProfessionalPreviewOptions) {
        previewOptions = options
        invalidateEyedropperInteraction()
        requestInteractivePreview()
        scheduleSettledPreview()
    }

    /// Sets or clears the comparison snapshot for A/B preview.
    /// Purely session state; never mutates adjustments or saves to sidecar.
    public func setComparisonSnapshot(_ snapshot: EditSnapshot?) {
        activeBrushMaskGesture = nil
        if snapshot != nil { endFirstEdit() }
        skyMaskCaptureInFlight = false
        skyMaskCaptureID = nil
        skyMaskInputPending = false
        queueSkyMaskIdentityValidation(for: snapshot?.adjustments ?? history.current)
        comparisonSnapshot = snapshot
        previewIntentVersion &+= 1
        invalidateEyedropperInteraction()
        requestInteractivePreview()
        scheduleSettledPreview()
    }

    /// Toggles A/B compare against the first snapshot or clears comparison.
    public func toggleABCompare() {
        setComparisonSnapshot(comparisonSnapshot == nil ? snapshots.first : nil)
    }

    private func persistSnapshots(for photo: PhotoAsset) {
        guard let save = services?.saveSnapshots else { return }
        let currentSnapshots = snapshots
        if orderedSnapshotWrites {
            enqueueSnapshotWrite(currentSnapshots, for: photo, save: save)
        } else {
            // Keep the existing library snapshot behavior on Mac.
            let token = UUID()
            latestUnorderedSnapshotWrite = token
            unorderedSnapshotWrites[token] = Task { [weak self] in
                do {
                    try await save(currentSnapshots, photo)
                } catch {
                    // A newer write carries the same snapshots and reports for itself.
                    if let self, self.photo?.id == photo.id, latestUnorderedSnapshotWrite == token {
                        alert = saveErrorAlert(for: error)
                    }
                }
                self?.unorderedSnapshotWrites[token] = nil
            }
        }
    }

    private func enqueueSnapshotWrite(
        _ snapshots: [EditSnapshot],
        for photo: PhotoAsset,
        save: @escaping @Sendable ([EditSnapshot], PhotoAsset) async throws -> Void
    ) {
        let photoID = photo.id
        let token = UUID()
        let precedingWrite = snapshotWrites[photoID]?.task
        let task = Task { [weak self] in
            _ = await precedingWrite?.value
            // Coalesce saves that were superseded before reaching the store.
            if let self, self.snapshotWrites[photoID]?.token != token { return false }
            do {
                try await save(snapshots, photo)
                if self?.snapshotWrites[photoID]?.token == token {
                    self?.snapshotWrites.removeValue(forKey: photoID)
                }
            } catch {
                guard let self, self.photo?.id == photoID else { return false }
                if case .corruptSidecar(_, .some, _)? = error as? SidecarError {
                    // Recovery can also write the current adjustments. An undo
                    // to the old baseline still needs to update the new file.
                    self.lastSavedAdjustments = nil
                    self.historyState.saveState = .pending
                    self.scheduleAutosave()
                    self.alert = self.saveErrorAlert(for: error)
                    return true
                }
                if self.snapshotWrites[photoID]?.token == token {
                    self.alert = self.saveErrorAlert(for: error)
                }
            }
            return false
        }
        snapshotWrites[photoID] = SnapshotWrite(token: token, photo: photo, snapshots: snapshots, task: task)
    }

    internal func saveErrorAlert(for error: Error) -> EditorAlert {
        if orderedSnapshotWrites, case .corruptSidecar(_, let quarantinedAt, _)? = error as? SidecarError {
            return EditorAlert(
                title: SafeErrorPresentation.message(for: error),
                message: quarantinedAt != nil ? L10n.t("The damaged file was preserved.") : L10n.t("Your edits couldn't be saved."),
                nextStep: quarantinedAt != nil ? L10n.t("Try again.") : nil
            )
        }
        let title = L10n.t("Couldn't save your edits")
        return SafeErrorPresentation.alert(title: title, for: error)
    }

    /// Waits for the latest snapshot write for this document. A failed write
    /// stays pending, so the next transition can retry it with the same data.
    func flushSnapshotWrites(for photoID: PhotoID) async -> Bool {
        var retried = false
        for _ in 0..<Self.maximumFlushAttempts {
            guard let pending = snapshotWrites[photoID] else { return true }
            let reportedQuarantine = await pending.task.value
            guard let latest = snapshotWrites[photoID] else { return true }
            guard latest.token == pending.token else { continue }
            guard !retried, let save = services?.saveSnapshots else { return false }
            retried = true
            enqueueSnapshotWrite(latest.snapshots, for: latest.photo, save: save)
            // Keep the editor visible for the quarantine alert.
            if reportedQuarantine { return false }
        }
        return snapshotWrites[photoID] == nil
    }

    /// Safe, fixed, localizable text per diagnostic code -- never the
    /// diagnostic's own `detail` (spec §11: user-facing text must not carry
    /// unvetted internal detail). `nil` when there's nothing worth telling
    /// the user about.
    internal static func userMessage(for diagnostics: [PresetDiagnostic]) -> String? {
        guard !diagnostics.isEmpty else { return nil }
        var messages: [String] = []
        if diagnostics.contains(where: { $0.code == "missingWhiteBalanceBaseline" }) {
            messages.append(L10n.t("White balance from this preset couldn't be applied yet because this photo hasn't finished decoding."))
        }
        if diagnostics.contains(where: { $0.code == "clampedWhiteBalance" }) {
            messages.append(L10n.t("White balance from this preset was adjusted to stay within the allowed range."))
        }
        if messages.isEmpty {
            messages.append(L10n.t("Some settings in this preset couldn't be applied exactly as specified."))
        }
        return messages.joined(separator: " ")
    }

    internal func applying(_ preset: PresetDocument, mode: PresetApplicationMode) -> PresetApplicationResult {
        let temperatureIsAbsoluteKelvin: Bool
        switch preset.source {
        case .native: temperatureIsAbsoluteKelvin = false
        case .adobeXMP: temperatureIsAbsoluteKelvin = true
        }
        let context = PresetApplicationContext(
            baselineTemperatureKelvin: whiteBalanceBaseline?.temperatureKelvin,
            baselineTint: whiteBalanceBaseline?.tint
        )
        return PresetApplicator().apply(
            preset.patch,
            to: history.current,
            mode: mode,
            context: context,
            temperatureIsAbsoluteKelvin: temperatureIsAbsoluteKelvin
        )
    }
}
