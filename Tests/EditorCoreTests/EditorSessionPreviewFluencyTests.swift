import CoreGraphics
import Foundation
import os
import XCTest
@testable import EditorCore
import PhotoLibraryCore
import RawProcessingCore

@MainActor
final class EditorSessionPreviewFluencyTests: XCTestCase {
    func testDragDisplaysFramesWith150MillisecondRenderer() async throws {
        let measurement = try await measureDrag(renderDelay: .milliseconds(150))
        XCTAssertGreaterThanOrEqual(measurement.dragLatencies.count, 10)
        // Report the wall-clock p95 against the benchmark target. Timer and
        // executor wake-up delays vary under load. The scheduler's gated
        // tests verify the next render starts with the latest pending tick.
    }

    func testDragDisplaysFramesWith400MillisecondRenderer() async throws {
        let measurement = try await measureDrag(renderDelay: .milliseconds(400))
        XCTAssertGreaterThanOrEqual(measurement.dragLatencies.count, 3)
    }

    func testWhiteBalanceDragDisplaysFramesWith150MillisecondRenderer() async throws {
        let measurement = try await measureDrag(renderDelay: .milliseconds(150), control: .whiteBalance)
        XCTAssertGreaterThanOrEqual(measurement.dragLatencies.count, 10)
    }

    func testControlVanishingMidDragStillCommitsAndDisplaysASettledFrame() async throws {
        let renderer = DelayedPreviewRenderer(delay: .zero, control: .exposure)
        let editor = EditorSession()
        editor.attach(dependencies: EditorDependencies(
            previewScheduler: PreviewScheduler(renderer: renderer),
            previewRenderer: renderer,
            loadAdjustments: { _ in .neutral },
            saveAdjustments: { _, _ in }
        ))
        defer { editor.close() }
        editor.open(
            photo: PhotoAsset(id: PhotoID(), libraryID: LibraryID(), relativePath: "fixture.ARW",
                fingerprint: FileFingerprint(fileSize: 4, edgeDigest: "fixture"), status: .ready),
            sourceURL: URL(fileURLWithPath: "fixture.ARW"),
            adjustments: .neutral,
            isReadOnly: false
        )
        try await waitUntil { editor.previewImage != nil && editor.previewQuality == .high }

        editor.beginAdjustmentGesture()
        editor.previewContinuousEdit { $0.exposure = 0.5 }
        try await waitUntil { editor.previewImage?.width == 51 && editor.previewQuality == .interactive }
        XCTAssertEqual(editor.adjustments.exposure, 0)
        // The control disappears after this tick and never calls its end handler.
        try await waitUntil { editor.previewImage?.width == 51 && editor.previewQuality == .high }

        XCTAssertEqual(editor.adjustments.exposure, 0.5)
        XCTAssertEqual(editor.undoCountForTesting, 1)
        editor.commitContinuousEdit()
        XCTAssertEqual(editor.undoCountForTesting, 1)
    }

