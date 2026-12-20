import CoreImage
import CoreML
import CoreVideo
import os
import XCTest
@testable import RawProcessingCore

final class DETRSkyMaskTests: XCTestCase {
    // Run this filter in a fresh process for each cold-with-cache sample.
    func testCoarseLatencyFromDecodedPreview() async throws {
        try await measureCoarseLatency(passes: 1)
    }

    func testTwoPassCoarseLatencyFromDecodedPreview() async throws {
        try await measureCoarseLatency(passes: 2)
    }

    private func measureCoarseLatency(passes: Int) async throws {
        let model = try Self.localModel()
        let source = LatencySource(model: model, passes: passes)
        let store = SkyMaskStore(cacheDirectory: nil, sources: [source], memoryByteBudget: 0)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data(count: 40 * 1_024 * 1_024).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let preview = Self.preview
        let context = CIContext(options: [.cacheIntermediates: false])
        var times: [Double] = []
        var reportedAvailability: SkyMaskAvailability?
        for _ in 0..<11 {
            let start = ContinuousClock.now
            let result = try await store.resolve(.init(url: url, preview: preview))
            if let image = result.renderMask(sourceExtent: preview.extent, geometry: .neutral) {
                XCTAssertNotNil(context.createCGImage(image, from: image.extent))
            }
            let duration = start.duration(to: .now).components
            times.append(Double(duration.seconds) * 1_000 + Double(duration.attoseconds) / 1e15)
            reportedAvailability = result.availability
            XCTAssertEqual(result.mask?.pixels.count, 448 * 448)
        }
        let durations = times.map { String(format: "%.3f", $0) }.joined(separator: ",")
        print("SkyCoarseLatencyMS passes=\(passes) availability=\(String(describing: reportedAvailability)) values=\(durations)")
    }

    func testPreprocessingKeepsSolidImageOpaqueAtResampledEdges() throws {
        for bounds in [
            CGRect(x: 3, y: 5, width: 173, height: 107),
            CGRect(x: 3, y: 5, width: 17, height: 11)
        ] {
            let image = CIImage(color: .white).cropped(to: bounds)
            let input = try XCTUnwrap(ModelSkyMaskSource.modelInput(from: image, size: 32))
            let pixels = input.pixels
            CVPixelBufferLockBaseAddress(pixels, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
            let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(pixels)).assumingMemoryBound(to: UInt8.self)
            let stride = CVPixelBufferGetBytesPerRow(pixels)
            for y in [0, 31] {
                for x in [0, 31] {
                    XCTAssertEqual(base[y * stride + x * 4], 255)
                    XCTAssertEqual(base[y * stride + x * 4 + 3], 255)
                }
            }
        }
    }

    func testRejectsInvalidLabelStrides() {
        XCTAssertTrue(DETRSkyModel.labelStridesFit(size: 4, row: 4, column: 1, count: 16))
        XCTAssertTrue(DETRSkyModel.labelStridesFit(size: 4, row: 1, column: 5, count: 19))
        XCTAssertFalse(DETRSkyModel.labelStridesFit(size: 4, row: 5, column: 1, count: 18))
        XCTAssertFalse(DETRSkyModel.labelStridesFit(size: 4, row: -1, column: 4, count: 16))
        XCTAssertFalse(DETRSkyModel.labelStridesFit(size: 4, row: Int.max, column: 1, count: 16))
        XCTAssertFalse(DETRSkyModel.labelStridesFit(size: 4, row: Int.max / 2, column: 1, count: 16))
    }

    func testTransientLoadFailureRetriesOnce() throws {
        var retriesRemaining = 1
        var attempts = 0
        var retryCallbacks = 0
        let result = try DETRSkyModel.retryingModelOperation(
            retriesRemaining: &retriesRemaining,
            operation: {
                attempts += 1
                if attempts == 1 { throw Self.transientCoreMLError }
                return "loaded"
            },
            onRetry: { _ in retryCallbacks += 1 }
        )

        XCTAssertEqual(result, "loaded")
        XCTAssertEqual(attempts, 2)
        XCTAssertEqual(retryCallbacks, 1)
        XCTAssertEqual(retriesRemaining, 0)
    }

