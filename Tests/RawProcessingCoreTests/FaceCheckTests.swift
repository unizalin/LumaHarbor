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

    func testAFileThatIsNoPhotoHasNoAnswer() async throws {
        let none = await FaceCheck.load(rawAt: nil)
        XCTAssertNil(none)
        XCTAssertNil(FaceCheck(rawAt: URL(fileURLWithPath: "/nonexistent.ARW")))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).ARW")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("not a photo".utf8).write(to: url)
        XCTAssertNil(FaceCheck(rawAt: url))
    }

    func testEachPersonKeepsTheirOwnEyes() {
        let place = CGRect(x: 100, y: 100, width: 100, height: 100)
        // A larger face next to it, one a little off, and the right one.
        let larger = CGRect(x: 180, y: 60, width: 200, height: 200)
        let near = CGRect(x: 130, y: 130, width: 100, height: 100), right = CGRect(x: 105, y: 95, width: 90, height: 90)
        XCTAssertEqual(FaceCheck.nearest(to: place, in: [larger, near, right]), 2)
        XCTAssertNil(FaceCheck.nearest(to: place, in: [larger]))
        XCTAssertNil(FaceCheck.nearest(to: place, in: []))
    }

    func testThePictureOfTheFacesHoldsAllOfThemAndStaysSmall() throws {
        let image = try pattern(blur: 0)
        XCTAssertNil(FaceCheck.crop(image, to: []))
        let one = try XCTUnwrap(FaceCheck.crop(image, to: [CGRect(x: 300, y: 200, width: 100, height: 100)]))
        XCTAssertEqual([one.width, one.height], [170, 170])
        // At the edge it ends with the photo.
        let corner = try XCTUnwrap(FaceCheck.crop(image, to: [CGRect(x: 0, y: 0, width: 100, height: 100)]))
        XCTAssertEqual([corner.width, corner.height], [135, 135])
        let two = try XCTUnwrap(FaceCheck.crop(image, to: [
            CGRect(x: 0, y: 0, width: 200, height: 200), CGRect(x: 440, y: 280, width: 200, height: 200)
        ]))
        XCTAssertEqual(CGFloat(two.height), FaceCheck.facesImageHeight)
        XCTAssertEqual(Double(two.width) / Double(two.height), 640.0 / 480, accuracy: 0.01)
    }

    func testABlurredFaceHasLessDetail() throws {
        let area = CGRect(x: 0, y: 0, width: 400, height: 400)
        let values = try [0.0, 6].map { blur in
            try XCTUnwrap(FaceCheck.sharpness(ofFace: XCTUnwrap(pattern(blur: blur).cropping(to: area))))
        }
        XCTAssertLessThan(values[1], values[0] / 2)
    }
}
