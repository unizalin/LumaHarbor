import CoreGraphics
import Foundation
import Localization
import PhotoLibraryCore
import RawProcessingCore

extension EditorSession {
    static let firstEditCropDelay = Duration.milliseconds(350)

    // MARK: - One-tap edit: start and end

    public var canStartFirstEdit: Bool {
        photo != nil && services?.firstEditAnalyzer != nil && previewImage != nil
            && firstEdit == nil && comparisonSnapshot == nil
    }

    /// Analyzes the open photo. The edit, its history and the sidecar stay
    /// untouched until `applyFirstEdit()`.
    public func startFirstEdit() {
        guard canStartFirstEdit, let sourceURL, let analyzer = services?.firstEditAnalyzer else { return }
        if continuousEdit != nil { commitContinuousEdit() }
        cancelPresetPreview()
        setToolMode(.adjust)
        setCompareMode(.single)
        firstEditSummary = nil
        stopCloudMeasurement()

        let base = history.current
        let hasEarlierClouds = FirstEditCloudLayer.contains(base.localAdjustments)
        let size = uncroppedFrameSize
        firstEditWork = FirstEditWork(analyzer: analyzer, url: sourceURL, base: base)
        firstEdit = FirstEditState(
            isCloudsOn: !hasEarlierClouds, hasEarlierClouds: hasEarlierClouds,
            ratio: size.width >= size.height ? .init(width: 5, height: 4) : .init(width: 4, height: 5),
            earlierCrop: base.geometry.crop
        )
        previewIntentVersion &+= 1
        analyzeFirstEditClouds()
    }

    public func retryFirstEditClouds() {
        guard firstEdit?.clouds == .failed else { return }
        firstEdit?.clouds = .analyzing
        if firstEditWork?.clouds.isEmpty == true { analyzeFirstEditClouds() } else { firstEditDidChange() }
    }

    private func analyzeFirstEditClouds() {
        guard let work = firstEditWork else { return }
        work.enqueue { [weak self] in
            let result = try? await work.analyzer.clouds(for: FirstEditRequest(url: work.url, adjustments: work.base))
            guard let self, !Task.isCancelled, self.firstEditWork === work else { return }
            self.firstEdit?.isReviewing = true
            guard let result else {
                self.firstEdit?.clouds = .failed
                return
            }
            work.clouds = [(work.base.geometry.crop, result)]
            self.firstEditDidChange()
            // Prepares the first tap. A tap repeats it after a failure.
            work.enqueue { _ = try? await Self.firstEditScene(work) }
        }
    }

    private static func firstEditScene(_ work: FirstEditWork) async throws -> FirstEditScene {
        if let scene = work.scene { return scene }
        let scene = try await work.analyzer.scene(for: FirstEditRequest(url: work.url, adjustments: work.base))
        work.scene = scene
        return scene
    }

    public func cancelFirstEdit() { closeFirstEdit(isInterrupted: false) }

    private func closeFirstEdit(isInterrupted: Bool) {
        let wasPreviewing = previewedFirstEditAdjustments != nil
        guard endFirstEdit() else { return }
        if wasPreviewing { restoreAuthoritativePreview(rerenderOnlyDisplayedPreview: true) }
        if !isInterrupted { updateCloudMeasurement() }
    }

    /// Drops the suggestions without a new preview. Callers replace the
    /// picture themselves.
    @discardableResult
    internal func endFirstEdit() -> Bool {
        guard firstEditWork != nil else { return false }
        firstEditWork?.cancel()
        firstEditWork = nil
        firstEdit = nil
        previewedFirstEditAdjustments = nil
        previewIntentVersion &+= 1
        if isShowingOriginal { isShowingOriginal = false }
        return true
    }

    /// Stops running analysis on a memory warning or when the app leaves the
    /// foreground. Suggestions that are already on screen stay.
    public func interruptFirstEditAnalysis() {
        if let task = cloudAnalysisTask, !task.isCancelled {
            task.cancel()
            reportCloudsLeftOff()
        }
        cloudAnalysisTask = nil
        guard let state = firstEdit else { return }
        guard state.isReviewing else { return closeFirstEdit(isInterrupted: true) }
        firstEditWork?.cancel()
        if state.clouds == .analyzing { firstEdit?.clouds = .failed }
        if state.isFindingSubject {
            firstEdit?.isFindingSubject = false
            firstEdit?.notice = .subjectFailed
        }
    }

