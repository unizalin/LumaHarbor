import CoreGraphics
import Foundation
import ImageIO
import XCTest
@testable import RawProcessingCore

/// Builds a minimal synthetic TIFF that carries a Sony-style MakerNote.
///
/// Layout (offsets are absolute from the TIFF header):
/// - 0: header (`II`/`MM`, magic, IFD0 offset 8)
/// - 8: IFD0 with Make (`0x010F`), Orientation (`0x0112`), Exif IFD (`0x8769`)
/// - 64: Make string
/// - 96: Exif IFD with MakerNote (`0x927C`)
/// - 128: MakerNote (optional 12-byte header, then the MakerNote IFD)
/// - 256: `0x2027` value (8 bytes)
/// - 272: `0x2037` value (6 bytes)
///
/// Only public TIFF structure and the two public Sony tag numbers and
/// formats are used (D-019 clean-room rules).
struct SyntheticSonyTIFF {
    var littleEndian = true
    var magic: UInt16 = 42
    var make: String? = "SONY"
    var orientation: UInt16 = 1
    var focusLocation: [UInt16]? = [6000, 4000, 3000, 2000]
    var focusType: UInt16 = 3
    var focusCount: UInt32 = 4
    var focusValueOffset: UInt32 = 256
    /// Raw `FocusFrameSize` bytes; the reader decodes the first four as two
    /// little-endian `UInt16`.
    var frameBytes: [UInt8]? = [153, 0, 154, 0, 1, 0]
    var frameType: UInt16 = 7
    var frameCount: UInt32?
    var frameValueOffset: UInt32 = 272
    var makerNoteHeader = false
    var exifIFDOffset: UInt32 = 96
    var exifPointerType: UInt16 = 4
    var exifPointerCount: UInt32 = 1
    var makerNoteType: UInt16 = 7
    /// A second `0x2027` entry after the first one, with its value at 264.
    var duplicateFocusLocation: [UInt16]?
    var makerNoteOffset: UInt32 = 128
    var makerNoteByteCount: UInt32 = 128
    var ifd0EntryCountOverride: UInt16?
    var totalSize = 288

