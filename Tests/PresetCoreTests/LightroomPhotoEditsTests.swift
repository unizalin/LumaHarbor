import Foundation
import RawProcessingCore
import XCTest
@testable import PresetCore

/// Reading the `.xmp` file that Lightroom writes beside a photo.
final class LightroomPhotoEditsTests: XCTestCase {
    /// What Lightroom writes for a photo that nobody edited.
    private static let unedited: [String: String] = [
        "Version": "17.0", "ProcessVersion": "15.4", "WhiteBalance": "As Shot", "Temperature": "5150", "Tint": "+7",
        "Exposure2012": "0.00", "Contrast2012": "0", "Highlights2012": "0", "Shadows2012": "0", "Whites2012": "0",
        "Blacks2012": "0", "Texture": "0", "Clarity2012": "0", "Dehaze": "0", "Vibrance": "0", "Saturation": "0",
        "ParametricShadows": "0", "ParametricDarks": "0", "ParametricLights": "0", "ParametricHighlights": "0",
        "ParametricShadowSplit": "25", "ParametricMidtoneSplit": "50", "ParametricHighlightSplit": "75",
        "Sharpness": "40", "SharpenRadius": "+1.0", "SharpenDetail": "25", "SharpenEdgeMasking": "0",
        "LuminanceSmoothing": "0", "ColorNoiseReduction": "25", "ColorNoiseReductionDetail": "50",
        "ColorNoiseReductionSmoothness": "50", "HueAdjustmentRed": "0", "SaturationAdjustmentBlue": "0",
        "SplitToningShadowHue": "0", "SplitToningShadowSaturation": "0", "SplitToningHighlightHue": "0",
        "SplitToningHighlightSaturation": "0", "SplitToningBalance": "0", "ColorGradeMidtoneHue": "0",
        "ColorGradeMidtoneSat": "0", "ColorGradeShadowLum": "0", "ColorGradeBlending": "50",
        "ColorGradeGlobalHue": "0", "AutoLateralCA": "0", "LensProfileEnable": "1", "LensManualDistortionAmount": "0",
        "VignetteAmount": "0", "DefringePurpleAmount": "0", "DefringePurpleHueLo": "30", "PerspectiveUpright": "0",
        "PerspectiveVertical": "0", "PerspectiveScale": "100", "PerspectiveAspect": "0", "GrainAmount": "0",
        "PostCropVignetteAmount": "0", "ShadowTint": "0", "RedHue": "0", "RedSaturation": "0", "HDREditMode": "0",
        "OverrideLookVignette": "False", "ToneCurveName2012": "Linear", "CameraProfile": "Adobe Standard",
        "HasSettings": "True", "HasCrop": "False", "AlreadyApplied": "False"
    ]

    private static let curve = "<crs:ToneCurvePV2012><rdf:Seq><rdf:li>0, 0</rdf:li><rdf:li>255, 255</rdf:li></rdf:Seq></crs:ToneCurvePV2012>"
    /// The profile has settings of its own, which are not the photo's.
    private static let look = """
    <crs:Look><rdf:Description crs:Name="Adobe Color" crs:Amount="1" crs:Stubbed="true"><crs:Group><rdf:Alt>\
    <rdf:li xml:lang="x-default">Profiles</rdf:li></rdf:Alt></crs:Group><crs:Parameters><rdf:Description \
    crs:ProcessVersion="11.0" crs:Exposure2012="+2.00" crs:ConvertToGrayscale="True"><crs:ToneCurvePV2012><rdf:Seq>\
    <rdf:li>0, 0</rdf:li><rdf:li>64, 40</rdf:li><rdf:li>255, 255</rdf:li></rdf:Seq></crs:ToneCurvePV2012>\
    </rdf:Description></crs:Parameters></rdf:Description></crs:Look>
    """

    private func file(
        _ changes: [String: String] = [:], elements: String = curve + look, other: String = "", from base: [String: String] = unedited
    ) -> Data {
        let values = base.merging(changes) { $1 }.map { "crs:\($0)=\"\($1)\"" }.sorted().joined(separator: "\n    ")
        return Data("""
        <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
         <rdf:Description rdf:about="" xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/"
          xmlns:xmp="http://ns.adobe.com/xap/1.0/" xmlns:photoshop="http://ns.adobe.com/photoshop/1.0/"
            xmp:Rating="4" \(other)
            \(values)>\(elements)</rdf:Description></rdf:RDF></x:xmpmeta>
        """.utf8)
    }

    private func read(_ data: Data) throws -> LightroomPhotoEdits? {
        try LightroomPhotoEdits.read(data, fileExtension: "ARW")
    }

