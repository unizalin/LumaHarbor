import CoreGraphics
import Foundation
import XCTest
@testable import EditorCore
import PhotoLibraryCore
import RawProcessingCore

private struct BlankRenderer: PreviewRendering {
    func render(_ request: PreviewRequest) async throws -> PreviewImage {
        throw CancellationError()
    }
}

/// W1-4 (D-019): opening a photo reads the Sony focus location into memory.
@MainActor
final class EditorSessionFocusLocationTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("EditorSessionFocusLocationTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    /// Little-endian TIFF: IFD0 (Make, Exif pointer) → Exif IFD (MakerNote)
    /// → MakerNote IFD with `0x2027` = (W, H, x, y). No `0x2037`.
    private func writeSyntheticARW(named name: String, make: String, focus: [UInt16]) throws -> URL {
        var bytes = [UInt8](repeating: 0, count: 160)
        func put16(_ v: UInt16, _ o: Int) { bytes[o] = UInt8(v & 0xFF); bytes[o + 1] = UInt8(v >> 8) }
        func put32(_ v: UInt32, _ o: Int) { put16(UInt16(v & 0xFFFF), o); put16(UInt16(v >> 16), o + 2) }
        func entry(_ o: Int, _ tag: UInt16, _ type: UInt16, _ count: UInt32, _ value: UInt32) {
            put16(tag, o); put16(type, o + 2); put32(count, o + 4); put32(value, o + 8)
        }
        bytes[0] = 0x49; bytes[1] = 0x49; put16(42, 2); put32(8, 4)
        put16(2, 8)
        entry(10, 0x010F, 2, UInt32(make.utf8.count + 1), 40)
        entry(22, 0x8769, 4, 1, 56)
        for (i, b) in make.utf8.prefix(15).enumerated() { bytes[40 + i] = b }
        put16(1, 56)
        entry(58, 0x927C, 7, 64, 80)
        put16(1, 80)
        entry(82, 0x2027, 3, 4, 144)
        for (i, v) in focus.enumerated() { put16(v, 144 + i * 2) }
        let url = directory.appendingPathComponent(name)
        try Data(bytes).write(to: url)
        return url
    }

    private func makeEditor() -> EditorSession {
        let editor = EditorSession()
        editor.attach(dependencies: EditorDependencies(
            previewScheduler: PreviewScheduler(renderer: BlankRenderer()),
            previewRenderer: BlankRenderer(),
            loadAdjustments: { _ in .neutral },
            saveAdjustments: { _, _ in }
        ))
        return editor
    }

    private func makePhoto() -> PhotoAsset {
        PhotoAsset(
            id: PhotoID(), libraryID: LibraryID(), relativePath: "fixture.ARW",
            fingerprint: FileFingerprint(fileSize: 4, edgeDigest: "fixture"), status: .ready
        )
    }

    private func waitUntil(timeout: TimeInterval = 3, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("Timed out waiting for condition")
    }

    func testOpeningASonyFilePublishesItsFocusLocationAndClosingClearsIt() async throws {
        let url = try writeSyntheticARW(named: "sony.ARW", make: "SONY", focus: [6000, 4000, 1500, 1000])
        let editor = makeEditor()
        XCTAssertNil(editor.focusLocation)

        editor.open(photo: makePhoto(), sourceURL: url, adjustments: .neutral, isReadOnly: false)
        try await waitUntil { editor.focusLocation != nil }
        XCTAssertEqual(
            editor.focusLocation,
            SonyFocusLocation(imageWidth: 6000, imageHeight: 4000, x: 1500, y: 1000, frameSize: nil)
        )

        editor.close()
        XCTAssertNil(editor.focusLocation)
    }

    func testOpeningAnotherPhotoReplacesTheFocusLocation() async throws {
        let first = try writeSyntheticARW(named: "first.ARW", make: "SONY", focus: [6000, 4000, 1500, 1000])
        let other = try writeSyntheticARW(named: "other.ARW", make: "OTHER", focus: [6000, 4000, 10, 10])
        let editor = makeEditor()

        editor.open(photo: makePhoto(), sourceURL: first, adjustments: .neutral, isReadOnly: false)
        try await waitUntil { editor.focusLocation != nil }

        editor.open(photo: makePhoto(), sourceURL: other, adjustments: .neutral, isReadOnly: false)
        XCTAssertNil(editor.focusLocation, "the previous photo's focus location must not linger")
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertNil(editor.focusLocation, "a non-Sony file has no focus location")
    }

    /// A read for the previous photo that finishes late must not overwrite
    /// the photo that is open now, and must not reappear after `close()`.
    func testLateResultForAPreviousPhotoIsDropped() async throws {
        let gate = DispatchSemaphore(value: 0)
        let slowURL = URL(fileURLWithPath: "/fixture/slow.ARW")
        let fastURL = URL(fileURLWithPath: "/fixture/fast.ARW")
        let slow = SonyFocusLocation(imageWidth: 100, imageHeight: 100, x: 1, y: 1, frameSize: nil)
        let fast = SonyFocusLocation(imageWidth: 100, imageHeight: 100, x: 50, y: 50, frameSize: nil)
        let started = DispatchSemaphore(value: 0)
        let editor = makeEditor()
        editor.focusLocationCache = SonyFocusLocationCache(capacity: 8) { url in
            if url == slowURL {
                started.signal()
                gate.wait()
                return slow
            }
            return fast
        }

        editor.open(photo: makePhoto(), sourceURL: slowURL, adjustments: .neutral, isReadOnly: false)
        await Task.detached { started.wait() }.value
        editor.open(photo: makePhoto(), sourceURL: fastURL, adjustments: .neutral, isReadOnly: false)
        try await waitUntil { editor.focusLocation == fast }

        gate.signal()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(editor.focusLocation, fast, "the stale read must be dropped")

        // Same race against close().
        let slowURL2 = URL(fileURLWithPath: "/fixture/slow2.ARW")
        editor.focusLocationCache = SonyFocusLocationCache(capacity: 8) { _ in
            started.signal()
            gate.wait()
            return slow
        }
        editor.open(photo: makePhoto(), sourceURL: slowURL2, adjustments: .neutral, isReadOnly: false)
        await Task.detached { started.wait() }.value
        editor.close()
        gate.signal()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertNil(editor.focusLocation, "a read that finishes after close() must not publish")
    }
}
