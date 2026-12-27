import Foundation
import RawProcessingCore

/// Lightroom edits that LumaHarbor cannot bring over.
public enum LightroomLeftOut: CaseIterable, Sendable {
    case masks, spots, crop, perspective, automaticWhiteBalance, profile, calibration, pointColor, defringe, lensBlur, hdr
}

/// The edits that Lightroom stored in the `.xmp` file beside a photo.
///
/// A photo file differs from a preset. It also holds values that nobody
/// changed, such as Lightroom's own sharpening, and the white balance that
/// Lightroom measured for "As Shot".
public struct LightroomPhotoEdits: Equatable, Sendable {
    public let patch: AdjustmentPatch
    public let leftOut: Set<LightroomLeftOut>
    /// False if the file has only edits that LumaHarbor cannot bring over.
    public let canBringOver: Bool

    /// Returns nil if the file has no Lightroom edits for this photo.
    /// - Parameter fileExtension: The extension of the photo. Lightroom notes
    ///   it in the file, because two photos can share one name.
    public static func read(_ data: Data, fileExtension: String) throws -> Self? {
        let document = try XMPCodec().parse(data)
        let settings = Settings(document: document)
        guard settings.hasAny, settings.flag("HasSettings") != false,
              // The edits are already part of the picture.
              settings.flag("AlreadyApplied") != true else { return nil }
        if case .text(let other)? = document.property(
            namespaceURI: "http://ns.adobe.com/photoshop/1.0/", localName: "SidecarForExtension"
        ), !other.isEmpty, other.caseInsensitiveCompare(fileExtension) != .orderedSame { return nil }

        guard settings.hasKnownVersion else {
            // Older versions use the same names for other results.
            return Self(patch: AdjustmentPatch(), leftOut: settings.leftOut, canBringOver: false)
        }
        let preset = try XMPImporter().preview(data: data, suggestedName: "Lightroom").proposedPreset
        var patch = preset.patch
        // The camera's white balance. Its numbers depend on the RAW reader, so
        // Lightroom's would give another color here.
        if settings.text("WhiteBalance") == "As Shot" {
            patch.basic?.temperature = nil
            patch.basic?.tint = nil
        }
        if patch.basic?.temperature == nil, let named = settings.namedWhiteBalance {
            if patch.basic == nil { patch.basic = BasicAdjustmentPatch() }
            patch.basic?.temperature = named.temperature
            patch.basic?.tint = named.tint
        }
        // Both apps go from 0 to 150.
        if let sharpness = settings.text("Sharpness").flatMap(Double.init), sharpness.isFinite {
            patch.sharpening?.amount = min(max(sharpness, 0), 150)
        }
        // Lightroom writes a straight line for a curve that nobody changed.
        for channel in [\AdvancedToneCurve.points, \.redPoints, \.greenPoints, \.bluePoints]
        where patch.advancedToneCurve?[keyPath: channel].allSatisfy({ $0.x == $0.y }) == true {
            patch.advancedToneCurve?[keyPath: channel] = []
        }
        // Not applied by the renderer. `leftOut` names it instead.
        patch.rawCameraProfile = nil

        var leftOut = settings.leftOut
        if let name = settings.text("WhiteBalance"), name != "As Shot", patch.basic?.temperature == nil {
            leftOut.insert(.automaticWhiteBalance)
        }
        let canBringOver = Self.changesPhoto(patch)
        guard canBringOver || !leftOut.isEmpty else { return nil }
        return Self(patch: patch, leftOut: leftOut, canBringOver: canBringOver)
    }

    /// Whether the edits need the camera's white balance of the photo.
    public var needsWhiteBalance: Bool { patch.basic?.temperature != nil || patch.basic?.tint != nil }

    /// The photo with Lightroom's edits instead of its own. Its crop and masks
    /// stay, because Lightroom's do not come over.
    public func adjustments(
        replacing current: PhotoAdjustments, whiteBalance: RawWhiteBalanceBaseline?
    ) -> PhotoAdjustments {
        guard canBringOver else { return current }
        var start = current
        // Otherwise a missing baseline would mix the old color with new edits.
        start.temperature = 0
        start.tint = 0
        var result = PresetApplicator().apply(
            patch, to: start, mode: .replace,
            context: PresetApplicationContext(
                baselineTemperatureKelvin: whiteBalance?.temperatureKelvin, baselineTint: whiteBalance?.tint
            ),
            temperatureIsAbsoluteKelvin: true
        ).adjustments
        result.geometry = current.geometry
        return result
    }

    /// Lightroom writes its default sharpening and noise reduction for every
    /// photo. They come over with other edits, but are none by themselves.
    private static func changesPhoto(_ patch: AdjustmentPatch) -> Bool {
        if patch.basic?.temperature != nil || patch.basic?.tint != nil { return true }
        var result = PresetApplicator().apply(
            patch, to: .neutral, mode: .replace, context: .none, temperatureIsAbsoluteKelvin: true
        ).adjustments
        if [0, 25, 40].contains(result.sharpening.amount), result.sharpening.radius == 1 {
            result.sharpening = .neutral
        }
        if result.noiseReduction.luminanceAmount == 0, [0, 25].contains(result.noiseReduction.colorAmount) {
            result.noiseReduction = .neutral
        }
        if result.vignette.isIdentity { result.vignette = .neutral }
        if result.grain.isIdentity { result.grain = .neutral }
        if result.advancedToneCurve.isIdentity { result.advancedToneCurve = .neutral }
        if result.colorGrading.isIdentity { result.colorGrading = .neutral }
        if result.splitToning.shadowSaturation == 0, result.splitToning.highlightSaturation == 0 {
            result.splitToning = .neutral
        }
        if !result.monochrome.isEnabled { result.monochrome = .neutral }
        // Lightroom writes whether its lens profile is on for every photo.
        result.lensCorrection = .neutral
        return result.hasUserAdjustments
    }

