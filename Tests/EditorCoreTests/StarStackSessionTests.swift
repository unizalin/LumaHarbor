import PhotoLibraryCore
import XCTest
import simd
@testable import EditorCore
@testable import LumaHarborStackTrial
@testable import RawProcessingCore

/// What the stacking window does between opening and the finished file.
@MainActor
final class StarStackSessionTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("StarStackSessionTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        try FileManager.default.removeItem(at: folder)
    }

    /// Counts the photos read at full size, and can hold one up.
    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        private var free: Int?
        private var waiting = 0
        private let gate = DispatchSemaphore(value: 0)
        var loads: Int { lock.withLock { count } }
        var isHolding: Bool { lock.withLock { waiting > 0 } }
        func holdUp(after loads: Int = 0) { lock.withLock { free = loads } }
        func goOn() {
            for _ in 0..<lock.withLock({ free = nil; defer { waiting = 0 }; return waiting }) { gate.signal() }
        }
        func load() {
            let waits = lock.withLock {
                count += 1
                guard let left = free else { return false }
                free = max(0, left - 1)
                if left == 0 { waiting += 1 }
                return left == 0
            }
            if waits { gate.wait() }
        }
    }

    /// Every night of these tests is the same one, and drawing it takes long.
    private final class Drawn: @unchecked Sendable {
        static let shared = Drawn()
        private let lock = NSLock()
        private var images: [String: StackImage] = [:]

        func image(_ scene: NightScene, _ index: Int, stars: Bool) -> StackImage {
            lock.withLock {
                let key = "\(scene.frames) \(index) \(stars)"
                if let known = images[key] { return known }
                let image = scene.render(index, stars: stars)
                images[key] = image
                return image
            }
        }
    }

    private struct Reader: StackFrameReading {
        let scene: NightScene
        let log: Log
        var cloudy: Set<Int> = []
        var findsSky = true
        var breaks = false

        private func index(_ url: URL) -> Int { Int(url.deletingPathExtension().lastPathComponent.dropFirst(3))! }

        func metadata(of url: URL) throws -> RawMetadata {
            RawMetadata(
                pixelWidth: scene.width, pixelHeight: scene.height, captureDate: Date(timeIntervalSince1970: 1_800_000_000 + Double(index(url)) * 22),
                cameraModel: "ILCE-7M4", isoSpeed: 3200, shutterSpeed: 20, focalLengthMillimeters: 20
            )
        }
        func isStacked(_ url: URL) -> Bool { false }
        func frame(at url: URL, halfSize: Bool) throws -> StackImage {
            if !halfSize {
                log.load()
                if breaks { throw RawDecodingError.corruptedFile(path: url.path) }
            }
            let image = Drawn.shared.image(scene, index(url), stars: !cloudy.contains(index(url)))
            return halfSize ? image.shrunk(by: 2) : image.copy()
        }
        func origin(of url: URL) throws -> LinearDNG.Origin {
            LinearDNG.Origin(metadata: try metadata(of: url), white: SIMD2(0.38, 0.38), baselineExposure: 0.4)
        }
        func sky(in url: URL) async throws -> StackPlane? {
            guard findsSky else { return nil }
            let w = scene.width / 2, h = scene.height / 2
            return StackPlane(width: w, height: h, pixels: (0..<w * h).map { scene.isGround($0 % w * 2, $0 / w * 2) ? 0 : 1 })
        }
    }

    private let log = Log()

    private func reader(_ count: Int) -> Reader {
        Reader(scene: NightScene(width: 480, height: 320, frames: count, seconds: 90, starCount: 1100, lines: []), log: log)
    }

    private func photo(_ index: Int, copyOf original: PhotoID? = nil) -> (photo: PhotoAsset, url: URL) {
        let asset = PhotoAsset(
            id: PhotoID(), libraryID: LibraryID(), relativePath: "DSC\(index).ARW",
            fingerprint: FileFingerprint(fileSize: 1, edgeDigest: "\(index)"), variantOf: original
        )
        return (asset, folder.appendingPathComponent("DSC\(index).ARW"))
    }

    private func session(_ count: Int, _ reader: Reader? = nil) async -> StarStackSession {
        let session = StarStackSession(
            photos: (0..<count).map { photo($0) }, stacker: StarStacker(reader: reader ?? self.reader(count)), previewBytes: 4_000_000
        )
        await session.analyse()
        await session.waitUntilIdle()
        return session
    }

    private func files() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() }

    func testItShowsTheResultOfEveryChoiceBeforeAnythingIsWritten() async throws {
        let session = await session(5)
        XCTAssertEqual(session.phase, .ready)
        XCTAssertEqual(session.reference?.lastPathComponent, "DSC2.ARW")
        XCTAssertEqual(session.shared(\.shutterSpeed), 20)
        XCTAssertNotNil(session.small.single)
        let first = try XCTUnwrap(session.small.stacked)
        session.product = .trails
        await session.waitUntilIdle()
        XCTAssertFalse(first === session.small.stacked)
        XCTAssertEqual(log.loads, 0)
        XCTAssertEqual(try files(), [])
    }

    func testDiscardedPreviewsCanBeMadeAgainWithoutWritingAFile() async throws {
        let session = await session(4)
        session.showsFullSize = true
        await session.waitUntilIdle()
        XCTAssertNotNil(session.small.stacked)
        XCTAssertNotNil(session.full.stacked)

        session.discardPreviews()
        XCTAssertNil(session.small.single)
        XCTAssertNil(session.small.stacked)
        XCTAssertNil(session.full.single)
        XCTAssertNil(session.full.stacked)
        XCTAssertEqual(session.phase, .ready)

        session.restorePreviews()
        await session.waitUntilIdle()
        XCTAssertNotNil(session.small.stacked)
        XCTAssertNotNil(session.full.stacked)
        XCTAssertEqual(try files(), [])
    }

    func testBackgroundExpirationCancelsTheStackAndAllowsASecondAttempt() async throws {
        let session = await session(4)
        let activity = NightSkyBackgroundWork(begin: { _ in nil }, keepAwake: { _ in })
        XCTAssertTrue(activity.start(keepingAwake: true, onExpiration: session.stop))
        session.start()
        session.discardPreviews()
        activity.didEnterBackground()
        await session.waitForStacking()
        activity.finish()
        XCTAssertEqual(session.phase, .ready)
        XCTAssertEqual(try files(), [])
        XCTAssertFalse(session.isStopping)
        session.restorePreviews()
        XCTAssertTrue(activity.start(keepingAwake: true, onExpiration: session.stop))
        session.start()
        await session.waitForStacking()
        activity.finish()
        guard case .finished = session.phase else { return XCTFail("\(session.phase)") }
        XCTAssertEqual(try files().count, 1)
    }

    func testTheFullSizePictureIsTheOneThatIsSaved() async throws {
        let session = await session(4)
        session.showsFullSize = true
        await session.waitUntilIdle()
        XCTAssertEqual(session.full.single?.width, 480)
        XCTAssertEqual(session.full.stacked?.width, 480)
        XCTAssertNil(session.progress)
        let loads = log.loads
        var finished: StarStackOutcome?
        session.didFinish = { finished = $0 }
        let name = session.fileName
        session.start()
        await session.waitUntilIdle()
        XCTAssertEqual(log.loads, loads, "Nothing is stacked twice")
        XCTAssertEqual(finished?.frameCount, 4)
        XCTAssertEqual(session.phase, finished.map { .finished($0) })
        XCTAssertEqual(try files(), [name + ".dng"])
        XCTAssertNil(session.full.stacked, "The memory is free again")
    }

    /// Going back to a choice once gave the work that its change had stopped.
    func testAChoiceTakenBackIsStackedAgain() async throws {
        for looksAtIt in [true, false] {
            let session = await session(4)
            // The first photo is the single one beside the stack.
            log.holdUp(after: 1)
            session.showsFullSize = true
            while !log.isHolding { try await Task.sleep(for: .milliseconds(5)) }
            if !looksAtIt { session.showsFullSize = false }
            session.cleans = false
            session.cleans = true
            log.goOn()
            await session.waitUntilIdle()
            if looksAtIt { XCTAssertNotNil(session.full.stacked) }
            session.start()
            await session.waitUntilIdle()
            guard case .finished = session.phase else { return XCTFail("\(session.phase), \(looksAtIt)") }
        }
        XCTAssertEqual(try files().count, 2)
    }

    func testTheFullSizeShowsNoPhotoThatWasTakenOut() async throws {
        let session = await session(4)
        session.showsFullSize = true
        await session.waitUntilIdle()
        XCTAssertNotNil(session.full.single)
        for item in session.items { session.setChosen(false, item) }
        await session.waitUntilIdle()
        XCTAssertNil(session.full.single)
        for item in session.items { session.setChosen(true, item) }
        await session.waitUntilIdle()
        XCTAssertNotNil(session.full.single)
        XCTAssertNotNil(session.full.stacked)
    }

    /// The full size once kept the picture of the choice before.
    func testTheFullSizeForgetsThePictureOfAnotherChoice() async throws {
        let session = await session(4)
        session.showsFullSize = true
        await session.waitUntilIdle()
        let first = try XCTUnwrap(session.full.stacked)

        // The picture is fine when only the folder is not.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        session.start()
        await session.waitUntilIdle()
        XCTAssertEqual(session.problem, .folderNotWritable(path: folder.path))
        XCTAssertNil(session.progress)
        XCTAssertTrue(session.full.stacked === first)
        XCTAssertNotNil(session.folderProblem)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        let loads = log.loads
        session.useFolder(folder)
        await session.waitUntilIdle()
        XCTAssertNil(session.folderProblem)
        XCTAssertTrue(session.full.stacked === first)
        XCTAssertEqual(log.loads, loads, "Nothing is stacked twice")

        session.cleans = false
        XCTAssertNil(session.full.stacked)
        await session.waitUntilIdle()
        XCTAssertNotNil(session.full.stacked)
        for item in session.items { session.setChosen(false, item) }
        await session.waitUntilIdle()
        XCTAssertNil(session.full.stacked)

        for item in session.items { session.setChosen(true, item) }
        await session.waitUntilIdle()
        XCTAssertNotNil(session.full.stacked)
        session.start()
        session.stop()
        XCTAssertNil(session.full.stacked)
        await session.waitUntilIdle()
        XCTAssertFalse(session.showsFullSize)
        XCTAssertNil(session.full.stacked)
    }

    /// The folder was wrong before the picture at 100% was ready.
    func testAnotherFolderGoesOnWithTheFullSize() async throws {
        let session = await session(4)
        log.holdUp(after: 1)
        session.showsFullSize = true
        while !log.isHolding { try await Task.sleep(for: .milliseconds(5)) }
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        session.start()
        while session.problem == nil { try await Task.sleep(for: .milliseconds(5)) }
        log.goOn()
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        session.useFolder(folder)
        await session.waitUntilIdle()
        XCTAssertNil(session.problem)
        XCTAssertNotNil(session.full.stacked)
    }

    /// A drive that fell asleep answers late, and nobody waits for it any more.
    func testAClosedWindowKeepsNoPicturesForASlowDrive() async throws {
        try await close(during: "the look at the folder") { $0.useFolder($1) }
        try await close(during: "the start of the work") { session, _ in session.start() }
    }

    private func close(during step: String, _ begin: (StarStackSession, URL) -> Void) async throws {
        let slow = Log()
        let stacker = StarStacker(reader: reader(4)) { _ in slow.load(); return nil }
        let session = StarStackSession(photos: (0..<4).map { photo($0) }, stacker: stacker, previewBytes: 4_000_000)
        await session.analyse()
        await session.waitUntilIdle()
        session.useFolder(folder)
        await session.waitUntilIdle()
        weak var picture = session.small.single?.image
        XCTAssertNotNil(picture)
        slow.holdUp()
        begin(session, folder)
        while !slow.isHolding { try await Task.sleep(for: .milliseconds(5)) }
        session.close()
        for _ in 0..<4000 where picture != nil { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertNil(picture, "The analysis is still in memory after \(step)")
        slow.goOn()
        await session.waitUntilIdle()
    }

    /// Cancel can come when the file is there already.
    func testCancelAtTheVeryEndLeavesNoButtonOff() async throws {
        let session = await session(4)
        session.start()
        while session.progress?.step != .saving, session.phase == .stacking { await Task.yield() }
        // The session cannot hear that the file is there while this waits.
        for _ in 0..<60_000 {
            guard try files().allSatisfy({ !$0.hasSuffix(".dng") }) else { break }
            usleep(500)
        }
        session.stop()
        XCTAssertTrue(session.isStopping)
        await session.waitUntilIdle()
        XCTAssertFalse(session.isStopping)
        guard case .finished = session.phase else { return XCTFail("\(session.phase)") }
    }

    func testLeftOutPhotosAndTooFewPhotos() async throws {
        var reader = reader(6)
        reader.cloudy = [1]
        let session = await session(6, reader)
        XCTAssertEqual(session.items.map(\.skipReason), [nil, .fewStars, nil, nil, nil, nil])
        XCTAssertEqual(session.chosen.count, 5)
        session.setChosen(true, session.items[1])
        XCTAssertEqual(session.chosen.count, 5, "Its place in the sky is unknown")
        for item in session.items.prefix(5) { session.setChosen(false, item) }
        await session.waitUntilIdle()
        XCTAssertEqual(session.chosen.count, 1)
        XCTAssertNil(session.small.stacked)
        XCTAssertFalse(session.canStart)
        session.start()
        XCTAssertEqual(session.phase, .ready)
        for item in session.items { session.setChosen(true, item) }
        await session.waitUntilIdle()
        XCTAssertNotNil(session.small.stacked)
        XCTAssertTrue(session.canStart)
    }

    func testWithoutEnoughStarsNothingCanBeStacked() async throws {
        var reader = reader(4)
        reader.cloudy = [0, 1, 2, 3]
        let session = await session(4, reader)
        XCTAssertEqual(session.phase, .failed(.tooFewPhotos(usable: 0)))
    }

    func testStoppingLeavesNoFileAndGoesBackToTheChoices() async throws {
        let session = await session(4)
        log.holdUp(after: 2)
        session.start()
        XCTAssertEqual(session.phase, .stacking)
        while !log.isHolding || session.progress == nil { try await Task.sleep(for: .milliseconds(5)) }
        let progress = session.progress
        session.stop()
        XCTAssertTrue(session.isStopping)
        XCTAssertEqual(session.progress, progress, "The bar does not jump back")
        log.goOn()
        await session.waitUntilIdle()
        XCTAssertFalse(session.isStopping)
        XCTAssertEqual(session.phase, .ready)
        XCTAssertNil(session.problem)
        XCTAssertNil(session.progress)
        XCTAssertEqual(try files(), [])
        // The same choice works afterwards.
        session.start()
        await session.waitUntilIdle()
        XCTAssertEqual(try files().count, 1)
    }

    func testAnUnreadablePhotoIsNamedAndTheUserCanTryAgain() async throws {
        var reader = reader(4)
        reader.breaks = true
        let session = await session(4, reader)
        session.start()
        await session.waitUntilIdle()
        XCTAssertEqual(session.phase, .ready)
        guard case .unreadable = session.problem else { return XCTFail("\(String(describing: session.problem))") }
        XCTAssertEqual(try files(), [])
    }

    func testAFolderThatIsReadOnlyIsNoticedBeforeTheWork() async throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        let session = await session(4)
        await session.waitUntilIdle()
        XCTAssertEqual(session.folderProblem, .folderNotWritable(path: folder.path))
        XCTAssertFalse(session.canStart)

        let other = FileManager.default.temporaryDirectory.appendingPathComponent("StarStackSessionTests-other-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: other) }
        session.useFolder(other)
        await session.waitUntilIdle()
        XCTAssertNil(session.folderProblem)
        XCTAssertFalse(session.isBesidePhotos)
        let name = session.fileName
        session.start()
        await session.waitUntilIdle()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: other.path), [name + ".dng"])
    }

    func testNamesOfTheFile() async throws {
        let session = await session(4)
        let night = session.fileName
        XCTAssertTrue(night.hasPrefix("DSC2-"), night)
        session.product = .trails
        XCTAssertNotEqual(session.fileName, night)
        session.typedName = " .Night/2026: one.DNG "
        XCTAssertEqual(session.fileName, "Night-2026- one")
        session.typedName = ". .hidden"
        XCTAssertEqual(session.fileName, "hidden")
        session.typedName = "  "
        XCTAssertFalse(session.canStart)
        session.typedName = nil
        await session.waitUntilIdle()
    }

    func testAVirtualCopyIsTheSamePhoto() {
        let original = photo(0)
        let session = StarStackSession(photos: [original, photo(0, copyOf: original.photo.id), photo(1)], stacker: StarStacker(reader: reader(2)))
        XCTAssertEqual(session.items.map(\.id), [original.photo.id, session.items[1].id])
        XCTAssertEqual(session.items.count, 2)
    }

    /// A drive that wakes up answers late. Cancel must not wait for the whole work.
    func testCancelBeforeTheWorkBeginsStartsNothing() async throws {
        let session = await session(4)
        session.start()
        session.stop()
        await session.waitUntilIdle()
        XCTAssertEqual(session.phase, .ready)
        XCTAssertEqual(log.loads, 0)
        XCTAssertEqual(try files(), [])
    }

    func testClosingStopsTheWork() async throws {
        let session = await session(4)
        log.holdUp()
        session.start()
        while log.loads == 0 { try await Task.sleep(for: .milliseconds(5)) }
        session.close()
        log.goOn()
        await session.waitUntilIdle()
        XCTAssertEqual(try files(), [])
    }

    func testWithoutAHorizonTheGroundFollowsTheStars() async throws {
        var reader = reader(4)
        reader.findsSky = false
        let session = await session(4, reader)
        XCTAssertFalse(session.findsGround)
        func pixels() throws -> [Float] { try XCTUnwrap(session.small.stacked).image.light().pixels }
        let separate = try pixels()
        session.keepsGround = false
        await session.waitUntilIdle()
        let together = try pixels()
        XCTAssertTrue(separate == together, "There is nothing to keep apart")
        XCTAssertTrue(session.canStart)

        // With a horizon the choice changes the ground and nothing else.
        let other = await self.session(4)
        XCTAssertTrue(other.findsGround)
        let still = try XCTUnwrap(other.small.stacked).image.light().pixels
        other.keepsGround = false
        await other.waitUntilIdle()
        let moving = try XCTUnwrap(other.small.stacked).image.light().pixels
        XCTAssertFalse(still == moving)
    }
}