    func testAPhotoThatNobodyEditedHasNoEdits() throws {
        XCTAssertNil(try read(file()))
        XCTAssertNil(try read(file(["Sharpness": "25"])), "The default of older versions")
        XCTAssertNil(try read(file(["HasSettings": "False", "Exposure2012": "+1.00"])))
        XCTAssertNil(try read(file(["AlreadyApplied": "True", "Exposure2012": "+1.00"])))
        // Only a rating, or LumaHarbor's own color label.
        XCTAssertNil(try read(file(elements: "", from: [:])))
    }

    func testEditsComeOver() throws {
        let edits = try XCTUnwrap(read(file([
            "Exposure2012": "+0.75", "Highlights2012": "-40", "Shadows2012": "+30", "SaturationAdjustmentBlue": "-20",
            "ColorGradeMidtoneHue": "40", "ColorGradeMidtoneSat": "15", "PostCropVignetteAmount": "-12"
        ])))
        XCTAssertTrue(edits.canBringOver)
        XCTAssertEqual(edits.leftOut, [])
        XCTAssertFalse(edits.needsWhiteBalance)
        let photo = edits.adjustments(replacing: .neutral, whiteBalance: nil)
        XCTAssertEqual(photo.exposure, 0.75)
        XCTAssertEqual(photo.highlights, -40)
        XCTAssertEqual(photo.shadows, 30)
        XCTAssertEqual(photo.hsl.blue.saturation, -20)
        XCTAssertEqual(photo.colorGrading.midtones.saturation, 15)
        XCTAssertEqual(photo.vignette.amount, -12)
        XCTAssertEqual(photo.sharpening.amount, 40, "Lightroom's own sharpening is part of the look")
        XCTAssertEqual(photo.noiseReduction.colorAmount, 25)
        XCTAssertEqual(photo.temperature, 0, "As Shot stays as shot")
        XCTAssertNil(photo.rawCameraProfile.requestedName)
    }

    func testAChosenWhiteBalanceIsRelativeToTheCamera() throws {
        let edits = try XCTUnwrap(read(file(["WhiteBalance": "Custom", "Temperature": "6000", "Tint": "+10"])))
        XCTAssertTrue(edits.needsWhiteBalance)
        let camera = RawWhiteBalanceBaseline(temperatureKelvin: 5_000, tint: 4)
        let photo = edits.adjustments(replacing: .neutral, whiteBalance: camera)
        XCTAssertEqual(photo.temperature * AdjustmentMapping.kelvinPerTemperatureUnit, 1_000, accuracy: 0.001)
        XCTAssertEqual(photo.tint * AdjustmentMapping.tintPerUnit, 6, accuracy: 0.001)

        // Lightroom can write only the name.
        var named = Self.unedited
        named["Temperature"] = nil
        named["Tint"] = nil
        for (name, kelvin) in ["Daylight": 5_500.0, "Tungsten": 2_850, "Shade": 7_500] {
            let edits = try XCTUnwrap(read(file(["WhiteBalance": name], from: named)))
            let photo = edits.adjustments(replacing: .neutral, whiteBalance: camera)
            XCTAssertEqual(photo.temperature * AdjustmentMapping.kelvinPerTemperatureUnit, kelvin - 5_000, accuracy: 0.001)
        }
        XCTAssertEqual(try read(file(["WhiteBalance": "Auto"], from: named))?.leftOut, [.automaticWhiteBalance])

        var mine = PhotoAdjustments()
        mine.temperature = 30
        mine.tint = -5
        let unknown = edits.adjustments(replacing: mine, whiteBalance: nil)
        XCTAssertEqual(unknown.temperature, 0, "Without the camera's value, as shot is better than a wrong color")
        XCTAssertEqual(unknown.tint, 0)
    }

