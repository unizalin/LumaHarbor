import XCTest
@testable import PresetCore
import RawProcessingCore

final class XMPInteropMatrixTests: XCTestCase {
    private struct CompositeCase {
        let name: String
        let value: XMPValue
        let field: AdjustmentFieldID
        let level: XMPCompatibilityLevel
    }

    private static let pointCurve: XMPValue = .array(kind: .seq, values: [
        .text("0, 5"), .text("128, 145"), .text("255, 250")
    ])

    private static let compositeCases: [CompositeCase] =
        ["ToneCurvePV2012", "ToneCurvePV2012Red", "ToneCurvePV2012Green", "ToneCurvePV2012Blue"].map {
            CompositeCase(name: $0, value: pointCurve, field: .advancedToneCurve, level: .native)
        } + [
            ("ParametricShadows", "-5"), ("ParametricDarks", "5"),
            ("ParametricLights", "-40"), ("ParametricHighlights", "-20"),
            ("ParametricShadowSplit", "11"), ("ParametricMidtoneSplit", "65"),
            ("ParametricHighlightSplit", "90")
        ].map { name, value in
            CompositeCase(name: name, value: .text(value), field: .advancedToneCurve, level: .approximate)
        } + [
            "GrayMixerRed", "GrayMixerOrange", "GrayMixerYellow", "GrayMixerGreen",
            "GrayMixerAqua", "GrayMixerBlue", "GrayMixerPurple", "GrayMixerMagenta"
        ].map {
            CompositeCase(name: $0, value: .text("-17"), field: .monochrome, level: .native)
        } + [
            "ColorGradeShadowHue", "ColorGradeShadowSat", "ColorGradeShadowLum",
            "ColorGradeMidtoneHue", "ColorGradeMidtoneSat", "ColorGradeMidtoneLum",
            "ColorGradeHighlightHue", "ColorGradeHighlightSat", "ColorGradeHighlightLum",
            "ColorGradeGlobalHue", "ColorGradeGlobalSat", "ColorGradeGlobalLum",
            "ColorGradeBlending", "ColorGradeBalance"
        ].map {
            CompositeCase(name: $0, value: .text("17"), field: .colorGrading, level: .native)
        } + [
            CompositeCase(name: "ConvertToGrayscale", value: .text("True"), field: .monochrome, level: .native),
            CompositeCase(name: "LensProfileEnable", value: .text("1"), field: .lensCorrection, level: .native)
        ]

    private static let preservedNames = [
        "CameraProfile", "RGBTable", "Look",
        "SharpenDetail", "SharpenEdgeMasking", "LuminanceNoiseReductionContrast", "ColorNoiseReductionSmoothness",
        "RedHue", "RedSaturation", "GreenHue", "GreenSaturation", "BlueHue", "BlueSaturation",
        "DefringePurpleAmount", "DefringePurpleHueLo", "DefringePurpleHueHi",
        "DefringeGreenAmount", "DefringeGreenHueLo", "DefringeGreenHueHi",
        "PointColors", "ColorVariance", "CurveRefineSaturation", "LensBlur"
    ]

    private let codec = XMPCodec()

    func testMatrixCoversEveryManifestProperty() {
        let scalarIDs = XMPMappingRegistry.default.mappings.map(\.propertyID)
        let compositeIDs = Self.compositeCases.map { XMPPropertyID.cameraRaw($0.name) }
        let preservedIDs = Self.preservedNames.map(XMPPropertyID.cameraRaw)
        let manifestIDs = XMPCapabilityManifest.default.capabilities.flatMap(\.propertyIDs)
        XCTAssertEqual(Set(manifestIDs), Set(scalarIDs + compositeIDs + preservedIDs))
    }

    func testEveryCompositeCapabilityExportsFromPatchAndReimports() throws {
        for row in Self.compositeCases {
            let id = XMPPropertyID.cameraRaw(row.name)
            let capability = try XCTUnwrap(XMPCapabilityManifest.default.capability(for: id))
            XCTAssertEqual(capability.level, row.level, row.name)
            XCTAssertEqual(capability.direction, .roundTrip, row.name)

            let result = try preview([id: row.value])
            XCTAssertEqual(result.fields.map(\.id), [id])
            XCTAssertEqual(result.fields.first?.status, row.level == .native ? .applied : .approximated, row.name)
            XCTAssertTrue(result.proposedPreset.patch.contains(row.field), row.name)

            var preset = result.proposedPreset
            preset.xmpEnvelope = nil
            let exported = try XMPExporter().export(preset)
            XCTAssertEqual(try codec.parse(exported.data).properties[id], row.value, row.name)
            let reimported = try XMPImporter().preview(data: exported.data, suggestedName: "Synthetic")
            XCTAssertEqual(reimported.proposedPreset.patch, preset.patch, row.name)
        }
    }