    func build() -> Data {
        var bytes = [UInt8](repeating: 0, count: totalSize)

        func put16(_ value: UInt16, at offset: Int) {
            guard offset + 2 <= bytes.count else { return }
            if littleEndian {
                bytes[offset] = UInt8(value & 0xFF)
                bytes[offset + 1] = UInt8(value >> 8)
            } else {
                bytes[offset] = UInt8(value >> 8)
                bytes[offset + 1] = UInt8(value & 0xFF)
            }
        }
        func put32(_ value: UInt32, at offset: Int) {
            guard offset + 4 <= bytes.count else { return }
            if littleEndian {
                put16(UInt16(value & 0xFFFF), at: offset)
                put16(UInt16(value >> 16), at: offset + 2)
            } else {
                put16(UInt16(value >> 16), at: offset)
                put16(UInt16(value & 0xFFFF), at: offset + 2)
            }
        }
        func putEntry(at offset: Int, tag: UInt16, type: UInt16, count: UInt32, value: UInt32) {
            put16(tag, at: offset)
            put16(type, at: offset + 2)
            put32(count, at: offset + 4)
            put32(value, at: offset + 8)
        }
        func putInlineShort(at offset: Int, tag: UInt16, value: UInt16) {
            put16(tag, at: offset)
            put16(3, at: offset + 2)
            put32(1, at: offset + 4)
            put16(value, at: offset + 8)
        }

        // Header.
        let marker: [UInt8] = littleEndian ? [0x49, 0x49] : [0x4D, 0x4D]
        bytes[0] = marker[0]
        bytes[1] = marker[1]
        put16(magic, at: 2)
        put32(8, at: 4)

        // IFD0.
        var entries: [(Int) -> Void] = []
        if let make {
            let count = UInt32(make.utf8.count + 1)
            entries.append { putEntry(at: $0, tag: 0x010F, type: 2, count: count, value: 64) }
            for (index, byte) in make.utf8.enumerated() where 64 + index < 96 {
                bytes[64 + index] = byte
            }
        }
        entries.append { putInlineShort(at: $0, tag: 0x0112, value: orientation) }
        entries.append { putEntry(at: $0, tag: 0x8769, type: exifPointerType, count: exifPointerCount, value: exifIFDOffset) }
        put16(ifd0EntryCountOverride ?? UInt16(entries.count), at: 8)
        for (index, write) in entries.enumerated() {
            write(10 + index * 12)
        }
        put32(0, at: 10 + entries.count * 12)

        // Exif IFD.
        put16(1, at: 96)
        putEntry(at: 98, tag: 0x927C, type: makerNoteType, count: makerNoteByteCount, value: makerNoteOffset)
        put32(0, at: 110)

        // MakerNote.
        var ifd = 128
        if makerNoteHeader {
            let header = Array("SONY DSC ".utf8) + [0, 0, 0]
            for (index, byte) in header.enumerated() { bytes[128 + index] = byte }
            ifd += 12
        }
        var makerEntries: [(Int) -> Void] = []
        if focusLocation != nil {
            makerEntries.append {
                putEntry(at: $0, tag: 0x2027, type: focusType, count: focusCount, value: focusValueOffset)
            }
        }
        if duplicateFocusLocation != nil {
            makerEntries.append { putEntry(at: $0, tag: 0x2027, type: 3, count: 4, value: 264) }
        }
        if let frameBytes {
            let count = frameCount ?? UInt32(frameBytes.count)
            makerEntries.append {
                if count <= 4 {
                    put16(0x2037, at: $0)
                    put16(frameType, at: $0 + 2)
                    put32(count, at: $0 + 4)
                    for (index, byte) in frameBytes.prefix(4).enumerated() { bytes[$0 + 8 + index] = byte }
                } else {
                    putEntry(at: $0, tag: 0x2037, type: frameType, count: count, value: frameValueOffset)
                }
            }
        }
        put16(UInt16(makerEntries.count), at: ifd)
        for (index, write) in makerEntries.enumerated() {
            write(ifd + 2 + index * 12)
        }
        put32(0, at: ifd + 2 + makerEntries.count * 12)

        if let focusLocation {
            for (index, value) in focusLocation.enumerated() { put16(value, at: 256 + index * 2) }
        }
        if let duplicateFocusLocation {
            for (index, value) in duplicateFocusLocation.enumerated() { put16(value, at: 264 + index * 2) }
        }
        if let frameBytes {
            for (index, byte) in frameBytes.enumerated() where 272 + index < bytes.count {
                bytes[272 + index] = byte
            }
        }
        return Data(bytes)
    }
}

final class SonyFocusLocationReaderTests: XCTestCase {
    private let expected = SonyFocusLocation(
        imageWidth: 6000, imageHeight: 4000, x: 3000, y: 2000,
        frameSize: SonyFocusLocation.FrameSize(width: 153, height: 154)
    )

    // MARK: - Byte order and header

    func testReadsLittleEndianFile() {
        XCTAssertEqual(SonyFocusLocationReader.read(data: SyntheticSonyTIFF().build()), expected)
    }

    func testReadsBigEndianFile() {
        var tiff = SyntheticSonyTIFF()
        tiff.littleEndian = false
        XCTAssertEqual(SonyFocusLocationReader.read(data: tiff.build()), expected)
    }

    func testBigTIFFReturnsNil() {
        var tiff = SyntheticSonyTIFF()
        tiff.magic = 43
        XCTAssertNil(SonyFocusLocationReader.read(data: tiff.build()))
    }

