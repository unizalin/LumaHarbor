import CoreGraphics
import Foundation

/// Keeps automatic layers on the same part of the photo when the crop changes.
/// It remembers where a fade or an oval belongs on the whole photo, because a
/// layer can only store positions inside the cropped frame. A drag that leaves
/// the frame and returns therefore restores the exact layer.
public struct FirstEditLayerAnchors: Sendable {
    private enum Place: Sendable {
        case fade(FirstEditFade)
        case ovals([FirstEditOval])

        init?(of layer: LocalAdjustment) {
            if FirstEditEmphasisLayer.isAutomatic(layer) {
                self = .ovals(FirstEditEmphasisLayer.ovals(of: layer))
            } else if let fade = FirstEditCloudLayer.fade(of: layer) {
                self = .fade(fade)
            } else {
                return nil
            }
        }

        func converted(
            from old: NormalizedCropRect?, to new: NormalizedCropRect?, fullFrameSize size: CGSize
        ) -> Place {
            switch self {
            case .fade(let fade): .fade(fade.converted(from: old, to: new, fullFrameSize: size))
            case .ovals(let ovals): .ovals(ovals.map { $0.converted(from: old, to: new, fullFrameSize: size) })
            }
        }

        /// The turn goes around the middle of the photo, so the height of a
        /// fade there stays right.
        func turned(_ turn: FirstEditTurn) -> Place {
            guard case .ovals(let ovals) = self else { return self }
            return .ovals(ovals.map { $0.turned(turn) })
        }

        /// An oval that reaches beyond the frame is stored as the closest one.
        /// A fade there would darken the wrong part of the sky.
        var fits: Bool {
            if case .fade(let fade) = self { return fade.isRepresentable }
            return true
        }

        func written(on layer: LocalAdjustment) -> LocalAdjustment {
            switch self {
            case .fade(let fade): FirstEditCloudLayer.setting(fade, on: layer)
            case .ovals(let ovals): FirstEditEmphasisLayer.setting(ovals, on: layer)
            }
        }
    }

    private struct Anchor: Sendable {
        /// On the whole photo; may leave 0...1.
        var whole: Place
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
    /// Pass `isLevelling` for the small turn of One-Tap Edit, which the layers
    /// can follow.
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
        where FirstEditLayer.isAutomatic(layer) && old.localAdjustments.contains(layer) {
            let index = anchors[layer.id]?.lastIndex {
                $0.written == layer && $0.crop == old.geometry.crop && $0.angle == angle
            }
            let known = index.map { anchors[layer.id]![$0] }
            guard var whole = known?.whole ?? Place(of: layer)?
                .converted(from: old.geometry.crop, to: nil, fullFrameSize: frameSize) else { continue }
            let degrees = newAngle.straightenDegrees - angle.straightenDegrees
            if degrees != 0 { whole = whole.turned(FirstEditTurn(degrees: degrees, frameSize: frameSize)) }
            var origin = known?.origin ?? (crop: old.geometry.crop, layer: layer)
            if degrees != 0 {
                origin.layer = whole.converted(from: nil, to: origin.crop, fullFrameSize: frameSize).written(on: origin.layer)
            }
            let isWanted = layer.isEnabled || switchedOff.contains(layer.id)
            let place = whole.converted(from: nil, to: new.geometry.crop, fullFrameSize: frameSize)
            let isOrigin = origin.crop == new.geometry.crop, fits = isOrigin || place.fits
            var written = isOrigin ? origin.layer : place.written(on: layer)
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
