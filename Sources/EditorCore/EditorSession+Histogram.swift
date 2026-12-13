import CoreGraphics
import RawProcessingCore

extension EditorSession {
    // MARK: - Histogram

    /// Kicks off the histogram and vectorscope computation for a just-accepted preview frame
    /// off the main actor (`EditorDependencies.computeHistogram`'s own
    /// default already hops off it). Cancelling the previous
    /// `histogramTask` here is best-effort only -- `HistogramComputer`'s
    /// tight per-pixel loop has no cancellation checkpoints of its own, so
    /// the real staleness guard is the `generation` comparison below, the
    /// same pattern `relevantFrame` already establishes for
    /// preset previews: an already-in-flight computation for a frame the
    /// user has since moved on from must never overwrite what's actually
    /// displayed now, regardless of which one happens to finish last.
    internal func scheduleHistogramComputation(for image: CGImage, generation: UInt64) {
        guard let services else { return }
        histogramTask?.cancel()
        let compute = services.computeHistogram
        let computeScope = services.computeVectorscope
        let revision = editRevision
        let intent = previewIntentVersion
        histogramTask = Task { [weak self] in
            // Both scopes read the same frame and run side by side. Each one
            // publishes as soon as it is ready, behind the same guards, so a
            // slower vectorscope never delays the histogram.
            enum Scope: Sendable {
                case histogram(HistogramData?)
                case vectorscope(VectorscopeData?)
            }
            await withTaskGroup(of: Scope.self) { group in
                group.addTask { .histogram(await compute(image)) }
                group.addTask { .vectorscope(await computeScope(image)) }
                for await scope in group {
                    guard let self, !Task.isCancelled else { return }
                    guard generation == self.lastDisplayedGeneration else { return }
                    guard revision == self.editRevision, intent == self.previewIntentVersion else { return }
                    switch scope {
                    case .histogram(let computed): self.renderState.histogram = computed
                    case .vectorscope(let computed): self.renderState.vectorscope = computed
                    }
                }
            }
        }
    }
}