    func testLightroomReplacesTheEditsButNotTheCropAndTheMasks() throws {
        let edits = try XCTUnwrap(read(file(["Exposure2012": "+1.00"])))
        var mine = PhotoAdjustments()
        mine.contrast = 50
        mine.temperature = 20
        mine.geometry.crop = NormalizedCropRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5)
        mine.localAdjustments = [LocalAdjustment(kind: .linearGradient)]
        let photo = edits.adjustments(replacing: mine, whiteBalance: nil)
        XCTAssertEqual(photo.exposure, 1)
        XCTAssertEqual(photo.contrast, 0)
        XCTAssertEqual(photo.temperature, 0)
        XCTAssertEqual(photo.geometry, mine.geometry)
        XCTAssertEqual(photo.localAdjustments, mine.localAdjustments)
    }

    func testWhatDoesNotComeOverIsNamed() throws {
        let list = "<rdf:Seq><rdf:li rdf:parseType=\"Resource\"><crs:What>Correction</crs:What></rdf:li></rdf:Seq>"
        let empty = "<crs:RetouchAreas><rdf:Seq/></crs:RetouchAreas>"
        let cases: [(LightroomLeftOut, Data)] = [
            (.masks, file(elements: "<crs:MaskGroupBasedCorrections>\(list)</crs:MaskGroupBasedCorrections>")),
            (.spots, file(elements: "<crs:RetouchAreas>\(list)</crs:RetouchAreas>")),
            (.crop, file(["HasCrop": "True", "CropTop": "0.1"])),
            (.perspective, file(["PerspectiveUpright": "1"])),
            (.perspective, file(["PerspectiveScale": "110"])),
            (.profile, file(["CameraProfile": "Camera Vivid"])),
            (.profile, file(elements: "<crs:Look><rdf:Description crs:Name=\"Adobe Landscape\"/></crs:Look>")),
            (.profile, file(elements: "<crs:Look crs:Name=\"Adobe Landscape\" crs:Amount=\"1\"/>")),
            (.calibration, file(["RedHue": "+10"])),
            (.pointColor, file(elements: "<crs:PointColors><rdf:Seq><rdf:li>1, 2</rdf:li></rdf:Seq></crs:PointColors>")),
            (.defringe, file(["DefringePurpleAmount": "3"])),
            (.lensBlur, file(elements: "<crs:LensBlur><rdf:Description crs:Active=\"true\"/></crs:LensBlur>")),
            (.lensBlur, file(elements: "<crs:LensBlur crs:Version=\"1\" crs:Active=\"true\"/>")),
            (.hdr, file(["HDREditMode": "1"]))
        ]
        XCTAssertEqual(Set(cases.map(\.0)), Set(LightroomLeftOut.allCases).subtracting([.automaticWhiteBalance]))
        for (item, data) in cases {
            let edits = try XCTUnwrap(read(data), "\(item)")
            XCTAssertEqual(edits.leftOut, [item])
            XCTAssertFalse(edits.canBringOver, "\(item) alone leaves nothing to bring over")
            XCTAssertEqual(edits.adjustments(replacing: .neutral, whiteBalance: nil), .neutral)
        }
        XCTAssertNil(try read(file(elements: empty)))
    }

    /// Lightroom fills the list with -1 when nobody picked a color.
    func testAnEmptyPointColorSlotIsNotAnEdit() throws {
        func colors(_ rows: [String]) -> String {
            "<crs:PointColors><rdf:Seq>" + rows.map { "<rdf:li>\($0)</rdf:li>" }.joined() + "</rdf:Seq></crs:PointColors>"
        }
        let empty = Array(repeating: "-1.000000", count: 19).joined(separator: ", ")
        let picked = "0.5, 0.4, 0.6, 0.1, " + Array(repeating: "-1.000000", count: 15).joined(separator: ", ")

        XCTAssertNil(try read(file(elements: colors([empty]))))
        XCTAssertEqual(try read(file(["Exposure2012": "+1.00"], elements: colors([empty])))?.leftOut, [])
        XCTAssertEqual(try read(file(elements: colors([empty, picked])))?.leftOut, [.pointColor])

        let broken = empty.replacingOccurrences(of: ", ", with: " ,\n ")
        for unused in [colors([empty, empty]), colors([" \(broken)\n"]), colors([]), "<crs:PointColors/>",
                       colors([empty]).replacingOccurrences(of: "<crs:PointColors>", with: "<crs:PointColors xml:lang=\"en\">")] {
            XCTAssertNil(try read(file(elements: unused)), unused)
        }
        // A form that is not known is named, not hidden.
        for unknown in [colors([""]), colors([",,,"]), colors(["-1.000000,,-1.000000"]), colors(["-1.000000, abc"]),
                        colors(["<rdf:Description crs:Hue=\"0.5\"/>"]), "<crs:PointColors>\(picked)</crs:PointColors>",
                        colors([picked]).replacingOccurrences(of: "<crs:PointColors>", with: "<crs:PointColors xml:lang=\"en\">")] {
            XCTAssertEqual(try read(file(elements: unknown))?.leftOut, [.pointColor], unknown)
        }
        XCTAssertEqual(try read(file(["PointColors": picked]))?.leftOut, [.pointColor])
    }

    /// Lightroom 3 and older work in another way.
    func testAnOldVersionIsNotGuessed() throws {
        let edits = try XCTUnwrap(read(file(from: [
            "ProcessVersion": "5.7", "Exposure": "+1.00", "Vibrance": "+30", "Sharpness": "80", "Temperature": "6000",
            "WhiteBalance": "Custom", "HasSettings": "True"
        ])))
        XCTAssertFalse(edits.canBringOver)
        XCTAssertTrue(edits.patch.isEmpty)
    }

    func testAFileOfAnotherPhotoWithTheSameNameIsLeftAlone() throws {
        let edited = ["Exposure2012": "+1.00"]
        XCTAssertNil(try read(file(edited, other: "photoshop:SidecarForExtension=\"NEF\"")))
        XCTAssertNotNil(try read(file(edited, other: "photoshop:SidecarForExtension=\"arw\"")))
    }

    func testADamagedFileIsAnError() {
        XCTAssertThrowsError(try read(Data("<x:xmpmeta".utf8)))
        XCTAssertThrowsError(try read(Data()))
    }
}
