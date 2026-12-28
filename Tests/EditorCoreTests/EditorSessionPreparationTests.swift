import CoreGraphics
import Foundation
import PhotoLibraryCore
@testable import RawProcessingCore
import XCTest
@testable import EditorCore

/// Records what is prepared, and can hold each preparation until it is cancelled.
private actor PreparingRenderer: PreviewPreparing {
    private(set) var events: [String] = []
    private var hasRoom = true
    private var holds = true

    func fillCache() { hasRoom = false }
    func finishAtOnce() { holds = false }

    func canPrepare(nextTo openPhoto: URL) -> Bool { hasRoom }

    func render(_ request: PreviewRequest) async throws -> PreviewImage {
        events.append("\(request.quality) \(request.url.lastPathComponent)")
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        return PreviewImage(cgImage: try XCTUnwrap(context.makeImage()), pixelSize: CGSize(width: 2, height: 2))
    }

    func prepare(_ request: PreviewRequest, nextTo openPhoto: URL) async {
        events.append("prepare \(request.url.lastPathComponent) \(request.adjustments.temperature) next to \(openPhoto.lastPathComponent)")
        guard holds else { return }
        do {
            try await Task.sleep(for: .seconds(60))
        } catch {
            events.append("cancelled \(request.url.lastPathComponent)")
        }
    }

    func count(_ event: String) -> Int { events.filter { $0.hasPrefix(event) }.count }
}

@MainActor
final class EditorSessionPreparationTests: XCTestCase {
    private let renderer = PreparingRenderer()

    func testTheNextPhotoIsPreparedAfterTheFirstPictureOfTheOpenOne() async throws {
        let editor = makeEditor(next: "B.ARW")
        open("A.ARW", in: editor)
        try await waitForEvent("prepare B.ARW 400.0 next to A.ARW")
        let early = await renderer.events
        let picture = try XCTUnwrap(early.firstIndex(of: "interactive A.ARW"))
        XCTAssertGreaterThan(try XCTUnwrap(early.firstIndex { $0.hasPrefix("prepare") }), picture)

        try await waitUntil { editor.previewQuality == .high }
        let events = await renderer.events
        XCTAssertFalse(events.contains("cancelled B.ARW"), "The sharp picture does not stop the preparation")
        XCTAssertEqual(events.filter { $0.hasPrefix("prepare") }.count, 1)
    }

    func testNothingIsPreparedWithoutANextPhoto() async throws {
        let editor = makeEditor(next: nil)
        open("A.ARW", in: editor)
        try await waitForEvent("high A.ARW")
        try await waitUntil { editor.previewQuality == .high }
        await editor.preparation?.value
        let count = await renderer.count("prepare")
        XCTAssertEqual(count, 0)
    }

    /// The iPad app names no next photo.
    func testNothingIsPreparedByDefault() async throws {
        let editor = makeEditor(next: nil)
        editor.upcomingPhoto = nil
        open("A.ARW", in: editor)
        try await waitUntil { editor.previewQuality == .high }
        XCTAssertNil(editor.preparation)
    }

    func testAnEditStopsThePreparationAndTheNextSharpPictureStartsItAgain() async throws {
        let editor = makeEditor(next: "B.ARW")
        open("A.ARW", in: editor)
        try await waitForEvent("prepare B.ARW")
        try await waitUntil { editor.previewQuality == .high }
        editor.setAdjustment(.exposure, to: 1)
        try await waitForEvent("cancelled B.ARW")
        try await waitForEvent("prepare B.ARW", times: 2)
        let events = await renderer.events
        let sharp = events.indices.filter { events[$0] == "high A.ARW" }
        XCTAssertEqual(sharp.count, 2)
        XCTAssertGreaterThan(
            try XCTUnwrap(events.lastIndex { $0.hasPrefix("prepare B.ARW") }), try XCTUnwrap(sharp.last)
        )
    }

    func testNothingIsPreparedDuringADrag() async throws {
        let editor = makeEditor(next: "B.ARW")
        open("A.ARW", in: editor)
        try await waitForEvent("prepare B.ARW")
        editor.beginAdjustmentGesture()
        editor.previewContinuousEdit { $0.exposure = 1 }
        try await waitForEvent("cancelled B.ARW")
        try await Task.sleep(for: .milliseconds(400))
        let during = await renderer.count("prepare")
        XCTAssertEqual(during, 1)
        editor.commitContinuousEdit()
        editor.endAdjustmentGesture()
        try await waitForEvent("prepare B.ARW", times: 2)
    }

