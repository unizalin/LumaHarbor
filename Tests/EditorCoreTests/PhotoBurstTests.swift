@testable import EditorCore
import CoreGraphics
import Foundation
import ImageIO
import PhotoLibraryCore
import RawProcessingCore
import XCTest

@MainActor
final class PhotoBurstGroupingTests: XCTestCase {
    private let library = LibraryID()

    func testNeedsBothCloseTimesAndASimilarPicture() async {
        // Scenes: A A | A (too late) | B B (first B follows A closely) | C
        let photos = [
            photo("1", at: 0), photo("2", at: 6), photo("3", at: 13),
            photo("4", at: 15), photo("5", at: 16), photo("6", at: 100)
        ]
        let grouping = makeGrouping(scenes: ["1": 0, "2": 0, "3": 0, "4": 1, "5": 1, "6": 2])
        grouping.update(photos: photos)
        XCTAssertEqual(names(grouping), ["1", "2", "3", "4", "5", "6"], "nothing moves before the photos are compared")
        XCTAssertFalse(grouping.isComplete)
        await grouping.waitUntilCompared()
        XCTAssertEqual(names(grouping), ["1+2", "3", "4+5", "6"])
        XCTAssertTrue(grouping.isComplete)
    }

    func testDistanceLimitIsInclusive() async {
        let photos = [photo("1", at: 0), photo("2", at: 1), photo("3", at: 2)]
        let grouping = PhotoBurstGrouping(isEnabled: true) { pairs in
            pairs.map { $0.0.filename == "1" ? PhotoBurstRule.maximumDistance : PhotoBurstRule.maximumDistance.nextUp }
        }
        grouping.update(photos: photos)
        await grouping.waitUntilCompared()
        XCTAssertEqual(names(grouping), ["1+2", "3"])
    }

    func testNewestFirstKeepsGridOrderAndListsThePhotosOldestFirst() async {
        let photos = [photo("4", at: 60), photo("3", at: 2), photo("2", at: 1), photo("1", at: 0)]
        let grouping = makeGrouping()
        grouping.update(photos: photos)
        await grouping.waitUntilCompared()
        XCTAssertEqual(names(grouping), ["4", "1+2+3"])
    }

    func testFilenameOrderGathersABurstAtItsFirstRow() async {
        let photos = [photo("a", at: 1), photo("b", at: 90), photo("c", at: 0)]
        let grouping = makeGrouping()
        grouping.update(photos: photos)
        await grouping.waitUntilCompared()
        XCTAssertEqual(names(grouping), ["c+a", "b"])
    }

    func testPhotosWithoutTimeVirtualCopiesOtherSourcesAndCamerasStayAlone() async {
        let first = photo("1", at: 0)
        var copy = photo("2", at: 0)
        copy.variantOf = first.id
        let other = photo("4", at: 1, library: LibraryID())
        var broken = photo("6", at: 1)
        broken.status = .failed
        var unknown = photo("7", at: 1)
        unknown.status = .unsupported
        let photos = [first, copy, photo("3", at: nil), other, photo("5", at: 1, camera: "B"), broken, unknown]
        let grouping = makeGrouping()
        grouping.update(photos: photos)
        await grouping.waitUntilCompared()
        XCTAssertEqual(names(grouping), ["1", "2", "3", "4", "5", "6", "7"])
        XCTAssertTrue(grouping.isComplete)
    }

    /// A stack has the capture time of one of its photos and looks like them.
    func testAStackOfTheNightSkyStaysAlone() async {
        var stack = photo("2-stack", at: 1)
        stack.metadata.stackedPhotoCount = 9
        let grouping = makeGrouping()
        grouping.update(photos: [photo("1", at: 0), photo("2", at: 1), stack, photo("3", at: 2)])
        await grouping.waitUntilCompared()
        XCTAssertEqual(names(grouping), ["1+2+3", "2-stack"])
    }

    func testTwoCamerasThatTakeTurnsEachKeepTheirBurst() async {
        let grouping = makeGrouping()
        grouping.update(photos: [
            photo("a1", at: 0), photo("b1", at: 1, camera: "B"), photo("a2", at: 2), photo("b2", at: 3, camera: "B")
        ])
        await grouping.waitUntilCompared()
        XCTAssertEqual(names(grouping), ["a1+a2", "b1+b2"])
    }

