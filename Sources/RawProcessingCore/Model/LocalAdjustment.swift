import Foundation

/// A spatial edit with one shared adjustment patch and an optional stack of masks.
public struct LocalAdjustment: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: UUID
    private var baseKind: LocalAdjustmentKind
    private var baseGeometry: LocalAdjustmentGeometry
    private var baseIsInverted: Bool

    public var kind: LocalAdjustmentKind {
        get { baseKind }
        set {
            guard let componentKind = LocalMaskKind(rawValue: newValue.rawValue) else {
                components = nil
                baseKind = newValue
                return
            }
            baseKind = newValue
            if components?.isEmpty == false { components?[0].kind = componentKind }
        }
    }
    public var isEnabled: Bool
    public var name: String
    public var opacity: Double
    public var isInverted: Bool {
        get { baseIsInverted }
        set {
            baseIsInverted = newValue
            if components?.isEmpty == false { components?[0].isInverted = newValue }
        }
    }
    public var geometry: LocalAdjustmentGeometry {
        get { baseGeometry }
        set {
            baseGeometry = newValue
            if components?.isEmpty == false { components?[0].geometry = newValue }
        }
    }
    public var adjustments: LocalAdjustmentPatch

    /// The mask algorithm this entry was made with (D-018 item 6, D-057, D-059, D-062).
    ///
    /// `legacyBlendVersion` applies `opacity` twice, so 50% mixes about 25%.
    /// Entries saved before the fix have no version key and decode as legacy,
    /// so they keep their look. New entries use `currentBlendVersion`.
    /// Combined masks and gradient colors always blend linearly. The oval size
    /// follows the version in single and combined masks.
    public var blendVersion: Int

    /// Opacity applied to both the mask value and its alpha.
    public static let legacyBlendVersion = 1
    /// Opacity applied once: 50% mixes half of the effect.
    public static let linearBlendVersion = 2
    /// Also draws a radial mask that is taller than wide at the size of its
    /// outline. Older versions draw it too large on both axes (D-057).
    public static let exactOvalBlendVersion = 3
    /// Also inverts a single mask with transparent edges: a gradient, a brush,
    /// or the subject fallback, which background inverts. In older versions
    /// those masks do nothing (D-059).
    public static let singleMaskInvertBlendVersion = 4
    /// Also keeps the outline of a found subject on the subject after a crop.
    /// Older versions draw it beside the subject (D-062).
    public static let croppedSubjectBlendVersion = 5
    /// The version a newly created entry uses.
    public static let currentBlendVersion = croppedSubjectBlendVersion

    /// The first component is the base. Its operation is ignored.
    /// A missing or empty list uses the legacy single mask.
    public var components: [LocalMaskComponent]? {
        didSet {
            if baseKind == .spotHeal {
                components = nil
            } else {
                syncBaseMask()
            }
        }
    }

    private mutating func syncBaseMask() {
        guard let base = components?.first else { return }
        baseKind = base.kind.adjustmentKind
        baseGeometry = base.geometry
        baseIsInverted = base.isInverted
    }

    public init(
        id: UUID = UUID(),
        kind: LocalAdjustmentKind,
        isEnabled: Bool = true,
        name: String = "",
        opacity: Double = 100,
        isInverted: Bool = false,
        geometry: LocalAdjustmentGeometry? = nil,
        adjustments: LocalAdjustmentPatch = LocalAdjustmentPatch(),
        components: [LocalMaskComponent]? = nil,
        blendVersion: Int = LocalAdjustment.currentBlendVersion
    ) {
        self.id = id
        self.blendVersion = blendVersion
        self.baseKind = kind
        self.isEnabled = isEnabled
        self.name = name
        self.opacity = Swift.min(Swift.max(opacity, 0), 100)
        self.baseIsInverted = isInverted
        self.baseGeometry = geometry ?? (kind == .linearGradient ? .defaultLinearGradient : .neutral)
        self.adjustments = adjustments
        self.components = kind == .spotHeal ? nil : components
        syncBaseMask()
    }

    /// Keep the existing mask as the base when starting a combination.
    public mutating func appendComponent(_ component: LocalMaskComponent) {
        guard let kind = LocalMaskKind(rawValue: kind.rawValue) else { return }
        if components?.isEmpty != false {
            components = [LocalMaskComponent(kind: kind, geometry: geometry, isInverted: isInverted)]
        }
        components?.append(component)
    }

    /// Backwards-compatible initializer matching the 5-argument signature
    public init(
        id: UUID = UUID(),
        kind: LocalAdjustmentKind,
        isEnabled: Bool = true,
        geometry: LocalAdjustmentGeometry? = nil,
        adjustments: LocalAdjustmentPatch = LocalAdjustmentPatch()
    ) {
        self.init(
            id: id,
            kind: kind,
            isEnabled: isEnabled,
            name: "",
            opacity: 100,
            isInverted: false,
            geometry: geometry,
            adjustments: adjustments
        )
    }

    // MARK: - Codable

    private enum CodingKeys: String, CodingKey {
        case id, kind, isEnabled, name, opacity, isInverted, geometry, adjustments, components, blendVersion
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.blendVersion = try container.decodeIfPresent(Int.self, forKey: .blendVersion) ?? Self.legacyBlendVersion
        self.baseKind = try container.decode(LocalAdjustmentKind.self, forKey: .kind)
        self.isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        self.name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        self.opacity = try container.decodeIfPresent(Double.self, forKey: .opacity) ?? 100
        self.baseIsInverted = try container.decodeIfPresent(Bool.self, forKey: .isInverted) ?? false
        self.baseGeometry = try container.decodeIfPresent(LocalAdjustmentGeometry.self, forKey: .geometry) ?? .neutral
        self.adjustments = try container.decodeIfPresent(LocalAdjustmentPatch.self, forKey: .adjustments) ?? LocalAdjustmentPatch()
        self.components = baseKind == .spotHeal ? nil : try container.decodeIfPresent([LocalMaskComponent].self, forKey: .components)
        syncBaseMask()
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(kind, forKey: .kind)
        try container.encode(isEnabled, forKey: .isEnabled)
        if !name.isEmpty {
            try container.encode(name, forKey: .name)
        }
        if opacity != 100 {
            try container.encode(opacity, forKey: .opacity)
        }
        if isInverted {
            try container.encode(isInverted, forKey: .isInverted)
        }
        try container.encode(geometry, forKey: .geometry)
        try container.encode(adjustments, forKey: .adjustments)
        if kind != .spotHeal {
            try container.encodeIfPresent(components, forKey: .components)
        }
        // A missing key means legacy, so a legacy entry saves the same bytes as before.
        if blendVersion != Self.legacyBlendVersion {
            try container.encode(blendVersion, forKey: .blendVersion)
        }
    }
}

