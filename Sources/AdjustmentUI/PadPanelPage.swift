import CoreGraphics

/// One page of the iPad panel, and its place in the portrait tool row.
public enum PadPanelPage: String, CaseIterable, Identifiable, Sendable {
    case tools
    case firstEdit
    case light
    case color
    case detail
    case geometry
    case local
    case preset
    case info

    public var id: Self { self }

    public init(domain: PadInspectorDomain, submode: PadAdjustSubmode) {
        switch domain {
        case .firstEdit: self = .firstEdit
        case .adjust:
            switch submode {
            case .light: self = .light
            case .color: self = .color
            case .detail: self = .detail
            }
        case .preset: self = .preset
        case .geometry: self = .geometry
        case .local: self = .local
        case .info: self = .info
        }
    }

    /// `nil` for the list of all tools, which leaves the open page as it is.
    public var domain: PadInspectorDomain? {
        switch self {
        case .tools: return nil
        case .firstEdit: return .firstEdit
        case .light, .color, .detail: return .adjust
        case .geometry: return .geometry
        case .local: return .local
        case .preset: return .preset
        case .info: return .info
        }
    }

    public var submode: PadAdjustSubmode? {
        switch self {
        case .light: return .light
        case .color: return .color
        case .detail: return .detail
        default: return nil
        }
    }

    public var titleKey: String {
        switch self {
        case .tools: return "Tools"
        case .firstEdit: return "One-Tap Edit"
        // Not "Light": that text names the light appearance in Settings.
        case .light: return "Tone"
        case .color: return "Color"
        case .detail: return "Detail"
        case .geometry: return "Geometry"
        case .local: return "Local Adjustments"
        case .preset: return "Presets"
        case .info: return "Info"
        }
    }

    public var symbol: String {
        switch self {
        case .tools: return "list.bullet"
        case .firstEdit: return FirstEditPreference.symbol
        case .light: return "sun.max"
        case .color: return "paintpalette"
        case .detail: return "mountain.2"
        case .geometry: return "crop.rotate"
        case .local: return "paintbrush.pointed"
        case .preset: return "sparkles"
        case .info: return "info.circle"
        }
    }

    /// The page's height in portrait: pages that need no scrolling are low, so
    /// that the photo gets the room, and lists are high.
    public func height(isCropping: Bool) -> PadPanelHeight {
        switch self {
        case .firstEdit: return .low
        case .geometry: return isCropping ? .low : .medium
        case .light, .color, .detail, .local: return .medium
        case .tools, .preset, .info: return .high
        }
    }
}

public enum PadPanelHeight: Equatable, Sendable {
    case low
    case medium
    case high
}