    func testTransientPredictionFailureRetriesOnlyThePredictCallback() throws {
        var retriesRemaining = 1
        var predictCalls = 0
        var retryCallbacks = 0
        let result = try DETRSkyModel.retryingModelOperation(
            retriesRemaining: &retriesRemaining,
            operation: {
                predictCalls += 1
                if predictCalls == 1 { throw Self.transientANEError }
                return 448 * 448
            },
            onRetry: { _ in retryCallbacks += 1 }
        )

        XCTAssertEqual(result, 448 * 448)
        XCTAssertEqual(predictCalls, 2)
        XCTAssertEqual(retryCallbacks, 1)
        XCTAssertEqual(retriesRemaining, 0)
    }

    func testTransientFailureUsesOneRetryMaximum() throws {
        var retriesRemaining = 1
        var attempts = 0
        do {
            _ = try DETRSkyModel.retryingModelOperation(
                retriesRemaining: &retriesRemaining,
                operation: {
                    attempts += 1
                    throw Self.transientCoreMLError
                }
            ) as Int
            XCTFail("repeated transient failure unexpectedly succeeded")
        } catch {
            XCTAssertEqual(attempts, 2)
            XCTAssertEqual(retriesRemaining, 0)
        }
    }

    func testCancellationAndInvalidOutputDoNotRetry() throws {
        for error in [CancellationError() as Error, DETRSkyModel.ModelError.invalidOutput] {
            var retriesRemaining = 1
            var attempts = 0
            do {
                _ = try DETRSkyModel.retryingModelOperation(
                    retriesRemaining: &retriesRemaining,
                    operation: {
                        attempts += 1
                        throw error
                    }
                ) as Int
                XCTFail("non-retryable failure unexpectedly succeeded")
            } catch is CancellationError {
                XCTAssertEqual(attempts, 1)
                XCTAssertEqual(retriesRemaining, 1)
            } catch DETRSkyModel.ModelError.invalidOutput {
                XCTAssertEqual(attempts, 1)
                XCTAssertEqual(retriesRemaining, 1)
            } catch {
                XCTFail("unexpected error: \(error)")
            }
        }
    }

    func testCoreMLContractAndUserErrorsDoNotRetry() {
        XCTAssertTrue(DETRSkyModel.isRetryableModelFailure(
            NSError(domain: "com.apple.ane", code: 0)
        ))
        XCTAssertFalse(DETRSkyModel.isRetryableModelFailure(
            NSError(domain: "com.apple.ane", code: 1)
        ))
        XCTAssertFalse(DETRSkyModel.isRetryableModelFailure(
            NSError(domain: "com.apple.CoreML", code: 1)
        ))
        XCTAssertFalse(DETRSkyModel.isRetryableModelFailure(
            NSError(domain: "DETRSkyMaskTests", code: 1)
        ))
        for domain in ["planet", "panel", "Jane"] {
            XCTAssertFalse(DETRSkyModel.isRetryableModelFailure(NSError(domain: domain, code: 1)))
        }
    }

    func testPrewarmFailureDoesNotRecordWarmedVersion() async throws {
        let suite = "DETRSkyMaskTests-\(UUID())"
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let modelURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let progress = OSAllocatedUnfairLock(initialState: [Bool]())
        let model = DETRSkyModel(url: modelURL, preferences: preferences)

        await model.prewarm { preparing in progress.withLock { $0.append(preparing) } }

        XCTAssertEqual(progress.withLock { $0 }, [])
        XCTAssertNil(preferences.string(forKey: "skyModelPrewarmVersion"))
    }

    func testPrewarmTransientLoadFailureRetriesWithTheRealModel() async throws {
        let url = try Self.localModelURL()
        let failOnce = OSAllocatedUnfairLock(initialState: true)
        let loads = OSAllocatedUnfairLock(initialState: 0)
        let model = DETRSkyModel(
            url: url,
            observeModelLoad: { loads.withLock { $0 += 1 } },
            testLoadFailure: {
                failOnce.withLock {
                    guard $0 else { return false }
                    $0 = false
                    return true
                }
            }
        )

        await model.prewarm { _ in }

        XCTAssertEqual(loads.withLock { $0 }, 1)
    }

