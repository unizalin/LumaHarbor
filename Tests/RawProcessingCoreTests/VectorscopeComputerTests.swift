import CoreGraphics
import Foundation
import XCTest
@testable import RawProcessingCore

final class VectorscopeComputerTests: XCTestCase {
    private func makeSolidImage(
        width: Int = 8,
        height: Int = 8,
        red: UInt8,
        green: UInt8,
        blue: UInt8
    ) throws -> CGImage {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for pixel in 0..<(width * height) {
            pixels[pixel * 4] = red
            pixels[pixel * 4 + 1] = green
            pixels[pixel * 4 + 2] = blue
            pixels[pixel * 4 + 3] = 255
        }
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        return try XCTUnwrap(context.makeImage())
    }

    /// Returns the single occupied cell, failing if the samples spread out.
    private func onlyOccupiedCell(_ data: VectorscopeData) throws -> (column: Int, row: Int) {
        let occupied = data.counts.enumerated().filter { $0.element > 0 }
        XCTAssertEqual(occupied.count, 1, "a flat color must land in exactly one cell")
        let index = try XCTUnwrap(occupied.first?.offset)
        return (index % data.gridSize, index / data.gridSize)
    }

    private func angleOfOnlyCell(_ data: VectorscopeData) throws -> Double {
        let cell = try onlyOccupiedCell(data)
        let point = VectorscopeData.chroma(column: cell.column, row: cell.row, gridSize: data.gridSize)
        return VectorscopeMath.angleDegrees(cb: point.cb, cr: point.cr)
    }

    func testNeutralGrayLandsAtTheCenter() throws {
        for level: UInt8 in [0, 64, 128, 200, 255] {
            let data = try XCTUnwrap(VectorscopeComputer.vectorscope(
                for: makeSolidImage(red: level, green: level, blue: level)
            ))
            let center = VectorscopeData.bin(cb: 0, cr: 0, gridSize: data.gridSize)
            let cell = try onlyOccupiedCell(data)
            XCTAssertEqual(cell.column, center.column, "gray \(level)")
            XCTAssertEqual(cell.row, center.row, "gray \(level)")
            XCTAssertEqual(data.sampleCount, 64)
        }
    }

    func testPrimaryAndSecondaryColorsLandOnTheirBT709Angles() throws {
        // BT.709 angles, counter-clockwise from +Cb.
        let cases: [(String, UInt8, UInt8, UInt8, Double)] = [
            ("red", 255, 0, 0, 102.9),
            ("magenta", 255, 0, 255, 50.6),
            ("blue", 0, 0, 255, 354.8),
            ("cyan", 0, 255, 255, 282.9),
            ("green", 0, 255, 0, 230.6),
            ("yellow", 255, 255, 0, 174.8),
        ]
        for (name, red, green, blue, expected) in cases {
            let data = try XCTUnwrap(VectorscopeComputer.vectorscope(
                for: makeSolidImage(red: red, green: green, blue: blue)
            ))
            let angle = try angleOfOnlyCell(data)
            XCTAssertEqual(angle, expected, accuracy: 1.5, name)
        }
    }

    func testFullySaturatedRedReachesTheOuterRing() throws {
        let data = try XCTUnwrap(VectorscopeComputer.vectorscope(for: makeSolidImage(red: 255, green: 0, blue: 0)))
        let cell = try onlyOccupiedCell(data)
        let point = VectorscopeData.chroma(column: cell.column, row: cell.row, gridSize: data.gridSize)
        let radius = (point.cb * point.cb + point.cr * point.cr).squareRoot()
        XCTAssertGreaterThan(radius, 0.48)
    }

    func testFullySaturatedGreenIsStillInsideTheGrid() throws {
        let data = try XCTUnwrap(VectorscopeComputer.vectorscope(for: makeSolidImage(red: 0, green: 255, blue: 0)))
        let cell = try onlyOccupiedCell(data)
        XCTAssertTrue((1..<(data.gridSize - 1)).contains(cell.column), "green must not be clamped to the edge")
        XCTAssertTrue((1..<(data.gridSize - 1)).contains(cell.row), "green must not be clamped to the edge")
    }

