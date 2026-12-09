import Foundation

/// A top-level XMP property and what the importer could do with its value.
public struct XMPImportField: Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        case applied
        case approximated
        case preservedOnly
        case unsupported
    }

    public let id: XMPPropertyID
    public let status: Status
    let adjustmentField: AdjustmentFieldID?
}

/// Names of the fields in one preset import. Counts describe the saved
/// preset, before it is applied to any particular photo.
public struct PresetImportSummary: Equatable, Identifiable, Sendable {
    public let id: UUID
    public let name: String
    public let isXMP: Bool
    public private(set) var applied: [String] = []
    public private(set) var approximated: [String] = []
    public private(set) var preservedOnly: [String] = []
    public private(set) var unsupported: [String] = []
    public private(set) var excluded: [String] = []

    public init(
        preset: PresetDocument,
        xmpFields: [XMPImportField]? = nil,
        excluding excludedFields: Set<AdjustmentFieldID> = []
    ) {
        id = preset.id
        name = preset.name
        isXMP = xmpFields != nil

        guard let xmpFields else {
            applied = AdjustmentFieldID.allCases.filter { preset.patch.contains($0) }.map(\.displayName)
            return
        }

        for field in xmpFields {
            let name = field.id.localName
            switch field.status {
            case .applied:
                applied.append(name)
            case .approximated:
                if let adjustment = field.adjustmentField, excludedFields.contains(adjustment) {
                    excluded.append(name)
                } else {
                    approximated.append(name)
                }
            case .preservedOnly:
                preservedOnly.append(name)
            case .unsupported:
                unsupported.append(name)
            }
        }
    }
}

public struct PresetImportResult: Equatable, Identifiable, Sendable {
    public let id = UUID()
    public let imported: [PresetImportSummary]
    public let failed: Int

    public init(imported: [PresetImportSummary], failed: Int) {
        self.imported = imported
        self.failed = failed
    }
}