    func testPredictionTransientFailureRetriesInsideOneOperation() async throws {
        let url = try Self.localModelURL()
        let failOnce = OSAllocatedUnfairLock(initialState: true)
        let loads = OSAllocatedUnfairLock(initialState: 0)
        let operationCalls = OSAllocatedUnfairLock(initialState: 0)
        let model = DETRSkyModel(
            url: url,
            observeModelLoad: { loads.withLock { $0 += 1 } },
            testPredictionFailure: {
                failOnce.withLock {
                    guard $0 else { return false }
                    $0 = false
                    return true
                }
            }
        )
        await model.prewarm { _ in }
        let input = try XCTUnwrap(ModelSkyMaskSource.modelInput(from: Self.preview, size: 448))

        let scoreCount = try await model.withPredictionSession { predict in
            operationCalls.withLock { $0 += 1 }
            return try predict(input).scores.count
        }

        XCTAssertEqual(scoreCount, 448 * 448)
        XCTAssertEqual(operationCalls.withLock { $0 }, 1)
#if os(macOS)
        XCTAssertEqual(loads.withLock { $0 }, 2)
#else
        XCTAssertEqual(loads.withLock { $0 }, 3)
#endif
    }

    func testInitialLoadRetryConsumesSharedBudgetBeforePredictionFailure() async throws {
        let url = try Self.localModelURL()
        let loadFailure = OSAllocatedUnfairLock(initialState: true)
        let loadAttempts = OSAllocatedUnfairLock(initialState: 0)
        let predictionFailure = OSAllocatedUnfairLock(initialState: true)
        let predictionAttempts = OSAllocatedUnfairLock(initialState: 0)
        let loads = OSAllocatedUnfairLock(initialState: 0)
        let operationCalls = OSAllocatedUnfairLock(initialState: 0)
        let model = DETRSkyModel(
            url: url,
            observeModelLoad: { loads.withLock { $0 += 1 } },
            testLoadFailure: {
                loadAttempts.withLock { $0 += 1 }
                return loadFailure.withLock {
                    guard $0 else { return false }
                    $0 = false
                    return true
                }
            },
            testPredictionFailure: {
                predictionAttempts.withLock { $0 += 1 }
                return predictionFailure.withLock {
                    guard $0 else { return false }
                    $0 = false
                    return true
                }
            }
        )
        let input = try XCTUnwrap(ModelSkyMaskSource.modelInput(from: Self.preview, size: 448))

        do {
            _ = try await model.withPredictionSession { predict in
                operationCalls.withLock { $0 += 1 }
                return try predict(input)
            }
            XCTFail("shared retry budget unexpectedly allowed a second prediction")
        } catch let error as NSError {
            XCTAssertEqual(error.domain, MLModelErrorDomain)
            XCTAssertEqual(error.code, MLModelError.generic.rawValue)
        }

        XCTAssertEqual(loadAttempts.withLock { $0 }, 2)
        XCTAssertEqual(loads.withLock { $0 }, 1)
        XCTAssertEqual(predictionAttempts.withLock { $0 }, 1)
        XCTAssertFalse(predictionFailure.withLock { $0 })
        XCTAssertEqual(operationCalls.withLock { $0 }, 1)
    }

