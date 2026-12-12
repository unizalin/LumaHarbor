import Foundation
import RawProcessingCore

/// Identifies the mask a slider or canvas gesture started editing.
public struct LocalMaskEditTarget: Identifiable {
    public let adjustmentID: UUID
    public let componentID: UUID?
    public let kind: LocalAdjustmentKind
    public let geometry: LocalAdjustmentGeometry
    public let isInverted: Bool

    public var id: UUID { componentID ?? adjustmentID }

    public init(_ adjustment: LocalAdjustment, component: LocalMaskComponent? = nil) {
        adjustmentID = adjustment.id
        componentID = component?.id
        kind = component?.kind.adjustmentKind ?? adjustment.kind
        geometry = component?.geometry ?? adjustment.geometry
        isInverted = component?.isInverted ?? adjustment.isInverted
    }

    public func updateGeometry(
        in adjustments: inout PhotoAdjustments,
        _ change: (inout LocalAdjustmentGeometry) -> Void
    ) {
        guard let index = adjustments.localAdjustments.firstIndex(where: { $0.id == adjustmentID }) else { return }
        if let componentID {
            guard var components = adjustments.localAdjustments[index].components,
                  let componentIndex = components.firstIndex(where: { $0.id == componentID }) else { return }
            change(&components[componentIndex].geometry)
            adjustments.localAdjustments[index].components = components
        } else if adjustments.localAdjustments[index].components?.isEmpty != false {
            change(&adjustments.localAdjustments[index].geometry)
        }
    }
}
