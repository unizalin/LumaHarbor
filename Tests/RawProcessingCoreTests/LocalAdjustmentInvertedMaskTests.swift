import CoreImage
import XCTest
@testable import RawProcessingCore

/// A lone mask with Invert on must change everything the normal mask leaves
/// alone. Each test samples inside and outside the mask: the middle alone
/// cannot tell an inverted mask from a mask that does nothing.
final class LocalAdjustmentInvertedMaskTests: XCTestCase {
    private let width = 200, height = 200
    private let middle = (x: 100, y: 100), corner = (x: 5, y: 5)

    func testInvertedRadialMaskChangesTheOutsideOnly() {
        for feather in [0.0, 20] {
            let mask = adjustment(.radialGradient, .init(x: 0.5, y: 0.5, radius: 0.3, feather: feather))
            assertAmount(mask, at: middle, is: 1)
            assertAmount(mask, at: corner, is: 0)
            assertAmount(inverted(mask), at: middle, is: 0)
            assertAmount(inverted(mask), at: corner, is: 1)
        }
    }

    func testInvertedLinearMaskChangesTheOtherSide() {
        // Angle 0 grows stronger toward the right.
        let mask = adjustment(.linearGradient, .init(x: 0.5, y: 0.5, angleDegrees: 0, range: 0.3, feather: 0))
        let left = (x: 5, y: 100), right = (x: 195, y: 100)
        assertAmount(mask, at: left, is: 0)
        assertAmount(mask, at: right, is: 1)
        assertAmount(inverted(mask), at: left, is: 1)
        assertAmount(inverted(mask), at: right, is: 0)
    }

    func testInvertedBrushMaskChangesTheOutsideOnly() {
        var strokes = LocalAdjustmentGeometry()
        strokes.brushStrokes = [BrushStroke(points: [BrushPoint(x: 0.5, y: 0.5, pressure: 1)], radius: 0.2, feather: 10)]
        for geometry in [strokes, .init(x: 0.5, y: 0.5, radius: 0.2, feather: 10)] {
            let mask = adjustment(.brush, geometry)
            assertAmount(mask, at: middle, is: 1)
            assertAmount(mask, at: corner, is: 0)
            assertAmount(inverted(mask), at: middle, is: 0)
            assertAmount(inverted(mask), at: corner, is: 1)
        }
    }

    /// A flat picture has no subject, so this uses the fallback ellipse.
    func testInvertedSubjectMaskChangesTheOutsideOnly() {
        let mask = adjustment(.subject, .neutral)
        assertAmount(mask, at: middle, is: 1)
        assertAmount(mask, at: corner, is: 0)
        assertAmount(inverted(mask), at: middle, is: 0)
        assertAmount(inverted(mask), at: corner, is: 1)
    }

    /// Background is the opposite of the subject, so it had the same fault
    /// without Invert when no subject is found.
    func testBackgroundMaskChangesTheOutsideOnly() {
        let mask = adjustment(.background, .neutral)
        assertAmount(mask, at: middle, is: 0)
        assertAmount(mask, at: corner, is: 1)
        assertAmount(inverted(mask), at: middle, is: 1)
        assertAmount(inverted(mask), at: corner, is: 0)
    }

    func testBackgroundMatchesTheInvertedSubjectAndTheCombinedMask() {
        let subject = adjustment(.subject, .neutral), background = adjustment(.background, .neutral)
        XCTAssertEqual(pixels(background), pixels(inverted(subject)))
        XCTAssertEqual(pixels(inverted(background)), pixels(subject))
        for mask in [background, inverted(background)] {
            var combined = mask
            combined.components = [LocalMaskComponent(
                kind: .background, geometry: mask.geometry, isInverted: mask.isInverted
            )]
            let largest = zip(amounts(mask), amounts(combined)).map { abs($0 - $1) }.max() ?? 1
            XCTAssertLessThan(largest, 0.002)
        }
    }

    func testInvertedMaskIsTheComplementAtEveryPixel() {
        for mask in softMasks + [adjustment(.background, .neutral)] {
            let sum = zip(amounts(mask), amounts(inverted(mask))).map { $0 + $1 }
            XCTAssertEqual(sum.min() ?? 0, 1, accuracy: 0.002, "\(mask.kind)")
            XCTAssertEqual(sum.max() ?? 0, 1, accuracy: 0.002, "\(mask.kind)")
        }
    }

    func testInvertedMaskAtHalfOpacityChangesHalfAsMuch() {
        for mask in softMasks {
            var half = inverted(mask)
            half.opacity = 50
            XCTAssertEqual(amounts(half).max() ?? 0, 0.5, accuracy: 0.01, "\(mask.kind)")
            let largest = zip(amounts(inverted(mask)), amounts(half)).map { abs($0 / 2 - $1) }.max() ?? 1
            XCTAssertLessThan(largest, 0.002, "\(mask.kind)")
        }
    }

    /// The combined path already inverted correctly.
    func testLoneInvertedMaskMatchesTheSameMaskInACombination() {
        for mask in softMasks {
            var combined = inverted(mask)
            combined.components = [LocalMaskComponent(
                kind: LocalMaskKind(rawValue: mask.kind.rawValue)!, geometry: mask.geometry, isInverted: true
            )]
            let largest = zip(amounts(inverted(mask)), amounts(combined)).map { abs($0 - $1) }.max() ?? 1
            XCTAssertLessThan(largest, 0.002, "\(mask.kind)")
        }
    }

    // MARK: - Saved edits (D-059)

