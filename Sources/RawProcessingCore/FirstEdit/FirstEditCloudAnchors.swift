import CoreGraphics
import Foundation

/// Keeps automatic cloud layers on the same part of the photo when the crop
/// changes. It remembers where a fade belongs on the whole photo, because a
/// layer can only store positions inside the cropped frame. A drag that leaves
/// the frame and returns therefore restores the exact fade.
public struct FirstEditCloudAnchors: Sendable {
    private struct Anchor: Sendable {
        /// On the whole photo; may leave 0...1.
        var whole: FirstEditFade
        /// The crop and the layer before the first conversion. Going back to
        /// that crop must give exactly the same edit.
        var origin: (crop: NormalizedCropRect?, layer: LocalAdjustment)
        /// The layer as written for `crop`; an edit by the user makes the
        /// anchor stale.
        var written: LocalAdjustment
        var crop: NormalizedCropRect?
        /// Everything but the crop. After a turn the same numbers mean another
        /// place, so the anchor counts only while this is unchanged.
        var angle: GeometryAdjustments
    }

    /// Undo can return to an earlier crop, so older positions stay known.
    private static let limit = 100
    private var anchors: [UUID: [Anchor]] = [:]

    public init() {}

    /// Converts the layers that the edit itself left alone. An angle change
    /// moves the picture under the fade, so it is never converted (spec 6.4).
    /// `needsAnalysis` is `true` when a fade does not fit the new frame; that
    /// layer is switched off until the clouds are analyzed again.
    /// `switchedOff` names the layers that are off for this reason only, before
    /// and after the conversion. The user's own switch is never changed.
    /// Pass `isReplacing` when the new edit takes the place of the old one, as
    /// each tick of a drag does. The old position is then forgotten.
    /// Pass `isLevelling` for the small turn of One-Tap Edit. It goes around
    /// the middle of the photo, so the height of the fade there stays right.
    public mutating func convert(
        from old: PhotoAdjustments, to new: PhotoAdjustments, frameSize: CGSize, switchedOff: Set<UUID> = [],
        isReplacing: Bool = false, isLevelling: Bool = false
    ) -> (adjustments: PhotoAdjustments, needsAnalysis: Bool, switchedOff: Set<UUID>) {
        let angle = old.geometry.withoutCrop, newAngle = new.geometry.withoutCrop
        var comparable = angle
        if isLevelling { comparable.straightenDegrees = newAngle.straightenDegrees }
        guard old.geometry.crop != new.geometry.crop, comparable == newAngle,
              frameSize.width > 0, frameSize.height > 0 else { return (new, false, switchedOff) }
        var result = new, needsAnalysis = false, nowOff: Set<UUID> = []
        for (position, layer) in new.localAdjustments.enumerated()
        where FirstEditCloudLayer.isAutomatic(layer) && old.localAdjustments.contains(layer) {
            let index = anchors[layer.id]?.lastIndex {
                $0.written == layer && $0.crop == old.geometry.crop && $0.angle == angle
            }
            let known = index.map { anchors[layer.id]![$0] }
            guard let whole = known?.whole ?? FirstEditCloudLayer.fade(of: layer)?
                .converted(from: old.geometry.crop, to: nil, fullFrameSize: frameSize) else { continue }
            let origin = known?.origin ?? (crop: old.geometry.crop, layer: layer)
            let isWanted = layer.isEnabled || switchedOff.contains(layer.id)
            let fade = whole.converted(from: nil, to: new.geometry.crop, fullFrameSize: frameSize)
            let isOrigin = origin.crop == new.geometry.crop, fits = isOrigin || fade.isRepresentable
            var written = isOrigin ? origin.layer : FirstEditCloudLayer.setting(fade, on: layer)
            written.isEnabled = isWanted && fits
            if !fits { needsAnalysis = true }
            if isWanted, !fits { nowOff.insert(layer.id) }
            result.localAdjustments[position] = written
            if isReplacing, let index { anchors[layer.id]!.remove(at: index) }
            anchors[layer.id, default: []].append(
                Anchor(whole: whole, origin: origin, written: written, crop: new.geometry.crop, angle: newAngle)
            )
            if anchors[layer.id]!.count > Self.limit { anchors[layer.id]!.removeFirst() }
        }
        return (result, needsAnalysis, nowOff)
    }

    /// The same edit without its crop, as the crop tool shows it.
    public func uncropped(
        _ adjustments: PhotoAdjustments, frameSize: CGSize, switchedOff: Set<UUID> = []
    ) -> PhotoAdjustments {
        var copy = self, target = adjustments
        target.geometry.crop = nil
        return copy.convert(from: adjustments, to: target, frameSize: frameSize, switchedOff: switchedOff).adjustments
    }
}

extension GeometryAdjustments {
    /// Everything that turns, flips or bends the picture.
    public var withoutCrop: GeometryAdjustments {
        var copy = self
        copy.crop = nil
        copy.cropAspectRatio = .freeform
        return copy
    }
}