    // MARK: - One-tap edit: apply

    public var canApplyFirstEdit: Bool {
        guard let state = firstEdit, state.isReviewing, !state.isFindingSubject,
              !(state.isCloudsOn && state.clouds == .analyzing) else { return false }
        return previewedFirstEditAdjustments != nil
    }

    /// Writes all suggestions as one undo step, for this photo only.
    public func applyFirstEdit() {
        guard canApplyFirstEdit, let state = firstEdit, var result = previewedFirstEditAdjustments else { return }
        let selection = state.selection
        if !(state.isCloudsOn && state.clouds == .suggested) {
            // The edit below moves kept layers with the crop, or measures them again.
            result.localAdjustments = history.current.localAdjustments
        }
        endFirstEdit()
        let previousID = history.currentEditID
        updateAdjustments { $0 = result }
        guard history.currentEditID != previousID else { return }
        firstEditSummary = FirstEditSummary(
            hasClouds: state.isCloudsOn && state.clouds == .suggested, strength: state.strength,
            composition: selection?.composition, ratio: selection?.ratio, isCropMoved: state.isCropMoved,
            editID: history.currentEditID
        )
    }

    /// `nil` once the applied edit is undone or another edit follows it.
    public var appliedFirstEdit: FirstEditSummary? {
        firstEditSummary.flatMap { $0.editID == history.currentEditID ? $0 : nil }
    }

    // MARK: - One-tap edit: clouds

    /// With earlier automatic layers, `true` replaces them and `false` keeps them.
    public func setFirstEditClouds(_ isOn: Bool) {
        guard firstEdit != nil, firstEdit?.isCloudsOn != isOn else { return }
        firstEdit?.isCloudsOn = isOn
        firstEditDidChange()
    }

    public func setFirstEditStrength(_ strength: Double) {
        guard firstEdit != nil, strength.isFinite else { return }
        firstEdit?.strength = min(max(strength, 0), 100)
        firstEditDidChange()
    }

    // MARK: - One-tap edit: subjects

    /// Adds the subject at a place in the shown picture, or removes the one
    /// that is already marked there. Shares are measured from the top left.
    public func tapFirstEditSubject(x: Double, y: Double) {
        guard let work = firstEditWork, let state = firstEdit, state.isReviewing,
              (0...1).contains(x), (0...1).contains(y) else { return }
        firstEdit?.notice = nil
        let shown = state.shownCrop ?? .full
        let wholeX = shown.x + x * shown.width, wholeY = shown.y + y * shown.height
        if let marked = state.subjects.first(where: {
            hypot(($0.x - wholeX) / shown.width, ($0.y - wholeY) / shown.height) < 0.035
        }) {
            return removeFirstEditSubject(marked.id)
        }
        work.waitingTaps += 1
        firstEdit?.isFindingSubject = true
        work.enqueue { [weak self] in
            var found: FirstEditSubject?
            if let scene = try? await Self.firstEditScene(work) {
                found = try? await work.analyzer.subject(x: wholeX, y: wholeY, in: scene)
            }
            guard let self, !Task.isCancelled, self.firstEditWork === work else { return }
            work.waitingTaps -= 1
            self.firstEdit?.isFindingSubject = work.waitingTaps > 0
            guard let found else {
                self.firstEdit?.notice = .subjectFailed
                return
            }
            // A second tap on the same person or object removes it.
            if found.kind != .place,
               let same = self.firstEdit?.subjects.first(where: { $0.subject.box == found.box }) {
                return self.removeFirstEditSubject(same.id)
            }
            self.firstEdit?.subjects.append(.init(id: UUID(), subject: found, x: wholeX, y: wholeY))
            self.firstEditSubjectsDidChange()
        }
    }

    public func removeFirstEditSubject(_ id: UUID) {
        guard let index = firstEdit?.subjects.firstIndex(where: { $0.id == id }) else { return }
        firstEdit?.subjects.remove(at: index)
        firstEditSubjectsDidChange()
    }

    private var firstEditPlanner: FirstEditCropPlanner? {
        guard let state = firstEdit, !state.subjects.isEmpty else { return nil }
        return firstEditWork?.scene?.planner(for: state.subjects.map(\.subject))
    }

