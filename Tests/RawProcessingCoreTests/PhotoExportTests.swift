import CoreGraphics
import CoreImage
import Foundation
import XCTest
@testable import RawProcessingCore

/// A decode that can be held open, so cancellation is observable without
/// depending on how long a real 24 MP decode happens to take.
final class DecodeGate: @unchecked Sendable {
    private let lock = NSLock()
    private var isReleased = false
    private var startedCount = 0

    var started: Int {
        lock.lock()
        defer { lock.unlock() }
        return startedCount
    }

    func release() {
        lock.lock()
        isReleased = true
        lock.unlock()
    }

    private var released: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isReleased
    }

    /// Blocks the calling (detached) thread until released or cancelled.
    /// Polling rather than a semaphore so `Task.isCancelled` is observed —
    /// which is the behaviour under test.
    ///
    /// `ignoringCancellation` models the decoder that *doesn't* poll: it runs to
    /// completion and hands back a perfectly good value even though the caller
    /// gave up. The exporter has to cope with that on its own.
    func enterAndWait(timeout: TimeInterval = 5, ignoringCancellation: Bool = false) {
        lock.lock()
        startedCount += 1
        lock.unlock()

        let deadline = Date().addingTimeInterval(timeout)
        while !released, ignoringCancellation || !Task.isCancelled, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.005)
        }
    }
}

/// Records every decode request an exporter under test made, so a test can
/// assert *how* the export decoded (Phase 1 Task 4: "ensure export renders
/// from full-resolution source, not preview cache") without depending on
/// timing. A plain class, not the `struct` decoder itself, since the decoder
/// is handed to the exporter by value and a struct can't accumulate state
/// across calls that way.
final class DecodeRequestRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var requests: [RawDecodeRequest] = []

    func record(_ request: RawDecodeRequest) {
        lock.lock()
        requests.append(request)
        lock.unlock()
    }
}

/// Stands in for `CoreImageRawDecoder` so export behaviour can be tested
/// without a Sony `.ARW` and without Apple's RAW decoder.
/// Holds the export open after the temp file is on disk and before the rename.
/// Deliberately deaf to cancellation.
final class GatedFileManager: FileManager, @unchecked Sendable {
    let gate = DecodeGate()

    override func attributesOfItem(atPath path: String) throws -> [FileAttributeKey: Any] {
        gate.enterAndWait(ignoringCancellation: true)
        return try super.attributesOfItem(atPath: path)
    }
}

struct SyntheticRawDecoder: RawDecoding {
    let identifier = DecoderIdentifier(kind: "synthetic", version: "test")
    var pixelSize = CGSize(width: 64, height: 48)
    /// The size in the metadata, when the camera was held upright.
    var sensorSize: CGSize?
    /// Holds the decode stage open.
    var gate: DecodeGate?
    var failure: RawDecodingError?
    /// EXIF fields the decode reports, beyond pixel size -- `nil` keeps the
    /// old size-only default so every pre-existing test is unaffected.
    var metadataOverride: RawMetadata?
    var recorder: DecodeRequestRecorder?
    /// Overrides the flat single-colour fixture with arbitrary content --
    /// used by spot heal/clone export tests, which need actual pixel
    /// variation between a source and target region to prove content was
    /// really copied (the flat fixture makes clone/heal invisible).
    var contentImage: CIImage?

    private var syntheticMetadata: RawMetadata {
        if var override = metadataOverride {
            override.pixelWidth = Int((sensorSize ?? pixelSize).width)
            override.pixelHeight = Int((sensorSize ?? pixelSize).height)
            return override
        }
        return RawMetadata(pixelWidth: Int(pixelSize.width), pixelHeight: Int(pixelSize.height))
    }

    func supportsFile(at url: URL) -> Bool { failure == nil }

    func readMetadata(at url: URL) throws -> RawMetadata {
        if let failure { throw failure }
        return syntheticMetadata
    }

    func decode(_ request: RawDecodeRequest) throws -> DecodedRawImage {
        recorder?.record(request)
        gate?.enterAndWait()
        try Task.checkCancellation()
        if let failure { throw failure }

        let image = contentImage?.cropped(to: CGRect(origin: .zero, size: pixelSize))
            ?? CIImage(color: CIColor(red: 0.4, green: 0.5, blue: 0.6)).cropped(to: CGRect(origin: .zero, size: pixelSize))
        return DecodedRawImage(
            image: image,
            nativePixelSize: pixelSize,
            decodedPixelSize: pixelSize,
            baselineTemperature: 5_500,
            baselineTint: 0,
            metadata: syntheticMetadata
        )
    }
}

/// Spec §6.3 and §12.2: full-resolution export, serial-numbered filenames,
/// cancellation, and no partial output left behind.
final class PhotoExportTests: XCTestCase {
    private var directory: URL!
    private var sourceURL: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("PhotoExportTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        sourceURL = directory.appendingPathComponent("DSC0001.ARW")
        try Data(repeating: 0x22, count: 256).write(to: sourceURL)
    }

    override func tearDownWithError() throws {
        if let directory {
            try? FileManager.default.setAttributes(
                [.posixPermissions: NSNumber(value: 0o755)],
                ofItemAtPath: directory.path
            )
            try? FileManager.default.removeItem(at: directory)
        }
        directory = nil
        try super.tearDownWithError()
    }

    private func makeRequest(
        destination: URL? = nil,
        baseFilename: String = "DSC0001",
        adjustments: PhotoAdjustments = .neutral,
        format: ExportFormat = .jpeg,
        quality: Double = 0.9,
        bitDepth: ExportBitDepth = .eightBit,
        maximumWidth: Int? = nil,
        maximumHeight: Int? = nil,
        dpi: Double? = nil,
        exifRetentionPolicy: ExifRetentionPolicy = .preserveAll,
        collisionPolicy: ExportCollisionPolicy = .increment,
        watermark: Watermark? = nil
    ) -> ExportRequest {
        ExportRequest(
            sourceURL: sourceURL,
            adjustments: adjustments,
            destinationDirectory: destination ?? directory,
            baseFilename: baseFilename,
            format: format,
            quality: quality,
            bitDepth: bitDepth,
            maximumWidth: maximumWidth,
            maximumHeight: maximumHeight,
            dpi: dpi,
            exifRetentionPolicy: exifRetentionPolicy,
            collisionPolicy: collisionPolicy,
            watermark: watermark
        )
    }