    func testAReadThatFailedBeforeTheSourceCameBackIsTriedAgain() async {
        let gate = Gate()
        let counter = Counter()
        let photos = [photo("1", at: 0), photo("2", at: 1)]
        let grouping = PhotoBurstGrouping(isEnabled: true) { pairs in
            await counter.add(1)
            guard await counter.value == 1 else { return pairs.map { _ in 0 } }
            await gate.wait()
            return pairs.map { _ in nil }
        }
        grouping.update(photos: photos, context: "offline")
        await gate.waitUntilReached()
        grouping.update(photos: photos, context: "online")
        await gate.open()
        await grouping.waitUntilCompared()
        XCTAssertEqual(names(grouping), ["1+2"])
        XCTAssertTrue(grouping.isComplete)
    }

    func testAnotherLargeListStartsAtItsTop() async {
        let grouping = makeGrouping()
        let long = (0..<6_000).map { photo(String($0), at: Double($0) * 100) }
        grouping.update(photos: long)
        grouping.rowAppeared(long[5_000].id)
        var other = (0..<2_500).map { photo(String($0), at: 1_000_000 + Double($0) * 100) }
        other[1].metadata = other[0].metadata
        grouping.update(photos: other)
        await grouping.waitUntilCompared()
        XCTAssertEqual(grouping.bursts.count, 1)
    }

    func testTurningOnComparesTheRowsThatShow() async {
        let grouping = PhotoBurstGrouping(isEnabled: false) { $0.map { _ in 0 } }
        var photos = (0..<6_000).map { photo(String($0), at: Double($0) * 100) }
        photos[5_001].metadata = photos[5_000].metadata
        grouping.update(photos: photos)
        grouping.rowAppeared(photos[5_000].id)
        grouping.isEnabled = true
        await grouping.waitUntilCompared()
        XCTAssertEqual(grouping.bursts.count, 1)
    }

    func testTurningOffAtOnceReadsNothing() async {
        let counter = Counter()
        let grouping = PhotoBurstGrouping(isEnabled: true) { pairs in
            await counter.add(pairs.count)
            return pairs.map { _ in 0 }
        }
        grouping.update(photos: [photo("1", at: 0), photo("2", at: 1)])
        grouping.isEnabled = false
        await grouping.waitUntilCompared()
        let compared = await counter.value
        XCTAssertEqual(compared, 0)
        grouping.isEnabled = true
        await grouping.waitUntilCompared()
        XCTAssertEqual(names(grouping), ["1+2"])
    }

    func testReadsEachPhotoOnceAndTwoAtATime() async throws {
        let reads = Reads()
        let grouping = PhotoBurstGrouping(isEnabled: true, loadPrint: { photo in
            await reads.begin(photo.id)
            try? await Task.sleep(for: .milliseconds(5))
            await reads.end()
            return nil
        })
        grouping.update(photos: (0..<9).map { photo(String($0), at: Double($0)) })
        await grouping.waitUntilCompared()
        let (count, most) = await (reads.ids.count, reads.most)
        XCTAssertEqual(count, 9)
        XCTAssertEqual(most, 2)
        XCTAssertEqual(grouping.bursts, [])
    }

    func testAFileWithoutAPreviewUsesItsGridThumbnail() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = try DiskCache(directoryURL: folder.appendingPathComponent("cache"))
        let thumbnails = ThumbnailProvider(cache: cache)
        let photo = photo("1", at: 0)
        let file = folder.appendingPathComponent("1.ARW")
        try Data("no preview".utf8).write(to: file)
        var print = await PhotoBurstGrouping.loadPrint(of: photo, url: file, thumbnails: thumbnails)
        XCTAssertNil(print)

