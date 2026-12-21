import CoreVideo
import XCTest
@testable import RawProcessingCore

final class SkyForegroundGuardTests: XCTestCase {
    func testSuppressesAStableForegroundContinuationNearSkyBoundary() {
        let width = 24
        let height = 20
        var mask = [UInt8](repeating: 255, count: width * height)
        var pixels = makePixels(width: width, height: height, colour: (180, 210, 240))
        for y in 10..<14 {
            for x in 3..<21 { setColour(&pixels, width: width, x: x, y: y, colour: (150, 160, 175)) }
        }
        for y in 14..<18 {
            for x in 3..<21 {
                mask[y * width + x] = 0
                setColour(&pixels, width: width, x: x, y: y, colour: (150, 160, 175))
            }
        }

        let result = SkyForegroundGuard.suppressForeground(
            mask: SkyCoarseMask(width: width, height: height, pixels: mask),
            bgra: pixels,
            bytesPerRow: width * 4
        )
        for y in 10..<14 { XCTAssertTrue((3..<21).allSatisfy { result.value(x: $0, y: y) == 0 }) }
        XCTAssertTrue((0..<width).allSatisfy { result.value(x: $0, y: 4) >= SkyCoarseMask.presenceThreshold })
    }

    func testRejectsThinHorizontalBand() {
        let width = 24
        let height = 20
        let bytesPerRow = width * 4 + 16

        for depth in 1...4 {
            var mask = [UInt8](repeating: 255, count: width * height)
            var pixels = [UInt8](repeating: 255, count: bytesPerRow * height)
            var expected = mask
            for y in 0..<height {
                for x in 0..<width {
                    let isAdjacentForeground = (3..<21).contains(x) && ((14 - depth)..<18).contains(y)
                    guard isAdjacentForeground else { continue }
                    let offset = y * bytesPerRow + x * 4
                    pixels[offset] = 175
                    pixels[offset + 1] = 160
                    pixels[offset + 2] = 150
                    if y >= 14 {
                        mask[y * width + x] = 0
                    }
                    expected[y * width + x] = 0
                }
            }

            let result = SkyForegroundGuard.suppressForeground(
                mask: SkyCoarseMask(width: width, height: height, pixels: mask),
                bgra: pixels,
                bytesPerRow: bytesPerRow
            )
            XCTAssertEqual(result.pixels, depth == 4 ? expected : mask, "depth=\(depth)")
            if depth == 4 {
                XCTAssertEqual(zip(mask, result.pixels).filter { $0 != $1 }.count, 72)
            }
        }
    }

    func testPreservesSkyWithoutStableForegroundSeed() {
        let width = 24
        let height = 20
        let mask = SkyCoarseMask(width: width, height: height, pixels: [UInt8](repeating: 255, count: width * height))
        let pixels = makePixels(width: width, height: height, colour: (180, 210, 240))
        let result = SkyForegroundGuard.suppressForeground(mask: mask, bgra: pixels, bytesPerRow: width * 4)
        XCTAssertEqual(result, mask)
    }

    func testPreservesDifferentColourForegroundAndRejectsInvalidBufferShape() {
        let width = 24
        let height = 20
        var maskPixels = [UInt8](repeating: 255, count: width * height)
        var pixels = makePixels(width: width, height: height, colour: (180, 210, 240))
        for y in 10..<14 {
            for x in 0..<width { setColour(&pixels, width: width, x: x, y: y, colour: (180, 210, 240)) }
        }
        for y in 14..<18 {
            for x in 3..<21 {
                maskPixels[y * width + x] = 0
                setColour(&pixels, width: width, x: x, y: y, colour: (40, 100, 30))
            }
        }
        let mask = SkyCoarseMask(width: width, height: height, pixels: maskPixels)
        let unchanged = SkyForegroundGuard.suppressForeground(mask: mask, bgra: pixels, bytesPerRow: width * 4)
        XCTAssertEqual(unchanged, mask)
        XCTAssertEqual(
            SkyForegroundGuard.suppressForeground(mask: mask, bgra: Array(pixels.dropLast(4)), bytesPerRow: width * 4),
            mask
        )
    }

    func testModelSourceIdentifierIncludesGuardRevision() {
        let source = ModelSkyMaskSource(model: IdentifierModel())
        XCTAssertTrue(source.identifier.contains(SkyForegroundGuard.revision))
    }

    func testUsesTheBGRAPixelBufferPath() throws {
        let width = 24
        let height = 20
        var maskPixels = [UInt8](repeating: 255, count: width * height)
        for y in 14..<18 {
            for x in 3..<21 { maskPixels[y * width + x] = 0 }
        }
        var buffer: CVPixelBuffer?
        XCTAssertEqual(
            CVPixelBufferCreate(
                kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
                [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer
            ),
            kCVReturnSuccess
        )
        let pixels = try XCTUnwrap(buffer)
        XCTAssertEqual(CVPixelBufferLockBaseAddress(pixels, []), kCVReturnSuccess)
        defer { CVPixelBufferUnlockBaseAddress(pixels, []) }
        let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(pixels)).assumingMemoryBound(to: UInt8.self)
        let stride = CVPixelBufferGetBytesPerRow(pixels)
        for y in 0..<height {
            for x in 0..<width {
                let colour: (UInt8, UInt8, UInt8) = (x >= 3 && x < 21 && y >= 10 && y < 18)
                    ? (150, 160, 175) : (180, 210, 240)
                let offset = y * stride + x * 4
                base[offset] = colour.2
                base[offset + 1] = colour.1
                base[offset + 2] = colour.0
                base[offset + 3] = 255
            }
        }

        let result = SkyForegroundGuard.suppressForeground(
            in: pixels, mask: SkyCoarseMask(width: width, height: height, pixels: maskPixels)
        )
        XCTAssertTrue((3..<21).allSatisfy { result.value(x: $0, y: 10) == 0 })
    }

    private func makePixels(width: Int, height: Int, colour: (UInt8, UInt8, UInt8)) -> [UInt8] {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width { setColour(&pixels, width: width, x: x, y: y, colour: colour) }
        }
        return pixels
    }

    private func setColour(
        _ pixels: inout [UInt8], width: Int, x: Int, y: Int, colour: (UInt8, UInt8, UInt8)
    ) {
        let offset = (y * width + x) * 4
        pixels[offset] = colour.2
        pixels[offset + 1] = colour.1
        pixels[offset + 2] = colour.0
        pixels[offset + 3] = 255
    }
}

private struct IdentifierModel: SkySegmentationModel {
    let version = "test-model"
    let inputSize = 448

    func withPredictionSession<T: Sendable>(
        _ operation: @escaping @Sendable ((SkyModelInput) throws -> SkyModelScores) throws -> T
    ) async throws -> T {
        fatalError("identifier test must not invoke prediction")
    }
}