    func testTwoColorsLandInTwoCellsWithTheirPixelCounts() throws {
        var pixels: [UInt8] = []
        for _ in 0..<3 { pixels += [255, 0, 0, 255] }
        pixels += [0, 0, 255, 255]
        let data = VectorscopeComputer.vectorscope(rgbaPixels: pixels)
        let occupied = data.counts.filter { $0 > 0 }.sorted()
        XCTAssertEqual(occupied, [1, 3])
        XCTAssertEqual(data.sampleCount, 4)
    }

    func testSemiTransparentPremultipliedPixelsAreUnpremultiplied() {
        // Half-transparent pure red, premultiplied: (128, 0, 0, 128).
        let opaque = VectorscopeComputer.vectorscope(rgbaPixels: [255, 0, 0, 255])
        let half = VectorscopeComputer.vectorscope(rgbaPixels: [128, 0, 0, 128])
        XCTAssertEqual(half.counts, opaque.counts)
    }

    func testNearlyTransparentAndMalformedPixelsDoNotProduceFalseColors() {
        // Below the alpha floor: skipped.
        XCTAssertEqual(VectorscopeComputer.vectorscope(rgbaPixels: [1, 0, 0, 1]).sampleCount, 0)
        // Channel above alpha (not premultiplied): clamped to pure red, not past it.
        let malformed = VectorscopeComputer.vectorscope(rgbaPixels: [255, 0, 0, 128])
        let red = VectorscopeComputer.vectorscope(rgbaPixels: [255, 0, 0, 255])
        XCTAssertEqual(malformed.counts, red.counts)
    }

    func testDisplayP3ImageIsConvertedToSRGBBeforeBinning() throws {
        // P3 gray stays neutral after conversion; P3 red lands near sRGB red.
        func p3Image(_ red: UInt8, _ green: UInt8, _ blue: UInt8) throws -> CGImage {
            var pixels = [UInt8](repeating: 0, count: 4 * 4 * 4)
            for pixel in 0..<16 {
                pixels[pixel * 4] = red
                pixels[pixel * 4 + 1] = green
                pixels[pixel * 4 + 2] = blue
                pixels[pixel * 4 + 3] = 255
            }
            let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
            let context = try XCTUnwrap(CGContext(
                data: &pixels, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            return try XCTUnwrap(context.makeImage())
        }
        let gray = try XCTUnwrap(VectorscopeComputer.vectorscope(for: p3Image(128, 128, 128)))
        let center = VectorscopeData.bin(cb: 0, cr: 0, gridSize: gray.gridSize)
        XCTAssertEqual(gray.count(column: center.column, row: center.row), 16)

        let red = try XCTUnwrap(VectorscopeComputer.vectorscope(for: p3Image(255, 0, 0)))
        XCTAssertEqual(try angleOfOnlyCell(red), 102.9, accuracy: 3)
    }

    func testEmptyPixelBufferGivesAnEmptyGrid() {
        let data = VectorscopeComputer.vectorscope(rgbaPixels: [])
        XCTAssertEqual(data, .empty())
        XCTAssertEqual(data.sampleCount, 0)
    }

    func testFullyTransparentPixelsAreSkipped() {
        let pixels: [UInt8] = [0, 0, 0, 0, 0, 0, 0, 0]
        XCTAssertEqual(VectorscopeComputer.vectorscope(rgbaPixels: pixels).sampleCount, 0)
    }

    func testLargeImagesAreDownsampledBeforeBinning() throws {
        let data = try XCTUnwrap(VectorscopeComputer.vectorscope(
            for: makeSolidImage(width: 1_024, height: 512, red: 90, green: 90, blue: 90)
        ))
        XCTAssertEqual(data.sampleCount, 256 * 128)
    }

    func testSkinToneLineSitsBetweenRedAndYellowTargets() {
        let targets = VectorscopeMath.targets()
        let angles = Dictionary(uniqueKeysWithValues: targets.map {
            ($0.label, VectorscopeMath.angleDegrees(cb: $0.cb, cr: $0.cr))
        })
        let red = angles["R"] ?? 0
        let yellow = angles["Yl"] ?? 0
        XCTAssertGreaterThan(VectorscopeMath.skinToneAngleDegrees, red)
        XCTAssertLessThan(VectorscopeMath.skinToneAngleDegrees, yellow)
        XCTAssertEqual(targets.count, 6)
    }
}