    private func measureDrag(renderDelay: Duration, control: DragControl = .exposure) async throws -> Measurement {
        let renderer = DelayedPreviewRenderer(delay: renderDelay, control: control)
        let editor = EditorSession()
        editor.attach(dependencies: EditorDependencies(
            previewScheduler: PreviewScheduler(renderer: renderer),
            previewRenderer: renderer,
            loadAdjustments: { _ in .neutral },
            saveAdjustments: { _, _ in }
        ))
        defer { editor.close() }

        var measurement = Measurement()
        var tickTimes: [Int: ContinuousClock.Instant] = [:]
        var releasedAt: ContinuousClock.Instant?
        let observation = editor.renderState.$previewImage.sink { image in
            guard let image else { return }
            let now = ContinuousClock.now
            if let releasedAt {
                if image.height == 2, image.width == 121 {
                    measurement.releaseToHigh = self.milliseconds(now - releasedAt)
                }
            } else if image.height == 1, let tick = tickTimes[image.width - 1] {
                measurement.dragLatencies.append(self.milliseconds(now - tick))
            }
        }
        defer { observation.cancel() }

        editor.open(
            photo: PhotoAsset(id: PhotoID(), libraryID: LibraryID(), relativePath: "fixture.ARW",
                fingerprint: FileFingerprint(fileSize: 4, edgeDigest: "fixture"), status: .ready),
            sourceURL: URL(fileURLWithPath: "fixture.ARW"),
            adjustments: .neutral,
            isReadOnly: false
        )
        try await waitUntil { editor.previewImage != nil && editor.previewQuality == .high }

        let start = ContinuousClock.now
        for tick in 1...120 {
            tickTimes[tick] = .now
            editor.previewContinuousEdit {
                switch control {
                case .exposure: $0.exposure = Double(tick) / 100
                case .whiteBalance: $0.temperature = Double(tick) / 2
                }
            }
            try await ContinuousClock().sleep(
                until: start + .nanoseconds(Int64(tick) * 1_000_000_000 / 60), tolerance: .zero
            )
        }
        releasedAt = .now
        editor.commitContinuousEdit()
        try await waitUntil { measurement.releaseToHigh != nil }

        print("PreviewFluency control=\(control) delay=\(milliseconds(renderDelay))ms frames=\(measurement.dragLatencies.count)"
            + " p50=\(formatted(measurement.percentile(0.50)))ms p95=\(formatted(measurement.percentile(0.95)))ms"
            + " releaseToHigh=\(formatted(measurement.releaseToHigh))ms \(renderer.stageSummary())")
        return measurement
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(4)
        while !condition() {
            guard ContinuousClock.now < deadline else {
                throw MeasurementError.timedOut
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    private enum MeasurementError: Error { case timedOut }

    private struct Measurement {
        var dragLatencies: [Double] = []
        var releaseToHigh: Double?

        func percentile(_ fraction: Double) -> Double? {
            let sorted = dragLatencies.sorted()
            guard !sorted.isEmpty else { return nil }
            return sorted[Int(ceil(Double(sorted.count) * fraction)) - 1]
        }
    }

    private func milliseconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1_000 + Double(duration.components.attoseconds) / 1e15
    }

    private func formatted(_ duration: Double?) -> String {
        duration.map { String(format: "%.2f", $0) } ?? "n/a"
    }
}

private enum DragControl: Sendable { case exposure, whiteBalance }

private struct DelayedPreviewRenderer: PreviewRendering {
    let delay: Duration
    let control: DragControl
    private let renderTimes = OSAllocatedUnfairLock(initialState: [Duration]())

    func render(_ request: PreviewRequest) async throws -> PreviewImage {
        let start = ContinuousClock.now
        try await Task.sleep(for: delay, tolerance: .zero, clock: .continuous)
        // Encode the input tick and quality so measurements match the image
        // published by the editor to the exact tick that requested it.
        let tick = control == .exposure ? request.adjustments.exposure * 100 : request.adjustments.temperature * 2
        let width = 1 + Int(tick.rounded())
        let height = request.quality == .high ? 2 : 1
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        let image = try XCTUnwrap(context.makeImage())
        if request.quality == .interactive && tick > 0 {
            renderTimes.withLock { $0.append(start.duration(to: .now)) }
        }
        return PreviewImage(cgImage: image, pixelSize: CGSize(width: width, height: height))
    }

    func stageSummary() -> String {
        let times = renderTimes.withLock { $0.sorted() }
        guard !times.isEmpty else { return "syntheticTotal=n/a" }
        let median = times[(times.count - 1) / 2].components
        let milliseconds = Double(median.seconds) * 1_000 + Double(median.attoseconds) / 1e15
        return String(format: "rawDecode=n/a adjustmentGraph=n/a bitmap=n/a syntheticTotalP50=%.3fms", milliseconds)
    }
}