    func testUnknownMagicReturnsNil() {
        var tiff = SyntheticSonyTIFF()
        tiff.magic = 0x55
        XCTAssertNil(SonyFocusLocationReader.read(data: tiff.build()))
    }

    func testUnknownByteOrderMarkerReturnsNil() {
        var data = SyntheticSonyTIFF().build()
        data[0] = 0x49
        data[1] = 0x4D
        XCTAssertNil(SonyFocusLocationReader.read(data: data))
    }

    func testIFD0OffsetOutsideFileReturnsNil() {
        let valid = SyntheticSonyTIFF().build()
        for offset: UInt32 in [0xFFFF_FFFF, UInt32(valid.count), UInt32(valid.count - 1)] {
            var data = valid
            for index in 0..<4 { data[4 + index] = UInt8((offset >> (8 * UInt32(index))) & 0xFF) }
            XCTAssertNil(SonyFocusLocationReader.read(data: data), "IFD0 offset \(offset)")
        }
    }

    func testZeroEntryIFD0ReturnsNil() {
        var tiff = SyntheticSonyTIFF()
        tiff.ifd0EntryCountOverride = 0
        XCTAssertNil(SonyFocusLocationReader.read(data: tiff.build()))
    }

    func testTruncatedAndEmptyInputReturnNil() {
        XCTAssertNil(SonyFocusLocationReader.read(data: Data()))
        XCTAssertNil(SonyFocusLocationReader.read(data: SyntheticSonyTIFF().build().prefix(6)))
        XCTAssertNil(SonyFocusLocationReader.read(data: SyntheticSonyTIFF().build().prefix(200)))
    }

    func testMakerNoteWithSonyDSCHeaderIsRead() {
        var tiff = SyntheticSonyTIFF()
        tiff.makerNoteHeader = true
        XCTAssertEqual(SonyFocusLocationReader.read(data: tiff.build()), expected)
    }

    func testNonSonyMakeReturnsNil() {
        var tiff = SyntheticSonyTIFF()
        tiff.make = "NIKON"
        XCTAssertNil(SonyFocusLocationReader.read(data: tiff.build()))
    }

    /// Only the exact Make `SONY` (with trailing NUL or space padding) counts.
    func testMakeMustBeExactlySony() {
        for make in ["SONYXYZ", "sony", "Sony", "SON", "XSONY", " SONY", "SONY\u{0}X", "SONY\u{0} ", ""] {
            var tiff = SyntheticSonyTIFF()
            tiff.make = make
            XCTAssertNil(SonyFocusLocationReader.read(data: tiff.build()), "make \(make)")
        }
        for make in ["SONY", "SONY ", "SONY   ", "SONY\u{0}\u{0}", "SONY  \u{0}"] {
            var tiff = SyntheticSonyTIFF()
            tiff.make = make
            XCTAssertEqual(SonyFocusLocationReader.read(data: tiff.build()), expected, "make \(make.debugDescription)")
        }
    }

    func testMissingMakeReturnsNil() {
        var tiff = SyntheticSonyTIFF()
        tiff.make = nil
        XCTAssertNil(SonyFocusLocationReader.read(data: tiff.build()))
    }

    // MARK: - Type and count validation

    func testFocusLocationWithWrongTypeReturnsNil() {
        var tiff = SyntheticSonyTIFF()
        tiff.focusType = 4
        XCTAssertNil(SonyFocusLocationReader.read(data: tiff.build()))
    }

    func testFocusLocationWithWrongCountReturnsNil() {
        for count: UInt32 in [0, 3, 5, 0xFFFF_FFFF] {
            var tiff = SyntheticSonyTIFF()
            tiff.focusCount = count
            XCTAssertNil(SonyFocusLocationReader.read(data: tiff.build()), "count \(count)")
        }
    }

