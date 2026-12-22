import Foundation
import RawProcessingCore
import XCTest
@testable import PhotoLibraryCore

/// B202 probe for the production thumbnail path: a cold RAW thumbnail, the
/// real disk-cache hit, and two callers waiting on one in-flight render.
final class B202ThumbnailTests: XCTestCase {
    func testB202ColdThumbnailCacheHitAndWaiters() async throws {
        guard let raw = ProcessInfo.processInfo.environment["LH_B2_DNG"], !raw.isEmpty else {
            throw XCTSkip("LH_B2_DNG is not set")
        }
        let sourceURL = URL(fileURLWithPath: raw)
        guard FileManager.default.fileExists(atPath: sourceURL.path) else {
            throw XCTSkip("LH_B2_DNG does not name a readable file")
        }

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("lh031-b16-B", isDirectory: true)
        let cacheURL = root.appendingPathComponent("thumbnail-cache-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: cacheURL, withIntermediateDirectories: true)
        let cache = try DiskCache(directoryURL: cacheURL, byteBudget: 16 * 1024 * 1024)
        let provider = ThumbnailProvider(
            cache: cache, decoder: CoreImageRawDecoder(), renderService: ImageRenderService(), pixelDimension: 512
        )
        let photoID = PhotoID()

        let coldStart = ContinuousClock.now
        let first = Task { try await provider.thumbnailData(for: photoID, sourceURL: sourceURL) }
        try await waitUntil { await provider.inFlightCount == 1 }
        let second = Task { try await provider.thumbnailData(for: photoID, sourceURL: sourceURL) }
        try await waitUntil { await provider.waiterCount(for: photoID) >= 2 }
        let firstData = try await first.value
        let secondData = try await second.value
        let coldMs = milliseconds(coldStart.duration(to: .now))
        let diagnosticsAfterCold = await provider.diagnostics

        let warmStart = ContinuousClock.now
        let cached = try await provider.thumbnailData(for: photoID, sourceURL: sourceURL, isOnline: false)
        let warmMs = milliseconds(warmStart.duration(to: .now))
        let diagnosticsAfterHit = await provider.diagnostics

        XCTAssertFalse(firstData.isEmpty)
        XCTAssertEqual(firstData, secondData)
        XCTAssertEqual(cached, firstData)
        XCTAssertEqual(diagnosticsAfterCold.decodes, 1)
        XCTAssertGreaterThanOrEqual(diagnosticsAfterHit.cacheHits, 1)
        print("B202 coldMs=\(format(coldMs)) warmHitMs=\(format(warmMs)) bytes=\(firstData.count) decodes=\(diagnosticsAfterCold.decodes) cacheHits=\(diagnosticsAfterHit.cacheHits) waiters=2")
    }

    private func waitUntil(_ predicate: @escaping @Sendable () async -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while !(await predicate()) {
            guard ContinuousClock.now < deadline else { throw ProbeError.timedOut }
            try await Task.sleep(for: .milliseconds(2))
        }
    }

    private func milliseconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1_000
            + Double(duration.components.attoseconds) / 1_000_000_000_000_000
    }

    private func format(_ value: Double) -> String { String(format: "%.2f", value) }

    private enum ProbeError: Error { case timedOut }
}
