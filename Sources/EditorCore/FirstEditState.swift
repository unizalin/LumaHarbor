import CoreGraphics
import Foundation
import RawProcessingCore

/// Lines drawn over the photo to judge a composition. They never change the
/// crop and never reach an export.
public enum FirstEditGuide: String, CaseIterable, Sendable {
    case off, horizon, golden, spiral, thirds, centered

    init(for composition: FirstEditComposition) {
        switch composition {
        case .golden: self = .golden
        case .thirds, .space: self = .thirds
        case .centered: self = .centered
        }
    }
}

/// The suggestions of the one-tap edit while the user looks at them. Nothing
/// here is part of the edit until `EditorSession.applyFirstEdit()`.
public struct FirstEditState {
    public enum Clouds: Equatable, Sendable {
        case analyzing
        case suggested
        /// The clouds are off and the chosen crop needs a new measurement,
        /// which starts when they are switched on.
        case notMeasured
        case leftAlone(FirstEditCloudRefusal)
        case failed
    }

    public enum Emphasis: Equatable, Sendable {
        /// Nothing is marked yet.
        case needsSubject
        case analyzing
        /// Without an outline only the surroundings change.
        case suggested(hasOutline: Bool)
        case leftAlone(FirstEditEmphasisRefusal)
        case failed
    }

    public enum Level: Equatable, Sendable {
        /// The photo has a crop, an angle or masks of its own. A turn would
        /// move the picture under them, so nothing is offered.
        case keptOwn
        /// No clear horizon. The user can still set the angle.
        case unclear
        case alreadyLevel
        case suggested
    }

    public enum Choice: Equatable, Sendable {
        /// Keeps the crop that the photo already has.
        case none
        case recommended(FirstEditComposition)
        case own
    }

    public enum Notice: Equatable, Sendable {
        case tapSubjectFirst, choiceImpossible, subjectFailed, previewFailed
    }

    public struct Subject: Identifiable, Sendable {
        public let id: UUID
        public let subject: FirstEditSubject
        /// The tapped place, in shares of the photo without its crop and turn.
        public let x: Double
        public let y: Double
    }

    /// `false` until the first answer about the clouds arrives.
    public internal(set) var isReviewing = false
    public internal(set) var clouds = Clouds.analyzing {
        didSet {
            switch clouds {
            case .suggested, .notMeasured: hasCloudsToSwitch = true
            case .leftAlone: hasCloudsToSwitch = false
            case .analyzing, .failed: break
            }
            switch clouds {
            case .suggested: hasFoundSky = true
            case .leftAlone(let reason): hasFoundSky = hasFoundSky || reason != .noSky
            case .analyzing, .notMeasured, .failed: break
            }
        }
    }
    private var hasFoundSky = false
    /// The last answer had clouds. A new measurement or a failure tells nothing.
    private var hasCloudsToSwitch = false
    public internal(set) var isCloudsOn: Bool
    /// The photo already has automatic layers: the user chooses to replace or
    /// keep them.
    public let hasEarlierClouds: Bool
    public internal(set) var strength = 100.0

    public internal(set) var emphasis = Emphasis.needsSubject
    /// What the user wants. It only counts while `emphasis` is suggested.
    public internal(set) var isEmphasisOn = false
    public let hasEarlierEmphasis: Bool
    public static let defaultEmphasisStrength = 60.0
    public internal(set) var emphasisStrength = defaultEmphasisStrength
    /// The picture shows where the emphasis works instead of its result.
    public internal(set) var isShowingEmphasisRange = false

    public internal(set) var level = Level.unclear
    public internal(set) var horizon: FirstEditHorizon?
    public internal(set) var isLevelOn = false
    /// Clockwise degrees, kept while the turn is switched off.
    public internal(set) var levelDegrees = 0.0
    /// The turn that is shown, with the shape of the photo.
    public internal(set) var turn: FirstEditTurn
    /// The user is moving the angle, so level lines help.
    public internal(set) var isTurning = false

