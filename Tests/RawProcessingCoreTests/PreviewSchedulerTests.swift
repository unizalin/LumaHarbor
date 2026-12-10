import os
import XCTest
@testable import RawProcessingCore

/// The active photo has one running render and one replaceable pending
/// request. A photo switch invalidates both.
final class PreviewSchedulerTests: XCTestCase {
    private func makeSubject() -> PreviewSubject {
        PreviewSubject(UUID())
    }

    // MARK: - Superseding within one photo

    func testRunningFrameIsDeliveredBeforeTheLatestPendingRequest() async {
        let gate = ManualPreviewRenderer.Gate()
        let scheduler = PreviewScheduler(renderer: ManualPreviewRenderer(gate: gate))
        let subject = makeSubject()

        let running = await scheduler.submit(.stub(subject: subject, exposure: 1))
        let superseded = await scheduler.submit(.stub(subject: subject, exposure: 2))
        let latest = await scheduler.submit(.stub(subject: subject, exposure: 3, quality: .high))

        let inFlight = await scheduler.inFlightCount
        let replacements = await scheduler.supersededCount
        XCTAssertEqual(inFlight, 1)
        XCTAssertEqual(replacements, 1)
        let supersededIsCurrent = await scheduler.isCurrent(superseded)
        XCTAssertFalse(supersededIsCurrent)

        await gate.release("1.0")
        await waitUntil("the latest pending request to start") {
            await gate.started.contains("3.0")
        }
        let started = await gate.started
        let earlyDeliveries = await scheduler.deliveredCount
        XCTAssertEqual(started, ["1.0", "3.0"])
        XCTAssertEqual(earlyDeliveries, 1)

        await gate.releaseAll()
        await scheduler.waitUntilQuiescent()
        let deliveries = await scheduler.deliveredCount
        XCTAssertEqual(deliveries, 2)
        guard deliveries == 2 else { return }
        var events = scheduler.events.makeAsyncIterator()
        if case .produced(let first) = await events.next(),
           case .produced(let final) = await events.next() {
            XCTAssertEqual(first.token, running)
            XCTAssertEqual(final.token, latest)
            XCTAssertEqual(final.quality, .high)
        } else {
            XCTFail("Expected the running and latest pending frames")
        }
    }

    func testSettledRequestReplacesPendingDragAndExactInteractiveRequests() async {
        let gate = ManualPreviewRenderer.Gate()
        let scheduler = PreviewScheduler(renderer: ManualPreviewRenderer(gate: gate))
        let subject = makeSubject()
        var drag = PreviewRequest.stub(subject: subject, exposure: 1)
        drag.isContinuousGesture = true

        await scheduler.submit(drag)
        await waitUntil("the drag render to start") { await gate.started.contains("1.0") }
        drag.adjustments.exposure = 2
        await scheduler.submit(drag)
        await scheduler.submit(.stub(subject: subject, exposure: 3))
        await scheduler.submit(.stub(subject: subject, exposure: 4, quality: .high))
        await gate.releaseAll()
        await scheduler.waitUntilQuiescent()

        let started = await gate.started
        XCTAssertEqual(started, ["1.0", "4.0"])
    }

    func testSlowDragCanStartWithTheTickFollowingAnAgedPendingRequest() async {
        let gate = ManualPreviewRenderer.Gate()
        let pacing = ManualDragPacing()
        let scheduler = pacing.scheduler(renderer: ManualPreviewRenderer(gate: gate))
        let subject = makeSubject()
        var drag = PreviewRequest.stub(subject: subject, exposure: 1)
        drag.isContinuousGesture = true

        let running = await scheduler.submit(drag)
        await waitUntil("the first drag render to start") { await gate.started.contains("1.0") }
        drag.adjustments.exposure = 2
        await scheduler.submit(drag)
        pacing.advance(by: .milliseconds(85))
        await gate.release("1.0")
        await pacing.waitUntilPaused(in: self)
        let produced = await firstProducedResult(from: scheduler)
        XCTAssertEqual(produced?.token, running)

        drag.adjustments.exposure = 3
        await scheduler.submit(drag)
        await pacing.resume()
        await gate.releaseAll()
        await scheduler.waitUntilQuiescent()
        let started = await gate.started
        XCTAssertEqual(started, ["1.0", "3.0"])
    }

    func testSlowDragStartsPendingRequestWhenNoMoreTicksArrive() async {
        let gate = ManualPreviewRenderer.Gate()
        let pacing = ManualDragPacing()
        let scheduler = pacing.scheduler(renderer: ManualPreviewRenderer(gate: gate))
        let subject = makeSubject()
        var drag = PreviewRequest.stub(subject: subject, exposure: 1)
        drag.isContinuousGesture = true

        await scheduler.submit(drag)
        await waitUntil("the first drag render to start") { await gate.started.contains("1.0") }
        drag.adjustments.exposure = 2
        await scheduler.submit(drag)
        pacing.advance(by: .milliseconds(85))
        await gate.release("1.0")
        await pacing.waitUntilPaused(in: self)
        let startedBeforeTimeout = await gate.started
        XCTAssertEqual(startedBeforeTimeout, ["1.0"])

        await pacing.resume()
        await gate.releaseAll()
        await scheduler.waitUntilQuiescent()
        let started = await gate.started
        XCTAssertEqual(started, ["1.0", "2.0"])
    }

