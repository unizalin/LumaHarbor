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
        // BT.709 angles, counter-clockwise from +Cb:
        // red ≈ 103°, yellow ≈ 175°, blue ≈ 355°.
        let cases: [(String, UInt8, UInt8, UInt8, Double)] = [
            ("red", 255, 0, 0, 102.9),
            ("yellow", 255, 255, 0, 174.8),
            ("blue", 0, 0, 255, 354.8),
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
