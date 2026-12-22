import Combine
import Foundation
import PhotoLibraryCore
@testable import RawProcessingCore
import XCTest
@testable import EditorCore

/// B202 probe: real DNG decode/render and the main-actor heartbeat while an
/// exposure slider emits continuous edits. This is a measurement probe, not a
/// performance assertion; a heartbeat over 100 ms stops that pass.
@MainActor
final class B202ProbeTests: XCTestCase {
    func testB202ExposureScheduleAndHeartbeat() async throws {
        guard let raw = ProcessInfo.processInfo.environment["LH_B2_DNG"], !raw.isEmpty else {
            throw XCTSkip("LH_B2_DNG is not set")
        }
        let sourceURL = URL(fileURLWithPath: raw)
        guard FileManager.default.fileExists(atPath: sourceURL.path) else {
            throw XCTSkip("LH_B2_DNG does not name a readable file")
        }

        // Keep any probe-owned state isolated. The directory is intentionally
        // retained for the caller's external backup/recovery script.
        let probeDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("lh031-b16-B", isDirectory: true)
        try FileManager.default.createDirectory(at: probeDirectory, withIntermediateDirectories: true)

        let timings = TimingBox()
        let renderer = CoreImagePreviewRenderer(decoder: CoreImageRawDecoder(), stageTimingObserver: { value in
            timings.append(value)
        })
        let scheduler = PreviewScheduler(renderer: renderer)
        let editor = EditorSession()
        editor.attach(dependencies: EditorDependencies(
            previewScheduler: scheduler,
            previewRenderer: renderer,
            loadAdjustments: { _ in .neutral },
            saveAdjustments: { _, _ in }
        ))
        defer { editor.close() }

        let photo = PhotoAsset(
            id: PhotoID(), libraryID: LibraryID(), relativePath: sourceURL.lastPathComponent,
            fingerprint: FileFingerprint(fileSize: 0, edgeDigest: "B202"), status: .ready
        )
        editor.open(photo: photo, sourceURL: sourceURL, adjustments: .neutral, isReadOnly: false)
        try await waitUntil { editor.previewImage != nil && editor.previewQuality == .high }

        let openingSummary = timings.snapshot()
        editor.beginAdjustmentGesture()
        let cold = try await measureExposurePass(editor: editor)
        let settleStart = ContinuousClock.now
        editor.commitContinuousEdit()
        editor.endAdjustmentGesture()
        try await waitUntil {
            guard editor.previewImage != nil, editor.previewQuality == .high,
                  let frame = editor.displayedFrameContext else { return false }
            return frame.request.adjustments.exposure == editor.adjustments.exposure
        }
        let settleToHighMs = Self.milliseconds(settleStart.duration(to: .now))

        let totalSummary = timings.snapshot()
        let dragSummary = totalSummary.subtracting(openingSummary)
        print("B202 dragFrames=\(cold.frames) dragMaxHeartbeatMs=\(format(cold.maxHeartbeatMs)) dragStopped=\(cold.stopped) dragFirstReadyMs=\(format(cold.firstReadyMs)) dragLastReadyMs=\(format(cold.lastReadyMs)) settleToHighMs=\(format(settleToHighMs)) finalExposure=\(format(editor.adjustments.exposure)) frameExposure=\(format(editor.displayedFrameContext?.request.adjustments.exposure ?? .nan)) quality=high")
        print("B202 openingMaterializedMs=\(format(openingSummary.totalMs)) openingRawDecodeMs=\(format(openingSummary.rawDecodeMs)) openingCIRenderMs=\(format(openingSummary.ciRenderMs))")
        print("B202 dragMaterializedMs=\(format(dragSummary.totalMs)) dragRawDecodeMs=\(format(dragSummary.rawDecodeMs)) dragCIRenderMs=\(format(dragSummary.ciRenderMs))")
    }

    private func measureExposurePass(editor: EditorSession) async throws -> PassResult {
        let started = ContinuousClock.now
        var lastHeartbeat = started
        var maxHeartbeatMs = 0.0
        var stopped = false
        var frameTimes: [Double] = []
        let observation = editor.renderState.$previewImage.dropFirst().sink { image in
            guard image != nil else { return }
            frameTimes.append(Self.milliseconds(started.duration(to: .now)))
        }
        defer { observation.cancel() }
        let heartbeat = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(5))
                let now = ContinuousClock.now
                let gap = Self.milliseconds(lastHeartbeat.duration(to: now))
                lastHeartbeat = now
                maxHeartbeatMs = max(maxHeartbeatMs, gap)
                if gap > 100 { stopped = true; return }
            }
        }
        defer { heartbeat.cancel() }

        for tick in 0..<30 {
            if stopped { break }
            editor.previewContinuousEdit { $0.exposure = Double(tick + 1) / 30.0 }
            try await Task.sleep(for: .milliseconds(16))
        }
        heartbeat.cancel()
        await heartbeat.value
        guard !frameTimes.isEmpty else { throw ProbeError.noFrames }
        return PassResult(
            frames: frameTimes.count, maxHeartbeatMs: maxHeartbeatMs, stopped: stopped,
            firstReadyMs: frameTimes.first ?? 0, lastReadyMs: frameTimes.last ?? 0
        )
    }

    private func waitUntil(_ predicate: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while !predicate() {
            guard ContinuousClock.now < deadline else { throw ProbeError.timedOut }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private static func milliseconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1_000
            + Double(duration.components.attoseconds) / 1_000_000_000_000_000
    }

    private func format(_ value: Double) -> String { String(format: "%.2f", value) }

    private struct PassResult {
        let frames: Int
        let maxHeartbeatMs: Double
        let stopped: Bool
        let firstReadyMs: Double
        let lastReadyMs: Double
    }

    private enum ProbeError: Error { case timedOut, noFrames }
}

private final class TimingBox: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [PreviewStageTimings] = []

    func append(_ value: PreviewStageTimings) {
        lock.lock(); defer { lock.unlock() }
        values.append(value)
    }

    func snapshot() -> TimingSummary {
        lock.lock(); defer { lock.unlock() }
        let raw = values.reduce(0) { $0 + $1.rawDecode }
        let render = values.reduce(0) { $0 + $1.finalMakeCGImage + $1.globalAdjustmentGraph }
        let total = values.reduce(0) { $0 + $1.totalMaterialized }
        return TimingSummary(
            count: values.count, rawDecodeMs: raw * 1_000,
            ciRenderMs: render * 1_000, totalMs: total * 1_000
        )
    }
}

private struct TimingSummary {
    let count: Int
    let rawDecodeMs: Double
    let ciRenderMs: Double
    let totalMs: Double

    func subtracting(_ other: TimingSummary) -> TimingSummary {
        TimingSummary(
            count: max(0, count - other.count),
            rawDecodeMs: max(0, rawDecodeMs - other.rawDecodeMs),
            ciRenderMs: max(0, ciRenderMs - other.ciRenderMs),
            totalMs: max(0, totalMs - other.totalMs)
        )
    }
}
