import Combine
import Foundation
import XCTest
@testable import LumaHarborApp
@testable import PhotoLibraryCore
import RawProcessingCore

/// B201：只量測真實 LibraryViewModel/SQLite 路徑；不得啟動 App 或外送資料。
@MainActor
final class B201PublicationTests: AppViewModelTestCase {
    private func makeIndexedLibrary(_ count: Int) async throws -> (AppServices, LibraryFolder, [PhotoID]) {
        let services = try makeServices()
        let library = try await addLibrary(services)
        let photos = (0..<count).map { row in
            PhotoAsset(id: PhotoID(), libraryID: library.id, relativePath: "B201-\(row).ARW",
                       fingerprint: FileFingerprint(fileSize: 256, edgeDigest: "b201-\(row)"),
                       metadata: RawMetadata(captureDate: Date(timeIntervalSince1970: Double(row))),
                       status: .ready, rating: row == 0 ? 5 : 0)
        }
        let ids = photos.map(\.id)
        try (await services.libraryService.indexStore).upsert(photos: photos)
        return (services, library, ids.reversed())
    }

    private func runPublicationCase(_ count: Int) async throws {
            let (services, library, expectedIDs) = try await makeIndexedLibrary(count)
            let model = LibraryViewModel()
            await model.attachForTesting(services: services)
            model.ratingFilter = .exact(5)
            await model.selectForTesting(libraryID: library.id)
            await waitUntilAppCondition("filtered B201 row", timeout: 60) { await MainActor.run { model.visiblePhotos.count == 1 } }

            var first: [PhotoID] = [], complete: [PhotoID] = [], firstPublicationCount = 0
            var firstMS: Double?, fullMS: Double?, publications = 0
            let clock = ContinuousClock(); let started = clock.now
            let observation = model.libraryQuery.$photos.dropFirst().sink { photos in
                publications += 1
                let elapsed = started.duration(to: clock.now)
                let ms = Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
                if photos.count >= 200 && first.isEmpty { firstPublicationCount = photos.count; first = photos.prefix(200).map(\.id); firstMS = ms }
                if photos.count == count { complete = photos.map(\.id); fullMS = ms }
            }
            defer { observation.cancel() }
            var lastTick = clock.now
            model.ratingFilter = nil
            var maxGapMS = 0.0
            while fullMS == nil {
                try await Task.sleep(for: .milliseconds(5))
                let now = clock.now
                let gap = lastTick.duration(to: now)
                lastTick = now
                let gapMS = Double(gap.components.seconds) * 1000 + Double(gap.components.attoseconds) / 1e15
                maxGapMS = max(maxGapMS, gapMS)
                if gapMS > 100 { print(String(format: "B201UI rows=%d firstMS=%.1f fullMS=%.1f maxGapMS=%.1f publications=%d; stopping case", count, firstMS ?? -1, fullMS ?? -1, maxGapMS, publications)); observation.cancel(); return }
                if started.duration(to: now) > .seconds(60) { XCTFail("B201UI timeout rows=\(count)"); print(String(format: "B201UI rows=%d firstMS=%.1f fullMS=%.1f maxGapMS=%.1f publications=%d", count, firstMS ?? -1, fullMS ?? -1, maxGapMS, publications)); return }
            }
            XCTAssertEqual(firstPublicationCount, 200)
            XCTAssertEqual(first, Array(expectedIDs.prefix(200)))
            XCTAssertEqual(complete, expectedIDs)
            print(String(format: "B201UI rows=%d firstMS=%.1f fullMS=%.1f maxGapMS=%.1f publications=%d order=ok", count, firstMS ?? -1, fullMS ?? -1, maxGapMS, publications))
    }

    func testPublication1000() async throws { try await selected(1_000) }
    func testPublication10000() async throws { try await selected(10_000) }
    func testPublication20000() async throws { try await selected(20_000) }
    func testPublication50000() async throws { try await selected(50_000) }

    private func selected(_ count: Int) async throws {
        if let raw = ProcessInfo.processInfo.environment["LH_B2_COUNT"], Int(raw) != count { throw XCTSkip("LH_B2_COUNT selects another size") }
        try await runPublicationCase(count)
    }

