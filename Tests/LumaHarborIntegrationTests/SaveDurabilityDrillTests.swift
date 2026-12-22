import Darwin
import Foundation
import XCTest
@testable import EditorCore
@testable import PhotoLibraryCore
@testable import RawProcessingCore

private struct DrillRawDecoder: RawDecoding {
    let identifier = DecoderIdentifier(kind: "drillStub", version: "1")
    func supportsFile(at url: URL) -> Bool { true }
    func readMetadata(at url: URL) throws -> RawMetadata { RawMetadata(pixelWidth: 64, pixelHeight: 48) }
    func decode(_ request: RawDecodeRequest) throws -> DecodedRawImage { throw RawDecodingError.cancelled }
}

private struct DrillPreviewRenderer: PreviewRendering {
    func render(_ request: PreviewRequest) async throws -> PreviewImage { throw CancellationError() }
}

/// Real-storage durability drills covering full disks, mid-write ENOSPC, and
/// SIGKILL during atomic sidecar saves. Opt-in via `LUMAHARBOR_SAVE_DRILL=1`.
final class SaveDurabilityDrillTests: XCTestCase {
    private static let optInEnvKey = "LUMAHARBOR_SAVE_DRILL"
    private static let childRoleEnvKey = "LUMAHARBOR_SAVE_DRILL_CHILD"
    private static let childSupportEnvKey = "LUMAHARBOR_SAVE_DRILL_SUPPORT_DIR"
    private static let childLibraryEnvKey = "LUMAHARBOR_SAVE_DRILL_LIBRARY_DIR"
    private static let childStartGenEnvKey = "LUMAHARBOR_SAVE_DRILL_START_GEN"
    private static let killBaseStrokes = 32, killBulkPoints = 450

    private struct DrillError: Error, CustomStringConvertible { let description: String }
    private struct AttachedVolume { let imageURL: URL; let mountPoint: URL; let device: String?; let capacityBytes: Int64 }
    private struct DrillContext {
        let volume: AttachedVolume; let supportDirectory: URL; let photo: PhotoAsset
        let rawURL: URL; let sidecarURL: URL; let repository: FileSidecarRepository; let rawBytes: Data
    }
    private enum KillRoundClass: String { case empty = "empty", partial = "partial", fullNotReplaced = "full-not-replaced", noLeftover = "no-leftover" }
    private enum ProbeStage: String { case ok = "ok", open = "open", write = "write", fsync = "fsync" }
    private struct ProbeResult { let stage: ProbeStage; let errnoCode: Int32 }
    private struct FillResult { let files: [URL]; let totalBytes: Int64 }

    private final class TrackedProcess: @unchecked Sendable {
        let process = Process(), stderrPipe = Pipe()
        private let lock = NSLock(), exitedSem = DispatchSemaphore(value: 0)
        private var exitedFlag = false
        init() {
            let lock = self.lock, sem = self.exitedSem
            process.terminationHandler = { [weak self] _ in lock.lock(); self?.exitedFlag = true; lock.unlock(); sem.signal() }
            process.standardOutput = FileHandle.nullDevice; process.standardError = stderrPipe
        }
        var isRunning: Bool { process.isRunning }
        var hasExited: Bool { lock.lock(); defer { lock.unlock() }; return exitedFlag }
        var pid: pid_t { process.processIdentifier }
        var terminationReason: Process.TerminationReason { process.terminationReason }
        var terminationStatus: Int32 { process.terminationStatus }
        func waitUntilExit(timeout: TimeInterval = 10) -> Bool { hasExited || !process.isRunning || exitedSem.wait(timeout: .now() + timeout) == .success }
    }

    private final class TmpSizePoller: @unchecked Sendable {
        private let editsPath: String
        private let lock = NSLock(), started = DispatchSemaphore(value: 0), finished = DispatchSemaphore(value: 0)
        private var shouldStop = false, maxObservedBytes: Int64 = 0, distinctCount = 0, totalPolls = 0
        init(editsDirectory: URL) { self.editsPath = editsDirectory.path }
        func start() {
            let thread = Thread { [self] in self.runLoop() }
            thread.qualityOfService = .userInteractive; thread.start(); started.wait()
        }
        func stop() -> (distinctCount: Int, maxBytes: Int64, polls: Int) {
            lock.lock(); shouldStop = true; lock.unlock(); finished.wait()
            lock.lock(); defer { lock.unlock() }; return (distinctCount, maxObservedBytes, totalPolls)
        }
        private func runLoop() {
            var localMax: Int64 = 0, polls = 0, seen: Set<String> = []
            started.signal()
            while true {
                polls += 1
                _ = SaveDurabilityDrillTests.forEachDirEntry(in: editsPath, tmpOnly: true) { name in
                    seen.insert(name); var info = stat()
                    if lstat("\(editsPath)/\(name)", &info) == 0 { localMax = max(localMax, Int64(info.st_size)) }
                    return true
                }
                lock.lock(); let done = shouldStop; lock.unlock(); if done { break }
            }
            lock.lock(); distinctCount = seen.count; maxObservedBytes = localMax; totalPolls = polls; lock.unlock(); finished.signal()
        }
    }

    private var temporaryDirectory: URL?
    private var attachedVolumes: [AttachedVolume] = []
    private var activeChild: TrackedProcess?
    override func tearDownWithError() throws {
        if let child = activeChild { forceCleanup(child); activeChild = nil }
        var allDetached = true
        for volume in attachedVolumes.reversed() where !detachVolume(volume) { allDetached = false }
        attachedVolumes.removeAll()
        // Keep the directory while its image is attached, so it can still be found and detached.
        if allDetached, let dir = temporaryDirectory { try? FileManager.default.removeItem(at: dir) }
        temporaryDirectory = nil
        try super.tearDownWithError()
    }

    // MARK: - Test A: Save on Full Volume