    /// A malformed `FocusFrameSize` drops only the frame, like an all-zero
    /// frame does. The location itself was validated on its own.
    private func assertKeepsLocationWithoutFrame(
        _ tiff: SyntheticSonyTIFF, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(
            SonyFocusLocationReader.read(data: tiff.build()),
            SonyFocusLocation(
                imageWidth: expected.imageWidth, imageHeight: expected.imageHeight,
                x: expected.x, y: expected.y, frameSize: nil
            ),
            file: file, line: line
        )
    }

    func testFrameSizeWithWrongTypeKeepsLocationWithoutFrame() {
        for type: UInt16 in [1, 3, 4] {
            var tiff = SyntheticSonyTIFF()
            tiff.frameType = type
            assertKeepsLocationWithoutFrame(tiff)
        }
    }

    func testFrameSizeWithTooFewBytesKeepsLocationWithoutFrame() {
        var tiff = SyntheticSonyTIFF()
        tiff.frameBytes = [153, 0, 154]
        assertKeepsLocationWithoutFrame(tiff)
    }

    func testFrameSizeWithFourInlineBytesIsRead() {
        var tiff = SyntheticSonyTIFF()
        tiff.frameBytes = [0x10, 0x01, 0x20, 0x02]
        XCTAssertEqual(
            SonyFocusLocationReader.read(data: tiff.build())?.frameSize,
            SonyFocusLocation.FrameSize(width: 0x0110, height: 0x0220)
        )
    }

    func testFrameSizeIsLittleEndianEvenInBigEndianFile() {
        var tiff = SyntheticSonyTIFF()
        tiff.littleEndian = false
        tiff.frameBytes = [0x49, 0x04, 0x28, 0x03, 0, 0]
        XCTAssertEqual(
            SonyFocusLocationReader.read(data: tiff.build())?.frameSize,
            SonyFocusLocation.FrameSize(width: 1097, height: 808)
        )
    }

    // MARK: - Bounds

    func testFocusValueOffsetPastEndOfFileReturnsNil() {
        for offset: UInt32 in [284, 288, 10_000, 0xFFFF_FFFF] {
            var tiff = SyntheticSonyTIFF()
            tiff.focusValueOffset = offset
            XCTAssertNil(SonyFocusLocationReader.read(data: tiff.build()), "offset \(offset)")
        }
    }

    func testFrameValueOffsetPastEndOfFileKeepsLocationWithoutFrame() {
        var tiff = SyntheticSonyTIFF()
        tiff.frameValueOffset = 0xFFFF_FFF0
        assertKeepsLocationWithoutFrame(tiff)
    }

    func testExifIFDOffsetPastEndOfFileReturnsNil() {
        var tiff = SyntheticSonyTIFF()
        tiff.exifIFDOffset = 0xFFFF_FFFE
        XCTAssertNil(SonyFocusLocationReader.read(data: tiff.build()))
    }

    func testMakerNoteOffsetPastEndOfFileReturnsNil() {
        var tiff = SyntheticSonyTIFF()
        tiff.makerNoteOffset = 4_000
        XCTAssertNil(SonyFocusLocationReader.read(data: tiff.build()))
    }

    func testMakerNoteByteCountPastEndOfFileReturnsNil() {
        var tiff = SyntheticSonyTIFF()
        tiff.makerNoteByteCount = 0xFFFF_0000
        XCTAssertNil(SonyFocusLocationReader.read(data: tiff.build()))
    }

    func testOversizedIFDEntryCountReturnsNil() {
        var tiff = SyntheticSonyTIFF()
        tiff.ifd0EntryCountOverride = 0xFFFF
        XCTAssertNil(SonyFocusLocationReader.read(data: tiff.build()))
    }

    /// The file is large enough to hold the table, so only the entry-count
    /// cap can reject it.
    func testEntryCountAboveCapReturnsNilEvenWhenTheFileHoldsTheTable() {
        var tiff = SyntheticSonyTIFF()
        tiff.ifd0EntryCountOverride = UInt16(SonyFocusLocationReader.maximumEntryCount + 1)
        tiff.totalSize = 20_000
        XCTAssertNil(SonyFocusLocationReader.read(data: tiff.build()))
        tiff.ifd0EntryCountOverride = nil
        XCTAssertEqual(SonyFocusLocationReader.read(data: tiff.build()), expected, "control: same buffer reads")
    }

