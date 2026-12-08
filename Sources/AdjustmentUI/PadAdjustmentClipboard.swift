import PresetCore
import RawProcessingCore

/// In-memory clipboard shared by the Mac and iPad editors. It intentionally stores
/// only adjustment data; photo identity, rating, flag, keyword, source URL,
/// and metadata never cross through this value.
public struct AdjustmentClipboard: Equatable, Sendable {
    public let patch: AdjustmentPatch
    public let geometry: GeometryAdjustments?
    public let localAdjustments: [LocalAdjustment]?
    public let brushMasks: [BrushMask]?

    public init(
        patch: AdjustmentPatch,
        geometry: GeometryAdjustments? = nil,
        localAdjustments: [LocalAdjustment]? = nil,
        brushMasks: [BrushMask]? = nil
    ) {
        self.patch = patch
        self.geometry = geometry
        self.localAdjustments = localAdjustments
        self.brushMasks = brushMasks
    }

    public static func copying(
        from adjustments: PhotoAdjustments,
        groups: Set<AdjustmentSyncGroup>
    ) -> Self {
        copying(
            from: adjustments,
            fields: Set(groups.flatMap(\.fields)),
            includeGeometry: groups.contains(.geometry),
            includeLocalAdjustments: groups.contains(.localAdjustments)
        )
    }

    public var groups: Set<AdjustmentSyncGroup> {
        Set(AdjustmentSyncGroup.allCases.filter { group in
            switch group {
            case .geometry: geometry != nil
            case .localAdjustments: localAdjustments != nil || brushMasks != nil
            default: group.fields.contains(where: patch.contains)
            }
        })
    }

    public func restricted(to groups: Set<AdjustmentSyncGroup>) -> Self {
        let excluded = AdjustmentSyncGroup.all.subtracting(groups)
        return Self(
            patch: patch.excluding(Set(excluded.flatMap(\.fields))),
            geometry: groups.contains(.geometry) ? geometry : nil,
            localAdjustments: groups.contains(.localAdjustments) ? localAdjustments : nil,
            brushMasks: groups.contains(.localAdjustments) ? brushMasks : nil
        )
    }

    public static func copying(
        from adjustments: PhotoAdjustments,
        fields: Set<AdjustmentFieldID>,
        includeGeometry: Bool,
        includeLocalAdjustments: Bool
    ) -> Self {
        Self(
            patch: AdjustmentPatch.extracting(fields, from: adjustments),
            geometry: includeGeometry ? adjustments.geometry : nil,
            localAdjustments: includeLocalAdjustments ? adjustments.localAdjustments : nil,
            brushMasks: includeLocalAdjustments ? adjustments.brushMasks : nil
        )
    }
}

public typealias PadAdjustmentClipboard = AdjustmentClipboard