    private func firstEditSubjectsDidChange() {
        guard let state = firstEdit else { return }
        firstEdit?.recommendations = firstEditPlanner?.recommendations() ?? []
        firstEdit?.notice = nil
        // Keeps the choice when it still exists for the new subjects.
        switch state.choice {
        case .none: chooseFirstEditCrop(.none)
        case .recommended(let composition):
            let exists = firstEdit?.recommendations.contains { $0.composition == composition } == true
            chooseFirstEditCrop(exists ? state.choice : .none)
        case .own: chooseFirstEditCrop(state.subjects.isEmpty ? .none : .own)
        }
    }

    // MARK: - One-tap edit: crop

    public func chooseFirstEditCrop(_ choice: FirstEditState.Choice) {
        guard var state = firstEdit else { return }
        state.notice = nil
        state.isCropMoved = false
        state.choice = choice
        switch choice {
        case .none:
            state.crop = nil
            state.ownComposition = nil
        case .recommended(let composition):
            guard let crop = state.recommendations.first(where: { $0.composition == composition }) else { return }
            state.crop = crop.rect
            state.ratio = crop.ratio
            state.ownComposition = nil
            state.guide = FirstEditGuide(for: composition)
        case .own:
            guard let composition = state.ownComposition else { return }
            if let crop = firstEditPlanner?.crop(composition: composition, ratio: state.ratio) {
                state.crop = crop.rect
                state.guide = FirstEditGuide(for: composition)
            } else {
                state.crop = nil
                state.choice = .none
                state.notice = state.subjects.isEmpty ? .tapSubjectFirst : .choiceImpossible
            }
        }
        firstEdit = state
        firstEditDidChange()
    }

    /// The composition and the ratio together make the crop, in any order.
    public func chooseOwnFirstEditCrop(composition: FirstEditComposition? = nil, ratio: FirstEditRatio? = nil) {
        guard let state = firstEdit else { return }
        firstEdit?.ownComposition = composition ?? state.selection?.composition ?? state.ownComposition ?? .golden
        firstEdit?.ratio = ratio ?? state.ratio
        guard !state.subjects.isEmpty else {
            firstEdit?.ownComposition = composition ?? state.ownComposition
            firstEdit?.notice = .tapSubjectFirst
            return
        }
        chooseFirstEditCrop(.own)
    }

    /// Moves the suggested crop with the picture under the pointer. The
    /// distances are shares of the shown picture, measured from `start`.
    public func moveFirstEditCrop(from start: NormalizedCropRect, x: Double, y: Double) {
        guard firstEdit?.crop != nil, x.isFinite, y.isFinite else { return }
        let moved = NormalizedCropRect(
            x: start.x - x * start.width, y: start.y - y * start.height, width: start.width, height: start.height
        )
        guard firstEdit?.crop != moved else { return }
        firstEdit?.crop = moved
        firstEdit?.isCropMoved = true
        firstEditDidChange()
    }

    /// `nil` before the first tap has prepared the picture.
    public func firstEditThumbnail(of crop: NormalizedCropRect?) -> CGImage? {
        firstEditWork?.scene?.thumbnail(of: crop)
    }

    public func setFirstEditGuide(_ guide: FirstEditGuide) { firstEdit?.guide = guide }

    public func turnFirstEditSpiral() { firstEdit?.spiralTurn = ((firstEdit?.spiralTurn ?? 0) + 1) % 4 }

    // MARK: - One-tap edit: preview

    private func firstEditDidChange() {
        guard let work = firstEditWork, let state = firstEdit else { return }
        let base = work.base, crop = state.shownCrop, size = uncroppedFrameSize
        var updated = base
        if state.crop != nil, let selection = state.selection {
            updated.geometry.crop = crop?.isFull == true ? nil : crop
            updated.geometry.cropAspectRatio = selection.ratio.cropAspectRatio
        }
        work.cropAnalysis?.cancel()
        work.cropAnalysis = nil
        switch work.plan(for: crop, frameSize: size) {
        case .recipe(let recipe)?:
            firstEdit?.clouds = .suggested
            if state.isCloudsOn { updated.replaceAutomaticClouds(with: recipe, strength: state.strength) }
        case .leftAlone(let reason)?:
            firstEdit?.clouds = .leftAlone(reason)
        case .needsAnalysis? where state.isCloudsOn:
            firstEdit?.clouds = .analyzing
            analyzeFirstEditClouds(for: updated)
        case .needsAnalysis?:
            firstEdit?.clouds = .notMeasured
        case nil: break
        }
        if updated.localAdjustments == base.localAdjustments {
            // Layers that the user keeps must follow the suggested crop.
            var anchors = cloudAnchors
            updated = anchors.convert(from: base, to: updated, frameSize: size).adjustments
        }
        updated = updated.clamped()
        let preview = updated == base ? nil : updated
        guard preview != previewedFirstEditAdjustments else { return }
        previewedFirstEditAdjustments = preview
        refreshPreview(settleImmediately: false)
    }