    #if os(macOS)
    func testCancelledPredictionRetryLoadClearsRetainedWarmStateAndAllowsRewarm() async throws {
        let url = try Self.localModelURL()
        let predictionFailure = OSAllocatedUnfairLock(initialState: true)
        let loadCount = OSAllocatedUnfairLock(initialState: 0)
        let retryLoadEntered = expectation(description: "retry load entered")
        let retryLoadGate = DispatchSemaphore(value: 0)
        let model = DETRSkyModel(
            url: url,
            observeModelLoad: {
                let count = loadCount.withLock { value in
                    value += 1
                    return value
                }
                if count == 2 {
                    retryLoadEntered.fulfill()
                    _ = retryLoadGate.wait(timeout: .now() + 5)
                }
            },
            testPredictionFailure: {
                predictionFailure.withLock {
                    guard $0 else { return false }
                    $0 = false
                    return true
                }
            }
        )
        await model.prewarm { _ in }
        XCTAssertTrue(model.isWarmed)
        let input = try XCTUnwrap(ModelSkyMaskSource.modelInput(from: Self.preview, size: 448))
        let prediction = Task {
            try await model.withPredictionSession { predict in
                try predict(input)
            }
        }

        await fulfillment(of: [retryLoadEntered], timeout: 5)
        prediction.cancel()
        retryLoadGate.signal()
        do {
            _ = try await prediction.value
            XCTFail("cancelled prediction unexpectedly succeeded")
        } catch is CancellationError {
            // Expected.
        } catch {
            XCTFail("unexpected cancellation error: \(error)")
        }

        XCTAssertFalse(model.isWarmed)
        await model.prewarm { _ in }
        XCTAssertTrue(model.isWarmed)
        XCTAssertEqual(loadCount.withLock { $0 }, 3)
    }
    #endif

    func testRecordedSlowPrewarmStillShowsProgress() async throws {
        let url = try Self.localModelURL()
        let suite = "DETRSkyMaskTests-\(UUID())"
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let modelVersion = "apple-detr-f16p8-7c771f8867a479d1441ac5fb0a8de31feea76bb6"
        preferences.set(
            "\(modelVersion)|\(ProcessInfo.processInfo.operatingSystemVersionString)",
            forKey: "skyModelPrewarmVersion"
        )
        let events = OSAllocatedUnfairLock(initialState: [Bool]())
        let model = DETRSkyModel(
            url: url,
            preferences: preferences,
            testLoadFailure: {
                Thread.sleep(forTimeInterval: 0.2)
                return false
            },
            testPrewarmProgressDelayNanoseconds: 1
        )

        await model.prewarm { preparing in events.withLock { $0.append(preparing) } }

        XCTAssertEqual(events.withLock { $0 }, [true, false])
    }

    func testCancelledPrewarmClearsProgress() async throws {
        let url = try Self.localModelURL()
        let events = OSAllocatedUnfairLock(initialState: [Bool]())
        let shown = expectation(description: "slow prewarm shows progress")
        let model = DETRSkyModel(
            url: url,
            testLoadFailure: {
                Thread.sleep(forTimeInterval: 0.2)
                return false
            },
            testPrewarmProgressDelayNanoseconds: 1
        )
        let task = Task {
            await model.prewarm { preparing in
                events.withLock { $0.append(preparing) }
                if preparing { shown.fulfill() }
            }
        }

        await fulfillment(of: [shown], timeout: 5)
        task.cancel()
        await task.value

        XCTAssertEqual(events.withLock { $0 }, [true, false])
        XCTAssertFalse(model.isWarmed)
    }

    func testRecordedModelStillLoadsWithoutShowingHUD() async throws {
        let url = try Self.localModelURL()
        let suite = "DETRSkyMaskTests-\(UUID())"
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let first = DETRSkyModel(
            url: url,
            preferences: preferences,
            testPrewarmProgressDelayNanoseconds: 60_000_000_000
        )
        let rebuilt = OSAllocatedUnfairLock(initialState: [Bool]())
        await first.prewarm { preparing in rebuilt.withLock { $0.append(preparing) } }
        XCTAssertEqual(rebuilt.withLock { $0 }, [])

        let reused = OSAllocatedUnfairLock(initialState: [Bool]())
        let loads = OSAllocatedUnfairLock(initialState: 0)
        let observed = DETRSkyModel(
            url: url,
            preferences: preferences,
            observeModelLoad: { loads.withLock { $0 += 1 } },
            testPrewarmProgressDelayNanoseconds: 60_000_000_000
        )
        await observed.prewarm { preparing in reused.withLock { $0.append(preparing) } }
        XCTAssertTrue(reused.withLock { $0.isEmpty })
        XCTAssertEqual(loads.withLock { $0 }, 1)
    }