    public internal(set) var subjects: [Subject] = []
    public internal(set) var isFindingSubject = false
    public internal(set) var recommendations: [FirstEditCrop] = []
    public internal(set) var choice = Choice.none
    public internal(set) var ownComposition: FirstEditComposition?
    public internal(set) var ratio: FirstEditRatio
    /// The suggested crop; `nil` keeps the crop of the photo.
    public internal(set) var crop: NormalizedCropRect?
    public internal(set) var isCropMoved = false
    /// The crop that the photo had before.
    public let earlierCrop: NormalizedCropRect?

    public internal(set) var guide = FirstEditGuide.golden
    /// 0...3, the corner in which the spiral ends.
    public internal(set) var spiralTurn = 0
    public internal(set) var notice: Notice?

    /// What stays when no composition is chosen: the crop that the photo had,
    /// or the largest picture without the empty corners of the turn.
    public var plainCrop: NormalizedCropRect? { turn.isNone ? earlierCrop : turn.wholeCrop }
    public var shownCrop: NormalizedCropRect? { crop ?? plainCrop }

    /// The turn that levels the horizon, in steps of the slider.
    public var suggestedDegrees: Double {
        guard level == .suggested, let horizon else { return 0 }
        return (-horizon.degrees * 10).rounded() / 10
    }

    /// A photo without a sky needs no word about clouds. A sky that only the
    /// chosen crop cuts off, or earlier clouds, still need the reason.
    public var hasNoSky: Bool { clouds == .leftAlone(.noSky) && !hasFoundSky && !hasEarlierClouds }

    /// Whether the clouds can be switched on or off.
    public var canUseClouds: Bool {
        [.suggested, .notMeasured].contains(clouds) || (clouds == .analyzing && isCloudsOn && hasCloudsToSwitch)
    }

    public var canUseEmphasis: Bool {
        if case .suggested = emphasis { true } else { false }
    }

    /// What applying would add now. A strength of 0 adds nothing.
    public var addsClouds: Bool { isCloudsOn && clouds == .suggested && strength > 0 }
    public var addsEmphasis: Bool { isEmphasisOn && canUseEmphasis && emphasisStrength > 0 }
    /// Replacing the earlier layers with a strength of 0 only takes them away.
    public var removesClouds: Bool { hasEarlierClouds && isCloudsOn && clouds == .suggested && strength == 0 }
    public var removesEmphasis: Bool { hasEarlierEmphasis && isEmphasisOn && canUseEmphasis && emphasisStrength == 0 }

    public var canReturnToSuggestedAngle: Bool { level == .suggested && turn.degrees != suggestedDegrees }

    /// The share of width and height that the turn costs.
    public var lostShare: Double { 1 - turn.wholeCrop.width }

    /// A place of the photo in shares of the shown picture.
    public func shownPlace(x: Double, y: Double) -> (x: Double, y: Double) {
        let crop = shownCrop ?? .full, place = turn.turned(x: x, y: y)
        return ((place.x - crop.x) / crop.width, (place.y - crop.y) / crop.height)
    }

    /// The height of the horizon in the shown picture.
    public var horizonHeight: Double? { horizon.map { shownPlace(x: 0.5, y: $0.y).y } }

    /// The chosen composition and ratio.
    public var selection: (composition: FirstEditComposition, ratio: FirstEditRatio)? {
        switch choice {
        case .none: nil
        case .recommended(let composition):
            recommendations.first { $0.composition == composition }.map { ($0.composition, $0.ratio) }
        case .own: ownComposition.map { ($0, ratio) }
        }
    }
}

/// What the last one-tap edit changed, for the short confirmation.
public struct FirstEditSummary: Equatable, Sendable {
    /// Clockwise; 0 when the photo was not turned.
    public var degrees: Double
    public var hasClouds: Bool
    public var strength: Double
    /// `nil` without an emphasis.
    public var emphasisStrength: Double?
    /// The earlier layers went away without new ones.
    public var removesClouds: Bool
    public var removesEmphasis: Bool
    public var composition: FirstEditComposition?
    public var ratio: FirstEditRatio?
    public var isCropMoved: Bool
    var editID: UInt64
}