    func testMakerNoteShorterThanMinimumIFDReturnsNil() {
        for count: UInt32 in [2, 4, 13] {
            var tiff = SyntheticSonyTIFF()
            tiff.makerNoteByteCount = count
            XCTAssertNil(SonyFocusLocationReader.read(data: tiff.build()), "count \(count)")
        }
    }

    /// Two entries need 2 + 24 bytes; a 20-byte MakerNote cannot hold them.
    func testMakerNoteIFDTablePastMakerNoteEndReturnsNil() {
        var tiff = SyntheticSonyTIFF()
        tiff.makerNoteByteCount = 20
        XCTAssertNil(SonyFocusLocationReader.read(data: tiff.build()))
        tiff.makerNoteByteCount = 26
        XCTAssertEqual(SonyFocusLocationReader.read(data: tiff.build()), expected, "control: table just fits")
    }

    func testMakerNoteIFDTablePastMakerNoteEndAfterSonyHeaderReturnsNil() {
        var tiff = SyntheticSonyTIFF()
        tiff.makerNoteHeader = true
        tiff.makerNoteByteCount = 30
        XCTAssertNil(SonyFocusLocationReader.read(data: tiff.build()))
        tiff.makerNoteByteCount = 38
        XCTAssertEqual(SonyFocusLocationReader.read(data: tiff.build()), expected, "control: table just fits")
    }

    func testExifPointerOfTypeIFDIsFollowedAndOtherTypesAreRejected() {
        var tiff = SyntheticSonyTIFF()
        tiff.exifPointerType = 13
        XCTAssertEqual(SonyFocusLocationReader.read(data: tiff.build()), expected)
        tiff.exifPointerType = 3
        XCTAssertNil(SonyFocusLocationReader.read(data: tiff.build()))
    }

    func testExifPointerWithCountOtherThanOneReturnsNil() {
        for count: UInt32 in [0, 2] {
            var tiff = SyntheticSonyTIFF()
            tiff.exifPointerCount = count
            XCTAssertNil(SonyFocusLocationReader.read(data: tiff.build()), "count \(count)")
        }
    }

    func testMakerNoteWithTypeOtherThanUndefinedReturnsNil() {
        for type: UInt16 in [1, 2, 4] {
            var tiff = SyntheticSonyTIFF()
            tiff.makerNoteType = type
            XCTAssertNil(SonyFocusLocationReader.read(data: tiff.build()), "type \(type)")
        }
    }

    /// Offset 0 points at the TIFF header; its byte-order mark reads as an
    /// entry count far above the cap.
    func testMakerNoteOffsetZeroReturnsNil() {
        var tiff = SyntheticSonyTIFF()
        tiff.makerNoteOffset = 0
        XCTAssertNil(SonyFocusLocationReader.read(data: tiff.build()))
    }

    func testFirstOfDuplicateFocusLocationTagsWins() {
        var tiff = SyntheticSonyTIFF()
        tiff.duplicateFocusLocation = [6000, 4000, 10, 20]
        XCTAssertEqual(SonyFocusLocationReader.read(data: tiff.build()), expected)
    }

    // MARK: - Loops

    func testExifIFDPointingBackToIFD0ReturnsNil() {
        var tiff = SyntheticSonyTIFF()
        tiff.exifIFDOffset = 8
        XCTAssertNil(SonyFocusLocationReader.read(data: tiff.build()))
    }

    func testMakerNotePointingBackToExifIFDReturnsNil() {
        var tiff = SyntheticSonyTIFF()
        tiff.makerNoteOffset = 96
        XCTAssertNil(SonyFocusLocationReader.read(data: tiff.build()))
    }

