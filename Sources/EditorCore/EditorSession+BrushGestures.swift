import CoreGraphics
import Foundation
import RawProcessingCore

extension EditorSession {
    // MARK: - Adjustment brush gestures

    public var hasActiveBrushMaskGesture: Bool { activeBrushMaskGesture != nil }

    /// Captures the photo, revision, mapper and brush controls at press time.
    /// No model/history mutation occurs until `endBrushMaskGesture` receives a
    /// valid release, so activating the tool or pressing outside the frame is
    /// a true no-op.
    @discardableResult
    public func beginBrushMaskGesture(
        at displayPoint: CGPoint,
        mapping: BrushCoordinateMapping,
        settings: BrushMaskGestureSettings = BrushMaskGestureSettings()
    ) -> BrushMaskGestureContext? {
        guard let photo, let settings = settings.validated(),
              let sourcePoint = try? mapping.displayToSource(displayPoint) else {
            return nil
        }
        let point = BrushMaskPoint(x: sourcePoint.x, y: sourcePoint.y)
        let targetMaskID: UUID?
        if case let .brushMask(id) = selectedAdjustmentIdentity,
           history.current.brushMasks.contains(where: { $0.id == id }) {
            targetMaskID = id
        } else {
            targetMaskID = nil
        }
        let context = BrushMaskGestureContext(
            photoID: photo.id,
            revision: editRevision,
            mapping: mapping,
            settings: settings
        )
        activeBrushMaskGesture = ActiveBrushMaskGesture(
            context: context,
            targetMaskID: targetMaskID,
            paths: [BrushMaskPath(points: [point])],
            acceptsNextPoint: true
        )
        return context
    }

    /// Alias matching the stroke terminology used by some platform overlays.
    @discardableResult
    public func beginBrushMaskStroke(
        at displayPoint: CGPoint,
        mapping: BrushCoordinateMapping,
        settings: BrushMaskGestureSettings = BrushMaskGestureSettings()
    ) -> BrushMaskGestureContext? {
        beginBrushMaskGesture(at: displayPoint, mapping: mapping, settings: settings)
    }

    /// Adds a transient point.  A point after an out-of-frame gap starts a
    /// fresh path, ensuring the renderer never bridges across the gap.
    @discardableResult
    public func updateBrushMaskGesture(
        at displayPoint: CGPoint,
        context: BrushMaskGestureContext? = nil
    ) -> Bool {
        guard var active = activeBrushMaskGesture,
              isCurrentBrushMaskGesture(active, context: context) else {
            return false
        }
        guard let sourcePoint = try? active.context.mapping.displayToSource(displayPoint) else {
            active.acceptsNextPoint = false
            activeBrushMaskGesture = active
            return false
        }
        let point = BrushMaskPoint(x: sourcePoint.x, y: sourcePoint.y)
        if !active.acceptsNextPoint || active.paths.isEmpty {
            active.paths.append(BrushMaskPath(points: [point]))
        } else {
            guard var path = active.paths.popLast() else { return false }
            if let last = path.points.last,
               abs(last.x - point.x) + abs(last.y - point.y) < 0.000_001 {
                active.paths.append(path)
                activeBrushMaskGesture = active
                return true
            }
            path.points.append(point)
            active.paths.append(path)
        }
        active.acceptsNextPoint = true
        activeBrushMaskGesture = active
        return true
    }

    @discardableResult
    public func appendBrushMaskPoint(
        at displayPoint: CGPoint,
        context: BrushMaskGestureContext? = nil
    ) -> Bool {
        updateBrushMaskGesture(at: displayPoint, context: context)
    }

    /// Commits one valid gesture as one history entry and one autosave intent.
    /// A stale token, invalid release, empty path, or cancelled gesture is a
    /// strict no-op.
    @discardableResult
    public func endBrushMaskGesture(context: BrushMaskGestureContext? = nil) -> Bool {
        guard let active = activeBrushMaskGesture,
              isCurrentBrushMaskGesture(active, context: context) else {
            return false
        }
        isCommittingBrushMaskGesture = true
        defer { isCommittingBrushMaskGesture = false }
        activeBrushMaskGesture = nil
        let strokes = active.paths.compactMap { path -> BrushMaskStroke? in
            guard !path.points.isEmpty else { return nil }
            return BrushMaskStroke(
                path: path,
                mode: active.context.settings.mode,
                size: active.context.settings.size,
                feather: active.context.settings.feather,
                flow: active.context.settings.flow,
                density: active.context.settings.density
            )
        }
        guard !strokes.isEmpty else { return false }

        var updated = history.current
        let maskID: UUID
        if let targetID = active.targetMaskID,
           let index = updated.brushMasks.firstIndex(where: { $0.id == targetID }) {
            maskID = targetID
            updated.brushMasks[index].strokes.append(contentsOf: strokes)
        } else {
            let mask = BrushMask(
                name: active.context.settings.name,
                strokes: strokes,
                adjustments: active.context.settings.adjustments
            )
            maskID = mask.id
            updated.brushMasks.append(mask)
        }
        guard history.record(updated) else { return false }
        if selectedBrushMaskID != maskID {
            selectedBrushMaskID = maskID
        }
        brushDisplayState.advance()
        didChangeAdjustments(notifyAdjustmentObservers: false)
        return true
    }