    func testOpeningThePreparedPhotoLetsItsDecodeFinish() async throws {
        let editor = makeEditor(next: "B.ARW")
        open("A.ARW", in: editor)
        try await waitForEvent("prepare B.ARW")
        open("B.ARW", in: editor)
        try await waitForEvent("interactive B.ARW")
        let events = await renderer.events
        let picture = try XCTUnwrap(events.firstIndex(of: "interactive B.ARW"))
        XCTAssertFalse(events[..<picture].contains("cancelled B.ARW"), "The first picture joins the running decode")
    }

    func testTheFirstPictureOfThePreparedPhotoStartsTheOneAfterIt() async throws {
        let editor = makeEditor(next: "B.ARW")
        open("A.ARW", in: editor)
        try await waitForEvent("prepare B.ARW")
        let after = UpcomingPhoto(url: url("C.ARW"), adjustments: .neutral)
        editor.upcomingPhoto = { after }
        open("B.ARW", in: editor)
        try await waitForEvent("prepare C.ARW")
        let events = await renderer.events
        let next = try XCTUnwrap(events.firstIndex { $0.hasPrefix("prepare C.ARW") })
        XCTAssertFalse(events[..<next].contains("high B.ARW"), "It does not wait for the sharp picture")
        try await waitForEvent("cancelled B.ARW")
    }

    func testAPreparedPhotoIsNotReadAgainForTheSharpPicture() async throws {
        await renderer.finishAtOnce()
        let editor = makeEditor(next: "B.ARW")
        open("A.ARW", in: editor)
        try await waitUntil { editor.previewQuality == .high }
        await editor.preparation?.value
        let once = await renderer.count("prepare")
        XCTAssertEqual(once, 1)
        editor.setAdjustment(.exposure, to: 1)
        try await waitForEvent("prepare B.ARW", times: 2)
    }

    func testTheNextPhotoIsNotEvenReadWhenThereIsNoRoom() async throws {
        await renderer.fillCache()
        let editor = makeEditor(next: nil)
        var asked = 0
        editor.upcomingPhoto = {
            asked += 1
            return nil
        }
        open("A.ARW", in: editor)
        try await waitUntil { editor.previewQuality == .high }
        await editor.preparation?.value
        XCTAssertEqual(asked, 0)
    }

    func testReadingTheOriginalStopsThePreparation() async throws {
        let editor = makeEditor(next: "B.ARW")
        open("A.ARW", in: editor)
        try await waitForEvent("prepare B.ARW")
        try await waitUntil { editor.previewQuality == .high && editor.originalRenderTask == nil }
        editor.originalImage = nil
        editor.renderOriginalReference()
        try await waitForEvent("cancelled B.ARW")
    }

    func testOpeningAnotherPhotoStopsThePreparation() async throws {
        let editor = makeEditor(next: "B.ARW")
        open("A.ARW", in: editor)
        try await waitForEvent("prepare B.ARW")
        open("C.ARW", in: editor)
        try await waitForEvent("cancelled B.ARW")
    }

    func testClosingThePhotoStopsThePreparation() async throws {
        let editor = makeEditor(next: "B.ARW")
        open("A.ARW", in: editor)
        try await waitForEvent("prepare B.ARW")
        editor.close()
        try await waitForEvent("cancelled B.ARW")
        XCTAssertNil(editor.preparation)
    }

    private func url(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(name)
    }

    private func makeEditor(next: String?) -> EditorSession {
        let editor = EditorSession()
        editor.attach(dependencies: EditorDependencies(
            previewScheduler: PreviewScheduler(renderer: renderer), previewRenderer: renderer,
            loadAdjustments: { _ in .neutral }, saveAdjustments: { _, _ in }
        ))
        let upcoming = next.map { UpcomingPhoto(url: url($0), adjustments: PhotoAdjustments(temperature: 400)) }
        editor.upcomingPhoto = { upcoming }
        return editor
    }

    private func open(_ name: String, in editor: EditorSession) {
        editor.open(
            photo: PhotoAsset(id: PhotoID(), libraryID: LibraryID(), relativePath: name,
                              fingerprint: .init(fileSize: 1, edgeDigest: name)),
            sourceURL: url(name), adjustments: .neutral, isReadOnly: false
        )
    }

    private func waitForEvent(_ event: String, times: Int = 1, line: UInt = #line) async throws {
        try await waitUntil(line: line) { await self.renderer.count(event) >= times }
    }

    private func waitUntil(line: UInt = #line, _ condition: () async -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while ContinuousClock.now < deadline {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        let events = await renderer.events
        XCTFail("Timed out after \(events)", line: line)
    }
}
