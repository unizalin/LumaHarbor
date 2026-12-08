import Foundation
import Localization
import PresetCore

/// Display text for a preset, independent of its serialized metadata.
public struct PresetDisplayText {
    public let name: String
    public let groupPath: [String]

    public init(
        _ preset: PresetDocument,
        isBuiltIn: Bool,
        localize: (String) -> String = L10n.t
    ) {
        guard isBuiltIn,
              let builtIn = BuiltInPresetRepository.defaultPresets.first(where: { $0.id == preset.id }) else {
            name = preset.name
            groupPath = preset.groupPath
            return
        }
        name = localize(builtIn.name)
        groupPath = builtIn.groupPath.map(localize)
    }

    public init(_ preset: BuiltInLocalPreset, localize: (String) -> String = L10n.t) {
        name = localize(preset.rawValue)
        groupPath = []
    }

    /// Search accepts the displayed text and the original names used by existing workflows.
    public func matchesSearch(_ query: String, storedPreset: PresetDocument) -> Bool {
        let displayed = ([name] + groupPath).joined(separator: " ")
        let stored = ([storedPreset.name] + storedPreset.groupPath).joined(separator: " ")
        return [displayed, stored].contains {
            $0.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }
}