    /// Reads single Camera Raw values.
    private struct Settings {
        let document: XMPDocument

        var hasAny: Bool { document.properties.keys.contains { $0.namespaceURI == XMPNamespace.cameraRaw } }
        var hasKnownVersion: Bool { XMPMappingRegistry.isRecognizedProcessVersion(text("ProcessVersion")) }

        func value(_ name: String) -> XMPValue? {
            document.property(namespaceURI: XMPNamespace.cameraRaw, localName: name)
        }

        func text(_ name: String) -> String? {
            guard case .text(let text)? = value(name) else { return nil }
            return text.trimmingCharacters(in: .whitespaces)
        }

        /// Lightroom writes a structure as child elements, or as attributes.
        private func field(_ field: String, of name: String) -> XMPValue? {
            let id = XMPPropertyID.cameraRaw(field)
            switch value(name) {
            case .structure(let fields)?: return fields[id]
            case .qualified(let base, let attributes)?:
                if case .structure(let fields) = base, let value = fields[id] { return value }
                return attributes[id]
            default: return nil
            }
        }

        /// Lightroom's own values, for a file that has only the name.
        var namedWhiteBalance: (temperature: Double, tint: Double)? {
            switch text("WhiteBalance") {
            case "Daylight": return (5_500, 10)
            case "Cloudy": return (6_500, 10)
            case "Shade": return (7_500, 10)
            case "Tungsten": return (2_850, 0)
            case "Fluorescent": return (3_800, 21)
            case "Flash": return (5_500, 0)
            default: return nil
            }
        }

        func flag(_ name: String) -> Bool? {
            text(name).flatMap { ["true": true, "1": true, "false": false, "0": false][$0.lowercased()] }
        }

        func isSet(_ name: String, unless normal: Double = 0) -> Bool {
            text(name).flatMap(Double.init).map { $0 != normal } ?? false
        }

        func hasItems(_ name: String) -> Bool {
            switch value(name) {
            case .array(_, let values)?: return !values.isEmpty
            case .structure(let fields)?: return !fields.isEmpty
            default: return false
            }
        }

        var leftOut: Set<LightroomLeftOut> {
            Set(LightroomLeftOut.allCases.filter(isUsed))
        }

        private func isUsed(_ item: LightroomLeftOut) -> Bool {
            switch item {
            case .automaticWhiteBalance: return false // Depends on the patch.
            case .masks:
                return ["MaskGroupBasedCorrections", "PaintBasedCorrections", "GradientBasedCorrections",
                        "CircularGradientBasedCorrections"].contains(where: hasItems)
            case .spots: return ["RetouchAreas", "RetouchInfo", "RedEyeInfo"].contains(where: hasItems)
            case .crop: return flag("HasCrop") == true
            case .perspective:
                return ["PerspectiveUpright", "PerspectiveVertical", "PerspectiveHorizontal", "PerspectiveRotate",
                        "PerspectiveAspect", "PerspectiveX", "PerspectiveY", "LensManualDistortionAmount"]
                    .contains { isSet($0) } || isSet("PerspectiveScale", unless: 100)
            case .profile:
                // Lightroom gives one of these to every photo.
                let usual = ["", "Adobe Standard", "Adobe Color", "Adobe Monochrome", "Embedded"]
                return !usual.contains(text("CameraProfile") ?? "") || !usual.contains(lookName)
            case .calibration:
                return ["ShadowTint", "RedHue", "RedSaturation", "GreenHue", "GreenSaturation", "BlueHue",
                        "BlueSaturation"].contains { isSet($0) }
            case .pointColor: return hasPointColor
            case .defringe: return isSet("DefringePurpleAmount") || isSet("DefringeGreenAmount")
            case .lensBlur:
                guard case .text(let active)? = field("Active", of: "LensBlur") else { return false }
                return active.lowercased() == "true"
            case .hdr: return isSet("HDREditMode")
            }
        }

        /// Lightroom fills a slot that nobody uses with -1. Anything else in
        /// the list counts as an edit, also when it cannot be read.
        private var hasPointColor: Bool {
            func isPicked(_ value: XMPValue) -> Bool {
                switch value {
                case .text(let numbers):
                    return numbers.split(separator: ",", omittingEmptySubsequences: false).contains {
                        Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) != -1
                    }
                case .array(_, let colors): return colors.contains(where: isPicked)
                case .structure(let fields): return !fields.isEmpty
                case .qualified(let base, _): return isPicked(base)
                }
            }
            guard let colors = value("PointColors"), text("PointColors") != "" else { return false }
            return isPicked(colors)
        }

        private var lookName: String {
            guard case .text(let name)? = field("Name", of: "Look") else { return "" }
            return name
        }
    }
}