    /// Release variant used by pointer/touch clients that report the final
    /// location.  Releasing outside the visible frame is invalid and drops
    /// the transient gesture rather than committing a partial stroke.
    @discardableResult
    public func endBrushMaskGesture(
        at displayPoint: CGPoint,
        context: BrushMaskGestureContext? = nil
    ) -> Bool {
        guard let active = activeBrushMaskGesture,
              isCurrentBrushMaskGesture(active, context: context) else {
            return false
        }
        guard (try? active.context.mapping.displayToSource(displayPoint)) != nil else {
            activeBrushMaskGesture = nil
            return false
        }
        return endBrushMaskGesture(context: context)
    }

    @discardableResult
    public func commitBrushMaskGesture(context: BrushMaskGestureContext? = nil) -> Bool {
        endBrushMaskGesture(context: context)
    }

    @discardableResult
    public func endBrushMaskStroke(context: BrushMaskGestureContext? = nil) -> Bool {
        endBrushMaskGesture(context: context)
    }

    @discardableResult
    public func endBrushMaskStroke(
        at displayPoint: CGPoint,
        context: BrushMaskGestureContext? = nil
    ) -> Bool {
        endBrushMaskGesture(at: displayPoint, context: context)
    }

    /// Cancelling discards all transient paths and never touches history or
    /// save state.  It also invalidates any token retained by a late release.
    public func cancelBrushMaskGesture() {
        activeBrushMaskGesture = nil
    }

    public func cancelBrushMaskStroke() { cancelBrushMaskGesture() }

    /// Adds an empty adjustment brush explicitly from a panel.  This is an
    /// intentional edit (unlike tool activation) and therefore is undoable.
    @discardableResult
    public func addBrushMask(
        name: String = "",
        adjustments: BrushMaskPatch = .neutral
    ) -> UUID? {
        guard photo != nil, (try? adjustments.validated()) != nil else { return nil }
        var updated = history.current
        let mask = BrushMask(name: name, adjustments: adjustments)
        updated.brushMasks.append(mask)
        guard history.record(updated) else { return nil }
        selectedBrushMaskID = mask.id
        didChangeAdjustments()
        return mask.id
    }

    @discardableResult
    public func renameBrushMask(id: UUID, newName: String) -> Bool {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard photo != nil, !name.isEmpty,
              let index = history.current.brushMasks.firstIndex(where: { $0.id == id }),
              history.current.brushMasks[index].name != name else {
            return false
        }

        var updated = history.current
        updated.brushMasks[index].name = name
        guard history.record(updated) else { return false }
        didChangeAdjustments()
        return true
    }

    @discardableResult
    public func deleteBrushMask(id: UUID) -> Bool {
        guard photo != nil, history.current.brushMasks.contains(where: { $0.id == id }) else { return false }
        var updated = history.current
        updated.brushMasks.removeAll { $0.id == id }
        guard history.record(updated) else { return false }
        if selectedBrushMaskID == id { selectedBrushMaskID = nil }
        didChangeAdjustments()
        return true
    }

    @discardableResult
    public func deleteSelectedBrushMask() -> Bool {
        guard let id = selectedBrushMaskID else { return false }
        return deleteBrushMask(id: id)
    }

    private func isCurrentBrushMaskGesture(
        _ active: ActiveBrushMaskGesture,
        context: BrushMaskGestureContext?
    ) -> Bool {
        if let context, context.id != active.context.id { return false }
        guard let photo, photo.id == active.context.photoID,
              active.context.revision == editRevision else {
            activeBrushMaskGesture = nil
            return false
        }
        return true
    }

    /// Switches the before/after comparison layout (spec §6.1). Entering
    /// `.sideBySide`/`.verticalWipe` uses the same availability gate as the
    /// hold/pin compare control and loads a deferred original if needed.
    /// `.single` is always available.
    public func setCompareMode(_ mode: CompareMode) {
        // The one-tap suggestions exist only in the single view.
        guard mode == .single || (canCompareWithOriginal && firstEdit == nil) else { return }
        guard mode != compareMode else { return }
        activeBrushMaskGesture = nil
        if mode != .single {
            resetBrushMaskPreviewState()
            if originalNeedsDecode { renderOriginalReference() }
        }
        compareMode = mode
        if mode == .single { dropCroppedOriginal() } else { renderCroppedOriginalIfNeeded() }
        invalidateEyedropperInteraction()
        refreshPreview(settleImmediately: false)
    }

    internal func invalidateEyedropperInteraction() {
        activeEyedropperContext = nil
        requiresFreshEyedropperGesture = true
        previewedEyedropperAdjustments = nil
        eyedropperCandidateRevision = nil
        eyedropperCandidatePhotoID = nil
        eyedropperIssue = nil
        previewIntentVersion &+= 1
        refreshWhiteBalanceDiagnostic()
    }

    /// Moves the vertical wipe divider (spec §6.1: "wipe 分隔位置要可由拖曳調整並
    /// clamp 在合理範圍"). Purely UI state, like `compareMode` itself.
    public func setWipePosition(_ position: Double) {
        wipePosition = min(max(position, Self.minimumWipePosition), Self.maximumWipePosition)
    }

    public func redo() {
        activeBrushMaskGesture = nil
        advanceAdjustmentRevision()
        editRevision &+= 1
        activeEyedropperContext = nil
        requiresFreshEyedropperGesture = true
        previewedEyedropperAdjustments = nil
        eyedropperCandidateRevision = nil
        eyedropperCandidatePhotoID = nil
        let previous = history.current
        guard history.redo() != nil else { return }
        didChangeAdjustments()
        leaveMaskToolIfItsMaskIsGone(since: previous)
    }
}