    func testMakerNotePointingBackToIFD0ReturnsNil() {
        var tiff = SyntheticSonyTIFF()
        tiff.makerNoteOffset = 8
        XCTAssertNil(SonyFocusLocationReader.read(data: tiff.build()))
    }

    // MARK: - Values

    func testAllZeroFocusLocationReturnsNil() {
        var tiff = SyntheticSonyTIFF()
        tiff.focusLocation = [0, 0, 0, 0]
        XCTAssertNil(SonyFocusLocationReader.read(data: tiff.build()))
    }

    func testFocusPointOutsideImageReturnsNil() {
        for values: [UInt16] in [[6000, 4000, 6001, 10], [6000, 4000, 10, 4001], [0, 4000, 0, 0], [6000, 0, 0, 0]] {
            var tiff = SyntheticSonyTIFF()
            tiff.focusLocation = values
            XCTAssertNil(SonyFocusLocationReader.read(data: tiff.build()), "\(values)")
        }
    }

    func testFocusPointOnImageEdgeIsAccepted() {
        var tiff = SyntheticSonyTIFF()
        tiff.focusLocation = [7008, 4672, 7008, 0]
        let location = SonyFocusLocationReader.read(data: tiff.build())
        XCTAssertEqual(location?.x, 7008)
        XCTAssertEqual(location?.y, 0)
    }

    func testMissingFocusLocationReturnsNil() {
        var tiff = SyntheticSonyTIFF()
        tiff.focusLocation = nil
        XCTAssertNil(SonyFocusLocationReader.read(data: tiff.build()))
    }

    /// ILCE-6400 files carry `FocusLocation` without `FocusFrameSize`.
    func testMissingFrameSizeKeepsLocationWithoutFrame() {
        var tiff = SyntheticSonyTIFF()
        tiff.frameBytes = nil
        let location = SonyFocusLocationReader.read(data: tiff.build())
        XCTAssertEqual(location?.x, 3000)
        XCTAssertNil(location?.frameSize)
    }

    func testFrameSizeWithOneZeroSideIsTreatedAsNoFrame() {
        var tiff = SyntheticSonyTIFF()
        tiff.frameBytes = [153, 0, 0, 0, 1, 0]
        let location = SonyFocusLocationReader.read(data: tiff.build())
        XCTAssertNotNil(location)
        XCTAssertNil(location?.frameSize)
    }

    func testFrameSizeAboveValueLengthCapKeepsLocationWithoutFrame() {
        var tiff = SyntheticSonyTIFF()
        tiff.frameCount = 4_097
        tiff.totalSize = 10_000 // the value fits in the file; only the cap rejects it
        assertKeepsLocationWithoutFrame(tiff)
        tiff.frameCount = 4_096
        XCTAssertEqual(
            SonyFocusLocationReader.read(data: tiff.build())?.frameSize, expected.frameSize,
            "control: at the cap the frame is read"
        )
    }

    func testAllZeroFrameSizeIsTreatedAsNoFrame() {
        var tiff = SyntheticSonyTIFF()
        tiff.frameBytes = [0, 0, 0, 0, 0, 0]
        let location = SonyFocusLocationReader.read(data: tiff.build())
        XCTAssertNotNil(location)
        XCTAssertNil(location?.frameSize)
    }

    // MARK: - Orientation

    /// `FocusLocation` is recorded in sensor orientation; the reader must not
    /// apply the EXIF orientation itself.
    func testReaderReturnsSensorCoordinatesForEveryOrientation() {
        for orientation: UInt16 in 1...8 {
            var tiff = SyntheticSonyTIFF()
            tiff.orientation = orientation
            tiff.focusLocation = [6000, 4000, 4500, 1000]
            let location = SonyFocusLocationReader.read(data: tiff.build())
            XCTAssertEqual(location?.x, 4500, "orientation \(orientation)")
            XCTAssertEqual(location?.y, 1000, "orientation \(orientation)")
            XCTAssertEqual(location?.normalizedCenter, CGPoint(x: 0.75, y: 0.25), "orientation \(orientation)")
        }
    }