public enum LocalAdjustmentKind: String, Codable, Equatable, Hashable, Sendable {
    case linearGradient
    case radialGradient
    case brush
    case luminanceRange
    case colorRange
    case subject
    case background
    case spotHeal
    /// AI sky (W2-1). The sidecar stores only parameters; the coarse mask
    /// lives in the app cache (`SkyMaskStore`) and is rebuilt when missing.
    case sky
}

public enum LocalMaskKind: String, Codable, CaseIterable, Hashable, Sendable {
    case linearGradient, radialGradient, brush, luminanceRange, colorRange, subject, background, sky

    public var adjustmentKind: LocalAdjustmentKind {
        switch self {
        case .linearGradient: return .linearGradient
        case .radialGradient: return .radialGradient
        case .brush: return .brush
        case .luminanceRange: return .luminanceRange
        case .colorRange: return .colorRange
        case .subject: return .subject
        case .background: return .background
        case .sky: return .sky
        }
    }

    /// Raw values this build can decode, for the unknown-kind check in
    /// `PhotoAdjustments` decoding.
    static let knownRawValues = Set(allCases.map(\.rawValue))
}

public enum LocalMaskOperation: String, Codable, CaseIterable, Hashable, Sendable {
    case add, subtract, intersect
}

public struct LocalMaskComponent: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var kind: LocalMaskKind
    public var geometry: LocalAdjustmentGeometry
    public var isInverted: Bool
    public var operation: LocalMaskOperation

    public init(
        id: UUID = UUID(),
        kind: LocalMaskKind,
        geometry: LocalAdjustmentGeometry? = nil,
        isInverted: Bool = false,
        operation: LocalMaskOperation = .add
    ) {
        self.id = id
        self.kind = kind
        self.geometry = geometry ?? (kind == .linearGradient ? .defaultLinearGradient : .neutral)
        self.isInverted = isInverted
        self.operation = operation
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, geometry, isInverted, operation
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(UUID.self, forKey: .id),
            kind: try container.decode(LocalMaskKind.self, forKey: .kind),
            geometry: try container.decodeIfPresent(LocalAdjustmentGeometry.self, forKey: .geometry) ?? .neutral,
            isInverted: try container.decodeIfPresent(Bool.self, forKey: .isInverted) ?? false,
            operation: try container.decodeIfPresent(LocalMaskOperation.self, forKey: .operation) ?? .add
        )
    }
}

