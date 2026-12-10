import Foundation

/// Keeps one active render and one replaceable pending request for the photo.
/// Interactive work can preempt a settled render. Switching photos cancels both slots.
public actor PreviewScheduler {
    private struct Work {
        let request: PreviewRequest
        let token: PreviewToken
        let renderInterval: PreviewLatencyInterval?
        let queuedAt: ContinuousClock.Instant
    }

    private struct InFlight {
        let generation: UInt64
        let quality: PreviewQuality
        let task: Task<Void, Never>
    }

    private let renderer: PreviewRendering
    private let now: @Sendable () -> ContinuousClock.Instant
    private let waitForFreshTick: @Sendable () async -> Void
    private var generationCounter: UInt64 = 0
    private var activeSubject: PreviewSubject?
    private var inFlight: InFlight?
    private var pending: Work?
    private var pendingStartTask: Task<Void, Never>?
    /// Includes cancelled workers that have not returned to the scheduler yet.
    private var liveTasks: [UInt64: Task<Void, Never>] = [:]
    private var latestGeneration: UInt64?
    private nonisolated let continuation: AsyncStream<PreviewEvent>.Continuation

    /// Successful frames from the active photo, in generation order, and
    /// failures from its latest request. Consumers check their own edit intent.
    public nonisolated let events: AsyncStream<PreviewEvent>

    /// Requests whose pending slots were replaced or whose running work was cancelled.
    public private(set) var supersededCount = 0
    public private(set) var deliveredCount = 0
    /// Started work that returned after cancellation, or failed after supersession.
    public private(set) var discardedStaleCount = 0
    public private(set) var failedCount = 0

    public init(renderer: PreviewRendering) {
        self.init(renderer: renderer, now: { .now }) {
            try? await Task.sleep(for: .milliseconds(12), tolerance: .zero, clock: .continuous)
        }
    }

    init(
        renderer: PreviewRendering,
        now: @escaping @Sendable () -> ContinuousClock.Instant,
        waitForFreshTick: @escaping @Sendable () async -> Void
    ) {
        let (stream, continuation) = AsyncStream<PreviewEvent>.makeStream(
            bufferingPolicy: .unbounded
        )
        self.renderer = renderer
        self.now = now
        self.waitForFreshTick = waitForFreshTick
        self.events = stream
        self.continuation = continuation
    }

    deinit {
        continuation.finish()
    }

    public var currentSubject: PreviewSubject? { activeSubject }
    public var inFlightCount: Int { inFlight == nil ? 0 : 1 }

    /// Submits a preview and returns the token it will be delivered under.
    @discardableResult
    public func submit(_ request: PreviewRequest) -> PreviewToken {
        enqueue(request, dragTick: nil, context: nil)
    }

    package func submit(
        _ request: PreviewRequest, dragTick: PreviewLatencyInterval?, context: any Sendable
    ) {
        guard !Task.isCancelled else { return }
        _ = enqueue(request, dragTick: dragTick, context: context)
    }

    private func enqueue(
        _ request: PreviewRequest, dragTick: PreviewLatencyInterval?, context: (any Sendable)?
    ) -> PreviewToken {
        dragTick?.end("submitted")
        let renderInterval = PreviewLatencyInterval.begin("Submit to Render Done", id: dragTick?.id)
        generationCounter += 1
        let token = PreviewToken(subject: request.subject, generation: generationCounter,
            contextID: request.contextID, context: context)
        let work = Work(request: request, token: token, renderInterval: renderInterval, queuedAt: now())

        let resumesInteraction = request.quality == .interactive && inFlight?.quality == .high
        if activeSubject != request.subject || resumesInteraction {
            abandonActiveWork()
            activeSubject = request.subject
        }
        latestGeneration = token.generation

        if inFlight == nil {
            discardPending(outcome: "replaced")
            start(work)
        } else {
            discardPending(outcome: "replaced")
            pending = work
        }
        return token
    }

    /// Cancels everything and forgets which photo is on screen.
    public func cancelAll() {
        abandonActiveWork()
        for task in liveTasks.values {
            task.cancel()
        }
        latestGeneration = nil
        activeSubject = nil
    }

    /// Waits for running, pending and previously cancelled work to finish.
    public func waitUntilQuiescent() async {
        while !liveTasks.isEmpty || pendingStartTask != nil {
            await pendingStartTask?.value
            let tasks = Array(liveTasks.values)
            for task in tasks {
                await task.value
            }
        }
    }

    /// True when `token` identifies the newest submission for the active photo.
    /// An earlier successful frame may still be delivered before this one.
    public func isCurrent(_ token: PreviewToken) -> Bool {
        activeSubject == token.subject && latestGeneration == token.generation
    }

    private func start(_ work: Work) {
        let token = work.token
        let task = Task { [renderer] in
            let startedAt = now()
            do {
                try Task.checkCancellation()
                let image = try await renderer.render(work.request)
                try Task.checkCancellation()
                work.renderInterval?.end("rendered")
                var result = PreviewResult(token: token, quality: work.request.quality, image: image)
                result.displayInterval = PreviewLatencyInterval.begin(
                    "Render Done to Display", id: work.renderInterval?.id
                )
                deliveredCount += 1
                continuation.yield(.produced(result))
            } catch is CancellationError {
                work.renderInterval?.end("cancelled")
                discardedStaleCount += 1
            } catch {
                work.renderInterval?.end("failed")
                if isCurrent(token) {
                    failedCount += 1
                    continuation.yield(.failed(token, error))
                } else {
                    discardedStaleCount += 1
                }
            }
            finish(work, startedAt: startedAt)
        }
        inFlight = InFlight(generation: token.generation, quality: work.request.quality, task: task)
        liveTasks[token.generation] = task
    }

    private func finish(_ work: Work, startedAt: ContinuousClock.Instant) {
        let token = work.token
        liveTasks[token.generation] = nil
        // Cancelled tasks still join, but cannot change their replacement's slots.
        guard inFlight?.generation == token.generation else { return }
        inFlight = nil
        guard let pending else { return }
        let finishedAt = now()
        if work.request.isContinuousGesture, pending.request.isContinuousGesture,
           startedAt.duration(to: finishedAt) >= .milliseconds(80),
           pending.queuedAt.duration(to: finishedAt) >= .milliseconds(8) {
            // A slow render already used most of the latency budget. Give an
            // imminent tick a chance to start with a fresh value. If input
            // pauses, start the saved tick after a bounded wait.
            pendingStartTask = Task {
                await waitForFreshTick()
                guard !Task.isCancelled else { return }
                startPending()
            }
        } else {
            startPending()
        }
    }

    private func startPending() {
        pendingStartTask = nil
        guard let pending else { return }
        self.pending = nil
        start(pending)
    }

    private func abandonActiveWork() {
        if let inFlight {
            inFlight.task.cancel()
            supersededCount += 1
            self.inFlight = nil
        }
        discardPending(outcome: "cancelled")
    }

    private func discardPending(outcome: String) {
        pendingStartTask?.cancel()
        pendingStartTask = nil
        guard let pending else { return }
        pending.renderInterval?.end(outcome)
        self.pending = nil
        supersededCount += 1
    }
}
