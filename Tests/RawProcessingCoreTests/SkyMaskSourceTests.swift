import CoreGraphics
import CoreImage
import CoreVideo
import ImageIO
import os
import UniformTypeIdentifiers
import XCTest
@testable import RawProcessingCore

/// W2-1: reading the embedded sky matte (Image I/O auxiliary data) and the
/// app-cache rules of D-018 item 3: cache the coarse mask, rebuild it when the
/// cache is gone, never write it next to the photo.
final class SkyMaskSourceTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SkyMaskSourceTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: - Orientation

    func testOrientationMapsTopLeftPixelForEveryEXIFValue() {
        // 3×2 grid, values are 1-based positions:
        // 1 2 3
        // 4 5 6
        let mask = SkyCoarseMask(width: 3, height: 2, pixels: [1, 2, 3, 4, 5, 6])
        let expectations: [UInt32: (Int, Int, [UInt8])] = [
            1: (3, 2, [1, 2, 3, 4, 5, 6]),
            2: (3, 2, [3, 2, 1, 6, 5, 4]),
            3: (3, 2, [6, 5, 4, 3, 2, 1]),
            4: (3, 2, [4, 5, 6, 1, 2, 3]),
            5: (2, 3, [1, 4, 2, 5, 3, 6]),
            6: (2, 3, [4, 1, 5, 2, 6, 3]),
            7: (2, 3, [6, 3, 5, 2, 4, 1]),
            8: (2, 3, [3, 6, 2, 5, 1, 4])
        ]
        for (orientation, expected) in expectations {
            let oriented = mask.oriented(exifOrientation: orientation)
            XCTAssertEqual(oriented.width, expected.0, "orientation \(orientation)")
            XCTAssertEqual(oriented.height, expected.1, "orientation \(orientation)")
            XCTAssertEqual(oriented.pixels, expected.2, "orientation \(orientation)")
        }
        XCTAssertEqual(mask.oriented(exifOrientation: 0), mask, "unknown values keep the mask")
    }

    func testHasSkyUsesPresenceThreshold() {
        XCTAssertFalse(SkyCoarseMask(width: 2, height: 1, pixels: [0, 20]).hasSky)
        XCTAssertTrue(SkyCoarseMask(width: 2, height: 1, pixels: [0, 200]).hasSky)
        XCTAssertNil(SkyCoarseMask(validatingWidth: 2, height: 2, pixels: [0, 1, 2]))
        XCTAssertNil(SkyCoarseMask(validatingWidth: 0, height: 1, pixels: []))
    }

    func testCoarseMaskValueReturnsZeroOutsideItsBounds() {
        let mask = SkyCoarseMask(width: 2, height: 2, pixels: [11, 22, 33, 44])

        XCTAssertEqual(mask.value(x: 1, y: 1), 44)
        XCTAssertEqual(mask.value(x: 2, y: 0), 0, "x past the edge must not alias the next row")
        XCTAssertEqual(mask.value(x: -1, y: 1), 0, "negative x must not alias the previous row")
        XCTAssertEqual(mask.value(x: -1, y: 2), 0)
        XCTAssertEqual(mask.value(x: 2, y: -1), 0)
    }

    // MARK: - Embedded matte

    func testReadsEmbeddedSkyMatteFromHEICAndAppliesOrientation() throws {
        let url = directory.appendingPathComponent("sky.heic")
        // Stored orientation: top half of the stored matte is sky. EXIF 6
        // turns the stored top edge into the displayed right edge.
        try writeHEIC(to: url, orientation: 6, matte: halfSkyMatte(width: 16, height: 12))

        let mask = try XCTUnwrap(EmbeddedSkyMatteSource.read(contentsOf: url))

        XCTAssertEqual(mask.width, 12)
        XCTAssertEqual(mask.height, 16)
        XCTAssertGreaterThan(mask.value(x: 11, y: 0), 200, "displayed right edge is sky")
        XCTAssertLessThan(mask.value(x: 0, y: 15), 50, "displayed left edge is not sky")
        XCTAssertTrue(mask.hasSky)
    }

    func testReadsEmbeddedMatteWithoutOrientation() throws {
        let url = directory.appendingPathComponent("upright.heic")
        try writeHEIC(to: url, orientation: nil, matte: halfSkyMatte(width: 16, height: 12))

        let mask = try XCTUnwrap(EmbeddedSkyMatteSource.read(contentsOf: url))
        XCTAssertEqual(mask.width, 16)
        XCTAssertEqual(mask.height, 12)
        XCTAssertGreaterThan(mask.value(x: 3, y: 0), 200)
        XCTAssertLessThan(mask.value(x: 3, y: 11), 50)
    }

    func testReadsEmbeddedMatteWithPaddedRows() throws {
        let url = directory.appendingPathComponent("padded.heic")
        let matte = halfSkyMatte(width: 13, height: 11)
        try writeHEIC(to: url, orientation: nil, matte: matte, matteBytesPerRow: 16)

        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let info = try XCTUnwrap(CGImageSourceCopyAuxiliaryDataInfoAtIndex(
            source, CGImageSourceGetPrimaryImageIndex(source), kCGImageAuxiliaryDataTypeSemanticSegmentationSkyMatte
        ) as? [CFString: Any])
        let description = try XCTUnwrap(info[kCGImageAuxiliaryDataInfoDataDescription] as? [String: Any])
        let stride = try XCTUnwrap(description["BytesPerRow"] as? Int)
        XCTAssertGreaterThan(stride, matte.width)
        let data = try XCTUnwrap(info[kCGImageAuxiliaryDataInfoData] as? Data)
        let expectedPixels = (0..<matte.height).flatMap { row in
            data.dropFirst(row * stride).prefix(matte.width)
        }

        let mask = try XCTUnwrap(EmbeddedSkyMatteSource.read(contentsOf: url))
        XCTAssertEqual(mask.width, matte.width)
        XCTAssertEqual(mask.height, matte.height)
        // HEIC can shift intensities slightly. Check the actual decoded pixels and sky region.
        XCTAssertEqual(mask.pixels, expectedPixels)
        XCTAssertEqual(mask.pixels.map { $0 >= SkyCoarseMask.presenceThreshold }, matte.pixels.map { $0 == 255 })
    }

    func testMatteSizeValidationRejectsOverflowAndTruncatedRows() {
        XCTAssertFalse(EmbeddedSkyMatteSource.isValidMatteSize(
            width: 1, height: 2, bytesPerRow: Int.max, dataCount: Int.max
        ))
        XCTAssertFalse(EmbeddedSkyMatteSource.isValidMatteSize(
            width: 1, height: 3, bytesPerRow: Int.max, dataCount: Int.max
        ))
        XCTAssertFalse(EmbeddedSkyMatteSource.isValidMatteSize(
            width: 13, height: 11, bytesPerRow: 16, dataCount: 172
        ))
        XCTAssertTrue(EmbeddedSkyMatteSource.isValidMatteSize(
            width: 13, height: 11, bytesPerRow: 16, dataCount: 173
        ))
    }

    func testFileWithoutEmbeddedMatteReturnsNil() throws {
        let url = directory.appendingPathComponent("plain.heic")
        try writeHEIC(to: url, orientation: nil, matte: nil)
        XCTAssertNil(EmbeddedSkyMatteSource.read(contentsOf: url))
        XCTAssertNil(EmbeddedSkyMatteSource.read(contentsOf: directory.appendingPathComponent("missing.dng")))
        let garbage = directory.appendingPathComponent("garbage.ARW")
        try Data([0, 1, 2, 3]).write(to: garbage)
        XCTAssertNil(EmbeddedSkyMatteSource.read(contentsOf: garbage))
    }

    // MARK: - Store and cache

    func testStoreReportsAvailabilityForEachPath() throws {
        let sky = try touch("sky.dng")
        let flat = try touch("flat.dng")
        let none = try touch("none.ARW")
        let source = FakeSkySource(masks: [
            sky.lastPathComponent: SkyCoarseMask(width: 2, height: 2, pixels: [255, 255, 0, 0]),
            flat.lastPathComponent: SkyCoarseMask(width: 2, height: 2, pixels: [0, 0, 0, 0])
        ])
        let store = SkyMaskStore(cacheDirectory: directory.appendingPathComponent("cache"), sources: [source])

        XCTAssertEqual(store.availability(for: sky), .detected)
        XCTAssertEqual(store.availability(for: flat), .noSkyDetected)
        XCTAssertEqual(store.availability(for: none), .sourceUnavailable)
    }

    func testStoreUsesFirstSourceThatProducesAMask() throws {
        let photo = try touch("photo.ARW")
        let empty = FakeSkySource(identifier: "embedded", masks: [:])
        let model = FakeSkySource(identifier: "model", masks: [
            photo.lastPathComponent: SkyCoarseMask(width: 1, height: 1, pixels: [255])
        ])
        let store = SkyMaskStore(cacheDirectory: nil, sources: [empty, model])

        XCTAssertEqual(store.coarseMask(for: photo)?.pixels, [255])
        XCTAssertEqual(empty.calls, 1)
        XCTAssertEqual(model.calls, 1)
    }

    func testCoarseMaskIsCachedOnDiskOutsideThePhotoFolder() throws {
        let photo = try touch("photo.dng")
        let cacheDirectory = directory.appendingPathComponent("cache")
        let mask = SkyCoarseMask(width: 4, height: 2, pixels: [255, 255, 255, 255, 0, 0, 0, 10])
        let source = FakeSkySource(masks: [photo.lastPathComponent: mask])
        let store = SkyMaskStore(cacheDirectory: cacheDirectory, sources: [source])

        XCTAssertEqual(store.coarseMask(for: photo), mask)
        let cacheFile = try XCTUnwrap(store.cacheFileURL(for: photo))
        XCTAssertTrue(FileManager.default.fileExists(atPath: cacheFile.path))
        XCTAssertEqual(cacheFile.deletingLastPathComponent().standardizedFileURL, cacheDirectory.standardizedFileURL)
        XCTAssertFalse(cacheFile.lastPathComponent.contains("photo"), "cache names must not leak file names")
        let photoFolder = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertEqual(Set(photoFolder), ["photo.dng", "cache"], "nothing is written next to the photo")

        // A new store (next launch) reads the disk cache instead of the source.
        let relaunched = SkyMaskStore(cacheDirectory: cacheDirectory, sources: [source])
        XCTAssertEqual(relaunched.coarseMask(for: photo), mask)
        XCTAssertEqual(source.calls, 1)
    }

    func testMissingCacheIsRebuiltFromSource() throws {
        let photo = try touch("photo.dng")
        let cacheDirectory = directory.appendingPathComponent("cache")
        let mask = SkyCoarseMask(width: 2, height: 1, pixels: [255, 0])
        let source = FakeSkySource(masks: [photo.lastPathComponent: mask])
        let store = SkyMaskStore(cacheDirectory: cacheDirectory, sources: [source])
        XCTAssertEqual(store.coarseMask(for: photo), mask)

        try FileManager.default.removeItem(at: cacheDirectory)
        let relaunched = SkyMaskStore(cacheDirectory: cacheDirectory, sources: [source])

        XCTAssertEqual(relaunched.coarseMask(for: photo), mask)
        XCTAssertEqual(source.calls, 2, "a lost cache is recomputed")
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(relaunched.cacheFileURL(for: photo)).path))
    }

    func testCorruptCacheIsRebuiltFromSource() throws {
        let photo = try touch("photo.dng")
        let cacheDirectory = directory.appendingPathComponent("cache")
        let mask = SkyCoarseMask(width: 2, height: 1, pixels: [255, 0])
        let source = FakeSkySource(masks: [photo.lastPathComponent: mask])
        let store = SkyMaskStore(cacheDirectory: cacheDirectory, sources: [source])
        _ = store.coarseMask(for: photo)
        try Data("garbage".utf8).write(to: try XCTUnwrap(store.cacheFileURL(for: photo)))

        let relaunched = SkyMaskStore(cacheDirectory: cacheDirectory, sources: [source])
        XCTAssertEqual(relaunched.coarseMask(for: photo), mask)
        XCTAssertEqual(source.calls, 2)
    }

    func testInvalidDiskMasksAreRemovedEvenWhenTheSourceReturnsNil() throws {
        let cacheDirectory = directory.appendingPathComponent("cache")
        try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        let source = FakeSkySource(masks: [:])
        let store = SkyMaskStore(cacheDirectory: cacheDirectory, sources: [source])
        let invalidFiles: [(String, Data, UInt64)] = [
            ("bad-magic", Data(repeating: 0, count: 16), 17),
            ("truncated", cacheHeader(width: 2, height: 1), 17),
            ("trailing-data", cacheHeader(width: 2, height: 1), 19),
            ("oversized", cacheHeader(width: 4_096, height: 4_097), 16 + 4_096 * 4_097)
        ]

        for (name, header, size) in invalidFiles {
            let photo = try touch("\(name).dng")
            let file = try XCTUnwrap(store.cacheFileURL(for: photo))
            try header.write(to: file)
            let handle = try FileHandle(forWritingTo: file)
            try handle.truncate(atOffset: size)
            try handle.close()

            XCTAssertTrue(store.coarseMask(for: photo) == nil, name)
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), name)
        }
        XCTAssertEqual(source.calls, invalidFiles.count)
    }

    private func cacheHeader(width: UInt32, height: UInt32) -> Data {
        var header = Data("LHSKY001".utf8)
        for dimension in [width, height] {
            withUnsafeBytes(of: dimension.littleEndian) { header.append(contentsOf: $0) }
        }
        return header
    }

    func testDiskByteBudgetEvictsOldestFileByModificationDate() throws {
        let photos = try ["first.dng", "oldest.dng", "newest.dng"].map(touch)
        let masks = [
            SkyCoarseMask(width: 2, height: 1, pixels: [255, 0]),
            SkyCoarseMask(width: 4, height: 1, pixels: [255, 0, 0, 0]),
            SkyCoarseMask(width: 2, height: 1, pixels: [255, 0])
        ]
        let source = FakeSkySource(masks: Dictionary(uniqueKeysWithValues: zip(photos.map(\.lastPathComponent), masks)))
        let cacheDirectory = directory.appendingPathComponent("cache")
        let store = SkyMaskStore(cacheDirectory: cacheDirectory, sources: [source], diskByteBudget: 38)
        let files = try photos.map { try XCTUnwrap(store.cacheFileURL(for: $0)) }
        let fileManager = FileManager.default

        XCTAssertEqual(store.coarseMask(for: photos[0]), masks[0])
        XCTAssertEqual(store.coarseMask(for: photos[1]), masks[1])
        try fileManager.setAttributes([.modificationDate: Date(timeIntervalSince1970: 200)], ofItemAtPath: files[0].path)
        try fileManager.setAttributes([.modificationDate: Date(timeIntervalSince1970: 100)], ofItemAtPath: files[1].path)
        XCTAssertEqual(store.coarseMask(for: photos[2]), masks[2])

        let remaining = try fileManager.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: [.fileSizeKey])
        XCTAssertEqual(Set(remaining.map(\.lastPathComponent)), Set([files[0], files[2]].map(\.lastPathComponent)))
        let totalBytes = try remaining.reduce(0) { total, file in
            total + (try XCTUnwrap(file.resourceValues(forKeys: [.fileSizeKey]).fileSize))
        }
        XCTAssertEqual(totalBytes, 36)
    }

    func testMemoryByteBudgetEvictsLeastRecentlyUsedMask() throws {
        let photos = try ["a.dng", "b.dng", "c.dng"].map(touch)
        let masks = [
            SkyCoarseMask(width: 2, height: 1, pixels: [255, 0]),
            SkyCoarseMask(width: 1, height: 1, pixels: [255]),
            SkyCoarseMask(width: 2, height: 1, pixels: [0, 255])
        ]
        let source = FakeSkySource(masks: Dictionary(uniqueKeysWithValues: zip(photos.map(\.lastPathComponent), masks)))
        let store = SkyMaskStore(cacheDirectory: nil, sources: [source], memoryByteBudget: 4)

        XCTAssertEqual(store.coarseMask(for: photos[0]), masks[0])
        XCTAssertEqual(store.coarseMask(for: photos[1]), masks[1])
        XCTAssertEqual(store.coarseMask(for: photos[0]), masks[0], "makes A more recent than B")
        XCTAssertEqual(store.coarseMask(for: photos[2]), masks[2])
        XCTAssertEqual(store.coarseMask(for: photos[0]), masks[0])
        XCTAssertEqual(source.calls, 3)
        XCTAssertEqual(store.coarseMask(for: photos[1]), masks[1])
        XCTAssertEqual(source.calls, 4, "B was evicted")
    }

    func testMaskOverTheCacheBudgetsIsReturnedWithoutBeingKept() throws {
        let photo = try touch("photo.dng")
        let mask = SkyCoarseMask(width: 2, height: 1, pixels: [255, 0])
        let source = FakeSkySource(masks: [photo.lastPathComponent: mask])
        let store = SkyMaskStore(
            cacheDirectory: directory.appendingPathComponent("cache"), sources: [source],
            memoryByteBudget: 1, diskByteBudget: 17
        )

        XCTAssertEqual(store.coarseMask(for: photo), mask)
        XCTAssertEqual(store.coarseMask(for: photo), mask)
        XCTAssertEqual(source.calls, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(store.cacheFileURL(for: photo)).path))
    }

    func testMemoryCacheAvoidsRepeatedSourceReads() throws {
        let photo = try touch("photo.dng")
        let source = FakeSkySource(masks: [photo.lastPathComponent: SkyCoarseMask(width: 1, height: 1, pixels: [255])])
        let store = SkyMaskStore(cacheDirectory: nil, sources: [source])
        for _ in 0..<5 { _ = store.coarseMask(for: photo) }
        XCTAssertEqual(store.availability(for: photo), .detected)
        XCTAssertEqual(source.calls, 1)

        let missing = try touch("missing.ARW")
        for _ in 0..<3 { XCTAssertNil(store.coarseMask(for: missing)) }
        XCTAssertEqual(source.calls, 2, "a missing mask is remembered too")
    }

    func testChangedFileOrNewSourceRevisionMissesTheCache() throws {
        let photo = try touch("photo.dng")
        let cacheDirectory = directory.appendingPathComponent("cache")
        let source = FakeSkySource(masks: [photo.lastPathComponent: SkyCoarseMask(width: 1, height: 1, pixels: [255])])
        let store = SkyMaskStore(cacheDirectory: cacheDirectory, sources: [source])
        let firstKey = try XCTUnwrap(store.cacheFileURL(for: photo))

        try Data([9, 9, 9, 9, 9]).write(to: photo)
        XCTAssertNotEqual(store.cacheFileURL(for: photo), firstKey, "file size changes the key")

        let revised = SkyMaskStore(cacheDirectory: cacheDirectory, sources: [FakeSkySource(identifier: "fake-v2", masks: [:])])
        XCTAssertNotEqual(revised.cacheFileURL(for: photo), store.cacheFileURL(for: photo), "source revision changes the key")
    }

    func testSymlinkUsesTheSameCacheFileAsItsTarget() throws {
        let photo = try touch("photo.dng")
        let link = directory.appendingPathComponent("alias.dng")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: photo)
        let store = SkyMaskStore(cacheDirectory: directory.appendingPathComponent("cache"), sources: [])

        XCTAssertEqual(try XCTUnwrap(store.cacheFileURL(for: link)), try XCTUnwrap(store.cacheFileURL(for: photo)))
    }

    func testBrokenSymlinkBypassesCacheAndRetriesSourceAfterNil() throws {
        let link = directory.appendingPathComponent("alias.dng")
        let missing = directory.appendingPathComponent("missing.dng")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: missing)
        let source = FakeSkySource(masks: [:])
        let store = SkyMaskStore(cacheDirectory: directory.appendingPathComponent("cache"), sources: [source])

        XCTAssertNil(store.cacheFileURL(for: link))
        XCTAssertNil(store.coarseMask(for: link))
        XCTAssertNil(store.coarseMask(for: link))
        XCTAssertEqual(source.calls, 2)
    }

    func testSubsecondModificationDateChangeUsesDifferentCacheFile() throws {
        let photo = try touch("photo.dng")
        let store = SkyMaskStore(cacheDirectory: directory.appendingPathComponent("cache"), sources: [])
        let modified = Date(timeIntervalSinceReferenceDate: 123_456_789)
        let fileManager = FileManager.default

        try fileManager.setAttributes([.modificationDate: modified], ofItemAtPath: photo.path)
        let originalKey = try XCTUnwrap(store.cacheFileURL(for: photo))
        try fileManager.setAttributes([.modificationDate: modified.addingTimeInterval(0.25)], ofItemAtPath: photo.path)

        let actual = try XCTUnwrap(
            URL(fileURLWithPath: photo.path).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        )
        XCTAssertEqual(actual.timeIntervalSince(modified), 0.25, accuracy: 0.000_001)
        XCTAssertNotEqual(try XCTUnwrap(store.cacheFileURL(for: photo)), originalKey)
    }

    func testReplacementWithSameSizeAndModificationDateUsesDifferentCacheFile() throws {
        let photo = try touch("photo.dng")
        let replacement = try touch("replacement.dng")
        let fileManager = FileManager.default
        let modified = Date(timeIntervalSinceReferenceDate: 123_456_789)
        for url in [photo, replacement] {
            try fileManager.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
        }
        let originalAttributes = try fileManager.attributesOfItem(atPath: photo.path)
        let store = SkyMaskStore(cacheDirectory: directory.appendingPathComponent("cache"), sources: [])
        let originalKey = try XCTUnwrap(store.cacheFileURL(for: photo))

        try fileManager.moveItem(at: photo, to: directory.appendingPathComponent("original.dng"))
        try fileManager.moveItem(at: replacement, to: photo)

        let replacementAttributes = try fileManager.attributesOfItem(atPath: photo.path)
        XCTAssertEqual(replacementAttributes[.size] as? NSNumber, originalAttributes[.size] as? NSNumber)
        XCTAssertEqual(replacementAttributes[.modificationDate] as? Date, originalAttributes[.modificationDate] as? Date)
        XCTAssertNotEqual(replacementAttributes[.systemFileNumber] as? NSNumber, originalAttributes[.systemFileNumber] as? NSNumber)
        XCTAssertNotEqual(try XCTUnwrap(store.cacheFileURL(for: photo)), originalKey)
    }

    func testMissingFileMetadataBypassesCacheAndStillComputes() {
        let photo = directory.appendingPathComponent("missing.dng")
        let mask = SkyCoarseMask(width: 1, height: 1, pixels: [255])
        let source = FakeSkySource(masks: [photo.lastPathComponent: mask])
        let store = SkyMaskStore(cacheDirectory: directory.appendingPathComponent("cache"), sources: [source])

        XCTAssertNil(store.cacheFileURL(for: photo))
        XCTAssertEqual(store.coarseMask(for: photo), mask)
        XCTAssertEqual(store.coarseMask(for: photo), mask)
        XCTAssertEqual(source.calls, 2)
    }

    func testConcurrentRequestsForSamePhotoComputeOnce() throws {
        let photo = try touch("photo.dng")
        let mask = SkyCoarseMask(width: 1, height: 1, pixels: [255])
        let source = FakeSkySource(masks: [photo.lastPathComponent: mask], delay: 0.1)
        let store = SkyMaskStore(cacheDirectory: directory.appendingPathComponent("cache"), sources: [source])
        let results = OSAllocatedUnfairLock(initialState: [SkyCoarseMask?]())

        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            let result = store.coarseMask(for: photo)
            results.withLock { $0.append(result) }
        }

        XCTAssertEqual(source.calls, 1)
        XCTAssertEqual(results.withLock { $0 }, Array(repeating: mask, count: 8))
    }

    func testCoalescedWaiterReceivesResultAfterMemoryEviction() throws {
        let photoA = try touch("a.dng")
        let photoB = try touch("b.dng")
        let maskA = SkyCoarseMask(width: 1, height: 1, pixels: [255])
        let maskB = SkyCoarseMask(width: 1, height: 1, pixels: [128])
        let started = expectation(description: "source started computing A")
        let waiterEntered = expectation(description: "second request joined A")
        let firstFinished = expectation(description: "first request finished")
        let waiterFinished = expectation(description: "second request finished")
        let finishA = DispatchSemaphore(value: 0)
        let resumeWaiter = DispatchSemaphore(value: 0)
        defer {
            finishA.signal()
            resumeWaiter.signal()
        }
        let callsForA = OSAllocatedUnfairLock(initialState: 0)
        let source = ControlledSkySource { request in
            guard request.url == photoA else { return maskB }
            let isFirstCall = callsForA.withLock { calls in
                calls += 1
                return calls == 1
            }
            guard isFirstCall else { return nil }
            started.fulfill()
            XCTAssertEqual(finishA.wait(timeout: .now() + 10), .success)
            return maskA
        }
        let condition = PausedWakeCondition(waiterEntered: waiterEntered, resumeWaiter: resumeWaiter)
        let store = SkyMaskStore(cacheDirectory: nil, sources: [source], memoryByteBudget: 1, memoryCondition: condition)

        DispatchQueue.global().async {
            XCTAssertEqual(store.coarseMask(for: photoA), maskA)
            firstFinished.fulfill()
        }
        wait(for: [started], timeout: 5)
        DispatchQueue.global().async {
            XCTAssertEqual(store.coarseMask(for: photoA), maskA)
            waiterFinished.fulfill()
        }
        wait(for: [waiterEntered], timeout: 5)
        finishA.signal()
        wait(for: [firstFinished], timeout: 5)

        // Filling the cache's one-byte budget with B evicts A before the waiter reads its result.
        XCTAssertEqual(store.coarseMask(for: photoB), maskB)
        XCTAssertNil(store.coarseMask(for: photoA), "A should now miss the cache")
        resumeWaiter.signal()
        wait(for: [waiterFinished], timeout: 5)
        XCTAssertEqual(callsForA.withLock { $0 }, 2, "only the first request and the probe should compute A")
    }

    func testNilSourceResultDoesNotReplaceMaskCachedDuringComputation() throws {
        let photo = try touch("photo.dng")
        let mask = SkyCoarseMask(width: 1, height: 1, pixels: [255])
        let started = expectation(description: "source started computing")
        let finished = expectation(description: "source result was published")
        let finishSource = DispatchSemaphore(value: 0)
        defer { finishSource.signal() }
        let source = ControlledSkySource { _ in
            started.fulfill()
            XCTAssertEqual(finishSource.wait(timeout: .now() + 10), .success)
            return nil
        }
        let store = SkyMaskStore(cacheDirectory: nil, sources: [source])

        DispatchQueue.global().async {
            XCTAssertEqual(store.coarseMask(for: photo), mask)
            finished.fulfill()
        }
        wait(for: [started], timeout: 5)
        store.seedMemoryForTesting(mask, for: photo)
        finishSource.signal()
        wait(for: [finished], timeout: 5)

        XCTAssertEqual(store.coarseMask(for: photo), mask)
    }

    func testRenderMaskFollowsSourceExtentAndGeometry() throws {
        let photo = try touch("photo.dng")
        // Top half sky in a 4×2 coarse mask.
        let source = FakeSkySource(masks: [
            photo.lastPathComponent: SkyCoarseMask(width: 4, height: 2, pixels: [255, 255, 255, 255, 0, 0, 0, 0])
        ])
        let store = SkyMaskStore(cacheDirectory: nil, sources: [source])
        let extent = CGRect(x: 0, y: 0, width: 40, height: 20)
        let context = CIContext(options: [.workingColorSpace: NSNull()])

        let upright = try XCTUnwrap(store.renderMask(for: photo, sourceExtent: extent, geometry: .neutral))
        XCTAssertEqual(upright.extent, extent)
        XCTAssertGreaterThan(value(upright, x: 20, y: 17, context: context), 0.95, "top of the frame is sky")
        XCTAssertLessThan(value(upright, x: 20, y: 2, context: context), 0.05, "bottom of the frame is not")

        var flipped = GeometryAdjustments.neutral
        flipped.flipVertical = true
        let mirrored = try XCTUnwrap(store.renderMask(for: photo, sourceExtent: extent, geometry: flipped))
        XCTAssertEqual(mirrored.extent.size, extent.size)
        XCTAssertLessThan(value(mirrored, x: 20, y: Int(mirrored.extent.minY) + 17, context: context), 0.05)
        XCTAssertGreaterThan(value(mirrored, x: 20, y: Int(mirrored.extent.minY) + 2, context: context), 0.95)

        XCTAssertNil(store.renderMask(for: try touch("none.ARW"), sourceExtent: extent, geometry: .neutral))
    }

    // MARK: - Helpers

    private func touch(_ name: String) throws -> URL {
        let url = directory.appendingPathComponent(name)
        try Data([0, 1]).write(to: url)
        return url
    }

    private func value(_ image: CIImage, x: Int, y: Int, context: CIContext) -> Float {
        var output = [Float](repeating: 0, count: 4)
        context.render(image, toBitmap: &output, rowBytes: 16,
                       bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBAf, colorSpace: nil)
        return output[0]
    }

    private func halfSkyMatte(width: Int, height: Int) -> SkyCoarseMask {
        var pixels = [UInt8](repeating: 0, count: width * height)
        for y in 0..<(height / 2) { for x in 0..<width { pixels[y * width + x] = 255 } }
        return SkyCoarseMask(width: width, height: height, pixels: pixels)
    }
}

