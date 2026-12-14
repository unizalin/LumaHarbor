import CoreImage
import PhotoLibraryCore
import RawProcessingCore
import XCTest
@testable import EditorCore

@MainActor
final class EditorSessionSkyMaskTests: XCTestCase {
    func testEditingRendersWhileSkyDetectionRunsAndPhotoChangeCancelsIt() async throws {
        let sourceStarted = expectation(description: "sky source received the opening decode")
        let sourceCancelled = expectation(description: "old photo detection was cancelled")
        let source = SlowSkySource(started: sourceStarted, cancelled: sourceCancelled)
        let renderer = CoreImagePreviewRenderer(
            decoder: SkyPreviewDecoder(), skyMaskStore: SkyMaskStore(cacheDirectory: nil, sources: [source])
        )
        let editor = EditorSession()
        editor.attach(dependencies: EditorDependencies(
            previewScheduler: PreviewScheduler(renderer: renderer), previewRenderer: renderer,
            loadAdjustments: { _ in .neutral }, saveAdjustments: { _, _ in }
        ))
        defer { editor.close() }

        func open(_ name: String, adjustments: PhotoAdjustments) {
            editor.open(
                photo: PhotoAsset(id: PhotoID(), libraryID: LibraryID(), relativePath: name,
                    fingerprint: FileFingerprint(fileSize: 4, edgeDigest: name), status: .ready),
                sourceURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + name),
                adjustments: adjustments, isReadOnly: false
            )
        }
        open("first.ARW", adjustments: PhotoAdjustments(localAdjustments: [LocalAdjustment(kind: .sky)]))
        await fulfillment(of: [sourceStarted], timeout: 5)
        let firstFrame = try XCTUnwrap(editor.previewImage)
        editor.beginAdjustmentGesture()
        editor.previewContinuousEdit { $0.exposure = 1 }
        let deadline = ContinuousClock.now + .seconds(4)
        while editor.previewImage === firstFrame, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertFalse(editor.previewImage === firstFrame)
        XCTAssertNil(editor.skyMaskAvailability)

        open("second.ARW", adjustments: .neutral)
        await fulfillment(of: [sourceCancelled], timeout: 5)
        XCTAssertNil(editor.skyMaskAvailability)
    }
}

private struct SlowSkySource: SkyMaskSource {
    let identifier = "slow-sky-test"
    let started: XCTestExpectation
    let cancelled: XCTestExpectation

    func coarseSkyMask(for request: SkyMaskSourceRequest) async throws -> SkyCoarseMask? {
        XCTAssertNotNil(request.preview)
        XCTAssertFalse(Thread.isMainThread)
        started.fulfill()
        do {
            try await Task.sleep(for: .seconds(30))
        } catch is CancellationError {
            cancelled.fulfill()
            throw CancellationError()
        }
        return nil
    }
}

private struct SkyPreviewDecoder: RawDecoding {
    let identifier = DecoderIdentifier(kind: "sky-preview-test", version: "1")

    func supportsFile(at url: URL) -> Bool { true }
    func readMetadata(at url: URL) throws -> RawMetadata { RawMetadata() }

    func decode(_ request: RawDecodeRequest) throws -> DecodedRawImage {
        let image = CIImage(color: CIColor(red: 0.2, green: 0.3, blue: 0.4))
            .cropped(to: CGRect(x: 0, y: 0, width: 192, height: 128))
        return DecodedRawImage(
            image: image, nativePixelSize: image.extent.size, decodedPixelSize: image.extent.size,
            baselineTemperature: 5_500, baselineTint: 0, metadata: RawMetadata()
        )
    }
}
