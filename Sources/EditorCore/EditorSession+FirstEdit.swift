import CoreGraphics
import Foundation
import Localization
import PhotoLibraryCore
import RawProcessingCore

extension EditorSession {
    static let firstEditCropDelay = Duration.milliseconds(350)
    static let firstEditTurningTime = Duration.milliseconds(900)
    /// The one-tap angle slider. Larger turns belong to Straighten.
    public static let firstEditLevelRange = -10.0...10.0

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
            hasEarlierEmphasis: FirstEditEmphasisLayer.contains(base.localAdjustments),
            turn: FirstEditTurn(degrees: 0, frameSize: size),
            ratio: size.width >= size.height ? .init(width: 5, height: 4) : .init(width: 4, height: 5),
            earlierCrop: base.geometry.crop
        )
        previewIntentVersion &+= 1
        if Self.canLevel(base) { findFirstEditHorizon() } else { firstEdit?.level = .keptOwn }
        analyzeFirstEditClouds()
    }

    /// A turn would move the picture under a crop, a mask or an angle that the
    /// user already set.
    private static func canLevel(_ adjustments: PhotoAdjustments) -> Bool {
        let geometry = adjustments.geometry
        return geometry.crop?.isFull != false && geometry.straightenDegrees == 0
            && geometry.perspectiveHorizontal == 0 && geometry.perspectiveVertical == 0
            && geometry.cornerPins?.isIdentity != false && adjustments.brushMasks.isEmpty
            && adjustments.localAdjustments.allSatisfy(FirstEditLayer.isAutomatic)
    }

    /// Runs before the clouds, which are measured in the levelled picture.
    private func findFirstEditHorizon() {
        guard let work = firstEditWork else { return }
        work.enqueue { [weak self] in
            let horizon = try? await work.analyzer.horizon(for: FirstEditRequest(url: work.url, adjustments: work.base))
            guard let self, !Task.isCancelled, self.firstEditWork === work, let horizon, var state = self.firstEdit else { return }
            state.horizon = horizon
            state.level = horizon.isLevel ? .alreadyLevel : .suggested
            state.levelDegrees = state.suggestedDegrees
            state.isLevelOn = !horizon.isLevel
            state.turn = FirstEditTurn(degrees: state.levelDegrees, frameSize: self.uncroppedFrameSize)
            if state.isLevelOn { state.guide = .horizon }
            self.firstEdit = state
        }
    }

    public func retryFirstEditClouds() {
        guard firstEdit?.clouds == .failed else { return }
        firstEdit?.clouds = .analyzing
        if firstEditWork?.clouds.isEmpty == true { analyzeFirstEditClouds() } else { firstEditDidChange() }
    }

    private func analyzeFirstEditClouds() {
        guard let work = firstEditWork else { return }
        work.enqueue { [weak self] in
            guard let self, var state = self.firstEdit else { return }
            // A retry can come after a crop was chosen. The first answer is
            // for the plain crop, so it fits every other crop too.
            state.crop = nil
            let adjustments = self.firstEditFrame(for: state, in: work)
            let result = try? await work.analyzer.clouds(for: FirstEditRequest(url: work.url, adjustments: adjustments))
            guard !Task.isCancelled, self.firstEditWork === work else { return }
            self.firstEdit?.isReviewing = true
            guard let result else { return self.failFirstEditClouds() }
            work.clouds = [(state.turn.degrees, adjustments.geometry.crop, result)]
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
        guard endFirstEdit(isInterrupted: isInterrupted) else { return }
        if wasPreviewing { restoreAuthoritativePreview(rerenderOnlyDisplayedPreview: true) }
    }

    /// Drops the suggestions without a new preview. Callers replace the
    /// picture themselves.
    @discardableResult
    internal func endFirstEdit(isInterrupted: Bool = false) -> Bool {
        guard firstEditWork != nil else { return false }
        firstEditWork?.cancel()
        firstEditWork = nil
        firstEdit = nil
        previewedFirstEditAdjustments = nil
        markedFirstEditAdjustments = nil
        previewIntentVersion &+= 1
        if isShowingOriginal { isShowingOriginal = false }
        // Opening the suggestions stopped a measurement that a crop waits for.
        if !isInterrupted { updateCloudMeasurement() }
        return true
    }

    /// Stops running analysis on a memory warning or when the app leaves the
    /// foreground. Suggestions that are already on screen stay.
    public func interruptFirstEditAnalysis() {
        // One-Tap Edit may have stopped the measurement of the current step.
        if cloudWait?.hasEnded == false { reportCloudsLeftOff() }
        guard let state = firstEdit else { return }
        guard state.isReviewing else { return closeFirstEdit(isInterrupted: true) }
        firstEditWork?.cancel()
        firstEdit?.isTurning = false
        if state.clouds == .analyzing { failFirstEditClouds() }
        if state.emphasis == .analyzing { firstEdit?.emphasis = .failed }
        if state.isFindingSubject {
            firstEdit?.isFindingSubject = false
            firstEdit?.notice = .subjectFailed
        }
    }

    // MARK: - One-tap edit: apply

    public var canApplyFirstEdit: Bool {
        guard let state = firstEdit, state.isReviewing, !state.isFindingSubject,
              !(state.isCloudsOn && state.clouds == .analyzing),
              !(state.isEmphasisOn && state.emphasis == .analyzing) else { return false }
        return previewedFirstEditAdjustments != nil
    }

    /// Writes all suggestions as one undo step, for this photo only.
    public func applyFirstEdit() {
        guard canApplyFirstEdit, let state = firstEdit, var result = previewedFirstEditAdjustments else { return }
        let selection = state.selection
        var waiting: Set<UUID>?
        // The edit below moves kept layers with the crop, or measures them again.
        let replacesClouds = state.isCloudsOn && state.clouds == .suggested
        let replacesEmphasis = state.isEmphasisOn && state.canUseEmphasis
        let earlier = history.current.localAdjustments
        result.localAdjustments = result.localAdjustments.map { layer in
            let isKept = FirstEditCloudLayer.isAutomatic(layer) && !replacesClouds
                || FirstEditEmphasisLayer.isAutomatic(layer) && !replacesEmphasis
            return isKept ? earlier.first { $0.id == layer.id } ?? layer : layer
        }
        if !state.turn.isNone, FirstEditLayer.contains(result.localAdjustments) {
            // That edit never converts after a turn, except for this one.
            let kept = cloudAnchors.convert(
                from: history.current, to: result, frameSize: uncroppedFrameSize,
                switchedOff: cloudWait?.switchedOff ?? [], isLevelling: true
            )
            result = kept.adjustments
            if kept.needsAnalysis { waiting = kept.switchedOff }
        }
        if state.addsEmphasis, let sky = firstEditWork?.scene?.sky { adoptSkyMask(sky, for: result) }
        endFirstEdit()
        let previousID = history.currentEditID
        updateAdjustments { $0 = result }
        guard history.currentEditID != previousID else { return }
        if let waiting { measureClouds(switchedOff: waiting) }
        if !state.turn.isNone {
            // The user just chose to keep these layers in the levelled picture.
            for layer in result.localAdjustments where FirstEditLayer.isAutomatic(layer) {
                cloudAngles[layer.id, default: []].insert(result.geometry.withoutCrop)
            }
        }
        firstEditSummary = FirstEditSummary(
            degrees: state.turn.degrees, hasClouds: state.addsClouds, strength: state.strength,
            emphasisStrength: state.addsEmphasis ? state.emphasisStrength : nil,
            removesClouds: state.removesClouds, removesEmphasis: state.removesEmphasis,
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

    // MARK: - One-tap edit: emphasis

    /// With earlier automatic layers, `true` replaces them and `false` keeps them.
    public func setFirstEditEmphasis(_ isOn: Bool) {
        guard let state = firstEdit, state.isEmphasisOn != isOn, !isOn || state.canUseEmphasis else { return }
        firstEdit?.isEmphasisOn = isOn
        firstEditDidChange()
    }

    public func setFirstEditEmphasisStrength(_ strength: Double) {
        guard firstEdit != nil, strength.isFinite else { return }
        firstEdit?.emphasisStrength = min(max(strength, 0), 100)
        firstEditDidChange()
    }

    /// Paints the parts that get lighter orange and the darker ones blue. The
    /// suggestions themselves stay as they are.
    public func showFirstEditEmphasisRange(_ isShown: Bool) {
        guard let state = firstEdit, state.isShowingEmphasisRange != isShown,
              !isShown || state.addsEmphasis else { return }
        firstEdit?.isShowingEmphasisRange = isShown
        firstEditDidChange()
    }

    public func retryFirstEditEmphasis() {
        guard firstEdit?.emphasis == .failed else { return }
        analyzeFirstEditEmphasis(isRetry: true)
    }

    /// Call after every change of the subjects.
    private func analyzeFirstEditEmphasis(isRetry: Bool = false) {
        guard let work = firstEditWork, let state = firstEdit else { return }
        work.emphasis = nil
        let subjects = state.subjects
        firstEdit?.emphasis = subjects.isEmpty ? .needsSubject : .analyzing
        guard !subjects.isEmpty else { return }
        work.enqueue { [weak self] in
            // Another tap has asked for its own answer.
            guard self?.isMarked(subjects, in: work) == true else { return }
            // The scene has no sky after a failure. The crops still use it, so
            // it stays until a new one is there.
            if isRetry, let scene = work.scene, scene.sky == nil {
                let request = FirstEditRequest(url: work.url, adjustments: work.base)
                if let new = try? await work.analyzer.scene(for: request), !Task.isCancelled { work.scene = new }
                guard !Task.isCancelled, self?.isMarked(subjects, in: work) == true else { return }
            }
            var result: FirstEditEmphasis?
            if let scene = try? await Self.firstEditScene(work) {
                result = try? await work.analyzer.emphasis(for: subjects.map(\.subject), in: scene)
            }
            guard let self, !Task.isCancelled, self.isMarked(subjects, in: work) else { return }
            work.emphasis = result
            if result == nil { self.firstEdit?.emphasis = .failed }
            self.firstEditDidChange()
        }
    }

    private func isMarked(_ subjects: [FirstEditState.Subject], in work: FirstEditWork) -> Bool {
        firstEditWork === work && firstEdit?.subjects.map(\.id) == subjects.map(\.id)
    }

    // MARK: - One-tap edit: level

    public func setFirstEditLevel(_ isOn: Bool) {
        guard let state = firstEdit, state.level != .keptOwn, state.isLevelOn != isOn else { return }
        let degrees = state.levelDegrees == 0 ? state.suggestedDegrees : state.levelDegrees
        guard !isOn || degrees != 0 else { return }
        turnFirstEdit(to: degrees, isOn: isOn)
    }

    /// Clockwise degrees. 0 switches the turn off.
    public func setFirstEditAngle(_ degrees: Double) {
        guard let work = firstEditWork, let state = firstEdit, state.level != .keptOwn, degrees.isFinite else { return }
        let range = Self.firstEditLevelRange
        let degrees = (min(max(degrees, range.lowerBound), range.upperBound) * 10).rounded() / 10
        guard degrees != state.turn.degrees else { return }
        firstEdit?.isTurning = true
        work.turningEnd?.cancel()
        work.turningEnd = Task { [weak self] in
            try? await Task.sleep(for: Self.firstEditTurningTime)
            guard !Task.isCancelled, let self, self.firstEditWork === work else { return }
            self.firstEdit?.isTurning = false
        }
        turnFirstEdit(to: degrees, isOn: degrees != 0)
    }

    public func resetFirstEditAngle() {
        guard let state = firstEdit, state.level != .keptOwn else { return }
        turnFirstEdit(to: state.suggestedDegrees, isOn: state.suggestedDegrees != 0)
    }

    private func turnFirstEdit(to degrees: Double, isOn: Bool) {
        guard var state = firstEdit else { return }
        let earlier = state.turn
        state.levelDegrees = degrees
        state.isLevelOn = isOn
        if earlier.degrees != (isOn ? degrees : 0) {
            state.turn = FirstEditTurn(degrees: isOn ? degrees : 0, frameSize: uncroppedFrameSize)
        }
        firstEdit = state
        guard state.turn != earlier else { return }
        // The subjects stand elsewhere now, so their crops change too.
        firstEditSubjectsDidChange()
    }

    // MARK: - One-tap edit: subjects

    /// Adds the subject at a place in the shown picture, or removes the one
    /// that is already marked there. Shares are measured from the top left.
    public func tapFirstEditSubject(x: Double, y: Double) {
        guard let work = firstEditWork, let state = firstEdit, state.isReviewing,
              (0...1).contains(x), (0...1).contains(y) else { return }
        firstEdit?.notice = nil
        let shown = state.shownCrop ?? .full
        if let marked = state.subjects.first(where: {
            let place = state.shownPlace(x: $0.x, y: $0.y)
            return hypot(place.x - x, place.y - y) < 0.035
        }) {
            return removeFirstEditSubject(marked.id)
        }
        // Subjects are found in the photo before the turn, so a new angle keeps them.
        let (wholeX, wholeY) = state.turn.unturned(x: shown.x + x * shown.width, y: shown.y + y * shown.height)
        guard (0...1).contains(wholeX), (0...1).contains(wholeY) else { return }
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
            self.analyzeFirstEditEmphasis()
            self.firstEditSubjectsDidChange()
        }
    }

    public func removeFirstEditSubject(_ id: UUID) {
        guard let index = firstEdit?.subjects.firstIndex(where: { $0.id == id }) else { return }
        firstEdit?.subjects.remove(at: index)
        analyzeFirstEditEmphasis()
        firstEditSubjectsDidChange()
    }

    private var firstEditPlanner: FirstEditCropPlanner? {
        guard let state = firstEdit, !state.subjects.isEmpty else { return nil }
        return firstEditWork?.scene?.planner(for: state.subjects.map(\.subject), degrees: state.turn.degrees)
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
        let hadComposition = state.choice != .none
        state.choice = choice
        switch choice {
        case .none:
            state.crop = nil
            state.ownComposition = nil
            if hadComposition, !state.turn.isNone, state.horizon != nil, state.guide != .off { state.guide = .horizon }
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
        guard let state = firstEdit, let crop = state.crop, x.isFinite, y.isFinite else { return }
        let moved = state.turn.moved(crop, to: NormalizedCropRect(
            x: start.x - x * start.width, y: start.y - y * start.height, width: start.width, height: start.height
        ))
        guard crop != moved else { return }
        firstEdit?.crop = moved
        firstEdit?.isCropMoved = true
        firstEditDidChange()
    }

    /// `nil` before the first tap has prepared the picture.
    public func firstEditThumbnail(of crop: NormalizedCropRect?) -> CGImage? {
        guard let work = firstEditWork, let scene = work.scene, let turn = firstEdit?.turn else { return nil }
        if turn.isNone { return scene.thumbnail(of: crop) }
        if work.thumbnailSource?.degrees != turn.degrees {
            work.thumbnailSource = (turn.degrees, turn.image(of: scene.image))
        }
        return work.thumbnailSource.map { FirstEditScene.thumbnail(of: crop, in: $0.image) }
    }

    public func setFirstEditGuide(_ guide: FirstEditGuide) { firstEdit?.guide = guide }

    public func turnFirstEditSpiral() { firstEdit?.spiralTurn = ((firstEdit?.spiralTurn ?? 0) + 1) % 4 }

    // MARK: - One-tap edit: preview

    /// The edit with the suggested turn and crop, without new clouds.
    private func firstEditFrame(for state: FirstEditState, in work: FirstEditWork) -> PhotoAdjustments {
        var updated = work.base
        if !state.turn.isNone {
            updated.geometry.straightenDegrees = state.turn.degrees
            updated.geometry.crop = state.turn.wholeCrop
            updated.geometry.cropAspectRatio = .original
        }
        if let crop = state.crop, let selection = state.selection {
            updated.geometry.crop = crop.isFull ? nil : crop
            updated.geometry.cropAspectRatio = selection.ratio.cropAspectRatio
        }
        return updated
    }

    private func firstEditDidChange() {
        guard let work = firstEditWork, let state = firstEdit else { return }
        let crop = state.shownCrop, size = uncroppedFrameSize
        var updated = firstEditFrame(for: state, in: work)
        let plan = work.plan(for: crop, degrees: state.turn.degrees, frameSize: size)
        if case .needsAnalysis? = plan, state.isCloudsOn {} else { work.cancelCropAnalysis() }
        switch plan {
        case .recipe(let recipe)?:
            firstEdit?.clouds = .suggested
            if state.isCloudsOn {
                if state.strength > 0 {
                    updated.replaceAutomaticClouds(with: recipe, strength: state.strength)
                } else {
                    updated.localAdjustments.removeAll(where: FirstEditCloudLayer.isAutomatic)
                }
            }
        case .leftAlone(let reason)?:
            firstEdit?.clouds = .leftAlone(reason)
        case .needsAnalysis? where state.isCloudsOn:
            firstEdit?.clouds = .analyzing
            var measured = updated
            // A new angle starts with its plain crop, like the first measurement:
            // clouds of a tight crop say nothing about the rest of the photo.
            if !work.clouds.contains(where: { $0.degrees == state.turn.degrees }) {
                measured.geometry.crop = state.plainCrop
                measured.geometry.cropAspectRatio = .original
            }
            analyzeFirstEditClouds(for: measured, degrees: state.turn.degrees)
            if let recipe = work.standIn(for: crop, degrees: state.turn.degrees, frameSize: size) {
                updated.replaceAutomaticClouds(with: recipe, strength: state.strength)
            }
        case .needsAnalysis?:
            firstEdit?.clouds = .notMeasured
        case nil: break
        }
        addFirstEditEmphasis(to: &updated, in: work)
        previewFirstEdit(updated, in: work)
    }

    /// Depends on the crop: a tighter one can make a small subject large enough.
    private func addFirstEditEmphasis(to adjustments: inout PhotoAdjustments, in work: FirstEditWork) {
        guard let state = firstEdit, let emphasis = work.emphasis else { return }
        let refusal = emphasis.refusal(in: state.shownCrop)
        firstEdit?.emphasis = refusal.map { .leftAlone($0) } ?? .suggested(hasOutline: emphasis.hasOutline)
        guard state.isEmphasisOn, refusal == nil else { return }
        adjustments.replaceAutomaticEmphasis(with: state.emphasisStrength == 0 ? [] : emphasis.layers(
            strength: state.emphasisStrength, degrees: state.turn.degrees, crop: state.shownCrop
        ))
    }

    /// Takes clouds that only stood in for the failed measurement back too.
    private func failFirstEditClouds() {
        guard let work = firstEditWork, let state = firstEdit else { return }
        firstEdit?.clouds = .failed
        var updated = firstEditFrame(for: state, in: work)
        addFirstEditEmphasis(to: &updated, in: work)
        previewFirstEdit(updated, in: work)
    }

    private func previewFirstEdit(_ adjustments: PhotoAdjustments, in work: FirstEditWork) {
        let base = work.base, size = uncroppedFrameSize
        // Layers that the user keeps must follow the suggested crop. New ones
        // already belong to it.
        var anchors = cloudAnchors
        let updated = anchors.convert(
            from: base, to: adjustments, frameSize: size, switchedOff: cloudWait?.switchedOff ?? [],
            isLevelling: true
        ).adjustments.clamped()
        let preview = updated == base ? nil : updated
        // The button that ends it can go away together with the emphasis.
        if let state = firstEdit, state.isShowingEmphasisRange, !state.addsEmphasis {
            firstEdit?.isShowingEmphasisRange = false
        }
        var marked: PhotoAdjustments?
        if firstEdit?.isShowingEmphasisRange == true, var range = preview {
            range.localAdjustments = range.localAdjustments.map {
                FirstEditEmphasisLayer.isAutomatic($0) ? FirstEditEmphasisLayer.marked($0) : $0
            }
            marked = range
        }
        guard preview != previewedFirstEditAdjustments || marked != markedFirstEditAdjustments else { return }
        previewedFirstEditAdjustments = preview
        markedFirstEditAdjustments = marked
        refreshPreview(settleImmediately: false)
    }

    /// The fade does not fit the suggested crop, so the clouds are measured
    /// again in that crop. The found sky is reused.
    private func analyzeFirstEditClouds(for adjustments: PhotoAdjustments, degrees: Double) {
        guard let work = firstEditWork else { return }
        // A drag or another crop needs no new start when the answer is the same.
        guard work.measured != adjustments.geometry else { return }
        work.cancelCropAnalysis()
        work.measured = adjustments.geometry
        let request = FirstEditRequest(url: work.url, adjustments: adjustments)
        work.cropAnalysis = Task { [weak self] in
            try? await Task.sleep(for: Self.firstEditCropDelay)
            guard !Task.isCancelled else { return }
            let result = try? await work.analyzer.clouds(for: request)
            guard let self, !Task.isCancelled, self.firstEditWork === work else { return }
            work.measured = nil
            guard let result else { return self.failFirstEditClouds() }
            work.clouds.append((degrees, adjustments.geometry.crop, result))
            self.firstEditDidChange()
        }
    }

    // MARK: - Automatic layers after a crop change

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
    /// `waiting` is set when their fade does not fit the new crop, with the
    /// layers that only this switched off.
    internal func convertAutomaticClouds(
        in updated: PhotoAdjustments, isReplacing: Bool = false
    ) -> (PhotoAdjustments, waiting: Set<UUID>?) {
        guard FirstEditLayer.contains(updated.localAdjustments) else { return (updated, nil) }
        let result = cloudAnchors.convert(
            from: history.current, to: updated, frameSize: uncroppedFrameSize,
            switchedOff: cloudWait?.switchedOff ?? [], isReplacing: isReplacing
        )
        return (result.adjustments, result.needsAnalysis ? result.switchedOff : nil)
    }

    /// The wait of the current step. A step that keeps the crop and the layers
    /// of a waiting step, such as a slider, waits for the same measurement.
    internal var cloudWait: CloudWait? {
        let known = cloudWaits[history.currentEditID] ?? history.previousEditID.flatMap { cloudWaits[$0] }
        return known?.matches(history.current) == true ? known : nil
    }

    internal func stopCloudMeasurement() {
        cloudAnalysisTask?.cancel()
        cloudAnalysisTask = nil
        measuredCloudToken = nil
    }

    /// Call after every change of the current step, and after One-Tap Edit
    /// closes. It stops a measurement that the step does not need, and starts
    /// the one that it does.
    internal func updateCloudMeasurement() {
        let wait = cloudWait
        cloudWaits[history.currentEditID] = wait
        guard let wait, !wait.hasEnded else { return stopCloudMeasurement() }
        if measuredCloudToken != wait.token { measureClouds(for: wait) }
    }

    /// Measures the clouds again after a crop that their fade does not fit.
    internal func measureClouds(switchedOff: Set<UUID>) {
        // A drag that returns to a waiting step finds the wait of that step.
        guard cloudWait == nil else { return }
        let current = history.current
        let wait = CloudWait(
            geometry: current.geometry, layers: current.localAdjustments.filter(FirstEditCloudLayer.isAutomatic),
            switchedOff: switchedOff, highlights: current.highlights
        )
        cloudWaits = cloudWaits.filter { history.containsEdit($0.key) }
        cloudWaits[history.currentEditID] = wait
        measureClouds(for: wait)
    }

    /// The result joins every undo step that waits for it.
    private func measureClouds(for wait: CloudWait) {
        stopCloudMeasurement()
        guard let sourceURL, let analyzer = services?.firstEditAnalyzer else { return reportCloudsLeftOff() }
        measuredCloudToken = wait.token
        cloudAnalysisTask = Task { [weak self] in
            var base: PhotoAdjustments, result: FirstEditCloudResult?
            repeat {
                // A drag still holds the old layers and would write them back.
                repeat {
                    try? await Task.sleep(for: Self.firstEditCropDelay)
                    guard !Task.isCancelled, self != nil else { return }
                } while self?.continuousEdit != nil
                // Leaving the step cancels this task, so the step still waits.
                guard let current = self?.history.current else { return }
                base = current
                result = try? await analyzer.clouds(for: FirstEditRequest(url: sourceURL, adjustments: base))
                guard !Task.isCancelled else { return }
            } while self?.continuousEdit != nil || self?.history.current != base
            guard let self else { return }
            // A failure says nothing about the clouds, so the layers stay.
            guard let result else { return self.reportCloudsLeftOff() }
            self.finishCloudMeasurement(for: wait, with: result)
        }
    }

    private func finishCloudMeasurement(for wait: CloudWait, with result: FirstEditCloudResult) {
        stopCloudMeasurement()
        let steps = Set(cloudWaits.filter { $0.value.token == wait.token }.keys)
        steps.forEach { cloudWaits[$0] = nil }
        let hasChanged = history.rewriteSteps { id, step in
            guard steps.contains(id), let first = wait.layers.first else { return }
            guard case .suggested(let recipe) = result else {
                step.localAdjustments.removeAll(where: FirstEditCloudLayer.isAutomatic)
                return
            }
            let highlights = step.highlights
            step.replaceAutomaticClouds(
                with: recipe, strength: first.opacity, isEnabled: wait.switchedOff.contains(first.id)
            )
            // The user moved this slider after the crop.
            if highlights != wait.highlights { step.highlights = highlights }
            step = step.clamped()
        }
        if case .leftAlone = result {
            alert = EditorAlert(
                title: L10n.t("Automatic clouds were removed"),
                message: L10n.t("The clouds could not be adjusted for the new crop. Use One-Tap Edit to try again.")
            )
        }
        if hasChanged { didChangeAdjustments() }
    }

    /// The layers wait switched off for a measurement that did not happen.
    private func reportCloudsLeftOff() {
        stopCloudMeasurement()
        guard let wait = cloudWait else { return }
        for (id, other) in cloudWaits where other.token == wait.token { cloudWaits[id]?.hasEnded = true }
        guard !wait.switchedOff.isEmpty else { return }
        alert = EditorAlert(
            title: L10n.t("Automatic clouds are off"),
            message: L10n.t("The clouds could not be measured for the new crop. Undo the crop, or use One-Tap Edit to try again.")
        )
    }

    /// Remembers the picture angle under which each automatic layer was first
    /// seen, so an undo also takes the hint back. Levelling adds its own angle.
    internal func recordCloudAngles() {
        let geometry = history.current.geometry.withoutCrop
        for layer in history.current.localAdjustments
        where FirstEditLayer.isAutomatic(layer) && cloudAngles[layer.id] == nil {
            cloudAngles[layer.id] = [geometry]
        }
    }

    /// The picture was turned, flipped or straightened under the clouds.
    public var needsNewCloudsForAngle: Bool { hasOldAngle(FirstEditCloudLayer.isAutomatic) }
    public var needsNewEmphasisForAngle: Bool { hasOldAngle(FirstEditEmphasisLayer.isAutomatic) }

    private func hasOldAngle(_ isIncluded: (LocalAdjustment) -> Bool) -> Bool {
        let geometry = history.current.geometry.withoutCrop
        return history.current.localAdjustments.contains {
            isIncluded($0) && cloudAngles[$0.id]?.contains(geometry) == false
        }
    }
}

/// Automatic layers whose fade does not fit the crop, until they are measured.
struct CloudWait {
    /// The same for all steps that wait for one measurement.
    let token = UUID()
    var geometry: GeometryAdjustments
    var layers: [LocalAdjustment]
    /// The layers that the user wants on.
    var switchedOff: Set<UUID>
    /// The value in the step with the crop.
    var highlights: Double
    /// The measurement failed or was interrupted. It does not start again.
    var hasEnded = false

    func matches(_ adjustments: PhotoAdjustments) -> Bool {
        adjustments.geometry.crop == geometry.crop && adjustments.geometry.withoutCrop == geometry.withoutCrop
            && adjustments.localAdjustments.filter(FirstEditCloudLayer.isAutomatic) == layers
    }
}

extension PhotoAdjustments {
    mutating func replaceAutomaticClouds(
        with recipe: FirstEditCloudRecipe, strength: Double, isEnabled: Bool = true
    ) {
        // The emphasis works on the finished sky.
        let index = localAdjustments.firstIndex(where: FirstEditLayer.isAutomatic) ?? localAdjustments.count
        localAdjustments.removeAll(where: FirstEditCloudLayer.isAutomatic)
        var layers = recipe.layers(strength: strength)
        for position in layers.indices { layers[position].isEnabled = isEnabled }
        localAdjustments.insert(contentsOf: layers, at: min(index, localAdjustments.count))
        if isEnabled, let value = recipe.highlights { highlights = value * strength / 100 }
    }
    mutating func replaceAutomaticEmphasis(with layers: [LocalAdjustment]) {
        let index = localAdjustments.firstIndex(where: FirstEditEmphasisLayer.isAutomatic) ?? localAdjustments.count
        localAdjustments.removeAll(where: FirstEditEmphasisLayer.isAutomatic)
        localAdjustments.insert(contentsOf: layers, at: min(index, localAdjustments.count))
    }
}
