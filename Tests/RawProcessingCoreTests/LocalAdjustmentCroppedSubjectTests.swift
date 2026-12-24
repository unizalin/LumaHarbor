import CoreGraphics
import CoreImage
import XCTest
@testable import RawProcessingCore

/// A found subject must keep its outline after a crop (D-062).
final class LocalAdjustmentCroppedSubjectTests: XCTestCase {
    private let extent = CGRect(x: 40, y: 30, width: 120, height: 80)

    /// Vision answers from the origin and in its own size. The left half is the subject.
    private var answer: CIImage {
        CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 30, height: 40))
            .composited(over: CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 60, height: 40)))
    }

    func testTheOutlineStaysOnTheCroppedPhoto() {
        let mask = VisionSegmentationService.placed(answer, on: extent, followsCrop: true)
        XCTAssertEqual(mask.extent, extent)
        XCTAssertGreaterThan(value(of: mask, x: 60, y: 70), 0.99)
        XCTAssertLessThan(value(of: mask, x: 140, y: 70), 0.01)
    }

    func testSavedEditsKeepTheMisplacedOutline() {
        let mask = VisionSegmentationService.placed(answer, on: extent, followsCrop: false)
        // Drawn from the origin: the subject ends at 60 and nothing covers the rest above 120.
        XCTAssertLessThan(value(of: mask, x: 70, y: 70), 0.01)
        XCTAssertEqual(mask.extent, extent.intersection(CGRect(x: 0, y: 0, width: 120, height: 80)))
    }

    func testAPhotoWithoutACropIsTheSameInBothVersions() {
        let whole = CGRect(x: 0, y: 0, width: 120, height: 80)
        for x in [30.0, 90] {
            XCTAssertEqual(
                value(of: VisionSegmentationService.placed(answer, on: whole, followsCrop: true), x: x, y: 40),
                value(of: VisionSegmentationService.placed(answer, on: whole, followsCrop: false), x: x, y: 40)
            )
        }
    }

    /// Needs the detector of the system, which not every machine has.
    func testNewMasksFollowTheCropAndSavedOnesDoNot() throws {
        let photo = CIImage(color: CIColor(red: 0.8, green: 0.1, blue: 0.1))
            .cropped(to: CGRect(x: 380, y: 200, width: 160, height: 260))
            .composited(over: CIImage(color: CIColor(red: 0.35, green: 0.5, blue: 0.4)).cropped(to: CGRect(x: 0, y: 0, width: 900, height: 700)))
        let cropped = photo.cropped(to: CGRect(x: 250, y: 100, width: 500, height: 500))
        guard VisionSegmentationService.foundForegroundMask(for: cropped) != nil else {
            throw XCTSkip("The system finds no subject in this picture.")
        }
        for kind in [LocalMaskKind.subject, .background] {
            let isSubject = kind == .subject
            var layer = LocalAdjustment(
                kind: isSubject ? .subject : .background, adjustments: LocalAdjustmentPatch(exposure: 1)
            )
            for isCombined in [false, true] {
                layer.components = isCombined ? [LocalMaskComponent(kind: kind)] : nil
                layer.blendVersion = LocalAdjustment.croppedSubjectBlendVersion
                func change(_ layer: LocalAdjustment, _ x: Double, _ y: Double) -> Float {
                    abs(value(of: LocalAdjustmentRenderer.apply([layer], to: cropped), x: x, y: y) - value(of: cropped, x: x, y: y))
                }
                XCTAssertEqual(change(layer, 460, 330) > 0.1, isSubject, "\(kind) \(isCombined)")
                XCTAssertEqual(change(layer, 280, 560) > 0.1, !isSubject, "\(kind) \(isCombined)")
                layer.blendVersion = LocalAdjustment.singleMaskInvertBlendVersion
                XCTAssertEqual(change(layer, 530, 440) > 0.1, !isSubject, "\(kind) \(isCombined) saved")
            }
        }
    }

    func testNewMasksUseTheVersionThatFollowsTheCrop() {
        XCTAssertEqual(LocalAdjustment.croppedSubjectBlendVersion, 5)
        XCTAssertGreaterThanOrEqual(LocalAdjustment(kind: .subject).blendVersion, 5)
    }

    private let context = CIContext(options: [.workingColorSpace: ImageRenderService.workingColorSpace])

    private func value(of image: CIImage, x: Double, y: Double) -> Float {
        var pixel = [Float](repeating: 0, count: 4)
        context.render(
            image, toBitmap: &pixel, rowBytes: 16, bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBAf,
            colorSpace: nil
        )
        return pixel[0]
    }
}