/// The running analysis of one one-tap edit. One operation runs at a time.
@MainActor
final class FirstEditWork {
    let analyzer: any FirstEditAnalyzing
    let url: URL
    let base: PhotoAdjustments
    var scene: FirstEditScene?
    /// Cloud answers with the turn and the crop they belong to. The first one of
    /// a turn is for its plain crop; later ones are for crops its fade does not fit.
    var clouds: [(degrees: Double, crop: NormalizedCropRect?, result: FirstEditCloudResult)] = []
    /// The turned picture for the small pictures.
    var thumbnailSource: (degrees: Double, image: CGImage)?
    var turningEnd: Task<Void, Never>?
    private var tasks: [Task<Void, Never>] = []
    var cropAnalysis: Task<Void, Never>?
    /// What `cropAnalysis` measures.
    var measured: GeometryAdjustments?
    /// Taps whose subject is not found yet.
    var waitingTaps = 0
    /// The answer for the marked subjects.
    var emphasis: FirstEditEmphasis?

    init(analyzer: any FirstEditAnalyzing, url: URL, base: PhotoAdjustments) {
        self.analyzer = analyzer
        self.url = url
        self.base = base
    }

    @discardableResult
    func enqueue(_ operation: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let previous = tasks.last
        let task = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            await operation()
        }
        tasks.append(task)
        return task
    }

    func cancel() {
        tasks.forEach { $0.cancel() }
        tasks = []
        waitingTaps = 0
        cancelCropAnalysis()
        turningEnd?.cancel()
        turningEnd = nil
    }

    func cancelCropAnalysis() {
        cropAnalysis?.cancel()
        cropAnalysis = nil
        measured = nil
    }

    enum Plan {
        case recipe(FirstEditCloudRecipe)
        case leftAlone(FirstEditCloudRefusal)
        case needsAnalysis
    }

    func plan(for crop: NormalizedCropRect?, degrees: Double, frameSize: CGSize) -> Plan? {
        guard !clouds.isEmpty else { return nil }
        let clouds = clouds.filter { $0.degrees == degrees }
        guard let first = clouds.first else { return .needsAnalysis }
        // A crop that shows more than the measured picture can add a sky to it.
        if case .leftAlone(let reason) = first.result, (first.crop ?? .full).contains(crop ?? .full) {
            return .leftAlone(reason)
        }
        for entry in [first] + clouds.dropFirst().reversed() {
            switch entry.result {
            case .suggested(var recipe):
                recipe.fade = recipe.fade.converted(from: entry.crop, to: crop, fullFrameSize: frameSize)
                if recipe.fade.isRepresentable { return .recipe(recipe) }
            case .leftAlone(let reason):
                if entry.crop == crop { return .leftAlone(reason) }
            }
        }
        return .needsAnalysis
    }

    /// The clouds of another turn. A small turn hardly moves them, so they stand
    /// in until the new measurement is there and the picture does not flicker.
    func standIn(for crop: NormalizedCropRect?, degrees: Double, frameSize: CGSize) -> FirstEditCloudRecipe? {
        guard let last = clouds.last, last.degrees != degrees, case .suggested(var recipe) = last.result else { return nil }
        recipe.fade = recipe.fade.converted(from: last.crop, to: crop, fullFrameSize: frameSize)
        return recipe.fade.isRepresentable ? recipe : nil
    }
}

private extension NormalizedCropRect {
    func contains(_ other: NormalizedCropRect) -> Bool {
        let tolerance = 1e-6
        return other.x >= x - tolerance && other.y >= y - tolerance
            && other.x + other.width <= x + width + tolerance && other.y + other.height <= y + height + tolerance
    }
}