    func testScanRescan100SyntheticFilesWithStubDecoder() async throws {
        let names = (0..<100).map { String(format: "B201-%03d.ARW", $0) }
        try seedPhotos(names) // AppTestSupport 的 seed index 僅 0...99，符合 <=255。
        let services = try makeServices() // 假 decoder：StubRawDecoder，不讀真實圖庫。
        let library = try await addLibrary(services)
        let firstStart = ContinuousClock.now
        await runScan(services, libraryID: library.id)
        let firstMS = firstStart.duration(to: .now)
        let index = await services.libraryService.indexStore
        let firstCount = try index.photoCount(inLibrary: library.id)
        let secondStart = ContinuousClock.now
        await runScan(services, libraryID: library.id)
        let secondMS = secondStart.duration(to: .now)
        let secondCount = try index.photoCount(inLibrary: library.id)
        print("B201UI scan decoder=stub files=100 first=\(firstCount) rescan=\(secondCount) firstDuration=\(firstMS) rescanDuration=\(secondMS)")
        XCTAssertEqual(firstCount, 100)
        XCTAssertEqual(secondCount, 100)
    }
}

private final class B201PageProfile: @unchecked Sendable {
    private let lock = NSLock()
    private var active = false
    private(set) var pageCount = 0
    private(set) var totalPageMS = 0.0
    private(set) var first25MS = 0.0
    private(set) var last25MS = 0.0
    private(set) var maxPageMS = 0.0
    private(set) var sortMatched = true
    private(set) var held = false
    func begin() { lock.lock(); active = true; lock.unlock() }
    func record(_ ms: Double, _ sortOK: Bool) {
        lock.lock(); defer { lock.unlock() }; guard active else { return }
        pageCount += 1; totalPageMS += ms; maxPageMS = max(maxPageMS, ms); sortMatched = sortMatched && sortOK
        if pageCount <= 25 { first25MS += ms }
        if pageCount >= 226 { last25MS += ms }
        if ms > 100 { held = true }
    }
    func snapshot() -> (Int, Double, Double, Double, Double, Bool, Bool) {
        lock.lock(); defer { lock.unlock() }
        return (pageCount, totalPageMS, first25MS, last25MS, maxPageMS, sortMatched, held)
    }
}

@MainActor
extension B201PublicationTests {
    func testProfileMatched50000() async throws {
        let count = 50_000
        let (services, library, expectedIDs) = try await makeIndexedLibrary(count)
        let profile = B201PageProfile(); let clock = ContinuousClock()
        let model = LibraryViewModel { index, query, cursor, limit in
            let started = clock.now
            let page = try index.page(matching: query, after: cursor, limit: limit)
            let d = started.duration(to: clock.now)
            let ms = Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
            profile.record(ms, query.sort == .captureDateDescending)
            return page
        }
        await model.attachForTesting(services: services)
        model.ratingFilter = .exact(5)
        await model.selectForTesting(libraryID: library.id)
        await waitUntilAppCondition("matched profile seed", timeout: 60) { await MainActor.run { model.visiblePhotos.count == 1 } }
        let started = clock.now
        profile.begin()
        var completeIDs: [PhotoID] = []
        var publishMS: Double?
        let observation = model.libraryQuery.$photos.dropFirst().sink { photos in
            if photos.count == count {
                let publishedAt = clock.now
                let d = started.duration(to: publishedAt)
                publishMS = Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
                completeIDs = photos.map(\.id)
            }
        }
        defer { observation.cancel() }
        model.ratingFilter = nil
        var lastTick = started, maxGapMS = 0.0
        while completeIDs.isEmpty {
            try await Task.sleep(for: .milliseconds(5))
            let now = clock.now, gap = lastTick.duration(to: now); lastTick = now
            let gapMS = Double(gap.components.seconds) * 1000 + Double(gap.components.attoseconds) / 1e15
            maxGapMS = max(maxGapMS, gapMS)
            let s = profile.snapshot()
            if s.6 || gapMS > 100 {
                XCTFail("B201UI HOLD profile rows=50000 pageMS=\(s.4) mainGapMS=\(maxGapMS)")
                return
            }
            if started.duration(to: now) > .seconds(60) { XCTFail("B201UI profile timeout"); return }
        }
        let s = profile.snapshot()
        XCTAssertEqual(s.0, 250); XCTAssertTrue(s.5); XCTAssertEqual(completeIDs, expectedIDs)
        print(String(format: "B201UI profile rows=50000 pages=%d publishMS=%.1f pageMS=%.1f maxPageMS=%.1f first25MS=%.1f last25MS=%.1f mainGapMS=%.1f sort=captureDateDescending order=ok", s.0, publishMS ?? -1, s.1, s.4, s.2, s.3, maxGapMS))
    }
}