/// Copy/delete/select as list surgery on the plain array `PhotoAdjustments
/// .localAdjustments` already is (Phase 4 Task 4.2's own "model tests for
/// copy/delete/select" requirement) -- there is no service or view model
/// yet (Task 4.3 is the first Mac UI), so this is exactly what a future
/// "Duplicate"/"Delete"/tap-to-select action needs the schema layer to
/// support, matching how `LibraryViewModel.duplicateAsVirtualCopy`/
/// `deleteVirtualCopy` sit directly on top of equally plain model
/// operations for Phase 3's virtual copies.
extension Array where Element == LocalAdjustment {
    /// Inserts a fresh-identity copy of the entry matching `id` immediately
    /// after it, leaving everything else (including elements after the
    /// original) in the same relative order. A no-op, not a crash, if `id`
    /// isn't found -- matches `removing(_:)`'s own tolerance for a stale
    /// reference (e.g. the entry was already deleted by a concurrent edit).
    public func duplicating(_ id: UUID) -> [LocalAdjustment] {
        guard let index = firstIndex(where: { $0.id == id }) else { return self }
        var copy = self[index]
        copy.id = UUID()
        if let components = copy.components {
            copy.components = components.map { component in
                var duplicate = component
                duplicate.id = UUID()
                return duplicate
            }
        }
        var result = self
        result.insert(copy, at: index + 1)
        return result
    }

    /// Removes the entry matching `id`. A no-op if `id` isn't found.
    public func removing(_ id: UUID) -> [LocalAdjustment] {
        var result = self
        result.removeAll { $0.id == id }
        return result
    }

    /// Removing the base promotes the next component. Removing the last
    /// component removes its adjustment.
    public func removingMaskComponent(_ componentID: UUID, from adjustmentID: UUID) -> [LocalAdjustment] {
        guard let index = firstIndex(where: { $0.id == adjustmentID }),
              var components = self[index].components,
              let componentIndex = components.firstIndex(where: { $0.id == componentID }) else { return self }
        components.remove(at: componentIndex)
        guard !components.isEmpty else { return removing(adjustmentID) }
        if componentIndex == 0 { components[0].operation = .add }
        var result = self
        result[index].components = components
        return result
    }

    /// Looks up the entry matching `id` -- the model-layer half of "the
    /// user tapped/selected this one"; which `id` counts as selected is a
    /// future UI's own state, not this array's.
    public func selecting(_ id: UUID) -> LocalAdjustment? {
        first { $0.id == id }
    }
}

