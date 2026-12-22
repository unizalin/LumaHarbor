import Foundation
import XCTest
@testable import PresetCore

final class PresetFileLimitsTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PresetFileLimitsTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    private func write(_ data: Data) throws -> URL {
        let url = directory.appendingPathComponent(UUID().uuidString)
        try data.write(to: url)
        return url
    }

    func testReadAcceptsAFileAtTheLimitAndRejectsOneByteMore() throws {
        let limit = 3 * 1_048_576 + 7
        let atLimit = Data((0..<limit).map { UInt8(truncatingIfNeeded: $0) })
        XCTAssertEqual(try PresetFileLimits.read(from: write(atLimit), limitBytes: limit), atLimit)
        XCTAssertEqual(try PresetFileLimits.read(from: write(Data()), limitBytes: limit), Data())
        XCTAssertThrowsError(try PresetFileLimits.read(from: write(atLimit + [0]), limitBytes: limit)) {
            XCTAssertEqual($0 as? PresetError, .documentTooLarge(limitBytes: limit))
        }
    }

    /// An endless source reports no usable size. It must be rejected at the
    /// limit instead of being loaded whole.
    func testReadStopsAtTheLimitWhenTheSizeIsUnknown() {
        let endless = URL(fileURLWithPath: "/dev/zero")
        XCTAssertThrowsError(try PresetFileLimits.read(from: endless, limitBytes: 1_000)) {
            XCTAssertEqual($0 as? PresetError, .documentTooLarge(limitBytes: 1_000))
        }
    }

    func testBackupLargerThanOnePresetLimitIsReadAndDecoded() throws {
        let preset = PresetDocument(name: "Large backup", patch: AdjustmentPatch())
        var data = try PresetBackupCoding.encode(PresetBackupArchive(documents: [preset]))
        data.append(Data(repeating: 0x20, count: PresetDocument.maximumEncodedBytes + 1))

        let restored = try PresetBackupCoding.decode(PresetBackupCoding.read(from: write(data)))

        XCTAssertEqual(restored.documents.map(\.id), [preset.id])
    }
}
