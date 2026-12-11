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
        // A private cache with the real reader keeps the shared cache clean.
        editor.focusLocationCache = SonyFocusLocationCache(capacity: 8)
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
        try await waitUntil { editor.focusLocationLoadsSettled == 2 }
        XCTAssertNil(editor.focusLocation, "a non-Sony file has no focus location")
    }

    /// A read for the previous photo that finishes late must not overwrite
    /// the photo that is open now.
    func testLateResultForAPreviousPhotoIsDropped() async throws {
        let slowURL = URL(fileURLWithPath: "/fixture/slow.ARW")
        let fastURL = URL(fileURLWithPath: "/fixture/fast.ARW")
        let fast = SonyFocusLocation(imageWidth: 100, imageHeight: 100, x: 50, y: 50, frameSize: nil)
        let gate = ReadGate()
        defer { gate.open() }
        let editor = makeEditor()
        editor.focusLocationCache = SonyFocusLocationCache(capacity: 8) { url in
            url == slowURL ? gate.blockingRead() : fast
        }

        editor.open(photo: makePhoto(), sourceURL: slowURL, adjustments: .neutral, isReadOnly: false)
        try await waitUntil { gate.hasStarted }
        editor.open(photo: makePhoto(), sourceURL: fastURL, adjustments: .neutral, isReadOnly: false)
        try await waitUntil { editor.focusLocation == fast }

        gate.open()
        try await waitUntil { gate.hasFinished }
        // Both loads have run to the end, so the stale one has had its chance
        // to publish and must have dropped the result.
        try await waitUntil { editor.focusLocationLoadsSettled == 2 }
        XCTAssertEqual(editor.focusLocation, fast, "the stale read must be dropped")
    }

    func testLateResultAfterCloseIsDropped() async throws {
        let gate = ReadGate()
        defer { gate.open() }
        let editor = makeEditor()
        editor.focusLocationCache = SonyFocusLocationCache(capacity: 8) { _ in gate.blockingRead() }

        editor.open(
            photo: makePhoto(), sourceURL: URL(fileURLWithPath: "/fixture/slow.ARW"),
            adjustments: .neutral, isReadOnly: false
        )
        try await waitUntil { gate.hasStarted }
        editor.close()

        gate.open()
        try await waitUntil { gate.hasFinished }
        try await waitUntil { editor.focusLocationLoadsSettled == 1 }
        XCTAssertNil(editor.focusLocation, "a read that finishes after close() must not publish")
    }

    /// Opening another photo (or closing) right away cancels the first load
    /// before it starts, so the first file is never read.
    func testImmediatelySupersededLoadNeverReadsTheFile() async throws {
        let firstURL = URL(fileURLWithPath: "/fixture/first.ARW")
        let secondURL = URL(fileURLWithPath: "/fixture/second.ARW")
        let reads = ReadLog()
        let editor = makeEditor()
        editor.focusLocationCache = SonyFocusLocationCache(capacity: 8) { url in
            reads.append(url)
            return nil
        }

        editor.open(photo: makePhoto(), sourceURL: firstURL, adjustments: .neutral, isReadOnly: false)
        editor.open(photo: makePhoto(), sourceURL: secondURL, adjustments: .neutral, isReadOnly: false)
        try await waitUntil { reads.urls.contains(secondURL) }
        editor.close()
        try await waitUntil { editor.focusLocationLoadsSettled == 2 }
        XCTAssertEqual(reads.urls, [secondURL])
    }
}

/// Blocks one reader call until `open()`; state is polled, never awaited on
/// a semaphore from the cooperative pool.
private final class ReadGate: @unchecked Sendable {
    private let lock = NSLock()
    private let release = DispatchSemaphore(value: 0)
    private var started = false
    private var finished = false
    private var opened = false

    var hasStarted: Bool { lock.withLock { started } }
    var hasFinished: Bool { lock.withLock { finished } }

    func blockingRead() -> SonyFocusLocation? {
        lock.withLock { started = true }
        release.wait()
        lock.withLock { finished = true }
        return SonyFocusLocation(imageWidth: 100, imageHeight: 100, x: 1, y: 1, frameSize: nil)
    }

    func open() {
        let shouldSignal = lock.withLock { () -> Bool in
            defer { opened = true }
            return !opened
        }
        if shouldSignal { release.signal() }
    }
}

private final class ReadLog: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [URL] = []
    var urls: [URL] { lock.withLock { values } }
    func append(_ url: URL) { lock.withLock { values.append(url) } }
}
