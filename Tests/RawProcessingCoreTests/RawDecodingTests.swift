import CoreGraphics
import XCTest
@testable import RawProcessingCore

/// Everything here runs without a real RAW file. Spec §10 needs "missing",
/// "damaged" and "unsupported" to be told apart, and each maps to a different
/// thing the user is asked to do.
final class RawDecodingTests: XCTestCase {
    func testDirectWhiteBalanceRequestRejectsNonFiniteTintInsteadOfResettingIt() {
        for tint in [Double.nan, .infinity, -.infinity] {
            XCTAssertNil(CoreImageRawDecoder.resolvedWhiteBalance(
                for: RawWhiteBalance(temperatureOffsetKelvin: 450, tintOffset: tint),
                baselineTemperature: 5500,
                baselineTint: 0
            ))
        }
    }

    private var directory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("RawDecodingTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let directory { try? FileManager.default.removeItem(at: directory) }
        directory = nil
        try super.tearDownWithError()
    }

    func testAdobeProcess2012CompatibilityUsesTheLegacyWireValue() throws {
        let decoded = try JSONDecoder().decode(
            RawRenderingCompatibility.self,
            from: Data("\"adobeProcess2012\"".utf8)
        )

        XCTAssertEqual(decoded, .adobeProcess2012V1)
        XCTAssertEqual(
            try JSONDecoder().decode(String.self, from: JSONEncoder().encode(decoded)),
            "adobeProcess2012"
        )
    }

    // MARK: - Scale factor

    func testFullQualityNeverScales() {
        XCTAssertEqual(
            CoreImageRawDecoder.scaleFactor(
                nativeSize: CGSize(width: 6_000, height: 4_000),
                maximumPixelDimension: nil
            ),
            1
        )
    }

    func testPreviewFitsTheLongestEdge() {
        let scale = CoreImageRawDecoder.scaleFactor(
            nativeSize: CGSize(width: 6_000, height: 4_000),
            maximumPixelDimension: 1_500
        )
        XCTAssertEqual(scale, 0.25, accuracy: 1e-9)
    }

    func testPortraitOrientationUsesTheHeight() {
        let scale = CoreImageRawDecoder.scaleFactor(
            nativeSize: CGSize(width: 4_000, height: 6_000),
            maximumPixelDimension: 1_500
        )
        XCTAssertEqual(scale, 0.25, accuracy: 1e-9)
    }

    func testNeverUpscalesASmallFile() {
        // Spec §9 sizes previews to the display; blowing a small RAW up to the
        // request would waste memory for no visible gain.
        let scale = CoreImageRawDecoder.scaleFactor(
            nativeSize: CGSize(width: 800, height: 600),
            maximumPixelDimension: 4_000
        )
        XCTAssertEqual(scale, 1)
    }

    func testDegenerateSizeFallsBackToOneToOne() {
        XCTAssertEqual(
            CoreImageRawDecoder.scaleFactor(nativeSize: .zero, maximumPixelDimension: 1_000),
            1
        )
    }

    // MARK: - DecodedRawImage.scaleFactor (spec §7 Gate B3)

    private func makeDecodedImage(nativePixelSize: CGSize, decodedPixelSize: CGSize) -> DecodedRawImage {
        DecodedRawImage(
            image: CIImage.empty(),
            nativePixelSize: nativePixelSize,
            decodedPixelSize: decodedPixelSize,
            baselineTemperature: 5_500,
            baselineTint: 0,
            metadata: RawMetadata()
        )
    }

    func testFullResolutionDecodeReportsScaleFactorOfOne() {
        let decoded = makeDecodedImage(
            nativePixelSize: CGSize(width: 6_000, height: 4_000),
            decodedPixelSize: CGSize(width: 6_000, height: 4_000)
        )
        XCTAssertEqual(decoded.scaleFactor, 1)
    }

    func testDownsampledDecodeReportsAFractionalScaleFactor() {
        let decoded = makeDecodedImage(
            nativePixelSize: CGSize(width: 6_000, height: 4_000),
            decodedPixelSize: CGSize(width: 1_600, height: 1_067)
        )
        XCTAssertEqual(decoded.scaleFactor, 1_600.0 / 6_000.0, accuracy: 1e-9)
    }

