import CoreGraphics
import Foundation
import PhotoLibraryCore
import PresetCore
import RawProcessingCore
import XCTest
@testable import EditorCore

/// Draws a 60 x 40 frame, cropped like the request, and records what it drew.
private actor FrameRenderer: PreviewRendering {
    private(set) var recipes: [PhotoAdjustments] = []
    private var isHolding = false
    private var held: [CheckedContinuation<Void, Never>] = []

    var heldCount: Int { held.count }
    func hold() { isHolding = true }
    func release() {
        isHolding = false
        held.forEach { $0.resume() }
        held = []
    }

    func render(_ request: PreviewRequest) async throws -> PreviewImage {
        if isHolding { await withCheckedContinuation { held.append($0) } }
        if !request.usesExistingDecodeOnly { recipes.append(request.adjustments) }
        let crop = request.adjustments.geometry.crop ?? .full
        let context = CGContext(
            data: nil, width: Int((60 * crop.width).rounded()), height: Int((40 * crop.height).rounded()),
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        let image = context.makeImage()!
        return PreviewImage(cgImage: image, pixelSize: CGSize(width: image.width, height: image.height))
    }
}

private actor FakeAnalyzer: FirstEditAnalyzing {
    private(set) var requests: [FirstEditRequest] = []
    private(set) var sceneCount = 0
    private var answers: [Result<FirstEditCloudResult, FirstEditError>]
    private var isHolding = false
    private var held: [CheckedContinuation<Void, Never>] = []
    private var isHoldingSubjects = false
    private(set) var heldSubjects: [CheckedContinuation<Void, Never>] = []

    private(set) var horizonCount = 0
    private let horizon: FirstEditHorizon?

    init(_ answers: [Result<FirstEditCloudResult, FirstEditError>], horizon: FirstEditHorizon? = nil) {
        self.answers = answers
        self.horizon = horizon
    }

    func horizon(for request: FirstEditRequest) async throws -> FirstEditHorizon? {
        horizonCount += 1
        return horizon
    }

    var heldCount: Int { held.count }
    func hold() { isHolding = true }
    func release() {
        isHolding = false
        held.forEach { $0.resume() }
        held = []
    }

    func clouds(for request: FirstEditRequest) async throws -> FirstEditCloudResult {
        requests.append(request)
        let answer = answers.count > 1 ? answers.removeFirst() : answers[0]
        if isHolding { await withCheckedContinuation { held.append($0) } }
        return try answer.get()
    }

    func scene(for request: FirstEditRequest) async throws -> FirstEditScene {
        sceneCount += 1
        let image = CGContext(
            data: nil, width: 60, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!.makeImage()!
        return FirstEditScene(image: image, things: [])
    }

    var heldSubjectCount: Int { heldSubjects.count }
    func holdSubjects() { isHoldingSubjects = true }
    func releaseOneSubject() { heldSubjects.removeFirst().resume() }

    func subject(x: Double, y: Double, in scene: FirstEditScene) async throws -> FirstEditSubject {
        if isHoldingSubjects { await withCheckedContinuation { heldSubjects.append($0) } }
        if x < 0.05 { throw FirstEditError.unavailable }
        let kind = x < 0.5 ? FirstEditSubject.Kind.object : .place
        let centerX = x < 0.5 ? 0.3 : x
        return FirstEditSubject(
            box: .init(minX: centerX - 0.05, minY: y - 0.05, maxX: centerX + 0.05, maxY: y + 0.05), kind: kind
        )
    }
}

private actor Writes {
    private(set) var values: [PhotoAdjustments] = []
    func add(_ value: PhotoAdjustments) { values.append(value) }
}

@MainActor
final class EditorSessionFirstEditTests: XCTestCase {
    private let recipe = FirstEditCloudRecipe(
        highlights: -60, luminanceMin: 0.2, fade: .init(y: 0.4, range: 0.2), exposure: -0.4, contrast: 60,
        saturation: -10
    )
    private var start = PhotoAdjustments(exposure: 0.5)

    // MARK: - Nothing is written before the user agrees

    func testSuggestionsAreOnlyAPreviewAndCancelLeavesNoTrace() async throws {
        let (editor, renderer, analyzer, writes) = try await makeEditor([.success(.suggested(recipe))])
        let requestsBefore = await analyzer.requests.count
        XCTAssertEqual(requestsBefore, 0, "Opening a photo must not start the analysis")

        editor.startFirstEdit()
        XCTAssertEqual(editor.firstEdit?.isReviewing, false)
        try await waitUntil { editor.firstEdit?.clouds == .suggested }
        try await waitUntil { await renderer.recipes.last?.localAdjustments.count == 1 }
        XCTAssertEqual(editor.displayedAdjustments.highlights, -60)
        XCTAssertEqual(editor.displayedAdjustments.localAdjustments.map(\.kind), [.luminanceRange])
        XCTAssertEqual(editor.adjustments, start)
        XCTAssertFalse(editor.canUndo)

        editor.cancelFirstEdit()
        XCTAssertNil(editor.firstEdit)
        XCTAssertEqual(editor.displayedAdjustments, start)
        try await waitUntil { await renderer.recipes.last == self.start }
        XCTAssertEqual(editor.adjustments, start)
        XCTAssertFalse(editor.canUndo)
        XCTAssertEqual(editor.saveState, .unchanged)
        try await Task.sleep(for: .milliseconds(900))
        let written = await writes.values
        XCTAssertEqual(written, [])
    }

    func testApplyIsOneStepThatUndoAndRedoRestoreExactly() async throws {
        let (editor, _, _, writes) = try await makeEditor([.success(.suggested(recipe))])
        try await startAndWait(editor)
        editor.setFirstEditStrength(50)
        editor.tapFirstEditSubject(x: 0.3, y: 0.5)
        try await waitUntil { editor.firstEdit?.recommendations.isEmpty == false }
        let pick = try XCTUnwrap(editor.firstEdit?.recommendations.first)
        editor.chooseFirstEditCrop(.recommended(pick.composition))
        try await waitUntil { editor.canApplyFirstEdit }
        let shown = editor.displayedAdjustments
        editor.applyFirstEdit()

        XCTAssertNil(editor.firstEdit)
        XCTAssertEqual(editor.adjustments, shown)
        XCTAssertEqual(editor.adjustments.highlights, -30)
        XCTAssertEqual(editor.adjustments.localAdjustments.map(\.opacity), [50])
        XCTAssertEqual(editor.adjustments.geometry.crop, pick.rect)
        XCTAssertEqual(editor.adjustments.geometry.cropAspectRatio, pick.ratio.cropAspectRatio)
        XCTAssertEqual(editor.undoCountForTesting, 1)
        XCTAssertEqual(editor.appliedFirstEdit?.composition, pick.composition)
        XCTAssertEqual(editor.appliedFirstEdit?.hasClouds, true)

        await editor.flushPendingEdits()
        let written = await writes.values
        XCTAssertEqual(written.last, shown)
        XCTAssertEqual(try JSONDecoder().decode(PhotoAdjustments.self, from: JSONEncoder().encode(shown)), shown)

        editor.undo()
        XCTAssertEqual(editor.adjustments, start)
        XCTAssertNil(editor.appliedFirstEdit)
        editor.redo()
        XCTAssertEqual(editor.adjustments, shown)
    }

    func testNothingToApplyWithoutCloudsAndCrop() async throws {
        let (editor, _, _, _) = try await makeEditor([.success(.leftAlone(.noClouds))])
        editor.startFirstEdit()
        try await waitUntil { editor.firstEdit?.clouds == .leftAlone(.noClouds) }
        XCTAssertFalse(editor.canApplyFirstEdit)
        editor.applyFirstEdit()
        XCTAssertEqual(editor.adjustments, start)

        // The crop alone can still be applied.
        editor.tapFirstEditSubject(x: 0.3, y: 0.5)
        try await waitUntil { editor.firstEdit?.subjects.count == 1 }
        editor.chooseOwnFirstEditCrop(composition: .centered)
        XCTAssertTrue(editor.canApplyFirstEdit)
        editor.applyFirstEdit()
        XCTAssertNotNil(editor.adjustments.geometry.crop)
        XCTAssertEqual(editor.adjustments.localAdjustments, [])
        XCTAssertEqual(editor.appliedFirstEdit?.hasClouds, false)
    }

    func testAFailedAnalysisSaysSoAndCanBeRepeated() async throws {
        let (editor, _, _, _) = try await makeEditor([.failure(.unavailable), .success(.suggested(recipe))])
        editor.startFirstEdit()
        try await waitUntil { editor.firstEdit?.clouds == .failed }
        XCTAssertFalse(editor.canApplyFirstEdit)
        XCTAssertEqual(editor.adjustments, start)
        editor.retryFirstEditClouds()
        try await waitUntil { editor.firstEdit?.clouds == .suggested }
        XCTAssertTrue(editor.canApplyFirstEdit)
    }

    // MARK: - Late answers

    func testEveryChangeOfTheEditorDropsTheSuggestionsAndTheLateAnswer() async throws {
        let snapshot = EditSnapshot(name: "A", adjustments: PhotoAdjustments(contrast: 20))
        let changes: [(String, (EditorSession) -> Void)] = [
            ("edit", { $0.setAdjustment(.contrast, to: 5) }),
            ("slider", { $0.previewContinuousEdit { $0.contrast = 8 } }),
            ("tool", { $0.setToolMode(.crop) }),
            ("cancel", { $0.cancelFirstEdit() }),
            ("memory", { $0.cancelSkyModelDetectionForMemoryPressure() }),
            ("compare", { $0.setComparisonSnapshot(snapshot) }),
            ("photo", { self.open($0) }),
            ("close", { $0.close() })
        ]
        for (name, change) in changes {
            let (editor, _, analyzer, _) = try await makeEditor([.success(.suggested(recipe))])
            await analyzer.hold()
            editor.startFirstEdit()
            try await waitUntil { await analyzer.heldCount == 1 }
            change(editor)
            let edit = editor.adjustments
            XCTAssertNil(editor.firstEdit, name)
            await analyzer.release()
            try await Task.sleep(for: .milliseconds(40))
            XCTAssertNil(editor.firstEdit, name)
            XCTAssertEqual(editor.adjustments, edit, name)
            XCTAssertFalse(FirstEditCloudLayer.contains(editor.displayedAdjustments.localAdjustments), name)
        }
    }

    func testTheReviewStaysInTheSingleView() async throws {
        let (editor, _, _, _) = try await makeEditor([.success(.suggested(recipe))])
        editor.setCompareMode(.sideBySide)
        XCTAssertEqual(editor.compareMode, .sideBySide)
        try await startAndWait(editor)
        XCTAssertEqual(editor.compareMode, .single)
        editor.setCompareMode(.verticalWipe)
        XCTAssertEqual(editor.compareMode, .single)
        editor.cancelFirstEdit()
        editor.setCompareMode(.verticalWipe)
        XCTAssertEqual(editor.compareMode, .verticalWipe)
    }

    func testUndoDuringReviewDropsTheSuggestions() async throws {
        let (editor, _, _, _) = try await makeEditor([.success(.suggested(recipe))])
        editor.setAdjustment(.contrast, to: 5)
        try await startAndWait(editor)
        editor.undo()
        XCTAssertNil(editor.firstEdit)
        XCTAssertEqual(editor.displayedAdjustments, start)
    }

    func testMemoryWarningKeepsSuggestionsOnScreenButStopsTheTap() async throws {
        let (editor, _, analyzer, _) = try await makeEditor([.success(.suggested(recipe))])
        try await startAndWait(editor)
        editor.tapFirstEditSubject(x: 0.3, y: 0.5)
        editor.interruptFirstEditAnalysis()
        XCTAssertEqual(editor.firstEdit?.isFindingSubject, false)
        XCTAssertEqual(editor.firstEdit?.notice, .subjectFailed)
        XCTAssertEqual(editor.firstEdit?.clouds, .suggested)
        editor.tapFirstEditSubject(x: 0.3, y: 0.5)
        try await waitUntil { editor.firstEdit?.subjects.count == 1 }
        let count = await analyzer.requests.count
        XCTAssertEqual(count, 1)
    }

    // MARK: - Subjects and crops

    func testTapsAddAndRemoveSubjectsInTheShownCrop() async throws {
        let (editor, _, analyzer, _) = try await makeEditor([.success(.leftAlone(.noSky))])
        editor.startFirstEdit()
        try await waitUntil { editor.firstEdit?.isReviewing == true }
        editor.chooseOwnFirstEditCrop(composition: .golden)
        XCTAssertEqual(editor.firstEdit?.notice, .tapSubjectFirst)
        editor.tapFirstEditSubject(x: 0.01, y: 0.5)
        try await waitUntil { editor.firstEdit?.notice == .subjectFailed }
        editor.tapFirstEditSubject(x: 0.28, y: 0.5)
        try await waitUntil { editor.firstEdit?.subjects.count == 1 }

        // The ratio alone uses the golden composition.
        editor.chooseOwnFirstEditCrop(ratio: .init(width: 1, height: 1))
        XCTAssertEqual(editor.firstEdit?.selection?.composition, .golden)
        XCTAssertEqual(editor.firstEdit?.guide, .golden)
        let crop = try XCTUnwrap(editor.firstEdit?.crop)

        // The place of the pin, now in shares of the cropped picture.
        editor.tapFirstEditSubject(x: (0.28 - crop.x) / crop.width, y: (0.5 - crop.y) / crop.height)
        XCTAssertEqual(editor.firstEdit?.subjects.count, 0)
        XCTAssertNil(editor.firstEdit?.crop)

        // Another tap on the same object, away from the pin, removes it too.
        editor.tapFirstEditSubject(x: 0.28, y: 0.5)
        editor.tapFirstEditSubject(x: 0.38, y: 0.5)
        try await waitUntil { editor.firstEdit?.isFindingSubject == false }
        try await waitUntil { editor.firstEdit?.subjects.isEmpty == true }
        let scenes = await analyzer.sceneCount
        XCTAssertEqual(scenes, 1)
    }

    func testSubjectsTooFarApartGiveNoRecommendation() async throws {
        let (editor, _, _, _) = try await makeEditor([.success(.leftAlone(.noSky))])
        editor.startFirstEdit()
        try await waitUntil { editor.firstEdit?.isReviewing == true }
        for (x, y) in [(0.93, 0.06), (0.3, 0.94)] { editor.tapFirstEditSubject(x: x, y: y) }
        try await waitUntil { editor.firstEdit?.subjects.count == 2 }
        editor.tapFirstEditSubject(x: 0.52, y: 0.5)
        try await waitUntil { editor.firstEdit?.subjects.count == 3 }
        XCTAssertEqual(editor.firstEdit?.recommendations, [])
        editor.chooseOwnFirstEditCrop(composition: .space, ratio: .init(width: 2, height: 3))
        XCTAssertEqual(editor.firstEdit?.notice, .choiceImpossible)
        XCTAssertEqual(editor.firstEdit?.choice, FirstEditState.Choice.none)
        XCTAssertNil(editor.firstEdit?.crop)
    }

    func testApplyWaitsForEveryTap() async throws {
        let (editor, _, analyzer, _) = try await makeEditor([.success(.suggested(recipe))])
        try await startAndWait(editor)
        await analyzer.holdSubjects()
        editor.tapFirstEditSubject(x: 0.3, y: 0.5)
        editor.tapFirstEditSubject(x: 0.8, y: 0.5)
        try await waitUntil { await analyzer.heldSubjectCount == 1 }
        await analyzer.releaseOneSubject()
        try await waitUntil { await analyzer.heldSubjectCount == 1 && editor.firstEdit?.subjects.count == 1 }
        XCTAssertEqual(editor.firstEdit?.isFindingSubject, true)
        XCTAssertFalse(editor.canApplyFirstEdit)
        await analyzer.releaseOneSubject()
        try await waitUntil { editor.firstEdit?.subjects.count == 2 }
        XCTAssertEqual(editor.firstEdit?.isFindingSubject, false)
        XCTAssertTrue(editor.canApplyFirstEdit)
    }

    func testDraggingMovesTheCropAndStaysInsideThePhoto() async throws {
        let (editor, _, _, _) = try await makeEditor([.success(.leftAlone(.noSky))])
        editor.startFirstEdit()
        try await waitUntil { editor.firstEdit?.isReviewing == true }
        editor.tapFirstEditSubject(x: 0.3, y: 0.5)
        try await waitUntil { editor.firstEdit?.subjects.count == 1 }
        editor.chooseOwnFirstEditCrop(composition: .golden, ratio: .init(width: 1, height: 1))
        let first = try XCTUnwrap(editor.firstEdit?.crop)
        editor.moveFirstEditCrop(from: first, x: -0.1, y: 0)
        XCTAssertEqual(try XCTUnwrap(editor.firstEdit?.crop?.x), first.x + 0.1 * first.width, accuracy: 1e-9)
        XCTAssertEqual(editor.firstEdit?.isCropMoved, true)
        editor.moveFirstEditCrop(from: first, x: -9, y: -9)
        let moved = try XCTUnwrap(editor.firstEdit?.crop)
        XCTAssertEqual(moved.x + moved.width, 1, accuracy: 1e-9)
        XCTAssertEqual(moved.width, first.width, accuracy: 1e-9)
        XCTAssertEqual(editor.adjustments, start)
    }

    // MARK: - Level

    private let tilted = FirstEditHorizon(degrees: -2.2, y: 0.4)

    func testATiltedHorizonIsLevelledBeforeTheCloudsAreMeasured() async throws {
        let (editor, _, analyzer, _) = try await makeEditor([.success(.suggested(recipe))], horizon: tilted)
        try await startAndWait(editor)
        let state = try XCTUnwrap(editor.firstEdit)
        XCTAssertEqual(state.level, .suggested)
        XCTAssertTrue(state.isLevelOn)
        XCTAssertEqual(state.turn.degrees, 2.2)
        XCTAssertEqual(state.guide, .horizon)
        let shown = editor.displayedAdjustments
        XCTAssertEqual(shown.geometry.straightenDegrees, 2.2)
        XCTAssertEqual(shown.geometry.crop, state.turn.wholeCrop)
        XCTAssertEqual(shown.geometry.cropAspectRatio, .original)
        let requests = await analyzer.requests
        XCTAssertEqual(requests.map(\.adjustments.geometry), [shown.geometry])
        XCTAssertEqual(editor.adjustments, start, "nothing is written yet")

        editor.applyFirstEdit()
        XCTAssertEqual(editor.adjustments, shown)
        XCTAssertEqual(editor.appliedFirstEdit?.degrees, 2.2)
        XCTAssertEqual(editor.undoCountForTesting, 1)
        editor.undo()
        XCTAssertEqual(editor.adjustments, start)
    }

    func testALevelOrUnclearPhotoGivesTheSameResultAsWithoutLevelling() async throws {
        for horizon in [nil, FirstEditHorizon(degrees: 0.2, y: 0.4)] {
            let (editor, _, analyzer, _) = try await makeEditor([.success(.suggested(recipe))], horizon: horizon)
            try await startAndWait(editor)
            XCTAssertEqual(editor.firstEdit?.level, horizon == nil ? .unclear : .alreadyLevel)
            XCTAssertEqual(editor.firstEdit?.guide, .golden)
            XCTAssertEqual(editor.firstEdit?.isLevelOn, false)
            XCTAssertNil(editor.firstEdit?.shownCrop)
            XCTAssertEqual(editor.displayedAdjustments.geometry, start.geometry)
            let requests = await analyzer.requests
            XCTAssertEqual(requests.map(\.adjustments), [start])
            editor.setFirstEditLevel(true)
            XCTAssertEqual(editor.firstEdit?.isLevelOn, false, "there is no angle to switch on")
        }
    }

    func testAPhotoWithItsOwnFramingOrMasksKeepsItsAngle() async throws {
        var cropped = start, turned = start, masked = start, brushed = start, perspective = start
        cropped.geometry.crop = NormalizedCropRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
        turned.geometry.straightenDegrees = 1
        masked.localAdjustments = [LocalAdjustment(kind: .radialGradient, name: "Mine")]
        brushed.brushMasks = [BrushMask(name: "Mine")]
        perspective.geometry.perspectiveVertical = 10
        for own in [cropped, turned, masked, brushed, perspective] {
            start = own
            let (editor, _, analyzer, _) = try await makeEditor([.success(.leftAlone(.noSky))], horizon: tilted)
            editor.startFirstEdit()
            try await waitUntil { editor.firstEdit?.isReviewing == true }
            XCTAssertEqual(editor.firstEdit?.level, .keptOwn)
            editor.setFirstEditAngle(3)
            editor.setFirstEditLevel(true)
            editor.resetFirstEditAngle()
            XCTAssertEqual(editor.displayedAdjustments, own)
            let count = await analyzer.horizonCount
            XCTAssertEqual(count, 0)
        }
    }

    func testANewAngleMeasuresTheCloudsAgainAndKeepsThemOnScreen() async throws {
        var second = recipe
        second.exposure = -0.7
        let (editor, _, analyzer, _) = try await makeEditor(
            [.success(.suggested(recipe)), .success(.suggested(second))], horizon: tilted
        )
        try await startAndWait(editor)
        for degrees in [2.6, 3.4, 4.04] { editor.setFirstEditAngle(degrees) }
        XCTAssertEqual(editor.firstEdit?.turn.degrees, 4)
        XCTAssertEqual(editor.firstEdit?.isTurning, true)
        XCTAssertEqual(editor.firstEdit?.clouds, .analyzing)
        XCTAssertFalse(editor.canApplyFirstEdit)
        XCTAssertFalse(editor.displayedAdjustments.localAdjustments.isEmpty, "the clouds must not flicker")
        try await waitUntil { editor.firstEdit?.clouds == .suggested }
        XCTAssertEqual(editor.displayedAdjustments.geometry.straightenDegrees, 4)
        var requests = await analyzer.requests
        XCTAssertEqual(requests.map(\.adjustments.geometry.straightenDegrees), [2.2, 4], "a drag measures once")
        XCTAssertEqual(editor.displayedAdjustments.localAdjustments.first?.adjustments.exposure, -0.7, "the new clouds")
        try await waitUntil { editor.firstEdit?.isTurning == false }

        // Both angles are known now, so a return needs no new measurement.
        editor.resetFirstEditAngle()
        XCTAssertEqual(editor.firstEdit?.turn.degrees, 2.2)
        XCTAssertEqual(editor.firstEdit?.clouds, .suggested)
        try await Task.sleep(for: .milliseconds(500))
        requests = await analyzer.requests
        XCTAssertEqual(requests.count, 2)
        editor.setFirstEditAngle(99)
        XCTAssertEqual(editor.firstEdit?.turn.degrees, 10)
    }

    func testAFailedMeasurementAfterANewAngleShowsNoBorrowedClouds() async throws {
        let (editor, _, _, _) = try await makeEditor(
            [.success(.suggested(recipe)), .failure(.unavailable)], horizon: tilted
        )
        try await startAndWait(editor)
        editor.setFirstEditAngle(4)
        try await waitUntil { editor.firstEdit?.clouds == .failed }
        XCTAssertTrue(editor.displayedAdjustments.localAdjustments.isEmpty)
        XCTAssertEqual(editor.displayedAdjustments.geometry.straightenDegrees, 4)
    }

    func testSwitchingTheTurnOffAndOnKeepsTheAngle() async throws {
        let (editor, _, _, _) = try await makeEditor([.success(.leftAlone(.noSky))], horizon: tilted)
        editor.startFirstEdit()
        try await waitUntil { editor.firstEdit?.isReviewing == true }
        editor.setFirstEditAngle(-3)
        editor.setFirstEditLevel(false)
        XCTAssertEqual(editor.displayedAdjustments, start)
        XCTAssertFalse(editor.canApplyFirstEdit)
        editor.setFirstEditLevel(true)
        XCTAssertEqual(editor.displayedAdjustments.geometry.straightenDegrees, -3)
        editor.setFirstEditAngle(0)
        XCTAssertEqual(editor.firstEdit?.isLevelOn, false)
        editor.setFirstEditLevel(true)
        XCTAssertEqual(editor.firstEdit?.turn.degrees, 2.2)
    }

    func testTapsMarkersAndCropsFollowTheTurnedPicture() async throws {
        let (editor, _, analyzer, _) = try await makeEditor([.success(.leftAlone(.noSky))], horizon: tilted)
        editor.startFirstEdit()
        try await waitUntil { editor.firstEdit?.isReviewing == true }
        editor.setFirstEditAngle(8)
        let place = try XCTUnwrap(editor.firstEdit?.shownPlace(x: 0.3, y: 0.3))
        let whole = try XCTUnwrap(editor.firstEdit?.turn.turned(x: 0.3, y: 0.3))
        XCTAssertGreaterThan(whole.x, 0.31, "clockwise moves the upper left to the right")
        XCTAssertLessThan(whole.y, 0.29, "and up")
        XCTAssertGreaterThan(abs(place.x - 0.3) + abs(place.y - 0.3), 0.02)
        editor.tapFirstEditSubject(x: place.x, y: place.y)
        try await waitUntil { editor.firstEdit?.subjects.count == 1 }
        let found = try XCTUnwrap(editor.firstEdit?.subjects.first)
        XCTAssertEqual(found.x, 0.3, accuracy: 1e-6)
        XCTAssertEqual(found.y, 0.3, accuracy: 1e-6)

        editor.chooseOwnFirstEditCrop(composition: .golden, ratio: .init(width: 1, height: 1))
        let crop = try XCTUnwrap(editor.firstEdit?.crop), turn = try XCTUnwrap(editor.firstEdit?.turn)
        XCTAssertTrue(turn.holds(crop))
        XCTAssertEqual(editor.firstEdit?.guide, .golden)
        editor.moveFirstEditCrop(from: crop, x: 9, y: 9)
        let moved = try XCTUnwrap(editor.firstEdit?.crop)
        XCTAssertNotEqual(moved, crop)
        XCTAssertTrue(turn.holds(moved))
        XCTAssertNotNil(editor.firstEditThumbnail(of: moved))

        // A new angle keeps the subject and gives it a crop that fits again.
        editor.setFirstEditAngle(-8)
        XCTAssertEqual(editor.firstEdit?.subjects.count, 1)
        XCTAssertEqual(editor.firstEdit?.crop.map { editor.firstEdit?.turn.holds($0) == true }, true)
        editor.chooseFirstEditCrop(.none)
        XCTAssertEqual(editor.firstEdit?.guide, .horizon)
        XCTAssertEqual(editor.displayedAdjustments.geometry.crop, editor.firstEdit?.turn.wholeCrop)

        // The marker takes the subject off again.
        let marker = try XCTUnwrap(editor.firstEdit?.shownPlace(x: found.x, y: found.y))
        editor.tapFirstEditSubject(x: marker.x, y: marker.y)
        XCTAssertEqual(editor.firstEdit?.subjects.count, 0)
        let scenes = await analyzer.sceneCount
        XCTAssertEqual(scenes, 1)
    }

    func testKeptCloudsFollowTheCropOfALevelledPhoto() async throws {
        start.localAdjustments = recipe.layers()
        let (editor, _, _, _) = try await makeEditor([.success(.suggested(recipe))], horizon: tilted)
        try await startAndWait(editor)
        XCTAssertEqual(editor.firstEdit?.isCloudsOn, false)
        XCTAssertEqual(editor.firstEdit?.isLevelOn, true)
        let whole = try XCTUnwrap(editor.firstEdit?.turn.wholeCrop)
        editor.applyFirstEdit()
        let kept = try XCTUnwrap(editor.adjustments.localAdjustments.first)
        XCTAssertTrue(kept.isEnabled)
        let fade = try XCTUnwrap(FirstEditCloudLayer.fade(of: kept))
        XCTAssertEqual(fade.y, (recipe.fade.y - whole.y) / whole.height, accuracy: 0.001)
        XCTAssertFalse(editor.needsNewCloudsForAngle, "the user just chose to keep these clouds")
        editor.undo()
        XCTAssertEqual(editor.adjustments, start)
        XCTAssertFalse(editor.needsNewCloudsForAngle)
        editor.redo()
        XCTAssertFalse(editor.needsNewCloudsForAngle)
        editor.updateAdjustments { $0.geometry.straightenDegrees = 5 }
        XCTAssertTrue(editor.needsNewCloudsForAngle)
    }

    func testAnInterruptionDuringAnAngleDragTakesTheFineLinesOff() async throws {
        let (editor, _, _, _) = try await makeEditor([.success(.suggested(recipe))], horizon: tilted)
        try await startAndWait(editor)
        editor.setFirstEditAngle(3)
        XCTAssertEqual(editor.firstEdit?.isTurning, true)
        editor.interruptFirstEditAnalysis()
        XCTAssertEqual(editor.firstEdit?.isTurning, false)
        XCTAssertEqual(editor.firstEdit?.turn.degrees, 3)
    }

    /// Clouds measured in a tight crop say nothing about the rest of the photo.
    func testANewAngleInATightCropMeasuresTheWholeLevelledPhoto() async throws {
        var second = recipe
        second.exposure = -0.9
        let (editor, _, analyzer, _) = try await makeEditor(
            [.success(.suggested(recipe)), .success(.suggested(second))], horizon: tilted
        )
        try await startAndWait(editor)
        editor.tapFirstEditSubject(x: 0.5, y: 0.4)
        try await waitUntil { editor.firstEdit?.subjects.count == 1 }
        editor.chooseOwnFirstEditCrop(composition: .centered, ratio: .init(width: 1, height: 1))
        XCTAssertNotNil(editor.firstEdit?.crop)
        editor.setFirstEditAngle(4)
        XCTAssertNotNil(editor.firstEdit?.crop)
        try await waitUntil { editor.firstEdit?.clouds == .suggested }
        XCTAssertEqual(editor.displayedAdjustments.localAdjustments.first?.adjustments.exposure, -0.9)

        editor.chooseFirstEditCrop(.none)
        XCTAssertEqual(editor.firstEdit?.clouds, .suggested)
        let requests = await analyzer.requests
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests.last?.adjustments.geometry.crop, editor.firstEdit?.turn.wholeCrop)
    }

    /// The measurement of a new angle covers every crop, so a drag need not wait for it again.
    func testACropDuringTheMeasurementOfANewAngleDoesNotRestartIt() async throws {
        let (editor, _, analyzer, _) = try await makeEditor([.success(.suggested(recipe))], horizon: tilted)
        try await startAndWait(editor)
        editor.tapFirstEditSubject(x: 0.5, y: 0.5)
        try await waitUntil { editor.firstEdit?.subjects.count == 1 }
        await analyzer.hold()
        editor.setFirstEditAngle(4)
        for _ in 0..<100 where await analyzer.heldCount == 0 { try await Task.sleep(for: .milliseconds(20)) }
        editor.chooseOwnFirstEditCrop(composition: .centered, ratio: .init(width: 1, height: 1))
        editor.moveFirstEditCrop(from: try XCTUnwrap(editor.firstEdit?.crop), x: 0.05, y: 0)
        XCTAssertEqual(editor.firstEdit?.clouds, .analyzing)
        try await Task.sleep(for: .milliseconds(500))
        await analyzer.release()
        try await waitUntil { editor.firstEdit?.clouds == .suggested }
        let requests = await analyzer.requests
        XCTAssertEqual(requests.count, 2)
    }

    func testResettingAnUnchangedAngleKeepsTheDraggedCrop() async throws {
        let (editor, _, _, _) = try await makeEditor([.success(.leftAlone(.noSky))], horizon: tilted)
        editor.startFirstEdit()
        try await waitUntil { editor.firstEdit?.isReviewing == true }
        editor.tapFirstEditSubject(x: 0.5, y: 0.5)
        try await waitUntil { editor.firstEdit?.subjects.count == 1 }
        editor.chooseOwnFirstEditCrop(composition: .centered, ratio: .init(width: 1, height: 1))
        let start = try XCTUnwrap(editor.firstEdit?.crop)
        editor.moveFirstEditCrop(from: start, x: 0.05, y: 0.02)
        let dragged = editor.firstEdit?.crop
        XCTAssertNotEqual(dragged, start)
        editor.resetFirstEditAngle()
        XCTAssertEqual(editor.firstEdit?.crop, dragged)
        XCTAssertEqual(editor.firstEdit?.isCropMoved, true)
    }

    /// The switch must not jump on while a photo without clouds is measured again.
    func testRefusedCloudsStayRefusedWhileANewAngleIsMeasured() async throws {
        let (editor, _, _, _) = try await makeEditor(
            [.success(.leftAlone(.noSky)), .success(.leftAlone(.noSky))], horizon: tilted
        )
        editor.startFirstEdit()
        try await waitUntil { editor.firstEdit?.clouds == .leftAlone(.noSky) }
        XCTAssertEqual(editor.firstEdit?.canUseClouds, false)
        editor.setFirstEditAngle(4)
        XCTAssertEqual(editor.firstEdit?.clouds, .analyzing)
        XCTAssertEqual(editor.firstEdit?.canUseClouds, false)
        editor.setFirstEditAngle(5)
        XCTAssertEqual(editor.firstEdit?.canUseClouds, false)
        try await waitUntil { editor.firstEdit?.clouds == .leftAlone(.noSky) }
    }

    /// A failure is no sign of clouds: the switch must not jump on for a retry.
    func testRefusedCloudsStayRefusedAfterAFailure() async throws {
        let (editor, _, analyzer, _) = try await makeEditor(
            [.success(.leftAlone(.noSky)), .failure(.unavailable), .success(.leftAlone(.noSky))], horizon: tilted
        )
        editor.startFirstEdit()
        try await waitUntil { editor.firstEdit?.clouds == .leftAlone(.noSky) }
        editor.setFirstEditAngle(4)
        try await waitUntil { editor.firstEdit?.clouds == .failed }
        await analyzer.hold()
        editor.retryFirstEditClouds()
        XCTAssertEqual(editor.firstEdit?.clouds, .analyzing)
        XCTAssertEqual(editor.firstEdit?.canUseClouds, false)
        await analyzer.release()
        try await waitUntil { editor.firstEdit?.clouds == .leftAlone(.noSky) }
    }

    func testARetryInATightCropMeasuresTheWholeLevelledPhoto() async throws {
        let (editor, _, analyzer, _) = try await makeEditor(
            [.failure(.unavailable), .success(.suggested(recipe))], horizon: tilted
        )
        editor.startFirstEdit()
        try await waitUntil { editor.firstEdit?.clouds == .failed }
        editor.tapFirstEditSubject(x: 0.5, y: 0.5)
        try await waitUntil { editor.firstEdit?.subjects.count == 1 }
        editor.chooseOwnFirstEditCrop(composition: .centered, ratio: .init(width: 1, height: 1))
        XCTAssertNotNil(editor.firstEdit?.crop)
        editor.retryFirstEditClouds()
        XCTAssertEqual(editor.firstEdit?.canUseClouds, false)
        try await waitUntil { editor.firstEdit?.clouds == .suggested }
        let requests = await analyzer.requests
        XCTAssertEqual(requests.last?.adjustments.geometry.crop, editor.firstEdit?.turn.wholeCrop)
        XCTAssertNotNil(editor.firstEdit?.crop)
    }

    func testCancellingWhileANewAngleIsMeasuredWritesNothing() async throws {
        let (editor, _, _, _) = try await makeEditor(
            [.success(.suggested(recipe)), .success(.suggested(recipe))], horizon: tilted
        )
        try await startAndWait(editor)
        editor.setFirstEditAngle(4)
        editor.cancelFirstEdit()
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertNil(editor.firstEdit)
        XCTAssertEqual(editor.displayedAdjustments, start)
        XCTAssertEqual(editor.adjustments, start)
        XCTAssertEqual(editor.undoCountForTesting, 0)
    }

    func testOnlyASuggestedAngleCanBeRestored() async throws {
        for (horizon, isSuggested) in [(tilted, true), (nil, false)] {
            let (editor, _, _, _) = try await makeEditor([.success(.suggested(recipe))], horizon: horizon)
            try await startAndWait(editor)
            XCTAssertEqual(editor.firstEdit?.canReturnToSuggestedAngle, false)
            editor.setFirstEditAngle(4)
            XCTAssertEqual(editor.firstEdit?.canReturnToSuggestedAngle, isSuggested)
        }
    }

    func testKeptCloudsBeyondTheCropOfALevelledPhotoAreMeasuredAgain() async throws {
        start.localAdjustments = recipe.layers()
        let next = FirstEditCloudRecipe(
            highlights: nil, luminanceMin: 0.3, fade: .init(y: 0.5, range: 0.1), exposure: -0.2, contrast: 100, saturation: 0
        )
        let (editor, _, _, _) = try await makeEditor([.success(.suggested(next))], horizon: tilted)
        try await startAndWait(editor)
        editor.tapFirstEditSubject(x: 0.7, y: 0.72)
        try await waitUntil { editor.firstEdit?.subjects.count == 1 }
        editor.chooseOwnFirstEditCrop(composition: .centered, ratio: .init(width: 3, height: 2))
        XCTAssertGreaterThan(try XCTUnwrap(editor.firstEdit?.crop?.y), 0.4)
        try await waitUntil { editor.canApplyFirstEdit }
        editor.applyFirstEdit()
        XCTAssertEqual(editor.adjustments.localAdjustments.map(\.isEnabled), [false])
        try await waitUntil { editor.adjustments.localAdjustments == next.layers() }
        XCTAssertEqual(editor.adjustments.geometry.straightenDegrees, 2.2)
        XCTAssertEqual(editor.undoCountForTesting, 1)
    }

    // MARK: - A second run

    func testEarlierCloudsAreKeptUntilTheUserReplacesThem() async throws {
        var mine = LocalAdjustment(kind: .linearGradient, name: "Mine")
        mine.adjustments.exposure = 1
        start.localAdjustments = recipe.layers() + [mine]
        let next = FirstEditCloudRecipe(
            highlights: nil, luminanceMin: 0.3, fade: .init(y: 0.5, range: 0.1), exposure: -0.2, contrast: 100,
            saturation: 0, secondExposure: -0.1, secondContrast: 20
        )
        let (editor, _, analyzer, _) = try await makeEditor([.success(.suggested(next))])
        try await startAndWait(editor)
        let analyzed = await analyzer.requests[0].adjustments.localAdjustments
        XCTAssertEqual(analyzed, [mine], "The analysis must not build on the earlier clouds")
        XCTAssertEqual(editor.firstEdit?.isCloudsOn, false)
        XCTAssertFalse(editor.canApplyFirstEdit)

        editor.setFirstEditClouds(true)
        editor.applyFirstEdit()
        XCTAssertEqual(editor.adjustments.localAdjustments, next.layers() + [mine])
        editor.undo()
        XCTAssertEqual(editor.adjustments, start)
    }

    func testKeptCloudsThatDoNotFitTheSuggestedCropAreMeasuredAgain() async throws {
        start.localAdjustments = recipe.layers()
        let next = FirstEditCloudRecipe(
            highlights: nil, luminanceMin: 0.3, fade: .init(y: 0.5, range: 0.1), exposure: -0.2, contrast: 100, saturation: 0
        )
        let (editor, _, _, _) = try await makeEditor([.success(.suggested(next))])
        try await startAndWait(editor)
        editor.tapFirstEditSubject(x: 0.7, y: 0.72)
        try await waitUntil { editor.firstEdit?.subjects.count == 1 }
        editor.chooseOwnFirstEditCrop(composition: .centered, ratio: .init(width: 3, height: 2))
        XCTAssertGreaterThan(try XCTUnwrap(editor.firstEdit?.crop?.y), 0.4)
        editor.applyFirstEdit()
        XCTAssertEqual(editor.appliedFirstEdit?.hasClouds, false)
        XCTAssertEqual(editor.adjustments.localAdjustments.map(\.isEnabled), [false])
        try await waitUntil { editor.adjustments.localAdjustments == next.layers() }
        XCTAssertEqual(editor.undoCountForTesting, 1)
        editor.undo()
        XCTAssertEqual(editor.adjustments, start)
    }

    // MARK: - Crop conversion

    func testACropMovesOnlyTheAutomaticLayersInTheSameStep() async throws {
        var mine = LocalAdjustment(kind: .linearGradient, name: "Mine")
        mine.adjustments.exposure = 1
        start.localAdjustments = recipe.layers() + [mine]
        let (editor, _, _, _) = try await makeEditor([.success(.suggested(recipe))])
        let crop = NormalizedCropRect(x: 0.1, y: 0.2, width: 0.5, height: 0.6)
        editor.updateAdjustments { $0.geometry.crop = crop }

        let expected = recipe.fade.converted(from: nil, to: crop, fullFrameSize: CGSize(width: 60, height: 40))
        let fade = try XCTUnwrap(FirstEditCloudLayer.fade(of: editor.adjustments.localAdjustments[0]))
        XCTAssertEqual(fade.y, expected.y, accuracy: 1e-9)
        XCTAssertEqual(fade.range, expected.range, accuracy: 1e-9)
        XCTAssertEqual(editor.adjustments.localAdjustments[1], mine)
        XCTAssertEqual(editor.undoCountForTesting, 1)

        // The crop tool shows the whole photo, so the fade is where it was.
        editor.setToolMode(.crop)
        XCTAssertNil(editor.displayedAdjustments.geometry.crop)
        XCTAssertEqual(editor.displayedAdjustments.localAdjustments, start.localAdjustments)
        editor.setToolMode(.adjust)

        editor.updateAdjustments { $0.geometry.crop = nil }
        XCTAssertEqual(editor.adjustments, start)
        editor.undo()
        editor.undo()
        XCTAssertEqual(editor.adjustments, start)
    }

    func testAPastedCropAlsoMovesTheAutomaticLayers() async throws {
        start.localAdjustments = recipe.layers()
        let (editor, _, _, _) = try await makeEditor([.success(.suggested(recipe))])
        let crop = NormalizedCropRect(x: 0, y: 0.1, width: 0.8, height: 0.8)
        editor.pasteAdjustments(patch: AdjustmentPatch(), geometry: GeometryAdjustments(crop: crop), localAdjustments: nil)
        XCTAssertEqual(
            try XCTUnwrap(FirstEditCloudLayer.fade(of: editor.adjustments.localAdjustments[0])).y,
            (0.4 - 0.1) / 0.8, accuracy: 1e-9
        )
    }

    func testADragThatLeavesTheFadeAndReturnsRestoresIt() async throws {
        start.localAdjustments = recipe.layers()
        let (editor, _, analyzer, _) = try await makeEditor([.success(.suggested(recipe))])
        let inside = NormalizedCropRect(x: 0, y: 0.3, width: 0.7, height: 0.7)
        editor.updateCanvasDrag(isFirstTick: true) { $0.geometry.crop = inside }
        let wanted = editor.adjustments
        editor.updateCanvasDrag(isFirstTick: false) { $0.geometry.crop = .init(x: 0, y: 0.6, width: 0.4, height: 0.4) }
        XCTAssertEqual(editor.adjustments.localAdjustments.map(\.isEnabled), [false])
        editor.updateCanvasDrag(isFirstTick: false) { $0.geometry.crop = inside }
        let fade = try XCTUnwrap(FirstEditCloudLayer.fade(of: editor.adjustments.localAdjustments[0]))
        XCTAssertEqual(fade.y, try XCTUnwrap(FirstEditCloudLayer.fade(of: wanted.localAdjustments[0])).y, accuracy: 1e-9)
        XCTAssertEqual(editor.adjustments.localAdjustments.map(\.isEnabled), [true])
        XCTAssertEqual(editor.undoCountForTesting, 1)
        try await Task.sleep(for: .milliseconds(450))
        let count = await analyzer.requests.count
        XCTAssertEqual(count, 0, "The drag returned, so nothing has to be measured again")
    }

    func testACropBeyondTheFadeMeasuresTheCloudsAgainInTheSameStep() async throws {
        start.localAdjustments = recipe.layers(strength: 40)
        let next = FirstEditCloudRecipe(
            highlights: nil, luminanceMin: 0.3, fade: .init(y: 0.5, range: 0.1), exposure: -0.2, contrast: 100, saturation: 0
        )
        let (editor, _, analyzer, _) = try await makeEditor([.success(.suggested(next))])
        let crop = NormalizedCropRect(x: 0, y: 0.6, width: 0.4, height: 0.4)
        editor.updateAdjustments { $0.geometry.crop = crop }
        try await waitUntil { editor.adjustments.localAdjustments == next.layers(strength: 40) }
        let request = await analyzer.requests[0]
        XCTAssertEqual(request.adjustments.geometry.crop, crop)
        XCTAssertEqual(editor.undoCountForTesting, 1)
        editor.undo()
        XCTAssertEqual(editor.adjustments, start)
    }

    func testARefusalAfterACropRemovesTheLayersAndTellsTheUser() async throws {
        start.localAdjustments = recipe.layers()
        let (editor, _, _, _) = try await makeEditor([.success(.leftAlone(.noSky))])
        editor.updateAdjustments { $0.geometry.crop = .init(x: 0, y: 0.6, width: 0.4, height: 0.4) }
        try await waitUntil { editor.adjustments.localAdjustments.isEmpty }
        XCTAssertNotNil(editor.alert)
        XCTAssertEqual(editor.undoCountForTesting, 1)
    }

    func testASuggestedCropBeyondTheFadeUsesANewMeasurement() async throws {
        let high = FirstEditCloudRecipe(
            highlights: nil, luminanceMin: 0.2, fade: .init(y: 0.05, range: 0.05), exposure: -0.4, contrast: 60, saturation: 0
        )
        let (editor, _, analyzer, _) = try await makeEditor([.success(.suggested(high)), .success(.leftAlone(.noSky))])
        try await startAndWait(editor)
        editor.tapFirstEditSubject(x: 0.8, y: 0.7)
        try await waitUntil { editor.firstEdit?.subjects.count == 1 }
        editor.chooseOwnFirstEditCrop(composition: .centered, ratio: .init(width: 1, height: 1))
        XCTAssertGreaterThan(try XCTUnwrap(editor.firstEdit?.crop?.y), 0.05)
        XCTAssertEqual(editor.firstEdit?.clouds, .analyzing)
        XCTAssertFalse(editor.canApplyFirstEdit)
        try await waitUntil { editor.firstEdit?.clouds == .leftAlone(.noSky) }
        XCTAssertEqual(editor.displayedAdjustments.localAdjustments, [])
        // Back to the whole photo: the first answer is still valid.
        editor.chooseFirstEditCrop(.none)
        XCTAssertEqual(editor.firstEdit?.clouds, .suggested)
        XCTAssertEqual(editor.displayedAdjustments.localAdjustments, high.layers())
        let count = await analyzer.requests.count
        XCTAssertEqual(count, 2)
    }

    func testTurningCloudsOffDuringANewMeasurementEndsTheWait() async throws {
        let high = FirstEditCloudRecipe(
            highlights: nil, luminanceMin: 0.2, fade: .init(y: 0.05, range: 0.05), exposure: -0.4, contrast: 60, saturation: 0
        )
        let (editor, _, analyzer, _) = try await makeEditor([.success(.suggested(high)), .success(.suggested(recipe))])
        try await startAndWait(editor)
        editor.tapFirstEditSubject(x: 0.8, y: 0.7)
        try await waitUntil { editor.firstEdit?.subjects.count == 1 }
        editor.chooseOwnFirstEditCrop(composition: .centered, ratio: .init(width: 1, height: 1))
        XCTAssertEqual(editor.firstEdit?.clouds, .analyzing)
        editor.setFirstEditClouds(false)
        XCTAssertEqual(editor.firstEdit?.clouds, .notMeasured)
        XCTAssertTrue(editor.canApplyFirstEdit)
        editor.setFirstEditClouds(true)
        XCTAssertEqual(editor.firstEdit?.clouds, .analyzing)
        try await waitUntil { editor.firstEdit?.clouds == .suggested }
        let count = await analyzer.requests.count
        XCTAssertEqual(count, 2)
    }

    func testASuggestedCropThatShowsMoreThanTheOldCropIsMeasured() async throws {
        start.geometry.crop = .init(x: 0.5, y: 0.6, width: 0.4, height: 0.4)
        let (editor, _, analyzer, _) = try await makeEditor([.success(.leftAlone(.noSky)), .success(.suggested(recipe))])
        editor.startFirstEdit()
        try await waitUntil { editor.firstEdit?.clouds == .leftAlone(.noSky) }
        editor.tapFirstEditSubject(x: 0.5, y: 0.2)
        try await waitUntil { editor.firstEdit?.subjects.count == 1 }
        editor.chooseOwnFirstEditCrop(composition: .centered, ratio: .init(width: 1, height: 1))
        XCTAssertLessThan(try XCTUnwrap(editor.firstEdit?.crop?.y), 0.5)
        try await waitUntil { editor.firstEdit?.clouds == .suggested }
        XCTAssertTrue(FirstEditCloudLayer.contains(editor.displayedAdjustments.localAdjustments))
        editor.chooseFirstEditCrop(.none)
        XCTAssertEqual(editor.firstEdit?.clouds, .leftAlone(.noSky))
        let count = await analyzer.requests.count
        XCTAssertEqual(count, 2)
    }

    func testCancelRestoresThePictureWhileAPreviewIsStillRendering() async throws {
        let (editor, renderer, _, _) = try await makeEditor([.success(.suggested(recipe))])
        try await startAndWait(editor)
        try await waitUntil { editor.displayedFrameContext?.recipe.localAdjustments.count == 1 }
        try await waitUntil { !editor.renderState.isRendering }
        await renderer.hold()
        editor.setFirstEditClouds(false)
        try await waitUntil { await renderer.heldCount == 1 }
        editor.cancelFirstEdit()
        await renderer.release()
        try await waitUntil { editor.displayedFrameContext?.recipe == self.start }
    }

    func testAFailedMeasurementAfterACropKeepsTheLayersOffAndSaysSo() async throws {
        start.localAdjustments = recipe.layers()
        let (editor, _, _, _) = try await makeEditor([.failure(.unavailable)])
        editor.updateAdjustments { $0.geometry.crop = .init(x: 0, y: 0.6, width: 0.4, height: 0.4) }
        try await waitUntil { editor.alert != nil }
        XCTAssertEqual(editor.adjustments.localAdjustments.map(\.isEnabled), [false])
        XCTAssertEqual(editor.undoCountForTesting, 1)
        // A crop that fits again turns them back on.
        editor.updateAdjustments { $0.geometry.crop = nil }
        XCTAssertEqual(editor.adjustments, start)
    }

    func testAnInterruptedMeasurementAfterACropSaysSo() async throws {
        start.localAdjustments = recipe.layers()
        let (editor, _, analyzer, _) = try await makeEditor([.success(.suggested(recipe))])
        editor.updateAdjustments { $0.geometry.crop = .init(x: 0, y: 0.6, width: 0.4, height: 0.4) }
        editor.interruptFirstEditAnalysis()
        XCTAssertNotNil(editor.alert)
        editor.alert = nil
        editor.interruptFirstEditAnalysis()
        XCTAssertNil(editor.alert)
        try await Task.sleep(for: .milliseconds(450))
        let count = await analyzer.requests.count
        XCTAssertEqual(count, 0)
    }

    func testAnEditDuringTheMeasurementMeasuresAgainInsteadOfLosingTheClouds() async throws {
        start.localAdjustments = recipe.layers()
        let (editor, _, analyzer, _) = try await makeEditor([.success(.suggested(recipe))])
        await analyzer.hold()
        editor.updateAdjustments { $0.geometry.crop = .init(x: 0, y: 0.6, width: 0.4, height: 0.4) }
        try await waitUntil { await analyzer.heldCount == 1 }
        editor.setAdjustment(.exposure, to: 1)
        await analyzer.release()
        try await waitUntil { editor.adjustments.localAdjustments.first?.isEnabled == true }
        XCTAssertEqual(editor.adjustments.exposure, 1)
        XCTAssertNil(editor.alert)
        let requests = await analyzer.requests
        XCTAssertEqual(requests.map(\.adjustments.exposure), [0.5, 1])
    }

    func testASliderDragDuringTheMeasurementDoesNotOverwriteTheClouds() async throws {
        start.localAdjustments = recipe.layers()
        let (editor, _, analyzer, _) = try await makeEditor([.success(.suggested(recipe))])
        await analyzer.hold()
        editor.updateAdjustments { $0.geometry.crop = .init(x: 0, y: 0.6, width: 0.4, height: 0.4) }
        try await waitUntil { await analyzer.heldCount == 1 }
        editor.previewContinuousEdit { $0.exposure = 1 }
        await analyzer.release()
        // The answer arrives in the middle of the drag, which then just ends.
        try await Task.sleep(for: .milliseconds(100))
        editor.commitContinuousEdit()
        XCTAssertEqual(editor.adjustments.exposure, 1)
        try await waitUntil { editor.adjustments.localAdjustments.first?.isEnabled == true }
        XCTAssertEqual(editor.adjustments.exposure, 1)
    }

    func testTheCloudsOfEveryWaitingStepAreMeasuredAtOnce() async throws {
        start.localAdjustments = recipe.layers()
        let (editor, _, analyzer, _) = try await makeEditor([.success(.suggested(recipe))])
        await analyzer.hold()
        editor.updateAdjustments { $0.geometry.crop = .init(x: 0, y: 0.6, width: 0.4, height: 0.4) }
        editor.setAdjustment(.exposure, to: 1)
        editor.setAdjustment(.contrast, to: 20)
        editor.undo()
        try await waitUntil { await analyzer.heldCount == 1 }
        await analyzer.release()
        try await waitUntil { editor.adjustments.localAdjustments.first?.isEnabled == true }
        XCTAssertEqual(editor.adjustments.exposure, 1)
        // The steps around it wait no longer, and redo is still there.
        editor.undo()
        XCTAssertEqual(editor.adjustments.localAdjustments.map(\.isEnabled), [true])
        editor.redo()
        editor.redo()
        XCTAssertEqual(editor.adjustments.contrast, 20)
        XCTAssertEqual(editor.adjustments.localAdjustments.map(\.isEnabled), [true])
        for _ in 1...3 { editor.undo() }
        XCTAssertEqual(editor.adjustments, start)
    }

    private var cropA: NormalizedCropRect { .init(x: 0, y: 0.6, width: 0.4, height: 0.4) }
    private var cropB: NormalizedCropRect { .init(x: 0.2, y: 0.65, width: 0.35, height: 0.35) }

    func testUndoFromOneWaitingCropToAnotherMeasuresTheRightOne() async throws {
        start.localAdjustments = recipe.layers()
        let (editor, _, analyzer, _) = try await makeEditor([.success(.suggested(recipe))])
        editor.updateAdjustments { $0.geometry.crop = self.cropA }
        editor.updateAdjustments { $0.geometry.crop = self.cropB }
        editor.undo()
        try await waitUntil { editor.adjustments.localAdjustments.first?.isEnabled == true }
        XCTAssertEqual(editor.adjustments.geometry.crop, cropA)
        editor.redo()
        XCTAssertEqual(editor.adjustments.localAdjustments.map(\.isEnabled), [false])
        try await waitUntil { editor.adjustments.localAdjustments.first?.isEnabled == true }
        let crops = await analyzer.requests.map(\.adjustments.geometry.crop)
        XCTAssertEqual(crops, [cropA, cropB])
        for _ in 1...2 { editor.undo() }
        XCTAssertEqual(editor.adjustments, start)
    }

    func testCroppingAgainFromAWaitingStepAfterUndoKeepsTheFadeAndTheSwitch() async throws {
        start.localAdjustments = recipe.layers()
        let (editor, _, _, _) = try await makeEditor([.success(.suggested(recipe))])
        editor.updateAdjustments { $0.geometry.crop = self.cropA }
        editor.updateAdjustments { $0.geometry.crop = self.cropB }
        editor.undo()
        editor.updateAdjustments { $0.geometry.crop = nil }
        XCTAssertEqual(editor.adjustments, start)
    }

    func testCloudsThatTheUserSwitchesOffAfterTheCropStayOff() async throws {
        start.localAdjustments = recipe.layers()
        let (editor, _, analyzer, _) = try await makeEditor([.success(.suggested(recipe))])
        editor.updateAdjustments { $0.geometry.crop = self.cropA }
        editor.updateAdjustments { $0.localAdjustments[0].isEnabled = true }
        editor.updateAdjustments { $0.localAdjustments[0].isEnabled = false }
        XCTAssertNil(editor.cloudAnalysisTask)
        editor.updateAdjustments { $0.geometry.crop = nil }
        XCTAssertEqual(editor.adjustments.localAdjustments.map(\.isEnabled), [false])

        // The same crop on another branch, after the user switched them off.
        for _ in 1...4 { editor.undo() }
        XCTAssertEqual(editor.adjustments, start)
        editor.updateAdjustments { $0.localAdjustments[0].isEnabled = false }
        editor.updateAdjustments { $0.geometry.crop = self.cropA }
        try await waitUntil { await analyzer.requests.count == 1 }
        try await waitUntil { editor.cloudAnalysisTask == nil }
        XCTAssertEqual(editor.adjustments.localAdjustments.map(\.isEnabled), [false])
    }

    func testAToolChangeThatClosesOneTapEditMeasuresTheCloudsThatStillWait() async throws {
        start.localAdjustments = recipe.layers()
        let (editor, _, _, _) = try await makeEditor([.success(.suggested(recipe))])
        editor.updateAdjustments { $0.geometry.crop = self.cropA }
        editor.startFirstEdit()
        editor.setToolMode(.crop)
        XCTAssertNil(editor.firstEdit)
        try await waitUntil { editor.adjustments.localAdjustments.first?.isEnabled == true }
    }

    func testTheResultKeepsHighlightsThatTheUserSet() async throws {
        start.localAdjustments = recipe.layers()
        let next = FirstEditCloudRecipe(
            highlights: -60, luminanceMin: 0.3, fade: .init(y: 0.5, range: 0.1), exposure: -0.2, contrast: 100, saturation: 0
        )
        let (editor, _, _, _) = try await makeEditor([.success(.suggested(next))])
        editor.updateAdjustments { $0.geometry.crop = self.cropA }
        editor.setAdjustment(.highlights, to: 40)
        editor.undo()
        try await waitUntil { editor.adjustments.localAdjustments == next.layers() }
        XCTAssertEqual(editor.adjustments.highlights, -60)
        editor.redo()
        XCTAssertEqual(editor.adjustments.highlights, 40)
        XCTAssertEqual(editor.adjustments.localAdjustments, next.layers())
    }

    func testTheResultKeepsHighlightsInTheStepThatIsMeasured() async throws {
        start.localAdjustments = recipe.layers()
        let next = FirstEditCloudRecipe(
            highlights: -60, luminanceMin: 0.3, fade: .init(y: 0.5, range: 0.1), exposure: -0.2, contrast: 100, saturation: 0
        )
        let (editor, _, _, _) = try await makeEditor([.success(.suggested(next))])
        editor.updateAdjustments { $0.geometry.crop = self.cropA }
        editor.setAdjustment(.highlights, to: 40)
        try await waitUntil { editor.adjustments.localAdjustments == next.layers() }
        XCTAssertEqual(editor.adjustments.highlights, 40)
        editor.undo()
        XCTAssertEqual(editor.adjustments.highlights, -60)
    }

    func testADragThatReturnsToAWaitingStepKeepsItsWait() async throws {
        start.localAdjustments = recipe.layers()
        let (editor, _, analyzer, _) = try await makeEditor([.success(.suggested(recipe))])
        editor.updateAdjustments { $0.geometry.crop = self.cropA }
        editor.setAdjustment(.exposure, to: 1)
        editor.updateCanvasDrag(isFirstTick: true) { $0.geometry.crop = self.cropB }
        editor.updateCanvasDrag(isFirstTick: false) { $0.geometry.crop = self.cropA }
        XCTAssertEqual(editor.undoCountForTesting, 2)
        try await waitUntil { editor.adjustments.localAdjustments.first?.isEnabled == true }
        editor.undo()
        XCTAssertEqual(editor.adjustments.localAdjustments.map(\.isEnabled), [true])
        XCTAssertNil(editor.cloudAnalysisTask)
        let count = await analyzer.requests.count
        XCTAssertEqual(count, 1)
    }

    func testALongDragDoesNotForgetTheFadeOfAnEarlierCrop() async throws {
        start.localAdjustments = recipe.layers()
        let (editor, _, _, _) = try await makeEditor([.success(.suggested(recipe))])
        editor.updateAdjustments { $0.geometry.crop = self.cropA }
        for tick in 0..<150 {
            editor.updateCanvasDrag(isFirstTick: tick == 0) {
                $0.geometry.crop = .init(x: Double(tick) / 1000, y: 0.65, width: 0.35, height: 0.35)
            }
        }
        editor.undo()
        editor.updateAdjustments { $0.geometry.crop = nil }
        XCTAssertEqual(editor.adjustments, start)
    }

    func testAnotherRatioWithTheSameCropStillWaits() async throws {
        start.localAdjustments = recipe.layers()
        let (editor, _, _, _) = try await makeEditor([.success(.suggested(recipe))])
        editor.updateAdjustments { $0.geometry.crop = self.cropA }
        editor.updateAdjustments { $0.geometry.cropAspectRatio = .square }
        try await waitUntil { editor.adjustments.localAdjustments.first?.isEnabled == true }
    }

    func testAnInterruptionBeforeTheFirstSuggestionsSaysThatCloudsAreOff() async throws {
        start.localAdjustments = recipe.layers()
        let (editor, _, analyzer, _) = try await makeEditor([.success(.suggested(recipe))])
        editor.updateAdjustments { $0.geometry.crop = self.cropA }
        await analyzer.hold()
        editor.startFirstEdit()
        editor.interruptFirstEditAnalysis()
        XCTAssertNil(editor.firstEdit)
        XCTAssertNotNil(editor.alert)
        XCTAssertNil(editor.cloudAnalysisTask)
        await analyzer.release()
        // The interrupted measurement does not start again by itself.
        editor.setAdjustment(.exposure, to: 1)
        XCTAssertNil(editor.cloudAnalysisTask)
    }

    func testAnotherPhotoForgetsTheWaitingClouds() async throws {
        start.localAdjustments = recipe.layers()
        let (editor, _, analyzer, _) = try await makeEditor([.success(.suggested(recipe))])
        editor.updateAdjustments { $0.geometry.crop = self.cropA }
        open(editor)
        XCTAssertNil(editor.cloudAnalysisTask)
        XCTAssertTrue(editor.cloudWaits.isEmpty)
        try await Task.sleep(for: .milliseconds(450))
        let count = await analyzer.requests.count
        XCTAssertEqual(count, 0)
    }

    func testRedoingTheCropMeasuresTheCloudsThatStillWait() async throws {
        start.localAdjustments = recipe.layers()
        let (editor, _, _, _) = try await makeEditor([.success(.suggested(recipe))])
        editor.updateAdjustments { $0.geometry.crop = .init(x: 0, y: 0.6, width: 0.4, height: 0.4) }
        editor.undo()
        XCTAssertNil(editor.cloudAnalysisTask, "Nothing waits in the step before the crop")
        editor.redo()
        XCTAssertEqual(editor.adjustments.localAdjustments.map(\.isEnabled), [false])
        try await waitUntil { editor.adjustments.localAdjustments.first?.isEnabled == true }
        XCTAssertNil(editor.alert)
    }

    func testCancellingOneTapEditMeasuresTheCloudsThatStillWait() async throws {
        start.localAdjustments = recipe.layers()
        let (editor, _, _, _) = try await makeEditor([.success(.suggested(recipe))])
        editor.updateAdjustments { $0.geometry.crop = .init(x: 0, y: 0.6, width: 0.4, height: 0.4) }
        editor.startFirstEdit()
        XCTAssertNil(editor.cloudAnalysisTask)
        try await Task.sleep(for: .milliseconds(450))
        XCTAssertNotNil(editor.firstEdit, "The measurement of the crop must not close the suggestions")
        editor.cancelFirstEdit()
        try await waitUntil { editor.adjustments.localAdjustments.first?.isEnabled == true }
    }

    func testUndoingTheCropDuringTheMeasurementDropsTheAnswer() async throws {
        start.localAdjustments = recipe.layers()
        let (editor, _, analyzer, _) = try await makeEditor([.success(.leftAlone(.noSky))])
        await analyzer.hold()
        editor.updateAdjustments { $0.geometry.crop = .init(x: 0, y: 0.6, width: 0.4, height: 0.4) }
        try await waitUntil { await analyzer.heldCount == 1 }
        editor.undo()
        await analyzer.release()
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(editor.adjustments, start)
        XCTAssertNil(editor.alert)
        let count = await analyzer.requests.count
        XCTAssertEqual(count, 1)
    }

    func testCloudsThatTheUserSwitchedOffDoNotChangeHighlights() async throws {
        start.localAdjustments = recipe.layers()
        start.localAdjustments[0].isEnabled = false
        let next = FirstEditCloudRecipe(
            highlights: -60, luminanceMin: 0.3, fade: .init(y: 0.5, range: 0.1), exposure: -0.2, contrast: 100, saturation: 0
        )
        let (editor, _, _, _) = try await makeEditor([.success(.suggested(next))])
        editor.updateAdjustments { $0.geometry.crop = .init(x: 0, y: 0.6, width: 0.4, height: 0.4) }
        try await waitUntil { editor.adjustments.localAdjustments.first?.id == next.layers()[0].id }
        XCTAssertEqual(editor.adjustments.localAdjustments.map(\.isEnabled), [false])
        XCTAssertEqual(editor.adjustments.highlights, 0)
    }

    func testACropAfterATurnUsesTheTurnedPhoto() async throws {
        start.localAdjustments = recipe.layers()
        let (editor, _, _, _) = try await makeEditor([.success(.suggested(recipe))])
        let crop = NormalizedCropRect(x: 0, y: 0, width: 1, height: 0.5)
        editor.updateAdjustments { $0.geometry.crop = crop }
        let cropped = try XCTUnwrap(FirstEditCloudLayer.fade(of: editor.adjustments.localAdjustments[0]))
        editor.updateAdjustments { $0.geometry.rotationDegrees = 90 }
        editor.updateAdjustments { $0.geometry.crop = nil }
        let expected = cropped.converted(from: crop, to: nil, fullFrameSize: CGSize(width: 40, height: 60))
        let fade = try XCTUnwrap(FirstEditCloudLayer.fade(of: editor.adjustments.localAdjustments[0]))
        XCTAssertEqual(fade.y, expected.y, accuracy: 1e-9)
        XCTAssertEqual(fade.range, expected.range, accuracy: 1e-9)
        XCTAssertNotEqual(fade.range, recipe.fade.range, accuracy: 1e-3)
        // Undoing the turn makes the first position valid again.
        editor.undo()
        editor.undo()
        editor.updateAdjustments { $0.geometry.crop = nil }
        XCTAssertEqual(editor.adjustments, start)
    }

    func testTurningThePhotoGivesAHintInsteadOfAConversion() async throws {
        start.localAdjustments = recipe.layers()
        let (editor, _, _, _) = try await makeEditor([.success(.suggested(recipe))])
        XCTAssertFalse(editor.needsNewCloudsForAngle)
        editor.updateAdjustments { $0.geometry.straightenDegrees = 3 }
        XCTAssertTrue(editor.needsNewCloudsForAngle)
        XCTAssertEqual(editor.adjustments.localAdjustments, start.localAdjustments)
        editor.undo()
        XCTAssertFalse(editor.needsNewCloudsForAngle)
    }

    // MARK: - Helpers

    private func makeEditor(
        _ answers: [Result<FirstEditCloudResult, FirstEditError>], horizon: FirstEditHorizon? = nil
    ) async throws -> (EditorSession, FrameRenderer, FakeAnalyzer, Writes) {
        let editor = EditorSession(), renderer = FrameRenderer(), writes = Writes()
        let analyzer = FakeAnalyzer(answers, horizon: horizon)
        editor.attach(dependencies: EditorDependencies(
            previewScheduler: PreviewScheduler(renderer: renderer),
            previewRenderer: renderer,
            loadAdjustments: { _ in .neutral },
            saveAdjustments: { adjustments, _ in await writes.add(adjustments) },
            firstEditAnalyzer: analyzer
        ))
        open(editor)
        try await waitUntil { editor.previewImage != nil && editor.originalImage != nil }
        return (editor, renderer, analyzer, writes)
    }

    private func open(_ editor: EditorSession) {
        editor.open(
            photo: PhotoAsset(id: PhotoID(), libraryID: LibraryID(), relativePath: "synthetic.ARW",
                              fingerprint: .init(fileSize: 1, edgeDigest: "synthetic")),
            sourceURL: FileManager.default.temporaryDirectory.appendingPathComponent("synthetic.ARW"),
            adjustments: start, isReadOnly: false
        )
    }

    private func startAndWait(_ editor: EditorSession) async throws {
        editor.startFirstEdit()
        try await waitUntil { editor.firstEdit?.clouds == .suggested }
    }

    private func waitUntil(
        file: StaticString = #filePath, line: UInt = #line, _ condition: () async -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < deadline {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("Timed out", file: file, line: line)
    }
}
