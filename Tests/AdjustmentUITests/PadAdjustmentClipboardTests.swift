import XCTest
@testable import AdjustmentUI
import PresetCore
import RawProcessingCore

final class PadAdjustmentClipboardTests: XCTestCase {
    func testEveryAdjustmentFieldBelongsToExactlyOneGroup() {
        let mapped = AdjustmentSyncGroup.allCases.flatMap(\.fields)
        XCTAssertEqual(mapped.count, AdjustmentFieldID.allCases.count)
        XCTAssertEqual(Set(mapped), Set(AdjustmentFieldID.allCases))
        XCTAssertEqual(AdjustmentSyncGroup.whiteBalance.fields, [.basicTemperature, .basicTint])
        XCTAssertEqual(AdjustmentSyncGroup.all.subtracting(AdjustmentSyncGroup.defaults), [.geometry, .localAdjustments])
    }

    func testRememberedGroupsAreDeviceLocalAndReadOnNextOpen() throws {
        let domain = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        XCTAssertEqual(AdjustmentSyncGroup.selection(in: defaults), AdjustmentSyncGroup.defaults)
        AdjustmentSyncGroup.remember([.toneCurve, .geometry], in: defaults)
        let reopened = try XCTUnwrap(UserDefaults(suiteName: domain))
        XCTAssertEqual(AdjustmentSyncGroup.selection(in: reopened), [.toneCurve, .geometry])
    }

    func testCopyIncludesOnlySelectedAdjustmentFieldsAndOptionalSpatialEdits() {
        var adjustments = PhotoAdjustments.neutral
        adjustments.exposure = 1
        adjustments.geometry.rotationDegrees = 90
        adjustments.localAdjustments = [LocalAdjustment(kind: .linearGradient)]

        let clipboard = PadAdjustmentClipboard.copying(
            from: adjustments,
            fields: [.basicExposure],
            includeGeometry: true,
            includeLocalAdjustments: false
        )

        XCTAssertTrue(clipboard.patch.contains(.basicExposure))
        XCTAssertFalse(clipboard.patch.contains(.basicContrast))
        XCTAssertEqual(clipboard.geometry?.rotationDegrees, 90)
        XCTAssertNil(clipboard.localAdjustments)
    }

    func testClipboardNeverCarriesPhotoIdentityOrCatalogMetadata() {
        let clipboard = PadAdjustmentClipboard.copying(
            from: .neutral,
            fields: [],
            includeGeometry: false,
            includeLocalAdjustments: false
        )
        let mirror = Mirror(reflecting: clipboard)
        XCTAssertFalse(mirror.children.contains { $0.label == "photoID" })
        XCTAssertFalse(mirror.children.contains { $0.label == "keyword" })
        XCTAssertFalse(mirror.children.contains { $0.label == "sourceURL" })
    }

    func testLocalOptInClipboardCarriesLegacyAndNewBrushCollectionsIndependently() {
        var adjustments = PhotoAdjustments.neutral
        let legacy = LocalAdjustment(kind: .linearGradient, adjustments: .init(
            splitToning: .init(shadowHue: 240, shadowSaturation: 50, highlightHue: 30, highlightSaturation: 65, balance: 12),
            gradientColors: .init(start: .init(hue: 32, saturation: 0.5), end: .init(hue: 230, saturation: 0.3))
        ))
        let brushMask = BrushMask(name: "new")
        adjustments.localAdjustments = [legacy]
        adjustments.brushMasks = [brushMask]

        let clipboard = PadAdjustmentClipboard.copying(
            from: adjustments,
            fields: [],
            includeGeometry: false,
            includeLocalAdjustments: true
        )

        XCTAssertEqual(clipboard.localAdjustments, [legacy])
        XCTAssertEqual(clipboard.brushMasks, [brushMask])
    }
    func testCopyAndPasteKeepEachLocalAdjustmentsBlendVersion() throws {
        var legacy = LocalAdjustment(kind: .radialGradient, opacity: 50, adjustments: .init(exposure: 1))
        legacy.blendVersion = LocalAdjustment.legacyBlendVersion
        let linear = LocalAdjustment(kind: .linearGradient, opacity: 50, adjustments: .init(exposure: -1))
        var adjustments = PhotoAdjustments.neutral
        adjustments.localAdjustments = [legacy, linear]

        let clipboard = PadAdjustmentClipboard.copying(from: adjustments, groups: [.localAdjustments])
        let pasted = try XCTUnwrap(clipboard.restricted(to: AdjustmentSyncGroup.all).localAdjustments)

        XCTAssertEqual(pasted.map(\.blendVersion), [LocalAdjustment.legacyBlendVersion, LocalAdjustment.linearBlendVersion])
    }

    func testCopyAndPasteCarrySkyMasksAsParameters() throws {
        var combined = LocalAdjustment(kind: .brush, adjustments: .init(exposure: 1))
        combined.appendComponent(LocalMaskComponent(kind: .sky, isInverted: true, operation: .subtract))
        let sky = LocalAdjustment(kind: .sky, opacity: 60, adjustments: .init(exposure: -0.5))
        var adjustments = PhotoAdjustments.neutral
        adjustments.localAdjustments = [sky, combined]

        let clipboard = PadAdjustmentClipboard.copying(from: adjustments, groups: [.localAdjustments])
        let pasted = try XCTUnwrap(clipboard.restricted(to: AdjustmentSyncGroup.all).localAdjustments)

        XCTAssertEqual(pasted, [sky, combined])
        XCTAssertEqual(pasted.last?.components?.map(\.kind), [.brush, .sky])
        XCTAssertNil(PadAdjustmentClipboard.copying(from: adjustments, groups: []).localAdjustments)
    }
}
