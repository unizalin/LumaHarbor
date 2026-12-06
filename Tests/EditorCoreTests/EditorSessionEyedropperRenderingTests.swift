import CoreGraphics
import Foundation
import XCTest
@testable import EditorCore
import PhotoLibraryCore
import RawProcessingCore

private struct TemperatureColorRenderer: PreviewRendering {
    func render(_ request: PreviewRequest) async throws -> PreviewImage {
        var pixels = [UInt8](repeating: 100, count: 4)
        pixels[0] = request.adjustments.temperature == 0 ? 100 : 220
        pixels[3] = 255
        let context = CGContext(data: &pixels, width: 1, height: 1, bitsPerComponent: 8,
            bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return PreviewImage(cgImage: context.makeImage()!, pixelSize: CGSize(width: 1, height: 1),
            whiteBalanceBaseline: .init(temperatureKelvin: 5500, tint: 0))
    }
}

private struct CoupledWhiteBalanceRenderer: PreviewRendering {
    static let baseline = 3_226.0
    var beforeRender: @Sendable (PreviewRequest) async throws -> Void = { _ in }

    func render(_ request: PreviewRequest) async throws -> PreviewImage {
        try await beforeRender(request)
        let kelvin = Self.baseline + request.adjustments.temperature * 45
        let tint = request.adjustments.tint - 1.0
        let warmth = 0.019 * (1_000_000 / 2_625.0 - 1_000_000 / kelvin)
        let redToBlue = warmth + 0.004 * tint
        func encode(_ linear: Double) -> UInt8 {
            let encoded = (1.055 * pow(linear, 1.0 / 2.4) - 0.055) * 255
            return UInt8(min(max(encoded.rounded(), 0), 255))
        }
        var pixels = [
            encode(0.45 * exp(redToBlue / 2)),
            encode(0.45 * exp(0.27 * warmth - 0.018 * tint)),
            encode(0.45 * exp(-redToBlue / 2)),
            255,
        ]
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(data: &pixels, width: 1, height: 1, bitsPerComponent: 8,
            bytesPerRow: 4, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return PreviewImage(cgImage: context.makeImage()!, pixelSize: CGSize(width: 1, height: 1),
            whiteBalanceBaseline: .init(temperatureKelvin: Self.baseline, tint: 0))
    }
}

@MainActor
final class EditorSessionEyedropperRenderingTests: XCTestCase {
    func testOneEyedropperGestureConvergesWithLargeCoupledWhiteBalanceShift() async throws {
        let renderer = CoupledWhiteBalanceRenderer()
        let editor = EditorSession()
        editor.attach(dependencies: EditorDependencies(
            previewScheduler: PreviewScheduler(renderer: renderer),
            previewRenderer: renderer, loadAdjustments: { _ in .neutral },
            saveAdjustments: { _, _ in }
        ))
        let photo = PhotoAsset(id: PhotoID(), libraryID: LibraryID(), relativePath: "fixture.ARW",
            fingerprint: FileFingerprint(fileSize: 4, edgeDigest: "fixture"), status: .ready)
        let starting = PhotoAdjustments(temperature: 50 / 45.0, tint: -2)
        editor.open(photo: photo, sourceURL: URL(fileURLWithPath: "/tmp/fixture.ARW"),
            adjustments: starting, isReadOnly: false)
        defer { editor.close() }
        guard await waitUntil("settled initial preview", condition: {
            editor.previewImage != nil && !editor.isRendering
        }) else { return }

        func pick() async throws {
            editor.setToolMode(.whiteBalance)
            let image = try XCTUnwrap(editor.previewImage)
            let context = try XCTUnwrap(editor.beginEyedropperSampling(sourceImage: image))
            let rgb = try XCTUnwrap(PixelSampler.sample(at: .zero, in: image))
            editor.previewEyedropper(sample: .init(red: rgb.red, green: rgb.green, blue: rgb.blue),
                context: context)
            editor.finishEyedropper(at: .zero, in: image, context: context)
            _ = await waitUntil("eyedropper commit") { editor.toolMode == .adjust }
        }

        let originalImage = editor.previewImage
        try await pick()
        guard await waitUntil("settled corrected preview", condition: {
            editor.previewImage !== originalImage && !editor.isRendering
        }) else { return }
        let first = editor.adjustments
        XCTAssertEqual(editor.undoCountForTesting, 1)
        XCTAssertEqual(editor.adjustments.temperature * 45 + CoupledWhiteBalanceRenderer.baseline,
            2_625, accuracy: 50)
        XCTAssertEqual(first.tint, 1, accuracy: 1)

        try await pick()
        XCTAssertLessThan(abs(editor.adjustments.temperature - first.temperature) * 45, 50)
        XCTAssertLessThan(abs(editor.adjustments.tint - first.tint), 1)
    }