    /// Averages every pixel inside `region` (image coordinates, origin
    /// top-left, matching `CGImage.cropping(to:)`'s own convention) into a
    /// single brightness value.
    private static func regionAverageBrightness(_ image: CGImage, region: CGRect) throws -> Int {
        guard let cropped = image.cropping(to: region) else {
            throw XCTSkip("region \(region) is outside the \(image.width)x\(image.height) image")
        }
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(
            data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(cropped, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return Int(bytes[0]) + Int(bytes[1]) + Int(bytes[2])
    }

    private func leftoverTemporaryFiles() throws -> [String] {
        try FileManager.default
            .contentsOfDirectory(atPath: directory.path)
            .filter { $0.hasPrefix(".lumaharbor-export-") || $0.hasSuffix(".tmp") }
    }

    // MARK: - Happy path

    func testExportWritesAJPEGAtFullResolution() async throws {
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder())
        let outcome = try await exporter.export(makeRequest())

        XCTAssertEqual(outcome.url.lastPathComponent, "DSC0001.jpg")
        XCTAssertTrue(FileManager.default.fileExists(atPath: outcome.url.path))
        XCTAssertGreaterThan(outcome.byteCount, 0)
        // Spec §6.3: the export re-decodes the original, it doesn't reuse the
        // screen-sized preview.
        XCTAssertEqual(outcome.pixelSize, CGSize(width: 64, height: 48))
    }

    func testExportedFileIsARealJPEG() async throws {
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder())
        let outcome = try await exporter.export(makeRequest())

        let data = try Data(contentsOf: outcome.url)
        XCTAssertEqual(Array(data.prefix(2)), [0xFF, 0xD8], "Missing JPEG start-of-image marker")

        let source = try XCTUnwrap(CGImageSourceCreateWithURL(outcome.url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.width, 64)
        XCTAssertEqual(image.height, 48)
    }

    func testExportedFileIsTaggedSRGB() async throws {
        // Spec §13.7: the exported JPEG must carry an sRGB profile.
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder())
        let outcome = try await exporter.export(makeRequest())

        let source = try XCTUnwrap(CGImageSourceCreateWithURL(outcome.url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let colorSpace = try XCTUnwrap(image.colorSpace)
        let name = colorSpace.name as String?
        XCTAssertEqual(
            name, CGColorSpace.sRGB as String,
            "Expected an sRGB profile, got \(name ?? "none")"
        )
    }

    func testAdjustmentsReachTheExportedPixels() async throws {
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder())
        let plain = try await exporter.export(makeRequest(baseFilename: "plain"))
        let bright = try await exporter.export(
            makeRequest(baseFilename: "bright", adjustments: PhotoAdjustments(exposure: 2))
        )

        let plainSize = try Data(contentsOf: plain.url).count
        let brightSize = try Data(contentsOf: bright.url).count
        XCTAssertNotEqual(plainSize, brightSize, "The adjustment never reached the encoder")
    }

    func testLeavesNoTemporaryFileBehindOnSuccess() async throws {
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder())
        _ = try await exporter.export(makeRequest())
        let leftovers = try leftoverTemporaryFiles()
        XCTAssertEqual(leftovers, [])
    }

    // MARK: - Collisions

    func testASecondExportGetsASerialSuffixRatherThanOverwriting() async throws {
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder())
        let first = try await exporter.export(makeRequest())
        let firstBytes = try Data(contentsOf: first.url)

        let second = try await exporter.export(makeRequest())
        XCTAssertEqual(second.url.lastPathComponent, "DSC0001-1.jpg")

