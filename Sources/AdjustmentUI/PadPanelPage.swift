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
}

/// How much of the screen the panel takes in portrait.
public enum PadPanelHeight: CaseIterable, Equatable, Sendable {
    case low
    case medium
    case high

    public var titleKey: String {
        switch self {
        case .low: return "Small"
        case .medium: return "Medium"
        case .high: return "Large"
        }
    }

    public var higher: PadPanelHeight { self == .low ? .medium : .high }
    public var lower: PadPanelHeight { self == .high ? .medium : .low }
}

/// The height of the panel in portrait: what the user chose, and what the open
/// page makes of it. The chosen height comes back when the page is done.
public struct PadPanelHeightRule: Equatable, Sendable {
    /// `nil` until the user changes the height.
    public var chosen: PadPanelHeight?
    public var isCropping: Bool
    public var isReviewingSuggestions: Bool
    public var isAccessibilitySize: Bool

    public init(
        chosen: PadPanelHeight?, isCropping: Bool = false,
        isReviewingSuggestions: Bool = false, isAccessibilitySize: Bool = false
    ) {
        self.chosen = chosen
        self.isCropping = isCropping
        self.isReviewingSuggestions = isReviewingSuggestions
        self.isAccessibilitySize = isAccessibilitySize
    }

    /// The crop controls fit the lowest height and the photo needs the rest.
    /// The largest text sizes need the room for the controls.
    private var isFixed: Bool { isCropping && !isReviewingSuggestions && !isAccessibilitySize }

    /// The suggestions stand above a fixed row of buttons and need more than
    /// the lowest height.
    private func isTooLow(_ height: PadPanelHeight) -> Bool { isReviewingSuggestions && height == .low }

    public var shown: PadPanelHeight {
        if isFixed { return .low }
        let height = chosen ?? (isAccessibilitySize ? .high : .medium)
        return isTooLow(height) ? .medium : height
    }

    /// The height to keep after the user asks for `height`. A height that the
    /// open page does not show, or shows already, changes nothing.
    public func chosen(asking height: PadPanelHeight) -> PadPanelHeight? {
        isFixed || isTooLow(height) || height == shown ? chosen : height
    }
}
