import XCTest
@testable import RawProcessingCore

/// W2-1: the `.sky` mask kind and the sidecar rules around it (D-018 items 3–4).
/// The sidecar stores only parameters, never mask pixels. A kind this build
/// does not know must survive a load and save unchanged.
final class SkyMaskModelTests: XCTestCase {
    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    // MARK: - `.sky` round trip

    func testSkyKindRawValuesAndMapping() {
        XCTAssertEqual(LocalAdjustmentKind.sky.rawValue, "sky")
        XCTAssertEqual(LocalMaskKind.sky.rawValue, "sky")
        XCTAssertEqual(LocalMaskKind.sky.adjustmentKind, .sky)
        XCTAssertTrue(LocalMaskKind.allCases.contains(.sky))
    }

    func testSingleSkyMaskRoundTripsAndUsesLinearBlend() throws {
        let sky = LocalAdjustment(kind: .sky, opacity: 50, adjustments: .init(exposure: -0.5))
        XCTAssertEqual(sky.blendVersion, LocalAdjustment.currentBlendVersion)
        let adjustments = PhotoAdjustments(localAdjustments: [sky])

        let data = try encoder.encode(adjustments)
        let decoded = try JSONDecoder().decode(PhotoAdjustments.self, from: data)

        XCTAssertEqual(decoded, adjustments)
        XCTAssertEqual(decoded.localAdjustments.first?.kind, .sky)
        XCTAssertEqual(decoded.localAdjustments.first?.blendVersion, LocalAdjustment.currentBlendVersion)
        XCTAssertTrue(decoded.unrecognizedLocalAdjustments.isEmpty)
    }

    func testSkyComponentRoundTripsInsideCombinedMask() throws {
        var mask = LocalAdjustment(kind: .sky, adjustments: .init(exposure: -0.3))
        mask.appendComponent(LocalMaskComponent(kind: .brush, operation: .add))
        mask.appendComponent(LocalMaskComponent(kind: .sky, isInverted: true, operation: .subtract))
        let adjustments = PhotoAdjustments(localAdjustments: [mask])

        let decoded = try JSONDecoder().decode(PhotoAdjustments.self, from: encoder.encode(adjustments))

        XCTAssertEqual(decoded, adjustments)
        XCTAssertEqual(decoded.localAdjustments.first?.components?.map(\.kind), [.sky, .brush, .sky])
    }

    func testSidecarStoresOnlyParametersForSky() throws {
        let sky = LocalAdjustment(kind: .sky, adjustments: .init(exposure: -0.3))
        let data = try encoder.encode(PhotoAdjustments(localAdjustments: [sky]))
        let json = try XCTUnwrap(String(data: data, encoding: .utf8))

        XCTAssertLessThan(data.count, 4_096, "a sky mask must not embed mask pixels")
        for forbidden in ["maskRelativePath", "maskDigest", "pixels", "SkyMasks"] {
            XCTAssertFalse(json.contains(forbidden), "sidecar must not reference \(forbidden)")
        }
    }

    // MARK: - Old sidecars

