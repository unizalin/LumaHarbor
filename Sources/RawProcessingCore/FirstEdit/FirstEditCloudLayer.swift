import CoreGraphics
import Foundation

/// The straight top-to-bottom fade of an automatic cloud layer, in the
/// coordinates of the cropped frame that the layer is applied to.
///
/// Local layers render after the crop and the renderer never converts them,
/// so the fade must be converted whenever the crop changes. The values may
/// leave 0...1 here; `isRepresentable` tells whether a layer can store them.
public struct FirstEditFade: Hashable, Sendable {
    public var y: Double
    public var range: Double

    public init(y: Double, range: Double) {
        self.y = y
        self.range = range
    }

    public var isRepresentable: Bool { (0...1).contains(y) && (0...1).contains(range) }

    /// `range` is a share of the frame diagonal, so the conversion needs the
    /// width and height of the frame without its crop. Only their ratio matters.
    public func converted(
        from old: NormalizedCropRect?, to new: NormalizedCropRect?, fullFrameSize: CGSize
    ) -> FirstEditFade {
        let old = old ?? .full, new = new ?? .full
        guard old != new, fullFrameSize.width > 0, fullFrameSize.height > 0 else { return self }
        func diagonal(_ crop: NormalizedCropRect) -> Double {
            hypot(crop.width * Double(fullFrameSize.width), crop.height * Double(fullFrameSize.height))
        }
        return FirstEditFade(
            y: (old.y + y * old.height - new.y) / new.height,
            range: range * diagonal(old) / diagonal(new)
        )
    }
}

/// How the one-tap edit marks and moves its own cloud layers.
public enum FirstEditCloudLayer {
    /// Stored in the sidecar as the layer name. It is the only mark, so a
    /// layer the user renames becomes an ordinary layer. The interface shows
    /// a localized title instead.
    public static let name = "自動拉雲"
    static let fadeAngle = 270.0

    public static func isAutomatic(_ layer: LocalAdjustment) -> Bool {
        layer.name == name && layer.kind == .luminanceRange
    }

    public static func contains(_ layers: [LocalAdjustment]) -> Bool { layers.contains(where: isAutomatic) }

    private static func fadeIndex(in layer: LocalAdjustment) -> Int? {
        guard isAutomatic(layer) else { return nil }
        return layer.components?.firstIndex {
            $0.kind == .linearGradient && $0.operation == .intersect && $0.geometry.angleDegrees == fadeAngle
        }
    }

    /// `nil` when the user reshaped the layer so much that it has no straight
    /// vertical fade any more.
    public static func fade(of layer: LocalAdjustment) -> FirstEditFade? {
        guard let index = fadeIndex(in: layer), let geometry = layer.components?[index].geometry else { return nil }
        return FirstEditFade(y: geometry.y, range: geometry.range)
    }

    /// Stores the nearest representable fade.
    public static func setting(_ fade: FirstEditFade, on layer: LocalAdjustment) -> LocalAdjustment {
        guard let index = fadeIndex(in: layer) else { return layer }
        var layer = layer
        layer.components?[index].geometry.y = fade.y
        layer.components?[index].geometry.range = fade.range
        return layer
    }
}

/// Cloud settings found for one photo. Nothing is applied until the user agrees.
public struct FirstEditCloudRecipe: Hashable, Sendable {
    /// Set only when the user had left highlights at 0 and the sky is very bright.
    public var highlights: Double?
    public var luminanceMin: Double
    public var fade: FirstEditFade
    public var exposure: Double
    public var contrast: Double
    public var saturation: Double
    public var secondExposure: Double
    public var secondContrast: Double
    /// Stable IDs keep a rebuilt preview equal to the previous one.
    private let ids: [UUID]

    public init(
        highlights: Double?, luminanceMin: Double, fade: FirstEditFade, exposure: Double, contrast: Double,
        saturation: Double, secondExposure: Double = 0, secondContrast: Double = 0
    ) {
        self.highlights = highlights
        self.luminanceMin = luminanceMin
        self.fade = fade
        self.exposure = exposure
        self.contrast = contrast
        self.saturation = saturation
        self.secondExposure = secondExposure
        self.secondContrast = secondContrast
        ids = (0..<6).map { _ in UUID() }
    }

    /// `strength` is 0...100 and becomes the layer opacity.
    public func layers(strength: Double = 100) -> [LocalAdjustment] {
        func layer(_ ids: ArraySlice<UUID>, _ patch: LocalAdjustmentPatch) -> LocalAdjustment {
            let ids = Array(ids)
            let bright = LocalAdjustmentGeometry(feather: 100, luminanceMin: luminanceMin, luminanceMax: 1)
            let straight = LocalAdjustmentGeometry(
                x: 0.5, y: fade.y, angleDegrees: FirstEditCloudLayer.fadeAngle, range: fade.range, feather: 0
            )
            var layer = LocalAdjustment(
                id: ids[0], kind: .luminanceRange, name: FirstEditCloudLayer.name, opacity: strength,
                geometry: bright, adjustments: patch
            )
            layer.components = [
                LocalMaskComponent(id: ids[1], kind: .luminanceRange, geometry: bright),
                LocalMaskComponent(id: ids[2], kind: .linearGradient, geometry: straight, operation: .intersect)
            ]
            return layer
        }
        var result = [layer(
            ids[0..<3], LocalAdjustmentPatch(exposure: exposure, contrast: contrast, saturation: saturation)
        )]
        if secondContrast > 0 {
            result.append(layer(ids[3..<6], LocalAdjustmentPatch(exposure: secondExposure, contrast: secondContrast)))
        }
        return result
    }
}

/// Why the clouds are left alone. The order is the order of the checks.
public enum FirstEditCloudRefusal: String, CaseIterable, Sendable {
    case noSky, tooDark, noClouds, tooWeak, falseBands, noise, brightEdges, darkGround
}

public enum FirstEditCloudResult: Equatable, Sendable {
    case suggested(FirstEditCloudRecipe)
    case leftAlone(FirstEditCloudRefusal)
}
