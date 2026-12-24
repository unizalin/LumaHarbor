import CoreGraphics
import ImageIO
import RawProcessingCore
import XCTest

final class ImagePrintTests: XCTestCase {
    func testTheSameSceneIsCloserThanAnotherOne() throws {
        let scene = try XCTUnwrap(ImagePrint(image: Self.picture(circles: false)))
        let shifted = try XCTUnwrap(ImagePrint(image: Self.picture(circles: false, shift: 6)))
        let other = try XCTUnwrap(ImagePrint(image: Self.picture(circles: true)))
        XCTAssertEqual(try XCTUnwrap(scene.distance(to: scene)), 0, accuracy: 0.001)
        XCTAssertLessThan(try XCTUnwrap(scene.distance(to: shifted)), try XCTUnwrap(scene.distance(to: other)))
    }

    func testReadsAnEmbeddedPreviewAndACachedThumbnail() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).jpg")
        defer { try? FileManager.default.removeItem(at: url) }
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil))
        let options = [kCGImageDestinationEmbedThumbnail: true] as CFDictionary
        CGImageDestinationAddImage(destination, Self.picture(circles: true), options)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let file = try XCTUnwrap(ImagePrint(rawAt: url))
        let data = try XCTUnwrap(ImagePrint(imageData: try Data(contentsOf: url)))
        XCTAssertLessThan(try XCTUnwrap(file.distance(to: data)), 0.2)
    }

    func testAFileWithoutAPictureHasNoPrint() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).ARW")
        try Data("not a photo".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertNil(ImagePrint(rawAt: url))
        XCTAssertNil(ImagePrint(imageData: Data("not a photo".utf8)))
    }

    private static func picture(circles: Bool, shift: CGFloat = 0) -> CGImage {
        let context = CGContext(
            data: nil, width: 320, height: 240, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(circles ? CGColor(red: 0.9, green: 0.7, blue: 0.1, alpha: 1) : CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 320, height: 240))
        context.setFillColor(circles ? CGColor(red: 0.6, green: 0, blue: 0.2, alpha: 1) : CGColor(red: 0.1, green: 0.3, blue: 0.1, alpha: 1))
        if circles {
            for index in 0..<12 {
                context.fillEllipse(in: CGRect(x: (index % 4) * 80 + 10, y: (index / 4) * 80 + 10, width: 55, height: 55))
            }
        } else {
            context.fill(CGRect(x: 0, y: 0, width: 320, height: 80))
            context.fill(CGRect(x: 120 + shift, y: 60, width: 60, height: 120))
        }
        return context.makeImage()!
    }
}