    func testPreservedFieldsRetainPayloadAndOnlyProfileHasAReverseMapping() throws {
        for name in Self.preservedNames {
            let id = XMPPropertyID.cameraRaw(name)
            let value: XMPValue = name == "CameraProfile" ? .text("Synthetic DCP") : .text("17")
            let capability = try XCTUnwrap(XMPCapabilityManifest.default.capability(for: id))
            XCTAssertEqual(capability.level, .preserved, name)

            let result = try preview([id: value])
            XCTAssertEqual(result.fields.map(\.id), [id])
            XCTAssertEqual(result.fields.first?.status, .preservedOnly, name)
            XCTAssertFalse(result.hasApplicableAdjustments, name)
            let exported = try XMPExporter().export(result.proposedPreset)
            XCTAssertEqual(try codec.parse(exported.data).properties[id], value, name)

            var preset = result.proposedPreset
            preset.xmpEnvelope = nil
            let generated = try XMPExporter().export(preset)
            if name == "CameraProfile" {
                XCTAssertEqual(capability.direction, .roundTrip)
                XCTAssertEqual(preset.patch.rawCameraProfile?.requestedName, "Synthetic DCP")
                XCTAssertEqual(try codec.parse(generated.data).properties[id], value)
            } else {
                XCTAssertEqual(capability.direction, .importOnly, name)
                XCTAssertTrue(preset.patch.isEmpty, name)
                XCTAssertNil(try codec.parse(generated.data).properties[id], name)
            }
        }
    }

    func testMixedImportDistinguishesRawFieldsIncludingMalformedAndUnknownValues() throws {
        let exposure = XMPPropertyID.cameraRaw("Exposure2012")
        let range = XMPPropertyID.cameraRaw("ParametricDarks")
        let curve = XMPPropertyID.cameraRaw("ToneCurvePV2012Red")
        let detail = XMPPropertyID.cameraRaw("SharpenDetail")
        let malformed = XMPPropertyID.cameraRaw("Contrast2012")
        let unknown = XMPPropertyID.cameraRaw("SyntheticFutureField")
        let legacy = XMPPropertyID.cameraRaw("Exposure")
        let otherNamespace = XMPPropertyID(namespaceURI: "urn:synthetic", localName: "Exposure2012")
        let fields: [XMPPropertyID: XMPValue] = [
            exposure: .text("0"), range: .text("-25"), curve: Self.pointCurve,
            detail: .text("17"), malformed: .text("oops"), legacy: .text("0.5"),
            unknown: .structure([otherNamespace: .text("opaque")]), otherNamespace: .text("5"),
            .cameraRaw("HasSettings"): .text("True")
        ]
        let result = try preview(fields)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: result.fields.map { ($0.id, $0.status) }), [
            exposure: .applied, curve: .applied, range: .approximated, detail: .preservedOnly,
            malformed: .unsupported, unknown: .unsupported, legacy: .unsupported, otherNamespace: .unsupported
        ])
        XCTAssertEqual(result.proposedPreset.patch.basic?.exposure, 0)
        XCTAssertNil(result.proposedPreset.patch.basic?.contrast)
        XCTAssertTrue(result.approximateFields.contains(.advancedToneCurve))
        XCTAssertTrue(result.nativeFields.contains(.advancedToneCurve))
        let summary = PresetImportSummary(preset: result.proposedPreset, xmpFields: result.fields)
        XCTAssertEqual(summary.applied, ["Exposure2012", "ToneCurvePV2012Red"])
        XCTAssertEqual(summary.approximated, ["ParametricDarks"])
        XCTAssertEqual(summary.preservedOnly, ["SharpenDetail"])
        XCTAssertEqual(summary.unsupported.count, 4)

        let exported = try XMPExporter().export(result.proposedPreset)
        let graph = try codec.parse(exported.data)
        for id in [detail, malformed, unknown, legacy, otherNamespace] {
            XCTAssertEqual(graph.properties[id], fields[id], "\(id)")
        }
    }

    func testUnrecognizedProcessVersionRetainsFieldsWithoutApplyingThem() throws {
        let exposure = XMPPropertyID.cameraRaw("Exposure2012")
        let detail = XMPPropertyID.cameraRaw("SharpenDetail")
        for version in [nil, "5.0", "inf", "invalid"] {
            let result = try preview([exposure: .text("0.75"), detail: .text("30")], version: version)
            XCTAssertEqual(result.fields.map(\.status), [.unsupported, .unsupported])
            XCTAssertTrue(result.proposedPreset.patch.isEmpty)
            XCTAssertFalse(result.hasApplicableAdjustments)
            let exported = try XMPExporter().export(result.proposedPreset)
            let graph = try codec.parse(exported.data)
            XCTAssertEqual(graph.properties[exposure], .text("0.75"))
            XCTAssertEqual(graph.properties[detail], .text("30"))
            XCTAssertEqual(graph.properties[.cameraRaw("ProcessVersion")], version.map(XMPValue.text))
        }
    }

    private func preview(_ fields: [XMPPropertyID: XMPValue], version: String? = "15.4") throws -> XMPImportPreview {
        var document = XMPDocument(about: "", properties: fields)
        document.properties[.cameraRaw("ProcessVersion")] = version.map(XMPValue.text)
        return try XMPImporter().preview(data: codec.serialize(document), suggestedName: "Synthetic")
    }
}