    func testMissingCompiledModelReportsSourceUnavailable() async throws {
        let modelURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = SkyMaskStore(
            cacheDirectory: nil,
            sources: [ModelSkyMaskSource(model: DETRSkyModel(url: modelURL))]
        )
        let result = try await store.resolve(.init(url: modelURL, preview: Self.preview))
        XCTAssertEqual(result.availability, .sourceUnavailable)
    }

    func testSuccessfulPredictionsReuseOneLoadedModelAndPreservePixels() async throws {
        let url = try Self.localModelURL()
        let loads = OSAllocatedUnfairLock(initialState: 0)
        let model = DETRSkyModel(url: url, observeModelLoad: { loads.withLock { $0 += 1 } })
        let source = ModelSkyMaskSource(model: model)
        let request = SkyMaskSourceRequest(url: url, preview: Self.preview)

        let firstResult = try await source.coarseSkyMask(for: request)
        let secondResult = try await source.coarseSkyMask(for: request)
        let first = try XCTUnwrap(firstResult)
        let second = try XCTUnwrap(secondResult)

#if os(macOS)
        XCTAssertEqual(loads.withLock { $0 }, 1)
#else
        XCTAssertEqual(loads.withLock { $0 }, 2)
#endif
        XCTAssertEqual(first.pixels, second.pixels)
    }

    func testEarlyDetectionSharesConcurrentPrewarmLoad() async throws {
        let url = try Self.localModelURL()
        let loads = OSAllocatedUnfairLock(initialState: 0)
        let loadStarted = expectation(description: "prewarm started loading the model")
        let loadGate = DispatchSemaphore(value: 0)
        let gateFirstLoad = OSAllocatedUnfairLock(initialState: true)
        let model = DETRSkyModel(
            url: url,
            observeModelLoad: { loads.withLock { $0 += 1 } },
            testLoadFailure: {
                let shouldGate = gateFirstLoad.withLock { first in
                    guard first else { return false }
                    first = false
                    return true
                }
                if shouldGate {
                    loadStarted.fulfill()
                    _ = loadGate.wait(timeout: .now() + 5)
                }
                return false
            }
        )
        let source = ModelSkyMaskSource(model: model)
        let request = SkyMaskSourceRequest(url: url, preview: Self.preview)

        let prewarm = Task { await model.prewarm { _ in } }
        await fulfillment(of: [loadStarted], timeout: 5)
        let detection = Task { try await source.coarseSkyMask(for: request) }
        loadGate.signal()

        await prewarm.value
        let result = try await detection.value
        XCTAssertNotNil(result)
#if os(macOS)
        XCTAssertEqual(loads.withLock { $0 }, 1)
#else
        // iOS deliberately does not retain a completed prewarm. Scheduling
        // may therefore produce either one shared load or a second detection
        // load; this test only asserts that the concurrent path completes.
        XCTAssertGreaterThanOrEqual(loads.withLock { $0 }, 1)
#endif
    }

    func testPrewarmStartedAfterDetectionStillShowsProgressAndSharesLoad() async throws {
        let url = try Self.localModelURL()
        let loads = OSAllocatedUnfairLock(initialState: 0)
        let loadStarted = expectation(description: "detection started loading")
        let progressShown = expectation(description: "prewarm shows slow-load progress")
        let loadGate = DispatchSemaphore(value: 0)
        let model = DETRSkyModel(
            url: url,
            observeModelLoad: { loads.withLock { $0 += 1 } },
            testLoadFailure: {
                loadStarted.fulfill()
                _ = loadGate.wait(timeout: .now() + 5)
                return false
            },
            testPrewarmProgressDelayNanoseconds: 1
        )
        let source = ModelSkyMaskSource(model: model)
        let request = SkyMaskSourceRequest(url: url, preview: Self.preview)
        let detection = Task { try await source.coarseSkyMask(for: request) }

        await fulfillment(of: [loadStarted], timeout: 5)
        let prewarm = Task {
            await model.prewarm { preparing in
                if preparing { progressShown.fulfill() }
            }
        }
        await fulfillment(of: [progressShown], timeout: 5)
        loadGate.signal()

        let result = try await detection.value
        XCTAssertNotNil(result)
        await prewarm.value
        XCTAssertEqual(loads.withLock { $0 }, 1)
    }