/// Writes a small HEIC with an optional sky matte as Image I/O auxiliary data.
func writeHEIC(to url: URL, orientation: UInt32?, matte: SkyCoarseMask?, matteBytesPerRow: Int? = nil) throws {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let context = CGContext(
        data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    ) else { throw CocoaError(.fileWriteUnknown) }
    context.setFillColor(CGColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
    guard let image = context.makeImage(),
          let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.heic.identifier as CFString, 1, nil)
    else { throw CocoaError(.fileWriteUnknown) }
    var properties: [CFString: Any] = [:]
    if let orientation { properties[kCGImagePropertyOrientation] = orientation }
    CGImageDestinationAddImage(destination, image, properties as CFDictionary)
    if let matte {
        let bytesPerRow = matteBytesPerRow ?? matte.width
        var data = Data(repeating: 127, count: bytesPerRow * matte.height)
        for row in 0..<matte.height {
            let sourceStart = row * matte.width
            let destinationStart = row * bytesPerRow
            data.replaceSubrange(
                destinationStart..<(destinationStart + matte.width),
                with: matte.pixels[sourceStart..<(sourceStart + matte.width)]
            )
        }
        let info: [CFString: Any] = [
            kCGImageAuxiliaryDataInfoData: data,
            kCGImageAuxiliaryDataInfoDataDescription: [
                "Width": matte.width, "Height": matte.height, "BytesPerRow": bytesPerRow,
                "PixelFormat": Int(kCVPixelFormatType_OneComponent8)
            ] as [String: Any],
            kCGImageAuxiliaryDataInfoMetadata: CGImageMetadataCreateMutable()
        ]
        CGImageDestinationAddAuxiliaryDataInfo(
            destination, kCGImageAuxiliaryDataTypeSemanticSegmentationSkyMatte, info as CFDictionary
        )
    }
    guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
}