/// Spot heal's sampling modes (design spec §6.7).
public enum SpotHealMode: String, Codable, Equatable, Hashable, Sendable {
    /// Auto-sampled surrounding texture — no source point needed.
    case heal
    /// Sampled from an explicit source point the user placed.
    case clone
    /// Red-eye removal mode.
    case redEye
}

public struct BrushPoint: Codable, Equatable, Hashable, Sendable {
    public var x: Double { didSet { x = Swift.min(Swift.max(x.isFinite ? x : 0, 0), 1) } }
    public var y: Double { didSet { y = Swift.min(Swift.max(y.isFinite ? y : 0, 0), 1) } }
    public var pressure: Double? { didSet { pressure = pressure.map { Swift.min(Swift.max($0.isFinite ? $0 : 1, 0), 1) } } }

    public init(x: Double, y: Double, pressure: Double? = nil) {
        self.x = Swift.min(Swift.max(x.isFinite ? x : 0, 0), 1)
        self.y = Swift.min(Swift.max(y.isFinite ? y : 0, 0), 1)
        self.pressure = pressure.map { Swift.min(Swift.max($0.isFinite ? $0 : 1, 0), 1) }
    }
}

public struct BrushStroke: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var points: [BrushPoint]
    public var radius: Double { didSet { radius = Swift.min(Swift.max(radius.isFinite ? radius : 0.05, 0.001), 1) } }
    public var feather: Double { didSet { feather = Swift.min(Swift.max(feather.isFinite ? feather : 50, 0), 100) } }

    public init(
        id: UUID = UUID(),
        points: [BrushPoint] = [],
        radius: Double = 0.05,
        feather: Double = 50
    ) {
        self.id = id
        self.points = points
        self.radius = Swift.min(Swift.max(radius.isFinite ? radius : 0.05, 0.001), 1)
        self.feather = Swift.min(Swift.max(feather.isFinite ? feather : 50, 0), 100)
    }
}

/// Parametric geometry for one local adjustment.
public struct LocalAdjustmentGeometry: Codable, Equatable, Hashable, Sendable {
    public var x: Double { didSet { x = Self.clampToUnit(x) } }
    public var y: Double { didSet { y = Self.clampToUnit(y) } }
    public var angleDegrees: Double { didSet { angleDegrees = angleDegrees.isFinite ? angleDegrees : 0 } }
    public var range: Double { didSet { range = Self.clampToUnit(range) } }
    public var sourceX: Double? { didSet { sourceX = sourceX.map(Self.clampToUnit) } }
    public var sourceY: Double? { didSet { sourceY = sourceY.map(Self.clampToUnit) } }
    public var radius: Double { didSet { radius = Self.clampToUnit(radius) } }
    public var feather: Double { didSet { feather = Self.clamp(feather, to: Self.featherRange) } }
    public var healMode: SpotHealMode

    // P5 Advanced Masks additions:
    public var radialRadiusY: Double? { didSet { radialRadiusY = radialRadiusY.map(Self.clampToUnit) } }
    public var brushStrokes: [BrushStroke]
    public var luminanceMin: Double? { didSet { luminanceMin = luminanceMin.map(Self.clampToUnit) } }
    public var luminanceMax: Double? { didSet { luminanceMax = luminanceMax.map(Self.clampToUnit) } }
    public var colorTargetHue: Double? {
        didSet {
            colorTargetHue = colorTargetHue.map { hue in
                guard hue.isFinite else { return 0 }
                let rem = hue.truncatingRemainder(dividingBy: 360)
                return rem < 0 ? rem + 360 : rem
            }
        }
    }
    public var colorHueTolerance: Double? {
        didSet {
            colorHueTolerance = colorHueTolerance.map { tol in
                guard tol.isFinite else { return 30 }
                return Swift.min(Swift.max(tol, 0), 180)
            }
        }
    }
    public var maskRelativePath: String?
    public var sourceFingerprint: String?
    public var maskDigest: String?
    public var visionRevision: Int?
    public var reconstructionNeeded: Bool
    public var redEyePupilRadius: Double? { didSet { redEyePupilRadius = redEyePupilRadius.map(Self.clampToUnit) } }