    func testPrewarmRetainsModelOnMacButNotIOS() async throws {
        let url = try Self.localModelURL()
        let loads = OSAllocatedUnfairLock(initialState: 0)
        let model = DETRSkyModel(url: url, observeModelLoad: { loads.withLock { $0 += 1 } })
        let source = ModelSkyMaskSource(model: model)

        await model.prewarm { _ in }
        _ = try await source.coarseSkyMask(for: .init(url: url, preview: Self.preview))

        #if os(macOS)
        XCTAssertEqual(loads.withLock { $0 }, 1)
        #else
        XCTAssertEqual(loads.withLock { $0 }, 2)
        #endif
    }

    func testCompletedPrewarmReleasedByPressureReloadsForDetection() async throws {
        let url = try Self.localModelURL()
        let loads = OSAllocatedUnfairLock(initialState: 0)
        let model = DETRSkyModel(url: url, observeModelLoad: { loads.withLock { $0 += 1 } })
        let source = ModelSkyMaskSource(model: model)

        await model.prewarm { _ in }
        await model.releaseRetainedModel()
        _ = try await source.coarseSkyMask(for: .init(url: url, preview: Self.preview))

        XCTAssertEqual(loads.withLock { $0 }, 2)
    }

    func testRepeatedPrewarmOnOneInstanceLoadsOnlyOnce() async throws {
        let url = try Self.localModelURL()
        let loads = OSAllocatedUnfairLock(initialState: 0)
        let model = DETRSkyModel(url: url, observeModelLoad: { loads.withLock { $0 += 1 } })

        await model.prewarm { _ in }
        await model.prewarm { _ in }

        XCTAssertEqual(loads.withLock { $0 }, 1)
    }

    func testCancellationKeepsPreviouslyRetainedModel() async throws {
        let url = try Self.localModelURL()
        let loads = OSAllocatedUnfairLock(initialState: 0)
        let model = DETRSkyModel(url: url, observeModelLoad: { loads.withLock { $0 += 1 } })
        let source = ModelSkyMaskSource(model: model)
        _ = try await source.coarseSkyMask(for: .init(url: url, preview: Self.preview))

        let entered = expectation(description: "cancelled prediction enters model operation")
        let proceed = DispatchSemaphore(value: 0)
        let task = Task {
            try await model.withPredictionSession { predict in
                entered.fulfill()
                guard proceed.wait(timeout: .now() + 5) == .success else {
                    XCTFail("cancelled prediction gate timed out")
                    return 0
                }
                guard let input = ModelSkyMaskSource.modelInput(from: Self.preview, size: 448) else {
                    XCTFail("cancelled prediction input was unavailable")
                    return 0
                }
                return try predict(input).scores.count
            }
        }
        await fulfillment(of: [entered], timeout: 5)
        task.cancel()
        proceed.signal()
        do {
            _ = try await task.value
            XCTFail("cancelled prediction unexpectedly succeeded")
        } catch is CancellationError {
            // Expected.
        } catch {
            XCTFail("unexpected cancellation error: \(error)")
        }
        let result = try await source.coarseSkyMask(for: .init(url: url, preview: Self.preview))

        #if os(macOS)
        XCTAssertEqual(loads.withLock { $0 }, 1)
        #else
        XCTAssertEqual(loads.withLock { $0 }, 3)
        #endif
        XCTAssertNotNil(result)
    }