    /// The fade does not fit the suggested crop, so the clouds are measured
    /// again in that crop. The found sky is reused.
    private func analyzeFirstEditClouds(for adjustments: PhotoAdjustments) {
        guard let work = firstEditWork else { return }
        let request = FirstEditRequest(url: work.url, adjustments: adjustments)
        work.cropAnalysis = Task { [weak self] in
            try? await Task.sleep(for: Self.firstEditCropDelay)
            guard !Task.isCancelled else { return }
            let result = try? await work.analyzer.clouds(for: request)
            guard let self, !Task.isCancelled, self.firstEditWork === work else { return }
            guard let result else {
                self.firstEdit?.clouds = .failed
                return
            }
            work.clouds.append((adjustments.geometry.crop, result))
            self.firstEditDidChange()
        }
    }

    // MARK: - Automatic cloud layers after a crop change

    /// Width and height of the photo without its crop. Only the ratio matters.
    internal var uncroppedFrameSize: CGSize {
        func turned(_ size: CGSize, _ degrees: Double) -> CGSize {
            degrees == 90 || degrees == 270 ? CGSize(width: size.height, height: size.width) : size
        }
        var size = CGSize(width: 3, height: 2)
        if let originalImage {
            size = CGSize(width: originalImage.width, height: originalImage.height)
        } else if let frame = displayedFrameContext, let image = previewImage {
            let geometry = frame.recipe.geometry, crop = geometry.crop ?? .full
            size = turned(CGSize(
                width: Double(image.width) / crop.width, height: Double(image.height) / crop.height
            ), geometry.rotationDegrees)
        }
        return turned(size, history.current.geometry.rotationDegrees)
    }

    /// Moves the automatic layers with the crop, inside the same edit.
    internal func convertAutomaticClouds(in updated: PhotoAdjustments) -> (PhotoAdjustments, needsAnalysis: Bool) {
        guard FirstEditCloudLayer.contains(updated.localAdjustments) else { return (updated, false) }
        return cloudAnchors.convert(from: history.current, to: updated, frameSize: uncroppedFrameSize)
    }

    internal var pendingCloudsOfCurrentStep: PendingClouds? { pendingClouds.last { $0.matches(history.current) } }

    internal func stopCloudMeasurement() {
        cloudAnalysisTask?.cancel()
        cloudAnalysisTask = nil
    }

    /// Undo, redo and closing One-Tap Edit can lead to a step whose clouds
    /// still wait for their measurement, or away from it.
    internal func updateCloudMeasurement() {
        if pendingCloudsOfCurrentStep == nil {
            stopCloudMeasurement()
        } else if cloudAnalysisTask == nil {
            reanalyzeAutomaticClouds()
        }
    }