        _ = try await cache.store(Self.png(), for: thumbnails.cacheKey(for: photo.id))
        print = await PhotoBurstGrouping.loadPrint(of: photo, url: file, thumbnails: thumbnails)
        XCTAssertNotNil(print)
        print = await PhotoBurstGrouping.loadPrint(of: photo, url: nil, thumbnails: thumbnails)
        XCTAssertNotNil(print, "the cached thumbnail answers while the drive is away")
    }

    private static func png() throws -> Data {
        let context = CGContext(
            data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    func testTurnedOffShowsEveryPhotoAndComparesNothing() async {
        let counter = Counter()
        let grouping = PhotoBurstGrouping(isEnabled: false) { pairs in
            await counter.add(pairs.count)
            return pairs.map { _ in 0 }
        }
        grouping.update(photos: [photo("1", at: 0), photo("2", at: 1)])
        await grouping.waitUntilCompared()
        XCTAssertEqual(names(grouping), ["1", "2"])
        var compared = await counter.value
        XCTAssertEqual(compared, 0)

        grouping.isEnabled = true
        await grouping.waitUntilCompared()
        XCTAssertEqual(names(grouping), ["1+2"])
        grouping.isEnabled = false
        XCTAssertEqual(names(grouping), ["1", "2"])
        grouping.isEnabled = true
        XCTAssertEqual(names(grouping), ["1+2"], "known answers are used at once")
        compared = await counter.value
        XCTAssertEqual(compared, 1)
    }

    func testOpeningABurstAddsCellsInPlaceAndKeepsItOpenWhenItGrows() async throws {
        let photos = [photo("1", at: 0), photo("2", at: 1), photo("3", at: 50)]
        let grouping = makeGrouping()
        grouping.update(photos: photos)
        await grouping.waitUntilCompared()
        let burst = try XCTUnwrap(grouping.bursts.first)
        XCTAssertEqual(grouping.tiles.first?.id, photos[0].id)
        XCTAssertEqual(grouping.tileID(showing: photos[1].id), photos[0].id)

        grouping.setExpanded(true, burst)
        XCTAssertEqual(names(grouping), ["1", "2", "3"])
        XCTAssertEqual(grouping.tileID(showing: photos[1].id), photos[1].id)

        // An earlier photo arrives, so the burst starts with another one.
        grouping.update(photos: [photo("0", at: -1)] + photos)
        await grouping.waitUntilCompared()
        XCTAssertEqual(names(grouping), ["0", "1", "2", "3"])
        grouping.setExpanded(false, try XCTUnwrap(grouping.bursts.first))
        XCTAssertEqual(names(grouping), ["0+1+2", "3"])
    }

    func testCoverPrefersThePickAndAvoidsARejectedPhoto() async {
        let grouping = makeGrouping()
        for (flags, cover) in [([PhotoFlag.none, .none, .none], "1"), ([.reject, .none, .none], "2"),
                               ([.reject, .none, .pick], "3"), ([.reject, .reject, .reject], "1")] {
            grouping.update(photos: zip(["1", "2", "3"], flags).enumerated().map { index, item in
                var photo = photo(item.0, at: Double(index))
                photo.flag = item.1
                return photo
            })
            await grouping.waitUntilCompared()
            XCTAssertEqual(grouping.bursts.first?.cover.filename, cover)
        }
    }

    func testUnreadablePhotosAreTriedAgainOnlyWhenTheSourceChanges() async {
        let counter = Counter()
        let photos = [photo("1", at: 0), photo("2", at: 1)]
        let grouping = PhotoBurstGrouping(isEnabled: true) { pairs in
            await counter.add(pairs.count)
            let isConnected = await counter.value > 1
            return pairs.map { _ in isConnected ? 0 : nil }
        }
        grouping.update(photos: photos, context: "offline")
        await grouping.waitUntilCompared()
        var rated = photos
        rated[0].rating = 3
        grouping.update(photos: rated, context: "offline")
        await grouping.waitUntilCompared()
        var compared = await counter.value
        XCTAssertEqual(compared, 1)
        XCTAssertEqual(names(grouping), ["1", "2"])

        grouping.update(photos: rated, context: "online")
        await grouping.waitUntilCompared()
        compared = await counter.value
        XCTAssertEqual(compared, 2)
        XCTAssertEqual(names(grouping), ["1+2"])
    }

    func testLargeLibraryComparesOnlyNearTheVisibleRowsAndStaysQuick() async {
        let counter = Counter()
        let photos = (0..<20_000).map { photo(String($0), at: Double($0)) }
        let grouping = PhotoBurstGrouping(isEnabled: true) { pairs in
            await counter.add(pairs.count)
            return pairs.map { Int($0.1.filename)! % 5 == 0 ? 1 : 0 }
        }
        let clock = ContinuousClock()
        let updating = clock.measure { grouping.update(photos: photos) }
        await grouping.waitUntilCompared()
        var compared = await counter.value
        XCTAssertEqual(compared, PhotoBurstGrouping.rowsAfter)
        XCTAssertFalse(grouping.isComplete)
        XCTAssertEqual(grouping.bursts.count, 48)

        grouping.rowAppeared(photos[10_000].id)
        await grouping.waitUntilCompared()
        compared = await counter.value
        XCTAssertEqual(compared, 2 * PhotoBurstGrouping.rowsAfter + PhotoBurstGrouping.rowsBefore)
        print("BURST-TIMING 20,000 rows: update \(updating)")
        XCTAssertLessThan(updating, .seconds(2))
    }

    // MARK: -

    private func makeGrouping(scenes: [String: Int] = [:]) -> PhotoBurstGrouping {
        PhotoBurstGrouping(isEnabled: true) { pairs in
            pairs.map { scenes[$0.0.filename] == scenes[$0.1.filename] ? 0.2 : 0.8 }
        }
    }

    private func names(_ grouping: PhotoBurstGrouping) -> [String] {
        grouping.tiles.map { $0.photos.map(\.filename).joined(separator: "+") }
    }

    private func photo(_ name: String, at seconds: Double?, library: LibraryID? = nil, camera: String = "A") -> PhotoAsset {
        makeBurstPhoto(name, at: seconds, library: library ?? self.library, camera: camera)
    }
}

@MainActor
final class PhotoBurstPickerTests: XCTestCase {
    private let library = LibraryID()

    func testPickAndRejectGoOnToTheNextPhotoAndClearStays() async {
        let log = SaveLog()
        let picker = makePicker(count: 3, log: log)
        picker.setFlag(.pick)
        XCTAssertEqual(picker.index, 1)
        picker.setFlag(.reject)
        XCTAssertEqual(picker.index, 2)
        picker.setFlag(.reject)
        XCTAssertEqual(picker.index, 2)
        picker.setFlag(.none)
        XCTAssertEqual(picker.index, 2)
        XCTAssertEqual(flags(picker), [.pick, .reject, .none])
        await picker.finishSaving()
        XCTAssertEqual(log.saved, ["0 pick", "1 reject", "2 reject", "2 none"])
    }

    func testPickOnlyThisIsOneStepToUndo() async {
        let log = SaveLog()
        let picker = makePicker(count: 3, log: log)
        picker.setFlag(.reject)
        picker.pickOnlyCurrent()
        XCTAssertEqual(flags(picker), [.reject, .pick, .reject])
        picker.undo()
        XCTAssertEqual(flags(picker), [.reject, .none, .none])
        XCTAssertFalse(picker.canUndo)
        await picker.finishSaving()
        XCTAssertEqual(log.saved, ["0 reject", "1 pick", "2 reject", "1 none", "2 none"], "unchanged flags are not written")
    }

    func testUndoGoesBackToThePhotoThatWasFlagged() async {
        let picker = makePicker(count: 3, log: SaveLog())
        picker.setFlag(.reject)
        picker.undo()
        XCTAssertEqual(picker.index, 0)
        XCTAssertEqual(flags(picker), [.none, .none, .none])
        await picker.finishSaving()
    }

    func testAFailedSaveShowsTheSavedFlagAgain() async {
        let log = SaveLog()
        let picker = makePicker(count: 2, log: log)
        picker.setFlag(.pick)
        await picker.finishSaving()
        picker.goBack()
        log.failing = [picker.photo.id]
        picker.setFlag(.reject)
        XCTAssertNil(picker.failure)
        await picker.finishSaving()
        XCTAssertEqual(flags(picker), [.pick, .none])
        XCTAssertNotNil(picker.failure)
        XCTAssertFalse(picker.canUndo)
    }

    func testNextBurstGoesForwardAndTakesInBurstsFoundLater() async {
        let bursts = (0..<3).map { burst(count: 2, start: Double($0) * 100) }
        let picker = PhotoBurstPicker(
            burst: bursts[1], startingAt: bursts[1].photos[1].id, bursts: bursts, save: { _ in [] }
        )
        XCTAssertEqual(picker.index, 1)
        XCTAssertEqual([picker.number, picker.total], [2, 3])
        picker.add(bursts + [burst(count: 4, start: 900)])
        XCTAssertEqual(picker.total, 4)
        picker.goToNextBurst()
        XCTAssertEqual(picker.burst, bursts[2])
        XCTAssertEqual([picker.index, picker.number], [0, 3])
        picker.goToNextBurst()
        XCTAssertFalse(picker.hasNextBurst)
        picker.goToNextBurst()
        XCTAssertEqual(picker.burst.photos.count, 4)
    }

    func testAFailureThatANewerFlagReplacedIsNotShown() async {
        let log = SaveLog()
        let picker = makePicker(count: 2, log: log)
        log.failingWrites = [1]
        picker.setFlag(.pick)
        picker.goBack()
        picker.setFlag(.none)
        picker.setFlag(.pick)
        await picker.finishSaving()
        XCTAssertEqual(flags(picker), [.pick, .none])
        XCTAssertEqual(log.saved, ["0 none", "0 pick"])
        XCTAssertNil(picker.failure)
        XCTAssertTrue(picker.canUndo)
    }

    func testAFailureInTheLastBurstKeepsUndoInThisOne() async {
        let bursts = [burst(count: 2), burst(count: 2, start: 100)]
        var writes = 0
        let picker = PhotoBurstPicker(burst: bursts[0], bursts: bursts) { changes in
            writes += 1
            return writes == 1 ? Set(changes.map(\.photo.id)) : []
        }
        picker.setFlag(.pick)
        picker.goToNextBurst()
        picker.setFlag(.reject)
        await picker.finishSaving()
        XCTAssertNotNil(picker.failure, "the lost flag is still reported")
        XCTAssertTrue(picker.canUndo)
        picker.undo()
        XCTAssertEqual(flags(picker), [.none, .none])
        await picker.finishSaving()
    }

    func testUndoAfterAPartlyFailedSaveLeavesTheFailedPhotoAlone() async {
        let log = SaveLog()
        let picker = makePicker(count: 3, log: log)
        log.failing = [picker.burst.photos[2].id]
        picker.pickOnlyCurrent()
        await picker.finishSaving()
        XCTAssertEqual(flags(picker), [.pick, .reject, .none])
        picker.undo()
        await picker.finishSaving()
        XCTAssertEqual(log.saved, ["0 pick", "1 reject", "0 none", "1 none"])
    }

    func testBurstsGrowAndJoinWhilePicking() async {
        let photos = (0..<8).map { makeBurstPhoto(String($0), at: Double($0), library: library) }
        let far = burst(count: 2, start: 900)
        let picker = PhotoBurstPicker(
            burst: PhotoBurst(photos: Array(photos[1...2])), startingAt: photos[2].id,
            bursts: [
                PhotoBurst(photos: Array(photos[1...2])), PhotoBurst(photos: Array(photos[4...5])),
                PhotoBurst(photos: Array(photos[6...7])), far
            ], save: { _ in [] }
        )
        // The open burst gets an earlier photo; the next two become one.
        picker.add([PhotoBurst(photos: Array(photos[0...2])), PhotoBurst(photos: Array(photos[4...7])), far])
        XCTAssertEqual(picker.burst.photos, Array(photos[0...2]))
        XCTAssertEqual(picker.photo, photos[2], "the same photo stays on screen")
        XCTAssertEqual([picker.number, picker.total], [1, 3])
        XCTAssertEqual(picker.visit, 0)
        picker.pickOnlyCurrent()
        XCTAssertEqual(flags(picker), [.reject, .reject, .pick])
        picker.goToNextBurst()
        XCTAssertEqual(picker.burst.photos, Array(photos[4...7]))
        XCTAssertEqual(picker.visit, 1)

        // The open burst turns out to be part of the first one, and a filter
        // leaving a photo out removes nothing.
        picker.add([PhotoBurst(photos: Array(photos[0...6]))])
        XCTAssertEqual(picker.burst.photos, photos, "sorted by time")
        XCTAssertEqual([picker.number, picker.total], [1, 2])
        await picker.finishSaving()
    }

    func testBurstsFoundLaterTakeTheirPlaceInTheGrid() {
        let all = (0..<6).map { burst(count: 2, start: Double($0) * 100) }
        let picker = PhotoBurstPicker(burst: all[2], bursts: [all[2], all[4]], save: { _ in [] })
        picker.add(all)
        XCTAssertEqual([picker.number, picker.total], [3, 6])
        XCTAssertEqual(picker.burst, all[2])
        picker.goToNextBurst()
        XCTAssertEqual(picker.burst, all[3])
        picker.goToNextBurst()
        XCTAssertEqual(picker.burst, all[4])
        picker.goToNextBurst()
        XCTAssertEqual(picker.burst, all[5])
        XCTAssertFalse(picker.hasNextBurst)
    }

    func testABurstFoundWhileAFilterHidesTheOpenOneIsStillOffered() {
        let all = (0..<4).map { burst(count: 2, start: Double($0) * 100) }
        let picker = PhotoBurstPicker(burst: all[1], bursts: [all[0], all[1], all[3]], save: { _ in [] })
        picker.add([all[0], all[2], all[3]])
        XCTAssertEqual([picker.number, picker.total], [2, 4])
        picker.goToNextBurst()
        XCTAssertEqual(picker.burst, all[2])
        picker.add([])
        XCTAssertEqual(picker.total, 4)
    }

    func testZoomOnATappedPointKeepsItUnderTheFinger() {
        let model = PhotoComparisonModel()
        let pane = CGSize(width: 400, height: 300)
        let tapped = CGPoint(x: 260, y: 120)
        model.toggleZoom(at: tapped, fittedImage: pane, pane: pane)
        let offset = model.viewport.offset(fittedImage: pane, pane: pane)
        XCTAssertEqual(200 + (tapped.x - 200) * model.viewport.scale + offset.width, tapped.x, accuracy: 0.001)
        XCTAssertEqual(150 + (tapped.y - 150) * model.viewport.scale + offset.height, tapped.y, accuracy: 0.001)
        model.toggleZoom(at: tapped, fittedImage: pane, pane: pane)
        XCTAssertEqual(model.viewport.scale, 1)
        XCTAssertEqual(model.viewport.offset(fittedImage: pane, pane: pane), .zero)
    }

    // MARK: -

    private func flags(_ picker: PhotoBurstPicker) -> [PhotoFlag] { picker.burst.photos.map(picker.flag(of:)) }

    private func burst(count: Int, start: Double = 0) -> PhotoBurst {
        PhotoBurst(photos: (0..<count).map { makeBurstPhoto(String($0), at: start + Double($0), library: library) })
    }

    private func makePicker(count: Int, log: SaveLog) -> PhotoBurstPicker {
        let burst = burst(count: count)
        return PhotoBurstPicker(burst: burst, bursts: [burst]) { changes in
            await Task.yield()
            log.writes += 1
            if log.failingWrites.contains(log.writes) { return Set(changes.map(\.photo.id)) }
            var failed: Set<PhotoID> = []
            for change in changes {
                if log.failing.contains(change.photo.id) { failed.insert(change.photo.id) } else {
                    log.saved.append("\(change.photo.filename) \(change.flag.rawValue)")
                }
            }
            return failed
        }
    }
}

@MainActor
private final class SaveLog {
    var saved: [String] = []
    var failing: Set<PhotoID> = []
    var writes = 0
    var failingWrites: Set<Int> = []
}

private actor Reads {
    private(set) var ids: [PhotoID] = []
    private(set) var most = 0
    private var active = 0
    func begin(_ id: PhotoID) {
        ids.append(id)
        active += 1
        most = max(most, active)
    }
    func end() { active -= 1 }
}

/// Holds one caller until it is opened.
private actor Gate {
    private var held: CheckedContinuation<Void, Never>?
    private var arrival: CheckedContinuation<Void, Never>?
    func wait() async {
        await withCheckedContinuation {
            held = $0
            arrival?.resume()
            arrival = nil
        }
    }
    func waitUntilReached() async {
        if held == nil { await withCheckedContinuation { arrival = $0 } }
    }
    func open() { held?.resume() }
}

private actor Counter {
    private(set) var value = 0
    func add(_ count: Int) { value += count }
}

private func makeBurstPhoto(_ name: String, at seconds: Double?, library: LibraryID, camera: String = "A") -> PhotoAsset {
    PhotoAsset(
        id: PhotoID(), libraryID: library, relativePath: name,
        fingerprint: FileFingerprint(fileSize: 1, edgeDigest: name),
        metadata: RawMetadata(
            captureDate: seconds.map { Date(timeIntervalSince1970: 1_700_000_000 + $0) }, cameraModel: camera
        ),
        status: .ready, lastSeenAt: Date(timeIntervalSince1970: 1_700_000_000)
    )
}