    func testReleaseWaitsBehindInFlightDetectionAndAllowsReload() async throws {
        let url = try Self.localModelURL()
        let loads = OSAllocatedUnfairLock(initialState: 0)
        let model = DETRSkyModel(url: url, observeModelLoad: { loads.withLock { $0 += 1 } })
        let source = ModelSkyMaskSource(model: model)
        let store = SkyMaskStore(cacheDirectory: nil, sources: [source])
        _ = try await source.coarseSkyMask(for: .init(url: url, preview: Self.preview))

        let entered = expectation(description: "in-flight prediction enters model operation")
        let proceed = DispatchSemaphore(value: 0)
        let detection = Task {
            try await model.withPredictionSession { predict in
                entered.fulfill()
                guard proceed.wait(timeout: .now() + 5) == .success else {
                    XCTFail("in-flight prediction gate timed out")
                    return 0
                }
                guard let input = ModelSkyMaskSource.modelInput(from: Self.preview, size: 448) else {
                    XCTFail("in-flight prediction input was unavailable")
                    return 0
                }
                return try predict(input).scores.count
            }
        }
        await fulfillment(of: [entered], timeout: 5)
        let release = Task { await store.releaseModelCaches() }
        proceed.signal()
        let inFlightCount = try await detection.value
        await release.value
        let reloaded = try await source.coarseSkyMask(for: .init(url: url, preview: Self.preview))
        let reloadedMask = try XCTUnwrap(reloaded)

        XCTAssertEqual(inFlightCount, 448 * 448)
        #if os(macOS)
        XCTAssertEqual(loads.withLock { $0 }, 2)
        #else
        XCTAssertEqual(loads.withLock { $0 }, 3)
        #endif
        XCTAssertEqual(reloadedMask.pixels.count, 448 * 448)
    }

    func testPinnedModelProduces448By448Mask() async throws {
        let model = try Self.localModel()
        let source = ModelSkyMaskSource(model: model)
        let result = try await source.coarseSkyMask(for: .init(
            url: URL(fileURLWithPath: "/synthetic-preview"), preview: Self.preview
        ))
        let mask = try XCTUnwrap(result)
        XCTAssertEqual(mask.width, 448)
        XCTAssertEqual(mask.height, 448)
        XCTAssertTrue(mask.pixels.allSatisfy { $0 == 0 || $0 == 255 })
    }

    static func localModel() throws -> DETRSkyModel {
        try DETRSkyModel(url: localModelURL())
    }

    private static func localModelURL() throws -> URL {
        guard let path = ProcessInfo.processInfo.environment["LUMAHARBOR_SKY_MODEL_DIR"], !path.isEmpty else {
            throw XCTSkip("Set LUMAHARBOR_SKY_MODEL_DIR to the compiled DETR model to run this test.")
        }
        let url = DETRSkyModel.modelURL(in: URL(fileURLWithPath: path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        return url
    }

    private static var transientCoreMLError: NSError {
        NSError(domain: "com.apple.CoreML", code: 0)
    }

    private static var transientANEError: NSError {
        NSError(domain: "com.apple.ane", code: 0)
    }

    static var preview: CIImage {
        let extent = CGRect(x: 0, y: 0, width: 1_536, height: 1_024)
        let ground = CIImage(color: CIColor(red: 0.25, green: 0.32, blue: 0.12)).cropped(to: extent)
        let sky = CIImage(color: CIColor(red: 0.25, green: 0.5, blue: 0.85))
            .cropped(to: CGRect(x: 0, y: 350, width: extent.width, height: 674))
        return sky.composited(over: ground)
    }
}

private struct LatencySource: SkyMaskSource {
    let model: DETRSkyModel
    let passes: Int
    var identifier: String { model.version }

    func coarseSkyMask(for request: SkyMaskSourceRequest) async throws -> SkyCoarseMask? {
        try await ModelSkyMaskSource(model: model).coarseSkyMask(for: request) { primary in
            if passes == 1 {
                XCTAssertFalse(SkyMaskConfidence.isSuspicious(primary))
                return false
            }
            // The same horizon is used in both benchmarks. Force the
            // second pass while still running real prediction and agreement.
            return true
        }
    }
}