    func testInteractiveRenderStartsWhileSupersededHighQualityRenderIsStillBlocked() async {
        let gate = ManualPreviewRenderer.Gate()
        let scheduler = PreviewScheduler(
            renderer: ManualPreviewRenderer(gate: gate, respectsCancellation: false)
        )
        let subject = makeSubject()

        await scheduler.submit(.stub(subject: subject, exposure: 1, quality: .high))
        await waitUntil("the settled render to start") { await gate.started.contains("1.0") }
        await scheduler.submit(.stub(subject: subject, exposure: 2, quality: .high))
        let interactive = await scheduler.submit(.stub(subject: subject, exposure: 3))

        await gate.release("3.0")
        await waitUntil("an interactive frame while the settled render is blocked", timeout: 2) {
            await scheduler.deliveredCount == 1
        }
        await gate.releaseAll()
        await scheduler.waitUntilQuiescent()

        let started = await gate.started
        let superseded = await scheduler.supersededCount
        let discarded = await scheduler.discardedStaleCount
        let delivered = await scheduler.deliveredCount
        XCTAssertEqual(started, ["1.0", "3.0"])
        XCTAssertEqual(superseded, 2)
        XCTAssertEqual(discarded, 1)
        XCTAssertEqual(delivered, 1)
        guard delivered > 0 else { return }
        var events = scheduler.events.makeAsyncIterator()
        guard case .produced(let result) = await events.next() else {
            XCTFail("Expected the interactive frame")
            return
        }
        XCTAssertEqual(result.token, interactive)
        XCTAssertEqual(result.quality, .interactive)
    }

    func testDelayedFailureFromASupersededRequestIsDiscarded() async {
        let gate = ManualPreviewRenderer.Gate()
        let scheduler = PreviewScheduler(
            renderer: ManualPreviewRenderer(
                gate: gate, respectsCancellation: false, failingKeys: ["1.0"]
            )
        )
        let subject = makeSubject()

        _ = await scheduler.submit(.stub(subject: subject, exposure: 1))
        let newer = await scheduler.submit(.stub(subject: subject, exposure: 2))

        // The old request fails after the newer one superseded it. Its error
        // must be dropped just like its image would be.
        await gate.release("1.0")
        await waitUntil("the stale failure to be discarded") {
            await scheduler.discardedStaleCount >= 1
        }
        let failed = await scheduler.failedCount
        XCTAssertEqual(failed, 0)

        await gate.release("2.0")
        await waitUntil("the current render to be delivered") {
            await scheduler.deliveredCount == 1
        }
        let produced = await firstProducedResult(from: scheduler)
        XCTAssertEqual(produced?.token, newer)
    }

    // MARK: - Switching photos

    func testSwitchingPhotosDropsThePreviousPhotosPreview() async {
        let gate = ManualPreviewRenderer.Gate()
        let scheduler = PreviewScheduler(
            renderer: ManualPreviewRenderer(gate: gate, respectsCancellation: false)
        )
        let first = makeSubject()
        let second = makeSubject()

        _ = await scheduler.submit(.stub(subject: first, exposure: 1))
        await waitUntil("the first photo to start") { await gate.started.contains("1.0") }
        _ = await scheduler.submit(.stub(subject: first, exposure: 3))
        let secondToken = await scheduler.submit(.stub(subject: second, exposure: 2))

        let current = await scheduler.currentSubject
        XCTAssertEqual(current, second)

        // Let the abandoned photo's render complete late.
        await gate.release("1.0")
        await waitUntil("the abandoned render to be discarded") {
            await scheduler.discardedStaleCount == 1
        }
        let delivered = await scheduler.deliveredCount
        XCTAssertEqual(delivered, 0, "A previous photo's preview overwrote the screen")

        await gate.release("2.0")
        await waitUntil("the current photo to be delivered") {
            await scheduler.deliveredCount == 1
        }

        let produced = await firstProducedResult(from: scheduler)
        XCTAssertEqual(produced?.token, secondToken)
        XCTAssertEqual(produced?.token.subject, second)
        let started = await gate.started
        XCTAssertFalse(started.contains("3.0"), "The abandoned pending request must be discarded")
    }

    func testSwitchingPhotosCancelsTheAbandonedTask() async {
        let gate = ManualPreviewRenderer.Gate()
        let scheduler = PreviewScheduler(
            renderer: ManualPreviewRenderer(gate: gate, respectsCancellation: true)
        )
        let first = makeSubject()
        let second = makeSubject()

        _ = await scheduler.submit(.stub(subject: first, exposure: 1))
        _ = await scheduler.submit(.stub(subject: second, exposure: 2))

        // A cancellation-aware renderer bails out instead of finishing.
        await gate.release("1.0")
        await waitUntil("the cancelled render to be discarded") {
            await scheduler.discardedStaleCount == 1
        }

        let inFlight = await scheduler.inFlightCount
        XCTAssertEqual(inFlight, 1)
        await gate.releaseAll()
    }