    func testSaveOnFullVolumeKeepsOldEditAndTellsTheUser() async throws {
        try requireOptIn()
        let oldEdit = PhotoAdjustments(exposure: 1.25, contrast: 25, shadows: -15)
        let (ctx, service, editor, oldSidecarBytes, fill, _) = try await seedAndFillVolume(test: "A", oldEdit: oldEdit)
        _ = service
        emitDrill("test=A", "step=volume_filled", "filler_files=\(fill.files.count)", "filler_bytes=\(fill.totalBytes)", "free_bytes=\(try freeBytes(on: ctx.volume.mountPoint))")

        try assertPosixProbeFailsENOSPC(on: ctx.volume.mountPoint, byteCount: 4_096, requireWriteStage: false, test: "A", step: "probe_before_save")

        let newEdit = PhotoAdjustments(exposure: -2.0, contrast: 60, highlights: -40)
        await MainActor.run { XCTAssertNil(editor.alert); editor.updateAdjustments { $0 = newEdit } }
        await editor.save()
        try await recordAndSettleSave(in: editor, test: "A", step: "failed_save", waitQuiet: true)

        try assertPosixProbeFailsENOSPC(on: ctx.volume.mountPoint, byteCount: 4_096, requireWriteStage: false, test: "A", step: "probe_after_save")
        try await assertFailedSavePreservedOldState(ctx: ctx, editor: editor, oldEdit: oldEdit, newEdit: newEdit, oldSidecarBytes: oldSidecarBytes, testLabel: "A")
        let recoveredBytes = try await assertRecoveryAfterFreeingSpace(ctx: ctx, editor: editor, fillerURLs: fill.files, expectedNewEdit: newEdit, testLabel: "A")
        emitDrill("test=A", "step=recovered", "new_sidecar_bytes=\(recoveredBytes)")
    }

    // MARK: - Test B: Write Rejected After Temp File Creation

    func testVolumeRejectsTheWriteAfterTheTempFileIsCreated() async throws {
        try requireOptIn()
        let oldEdit = PhotoAdjustments(exposure: 0.5, contrast: 10)
        let (ctx, service, editor, oldSidecarBytes, fill, reserveURL) = try await seedAndFillVolume(test: "B", oldEdit: oldEdit, reserveBytes: 4 * 1_024 * 1_024)
        _ = service

        let reserve = try XCTUnwrap(reserveURL, "Missing reserve file")
        guard Darwin.unlink(reserve.path) == 0 else {
            XCTFail("unlink reserve failed errno=\(errno)"); throw DrillError(description: "unlink reserve")
        }
        let smallProbe = try await waitForSmallProbeSuccess(on: ctx.volume.mountPoint, timeout: 5)
        let freeBeforeSave = try freeBytes(on: ctx.volume.mountPoint)
        emitDrill("test=B", "step=partial_free_ready", "filler_files=\(fill.files.count)", "free_bytes=\(freeBeforeSave)")
        emitDrill("test=B", "step=probe_4kb_before_save", "bytes=4096", "stage=\(smallProbe.stage.rawValue)", "errno=\(smallProbe.errnoCode)")
        XCTAssertEqual(smallProbe.stage, .ok, "Expected 4 KB probe to succeed before save")
        XCTAssertEqual(smallProbe.errnoCode, 0, "Expected 4 KB probe errno=0")

        let largeNewEdit = Self.makeLargeBrushEdit()
        let expectedSidecarBytes = try Self.canonicalSidecarByteCount(for: largeNewEdit, photo: ctx.photo)
        try assertPosixProbeFailsENOSPC(on: ctx.volume.mountPoint, byteCount: expectedSidecarBytes, requireWriteStage: true, test: "B", step: "probe_sidecar_size_before_save")

        await MainActor.run { XCTAssertNil(editor.alert); editor.updateAdjustments { $0 = largeNewEdit } }

        let poller = TmpSizePoller(editsDirectory: ctx.repository.editsDirectoryURL)
        poller.start()
        await editor.save()
        try await recordAndSettleSave(in: editor, test: "B", step: "failed_save", waitQuiet: false)
        let obs = poller.stop()
        emitDrill("test=B", "step=failed_save_observed", "distinct_tmp=\(obs.distinctCount)", "max_tmp_bytes=\(obs.maxBytes)", "polls=\(obs.polls)")
        try await waitQuietAndSettle(in: editor, label: "B_failed_save_post_quiet")

        try await assertFailedSavePreservedOldState(ctx: ctx, editor: editor, oldEdit: oldEdit, newEdit: largeNewEdit, oldSidecarBytes: oldSidecarBytes, testLabel: "B")
        let fullSize = try await assertRecoveryAfterFreeingSpace(ctx: ctx, editor: editor, fillerURLs: fill.files, expectedNewEdit: largeNewEdit, testLabel: "B")
        emitDrill("test=B", "step=temp_file_proof", "distinct_tmp=\(obs.distinctCount)", "max_tmp_bytes=\(obs.maxBytes)", "full_bytes=\(fullSize)", "probe_bytes=\(expectedSidecarBytes)")
        XCTAssertGreaterThanOrEqual(obs.distinctCount, 1, "Expected poller to see at least 1 distinct .tmp file")
        XCTAssertLessThan(obs.maxBytes, fullSize, "Expected largest observed .tmp size to remain strictly smaller than full sidecar")
    }

    // MARK: - Test C: SIGKILL During Save

