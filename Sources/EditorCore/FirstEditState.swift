import CoreGraphics
import Foundation
import RawProcessingCore

/// Lines drawn over the photo to judge a composition. They never change the
/// crop and never reach an export.
public enum FirstEditGuide: String, CaseIterable, Sendable {
    case off, golden, spiral, thirds, centered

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
        /// The tapped place, in shares of the photo without its crop.
        public let x: Double
        public let y: Double
    }

    /// `false` until the first answer about the clouds arrives.
    public internal(set) var isReviewing = false
    public internal(set) var clouds = Clouds.analyzing
    public internal(set) var isCloudsOn: Bool
    /// The photo already has automatic layers: the user chooses to replace or
    /// keep them.
    public let hasEarlierClouds: Bool
    public internal(set) var strength = 100.0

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

    public var shownCrop: NormalizedCropRect? { crop ?? earlierCrop }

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
    public var hasClouds: Bool
    public var strength: Double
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
    /// Cloud answers with the crop they belong to. The first one is for the
    /// crop of the photo; later ones are for crops its fade does not fit.
    var clouds: [(crop: NormalizedCropRect?, result: FirstEditCloudResult)] = []
    private var tasks: [Task<Void, Never>] = []
    var cropAnalysis: Task<Void, Never>?
    /// Taps whose subject is not found yet.
    var waitingTaps = 0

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
        cropAnalysis?.cancel()
        cropAnalysis = nil
    }

    enum Plan {
        case recipe(FirstEditCloudRecipe)
        case leftAlone(FirstEditCloudRefusal)
        case needsAnalysis
    }

    func plan(for crop: NormalizedCropRect?, frameSize: CGSize) -> Plan? {
        guard let first = clouds.first else { return nil }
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
}

private extension NormalizedCropRect {
    func contains(_ other: NormalizedCropRect) -> Bool {
        let tolerance = 1e-6
        return other.x >= x - tolerance && other.y >= y - tolerance
            && other.x + other.width <= x + width + tolerance && other.y + other.height <= y + height + tolerance
    }
}