    public static let unitRange: ClosedRange<Double> = 0...1
    public static let featherRange: ClosedRange<Double> = 0...100

    public init(
        x: Double = 0.5,
        y: Double = 0.5,
        angleDegrees: Double = 0,
        range: Double = 0.3,
        sourceX: Double? = nil,
        sourceY: Double? = nil,
        radius: Double = 0.05,
        feather: Double = 50,
        healMode: SpotHealMode = .heal,
        radialRadiusY: Double? = nil,
        brushStrokes: [BrushStroke] = [],
        luminanceMin: Double? = nil,
        luminanceMax: Double? = nil,
        colorTargetHue: Double? = nil,
        colorHueTolerance: Double? = nil,
        maskRelativePath: String? = nil,
        sourceFingerprint: String? = nil,
        maskDigest: String? = nil,
        visionRevision: Int? = nil,
        reconstructionNeeded: Bool = false,
        redEyePupilRadius: Double? = nil
    ) {
        self.x = Self.clampToUnit(x)
        self.y = Self.clampToUnit(y)
        self.angleDegrees = angleDegrees.isFinite ? angleDegrees : 0
        self.range = Self.clampToUnit(range)
        self.sourceX = sourceX.map(Self.clampToUnit)
        self.sourceY = sourceY.map(Self.clampToUnit)
        self.radius = Self.clampToUnit(radius)
        self.feather = Self.clamp(feather, to: Self.featherRange)
        self.healMode = healMode
        self.radialRadiusY = radialRadiusY.map(Self.clampToUnit)
        self.brushStrokes = brushStrokes
        self.luminanceMin = luminanceMin.map(Self.clampToUnit)
        self.luminanceMax = luminanceMax.map(Self.clampToUnit)
        self.colorTargetHue = colorTargetHue.map { hue in
            guard hue.isFinite else { return 0 }
            let rem = hue.truncatingRemainder(dividingBy: 360)
            return rem < 0 ? rem + 360 : rem
        }
        self.colorHueTolerance = colorHueTolerance.map { tol in
            guard tol.isFinite else { return 30 }
            return Swift.min(Swift.max(tol, 0), 180)
        }
        self.maskRelativePath = maskRelativePath
        self.sourceFingerprint = sourceFingerprint
        self.maskDigest = maskDigest
        self.visionRevision = visionRevision
        self.reconstructionNeeded = reconstructionNeeded
        self.redEyePupilRadius = redEyePupilRadius.map(Self.clampToUnit)
    }

    public static let neutral = LocalAdjustmentGeometry()
    public static let defaultLinearGradient = LocalAdjustmentGeometry(angleDegrees: -90)

    /// Clockwise angle of the gradient boundary shown in the inspector.
    /// The stored angle points toward full effect, perpendicular to this line.
    public var linearGradientLineAngle: Double {
        get { Self.normalizedAngle(angleDegrees + 90) }
        set { angleDegrees = Self.normalizedAngle(newValue - 90) }
    }

    private static func normalizedAngle(_ angle: Double) -> Double {
        let wrapped = angle.truncatingRemainder(dividingBy: 360)
        if wrapped > 180 { return wrapped - 360 }
        if wrapped < -180 { return wrapped + 360 }
        return wrapped
    }

    private static func clampToUnit(_ value: Double) -> Double {
        clamp(value, to: unitRange)
    }

    private static func clamp(_ value: Double, to bounds: ClosedRange<Double>) -> Double {
        guard value.isFinite else { return bounds.lowerBound }
        return Swift.min(Swift.max(value, bounds.lowerBound), bounds.upperBound)
    }