    func testKillDuringSaveLeavesACompleteOldOrNewEdit() async throws {
        try requireOptIn()
        let initialGen = 1
        let (ctx, gen1SidecarSize) = try await seedKillDrillVolume(initialGeneration: initialGen)
        emitDrill("test=C", "step=seeded", "gen=\(initialGen)", "sidecar_bytes=\(gen1SidecarSize)")

        let killDelaysUs: [UInt32] = [
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
            50, 100, 150, 200, 300, 400, 500, 650, 800, 1_000, 1_200, 1_450, 1_700, 2_000,
            2_500, 3_000, 3_500, 4_000, 4_500, 5_000, 6_000, 7_000, 8_000, 9_000, 9_500, 10_000
        ]
        let bundlePath = Bundle(for: SaveDurabilityDrillTests.self).bundleURL.path
        let editsDir = ctx.repository.editsDirectoryURL
        var prevGen = initialGen, nextStartGen = initialGen + 1, noLeftoverNewerGen = 0
        var counts: [KillRoundClass: Int] = [.empty: 0, .partial: 0, .fullNotReplaced: 0, .noLeftover: 0]

        for (index, delayUs) in killDelaysUs.enumerated() {
            let round = index + 1
            let knownTmpNames = Set(try listTmpFiles(in: editsDir).map(\.name))
            let child = try launchChildSaver(bundlePath: bundlePath, supportDirectory: ctx.supportDirectory, libraryRoot: ctx.volume.mountPoint, startGeneration: nextStartGen)
            activeChild = child

            guard pollForNewTmpFile(in: editsDir, ignoring: knownTmpNames, child: child, timeout: 20) else {
                let diag = terminateAndCollectDiagnostic(for: child); activeChild = nil
                return XCTFail("Round \(round): child never produced a .tmp file. \(diag)")
            }
            if delayUs > 0 { Darwin.usleep(delayUs) }
            guard child.isRunning else {
                let diag = terminateAndCollectDiagnostic(for: child); activeChild = nil
                return XCTFail("Round \(round): child exited before the kill. \(diag)")
            }
            let killStatus = Darwin.kill(child.pid, SIGKILL), reaped = child.waitUntilExit(timeout: 10)
            activeChild = nil
            XCTAssertEqual(killStatus, 0, "Round \(round): SIGKILL failed errno=\(errno)")
            XCTAssertTrue(reaped, "Round \(round): child did not exit promptly after SIGKILL")
            XCTAssertEqual(child.terminationReason, .uncaughtSignal, "Round \(round): expected uncaughtSignal")
            XCTAssertEqual(child.terminationStatus, SIGKILL, "Round \(round): expected SIGKILL status 9")

            let newTmps = try listTmpFiles(in: editsDir).filter { !knownTmpNames.contains($0.name) }
            let (roundClass, tmpBytes) = classifyKillRound(newTmpFiles: newTmps, editsDir: editsDir)
            counts[roundClass, default: 0] += 1
            let committedGen = try await verifyPostKillDiskState(ctx: ctx, minGeneration: prevGen, round: round)
            if roundClass == .noLeftover && committedGen > prevGen { noLeftoverNewerGen += 1 }
            emitDrill("test=C", "round=\(round)", "delay_us=\(delayUs)", "class=\(roundClass.rawValue)", "tmp_bytes=\(tmpBytes)", "prev_gen=\(prevGen)", "committed_gen=\(committedGen)")
            prevGen = committedGen; nextStartGen = committedGen + 1
        }

        let empty = counts[.empty, default: 0], partial = counts[.partial, default: 0]
        let full = counts[.fullNotReplaced, default: 0], noLeftover = counts[.noLeftover, default: 0]
        let leftover = empty + partial + full
        emitDrill("test=C", "step=summary", "rounds=\(killDelaysUs.count)", "leftover=\(leftover)", "empty=\(empty)", "partial=\(partial)", "full_not_replaced=\(full)", "no_leftover=\(noLeftover)", "no_leftover_newer_gen=\(noLeftoverNewerGen)")
        if leftover < 10 || empty < 3 || full < 3 || noLeftoverNewerGen < 1 {
            XCTFail("interruption not proven: leftover=\(leftover) empty=\(empty) partial=\(partial) full_not_replaced=\(full) no_leftover=\(noLeftover) no_leftover_newer_gen=\(noLeftoverNewerGen)")
        }

        let finalGen = prevGen + 1
        let finalEdit = Self.makeGenerationalAdjustments(generation: finalGen)
        let (recoveryService, recoveryEditor, _) = try await reopenEditor(supportDirectory: ctx.supportDirectory, photoID: ctx.photo.id)
        _ = recoveryService
        try await commitEdit(finalEdit, in: recoveryEditor, test: "C")
        await MainActor.run { recoveryEditor.close() }

        let readBackFinal = try await reopenAndReadAdjustments(supportDirectory: ctx.supportDirectory, photoID: ctx.photo.id)
        XCTAssertEqual(readBackFinal, finalEdit)
        let remainingTmps = try listTmpFiles(in: editsDir)
        emitDrill("test=C", "step=post_drill_leftovers", "final_gen=\(finalGen)", "tmp_count=\(remainingTmps.count)", "tmp_total_bytes=\(remainingTmps.reduce(Int64(0)) { $0 + $1.size })")
    }

    // MARK: - Child Saver Entry Point