    func testDegenerateNativeSizeFallsBackToOneForScaleFactor() {
        let decoded = makeDecodedImage(nativePixelSize: .zero, decodedPixelSize: CGSize(width: 100, height: 100))
        XCTAssertEqual(decoded.scaleFactor, 1)
    }

    // MARK: - Decode quality

    func testDraftModeIsOnlyForInteractiveWork() {
        XCTAssertTrue(DecodeQuality.thumbnail(maximumPixelDimension: 512).allowsDraftMode)
        XCTAssertTrue(DecodeQuality.interactive(maximumPixelDimension: 1_600).allowsDraftMode)
        // Spec §6.3: an export must not use the draft demosaic.
        XCTAssertFalse(DecodeQuality.highQuality(maximumPixelDimension: 1_600).allowsDraftMode)
        XCTAssertFalse(DecodeQuality.full.allowsDraftMode)
    }

    func testOnlyFullDecodeIgnoresAPixelBudget() {
        XCTAssertNil(DecodeQuality.full.maximumPixelDimension)
        XCTAssertEqual(DecodeQuality.interactive(maximumPixelDimension: 900).maximumPixelDimension, 900)
    }

    func testDecoderResolvesTheOffsetAgainstItsActualBaseline() throws {
        let baseline = 4_536.72802734375
        let request = RawWhiteBalance(
            temperatureOffsetKelvin: -175.79691980772682 * WhiteBalancePresentation.kelvinPerStoredUnit,
            tintOffset: 0
        )

        let result = CoreImageRawDecoder.resolvedWhiteBalance(
            for: request,
            baselineTemperature: baseline,
            baselineTint: 0
        )

        let resolved = try XCTUnwrap(result)
        XCTAssertEqual(
            resolved.temperatureOffsetKelvin,
            WhiteBalancePresentation.minimumKelvin - baseline,
            accuracy: 0.01,
            "the decoder must never receive the negative Kelvin from the legacy formula"
        )
        XCTAssertEqual(resolved.tintOffset, 0)
    }

    func testDecoderRejectsAnInvalidBaselineBeforeAssigningNativeFilterValues() {
        let request = RawWhiteBalance(temperatureOffsetKelvin: 900, tintOffset: 25)

        XCTAssertNil(
            CoreImageRawDecoder.resolvedWhiteBalance(
                for: request,
                baselineTemperature: .nan,
                baselineTint: 0
            )
        )
    }

    func testAdobePolicyKeepsThePreserveDefaultsDecoderVectorSeparateFromSliderValues() {
        let vector = CoreImageRawPolicy.optionVector(for: .adobeProcess2012V1)

        XCTAssertNil(vector?.exposure)
        XCTAssertNil(vector?.boostAmount)
        XCTAssertNotEqual(vector?.id, "native-v1")
    }

    // MARK: - Error classification

    func testMissingFileIsReportedAsUnavailableNotCorrupt() {
        let decoder = CoreImageRawDecoder()
        let missing = directory.appendingPathComponent("nope.ARW")

        XCTAssertThrowsError(try decoder.decode(RawDecodeRequest(url: missing))) { error in
            guard case RawDecodingError.fileUnavailable = error else {
                return XCTFail("Expected .fileUnavailable, got \(error)")
            }
        }
    }

    func testGarbageBytesAreReportedAsCorrupt() throws {
        let decoder = CoreImageRawDecoder()
        let broken = directory.appendingPathComponent("broken.ARW")
        try Data(repeating: 0xAB, count: 4_096).write(to: broken)

        XCTAssertThrowsError(try decoder.decode(RawDecodeRequest(url: broken))) { error in
            guard case RawDecodingError.corruptedFile = error else {
                return XCTFail("Expected .corruptedFile, got \(error)")
            }
        }
    }

    func testEmptyFileIsReportedAsCorrupt() throws {
        let decoder = CoreImageRawDecoder()
        let empty = directory.appendingPathComponent("empty.ARW")
        try Data().write(to: empty)

        XCTAssertThrowsError(try decoder.decode(RawDecodeRequest(url: empty)))
    }