    // MARK: - Codable

    private enum CodingKeys: String, CodingKey {
        case x, y, angleDegrees, range, sourceX, sourceY, radius, feather, healMode
        case radialRadiusY, brushStrokes, luminanceMin, luminanceMax
        case colorTargetHue, colorHueTolerance
        case maskRelativePath, sourceFingerprint, maskDigest, visionRevision, reconstructionNeeded
        case redEyePupilRadius
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            x: try container.decodeIfPresent(Double.self, forKey: .x) ?? 0.5,
            y: try container.decodeIfPresent(Double.self, forKey: .y) ?? 0.5,
            angleDegrees: try container.decodeIfPresent(Double.self, forKey: .angleDegrees) ?? 0,
            range: try container.decodeIfPresent(Double.self, forKey: .range) ?? 0.3,
            sourceX: try container.decodeIfPresent(Double.self, forKey: .sourceX),
            sourceY: try container.decodeIfPresent(Double.self, forKey: .sourceY),
            radius: try container.decodeIfPresent(Double.self, forKey: .radius) ?? 0.05,
            feather: try container.decodeIfPresent(Double.self, forKey: .feather) ?? 50,
            healMode: try container.decodeIfPresent(SpotHealMode.self, forKey: .healMode) ?? .heal,
            radialRadiusY: try container.decodeIfPresent(Double.self, forKey: .radialRadiusY),
            brushStrokes: try container.decodeIfPresent([BrushStroke].self, forKey: .brushStrokes) ?? [],
            luminanceMin: try container.decodeIfPresent(Double.self, forKey: .luminanceMin),
            luminanceMax: try container.decodeIfPresent(Double.self, forKey: .luminanceMax),
            colorTargetHue: try container.decodeIfPresent(Double.self, forKey: .colorTargetHue),
            colorHueTolerance: try container.decodeIfPresent(Double.self, forKey: .colorHueTolerance),
            maskRelativePath: try container.decodeIfPresent(String.self, forKey: .maskRelativePath),
            sourceFingerprint: try container.decodeIfPresent(String.self, forKey: .sourceFingerprint),
            maskDigest: try container.decodeIfPresent(String.self, forKey: .maskDigest),
            visionRevision: try container.decodeIfPresent(Int.self, forKey: .visionRevision),
            reconstructionNeeded: try container.decodeIfPresent(Bool.self, forKey: .reconstructionNeeded) ?? false,
            redEyePupilRadius: try container.decodeIfPresent(Double.self, forKey: .redEyePupilRadius)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(x, forKey: .x)
        try container.encode(y, forKey: .y)
        try container.encode(angleDegrees, forKey: .angleDegrees)
        try container.encode(range, forKey: .range)
        try container.encodeIfPresent(sourceX, forKey: .sourceX)
        try container.encodeIfPresent(sourceY, forKey: .sourceY)
        try container.encode(radius, forKey: .radius)
        try container.encode(feather, forKey: .feather)
        try container.encode(healMode, forKey: .healMode)
        try container.encodeIfPresent(radialRadiusY, forKey: .radialRadiusY)
        if !brushStrokes.isEmpty {
            try container.encode(brushStrokes, forKey: .brushStrokes)
        }
        try container.encodeIfPresent(luminanceMin, forKey: .luminanceMin)
        try container.encodeIfPresent(luminanceMax, forKey: .luminanceMax)
        try container.encodeIfPresent(colorTargetHue, forKey: .colorTargetHue)
        try container.encodeIfPresent(colorHueTolerance, forKey: .colorHueTolerance)
        try container.encodeIfPresent(maskRelativePath, forKey: .maskRelativePath)
        try container.encodeIfPresent(sourceFingerprint, forKey: .sourceFingerprint)
        try container.encodeIfPresent(maskDigest, forKey: .maskDigest)
        try container.encodeIfPresent(visionRevision, forKey: .visionRevision)
        if reconstructionNeeded {
            try container.encode(reconstructionNeeded, forKey: .reconstructionNeeded)
        }
        try container.encodeIfPresent(redEyePupilRadius, forKey: .redEyePupilRadius)
    }
}

