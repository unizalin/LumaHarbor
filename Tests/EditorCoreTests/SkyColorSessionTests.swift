import CoreGraphics
import Localization
import XCTest
import os
import simd
@testable import EditorCore
@testable import LumaHarborStackTrial
@testable import RawProcessingCore

/// What the window for the colours of a stack does between opening and the new
/// file, and when the editor has a map of the stars.
@MainActor
final class SkyColorSessionTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("SkyColorSessionTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        try FileManager.default.removeItem(at: folder)
    }

    // MARK: - A made-up stack

    private enum Night {
        static let width = 480, height = 320
        /// The Swan, high in the sky.
        static let view: SkyView = {
            let ahead = StarCatalog.direction(ascension: 300, declination: 32), right = simd_normalize(simd_cross(ahead, SIMD3(0, 0, 1)))
            return SkyView(width: width, height: height, turn: simd_double3x3(rows: [right, simd_cross(ahead, right), ahead]), focal: 266.7, second: 0, fourth: 0)
        }()
        static let image = MadeUpSky.stack(view, catalog: .shared, sun: SIMD3(0.8, 1, 1.5))
        /// The clock of the camera, without a zone.
        static let taken = ISO8601DateFormatter().date(from: "2026-11-01T01:30:00Z")!
    }

    /// - Parameter millimeters: 20 mm fit the view.
    private func stack(_ name: String = "A-stack", kind: LinearDNG.Kind = .stars, millimeters: Double? = 20, notes: SkyNotes = SkyNotes()) throws -> URL {
        let url = folder.appendingPathComponent(name + ".dng")
        // Written in the current zone, as cameras have no other.
        let wall = Night.taken.addingTimeInterval(-Double(TimeZone.current.secondsFromGMT(for: Night.taken)))
        let metadata = RawMetadata(pixelWidth: Night.width, pixelHeight: Night.height, captureDate: wall, cameraModel: "ILCE-7M4", focalLengthMillimeters: millimeters)
        try LinearDNG.write(
            Night.image, origin: .init(metadata: metadata, white: SIMD2(0.38, 0.38), baselineExposure: 0, notes: notes), frameCount: 12, kind: kind, to: url
        )
        return url
    }

    private struct Reader: StackFrameReading {
        func metadata(of url: URL) throws -> RawMetadata { RawMetadata() }
        func isStacked(_ url: URL) -> Bool { true }
        func frame(at url: URL, halfSize: Bool) throws -> StackImage { throw RawDecodingError.corruptedFile(path: url.path) }
        func origin(of url: URL) throws -> LinearDNG.Origin { throw RawDecodingError.corruptedFile(path: url.path) }
        func sky(in url: URL) async throws -> StackPlane? { nil }
    }

    /// The colour in the middle of the file stands for the picture.
    private struct Renderer: PreviewRendering {
        func render(_ request: PreviewRequest) async throws -> PreviewImage {
            let file = try StackedFile(request.url)
            var pixel = [UInt16](repeating: 0, count: 3)
            guard pixel.withUnsafeMutableBufferPointer({ file.read(x: 240, y: 160, width: 1, height: 1, into: $0.baseAddress!) }) else { throw StarStackError.writeFailed }
            var bytes = pixel.map { UInt8(clamping: Int($0) / 64) } + [255]
            let context = try XCTUnwrap(CGContext(
                data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ))
            return PreviewImage(cgImage: try XCTUnwrap(context.makeImage()), pixelSize: CGSize(width: 1, height: 1))
        }
    }

    private func session(
        _ url: URL, taste: SkyColorSession.Taste = .init(), journey: SkyColorSession.Journey? = nil, willRecognize: @escaping @Sendable () -> Void = {},
        freeBytes: @escaping @Sendable (URL) -> Int64? = { _ in 1 << 40 }
    ) -> SkyColorSession {
        var recognizer = SkyRecognizer()
        recognizer.steps = [1]
        recognizer.willBegin = willRecognize
        return SkyColorSession(
            url: url, renderer: Renderer(), taste: taste, journey: journey,
            cleaner: CleanSky(reader: Reader(), freeBytes: freeBytes, sizes: CleanSkyPainter.PartSizes(look: 128, clouds: 96, finish: 192)),
            recognizer: recognizer, pause: .milliseconds(1)
        )
    }

    private func opened(_ url: URL, journey: SkyColorSession.Journey? = nil) async -> SkyColorSession {
        let session = session(url, journey: journey)
        await session.open()
        return session
    }

    private func files() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() }

    private let sky = "A" + L10n.t("-sky") + ".dng"

    // MARK: - The window

    func testItShowsTheMapAndBothPicturesBeforeAnythingIsSaved() async throws {
        let url = try stack(), before = try Data(contentsOf: url), session = await opened(url)
        XCTAssertEqual(session.phase, .ready)
        XCTAssertNotNil(session.sky)
        guard case .knownStars(let count) = session.white?.source else { return XCTFail("\(String(describing: session.white))") }
        XCTAssertGreaterThan(count, 30)
        XCTAssertEqual(try XCTUnwrap(session.white).factors.x, 1.25, accuracy: 0.05)
        XCTAssertEqual(try XCTUnwrap(session.white).factors.z, 0.667, accuracy: 0.03)
        XCTAssertTrue(try XCTUnwrap(session.chart).marks.count > 3)
        XCTAssertTrue(session.isWorking)
        await session.waitUntilIdle()
        XCTAssertFalse(session.isWorking)
        XCTAssertNotNil(session.before)
        XCTAssertNotNil(session.after)
        XCTAssertNil(session.problem)
        XCTAssertNil(session.folderProblem)
        XCTAssertTrue(session.canSave)
        XCTAssertEqual(session.fileName + ".dng", sky)
        XCTAssertEqual(try files(), ["A-stack.dng"])
        XCTAssertEqual(try Data(contentsOf: url), before)
        await session.closeAndWait()
    }

    func testTheSavedFileIsTheOneThatWasSeen() async throws {
        let url = try stack(), before = try Data(contentsOf: url), session = await opened(url)
        await session.waitUntilIdle()
        var finished: [(URL, PhotoAdjustments)] = []
        session.didFinish = { finished.append(($0, $1)) }
        session.save()
        XCTAssertEqual(session.phase, .saving)
        await session.waitUntilIdle()
        XCTAssertEqual(finished.count, 1)
        XCTAssertEqual(try files(), [sky, "A-stack.dng"].sorted())
        XCTAssertEqual(session.phase, .finished(try XCTUnwrap(finished.first).0))
        XCTAssertGreaterThan(finished[0].1.exposure, 0, "The new file starts bright")
        XCTAssertEqual(StackKind(finished[0].0), .clean)
        XCTAssertEqual(SkyNotes(finished[0].0), SkyNotes(url))
        // Its bright stars lost light, and it is recognised all the same.
        let (first, second) = (try NightSkyPhoto(url), try NightSkyPhoto(finished[0].0))
        let sky = try XCTUnwrap(first.recognize(SkyNotes(url))), same = try XCTUnwrap(second.recognize(SkyNotes(url)))
        XCTAssertGreaterThan(simd_dot(sky.view.middle, same.view.middle), cos(0.1 * .pi / 180))
        let brightest = first.lights.prefix(12).map(\.place)
        let still = second.lights.prefix(8).count { light in brightest.contains { simd_distance($0, light.place) < 2 } }
        XCTAssertGreaterThanOrEqual(still, 7)
        XCTAssertEqual(try Data(contentsOf: url), before)
        // A second one gets a number and replaces nothing.
        let again = await opened(url)
        again.save()
        await again.waitUntilIdle()
        XCTAssertEqual(try files().count, 3)
    }

    func testAVersionSetsTheSlidersAndEachCanBeChanged() async throws {
        let session = await opened(try stack())
        XCTAssertEqual(session.version, .ultimate)
        XCTAssertEqual([session.skyLight, session.faintStars, session.starLight], [0.98, 0.05, 0.4])
        await session.waitUntilIdle()
        session.starLight = 0.7
        XCTAssertEqual(session.version, .ultimate, "A changed slider leaves the version alone")
        session.version = .natural
        XCTAssertEqual([session.skyLight, session.faintStars, session.starLight], [0.92, 0.3, 1])
        XCTAssertTrue(session.isWorking)
        session.starLight = 0.6
        XCTAssertFalse(session.showsAllStars)
        session.bringBackAllStars()
        XCTAssertTrue(session.showsAllStars)
        XCTAssertEqual(session.skyLight, 0.92)
        await session.closeAndWait()
    }

    func testTheNewFileStartsWithTheChosenVersion() async throws {
        var results: [SkyVersion: PhotoAdjustments] = [:]
        for version in SkyVersion.allCases {
            let session = await opened(try stack("\(version.rawValue)-stack"))
            session.version = version
            session.didFinish = { results[version] = $1 }
            session.save()
            await session.waitUntilIdle()
        }
        let (natural, ultimate) = (try XCTUnwrap(results[.natural]), try XCTUnwrap(results[.ultimate]))
        XCTAssertEqual([natural.contrast, natural.vibrance, natural.presence.texture], [0, 0, -10])
        XCTAssertEqual([ultimate.contrast, ultimate.vibrance, ultimate.presence.texture], [6, 14, -35])
    }

    /// Both have the same pixels when the sliders are moved to the same places,
    /// but not the same brightness, so the picture has to change.
    func testAVersionWithTheSamePixelsIsAnotherPicture() async throws {
        let session = await opened(try stack())
        await session.waitUntilIdle()
        session.version = .natural
        (session.skyLight, session.faintStars, session.starLight) = (0.98, 0.05, 0.4)
        XCTAssertTrue(session.isWorking)
        await session.waitUntilIdle()
        var saved: PhotoAdjustments?
        session.didFinish = { saved = $1 }
        session.save()
        await session.waitUntilIdle()
        XCTAssertEqual(saved?.presence.texture, -10)
    }

    func testTheTasteOfTheUserIsKept() async throws {
        let taste = SkyColorSession.Taste(.natural, faintStars: 0.4, starLight: 0.6)
        let session = session(try stack(), taste: taste)
        XCTAssertEqual([session.skyLight, session.faintStars, session.starLight], [0.92, 0.4, 0.6])
        XCTAssertEqual(session.taste, taste)
        XCTAssertEqual(try JSONDecoder().decode(SkyColorSession.Taste.self, from: JSONEncoder().encode(taste)), taste)
        XCTAssertEqual(SkyColorSession.Taste(.ultimate, faintStars: 3, starLight: 0).starLight, 0.1)
        let odd = SkyColorSession.Taste(.natural, faintStars: .nan, starLight: .infinity)
        XCTAssertEqual([odd.faintStars, odd.starLight], [0.3, 1])
        func stored(_ text: String) throws -> SkyColorSession.Taste { try JSONDecoder().decode(SkyColorSession.Taste.self, from: Data(text.utf8)) }
        let damaged = try stored(#"{"version":"ultimate","faintStars":1e308,"starLight":0}"#)
        XCTAssertEqual([damaged.faintStars, damaged.starLight], [1, 0.1])
        XCTAssertEqual(try stored(#"{"version":"natural"}"#), SkyColorSession.Taste(.natural))
        // What the Mac keeps has no sky light, and a damaged one is put right.
        XCTAssertNil(try stored(#"{"version":"natural"}"#).skyLight)
        XCTAssertEqual(try stored(#"{"version":"natural","skyLight":7}"#).skyLight, 1)
        XCTAssertEqual(SkyColorSession.Taste(.natural, skyLight: .nan).skyLight, 0.92)
        XCTAssertThrowsError(try stored(#"{"version":"unknown"}"#))
        await session.closeAndWait()
    }

    func testIPadRestoresTheVersionAndEverySliderFromTheSharedKey() async throws {
        let first = session(try stack())
        first.version = .natural
        (first.skyLight, first.faintStars, first.starLight) = (0.61, 0.42, 0.73)
        let encoded = try JSONEncoder().encode(first.tasteIncludingSkyLight)
        let taste = try JSONDecoder().decode(SkyColorSession.Taste.self, from: encoded)
        let reopened = session(try stack("B-stack"), taste: taste)
        XCTAssertEqual(SkyColorSession.Taste.storageKey, "skyTaste")
        XCTAssertEqual(reopened.version, .natural)
        XCTAssertEqual([reopened.skyLight, reopened.faintStars, reopened.starLight], [0.61, 0.42, 0.73])
        await first.closeAndWait()
        await reopened.closeAndWait()
    }

    func testDisplayImagesCanBeReleasedAndRebuiltFromTheSamePreparedFile() async throws {
        let session = await opened(try stack())
        await session.waitUntilIdle()
        let files = try FileManager.default.contentsOfDirectory(atPath: session.workFolder.path)
        XCTAssertNotNil(session.before)
        XCTAssertNotNil(session.after)
        session.discardPreviews()
        XCTAssertNil(session.before)
        XCTAssertNil(session.after)
        XCTAssertTrue(session.canSave)
        session.restorePreviews()
        await session.waitUntilIdle()
        XCTAssertNotNil(session.before)
        XCTAssertNotNil(session.after)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: session.workFolder.path), files)
        await session.closeAndWait()
    }

    /// Like on an iPad that puts the app to sleep in the middle of saving.
    func testSavingWithoutPicturesCanBeStoppedAndTriedAgain() async throws {
        let stack = try stack()
        let session = await opened(stack)
        await session.waitUntilIdle()
        session.discardPreviews()
        session.save()
        session.stopSaving()
        await session.waitForSaving()
        XCTAssertEqual(session.phase, .ready)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: stack.deletingLastPathComponent().path).filter { $0.hasSuffix("dng") }.count, 1)
        session.restorePreviews()
        await session.waitUntilIdle()
        XCTAssertNotNil(session.after)
        session.save()
        await session.waitForSaving()
        guard case .finished(let url) = session.phase else { return XCTFail("\(session.phase)") }
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        await session.closeAndWait()
    }

    func testOnlyTheLastChoiceIsWorkedOutAndSaved() async throws {
        let session = await opened(try stack())
        await session.waitUntilIdle()
        let first = session.after
        for value in stride(from: 0.9, through: 0.1, by: -0.2) { session.faintStars = value }
        session.calibrates = false
        XCTAssertTrue(session.isWorking)
        session.save()
        await session.waitUntilIdle()
        guard case .finished(let url) = session.phase else { return XCTFail("\(session.phase)") }
        XCTAssertFalse(first === session.after)
        // The same choices in a new window give the same file.
        let other = await opened(try stack("B-stack"))
        (other.faintStars, other.calibrates) = (session.faintStars, false)
        other.save()
        await other.waitUntilIdle()
        guard case .finished(let same) = other.phase else { return XCTFail("\(other.phase)") }
        XCTAssertEqual(try Data(contentsOf: url), try Data(contentsOf: same))
    }

    func testWithoutKnownStarsTheColourIsAGuessAndSavingStillWorks() async throws {
        let session = await opened(try stack(millimeters: nil))
        XCTAssertEqual(session.phase, .ready)
        XCTAssertNil(session.sky)
        XCTAssertNil(session.chart)
        guard case .allStars = session.white?.source else { return XCTFail("\(String(describing: session.white))") }
        XCTAssertTrue(session.canSave)
        await session.closeAndWait()
    }

    func testFilesThatAreNoStackOfStarsAreRefused() async throws {
        for (kind, problem) in [(LinearDNG.Kind.trails, SkyColorSession.Problem.trails), (.clean, .alreadyClean)] {
            let session = await opened(try stack("\(kind)", kind: kind))
            XCTAssertEqual(session.phase, .failed(problem))
            XCTAssertFalse(session.canSave)
        }
        let photo = folder.appendingPathComponent("photo.jpg")
        try Data("nothing".utf8).write(to: photo)
        let session = await opened(photo)
        XCTAssertEqual(session.phase, .failed(.notAStack))
        session.save()
        XCTAssertEqual(session.phase, .failed(.notAStack))
        // One that is gone is named, and not called something else.
        let gone = folder.appendingPathComponent("gone.dng"), missing = await opened(gone)
        XCTAssertEqual(missing.phase, .failed(.file(.unreadable(path: gone.path))))
        // A stack that was only copied in part is a stack all the same.
        let part = folder.appendingPathComponent("part.dng")
        try Data(contentsOf: stack()).prefix(200_000).write(to: part)
        let damaged = await opened(part)
        XCTAssertEqual(damaged.phase, .failed(.file(.unreadable(path: part.path))))
    }

    // MARK: - Leaving

    func testCancellingLeavesNothingBehind() async throws {
        let working = await opened(try stack())
        XCTAssertTrue(working.isWorking)
        working.save()
        await working.closeAndWait()
        XCTAssertEqual(try files(), ["A-stack.dng"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: working.workFolder.path))

        let saving = await opened(try stack())
        await saving.waitUntilIdle()
        saving.save()
        saving.stopSaving()
        XCTAssertEqual(saving.phase, .ready)
        await saving.waitUntilIdle()
        XCTAssertTrue(saving.canSave)
        XCTAssertTrue(FileManager.default.fileExists(atPath: saving.workFolder.path))
        await saving.closeAndWait()
        XCTAssertEqual(try files().filter { $0.hasPrefix(".") }, [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: saving.workFolder.path))
    }

    /// Holds the work back when it writes into the folder of the photos.
    private final class Gate: @unchecked Sendable {
        private let lock = NSLock(), opening = DispatchSemaphore(value: 0)
        private var isClosed = false, waiting = 0
        var count: Int { lock.withLock { waiting } }
        func close() { lock.withLock { isClosed = true } }
        func open() {
            let count = lock.withLock { isClosed = false; return waiting }
            for _ in 0..<count { opening.signal() }
        }
        func pass() {
            guard lock.withLock({ if isClosed { waiting += 1 }; return isClosed }) else { return }
            opening.wait()
        }
    }

    func testSavingAgainWaitsForTheOneThatWasStopped() async throws {
        let gate = Gate(), folder = try XCTUnwrap(folder), url = try stack()
        let session = session(url, freeBytes: { if $0.path == folder.path { gate.pass() }; return 1 << 40 })
        await session.open()
        await session.waitUntilIdle()
        try await Task.sleep(for: .milliseconds(50))
        gate.close()
        session.save()
        for _ in 0..<500 where gate.count == 0 { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(gate.count, 1)
        session.stopSaving()
        var phases: [SkyColorSession.Phase] = [], finished = 0
        let watching = session.$phase.sink { phases.append($0) }
        session.didFinish = { _, _ in finished += 1 }
        session.save()
        gate.open()
        await session.waitUntilIdle()
        watching.cancel()
        XCTAssertEqual(phases.count, 3, "\(phases)")
        XCTAssertEqual(phases.prefix(2), [.ready, .saving], "The end of the first one changes nothing")
        XCTAssertEqual(finished, 1)
        XCTAssertEqual(try files(), [sky, "A-stack.dng"].sorted())
    }

    /// The window takes a moment to go away, and its buttons still work then.
    func testNothingIsSavedAfterClosing() async throws {
        let session = await opened(try stack())
        await session.waitUntilIdle()
        XCTAssertTrue(session.canSave)
        session.didFinish = { _, _ in XCTFail("The user cancelled") }
        session.close()
        XCTAssertFalse(session.canSave)
        session.save()
        XCTAssertEqual(session.phase, .ready)
        await session.closeAndWait()
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(try files(), ["A-stack.dng"])
    }

    func testClosingWhileItStillReadsLeavesNothingBehind() async throws {
        let gate = Gate(), session = session(try stack(), willRecognize: { gate.pass() })
        gate.close()
        let opening = Task { await session.open() }
        for _ in 0..<2000 where gate.count == 0 { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(gate.count, 1)
        session.close()
        gate.open()
        await session.closeAndWait()
        await opening.value
        XCTAssertEqual(session.phase, .reading)
        XCTAssertNil(session.sky)
        XCTAssertFalse(FileManager.default.fileExists(atPath: session.workFolder.path))
        // The window can go away and come back before it is closed.
        let again = self.session(try stack("B-stack")), stopped = Task { await again.open() }
        stopped.cancel()
        await stopped.value
        XCTAssertEqual(again.phase, .reading)
        await again.open()
        XCTAssertEqual(again.phase, .ready)
        await again.closeAndWait()
        XCTAssertFalse(FileManager.default.fileExists(atPath: again.workFolder.path))
    }

    func testAfterAProblemTheUserCanTryAgain() async throws {
        let session = await opened(try stack())
        await session.waitUntilIdle()
        try await Task.sleep(for: .milliseconds(50))
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        session.save()
        await session.waitUntilIdle()
        XCTAssertEqual(session.phase, .ready)
        XCTAssertEqual(session.problem, .folderNotWritable(path: folder.path))
        for _ in 0..<200 where session.folderProblem == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(session.canSave)
        // The user puts it right somewhere else and comes back.
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        session.checkFolderAgain()
        XCTAssertNil(session.problem, "An old message beside a button that works")
        for _ in 0..<200 where session.folderProblem != nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(session.canSave)
        session.typedName = "Another"
        session.save()
        await session.waitUntilIdle()
        XCTAssertEqual(try files(), ["A-stack.dng", "Another.dng"])
    }

    func testAPictureThatHadNoRoomIsMadeWhenThereIsRoom() async throws {
        let room = OSAllocatedUnfairLock(initialState: Int64(1000)), session = session(try stack(), freeBytes: { _ in room.withLock { $0 } })
        await session.open()
        await session.waitUntilIdle()
        XCTAssertNotNil(session.problem)
        XCTAssertNil(session.after)
        session.checkFolderAgain()
        await session.waitUntilIdle()
        XCTAssertNotNil(session.problem, "Nothing has changed")
        for _ in 0..<200 where session.folderProblem == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNotNil(session.folderProblem)
        XCTAssertFalse(session.canSave)
        room.withLock { $0 = 1 << 40 }
        session.checkFolderAgain()
        await session.waitUntilIdle()
        for _ in 0..<200 where session.folderProblem != nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNil(session.problem)
        XCTAssertNotNil(session.after)
        XCTAssertTrue(session.canSave)
        await session.closeAndWait()
    }

    func testAFullDriveOrALockedFolderIsNamed() async throws {
        let url = try stack(), full = session(url, freeBytes: { _ in 1000 })
        await full.open()
        await full.waitUntilIdle()
        XCTAssertNotNil(full.problem)
        XCTAssertFalse(full.canSave)
        await full.closeAndWait()

        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        let locked = await opened(url)
        await locked.waitUntilIdle()
        for _ in 0..<200 where locked.folderProblem == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNotNil(locked.folderProblem)
        XCTAssertFalse(locked.canSave)
        XCTAssertNotNil(locked.after, "The picture is there all the same")
        await locked.closeAndWait()
    }

    // MARK: - Time and place

    func testTheCameraZoneAndThePlaceAreTwoThings() async throws {
        let session = await opened(try stack())
        XCTAssertNil(session.milkyWayCenter)
        XCTAssertNil(session.clockCity)
        XCTAssertTrue(session.canSave, "Nobody has to say where it was")
        session.zone = .zone("Asia/Taipei")
        XCTAssertEqual(session.moments.count, 1)
        XCTAssertEqual(session.moment, Night.taken.addingTimeInterval(-8 * 3600))
        // The hour that comes twice in New York.
        session.zone = .zone("America/New_York")
        XCTAssertEqual(session.moments.count, 2)
        session.usesSecondMoment = true
        XCTAssertEqual(session.moment, Night.taken.addingTimeInterval(5 * 3600))
        session.zone = .zone("Asia/Taipei")
        XCTAssertFalse(session.usesSecondMoment)

        session.place = .city(try XCTUnwrap(SkyPlace.all.first { $0.id == "Europe/Madrid" }))
        XCTAssertEqual(session.clockCity?.id, "Europe/Madrid")
        XCTAssertNotNil(session.milkyWayCenter)
        session.place = .coordinates
        XCTAssertNil(session.whereabouts)
        (session.latitude, session.longitude) = ("70,5", "−20.25")
        XCTAssertEqual(session.whereabouts, SIMD2(70.5, -20.25))
        XCTAssertEqual(session.milkyWayCenter, .neverHere)
        for (latitude, longitude) in [("91", "0"), ("abc", "0"), ("", ""), ("10", "181"), ("nan", "0")] {
            (session.latitude, session.longitude) = (latitude, longitude)
            XCTAssertNil(session.whereabouts, "\(latitude) \(longitude)")
        }
        await session.closeAndWait()
    }

    func testAWrongTimeZoneShowsInTheHorizon() async throws {
        let session = await opened(try stack())
        // The place and the zones where the photo stands upright, askew, or
        // shows stars that are not up.
        let up = Night.view.turn.transpose * simd_normalize(SIMD3(0, -0.5, 0.87))
        var found: (latitude: Double, longitude: Double)?
        let gmt = Night.taken
        for longitude in stride(from: -180.0, to: 180, by: 2) {
            let latitude = asin(up.z) * 180 / .pi, clock = SkyClock(date: gmt, latitude: latitude, longitude: longitude)
            if simd_dot(clock.zenith, up) > 0.9995 { found = (latitude, longitude) }
        }
        let place = try XCTUnwrap(found)
        session.zone = .written(0)
        session.place = .coordinates
        (session.latitude, session.longitude) = ("\(place.latitude)", "\(place.longitude)")
        XCTAssertNil(session.strangeSlope)
        XCTAssertFalse(session.isBelowHorizon)
        session.zone = .written(3 * 3600)
        XCTAssertGreaterThan(try XCTUnwrap(session.strangeSlope), 12)
        session.zone = .written(8 * 3600)
        XCTAssertTrue(session.strangeSlope != nil || session.isBelowHorizon)
        await session.closeAndWait()
    }

    func testThePhotoKnowsBetterThanTheLastJourney() async throws {
        var notes = SkyNotes()
        (notes.offset, notes.place) = (-3 * 3600, SIMD2(-33.5, -70.25))
        let journey = SkyColorSession.Journey(zone: .zone("Asia/Tokyo"), place: .unknown, latitude: "", longitude: "")
        let written = await opened(try stack(notes: notes), journey: journey)
        XCTAssertEqual(written.zone, .written(-3 * 3600))
        XCTAssertEqual(written.place, .coordinates)
        XCTAssertEqual(try XCTUnwrap(written.whereabouts).x, -33.5, accuracy: 1e-3)
        XCTAssertEqual(written.clockCity?.id, "America/Santiago")
        await written.closeAndWait()
        let bare = await opened(try stack(), journey: journey)
        XCTAssertEqual(bare.zone, .zone("Asia/Tokyo"))
        XCTAssertEqual(bare.journey, journey)
        await bare.closeAndWait()
    }

    // MARK: - The map in the editor

    func testTheEditorHasAMapOnlyForStacksOfStars() async throws {
        let map = SkyMapState()
        map.isOn = true
        map.use(try stack("trails", kind: .trails), isStack: true)
        await map.waitUntilIdle()
        XCTAssertEqual(map.status, .unavailable)

        let stars = try stack()
        map.use(stars, isStack: false)
        await map.waitUntilIdle()
        XCTAssertEqual(map.status, .unavailable, "Other photos are not even opened")

        map.isOn = false
        map.use(stars, isStack: true)
        await map.waitUntilIdle()
        XCTAssertEqual(map.status, .available, "Nothing is worked out before it is needed")
        map.isOn = true
        await map.waitUntilIdle()
        guard case .shown(let chart) = map.status else { return XCTFail("\(map.status)") }
        XCTAssertGreaterThan(chart.marks.count, 3)
        map.isOn = false
        map.isOn = true
        XCTAssertEqual(map.status, .shown(chart), "It is still known")
        map.use(try stack("clean", kind: .clean, millimeters: nil), isStack: true)
        await map.waitUntilIdle()
        XCTAssertEqual(map.status, .unknown)
        map.use(nil, isStack: false)
        XCTAssertEqual(map.status, .unavailable)
    }
}