    func testNewMasksUseTheVersionThatInvertsSingleMasks() throws {
        XCTAssertEqual(LocalAdjustment.singleMaskInvertBlendVersion, 4)
        XCTAssertGreaterThanOrEqual(LocalAdjustment(kind: .radialGradient).blendVersion, 4)
        let decoded = try JSONDecoder().decode(
            LocalAdjustment.self, from: JSONEncoder().encode(inverted(softMasks[0]))
        )
        XCTAssertEqual(decoded.blendVersion, LocalAdjustment.currentBlendVersion)
        XCTAssertTrue(decoded.isInverted)
    }

    func testSavedInvertedMasksKeepTheirOldLook() {
        for version in oldVersions {
            for mask in softMasks + [adjustment(.subject, .neutral)] {
                var saved = inverted(mask)
                saved.blendVersion = version
                XCTAssertEqual(pixels(saved), red(gray), "\(mask.kind) version \(version)")
            }
        }
    }

    func testSavedBackgroundMaskKeepsItsOldLook() {
        for version in oldVersions {
            var saved = adjustment(.background, .neutral)
            saved.blendVersion = version
            XCTAssertEqual(pixels(saved), red(gray), "version \(version)")
            // Inverted, it already covered the subject.
            var savedInverted = inverted(saved)
            savedInverted.blendVersion = version
            XCTAssertEqual(pixels(savedInverted), pixels(adjustment(.subject, .neutral)), "version \(version)")
        }
    }

    func testNormalMasksAreUnchangedPixelForPixel() {
        // Version 3 runs the drawing from before D-059.
        for mask in softMasks + otherMasks + [adjustment(.subject, .neutral)] {
            for opacity in [37.0, 100] {
                assertVersion3Pixels(mask, opacity: opacity)
            }
        }
    }

    /// These already inverted correctly because their masks are opaque.
    func testOtherInvertedMasksAreUnchangedPixelForPixel() {
        for mask in otherMasks {
            for opacity in [37.0, 100] {
                XCTAssertGreaterThan(amounts(inverted(mask)).max() ?? 0, 0.9, "\(mask.kind)")
                assertVersion3Pixels(inverted(mask), opacity: opacity)
            }
        }
    }

    // MARK: - Helpers

    private let oldVersions = [
        LocalAdjustment.legacyBlendVersion, LocalAdjustment.linearBlendVersion, LocalAdjustment.exactOvalBlendVersion,
    ]

    private var otherMasks: [LocalAdjustment] {
        [
            adjustment(.luminanceRange, .init(feather: 10, luminanceMin: 0.8, luminanceMax: 1)),
            adjustment(.colorRange, .init(feather: 50, colorTargetHue: 200, colorHueTolerance: 60)),
            adjustment(.sky, .neutral),
        ]
    }

    private func assertVersion3Pixels(_ adjustment: LocalAdjustment, opacity: Double, line: UInt = #line) {
        var current = adjustment
        current.opacity = opacity
        var old = current
        old.blendVersion = LocalAdjustment.exactOvalBlendVersion
        XCTAssertEqual(pixels(current), pixels(old), "\(adjustment.kind) opacity \(opacity)", line: line)
    }

    private func pixels(_ adjustment: LocalAdjustment) -> [Float] {
        red(LocalAdjustmentRenderer.apply([adjustment], to: gray))
    }

    private lazy var context = CIContext(options: [
        .workingColorSpace: ImageRenderService.workingColorSpace, .workingFormat: CIFormat.RGBAf,
    ])
    private var bounds: CGRect { CGRect(x: 0, y: 0, width: width, height: height) }
    private var gray: CIImage { CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: bounds) }

    private var softMasks: [LocalAdjustment] {
        [
            adjustment(.radialGradient, .init(x: 0.4, y: 0.6, radius: 0.3, feather: 60, radialRadiusY: 0.2)),
            adjustment(.linearGradient, .init(x: 0.5, y: 0.5, angleDegrees: 30, range: 0.4, feather: 50)),
            adjustment(.brush, .init(x: 0.5, y: 0.5, radius: 0.3, feather: 80)),
        ]
    }

    private func adjustment(_ kind: LocalAdjustmentKind, _ geometry: LocalAdjustmentGeometry) -> LocalAdjustment {
        LocalAdjustment(kind: kind, geometry: geometry, adjustments: .init(exposure: -2))
    }

    private func inverted(_ adjustment: LocalAdjustment) -> LocalAdjustment {
        var copy = adjustment
        copy.isInverted = true
        return copy
    }

    /// How much of the effect each pixel gets: 0 is untouched, 1 is all of it.
    private func amounts(_ adjustment: LocalAdjustment) -> [Float] {
        let before = red(gray)
        let full = red(LocalAdjustmentPatchRenderer.apply(adjustment.adjustments, to: gray, scaleFactor: 1))
        let after = red(LocalAdjustmentRenderer.apply([adjustment], to: gray))
        return after.indices.map { (after[$0] - before[$0]) / (full[$0] - before[$0]) }
    }

    private func assertAmount(
        _ adjustment: LocalAdjustment, at point: (x: Int, y: Int), is expected: Float, line: UInt = #line
    ) {
        let invert = adjustment.isInverted ? "inverted" : "normal"
        XCTAssertEqual(
            amounts(adjustment)[point.y * width + point.x], expected, accuracy: 0.01,
            "\(invert) \(adjustment.kind) at \(point)", line: line
        )
    }

    private func red(_ image: CIImage) -> [Float] {
        var data = [Float](repeating: 0, count: width * height * 4)
        data.withUnsafeMutableBytes {
            context.render(
                image, toBitmap: $0.baseAddress!, rowBytes: width * 16, bounds: bounds, format: .RGBAf,
                colorSpace: ImageRenderService.workingColorSpace
            )
        }
        return stride(from: 0, to: data.count, by: 4).map { data[$0] }
    }
}