    func testSupportsFileIsSafeOnRubbish() throws {
        // The scanner calls this on every candidate; it must never throw.
        let decoder = CoreImageRawDecoder()
        let broken = directory.appendingPathComponent("broken.ARW")
        try Data(repeating: 0x00, count: 128).write(to: broken)
        XCTAssertFalse(decoder.supportsFile(at: broken))
        XCTAssertFalse(decoder.supportsFile(at: directory.appendingPathComponent("absent.ARW")))
        XCTAssertNil(CoreImageRawDecoder.whiteBalanceBaseline(at: broken))
        XCTAssertNil(CoreImageRawDecoder.whiteBalanceBaseline(at: directory.appendingPathComponent("absent.ARW")))
    }

    func testCameraWhiteBalanceIsReadAgainOnlyWhenTheFileChanges() async throws {
        final class Reads: @unchecked Sendable { var count = 0 }
        let reads = Reads()
        let url = directory.appendingPathComponent("camera.ARW")
        // The size stands for what the camera recorded; a short file is damaged.
        let reader = CameraWhiteBalanceReader { url in
            reads.count += 1
            guard let size = try? Data(contentsOf: url).count, size > 10 else { return nil }
            return .init(temperatureKelvin: Double(size), tint: 0)
        }
        func write(_ size: Int, modified: TimeInterval) throws {
            try Data(count: size).write(to: url)
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSince1970: modified)], ofItemAtPath: url.path
            )
        }

        var baseline = await reader.baseline(at: url)
        XCTAssertNil(baseline, "no file yet")
        try write(5, modified: 1)
        for _ in 0..<2 {
            baseline = await reader.baseline(at: url)
            XCTAssertNil(baseline, "still being copied")
        }
        XCTAssertEqual(reads.count, 3, "a damaged file is not remembered")
        try write(4500, modified: 2)
        for _ in 0..<3 {
            baseline = await reader.baseline(at: url)
            XCTAssertEqual(baseline?.temperatureKelvin, 4500)
        }
        XCTAssertEqual(reads.count, 4)
        try write(6200, modified: 2)
        baseline = await reader.baseline(at: url)
        XCTAssertEqual(baseline?.temperatureKelvin, 6200, "another size")
        try write(6200, modified: 3)
        _ = await reader.baseline(at: url)
        XCTAssertEqual(reads.count, 6, "another date")
        try write(5, modified: 4)
        baseline = await reader.baseline(at: url)
        XCTAssertNil(baseline, "damaged later")
    }

    func testEveryUserFacingErrorOffersANextStep() {
        // Spec §10: no dead ends.
        let errors: [RawDecodingError] = [
            .fileUnavailable(path: "/Volumes/SSD/a.ARW"),
            .unsupportedFormat(path: "/Volumes/SSD/a.ARW"),
            .corruptedFile(path: "/Volumes/SSD/a.ARW"),
            .decodeFailed(path: "/Volumes/SSD/a.ARW", reason: "test")
        ]
        for error in errors {
            XCTAssertNotNil(error.errorDescription, "\(error)")
            XCTAssertNotNil(error.recoverySuggestion, "\(error)")
        }
    }

    func testUnsupportedMessageDoesNotLeakThePath() {
        // Spec §10: don't put unnecessary technical detail in front of the user.
        let error = RawDecodingError.unsupportedFormat(path: "/Volumes/Private/secret/a.ARW")
        XCTAssertFalse(error.errorDescription?.contains("secret") ?? true)
    }

    // MARK: - Candidate extensions

    func testSonyARWIsACandidateExtension() {
        // The MVP's required acceptance format.
        XCTAssertTrue(CoreImageRawDecoder.candidateFileExtensions.contains("arw"))
    }

    func testCandidateExtensionsAreLowercasedForCaseInsensitiveMatching() {
        for ext in CoreImageRawDecoder.candidateFileExtensions {
            XCTAssertEqual(ext, ext.lowercased())
        }
    }

    func testJPEGIsNotTreatedAsARaw() {
        XCTAssertFalse(CoreImageRawDecoder.candidateFileExtensions.contains("jpg"))
        XCTAssertFalse(CoreImageRawDecoder.candidateFileExtensions.contains("png"))
    }
}