    func testChildSaver() async throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env[Self.optInEnvKey] == "1" && env[Self.childRoleEnvKey] == "1", "Runs only as the child process of the kill drill")

        let supportPath = try XCTUnwrap(env[Self.childSupportEnvKey], "Missing child support root")
        let libraryPath = try XCTUnwrap(env[Self.childLibraryEnvKey], "Missing child library root")
        let startGen = try XCTUnwrap(env[Self.childStartGenEnvKey].flatMap(Int.init), "Missing start generation")

        let (service, editor, library) = try await reopenEditor(supportDirectory: URL(fileURLWithPath: supportPath, isDirectory: true), photoID: nil)
        _ = service
        XCTAssertEqual(library.rootURL.resolvingSymlinksInPath().path, URL(fileURLWithPath: libraryPath, isDirectory: true).resolvingSymlinksInPath().path)
        for offset in 0..<500 {
            let nextEdit = Self.makeGenerationalAdjustments(generation: startGen + offset)
            await MainActor.run { editor.updateAdjustments { $0 = nextEdit } }
            await editor.save()
        }
    }

    // MARK: - Shared Verification Helpers

    @MainActor
    private func assertEditorFailedState(editor: EditorSession, expectedMessage: String, expectedNextStep: String, expectedEdit: PhotoAdjustments) {
        guard case .failed(let msg) = editor.saveState else { return XCTFail("Expected .failed, got \(editor.saveState)") }
        XCTAssertEqual(msg, expectedMessage); XCTAssertNotNil(editor.alert)
        XCTAssertEqual(editor.alert?.message, expectedMessage); XCTAssertEqual(editor.alert?.nextStep, expectedNextStep)
        XCTAssertEqual(editor.adjustments, expectedEdit); XCTAssertTrue(editor.hasPendingWrites)
    }

    private func assertFailedSavePreservedOldState(ctx: DrillContext, editor: EditorSession, oldEdit: PhotoAdjustments, newEdit: PhotoAdjustments, oldSidecarBytes: Data, testLabel: String) async throws {
        let expectedMessage = try XCTUnwrap(AtomicWriteError.insufficientDiskSpace.errorDescription)
        let expectedNextStep = try XCTUnwrap(AtomicWriteError.insufficientDiskSpace.recoverySuggestion)

        await assertEditorFailedState(editor: editor, expectedMessage: expectedMessage, expectedNextStep: expectedNextStep, expectedEdit: newEdit)
        let flushed = await editor.flushPendingEdits()
        XCTAssertFalse(flushed, "flushPendingEdits() must return false while disk is full")
        await assertEditorFailedState(editor: editor, expectedMessage: expectedMessage, expectedNextStep: expectedNextStep, expectedEdit: newEdit)

        let sidecarBytes = try Data(contentsOf: ctx.sidecarURL), rawBytes = try Data(contentsOf: ctx.rawURL)
        let tmps = try listTmpFiles(in: ctx.repository.editsDirectoryURL)
        XCTAssertEqual(sidecarBytes, oldSidecarBytes, "Old sidecar on disk must stay byte-identical")
        XCTAssertEqual(rawBytes, ctx.rawBytes, "Original RAW must stay byte-identical")
        XCTAssertTrue(tmps.isEmpty, "Expected no leftover .tmp files, found \(tmps.count)")
        let restoredOld = try await reopenAndReadAdjustments(supportDirectory: ctx.supportDirectory, photoID: ctx.photo.id)
        XCTAssertEqual(restoredOld, oldEdit)
        emitDrill("test=\(testLabel)", "step=failure_verified", "sidecar_unchanged=\(sidecarBytes == oldSidecarBytes)", "raw_unchanged=\(rawBytes == ctx.rawBytes)", "tmp_count=\(tmps.count)")
    }

    private func assertRecoveryAfterFreeingSpace(ctx: DrillContext, editor: EditorSession, fillerURLs: [URL], expectedNewEdit: PhotoAdjustments, testLabel: String) async throws -> Int64 {
        for url in fillerURLs { try FileManager.default.removeItem(at: url) }
        await editor.save()
        try await recordAndSettleSave(in: editor, test: testLabel, step: "recovery_save", waitQuiet: true)
        await MainActor.run {
            guard case .saved = editor.saveState else { return XCTFail("Expected .saved, got \(editor.saveState)") }
            XCTAssertFalse(editor.hasPendingWrites); XCTAssertEqual(editor.adjustments, expectedNewEdit)
        }
        XCTAssertTrue(try listTmpFiles(in: ctx.repository.editsDirectoryURL).isEmpty, "Leftover .tmp after recovery")
        XCTAssertEqual(try Data(contentsOf: ctx.rawURL), ctx.rawBytes)
        let newSidecarBytes = try Data(contentsOf: ctx.sidecarURL)
        let restoredNew = try await reopenAndReadAdjustments(supportDirectory: ctx.supportDirectory, photoID: ctx.photo.id)
        XCTAssertEqual(restoredNew, expectedNewEdit)
        emitDrill("test=\(testLabel)", "step=recovery_verified", "sidecar_bytes=\(newSidecarBytes.count)")
        return Int64(newSidecarBytes.count)
    }

    private func classifyKillRound(newTmpFiles: [(name: String, size: Int64)], editsDir: URL) -> (KillRoundClass, Int64) {
        guard !newTmpFiles.isEmpty else { return (.noLeftover, 0) }
        var sawEmpty = false, maxFullBytes: Int64 = 0
        for tmp in newTmpFiles {
            if tmp.size == 0 { sawEmpty = true; continue }
            let data = (try? Data(contentsOf: editsDir.appendingPathComponent(tmp.name))) ?? Data()
            if (try? SidecarCoding.decode(PhotoSidecar.self, from: data)) == nil { return (.partial, tmp.size) }
            maxFullBytes = max(maxFullBytes, tmp.size)
        }
        return sawEmpty ? (.empty, 0) : (.fullNotReplaced, maxFullBytes)
    }

    private func verifyPostKillDiskState(ctx: DrillContext, minGeneration: Int, round: Int) async throws -> Int {
        XCTAssertEqual(try quarantineEntryCount(in: ctx.repository), 0, "Round \(round): quarantine not empty before read")
        XCTAssertEqual(try Data(contentsOf: ctx.rawURL), ctx.rawBytes, "Round \(round): RAW bytes changed")
        let restored = try await reopenAndReadAdjustments(supportDirectory: ctx.supportDirectory, photoID: ctx.photo.id)
        XCTAssertEqual(try quarantineEntryCount(in: ctx.repository), 0, "Round \(round): sidecar load quarantined a file")
        XCTAssertEqual(restored.brushMasks.count, 1, "Round \(round): expected 1 brush mask")
        let mask = try XCTUnwrap(restored.brushMasks.first)
        let gen = mask.strokes.count - Self.killBaseStrokes
        XCTAssertGreaterThanOrEqual(gen, minGeneration, "Round \(round): generation regressed")
        XCTAssertEqual(mask.name, "gen-\(gen)", "Round \(round): mask name disagreed with stroke count")
        XCTAssertEqual(restored.exposure, Self.generationExposure(gen), accuracy: 1e-9, "Round \(round): exposure mismatch")
        XCTAssertEqual(restored.contrast, Self.generationContrast(gen), accuracy: 1e-9, "Round \(round): contrast mismatch")
        XCTAssertEqual(restored.shadows, Self.generationShadows(gen), accuracy: 1e-9, "Round \(round): shadows mismatch")
        XCTAssertEqual(restored, Self.makeGenerationalAdjustments(generation: gen), "Round \(round): mixed or incomplete generation")
        return gen
    }

    // MARK: - Fixture, Service & Editor Setup

    private func requireOptIn() throws { try XCTSkipUnless(ProcessInfo.processInfo.environment[Self.optInEnvKey] == "1", "Set \(Self.optInEnvKey)=1 to run save durability drills") }

    private func seedAndFillVolume(test: String, oldEdit: PhotoAdjustments, reserveBytes: Int? = nil) async throws -> (DrillContext, PhotoLibraryService, EditorSession, Data, FillResult, URL?) {
        let (ctx, service, editor) = try await makeSessionFixture(imageSizeMB: 32)
        try await commitEdit(oldEdit, in: editor, test: test)
        let oldSidecarBytes = try Data(contentsOf: ctx.sidecarURL)
        emitDrill("test=\(test)", "step=old_saved", "sidecar_bytes=\(oldSidecarBytes.count)", "raw_bytes=\(ctx.rawBytes.count)")
        let reserveURL: URL? = try reserveBytes.map {
            let url = ctx.volume.mountPoint.appendingPathComponent(".drill-reserve.bin"); try writeReserveFile(at: url, byteCount: $0); return url
        }
        return (ctx, service, editor, oldSidecarBytes, try fillVolumeUntilProbeENOSPC(mountPoint: ctx.volume.mountPoint, maxBytes: ctx.volume.capacityBytes), reserveURL)
    }

    private func seedKillDrillVolume(initialGeneration: Int) async throws -> (DrillContext, Int64) {
        let (ctx, _, editor) = try await makeSessionFixture(imageSizeMB: 64)
        try await commitEdit(Self.makeGenerationalAdjustments(generation: initialGeneration), in: editor, test: "C")
        let size = Int64(try Data(contentsOf: ctx.sidecarURL).count); await MainActor.run { editor.close() }
        return (ctx, size)
    }

    private func makeSessionFixture(imageSizeMB: Int) async throws -> (DrillContext, PhotoLibraryService, EditorSession) {
        let tempRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true).appendingPathComponent("LumaHarborSaveDrill-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        let canonicalTemp = tempRoot.resolvingSymlinksInPath(); temporaryDirectory = canonicalTemp
        let supportDir = canonicalTemp.appendingPathComponent("ApplicationSupport", isDirectory: true)
        try FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
        let volume = try createAndAttachAPFSVolume(in: canonicalTemp, sizeMB: imageSizeMB)

        let rawURL = volume.mountPoint.appendingPathComponent("DSC0001.ARW")
        var rawBytes = Data(count: 4_096); for i in 0..<rawBytes.count { rawBytes[i] = UInt8((i &* 37 &+ 13) & 0xFF) }
        try rawBytes.write(to: rawURL)

        let service = try makeService(supportDirectory: supportDir)
        let library = try await service.addLibrary(at: volume.mountPoint, displayName: "DrillVolume")
        var scanResult: LibraryScanResult?
        for await event in service.scan(libraryID: library.id) { if case .finished(let r) = event { scanResult = r } }
        let finished = try XCTUnwrap(scanResult)
        XCTAssertEqual(finished.indexedCount, 1); XCTAssertFalse(finished.wasCancelled); XCTAssertNil(finished.manifestWriteFailure)

        let indexedPhotos = try await service.photos(inLibrary: library.id); let photo = try XCTUnwrap(indexedPhotos.first)
        let initialAdjustments = try await service.adjustments(for: photo)
        let editor = await makeEditor(service: service, photo: photo, sourceURL: rawURL, initialAdjustments: initialAdjustments)
        let repo = FileSidecarRepository(libraryRootURL: volume.mountPoint)
        return (DrillContext(volume: volume, supportDirectory: supportDir, photo: photo, rawURL: rawURL, sidecarURL: repo.sidecarURL(for: photo.id), repository: repo, rawBytes: rawBytes), service, editor)
    }

    private func makeService(supportDirectory: URL) throws -> PhotoLibraryService {
        try PhotoLibraryService(locations: ApplicationSupportLocations(baseURL: supportDirectory), decoder: DrillRawDecoder())
    }

    private func restoreFirstLibraryPhoto(in service: PhotoLibraryService, photoID: PhotoID?) async throws -> (LibraryFolder, PhotoAsset) {
        let restoredLibraries = try await service.restoreLibraries()
        let library = try XCTUnwrap(restoredLibraries.first, "restoreLibraries returned empty")
        let photos = try await service.photos(inLibrary: library.id)
        let photo = try XCTUnwrap(photoID == nil ? photos.first : photos.first { $0.id == photoID }, "Restored photo missing")
        return (library, photo)
    }

    private func reopenEditor(supportDirectory: URL, photoID: PhotoID?) async throws -> (PhotoLibraryService, EditorSession, LibraryFolder) {
        let service = try makeService(supportDirectory: supportDirectory)
        let (library, photo) = try await restoreFirstLibraryPhoto(in: service, photoID: photoID)
        let resolvedSourceURL = await service.sourceURL(for: photo); let sourceURL = try XCTUnwrap(resolvedSourceURL, "Could not resolve source URL")
        let initialAdjustments = try await service.adjustments(for: photo)
        return (service, await makeEditor(service: service, photo: photo, sourceURL: sourceURL, initialAdjustments: initialAdjustments), library)
    }

    private func reopenAndReadAdjustments(supportDirectory: URL, photoID: PhotoID) async throws -> PhotoAdjustments {
        let service = try makeService(supportDirectory: supportDirectory)
        let (_, photo) = try await restoreFirstLibraryPhoto(in: service, photoID: photoID)
        return try await service.adjustments(for: photo)
    }

    @MainActor
    private func makeEditor(service: PhotoLibraryService, photo: PhotoAsset, sourceURL: URL, initialAdjustments: PhotoAdjustments) -> EditorSession {
        let editor = EditorSession(), renderer = DrillPreviewRenderer()
        editor.attach(dependencies: EditorDependencies(
            previewScheduler: PreviewScheduler(renderer: renderer), previewRenderer: renderer,
            loadAdjustments: { asset in try await service.adjustments(for: asset) },
            saveAdjustments: { adjustments, asset in try await service.saveAdjustments(adjustments, for: asset) },
            loadSnapshots: { asset in try await service.snapshots(for: asset) },
            saveSnapshots: { snapshots, asset in try await service.saveSnapshots(snapshots, for: asset) }
        ))
        editor.open(photo: photo, sourceURL: sourceURL, adjustments: initialAdjustments, isReadOnly: false)
        return editor
    }

    private static func saveStateTag(_ state: SaveState) -> String {
        switch state {
        case .unchanged: return "unchanged"; case .pending: return "pending"; case .saving: return "saving"
        case .saved: return "saved"; case .failed: return "failed"
        }
    }

    private func waitForSettledSaveState(in editor: EditorSession, timeout: TimeInterval = 15, label: String) async throws -> SaveState {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            let state = await MainActor.run { editor.saveState }
            switch state {
            case .saving, .pending:
                if Date() >= deadline {
                    XCTFail("Timed out waiting for settled saveState at \(label); last=\(Self.saveStateTag(state))")
                    throw DrillError(description: "settle timeout at \(label)")
                }
                try await Task.sleep(for: .milliseconds(10))
            case .unchanged, .saved, .failed: return state
            }
        }
    }

    private func waitQuietAndSettle(in editor: EditorSession, label: String) async throws {
        try await Task.sleep(for: .seconds(1)); _ = try await waitForSettledSaveState(in: editor, label: label)
    }

    private func recordAndSettleSave(in editor: EditorSession, test: String, step: String, waitQuiet: Bool) async throws {
        let firstState = await MainActor.run { editor.saveState }
        emitDrill("test=\(test)", "step=\(step)_returned", "first_return_state=\(Self.saveStateTag(firstState))")
        _ = try await waitForSettledSaveState(in: editor, label: "\(test)_\(step)")
        if waitQuiet { try await waitQuietAndSettle(in: editor, label: "\(test)_\(step)_post_quiet") }
    }

    private func commitEdit(_ adjustments: PhotoAdjustments, in editor: EditorSession, test: String) async throws {
        await MainActor.run { editor.updateAdjustments { $0 = adjustments } }
        await editor.save()
        try await recordAndSettleSave(in: editor, test: test, step: "commit_save", waitQuiet: false)
        await MainActor.run {
            guard case .saved = editor.saveState else { return XCTFail("Expected .saved, got \(editor.saveState)") }
            XCTAssertFalse(editor.hasPendingWrites)
        }
    }

    // MARK: - APFS Disk Image Management

    private func createAndAttachAPFSVolume(in root: URL, sizeMB: Int) throws -> AttachedVolume {
        let imageURL = root.appendingPathComponent("drill.dmg"), mountPoint = root.appendingPathComponent("Mount", isDirectory: true)
        try FileManager.default.createDirectory(at: mountPoint, withIntermediateDirectories: true)
        try runHdiutil(["create", "-size", "\(sizeMB)m", "-fs", "APFS", "-volname", "LumaHarborDrill", "-type", "UDIF", "-ov", imageURL.path])
        let capacityBytes = Int64(sizeMB) * 1_048_576
        // Registered first, so tearDown also detaches an image whose attach call reported an error.
        attachedVolumes.append(AttachedVolume(imageURL: imageURL, mountPoint: mountPoint, device: nil, capacityBytes: capacityBytes))
        let out = try runHdiutil(["attach", "-nobrowse", "-mountpoint", mountPoint.path, "-plist", imageURL.path])
        let entities = (try? PropertyListSerialization.propertyList(from: out, format: nil) as? [String: Any])?["system-entities"] as? [[String: Any]]
        let volume = AttachedVolume(imageURL: imageURL, mountPoint: mountPoint, device: entities?.first?["dev-entry"] as? String, capacityBytes: capacityBytes)
        attachedVolumes[attachedVolumes.count - 1] = volume
        // Without a mounted image, the drill would write to the real disk.
        guard isMounted(mountPoint) else { XCTFail("Drill volume is not mounted"); throw DrillError(description: "volume not mounted") }
        return volume
    }

    @discardableResult
    private func runHdiutil(_ arguments: [String]) throws -> Data {
        let p = Process(), out = Pipe(), err = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil"); p.arguments = arguments; p.standardOutput = out; p.standardError = err
        try p.run()
        let outData = (try? out.fileHandleForReading.readToEnd()) ?? Data(), errData = (try? err.fileHandleForReading.readToEnd()) ?? Data()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            XCTFail("hdiutil \(arguments.first ?? "") failed (\(p.terminationStatus)): \(sanitizePaths(String(data: errData, encoding: .utf8) ?? "<no stderr>"))")
            throw DrillError(description: "hdiutil failed: \(p.terminationStatus)")
        }
        return outData
    }

    private func isMounted(_ mountPoint: URL) -> Bool {
        var volumeInfo = stat(), parentInfo = stat()
        guard lstat(mountPoint.path, &volumeInfo) == 0, lstat(mountPoint.deletingLastPathComponent().path, &parentInfo) == 0 else { return false }
        return volumeInfo.st_dev != parentInfo.st_dev
    }

    /// Returns false, and fails the test, if the image is still attached.
    private func detachVolume(_ volume: AttachedVolume) -> Bool {
        func attempt(_ args: [String]) -> Bool {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil"); p.arguments = args
            p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return false }; p.waitUntilExit(); return p.terminationStatus == 0
        }
        if attempt(["detach", volume.mountPoint.path]) || attempt(["detach", "-force", volume.mountPoint.path]) { return true }
        if let device = volume.device, attempt(["detach", "-force", device]) { return true }
        if volume.device == nil && !isMounted(volume.mountPoint) { return true }
        XCTFail("Could not detach the drill image. Find it with `hdiutil info` and detach it by hand.")
        return false
    }

    // MARK: - POSIX Disk-Fill, Probe & Directory Helpers

    private func writeReserveFile(at url: URL, byteCount: Int) throws {
        let fd = Darwin.open(url.path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        guard fd >= 0 else { XCTFail("open reserve failed errno=\(errno)"); throw DrillError(description: "open reserve") }
        defer { _ = Darwin.close(fd) }
        let payload = [UInt8](repeating: 0x5A, count: byteCount)
        try payload.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }; var offset = 0
            while offset < byteCount {
                let n = Darwin.write(fd, base.advanced(by: offset), byteCount - offset)
                if n > 0 { offset += n }
                else if n < 0 { let code = errno; if code == EINTR { continue }; XCTFail("write reserve failed errno=\(code)"); throw DrillError(description: "write reserve") }
                else { break }
            }
        }
        guard Darwin.fsync(fd) == 0 else { XCTFail("fsync reserve failed errno=\(errno)"); throw DrillError(description: "fsync reserve") }
    }

    private func fillVolumeUntilProbeENOSPC(mountPoint: URL, maxBytes: Int64) throws -> FillResult {
        var buffer = [UInt8](repeating: 0, count: 1_048_576); for i in 0..<buffer.count { buffer[i] = UInt8((i &* 31 &+ 17) & 0xFF) }
        var files: [URL] = [], totalWritten: Int64 = 0
        for index in 1...10 {
            let fillerURL = mountPoint.appendingPathComponent(".drill-filler-\(index).bin")
            let fd = Darwin.open(fillerURL.path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
            if fd < 0 {
                let code = errno
                if code == ENOSPC {
                    if runPosixProbe(on: mountPoint, byteCount: 4_096).errnoCode == ENOSPC { return FillResult(files: files, totalBytes: totalWritten) }
                    continue
                }
                XCTFail("open filler \(index) failed errno=\(code)"); throw DrillError(description: "open filler \(index)")
            }
            files.append(fillerURL); var fileWritten: Int64 = 0
            try buffer.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                for chunk in [1_048_576, 262_144, 65_536, 16_384, 4_096, 1_024, 256, 64, 16, 4, 1] {
                    while true {
                        guard totalWritten + fileWritten <= maxBytes else {
                            _ = Darwin.close(fd); XCTFail("Filler grew past the size of the drill volume"); throw DrillError(description: "filler too large")
                        }
                        let n = Darwin.write(fd, base, chunk)
                        if n > 0 { fileWritten += Int64(n) }
                        else if n < 0 {
                            let code = errno; if code == EINTR { continue }; if code == ENOSPC { break }
                            _ = Darwin.close(fd); XCTFail("Unexpected errno=\(code) filling file \(index)"); throw DrillError(description: "fill errno=\(code)")
                        } else { break }
                    }
                }
            }
            _ = Darwin.fsync(fd); _ = Darwin.close(fd); totalWritten += fileWritten
            if runPosixProbe(on: mountPoint, byteCount: 4_096).errnoCode == ENOSPC { return FillResult(files: files, totalBytes: totalWritten) }
        }
        XCTFail("Volume still accepted 4 KB POSIX probe after 10 filler files"); throw DrillError(description: "volume not full after 10 filler files")
    }

    private func waitForSmallProbeSuccess(on mountPoint: URL, timeout: TimeInterval) async throws -> ProbeResult {
        let deadline = Date().addingTimeInterval(timeout); var last = runPosixProbe(on: mountPoint, byteCount: 4_096)
        while last.stage != .ok && Date() < deadline { try await Task.sleep(for: .milliseconds(25)); last = runPosixProbe(on: mountPoint, byteCount: 4_096) }
        return last
    }

    private func freeBytes(on mountPoint: URL) throws -> UInt64 {
        var stats = statfs(); guard statfs(mountPoint.path, &stats) == 0 else { XCTFail("statfs failed errno=\(errno)"); throw DrillError(description: "statfs") }
        return UInt64(stats.f_bavail) * UInt64(stats.f_bsize)
    }

    private func runPosixProbe(on mountPoint: URL, byteCount: Int) -> ProbeResult {
        let probePath = mountPoint.appendingPathComponent(".drill-probe-\(UUID().uuidString)").path
        let fd = Darwin.open(probePath, O_WRONLY | O_CREAT | O_EXCL, 0o644)
        guard fd >= 0 else { return ProbeResult(stage: .open, errnoCode: errno) }
        defer { _ = Darwin.close(fd); _ = Darwin.unlink(probePath) }
        let payload = [UInt8](repeating: 0xA5, count: byteCount)
        return payload.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return ProbeResult(stage: .ok, errnoCode: 0) }
            var offset = 0
            while offset < byteCount {
                let n = Darwin.write(fd, base.advanced(by: offset), byteCount - offset)
                if n > 0 { offset += n }
                else if n < 0 { let code = errno; if code == EINTR { continue }; return ProbeResult(stage: .write, errnoCode: code) }
                else { break }
            }
            return Darwin.fsync(fd) < 0 ? ProbeResult(stage: .fsync, errnoCode: errno) : ProbeResult(stage: .ok, errnoCode: 0)
        }
    }

    private func assertPosixProbeFailsENOSPC(on mountPoint: URL, byteCount: Int, requireWriteStage: Bool, test: String, step: String) throws {
        let result = runPosixProbe(on: mountPoint, byteCount: byteCount)
        emitDrill("test=\(test)", "step=\(step)", "bytes=\(byteCount)", "stage=\(result.stage.rawValue)", "errno=\(result.errnoCode)", "enospc=\(ENOSPC)")
        XCTAssertEqual(result.errnoCode, ENOSPC, "POSIX probe at \(step) must fail with ENOSPC (28), got stage=\(result.stage.rawValue) errno=\(result.errnoCode)")
        if requireWriteStage { XCTAssertEqual(result.stage, .write, "POSIX probe at \(step) must fail at write, got \(result.stage.rawValue)") }
        else { XCTAssertTrue(result.stage == .open || result.stage == .write, "POSIX probe at \(step) must fail at open or write, got \(result.stage.rawValue)") }
        if result.errnoCode != ENOSPC || (requireWriteStage && result.stage != .write) { throw DrillError(description: "POSIX probe mismatch") }
    }

    private static func forEachDirEntry(in path: String, tmpOnly: Bool, _ visit: (String) -> Bool) -> Int32 {
        guard let stream = Darwin.opendir(path) else { return errno }
        defer { Darwin.closedir(stream) }
        while let entry = Darwin.readdir(stream) {
            let length = Int(entry.pointee.d_namlen)
            if tmpOnly {
                guard length > 4, withUnsafeBytes(of: &entry.pointee.d_name, { b in
                    b[length - 4] == 0x2E && b[length - 3] == 0x74 && b[length - 2] == 0x6D && b[length - 1] == 0x70
                }) else { continue }
            }
            guard let name = withUnsafeBytes(of: &entry.pointee.d_name, { String(bytes: $0.prefix(length), encoding: .utf8) }) else { continue }
            if !tmpOnly && (name == "." || name == "..") { continue }
            if !visit(name) { break }
        }
        return 0
    }

    private func listTmpFiles(in directory: URL) throws -> [(name: String, size: Int64)] {
        var results: [(name: String, size: Int64)] = []; let dirPath = directory.path
        let status = Self.forEachDirEntry(in: dirPath, tmpOnly: true) { name in
            var info = stat(); results.append((name: name, size: lstat("\(dirPath)/\(name)", &info) == 0 ? Int64(info.st_size) : 0)); return true
        }
        if status != 0 && status != ENOENT { throw DrillError(description: "opendir failed: \(status)") }
        return results
    }

    private func quarantineEntryCount(in repository: FileSidecarRepository) throws -> Int {
        var count = 0
        let status = Self.forEachDirEntry(in: repository.quarantineDirectoryURL.path, tmpOnly: false) { _ in count += 1; return true }
        if status != 0 && status != ENOENT { throw DrillError(description: "opendir quarantine failed: \(status)") }
        return count
    }

    // MARK: - Child Process Helpers

    private func launchChildSaver(bundlePath: String, supportDirectory: URL, libraryRoot: URL, startGeneration: Int) throws -> TrackedProcess {
        let tracked = TrackedProcess()
        tracked.process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        tracked.process.arguments = ["xctest", "-XCTest", "LumaHarborIntegrationTests.SaveDurabilityDrillTests/testChildSaver", bundlePath]
        var env = ProcessInfo.processInfo.environment
        env[Self.optInEnvKey] = "1"; env[Self.childRoleEnvKey] = "1"
        env[Self.childSupportEnvKey] = supportDirectory.path; env[Self.childLibraryEnvKey] = libraryRoot.path; env[Self.childStartGenEnvKey] = String(startGeneration)
        tracked.process.environment = env; try tracked.process.run(); return tracked
    }

    private func pollForNewTmpFile(in directory: URL, ignoring knownNames: Set<String>, child: TrackedProcess, timeout: TimeInterval) -> Bool {
        let dirPath = directory.path, deadline = CFAbsoluteTimeGetCurrent() + timeout
        while CFAbsoluteTimeGetCurrent() < deadline {
            var found = false
            _ = Self.forEachDirEntry(in: dirPath, tmpOnly: true) { name in if !knownNames.contains(name) { found = true; return false }; return true }
            if found { return true }; if child.hasExited { return false }
        }
        return false
    }

    private func forceCleanup(_ tracked: TrackedProcess) {
        if tracked.isRunning { _ = Darwin.kill(tracked.pid, SIGKILL) }; _ = tracked.waitUntilExit(timeout: 5)
    }

    private func terminateAndCollectDiagnostic(for tracked: TrackedProcess) -> String {
        let wasRunning = tracked.isRunning; if wasRunning { _ = Darwin.kill(tracked.pid, SIGKILL) }
        let reaped = tracked.waitUntilExit(timeout: 5), data = (try? tracked.stderrPipe.fileHandleForReading.readToEnd()) ?? Data()
        let state = !reaped ? "unreaped" : "wasRunning=\(wasRunning) status=\(tracked.terminationStatus) reason=\(tracked.terminationReason.rawValue)"
        return "child(\(state)) stderr=\(sanitizePaths(String(data: data, encoding: .utf8) ?? "<unavailable>"))"
    }

    // MARK: - Synthetic Payload Builders & Evidence Output

    private static func makeLargeBrushEdit() -> PhotoAdjustments {
        PhotoAdjustments(exposure: -1.5, contrast: 45, brushMasks: [buildBrushMask(tag: 0x4200, name: "drill-large-brush", seed: 1, totalStrokes: 215, bulkStrokes: 215, bulkPoints: 500, extraPoints: 0, patchExposure: 0.5)])
    }
    private static func canonicalSidecarByteCount(for adjustments: PhotoAdjustments, photo: PhotoAsset) throws -> Int {
        let encoded = try SidecarCoding.encode(PhotoSidecar(photoID: photo.id, sourceRelativePath: photo.relativePath, sourceFingerprint: photo.fingerprint, adjustments: adjustments))
        return try JSONSerialization.data(withJSONObject: try JSONSerialization.jsonObject(with: encoded), options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]).count
    }
    private static func generationExposure(_ g: Int) -> Double { -4.0 + Double(g) / 256.0 }
    private static func generationContrast(_ g: Int) -> Double { -90.0 + Double(g) * 0.125 }
    private static func generationShadows(_ g: Int) -> Double { 90.0 - Double(g) * 0.125 }
    private static func makeGenerationalAdjustments(generation: Int) -> PhotoAdjustments {
        PhotoAdjustments(exposure: generationExposure(generation), contrast: generationContrast(generation), shadows: generationShadows(generation),
                         brushMasks: [buildBrushMask(tag: 0x4300, name: "gen-\(generation)", seed: generation, totalStrokes: killBaseStrokes + generation, bulkStrokes: killBaseStrokes, bulkPoints: killBulkPoints, extraPoints: 2, patchExposure: 0.25)])
    }

    private static func buildBrushMask(tag: UInt32, name: String, seed: Int, totalStrokes: Int, bulkStrokes: Int, bulkPoints: Int, extraPoints: Int, patchExposure: Double) -> BrushMask {
        var strokes: [BrushMaskStroke] = []; strokes.reserveCapacity(totalStrokes); let seedU32 = UInt32(seed)
        for s in 0..<totalStrokes {
            let count = s < bulkStrokes ? bulkPoints : extraPoints; var points: [BrushMaskPoint] = []; points.reserveCapacity(count)
            for p in 0..<count { points.append(BrushMaskPoint(x: Double(((seed * 13 + s * 7 + p) % 997) + 1) / 1_000.0, y: Double(((seed * 19 + s * 11 + p * 5) % 997) + 1) / 1_000.0)) }
            let path = BrushMaskPath(id: deterministicUUID(tag: tag | 0x50, a: seedU32, b: UInt32(s)), points: points)
            strokes.append(BrushMaskStroke(id: deterministicUUID(tag: tag | 0x53, a: seedU32, b: UInt32(s)), path: path))
        }
        return BrushMask(id: deterministicUUID(tag: tag | 0x4D, a: seedU32, b: 0), name: name, strokes: strokes, adjustments: BrushMaskPatch(exposure: patchExposure))
    }

    private static func deterministicUUID(tag: UInt32, a: UInt32, b: UInt32) -> UUID {
        UUID(uuid: (
            UInt8((tag >> 24) & 0xFF), UInt8((tag >> 16) & 0xFF), UInt8((tag >> 8) & 0xFF), UInt8(tag & 0xFF),
            UInt8((a >> 24) & 0xFF), UInt8((a >> 16) & 0xFF), UInt8((a >> 8) & 0xFF), UInt8(a & 0xFF),
            UInt8((b >> 24) & 0xFF), UInt8((b >> 16) & 0xFF), UInt8((b >> 8) & 0xFF), UInt8(b & 0xFF),
            0x40, 0x00, 0x80, 0x01
        ))
    }

    private func emitDrill(_ fields: String...) { print("DRILL|\(fields.joined(separator: " "))"); Darwin.fflush(Darwin.stdout) }

    private func sanitizePaths(_ text: String) -> String {
        var redacted = text
        if let dir = temporaryDirectory { redacted = redacted.replacingOccurrences(of: dir.path, with: "<tmp>") }
        for prefix in ["/Users/", "/Volumes/", "/private/var/", "/private/tmp/", "/var/"] {
            while let range = redacted.range(of: prefix) {
                let end = redacted[range.upperBound...].firstIndex(where: { $0.isWhitespace || "\"'),".contains($0) }) ?? redacted.endIndex
                redacted.replaceSubrange(range.lowerBound..<end, with: "<redacted-path>")
            }
        }
        return redacted
    }
}
