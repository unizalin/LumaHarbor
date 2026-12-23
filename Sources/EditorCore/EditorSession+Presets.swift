import Localization
import PresetCore
import RawProcessingCore

extension EditorSession {
    // MARK: - Presets

    /// Shows what a preset would look like, without touching history, dirty
    /// state or autosave (spec §5.3, §9.1: hover/keyboard preview is purely
    /// visual). Applied on top of the *committed* edit, not any preview
    /// already in progress, so repeated hovering over a list never compounds.
    ///
    /// The preview scheduler coalesces a sweep across preset rows into the
    /// latest pending request while the running render finishes.
    public func previewPreset(_ preset: PresetDocument, mode: PresetApplicationMode) {
        guard photo != nil else { return }
        endFirstEdit()
        invalidateEyedropperInteraction()
        previewIntentVersion += 1
        let result = applying(preset, mode: mode)
        previewedPresetAdjustments = result.adjustments
        presetPreviewDiagnostics = result.diagnostics
        previewRenderFailureMessage = nil
        guard result.adjustments != history.current else {
            restoreAuthoritativePreview(rerenderOnlyDisplayedPreview: true)
            return
        }
        requestInteractivePreview()
    }

    /// Restores the render to the committed edit. Safe to call even if no
    /// preview is active.
    public func cancelPresetPreview() {
        guard previewedPresetAdjustments != nil || previewRenderFailureMessage != nil else { return }
        previewedPresetAdjustments = nil
        presetPreviewDiagnostics = []
        previewRenderFailureMessage = nil
        previewIntentVersion += 1
        restoreAuthoritativePreview(rerenderOnlyDisplayedPreview: true)
    }

    /// Applies a preset as one undoable step, regardless of how many leaves
    /// it touches (spec §5.3: one click, one Undo entry). Never calls
    /// `history.record` more than once.
    ///
    /// Unlike hover preview, a diagnostic here (e.g. white balance skipped
    /// because no baseline was available yet) surfaces through `alert` --
    /// this is a deliberate, one-time action the user chose, not something
    /// that fires continuously while moving the pointer, so a single
    /// non-blocking-but-visible notice is appropriate where a modal on every
    /// hover would not be.
    public func commitPreset(_ preset: PresetDocument, mode: PresetApplicationMode) {
        guard photo != nil else { return }
        let result = applying(preset, mode: mode)
        previewedPresetAdjustments = nil
        presetPreviewDiagnostics = []
        previewRenderFailureMessage = nil
        previewIntentVersion += 1
        // `history.record` is a no-op (returns `false`, pushes no Undo entry,
        // leaves `current` untouched) whenever the preset's applicable
        // leaves resolve to exactly what's already committed -- e.g. a
        // preset with only an absolute white-balance leaf, previewed before
        // the first preview frame has reported a baseline, so the leaf is
        // skipped and nothing else in the preset touches anything (round 2,
        // finding #3). That's still something the user needs to know about:
        // the diagnostic must surface either way. Only the dirty/Undo/redraw
        // side effects in `didChangeAdjustments()` are conditional on
        // something having actually changed.
        let recorded = history.record(result.adjustments)
        if let message = Self.userMessage(for: result.diagnostics) {
            alert = EditorAlert(title: L10n.t("This preset was applied with some limitations"), message: message)
        }
        guard recorded else { return }
        didChangeAdjustments()
    }

    /// Phase 2.2 "Paste Adjustments" (spec §6.2): applies a copied
    /// `AdjustmentPatch` as one undoable step, the same "one action, one
    /// Undo entry" contract `commitPreset` already gives preset application.
    /// `patch` goes through the same `.merge`-mode `PresetApplicator` path a
    /// preset does, so any field the patch doesn't include is left exactly
    /// as this photo's own edits left it -- never a blind overwrite.
    /// `geometry`/`localAdjustments` are copied verbatim only when the
    /// caller passes them (the clipboard's own opt-in checkboxes), never
    /// partially or inferred; passing `nil` for either leaves this photo's
    /// own current value untouched.
    public func pasteAdjustments(
        patch: AdjustmentPatch,
        geometry: GeometryAdjustments?,
        localAdjustments: [LocalAdjustment]?,
        brushMasks: [BrushMask]? = nil
    ) {
        guard photo != nil else { return }
        let context = PresetApplicationContext(
            baselineTemperatureKelvin: whiteBalanceBaseline?.temperatureKelvin,
            baselineTint: whiteBalanceBaseline?.tint
        )
        var result = PresetApplicator().apply(patch, to: history.current, mode: .merge, context: context).adjustments
        if let geometry {
            result.geometry = geometry
        }
        if let localAdjustments {
            result.localAdjustments = localAdjustments
        }
        if let brushMasks {
            result.brushMasks = brushMasks
        }
        let clouds = convertAutomaticClouds(in: result)
        guard history.record(clouds.0) else { return }
        didChangeAdjustments()
        if let switchedOff = clouds.waiting { measureClouds(switchedOff: switchedOff) }
    }
}
