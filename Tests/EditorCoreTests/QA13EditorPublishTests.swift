import Combine
@testable import EditorCore
import RawProcessingCore
import XCTest

@MainActor
final class QA13EditorPublishTests: XCTestCase {
    func testNoSkyConfigurePublishesOnlyActualPreparationFlagChanges() {
        let cases: [(preparing: Bool, first: Bool)] = [
            (false, false),
            (true, false),
            (false, true),
            (true, true)
        ]

        for state in cases {
            let editor = EditorSession()
            let counts = configureNoSky(
                editor,
                preparing: state.preparing,
                first: state.first
            )

            XCTAssertFalse(editor.isPreparingSkyModel)
            XCTAssertFalse(editor.isFirstSkyModelPreparation)
            XCTAssertEqual(counts.preparing, state.preparing ? 1 : 0)
            XCTAssertEqual(counts.first, state.first ? 1 : 0)
            XCTAssertEqual(
                counts.editor,
                (state.preparing ? 1 : 0) + (state.first ? 1 : 0)
            )
        }
    }

    func testSkyConfigureDoesNotClearPreparationFlagsOrPublish() {
        let editor = EditorSession()
        editor.isPreparingSkyModel = true
        editor.isFirstSkyModelPreparation = true

        let skyAdjustments = PhotoAdjustments(
            localAdjustments: [
                LocalAdjustment(kind: .sky, adjustments: LocalAdjustmentPatch(exposure: -0.3))
            ]
        )
        var initialRequest = makeRequest(adjustments: skyAdjustments)
        editor.configureSkyMask(for: &initialRequest)
        XCTAssertTrue(initialRequest.capturesSkyMaskInput)

        var editorCount = 0
        var preparingCount = 0
        var firstCount = 0
        var cancellables = Set<AnyCancellable>()
        editor.objectWillChange.sink { editorCount += 1 }.store(in: &cancellables)
        editor.$isPreparingSkyModel.dropFirst().sink { _ in preparingCount += 1 }
            .store(in: &cancellables)
        editor.$isFirstSkyModelPreparation.dropFirst().sink { _ in firstCount += 1 }
            .store(in: &cancellables)

        var request = makeRequest(adjustments: skyAdjustments)
        editor.configureSkyMask(for: &request)

        XCTAssertTrue(editor.isPreparingSkyModel)
        XCTAssertTrue(editor.isFirstSkyModelPreparation)
        XCTAssertTrue(request.capturesSkyMaskInput)
        XCTAssertEqual(editorCount, 0)
        XCTAssertEqual(preparingCount, 0)
        XCTAssertEqual(firstCount, 0)
    }

    private func configureNoSky(
        _ editor: EditorSession,
        preparing: Bool,
        first: Bool
    ) -> (editor: Int, preparing: Int, first: Int) {
        editor.isPreparingSkyModel = preparing
        editor.isFirstSkyModelPreparation = first

        var editorCount = 0
        var preparingCount = 0
        var firstCount = 0
        var cancellables = Set<AnyCancellable>()
        editor.objectWillChange.sink { editorCount += 1 }.store(in: &cancellables)
        editor.$isPreparingSkyModel.dropFirst().sink { _ in preparingCount += 1 }
            .store(in: &cancellables)
        editor.$isFirstSkyModelPreparation.dropFirst().sink { _ in firstCount += 1 }
            .store(in: &cancellables)

        var request = makeRequest()
        editor.configureSkyMask(for: &request)
        return (editorCount, preparingCount, firstCount)
    }

    private func makeRequest(adjustments: PhotoAdjustments = .neutral) -> PreviewRequest {
        PreviewRequest(
            subject: PreviewSubject(UUID()),
            url: URL(fileURLWithPath: "synthetic.raw"),
            adjustments: adjustments,
            targetPixelDimension: 64,
            quality: .interactive
        )
    }
}