    func testSidecarWithoutSkyKeepsItsBytes() throws {
        let legacy = LocalAdjustment(kind: .radialGradient, opacity: 40, adjustments: .init(exposure: 1))
        let adjustments = PhotoAdjustments(localAdjustments: [legacy])
        let data = try encoder.encode(adjustments)

        let decoded = try JSONDecoder().decode(PhotoAdjustments.self, from: data)
        XCTAssertEqual(try encoder.encode(decoded), data)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("unrecognized"))
    }

    // MARK: - Unknown kinds

    func testUnknownBaseKindIsPreservedInPlaceAndRenderedAsNothing() throws {
        let before = LocalAdjustment(kind: .radialGradient, adjustments: .init(exposure: 1))
        let after = LocalAdjustment(kind: .brush, adjustments: .init(exposure: -1))
        let json = try sidecarJSON(inserting: Self.futureEntry, at: 1, between: [before, after])

        let decoded = try JSONDecoder().decode(PhotoAdjustments.self, from: json)

        XCTAssertEqual(decoded.localAdjustments.map(\.id), [before.id, after.id])
        XCTAssertEqual(decoded.unrecognizedLocalAdjustments.count, 1)
        XCTAssertEqual(decoded.unrecognizedLocalAdjustments.first?.position, 1)
        XCTAssertEqual(decoded.unrecognizedLocalAdjustments.first?.kind, "aiPerson")

        let reencoded = try encoder.encode(decoded)
        let entries = try localEntries(reencoded)
        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(entries[1]["kind"] as? String, "aiPerson")
        XCTAssertEqual((entries[1]["futureField"] as? [String: Any])?["depth"] as? Double, 0.25)
        XCTAssertEqual(entries[1]["id"] as? String, "11111111-2222-3333-4444-555555555555")
        XCTAssertEqual(entries[0]["id"] as? String, before.id.uuidString)
        XCTAssertEqual(entries[2]["id"] as? String, after.id.uuidString)
    }

    func testUnknownComponentKindPreservesWholeEntry() throws {
        let entry = """
        {"id":"AAAAAAAA-2222-3333-4444-555555555555","kind":"sky","isEnabled":true,\
        "geometry":{"x":0.5,"y":0.5,"angleDegrees":0,"range":0.3,"radius":0.05,"feather":50,"healMode":"heal"},\
        "adjustments":{"exposure":-1},"components":[\
        {"id":"BBBBBBBB-2222-3333-4444-555555555555","kind":"sky"},\
        {"id":"CCCCCCCC-2222-3333-4444-555555555555","kind":"aiWater","operation":"subtract"}],"blendVersion":2}
        """
        let json = try sidecarJSON(inserting: entry, at: 0, between: [])
        let decoded = try JSONDecoder().decode(PhotoAdjustments.self, from: json)

        XCTAssertTrue(decoded.localAdjustments.isEmpty)
        XCTAssertEqual(decoded.unrecognizedLocalAdjustments.first?.kind, "sky")
        let entries = try localEntries(encoder.encode(decoded))
        let components = try XCTUnwrap(entries.first?["components"] as? [[String: Any]])
        XCTAssertEqual(components.map { $0["kind"] as? String }, ["sky", "aiWater"])
    }

    func testUnknownComponentOperationPreservesWholeEntry() throws {
        var sky = LocalAdjustment(kind: .sky, adjustments: .init(exposure: -1))
        sky.appendComponent(LocalMaskComponent(kind: .brush, operation: .subtract))
        let original = String(decoding: try encoder.encode(PhotoAdjustments(localAdjustments: [sky])), as: UTF8.self)
        let future = original.replacingOccurrences(of: #""operation":"subtract""#, with: #""operation":"xor""#)
        XCTAssertNotEqual(future, original)

        let decoded = try JSONDecoder().decode(PhotoAdjustments.self, from: Data(future.utf8))

        XCTAssertTrue(decoded.localAdjustments.isEmpty)
        XCTAssertEqual(decoded.unrecognizedLocalAdjustments.count, 1)
        XCTAssertEqual(decoded.unrecognizedLocalAdjustments.first?.kind, "sky")
        XCTAssertEqual(String(decoding: try encoder.encode(decoded), as: UTF8.self), future)
    }

    func testEditingKnownEntriesKeepsUnknownEntriesAndClampsTheirPosition() throws {
        let known = LocalAdjustment(kind: .radialGradient)
        let json = try sidecarJSON(inserting: Self.futureEntry, at: 1, between: [known])
        var decoded = try JSONDecoder().decode(PhotoAdjustments.self, from: json)

        decoded.localAdjustments.removeAll()
        let entries = try localEntries(encoder.encode(decoded))

        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?["kind"] as? String, "aiPerson")
    }

    func testUnknownEntriesTakePartInEquality() throws {
        let json = try sidecarJSON(inserting: Self.futureEntry, at: 0, between: [])
        let withUnknown = try JSONDecoder().decode(PhotoAdjustments.self, from: json)
        XCTAssertNotEqual(withUnknown, PhotoAdjustments.neutral)
        XCTAssertNotEqual(withUnknown.hashValue, PhotoAdjustments.neutral.hashValue)
    }

    func testMalformedKnownEntryStillFailsToDecode() throws {
        let broken = """
        {"id":"not-a-uuid","kind":"radialGradient"}
        """
        let json = try sidecarJSON(inserting: broken, at: 0, between: [])
        XCTAssertThrowsError(try JSONDecoder().decode(PhotoAdjustments.self, from: json))
    }

    func testJSONValuePreservesNumbersStringsAndNesting() throws {
        let text = #"{"a":1,"b":2.5,"c":"x","d":[true,null,{"e":-3}],"f":false}"#
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
        let again = try JSONDecoder().decode(JSONValue.self, from: encoder.encode(value))
        XCTAssertEqual(again, value)
        XCTAssertEqual(String(decoding: try encoder.encode(value), as: UTF8.self), text)
    }

    func testJSONValueRoundTripsUInt64MaxAndFractionalNumber() throws {
        let text = #"[18446744073709551615,0.1]"#
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))

        let reencoded = try encoder.encode(value)
        XCTAssertEqual(String(decoding: reencoded, as: UTF8.self), text)
        XCTAssertEqual(try JSONDecoder().decode(JSONValue.self, from: reencoded), value)
    }

    // MARK: - Helpers

    private static let futureEntry = """
    {"id":"11111111-2222-3333-4444-555555555555","kind":"aiPerson","isEnabled":true,\
    "geometry":{"x":0.5,"y":0.5,"angleDegrees":0,"range":0.3,"radius":0.05,"feather":50,"healMode":"heal"},\
    "adjustments":{"exposure":0.5},"futureField":{"depth":0.25}}
    """

    private func sidecarJSON(inserting raw: String, at index: Int, between known: [LocalAdjustment]) throws -> Data {
        var entries = try known.map { String(decoding: try encoder.encode($0), as: UTF8.self) }
        entries.insert(raw, at: index)
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: encoder.encode(PhotoAdjustments.neutral)) as? [String: Any]
        )
        object["localAdjustments"] = []
        let base = String(decoding: try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), as: UTF8.self)
        let replaced = base.replacingOccurrences(
            of: "\"localAdjustments\":[]", with: "\"localAdjustments\":[\(entries.joined(separator: ","))]"
        )
        XCTAssertNotEqual(replaced, base)
        return Data(replaced.utf8)
    }

    private func localEntries(_ data: Data) throws -> [[String: Any]] {
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try XCTUnwrap(object["localAdjustments"] as? [[String: Any]])
    }
}