    /// Measures the clouds again after a crop that their fade does not fit.
    /// The result joins every undo step that waits for it. An edit that keeps
    /// the crop and the layers, such as a slider, only starts the measurement
    /// again.
    internal func reanalyzeAutomaticClouds() {
        stopCloudMeasurement()
        let pending: PendingClouds
        if let known = pendingCloudsOfCurrentStep {
            pending = known
        } else {
            let current = history.current
            let layers = current.localAdjustments.filter(FirstEditCloudLayer.isAutomatic)
            guard let first = layers.first else { return }
            pending = PendingClouds(
                geometry: current.geometry, layers: layers, isEnabled: cloudAnchors.isEnabled(first, in: current)
            )
            pendingClouds.append(pending)
        }
        guard let sourceURL, let analyzer = services?.firstEditAnalyzer else { return reportCloudsLeftOff() }
        let photoID = photo?.id
        cloudAnalysisTask = Task { [weak self] in
            var base: PhotoAdjustments, result: FirstEditCloudResult?
            repeat {
                // A drag still holds the old layers and would write them back.
                repeat {
                    try? await Task.sleep(for: Self.firstEditCropDelay)
                    guard !Task.isCancelled, self != nil else { return }
                } while self?.continuousEdit != nil
                guard let current = self?.history.current else { return }
                guard self?.photo?.id == photoID, pending.matches(current) else {
                    self?.cloudAnalysisTask = nil
                    return
                }
                base = current
                result = try? await analyzer.clouds(for: FirstEditRequest(url: sourceURL, adjustments: base))
                guard !Task.isCancelled else { return }
            } while self?.continuousEdit != nil || self?.history.current != base
            guard let self else { return }
            self.cloudAnalysisTask = nil
            guard self.photo?.id == photoID else { return }
            // A failure says nothing about the clouds, so the layers stay.
            guard let result else { return self.reportCloudsLeftOff() }
            if case .suggested = result {} else {
                self.alert = EditorAlert(
                    title: L10n.t("Automatic clouds were removed"),
                    message: L10n.t("The clouds could not be adjusted for the new crop. Use One-Tap Edit to try again.")
                )
            }
            let hasChanged = self.history.rewriteSteps { step in
                guard pending.matches(step) else { return }
                if case .suggested(let recipe) = result {
                    step.replaceAutomaticClouds(
                        with: recipe, strength: pending.layers[0].opacity, isEnabled: pending.isEnabled
                    )
                    step = step.clamped()
                } else {
                    step.localAdjustments.removeAll(where: FirstEditCloudLayer.isAutomatic)
                }
            }
            self.pendingClouds.removeAll { $0 == pending }
            if hasChanged { self.didChangeAdjustments() }
        }
    }

    /// The layers wait switched off for a measurement that did not happen.
    private func reportCloudsLeftOff() {
        guard let pending = pendingCloudsOfCurrentStep else { return }
        pendingClouds.removeAll { $0 == pending }
        guard pending.isEnabled else { return }
        alert = EditorAlert(
            title: L10n.t("Automatic clouds are off"),
            message: L10n.t("The clouds could not be measured for the new crop. Undo the crop, or use One-Tap Edit to try again.")
        )
    }

    /// Remembers the picture angle under which each automatic layer was first
    /// seen, so an undo also takes the hint back.
    internal func recordCloudAngles() {
        let geometry = history.current.geometry.withoutCrop
        for layer in history.current.localAdjustments
        where FirstEditCloudLayer.isAutomatic(layer) && cloudAngles[layer.id] == nil {
            cloudAngles[layer.id] = geometry
        }
    }

    /// The picture was turned, flipped or straightened under the clouds.
    public var needsNewCloudsForAngle: Bool {
        let geometry = history.current.geometry.withoutCrop
        return history.current.localAdjustments.contains {
            FirstEditCloudLayer.isAutomatic($0) && cloudAngles[$0.id].map { $0 != geometry } == true
        }
    }
}

/// Automatic layers that are switched off until they are measured in a crop.
struct PendingClouds: Equatable {
    var geometry: GeometryAdjustments
    var layers: [LocalAdjustment]
    /// The user had them on before the crop.
    var isEnabled: Bool

    func matches(_ adjustments: PhotoAdjustments) -> Bool {
        adjustments.geometry == geometry
            && adjustments.localAdjustments.filter(FirstEditCloudLayer.isAutomatic) == layers
    }
}

extension PhotoAdjustments {
    mutating func replaceAutomaticClouds(
        with recipe: FirstEditCloudRecipe, strength: Double, isEnabled: Bool = true
    ) {
        let index = localAdjustments.firstIndex(where: FirstEditCloudLayer.isAutomatic) ?? localAdjustments.count
        localAdjustments.removeAll(where: FirstEditCloudLayer.isAutomatic)
        var layers = recipe.layers(strength: strength)
        for position in layers.indices { layers[position].isEnabled = isEnabled }
        localAdjustments.insert(contentsOf: layers, at: min(index, localAdjustments.count))
        if isEnabled, let value = recipe.highlights { highlights = value * strength / 100 }
    }
}
