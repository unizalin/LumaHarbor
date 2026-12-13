import CoreGraphics

extension EditorSession {
    // MARK: - iPad adjustment-brush coverage preview

    public var canShowBrushMaskPreview: Bool {
        guard photo != nil, toolMode == .brushMask, compareMode == .single,
              !isShowingOriginal, comparisonSnapshot == nil,
              let selectedBrushMaskID else { return false }
        return history.current.brushMasks.contains { $0.id == selectedBrushMaskID }
    }

    /// Shows or hides temporary coverage without changing adjustments or history.
    public func setBrushMaskPreviewVisible(_ visible: Bool) {
        guard visible, canShowBrushMaskPreview else {
            resetBrushMaskPreviewState()
            return
        }
        guard !isBrushMaskPreviewVisible else { return }
        isBrushMaskPreviewVisible = true
    }

    /// Captures the state required for a detached coverage worker. The frame
    /// size is part of the token so a result for an old Split View width is
    /// rejected even when the photo and edit revisions did not change.
    public func makeBrushMaskPreviewRequest(frameSize: CGSize) -> BrushMaskPreviewRequest? {
        guard isBrushMaskPreviewVisible,
              let photo,
              let maskID = selectedBrushMaskID,
              history.current.brushMasks.contains(where: { $0.id == maskID }),
              frameSize.width.isFinite, frameSize.height.isFinite,
              frameSize.width > 0, frameSize.height > 0 else {
            return nil
        }
        let request = BrushMaskPreviewRequest(
            photoID: photo.id,
            maskID: maskID,
            adjustmentRevision: adjustmentRevision,
            brushDisplayRevision: brushDisplayState.revision,
            frameWidth: Double(frameSize.width),
            frameHeight: Double(frameSize.height)
        )
        activeBrushMaskPreviewRequest = request
        brushMaskPreviewImage = nil
        return request
    }

    /// Publishes a worker result only when every captured UI/edit identity is
    /// still current. Stale detached work becomes a no-op.
    @discardableResult
    public func setBrushMaskPreviewImage(
        _ image: CGImage,
        for request: BrushMaskPreviewRequest
    ) -> Bool {
        guard isBrushMaskPreviewVisible,
              let photo,
              request == activeBrushMaskPreviewRequest,
              request.photoID == photo.id,
              request.maskID == selectedBrushMaskID,
              request.adjustmentRevision == adjustmentRevision,
              request.brushDisplayRevision == brushDisplayState.revision else {
            return false
        }
        brushMaskPreviewImage = image
        return true
    }

    internal func resetBrushMaskPreviewState() {
        guard isBrushMaskPreviewVisible || brushMaskPreviewImage != nil || activeBrushMaskPreviewRequest != nil else {
            return
        }
        isBrushMaskPreviewVisible = false
        brushMaskPreviewImage = nil
        activeBrushMaskPreviewRequest = nil
    }

    internal func invalidateBrushMaskPreviewImage() {
        guard brushMaskPreviewImage != nil || activeBrushMaskPreviewRequest != nil else { return }
        brushMaskPreviewImage = nil
        activeBrushMaskPreviewRequest = nil
    }
}