    func testOrientedNormalizedPointCoversAllEightOrientations() throws {
        // u, v, 1 − u and 1 − v all differ, so every orientation has a
        // distinct expected result.
        let point = CGPoint(x: 0.2, y: 0.3)
        let expected: [Int: CGPoint] = [
            1: CGPoint(x: 0.2, y: 0.3),
            2: CGPoint(x: 0.8, y: 0.3),
            3: CGPoint(x: 0.8, y: 0.7),
            4: CGPoint(x: 0.2, y: 0.7),
            5: CGPoint(x: 0.3, y: 0.2),
            6: CGPoint(x: 0.7, y: 0.2),
            7: CGPoint(x: 0.7, y: 0.8),
            8: CGPoint(x: 0.3, y: 0.8)
        ]
        XCTAssertEqual(Set(expected.values.map { "\($0.x),\($0.y)" }).count, 8)
        for orientation in 1...8 {
            let result = try XCTUnwrap(SonyFocusLocation.orientedNormalizedPoint(point, orientation: orientation))
            XCTAssertEqual(result.x, expected[orientation]!.x, accuracy: 1e-12, "orientation \(orientation)")
            XCTAssertEqual(result.y, expected[orientation]!.y, accuracy: 1e-12, "orientation \(orientation)")
        }
        XCTAssertNil(SonyFocusLocation.orientedNormalizedPoint(point, orientation: 0))
        XCTAssertNil(SonyFocusLocation.orientedNormalizedPoint(point, orientation: 9))
    }