    func testCancelWhileEyedropperRefinesPreservesTheCommittedEdit() async throws {
        let started = expectation(description: "trial render started")
        let cancelled = expectation(description: "trial render cancelled")
        let renderer = CoupledWhiteBalanceRenderer { request in
            guard request.quality == .high, request.adjustments != .neutral else { return }
            started.fulfill()
            do {
                try await Task.sleep(for: .seconds(3))
            } catch {
                cancelled.fulfill()
                throw error
            }
        }
        let editor = EditorSession()
        editor.attach(dependencies: EditorDependencies(
            previewScheduler: PreviewScheduler(renderer: renderer),
            previewRenderer: renderer, loadAdjustments: { _ in .neutral },
            saveAdjustments: { _, _ in }
        ))
        let photo = PhotoAsset(id: PhotoID(), libraryID: LibraryID(), relativePath: "fixture.ARW",
            fingerprint: FileFingerprint(fileSize: 4, edgeDigest: "fixture"), status: .ready)
        editor.open(photo: photo, sourceURL: URL(fileURLWithPath: "/tmp/fixture.ARW"),
            adjustments: .neutral, isReadOnly: false)
        defer { editor.close() }
        guard await waitUntil("settled initial preview", condition: {
            editor.previewImage != nil && !editor.isRendering
        }) else { return }

        editor.setToolMode(.whiteBalance)
        let image = try XCTUnwrap(editor.previewImage)
        let context = try XCTUnwrap(editor.beginEyedropperSampling(sourceImage: image))
        let rgb = try XCTUnwrap(PixelSampler.sample(at: .zero, in: image))
        editor.previewEyedropper(sample: .init(red: rgb.red, green: rgb.green, blue: rgb.blue),
            context: context)
        editor.finishEyedropper(at: .zero, in: image, context: context)
        await fulfillment(of: [started], timeout: 2)
        editor.setToolMode(.adjust)
        await fulfillment(of: [cancelled], timeout: 2)
        XCTAssertEqual(editor.adjustments, .neutral)
        XCTAssertEqual(editor.undoCountForTesting, 0)
        XCTAssertFalse(editor.hasEyedropperPreview)
    }

    func testHeldEyedropperCommitsAfterItsPreviewReplacesTheDisplayedFrame() async throws {
        let renderer = TemperatureColorRenderer()
        let editor = EditorSession()
        editor.attach(dependencies: EditorDependencies(
            previewScheduler: PreviewScheduler(renderer: renderer),
            previewRenderer: renderer, loadAdjustments: { _ in .neutral },
            saveAdjustments: { _, _ in }
        ))
        let photo = PhotoAsset(id: PhotoID(), libraryID: LibraryID(), relativePath: "fixture.ARW",
            fingerprint: FileFingerprint(fileSize: 4, edgeDigest: "fixture"), status: .ready)
        editor.open(photo: photo, sourceURL: URL(fileURLWithPath: "/tmp/fixture.ARW"),
            adjustments: .neutral, isReadOnly: false)
        defer { editor.close() }
        guard await waitUntil("initial preview", condition: { editor.previewImage != nil }) else { return }
        editor.setToolMode(.whiteBalance)
        let image = try XCTUnwrap(editor.previewImage)
        let context = try XCTUnwrap(editor.beginEyedropperSampling(sourceImage: image))
        editor.previewEyedropper(sample: .init(red: 0.6, green: 0.5, blue: 0.4), context: context)
        guard await waitUntil("eyedropper preview", condition: { self.red(of: editor.displayedImage) == 220 })
        else { return }
        let candidate = editor.displayedAdjustments
        XCTAssertTrue(editor.commitEyedropper(context: context))
        XCTAssertEqual(editor.adjustments, candidate)
        XCTAssertEqual(editor.undoCountForTesting, 1)
    }