    // MARK: - Token currency

    func testIsCurrentRejectsSupersededAndAbandonedTokens() async {
        let gate = ManualPreviewRenderer.Gate()
        let scheduler = PreviewScheduler(renderer: ManualPreviewRenderer(gate: gate))
        let subject = makeSubject()
        let other = makeSubject()

        let stale = await scheduler.submit(.stub(subject: subject, exposure: 1))
        let fresh = await scheduler.submit(.stub(subject: subject, exposure: 2))

        var isStaleCurrent = await scheduler.isCurrent(stale)
        var isFreshCurrent = await scheduler.isCurrent(fresh)
        XCTAssertFalse(isStaleCurrent)
        XCTAssertTrue(isFreshCurrent)

        _ = await scheduler.submit(.stub(subject: other, exposure: 3))
        isStaleCurrent = await scheduler.isCurrent(stale)
        isFreshCurrent = await scheduler.isCurrent(fresh)
        XCTAssertFalse(isStaleCurrent)
        XCTAssertFalse(isFreshCurrent, "Switching photos must invalidate the old token")

        await gate.releaseAll()
    }

    func testGenerationsIncreaseAcrossPhotos() async {
        let gate = ManualPreviewRenderer.Gate()
        let scheduler = PreviewScheduler(renderer: ManualPreviewRenderer(gate: gate))

        let first = await scheduler.submit(.stub(subject: makeSubject(), exposure: 1))
        let second = await scheduler.submit(.stub(subject: makeSubject(), exposure: 2))
        let third = await scheduler.submit(.stub(subject: makeSubject(), exposure: 3))

        // A globally increasing counter is what lets the view model reject a
        // late frame with one comparison.
        XCTAssertLessThan(first.generation, second.generation)
        XCTAssertLessThan(second.generation, third.generation)

        await gate.releaseAll()
    }

    // MARK: - Cancel-all and failures

    func testCancelAllClearsEverything() async {
        let gate = ManualPreviewRenderer.Gate()
        let scheduler = PreviewScheduler(
            renderer: ManualPreviewRenderer(gate: gate, respectsCancellation: false)
        )
        let subject = makeSubject()
        _ = await scheduler.submit(.stub(subject: subject, exposure: 1))
        await waitUntil("the running render to start") { await gate.started.contains("1.0") }
        let token = await scheduler.submit(.stub(subject: subject, exposure: 2))

        await scheduler.cancelAll()

        let current = await scheduler.currentSubject
        let inFlight = await scheduler.inFlightCount
        let isCurrent = await scheduler.isCurrent(token)
        XCTAssertNil(current)
        XCTAssertEqual(inFlight, 0)
        XCTAssertFalse(isCurrent)

        // Even if the abandoned work completes, it stays off the stream.
        await gate.releaseAll()
        await scheduler.waitUntilQuiescent()
        let delivered = await scheduler.deliveredCount
        let discarded = await scheduler.discardedStaleCount
        let started = await gate.started
        XCTAssertEqual(delivered, 0)
        XCTAssertEqual(discarded, 1)
        XCTAssertEqual(started, ["1.0"])
    }

    func testFailuresAreReportedForTheCurrentPhoto() async {
        let scheduler = PreviewScheduler(
            renderer: FailingPreviewRenderer(error: .unsupportedFormat(path: "/tmp/x.ARW"))
        )
        let subject = makeSubject()
        let token = await scheduler.submit(.stub(subject: subject, exposure: 1))

        var received: PreviewToken?
        for await event in scheduler.events {
            if case .failed(let failedToken, _) = event {
                received = failedToken
                break
            }
        }
        XCTAssertEqual(received, token)
        let failed = await scheduler.failedCount
        XCTAssertEqual(failed, 1)
    }

    // MARK: - Helpers

    /// Takes the first `.produced` event. Safe to call after the fact because
    /// the scheduler's stream buffers without bound.
    private func firstProducedResult(from scheduler: PreviewScheduler) async -> PreviewResult? {
        for await event in scheduler.events {
            if case .produced(let result) = event {
                return result
            }
        }
        return nil
    }
}

/// Controls both the age of a pending tick and when the scheduler's wait ends.
private struct ManualDragPacing {
    private let instant = OSAllocatedUnfairLock(initialState: ContinuousClock.now)
    private let gate = ManualPreviewRenderer.Gate()

    func scheduler(renderer: PreviewRendering) -> PreviewScheduler {
        PreviewScheduler(renderer: renderer, now: { instant.withLock { $0 } }) {
            await gate.wait(for: "fresh tick")
        }
    }

    func advance(by duration: Duration) {
        instant.withLock { $0 += duration }
    }

    func waitUntilPaused(in test: XCTestCase) async {
        await test.waitUntil("the scheduler to wait for a fresh tick") {
            await gate.started.contains("fresh tick")
        }
    }

    func resume() async {
        await gate.releaseAll()
    }
}