        // Spec §6.3: silent overwriting is forbidden.
        let firstStillThere = try Data(contentsOf: first.url)
        XCTAssertEqual(firstStillThere, firstBytes)
    }

    func testCollisionCountingContinuesPastTheFirstSuffix() async throws {
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder())
        _ = try await exporter.export(makeRequest())
        _ = try await exporter.export(makeRequest())
        let third = try await exporter.export(makeRequest())
        XCTAssertEqual(third.url.lastPathComponent, "DSC0001-2.jpg")
    }

    // MARK: - Collision policy (Phase 5 Task 5.2)

    func testSkipPolicyLeavesTheExistingFileUntouchedAndThrowsADistinctError() async throws {
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder())
        let first = try await exporter.export(makeRequest())
        let firstBytes = try Data(contentsOf: first.url)

        do {
            _ = try await exporter.export(makeRequest(collisionPolicy: .skip))
            XCTFail("expected the second export to be skipped, not silently increment or overwrite")
        } catch let error as ExportError {
            guard case .skippedExistingFile = error else {
                return XCTFail("expected .skippedExistingFile, got \(error)")
            }
        }

        let stillThere = try Data(contentsOf: first.url)
        XCTAssertEqual(stillThere, firstBytes, "skip must never overwrite the existing file")
        let onlyOneFile = try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.hasSuffix(".jpg") }
        XCTAssertEqual(onlyOneFile, ["DSC0001.jpg"], "skip must never create a second, incremented file either")
    }

    func testSkipPolicyNeverDecodesWhenTheDestinationAlreadyExists() async throws {
        let recorder = DecodeRequestRecorder()
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder())
        _ = try await exporter.export(makeRequest())

        let recordingExporter = PhotoExporter(decoder: SyntheticRawDecoder(recorder: recorder))
        do {
            _ = try await recordingExporter.export(makeRequest(collisionPolicy: .skip))
        } catch is ExportError {
            // Expected -- see testSkipPolicyLeavesTheExistingFileUntouched...
        }

        XCTAssertTrue(recorder.requests.isEmpty, "skip must short-circuit before the expensive full-resolution decode, not decode and then discard the result")
    }

    func testSkipPolicyStillExportsNormallyWhenNothingCollides() async throws {
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder())
        let outcome = try await exporter.export(makeRequest(collisionPolicy: .skip))
        XCTAssertEqual(outcome.url.lastPathComponent, "DSC0001.jpg")
    }

    func testAskPolicyIsRejectedBeforeWritingOrDecodingAnything() async throws {
        let recorder = DecodeRequestRecorder()
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder(recorder: recorder))

        do {
            _ = try await exporter.export(makeRequest(collisionPolicy: .ask))
            XCTFail("expected .ask to be rejected -- there is no interactive prompt implemented")
        } catch let error as ExportError {
            guard case .collisionPolicyNotSupported = error else {
                return XCTFail("expected .collisionPolicyNotSupported, got \(error)")
            }
        }

        XCTAssertTrue(recorder.requests.isEmpty, "an unsupported policy must fail before ever touching the decoder")
        XCTAssertEqual(try leftoverTemporaryFiles(), [], "an unsupported policy must leave no temp file behind")
        let noOutput = try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.hasSuffix(".jpg") }
        XCTAssertEqual(noOutput, [], "an unsupported policy must never write an output file")
    }

    // MARK: - Watermark (Phase 5 Task 5.2)

    /// End-to-end: `WatermarkRendererTests` already proves the renderer
    /// itself positions/fades text correctly on a synthetic `CIImage` --
    /// this proves `PhotoExporter` actually calls it and the result reaches
    /// the real written file, not just the in-memory render.
    func testWatermarkTextReachesTheWrittenFile() async throws {
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder(pixelSize: CGSize(width: 200, height: 100)))
        let watermark = Watermark(text: "LumaHarbor", position: .bottomRight, opacity: 1, sizeFraction: 0.3)
        let outcome = try await exporter.export(makeRequest(format: .png, watermark: watermark))

        let source = try XCTUnwrap(CGImageSourceCreateWithURL(outcome.url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))

        let plainOutcome = try await exporter.export(makeRequest(baseFilename: "DSC0002", format: .png, watermark: nil))
        let plainSource = try XCTUnwrap(CGImageSourceCreateWithURL(plainOutcome.url as CFURL, nil))
        let plainImage = try XCTUnwrap(CGImageSourceCreateImageAtIndex(plainSource, 0, nil))

        let region = CGRect(x: image.width / 2, y: image.height / 2, width: image.width / 2, height: image.height / 2)
        XCTAssertNotEqual(
            try Self.regionAverageBrightness(image, region: region),
            try Self.regionAverageBrightness(plainImage, region: region),
            "the watermarked export's bottom-right corner must differ from the same export with no watermark"
        )
    }

    func testEveryCollisionPolicyErrorOffersANextStep() {
        for error in [ExportError.skippedExistingFile, .collisionPolicyNotSupported] {
            XCTAssertNotNil(error.errorDescription, "\(error) has no user-facing description")
        }
        XCTAssertNotNil(ExportError.collisionPolicyNotSupported.recoverySuggestion)
    }

    // MARK: - Cancellation

    func testCancellingAnExportStopsItAndRemovesThePartialOutput() async throws {
        let gate = DecodeGate()
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder(gate: gate))

        let task = Task { try await exporter.export(makeRequest()) }
        await waitUntil("the decode to start") { gate.started > 0 }

        task.cancel()

        do {
            _ = try await task.value
            XCTFail("A cancelled export should not report success")
        } catch {
            // Either surfaces; both mean the work stopped.
            let isCancellation = error is CancellationError
                || (error as? ExportError) == .cancelled
                || (error as? ExportError) == .decoding(.cancelled)
            XCTAssertTrue(isCancellation, "Expected a cancellation, got \(error)")
        }

        // Spec §6.3: no half-written .jpg that looks finished, no stray temp.
        let contents = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertFalse(
            contents.contains { $0.hasSuffix(".jpg") },
            "A cancelled export left output behind: \(contents)"
        )
        let leftovers = try leftoverTemporaryFiles()
        XCTAssertEqual(leftovers, [])
    }

    func testCancellationActuallyInterruptsTheDecode() async throws {
        // `Task.detached` doesn't inherit cancellation; this is the regression
        // guard for the bridge that makes it propagate. Without it the export
        // would run to completion and this test would time out on the gate.
        let gate = DecodeGate()
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder(gate: gate))

        let started = Date()
        let task = Task { try await exporter.export(makeRequest()) }
        await waitUntil("the decode to start") { gate.started > 0 }
        task.cancel()
        _ = try? await task.value

        XCTAssertLessThan(
            Date().timeIntervalSince(started), 4,
            "The export ignored cancellation and waited out the gate"
        )
    }

    func testCancellingAfterTheFileIsWrittenStillLosesTheRename() async throws {
        // Regression guard for the window between "temp file written" and
        // "rename". The JPEG is already on disk as a temp file; reading its byte
        // count is then held open by a gate that ignores cancellation. It hands
        // back a valid value after the caller has given up, and the export must
        // still refuse to publish the .jpg.
        let files = GatedFileManager()
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder(), fileManager: files)

        let task = Task { try await exporter.export(makeRequest()) }

        // Reaching the gate is proof that the file is written — no sleeping, no
        // guessing at timings.
        await waitUntil("the written file to be read") { files.gate.started > 0 }
        XCTAssertEqual(try leftoverTemporaryFiles().count, 1)

        task.cancel()
        files.gate.release()

        do {
            _ = try await task.value
            XCTFail("A cancelled export must not report success")
        } catch {
            XCTAssertEqual(error as? ExportError, .cancelled)
        }

        let contents = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertFalse(
            contents.contains { $0.hasSuffix(".jpg") },
            "Cancellation lost the race against the rename: \(contents)"
        )
        let leftovers = try leftoverTemporaryFiles()
        XCTAssertEqual(leftovers, [], "The temp file outlived the cancelled export")
    }

    func testAnUncancelledExportStillCompletesWhenTheGateIsReleased() async throws {
        // The mirror image of the test above: same gate, no
        // cancellation, so the rename must go through. Without this, the test
        // above would still pass if the exporter simply never published.
        let files = GatedFileManager()
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder(), fileManager: files)

        let task = Task { try await exporter.export(makeRequest()) }
        await waitUntil("the written file to be read") { files.gate.started > 0 }
        files.gate.release()

        let outcome = try await task.value
        XCTAssertEqual(outcome.url.lastPathComponent, "DSC0001.jpg")
        XCTAssertTrue(FileManager.default.fileExists(atPath: outcome.url.path))
        let leftovers = try leftoverTemporaryFiles()
        XCTAssertEqual(leftovers, [])
    }

    // MARK: - Failures

    func testAReadOnlyDestinationIsRefusedUpFront() async throws {
        try XCTSkipUnless(getuid() != 0, "Test must not run as root")

        let exporter = PhotoExporter(decoder: SyntheticRawDecoder())
        try FileManager.default.setAttributes(
            [.posixPermissions: NSNumber(value: 0o555)],
            ofItemAtPath: directory.path
        )

        do {
            _ = try await exporter.export(makeRequest())
            XCTFail("Exporting to a read-only folder should have thrown")
        } catch let error as ExportError {
            guard case .destinationNotWritable = error else {
                return XCTFail("Expected .destinationNotWritable, got \(error)")
            }
            XCTAssertNotNil(error.errorDescription)
            XCTAssertNotNil(error.recoverySuggestion)
        }
    }

    func testAMissingDestinationIsReportedAsUnavailable() async throws {
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder())
        let missing = directory.appendingPathComponent("NotMounted", isDirectory: true)

        do {
            _ = try await exporter.export(makeRequest(destination: missing))
            XCTFail("Exporting into a missing folder should have thrown")
        } catch let error as ExportError {
            guard case .destinationUnavailable = error else {
                return XCTFail("Expected .destinationUnavailable, got \(error)")
            }
        }
    }

    func testADecodeFailureIsSurfacedAndLeavesNothingBehind() async throws {
        let exporter = PhotoExporter(
            decoder: SyntheticRawDecoder(failure: .corruptedFile(path: "/tmp/x.ARW"))
        )

        do {
            _ = try await exporter.export(makeRequest())
            XCTFail("A corrupt source should have thrown")
        } catch let error as ExportError {
            guard case .decoding = error else {
                return XCTFail("Expected .decoding, got \(error)")
            }
        }

        let leftovers = try leftoverTemporaryFiles()
        XCTAssertEqual(leftovers, [])
        let contents = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertFalse(contents.contains { $0.hasSuffix(".jpg") })
    }

    func testEveryExportErrorOffersANextStep() {
        let errors: [ExportError] = [
            .destinationNotWritable(path: "/Volumes/SSD"),
            .destinationUnavailable(path: "/Volumes/SSD"),
            .couldNotFindUniqueName(baseName: "DSC0001"),
            .insufficientDiskSpace,
            .decoding(.corruptedFile(path: "/tmp/x.ARW")),
            .rendering(.insufficientDiskSpace),
            .formatNotSupported(.heic)
        ]
        for error in errors {
            XCTAssertNotNil(error.errorDescription, "\(error)")
            XCTAssertNotNil(error.recoverySuggestion, "\(error)")
        }
    }

    // MARK: - Format-aware export (Phase 1 Task 4)

    func testExportsAsPNG() async throws {
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder())
        let outcome = try await exporter.export(makeRequest(format: .png))

        XCTAssertEqual(outcome.url.lastPathComponent, "DSC0001.png")
        let data = try Data(contentsOf: outcome.url)
        XCTAssertEqual(Array(data.prefix(8)), [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A], "Missing PNG signature")
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(outcome.url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.width, 64)
        XCTAssertEqual(image.height, 48)
    }

    func testExportsAsTIFF() async throws {
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder())
        let outcome = try await exporter.export(makeRequest(format: .tiff))

        XCTAssertEqual(outcome.url.lastPathComponent, "DSC0001.tiff")
        let data = try Data(contentsOf: outcome.url)
        let isLittleEndianTIFF = Array(data.prefix(4)) == [0x49, 0x49, 0x2A, 0x00]
        let isBigEndianTIFF = Array(data.prefix(4)) == [0x4D, 0x4D, 0x00, 0x2A]
        XCTAssertTrue(isLittleEndianTIFF || isBigEndianTIFF, "Missing TIFF signature")
    }

    func testExportsAsHEIC() async throws {
        try XCTSkipUnless(ExportFormat.heic.isSupported(), "This machine's ImageIO build can't encode HEIC")
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder())
        let outcome = try await exporter.export(makeRequest(format: .heic))

        XCTAssertEqual(outcome.url.lastPathComponent, "DSC0001.heic")
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(outcome.url as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, ExportFormat.heic.utTypeIdentifier)
    }

    /// Existing JPEG behaviour must survive the generalization untouched --
    /// this is the same assertion `testExportWritesAJPEGAtFullResolution`
    /// already makes with an explicit `format: .jpeg` request instead of
    /// relying only on the default.
    func testExplicitJPEGFormatMatchesTheDefaultBehaviour() async throws {
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder())
        let outcome = try await exporter.export(makeRequest(format: .jpeg))
        XCTAssertEqual(outcome.url.lastPathComponent, "DSC0001.jpg")
        let data = try Data(contentsOf: outcome.url)
        XCTAssertEqual(Array(data.prefix(2)), [0xFF, 0xD8])
    }

    // MARK: - Capability guard

    /// Plan: "if a platform cannot encode one format, show disabled/
    /// unsupported UI instead of pretending success." The exporter itself
    /// must refuse before touching disk, not fail midway or silently
    /// downgrade to another format.
    func testUnsupportedFormatIsRejectedBeforeWritingAnything() async throws {
        let exporter = PhotoExporter(
            decoder: SyntheticRawDecoder(),
            encodableTypeIdentifiers: { [] }
        )

        do {
            _ = try await exporter.export(makeRequest(format: .heic))
            XCTFail("An unsupported format must not report success")
        } catch let error as ExportError {
            guard case .formatNotSupported(.heic) = error else {
                return XCTFail("Expected .formatNotSupported(.heic), got \(error)")
            }
        }

        // `directory` also holds the synthetic source fixture written in
        // `setUpWithError` -- the guard must reject before writing an
        // *export* output, not before the directory exists at all.
        let contents = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertEqual(contents, [sourceURL.lastPathComponent], "The capability guard must reject before writing anything: \(contents)")
    }

    func testASupportedFormatIsUnaffectedByAnUnrelatedCapabilityGap() async throws {
        // JPEG stays supported even when the injected capability set is
        // missing HEIC -- the guard checks the *requested* format only.
        let exporter = PhotoExporter(
            decoder: SyntheticRawDecoder(),
            encodableTypeIdentifiers: { [ExportFormat.jpeg.utTypeIdentifier] }
        )
        let outcome = try await exporter.export(makeRequest(format: .jpeg))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outcome.url.path))
    }

    // MARK: - Resizing

    func testMaximumWidthResizesTheExportedPixels() async throws {
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder(pixelSize: CGSize(width: 4_000, height: 3_000)))
        let outcome = try await exporter.export(makeRequest(format: .png, maximumWidth: 2_000))

        XCTAssertEqual(outcome.pixelSize, CGSize(width: 2_000, height: 1_500))
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(outcome.url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.width, 2_000)
        XCTAssertEqual(image.height, 1_500)
    }

    /// A photo that does not end on a whole pixel had a half transparent last
    /// row: a bright line in a JPEG, a dark one in a TIFF.
    func testAResizedExportHasNoLineAtItsEdges() async throws {
        let wide = CGSize(width: 600, height: 400), tall = CGSize(width: 400, height: 600)
        let crop = NormalizedCropRect(x: 0.123, y: 0.217, width: 0.6, height: 0.6)
        let cases: [(native: CGSize, crop: NormalizedCropRect?, expected: CGSize)] = [
            (wide, nil, CGSize(width: 205, height: 136)),
            (tall, nil, CGSize(width: 136, height: 205)),
            (wide, crop, CGSize(width: 205, height: 136))
        ]
        for format in [ExportFormat.jpeg, .png, .tiff] {
            for (index, item) in cases.enumerated() {
                var adjustments = PhotoAdjustments.neutral
                adjustments.geometry.crop = item.crop
                let outcome = try await PhotoExporter(decoder: SyntheticRawDecoder(pixelSize: item.native)).export(
                    makeRequest(adjustments: adjustments, format: format, maximumWidth: 205, maximumHeight: 205)
                )
                let name = "\(format) \(index)"
                let source = try XCTUnwrap(CGImageSourceCreateWithURL(outcome.url as CFURL, nil))
                let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
                XCTAssertEqual(outcome.pixelSize, item.expected, name)
                XCTAssertEqual(CGSize(width: image.width, height: image.height), item.expected, name)

                let pixels = try Self.pixels(of: image)
                let middle = pixels[(image.height / 2) * image.width + image.width / 2]
                for y in 0..<image.height {
                    for x in 0..<image.width where x == 0 || y == 0 || x == image.width - 1 || y == image.height - 1 {
                        let pixel = pixels[y * image.width + x]
                        for channel in 0..<4 where abs(Int(pixel[channel]) - Int(middle[channel])) > 2 {
                            return XCTFail("\(name): \(pixel) at \(x), \(y), but \(middle) in the middle")
                        }
                    }
                }
            }
        }
    }

    /// Four colors, and a crop that is not in the middle: nothing may move, turn or mirror.
    func testAResizedCropShowsTheCroppedPart() async throws {
        var adjustments = PhotoAdjustments.neutral
        adjustments.geometry.crop = NormalizedCropRect(x: 0.4, y: 0.1, width: 0.5, height: 0.5)
        let size = CGSize(width: 600, height: 400)
        let content = CIImage(color: CIColor(red: 0, green: 1, blue: 0)).cropped(to: CGRect(x: 0, y: 200, width: 300, height: 200))
            .composited(over: CIImage(color: CIColor(red: 0, green: 0, blue: 1)).cropped(to: CGRect(x: 0, y: 0, width: 300, height: 200)))
            .composited(over: CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 300, y: 0, width: 300, height: 200)))
            .composited(over: CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: CGRect(origin: .zero, size: size)))
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder(pixelSize: size, contentImage: content))
        let outcome = try await exporter.export(makeRequest(adjustments: adjustments, format: .png, maximumWidth: 101))
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(outcome.url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(CGSize(width: image.width, height: image.height), CGSize(width: 101, height: 67))
        let pixels = try Self.pixels(of: image)
        func color(_ x: Int, _ y: Int) -> [Bool] { pixels[y * image.width + x].prefix(3).map { $0 > 128 } }

        XCTAssertEqual(color(3, 3), [false, true, false], "green at the top left")
        XCTAssertEqual(color(97, 3), [true, true, true], "white at the top right")
        XCTAssertEqual(color(3, 63), [false, false, true], "blue at the bottom left")
        XCTAssertEqual(color(97, 63), [true, false, false], "red at the bottom right")
        // The middle of the photo is at a fifth of the width and four fifths of the height.
        let right = try XCTUnwrap((0..<image.width).first { color($0, 3) == [true, true, true] })
        let bottom = try XCTUnwrap((0..<image.height).first { color(97, $0) == [true, false, false] })
        XCTAssertEqual(Double(right), 0.2 * 101, accuracy: 1)
        XCTAssertEqual(Double(bottom), 0.8 * 67, accuracy: 1)
    }

    /// A quarter of a pixel or 1.9 pixels high: the one row that is left shows both halves.
    func testAVeryNarrowPhotoKeepsItsColor() async throws {
        for height in [10.0, 76] {
            let size = CGSize(width: 4_000, height: height)
            let upper = CGRect(x: 0, y: height / 2, width: 4_000, height: height / 2)
            let content = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: upper)
                .composited(over: CIImage(color: CIColor(red: 0, green: 0, blue: 1)).cropped(to: CGRect(origin: .zero, size: size)))
            let exporter = PhotoExporter(decoder: SyntheticRawDecoder(pixelSize: size, contentImage: content))
            let outcome = try await exporter.export(makeRequest(format: .png, maximumWidth: 100))
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(outcome.url as CFURL, nil))
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))

            XCTAssertEqual(outcome.pixelSize, CGSize(width: 100, height: 1))
            XCTAssertEqual(CGSize(width: image.width, height: image.height), outcome.pixelSize)
            let wrong = try Self.pixels(of: image).filter {
                abs(Int($0[0]) - Int($0[2])) > 20 || $0[0] < 150 || $0[1] > 20 || $0[3] != 255
            }
            XCTAssertEqual(wrong, [], "as much red as blue, \(height)")
        }
    }

    /// Also when the metadata only knows the size of the preview or the size
    /// before the photo was turned, and when a crop ends on half a pixel.
    func testTheReportedSizeIsThatOfTheFile() async throws {
        var cropped = PhotoAdjustments.neutral
        cropped.geometry.crop = NormalizedCropRect(x: 0.25, y: 0, width: 0.75, height: 1)
        let upright = SyntheticRawDecoder(
            pixelSize: CGSize(width: 40, height: 60), sensorSize: CGSize(width: 30, height: 20),
            metadataOverride: RawMetadata(orientation: 6)
        )
        let wide = SyntheticRawDecoder(pixelSize: CGSize(width: 602, height: 400))
        for (decoder, adjustments, height, expected) in [
            (upright, PhotoAdjustments.neutral, nil, CGSize(width: 40, height: 60)),
            (upright, .neutral, 30, CGSize(width: 20, height: 30)),
            (wide, cropped, 300, CGSize(width: 338, height: 300))
        ] {
            for format in ExportFormat.allCases where format.isSupported() {
                let outcome = try await PhotoExporter(decoder: decoder).export(
                    makeRequest(adjustments: adjustments, format: format, maximumHeight: height)
                )
                let source = try XCTUnwrap(CGImageSourceCreateWithURL(outcome.url as CFURL, nil))
                let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
                XCTAssertEqual(CGSize(width: image.width, height: image.height), expected, "\(format)")
                XCTAssertEqual(outcome.pixelSize, expected, "\(format)")
            }
        }
    }

    /// Red, green, blue and alpha, from the top left.
    private static func pixels(of image: CGImage) throws -> [[UInt8]] {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try XCTUnwrap(CGContext(
            data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return stride(from: 0, to: bytes.count, by: 4).map { Array(bytes[$0..<($0 + 4)]) }
    }

    func testNoResizeCapKeepsTheFullNativeSize() async throws {
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder(pixelSize: CGSize(width: 4_000, height: 3_000)))
        let outcome = try await exporter.export(makeRequest(format: .png))
        XCTAssertEqual(outcome.pixelSize, CGSize(width: 4_000, height: 3_000))
    }

    // MARK: - Geometry (Phase 2 Task 2)

    func testExportAppliesCropToTheOutputDimensions() async throws {
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder(pixelSize: CGSize(width: 4_000, height: 3_000)))
        var adjustments = PhotoAdjustments.neutral
        adjustments.geometry.crop = NormalizedCropRect(x: 0, y: 0, width: 0.5, height: 0.5)
        let outcome = try await exporter.export(makeRequest(adjustments: adjustments, format: .png))

        XCTAssertEqual(outcome.pixelSize, CGSize(width: 2_000, height: 1_500))
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(outcome.url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.width, 2_000, "the actual written file must match what pixelSize reports")
        XCTAssertEqual(image.height, 1_500)
    }

    func testExportAppliesRotationSwappingTheOutputDimensions() async throws {
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder(pixelSize: CGSize(width: 4_000, height: 3_000)))
        var adjustments = PhotoAdjustments.neutral
        adjustments.geometry.rotationDegrees = 90
        let outcome = try await exporter.export(makeRequest(adjustments: adjustments, format: .png))

        XCTAssertEqual(outcome.pixelSize, CGSize(width: 3_000, height: 4_000))
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(outcome.url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.width, 3_000)
        XCTAssertEqual(image.height, 4_000)
    }

    func testExportCombinesCropAndRotationForTheOutputDimensions() async throws {
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder(pixelSize: CGSize(width: 4_000, height: 2_000)))
        var adjustments = PhotoAdjustments.neutral
        adjustments.geometry.crop = NormalizedCropRect(x: 0, y: 0, width: 0.5, height: 0.5)
        adjustments.geometry.rotationDegrees = 90
        let outcome = try await exporter.export(makeRequest(adjustments: adjustments, format: .png))

        // Rotate first: 4000x2000 -> swapped to 2000x4000. Crop 0.5x0.5 of
        // *that* -> 1000x2000 (a symmetric crop fraction, so this
        // particular case happens to land on the same numbers either
        // order -- see GeometryRendererTests
        // .testAppliedPixelSizeCombinesRotateAndCrop for an asymmetric
        // crop that actually distinguishes rotate-then-crop from the
        // reverse).
        XCTAssertEqual(outcome.pixelSize, CGSize(width: 1_000, height: 2_000))
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(outcome.url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.width, 1_000)
        XCTAssertEqual(image.height, 2_000)
    }

    /// The bug this pins: before this task, `maximumWidth`/`maximumHeight`
    /// fit against the *native* decode size, ignoring any crop. A native
    /// 4000x2000 (2:1) source cropped to a 1000x1000 (1:1) square has a
    /// different aspect ratio than its source, so fitting `maximumWidth`
    /// against the wrong reference produces a visibly different (and
    /// wrong) result: 500x250 (native-relative, the bug) vs. the correct
    /// 500x500 (cropped-relative).
    func testMaximumWidthFitsAgainstTheCroppedSizeNotTheNativeSize() async throws {
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder(pixelSize: CGSize(width: 4_000, height: 2_000)))
        var adjustments = PhotoAdjustments.neutral
        adjustments.geometry.crop = NormalizedCropRect(x: 0, y: 0, width: 0.25, height: 0.5)
        let outcome = try await exporter.export(
            makeRequest(adjustments: adjustments, format: .png, maximumWidth: 500)
        )

        // Cropped size is 1000x1000; capping at maximumWidth 500 halves it
        // to 500x500 -- not 500x250, which is what fitting against the
        // uncropped 4000x2000 native size would (wrongly) produce.
        XCTAssertEqual(outcome.pixelSize, CGSize(width: 500, height: 500))
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(outcome.url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.width, 500)
        XCTAssertEqual(image.height, 500)
    }

    func testNeutralGeometryExportMatchesTheUncroppedNativeSize() async throws {
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder(pixelSize: CGSize(width: 4_000, height: 3_000)))
        let outcome = try await exporter.export(makeRequest(adjustments: .neutral, format: .png))
        XCTAssertEqual(outcome.pixelSize, CGSize(width: 4_000, height: 3_000))
    }

    // MARK: - Local adjustments (Phase 4 Task 4.2)

    /// The bug this pins: it would be easy for a local adjustment to
    /// visibly apply in the interactive preview (which recomputes from a
    /// downsampled decode on every slider move) while a full-resolution
    /// export silently skips it -- exactly the class of bug the plan calls
    /// out ("full-resolution export must apply the same geometry, not just
    /// the preview cache"), now extended to local adjustments. Reads the
    /// actual written file's own pixels, not just its dimensions (geometry's
    /// own export tests only need dimensions since crop/rotate change
    /// those; a local adjustment never does, so content is the only signal
    /// that it ran at all).
    func testExportAppliesALocalExposureGradientToTheWrittenFile() async throws {
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder(pixelSize: CGSize(width: 200, height: 100)))
        var adjustments = PhotoAdjustments.neutral
        adjustments.localAdjustments = [
            LocalAdjustment(
                kind: .linearGradient,
                geometry: LocalAdjustmentGeometry(x: 0.5, y: 0.5, angleDegrees: 0, range: 0.3, feather: 5),
                adjustments: LocalAdjustmentPatch(exposure: 3)
            )
        ]
        let outcome = try await exporter.export(makeRequest(adjustments: adjustments, format: .png))

        let source = try XCTUnwrap(CGImageSourceCreateWithURL(outcome.url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))

        func brightness(atFractionOfWidth fraction: CGFloat) throws -> Int {
            var bytes = [UInt8](repeating: 0, count: 4)
            let context = try XCTUnwrap(CGContext(
                data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            let x = CGFloat(image.width) * fraction
            let y = CGFloat(image.height) / 2
            context.draw(image, in: CGRect(
                x: -x, y: -(CGFloat(image.height) - 1 - y),
                width: CGFloat(image.width), height: CGFloat(image.height)
            ))
            return Int(bytes[0]) + Int(bytes[1]) + Int(bytes[2])
        }

        let effectSide = try brightness(atFractionOfWidth: 0.95)
        let farSide = try brightness(atFractionOfWidth: 0.02)
        XCTAssertGreaterThan(
            effectSide, farSide + 30,
            "the exported file's own pixels must show the local exposure boost near the gradient's effect side, not just the in-memory preview"
        )
    }

    func testDisabledLocalAdjustmentIsNotAppliedToTheExportedFile() async throws {
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder(pixelSize: CGSize(width: 200, height: 100)))
        var adjustments = PhotoAdjustments.neutral
        adjustments.localAdjustments = [
            LocalAdjustment(
                kind: .linearGradient,
                isEnabled: false,
                geometry: LocalAdjustmentGeometry(x: 0.5, y: 0.5, angleDegrees: 0, range: 1, feather: 0),
                adjustments: LocalAdjustmentPatch(exposure: 3)
            )
        ]
        let outcome = try await exporter.export(makeRequest(adjustments: adjustments, format: .png))

        let source = try XCTUnwrap(CGImageSourceCreateWithURL(outcome.url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(
            data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(image.width), height: CGFloat(image.height)))
        // The synthetic decoder's own flat source colour (0.4, 0.5, 0.6) --
        // a disabled entry must render as if it were never added.
        XCTAssertLessThanOrEqual(abs(Int(bytes[0]) - Int(0.4 * 255)), 3)
    }

    // MARK: - Spot heal / clone (Task 4.4)

    /// Left half pure blue, right half pure red -- gives clone/heal an
    /// actual source/target content difference to prove was copied. Reused
    /// by both spot heal export tests below.
    private func makeHalvesContentImage(size: CGSize) -> CIImage {
        let halfWidth = size.width / 2
        let left = CIImage(color: CIColor(red: 0, green: 0, blue: 1))
            .cropped(to: CGRect(x: 0, y: 0, width: halfWidth, height: size.height))
        let right = CIImage(color: CIColor(red: 1, green: 0, blue: 0))
            .cropped(to: CGRect(x: halfWidth, y: 0, width: size.width - halfWidth, height: size.height))
        return left.composited(over: right).cropped(to: CGRect(origin: .zero, size: size))
    }

    private func redChannel(of image: CGImage, atFractionOfWidth fraction: CGFloat) throws -> Int {
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(
            data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let x = CGFloat(image.width) * fraction
        let y = CGFloat(image.height) / 2
        context.draw(image, in: CGRect(
            x: -x, y: -(CGFloat(image.height) - 1 - y),
            width: CGFloat(image.width), height: CGFloat(image.height)
        ))
        return Int(bytes[0])
    }

    func testExportAppliesSpotHealCloneToTheWrittenFile() async throws {
        let pixelSize = CGSize(width: 200, height: 100)
        let content = makeHalvesContentImage(size: pixelSize)
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder(pixelSize: pixelSize, contentImage: content))
        var adjustments = PhotoAdjustments.neutral
        adjustments.localAdjustments = [
            LocalAdjustment(
                kind: .spotHeal,
                geometry: LocalAdjustmentGeometry(x: 0.2, y: 0.5, sourceX: 0.8, sourceY: 0.5, radius: 0.1, feather: 0, healMode: .clone)
            )
        ]
        let outcome = try await exporter.export(makeRequest(adjustments: adjustments, format: .png))

        let source = try XCTUnwrap(CGImageSourceCreateWithURL(outcome.url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))

        let atTarget = try redChannel(of: image, atFractionOfWidth: 0.2)
        let farFromTarget = try redChannel(of: image, atFractionOfWidth: 0.02)
        XCTAssertGreaterThan(
            atTarget, 200,
            "the exported file's own pixels must show the cloned red content at the target point, not just the in-memory preview -- got \(atTarget)"
        )
        XCTAssertLessThanOrEqual(farFromTarget, 5, "outside the brush radius, the exported file must be untouched")
    }

    func testDisabledSpotHealIsNotAppliedToTheExportedFile() async throws {
        let pixelSize = CGSize(width: 200, height: 100)
        let content = makeHalvesContentImage(size: pixelSize)
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder(pixelSize: pixelSize, contentImage: content))
        var adjustments = PhotoAdjustments.neutral
        adjustments.localAdjustments = [
            LocalAdjustment(
                kind: .spotHeal,
                isEnabled: false,
                geometry: LocalAdjustmentGeometry(x: 0.2, y: 0.5, sourceX: 0.8, sourceY: 0.5, radius: 0.1, feather: 0, healMode: .clone)
            )
        ]
        let outcome = try await exporter.export(makeRequest(adjustments: adjustments, format: .png))

        let source = try XCTUnwrap(CGImageSourceCreateWithURL(outcome.url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let atTarget = try redChannel(of: image, atFractionOfWidth: 0.2)
        XCTAssertLessThanOrEqual(atTarget, 5, "a disabled spot heal entry must render as if it were never added")
    }

    // MARK: - DPI metadata

    func testDPIIsWrittenToTheExportedFile() async throws {
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder())
        let outcome = try await exporter.export(makeRequest(format: .png, dpi: 300))

        let source = try XCTUnwrap(CGImageSourceCreateWithURL(outcome.url as CFURL, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        XCTAssertEqual(properties[kCGImagePropertyDPIWidth] as? Double, 300)
        XCTAssertEqual(properties[kCGImagePropertyDPIHeight] as? Double, 300)
    }

    func testNoDPIRequestLeavesTheEncodersOwnDefault() async throws {
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder())
        let outcome = try await exporter.export(makeRequest(format: .png, dpi: nil))

        let source = try XCTUnwrap(CGImageSourceCreateWithURL(outcome.url as CFURL, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        // Not asserting a specific fallback value (that's the encoder's own
        // business) -- only that requesting no DPI didn't crash and still
        // produced a valid, readable file.
        XCTAssertNotNil(properties[kCGImagePropertyPixelWidth])
    }

    // MARK: - Bit depth

    func testSixteenBitTIFFProducesASixteenBitPerChannelFile() async throws {
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder())
        let outcome = try await exporter.export(makeRequest(format: .tiff, bitDepth: .sixteenBit))

        let source = try XCTUnwrap(CGImageSourceCreateWithURL(outcome.url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.bitsPerComponent, 16)
    }

    private func makeSixteenBitAlphaContentImage() throws -> CIImage {
        let extent = CGRect(x: 0, y: 0, width: 8, height: 8)
        let source = CIImage(color: CIColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 0.5))
            .cropped(to: extent)
        let context = CIContext(options: [.cacheIntermediates: false])
        let cgImage = try XCTUnwrap(context.createCGImage(
            source,
            from: extent,
            format: .RGBA16,
            colorSpace: CGColorSpace(name: CGColorSpace.sRGB)
        ))
        XCTAssertNotEqual(cgImage.alphaInfo, .none)
        XCTAssertEqual(cgImage.bitsPerComponent, 16)
        return CIImage(cgImage: cgImage)
    }

    func testSixteenBitTIFFIsRGBWithoutAnAlphaChannel() async throws {
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder(
            pixelSize: CGSize(width: 8, height: 8),
            contentImage: try makeSixteenBitAlphaContentImage()
        ))
        let outcome = try await exporter.export(makeRequest(format: .tiff, bitDepth: .sixteenBit))

        let source = try XCTUnwrap(CGImageSourceCreateWithURL(outcome.url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.alphaInfo, .none)
    }

    func testEightBitTIFFIsRGBWithoutAnAlphaChannel() async throws {
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder(
            pixelSize: CGSize(width: 8, height: 8),
            contentImage: try makeSixteenBitAlphaContentImage()
        ))
        let outcome = try await exporter.export(makeRequest(format: .tiff, bitDepth: .eightBit))

        let source = try XCTUnwrap(CGImageSourceCreateWithURL(outcome.url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.bitsPerComponent, 8)
        XCTAssertTrue([CGImageAlphaInfo.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo))
    }

    func testSixteenBitTIFFUsesTheVersionedReferenceOutputTransform() async throws {
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder())
        let outcome = try await exporter.export(ExportRequest(
            sourceURL: sourceURL,
            adjustments: .neutral,
            destinationDirectory: directory,
            baseFilename: "reference",
            format: .tiff,
            bitDepth: .sixteenBit
        ))

        XCTAssertEqual(
            outcome.rawRenderRecipe?.outputTransformID,
            RawOutputTransformID.referenceTIFFSRGB16V1.rawValue
        )
    }

    func testEightBitTIFFProducesAnEightBitPerChannelFile() async throws {
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder())
        let outcome = try await exporter.export(makeRequest(format: .tiff, bitDepth: .eightBit))

        let source = try XCTUnwrap(CGImageSourceCreateWithURL(outcome.url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.bitsPerComponent, 8)
    }

    /// Bit depth only means something for TIFF in this foundation version --
    /// requesting 16-bit against a JPEG must not crash or change JPEG's own
    /// (always 8-bit) output.
    func testBitDepthIsIgnoredForFormatsThatDontSupportAChoice() async throws {
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder())
        let outcome = try await exporter.export(makeRequest(format: .jpeg, bitDepth: .sixteenBit))

        let source = try XCTUnwrap(CGImageSourceCreateWithURL(outcome.url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.bitsPerComponent, 8)
    }

    // MARK: - EXIF retention

    func testPreserveAllWritesCameraMetadataIntoTheExportedFile() async throws {
        let decoder = SyntheticRawDecoder(metadataOverride: RawMetadata(cameraMake: "SONY", cameraModel: "ILCE-7M4"))
        let exporter = PhotoExporter(decoder: decoder)
        let outcome = try await exporter.export(makeRequest(format: .tiff, exifRetentionPolicy: .preserveAll))

        let source = try XCTUnwrap(CGImageSourceCreateWithURL(outcome.url as CFURL, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let tiff = try XCTUnwrap(properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any])
        XCTAssertEqual(tiff[kCGImagePropertyTIFFMake] as? String, "SONY")
    }

    func testRemoveAllStripsCameraMetadataFromTheExportedFile() async throws {
        let decoder = SyntheticRawDecoder(metadataOverride: RawMetadata(cameraMake: "SONY", cameraModel: "ILCE-7M4"))
        let exporter = PhotoExporter(decoder: decoder)
        let outcome = try await exporter.export(makeRequest(format: .tiff, exifRetentionPolicy: .removeAll))

        let source = try XCTUnwrap(CGImageSourceCreateWithURL(outcome.url as CFURL, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        XCTAssertNil(tiff?[kCGImagePropertyTIFFMake], "removeAll must not leak the camera make into the exported file")
    }

    /// P1 fix (independent review finding): `SyntheticRawDecoder`'s
    /// `metadataOverride` stands in for the *source RAW file's own*
    /// un-rotated EXIF orientation tag (e.g. 6 for a portrait shot) --
    /// exactly what `CoreImageRawDecoder.decode(_:)` reads straight off
    /// disk, independent of what `CIRAWFilter.outputImage` itself does to
    /// the pixels. Real `CIRAWFilter` output is already rotated to display
    /// orientation, so writing that same source tag onto the exported
    /// (already-rotated) pixels would tell any EXIF-aware viewer to rotate
    /// an already-upright image a second time. Neither `preserveAll` nor
    /// `partial` may let that tag reach the exported file. Asserts "absent
    /// or 1 (normal)" rather than strictly absent: some encoders (TIFF,
    /// confirmed by hand) stamp their own default orientation of 1 even when
    /// the caller writes nothing at all -- 1 is exactly the semantically
    /// correct "no further rotation needed" value for already-oriented
    /// pixels, so it is an acceptable outcome, unlike the source's actual 6.
    func testPreserveAllNeverWritesTheSourcesOrientationTagIntoTheExportedFile() async throws {
        let decoder = SyntheticRawDecoder(metadataOverride: RawMetadata(orientation: 6))
        let exporter = PhotoExporter(decoder: decoder)
        let outcome = try await exporter.export(makeRequest(format: .tiff, exifRetentionPolicy: .preserveAll))

        let source = try XCTUnwrap(CGImageSourceCreateWithURL(outcome.url as CFURL, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        assertExportedOrientationIsNeverTheSourcesNonNormalValue(properties)
    }

    func testPartialNeverWritesTheSourcesOrientationTagIntoTheExportedFile() async throws {
        let decoder = SyntheticRawDecoder(metadataOverride: RawMetadata(orientation: 6))
        let exporter = PhotoExporter(decoder: decoder)
        let outcome = try await exporter.export(makeRequest(format: .tiff, exifRetentionPolicy: .partial))

        let source = try XCTUnwrap(CGImageSourceCreateWithURL(outcome.url as CFURL, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        assertExportedOrientationIsNeverTheSourcesNonNormalValue(properties)
    }

    /// Regression guard: `removeAll` already happened to avoid this bug (it
    /// drops all metadata including orientation), and the P1 fix must not
    /// change that.
    func testRemoveAllStillNeverWritesOrientation() async throws {
        let decoder = SyntheticRawDecoder(metadataOverride: RawMetadata(orientation: 6))
        let exporter = PhotoExporter(decoder: decoder)
        let outcome = try await exporter.export(makeRequest(format: .tiff, exifRetentionPolicy: .removeAll))

        let source = try XCTUnwrap(CGImageSourceCreateWithURL(outcome.url as CFURL, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        assertExportedOrientationIsNeverTheSourcesNonNormalValue(properties)
    }

    private func assertExportedOrientationIsNeverTheSourcesNonNormalValue(
        _ properties: [CFString: Any],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let value = properties[kCGImagePropertyOrientation] as? Int
        XCTAssertTrue(
            value == nil || value == 1,
            "exported orientation must be absent or 1 (normal), never the source RAW's own tag -- got \(String(describing: value))",
            file: file, line: line
        )
    }

    // MARK: - Full resolution, not the preview cache

    func testExportAlwaysRequestsAFullQualityDecodeRegardlessOfPreviewState() async throws {
        let recorder = DecodeRequestRecorder()
        let exporter = PhotoExporter(decoder: SyntheticRawDecoder(recorder: recorder))
        _ = try await exporter.export(makeRequest())

        XCTAssertEqual(recorder.requests.count, 1)
        XCTAssertEqual(recorder.requests.first?.quality, .full, "Export must never reuse a preview-sized decode")
    }
}
