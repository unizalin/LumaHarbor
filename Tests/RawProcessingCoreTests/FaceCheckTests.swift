import CoreImage
import CoreImage.CIFilterBuiltins
import XCTest
@testable import RawProcessingCore

final class FaceCheckTests: XCTestCase {
    private func pattern(blur: Double) throws -> CGImage {
        let noise = try XCTUnwrap(CIFilter.randomGenerator().outputImage)
        let area = CGRect(x: 0, y: 0, width: 640, height: 480)
        // Sharp detail in one part only, like a subject before a plain wall.
        let subject = noise.transformed(by: .init(scaleX: 6, y: 6)).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 480))
        let image = subject.composited(over: CIImage(color: .gray)).clampedToExtent()
            .applyingGaussianBlur(sigma: blur).cropped(to: area)
        return try XCTUnwrap(CIContext().createCGImage(image, from: area))
    }

    func testABlurredPhotoHasLessThanHalfTheDetail() throws {
        let sharp = FaceCheck(image: try pattern(blur: 0)), blurred = FaceCheck(image: try pattern(blur: 5))
        XCTAssertEqual(sharp.faces, [])
        XCTAssertNil(sharp.facesImage)
        XCTAssertGreaterThan(sharp.sharpness, 0.3)
        XCTAssertLessThan(blurred.sharpness, sharp.sharpness / 2)
    }

    func testAPlainOrTinyImageHasNoDetail() throws {
        let gray = try XCTUnwrap(CIContext().createCGImage(CIImage(color: .gray), from: CGRect(x: 0, y: 0, width: 200, height: 200)))
        XCTAssertEqual(FaceCheck.sharpness(of: gray), 0, accuracy: 0.001)
        let tiny = try XCTUnwrap(gray.cropping(to: CGRect(x: 0, y: 0, width: 20, height: 20)))
        XCTAssertEqual(FaceCheck.sharpness(of: tiny), 0)
    }

    func testAFileWithoutAPreviewHasNoAnswer() async {
        let none = await FaceCheck.load(rawAt: nil)
        XCTAssertNil(none)
        XCTAssertNil(FaceCheck(rawAt: URL(fileURLWithPath: "/nonexistent.ARW")))
    }
}
