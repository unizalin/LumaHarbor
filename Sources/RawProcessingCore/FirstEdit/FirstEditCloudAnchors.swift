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
        /// The layer as written; an edit by the user makes the anchor stale.
        var written: LocalAdjustment
        var wasEnabled: Bool
    }

    private var anchors: [UUID: Anchor] = [:]

    public init() {}

    /// `true` when the anchored layer is on in the edit, even while it is
    /// switched off because its fade does not fit the frame.
    public func isEnabled(_ layer: LocalAdjustment) -> Bool {
        anchor(for: layer)?.wasEnabled ?? layer.isEnabled
    }

    private func anchor(for layer: LocalAdjustment) -> Anchor? {
        guard let anchor = anchors[layer.id], anchor.written == layer else { return nil }
        return anchor
    }

    private func whole(_ layer: LocalAdjustment, crop: NormalizedCropRect?, frameSize: CGSize) -> FirstEditFade? {
        anchor(for: layer)?.whole
            ?? FirstEditCloudLayer.fade(of: layer)?.converted(from: crop, to: nil, fullFrameSize: frameSize)
    }

    /// Converts the layers that the edit itself left alone. An angle change
    /// moves the picture under the fade, so it is never converted (spec 6.4).
    /// `needsAnalysis` is `true` when a fade does not fit the new frame; that
    /// layer is switched off until the clouds are analyzed again.
    public mutating func convert(
        from old: PhotoAdjustments, to new: PhotoAdjustments, frameSize: CGSize
    ) -> (adjustments: PhotoAdjustments, needsAnalysis: Bool) {
        guard old.geometry.crop != new.geometry.crop, old.geometry.withoutCrop == new.geometry.withoutCrop,
              frameSize.width > 0, frameSize.height > 0 else { return (new, false) }
        var result = new, needsAnalysis = false
        for (index, layer) in new.localAdjustments.enumerated()
        where FirstEditCloudLayer.isAutomatic(layer) && old.localAdjustments.contains(layer) {
            guard let whole = whole(layer, crop: old.geometry.crop, frameSize: frameSize) else { continue }
            let origin = anchor(for: layer)?.origin ?? (crop: old.geometry.crop, layer: layer)
            let wasEnabled = isEnabled(layer)
            let fade = whole.converted(from: nil, to: new.geometry.crop, fullFrameSize: frameSize)
            var written = FirstEditCloudLayer.setting(fade, on: layer)
            written.isEnabled = wasEnabled && fade.isRepresentable
            if origin.crop == new.geometry.crop {
                written = origin.layer
            } else if !fade.isRepresentable {
                needsAnalysis = true
            }
            result.localAdjustments[index] = written
            anchors[layer.id] = Anchor(whole: whole, origin: origin, written: written, wasEnabled: wasEnabled)
        }
        return (result, needsAnalysis)
    }

    /// The same edit without its crop, as the crop tool shows it.
    public func uncropped(_ adjustments: PhotoAdjustments, frameSize: CGSize) -> PhotoAdjustments {
        var copy = self, target = adjustments
        target.geometry.crop = nil
        return copy.convert(from: adjustments, to: target, frameSize: frameSize).adjustments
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