/// Returns a fixed mask per file name and counts how often it is asked.
final class FakeSkySource: SkyMaskSource, @unchecked Sendable {
    let identifier: String
    private let masks: [String: SkyCoarseMask]
    private let delay: TimeInterval
    private let lock = NSLock()
    private var callCount = 0

    init(identifier: String = "fake-v1", masks: [String: SkyCoarseMask], delay: TimeInterval = 0) {
        self.identifier = identifier
        self.masks = masks
        self.delay = delay
    }

    var calls: Int { lock.withLock { callCount } }

    func coarseSkyMask(for request: SkyMaskSourceRequest) -> SkyCoarseMask? {
        lock.withLock { callCount += 1 }
        if delay > 0 { Thread.sleep(forTimeInterval: delay) }
        return masks[request.url.lastPathComponent]
    }
}

private struct ControlledSkySource: SkyMaskSource {
    let identifier = "controlled-v1"
    let resolve: @Sendable (SkyMaskSourceRequest) -> SkyCoarseMask?

    func coarseSkyMask(for request: SkyMaskSourceRequest) -> SkyCoarseMask? {
        resolve(request)
    }
}

private final class PausedWakeCondition: NSCondition, @unchecked Sendable {
    private let waiterEntered: XCTestExpectation
    private let resumeWaiter: DispatchSemaphore

    init(waiterEntered: XCTestExpectation, resumeWaiter: DispatchSemaphore) {
        self.waiterEntered = waiterEntered
        self.resumeWaiter = resumeWaiter
    }

    override func wait() {
        waiterEntered.fulfill()
        super.wait()
        // Let the test evict the result while this waiter is paused.
        unlock()
        XCTAssertEqual(resumeWaiter.wait(timeout: .now() + 10), .success)
        lock()
    }
}