    /// Each orientation must map the four source corners to the four
    /// display corners, which proves the mapping is a valid flip/rotation.
    func testOrientedNormalizedPointMapsCornersToCorners() throws {
        let corners = [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)]
        for orientation in 1...8 {
            let mapped = try corners.map { try XCTUnwrap(SonyFocusLocation.orientedNormalizedPoint($0, orientation: orientation)) }
            XCTAssertEqual(Set(mapped.map { "\($0.x),\($0.y)" }).count, 4, "orientation \(orientation)")
            for point in mapped {
                XCTAssertTrue([0, 1].contains(point.x) && [0, 1].contains(point.y), "orientation \(orientation)")
            }
        }
        // Orientation 6 (rotate 90° clockwise to view): the sensor's top-left
        // corner appears at the top-right.
        XCTAssertEqual(SonyFocusLocation.orientedNormalizedPoint(.zero, orientation: 6), CGPoint(x: 1, y: 0))
        // Orientation 8 (rotate 90° counter-clockwise): top-left goes to bottom-left.
        XCTAssertEqual(SonyFocusLocation.orientedNormalizedPoint(.zero, orientation: 8), CGPoint(x: 0, y: 1))
    }

    func testNormalizedFrameHalfExtent() throws {
        let half = try XCTUnwrap(expected.normalizedFrameHalfExtent)
        XCTAssertEqual(half.width, 153.0 / 12_000.0, accuracy: 1e-12)
        XCTAssertEqual(half.height, 154.0 / 8_000.0, accuracy: 1e-12)
    }

    // MARK: - File access

    func testReadsFromFileURL() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SonyFocusLocationReaderTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("synthetic.ARW")
        try SyntheticSonyTIFF().build().write(to: url)

        XCTAssertEqual(SonyFocusLocationReader.read(contentsOf: url), expected)
        XCTAssertNil(SonyFocusLocationReader.read(contentsOf: directory.appendingPathComponent("missing.ARW")))
    }

    // MARK: - Cache

    func testCacheReadsEachURLOnceIncludingMisses() {
        let counter = ReadCounter()
        let expected = self.expected
        let cache = SonyFocusLocationCache(capacity: 8) { url in
            counter.increment()
            return url.lastPathComponent == "hit.ARW" ? expected : nil
        }
        let hit = URL(fileURLWithPath: "/fixture/hit.ARW")
        let miss = URL(fileURLWithPath: "/fixture/miss.ARW")

        XCTAssertEqual(cache.focusLocation(for: hit), expected)
        XCTAssertEqual(cache.focusLocation(for: hit), expected)
        XCTAssertNil(cache.focusLocation(for: miss))
        XCTAssertNil(cache.focusLocation(for: miss))
        XCTAssertEqual(counter.value, 2)
    }

    func testCacheEvictsLeastRecentlyUsedEntryAtCapacity() {
        let counter = ReadCounter()
        let cache = SonyFocusLocationCache(capacity: 2) { _ in
            counter.increment()
            return nil
        }
        let urls = (0..<3).map { URL(fileURLWithPath: "/fixture/\($0).ARW") }
        _ = cache.focusLocation(for: urls[0])
        _ = cache.focusLocation(for: urls[1])
        _ = cache.focusLocation(for: urls[0]) // hit: 0 becomes most recent
        XCTAssertEqual(counter.value, 2)
        _ = cache.focusLocation(for: urls[2]) // evicts 1, not 0
        XCTAssertEqual(counter.value, 3)
        _ = cache.focusLocation(for: urls[0])
        XCTAssertEqual(counter.value, 3, "recently used entry stays cached")
        _ = cache.focusLocation(for: urls[1])
        XCTAssertEqual(counter.value, 4, "least recently used entry was evicted")
    }

    func testCacheIsSafeUnderConcurrentAccess() {
        let expected = self.expected
        let cache = SonyFocusLocationCache(capacity: 16) { url in
            url.lastPathComponent.hasPrefix("hit") ? expected : nil
        }
        let urls = (0..<64).map { URL(fileURLWithPath: "/fixture/\($0 % 2 == 0 ? "hit" : "miss")-\($0 % 32).ARW") }
        DispatchQueue.concurrentPerform(iterations: 2_000) { index in
            let url = urls[index % urls.count]
            let value = cache.focusLocation(for: url)
            XCTAssertEqual(value, url.lastPathComponent.hasPrefix("hit") ? expected : nil)
        }
    }

    // MARK: - Private corpus (optional)

    /// Runs only when `LUMAHARBOR_RAW_FIXTURE_DIR` points at a private Sony
    /// ARW folder. Paths are never printed.
    func testPrivateSonyCorpusYieldsLocationsMatchingPixelSize() throws {
        guard let directory = ProcessInfo.processInfo.environment["LUMAHARBOR_RAW_FIXTURE_DIR"] else {
            throw XCTSkip("Private RAW fixture directory is not configured")
        }
        let root = URL(fileURLWithPath: directory, isDirectory: true)
        let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
        var arwFiles = 0
        var checked = 0
        while let url = enumerator?.nextObject() as? URL {
            guard url.pathExtension.lowercased() == "arw" else { continue }
            arwFiles += 1
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            else { continue }
            let metadata = RawMetadata.from(imageProperties: properties)
            guard let location = SonyFocusLocationReader.read(contentsOf: url) else { continue }
            checked += 1
            XCTAssertEqual(location.imageWidth, metadata.pixelWidth, "sample \(checked)")
            XCTAssertEqual(location.imageHeight, metadata.pixelHeight, "sample \(checked)")
        }
        // The directory was configured on purpose, so an empty result means it
        // points at the wrong place. Fail instead of skipping.
        XCTAssertGreaterThan(
            checked, 0,
            "LUMAHARBOR_RAW_FIXTURE_DIR is set but yielded no focus data (ARW files seen: \(arwFiles))"
        )
    }
}

private final class ReadCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func increment() { lock.withLock { count += 1 } }
}
