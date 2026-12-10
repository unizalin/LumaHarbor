import XCTest
@testable import PhotoLibraryCore
import RawProcessingCore

final class SidecarMaskCombinationTests: XCTestCase {
    // Frozen v5 payload from before mask components were introduced.
    private let legacyJSON = """
    {
      "schemaVersion": 5,
      "photoID": "00000000-0000-0000-0000-000000000001",
      "sourceRelativePath": "S1",
      "sourceFingerprint": { "fileSize": 0, "edgeDigest": "synthetic" },
      "adjustments": {
        "brushMasks": [],
        "localAdjustments": [{
          "id": "00000000-0000-0000-0000-000000000002",
          "kind": "linearGradient",
          "geometry": { "x": 0.25, "angleDegrees": 45 },
          "isInverted": true,
          "adjustments": { "exposure": 0.5 }
        }]
      },
      "createdAt": "2026-12-07T00:00:00Z",
      "modifiedAt": "2026-12-07T00:00:00Z"
    }
    """

    func testDecodesFrozenV5WithoutComponents() throws {
        let sidecar = try SidecarCoding.decode(PhotoSidecar.self, from: Data(legacyJSON.utf8))
        let mask = try XCTUnwrap(sidecar.adjustments.localAdjustments.first)
        XCTAssertEqual(sidecar.schemaVersion, 5)
        XCTAssertNil(mask.components)
        XCTAssertEqual(mask.kind, .linearGradient)
        XCTAssertEqual(mask.geometry.x, 0.25)
        XCTAssertEqual(mask.geometry.angleDegrees, 45)
        XCTAssertTrue(mask.isInverted)
        XCTAssertEqual(mask.adjustments.exposure, 0.5)
        XCTAssertNil(mask.adjustments.colorOverlay)
        XCTAssertNil(mask.adjustments.clarity)
        XCTAssertNil(mask.adjustments.dehaze)
        XCTAssertNil(mask.adjustments.sharpness)
        XCTAssertNil(mask.adjustments.noiseReduction)
        XCTAssertNil(mask.adjustments.splitToning)
        XCTAssertNil(mask.adjustments.gradientColors)
    }

    func testV5RoundTripsLocalColorAndDetail() throws {
        var sidecar = try SidecarCoding.decode(PhotoSidecar.self, from: Data(legacyJSON.utf8))
        let patch = LocalAdjustmentPatch(
            exposure: 0.5, colorOverlay: LocalColorOverlay(hue: 215, saturation: 0.4),
            clarity: -10, dehaze: 15, sharpness: 40, noiseReduction: 20,
            splitToning: .init(shadowHue: 235, shadowSaturation: 62, highlightHue: 38, highlightSaturation: 55, balance: -15),
            gradientColors: .init(start: .init(hue: 45, saturation: 0.6), end: .init(hue: 237, saturation: 0.35))
        )
        sidecar.adjustments.localAdjustments[0].adjustments = patch

        let bytes = try SidecarCoding.encode(sidecar)
        let restored = try SidecarCoding.decode(PhotoSidecar.self, from: bytes)
        XCTAssertEqual(restored.schemaVersion, 5)
        XCTAssertEqual(restored.adjustments.localAdjustments.first?.adjustments, patch)
    }

    func testComponentWithOnlyIdentityAndKindDecodesWithDefaults() throws {
        let data = Data("""
        {"id":"00000000-0000-0000-0000-000000000003","kind":"radialGradient"}
        """.utf8)
        let component = try SidecarCoding.decode(LocalMaskComponent.self, from: data)
        XCTAssertEqual(component.kind, .radialGradient)
        XCTAssertEqual(component.geometry, .neutral)
        XCTAssertFalse(component.isInverted)
        XCTAssertEqual(component.operation, .add)
    }

    func testV5RoundTripsOrderedComponentsAndKeepsLegacyBaseFields() throws {
        var original = try SidecarCoding.decode(PhotoSidecar.self, from: Data(legacyJSON.utf8))
        let radial = LocalMaskComponent(kind: .radialGradient, geometry: LocalAdjustmentGeometry(radius: 0.3), operation: .add)
        let brush = LocalMaskComponent(
            kind: .brush,
            geometry: LocalAdjustmentGeometry(brushStrokes: [BrushStroke(points: [BrushPoint(x: 0.2, y: 0.3)])]),
            isInverted: true, operation: .subtract
        )
        let luminance = LocalMaskComponent(kind: .luminanceRange, operation: .intersect)
        for component in [radial, brush, luminance] {
            original.adjustments.localAdjustments[0].appendComponent(component)
        }

        let bytes = try SidecarCoding.encode(original)
        let decoded = try SidecarCoding.decode(PhotoSidecar.self, from: bytes)
        let components = try XCTUnwrap(decoded.adjustments.localAdjustments.first?.components)
        XCTAssertEqual(PhotoSidecar.currentSchemaVersion, 5)
        XCTAssertEqual(decoded, original)
        XCTAssertEqual(components.first?.kind, .linearGradient)
        XCTAssertEqual(components.first?.geometry.x, 0.25)
        XCTAssertEqual(components.first?.isInverted, true)
        XCTAssertEqual(Array(components.dropFirst()), [radial, brush, luminance])

        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        var adjustments = try XCTUnwrap(object["adjustments"] as? [String: Any])
        var edits = try XCTUnwrap(adjustments["localAdjustments"] as? [[String: Any]])
        XCTAssertNotNil(edits[0].removeValue(forKey: "components"))
        adjustments["localAdjustments"] = edits
        object["adjustments"] = adjustments
        let legacy = try SidecarCoding.decode(PhotoSidecar.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(legacy, try SidecarCoding.decode(PhotoSidecar.self, from: Data(legacyJSON.utf8)))
    }
}