/// A local color swatch. Hue is in degrees and saturation is the blend strength.
public struct LocalColorOverlay: Codable, Equatable, Hashable, Sendable {
    public let hue: Double
    public let saturation: Double

    public init(hue: Double, saturation: Double) {
        self.hue = hue.isFinite ? Swift.min(Swift.max(hue, 0), 360) : 0
        self.saturation = saturation.isFinite ? Swift.min(Swift.max(saturation, 0), 1) : 0
    }

    private enum CodingKeys: String, CodingKey { case hue, saturation }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            hue: try container.decode(Double.self, forKey: .hue),
            saturation: try container.decode(Double.self, forKey: .saturation)
        )
    }
}

/// Colors at the two ends of a base linear gradient. An unset end has no tint.
public struct LinearGradientColors: Codable, Equatable, Hashable, Sendable {
    public var start: LocalColorOverlay?
    public var end: LocalColorOverlay?

    public init(start: LocalColorOverlay? = nil, end: LocalColorOverlay? = nil) {
        self.start = start
        self.end = end
    }

    public var isIdentity: Bool { (start?.saturation ?? 0) == 0 && (end?.saturation ?? 0) == 0 }
}

/// Adjustments shared by the components of one local mask.
/// Unset fields decode as `nil` and leave the corresponding adjustment at identity.
public struct LocalAdjustmentPatch: Codable, Equatable, Hashable, Sendable {
    public var exposure: Double?
    public var contrast: Double?
    public var highlights: Double?
    public var shadows: Double?
    public var whites: Double?
    public var blacks: Double?
    public var saturation: Double?
    public var temperature: Double?
    public var tint: Double?
    public var colorOverlay: LocalColorOverlay?
    public var clarity: Double?
    public var dehaze: Double?
    public var sharpness: Double?
    public var noiseReduction: Double?
    public var splitToning: SplitToning?
    /// Only the base linear gradient supplies the direction and transition.
    public var gradientColors: LinearGradientColors?

    public init(
        exposure: Double? = nil,
        contrast: Double? = nil,
        highlights: Double? = nil,
        shadows: Double? = nil,
        whites: Double? = nil,
        blacks: Double? = nil,
        saturation: Double? = nil,
        temperature: Double? = nil,
        tint: Double? = nil,
        colorOverlay: LocalColorOverlay? = nil,
        clarity: Double? = nil,
        dehaze: Double? = nil,
        sharpness: Double? = nil,
        noiseReduction: Double? = nil,
        splitToning: SplitToning? = nil,
        gradientColors: LinearGradientColors? = nil
    ) {
        self.exposure = exposure
        self.contrast = contrast
        self.highlights = highlights
        self.shadows = shadows
        self.whites = whites
        self.blacks = blacks
        self.saturation = saturation
        self.temperature = temperature
        self.tint = tint
        self.colorOverlay = colorOverlay
        self.clarity = clarity
        self.dehaze = dehaze
        self.sharpness = sharpness
        self.noiseReduction = noiseReduction
        self.splitToning = splitToning
        self.gradientColors = gradientColors
    }

    public var isEmpty: Bool {
        isMaskedPatchEmpty && (gradientColors?.isIdentity ?? true)
    }

    var isMaskedPatchEmpty: Bool {
        exposure == nil && contrast == nil && highlights == nil && shadows == nil
            && whites == nil && blacks == nil && saturation == nil
            && temperature == nil && tint == nil
            && colorOverlay == nil && clarity == nil && dehaze == nil
            && sharpness == nil && noiseReduction == nil && (splitToning?.isIdentity ?? true)
    }
}