    func testNeutralResampleRestoresDisplayedImageAndHistogram() async throws {
        let renderer = TemperatureColorRenderer()
        let editor = EditorSession()
        editor.attach(dependencies: EditorDependencies(
            previewScheduler: PreviewScheduler(renderer: renderer),
            previewRenderer: renderer, loadAdjustments: { _ in .neutral },
            saveAdjustments: { _, _ in }
        ))
        let photo = PhotoAsset(id: PhotoID(), libraryID: LibraryID(), relativePath: "fixture.ARW",
            fingerprint: FileFingerprint(fileSize: 4, edgeDigest: "fixture"), status: .ready)
        editor.open(photo: photo, sourceURL: URL(fileURLWithPath: "/tmp/fixture.ARW"),
            adjustments: .neutral, isReadOnly: false)
        let initialReady = await waitUntil("initial preview and histogram") {
            editor.previewImage != nil && editor.histogram != nil
        }
        XCTAssertTrue(initialReady)
        let image = try XCTUnwrap(editor.previewImage)
        let baselineHistogram = try XCTUnwrap(editor.histogram)
        let baselineRed = try XCTUnwrap(red(of: image))
        XCTAssertEqual(baselineRed, 100)
        let samplingContext = try XCTUnwrap(editor.beginEyedropperSampling(sourceImage: image))
        editor.previewEyedropper(
            sample: .init(red: 0.6, green: 0.5, blue: 0.4), context: samplingContext
        )
        let warmReady = await waitUntil("warm eyedropper preview") {
            self.red(of: editor.displayedImage) == 220 && editor.histogram != baselineHistogram
        }
        XCTAssertTrue(warmReady)
        XCTAssertEqual(red(of: editor.displayedImage), 220)
        let warmHistogram = try XCTUnwrap(editor.histogram)
        XCTAssertNotEqual(warmHistogram, baselineHistogram)
        let neutralContext = try XCTUnwrap(editor.beginEyedropperForTesting())
        editor.previewEyedropper(
            sample: .init(red: 0.5, green: 0.5, blue: 0.5), context: neutralContext
        )
        let neutralReady = await waitUntil("neutral restored preview") {
            self.red(of: editor.displayedImage) == 100 && editor.histogram == baselineHistogram
        }
        XCTAssertTrue(neutralReady)
        XCTAssertEqual(red(of: editor.displayedImage), 100)
        let restoredHistogram = try XCTUnwrap(editor.histogram)
        XCTAssertEqual(restoredHistogram.red, baselineHistogram.red)
        XCTAssertEqual(restoredHistogram.green, baselineHistogram.green)
        XCTAssertEqual(restoredHistogram.blue, baselineHistogram.blue)
        XCTAssertNotEqual(warmHistogram, restoredHistogram)
        XCTAssertEqual(editor.displayedAdjustments, editor.adjustments)
        XCTAssertFalse(editor.canUndo)
        XCTAssertNotNil(image)
        editor.close()
    }

    private func waitUntil(
        _ description: String,
        timeout: TimeInterval = 2,
        condition: @escaping () -> Bool
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
        if !condition() {
            XCTFail("Timed out waiting for \(description)")
            return false
        }
        return true
    }

    private func red(of image: CGImage?) -> UInt8? {
        guard let data = image?.dataProvider?.data,
              let pointer = CFDataGetBytePtr(data) else { return nil }
        return pointer[0]
    }
}
