import CoreGraphics
import XCTest
@testable import AdjustmentUI
@testable import RawProcessingCore

/// Phase 2 Task 2.3: pins the direction and fixed-corner behaviour of every
/// crop handle before `CropOverlayView` ever renders a pixel -- the
/// roadmap's own "UI 正負方向必須用真人或 screenshot fixture 驗證，不能只用
/// 數學座標直覺決定" applies just as much to this pure math as to
/// `GeometryRenderer`'s rotate/straighten sign convention (Task 2.2), so
/// every case below states the expected fixed corner explicitly rather than
/// trusting the formula by inspection alone.
final class CropDragMathTests: XCTestCase {
    private let frame = CGSize(width: 200, height: 100)
    private let base = NormalizedCropRect(x: 0.2, y: 0.2, width: 0.5, height: 0.5)

    func testMoveTranslatesWithoutResizing() {
        let result = CropDragMath.updatedCrop(
            base: base, handle: .move, translation: CGSize(width: 20, height: 10), imageFrameSize: frame
        )
        XCTAssertEqual(result.width, base.width, accuracy: 0.0001)
        XCTAssertEqual(result.height, base.height, accuracy: 0.0001)
        XCTAssertEqual(result.x, base.x + 0.1, accuracy: 0.0001, "20pt / 200pt width = 0.1 normalized")
        XCTAssertEqual(result.y, base.y + 0.1, accuracy: 0.0001, "10pt / 100pt height = 0.1 normalized")
    }

    func testMoveClampsAtTheFrameEdgeRatherThanLeavingTheCanvas() {
        let result = CropDragMath.updatedCrop(
            base: base, handle: .move, translation: CGSize(width: -1_000, height: -1_000), imageFrameSize: frame
        )
        XCTAssertEqual(result.x, 0, accuracy: 0.0001)
        XCTAssertEqual(result.y, 0, accuracy: 0.0001)
        XCTAssertEqual(result.width, base.width, accuracy: 0.0001, "size is preserved even when clamped")
    }

    func testBottomRightHandleGrowsFromTheFixedTopLeftCorner() {
        let result = CropDragMath.updatedCrop(
            base: base, handle: .bottomRight, translation: CGSize(width: 20, height: 10), imageFrameSize: frame
        )
        XCTAssertEqual(result.x, base.x, accuracy: 0.0001, "top-left corner (x) stays fixed")
        XCTAssertEqual(result.y, base.y, accuracy: 0.0001, "top-left corner (y) stays fixed")
        XCTAssertEqual(result.width, base.width + 0.1, accuracy: 0.0001)
        XCTAssertEqual(result.height, base.height + 0.1, accuracy: 0.0001)
    }

    func testTopLeftHandleResizesFromTheFixedBottomRightCorner() {
        let result = CropDragMath.updatedCrop(
            base: base, handle: .topLeft, translation: CGSize(width: 20, height: 10), imageFrameSize: frame
        )
        let baseRight = base.x + base.width
        let baseBottom = base.y + base.height
        XCTAssertEqual(result.x + result.width, baseRight, accuracy: 0.0001, "the right edge (opposite the dragged corner) stays fixed")
        XCTAssertEqual(result.y + result.height, baseBottom, accuracy: 0.0001, "the bottom edge (opposite the dragged corner) stays fixed")
        XCTAssertEqual(result.x, base.x + 0.1, accuracy: 0.0001)
        XCTAssertEqual(result.width, base.width - 0.1, accuracy: 0.0001)
    }

    func testTopRightHandleKeepsTheBottomLeftCornerFixed() {
        let result = CropDragMath.updatedCrop(
            base: base, handle: .topRight, translation: CGSize(width: 20, height: 10), imageFrameSize: frame
        )
        XCTAssertEqual(result.x, base.x, accuracy: 0.0001, "left edge stays fixed")
        XCTAssertEqual(result.y + result.height, base.y + base.height, accuracy: 0.0001, "bottom edge stays fixed")
        XCTAssertEqual(result.width, base.width + 0.1, accuracy: 0.0001)
        XCTAssertEqual(result.height, base.height - 0.1, accuracy: 0.0001)
    }

    func testBottomLeftHandleKeepsTheTopRightCornerFixed() {
        let result = CropDragMath.updatedCrop(
            base: base, handle: .bottomLeft, translation: CGSize(width: 20, height: 10), imageFrameSize: frame
        )
        XCTAssertEqual(result.x + result.width, base.x + base.width, accuracy: 0.0001, "right edge stays fixed")
        XCTAssertEqual(result.y, base.y, accuracy: 0.0001, "top edge stays fixed")
        XCTAssertEqual(result.width, base.width - 0.1, accuracy: 0.0001)
        XCTAssertEqual(result.height, base.height + 0.1, accuracy: 0.0001)
    }

    func testAspectLockedBottomRightDragKeepsTheTopLeftAnchorAndRatio() {
        let square = NormalizedCropRect(x: 0.2, y: 0.2, width: 0.4, height: 0.4)

        let result = CropDragMath.updatedCrop(
            base: square,
            handle: .bottomRight,
            translation: CGSize(width: 20, height: -10),
            imageFrameSize: frame,
            normalizedAspectRatio: 1
        )

        XCTAssertEqual(result.x, square.x, accuracy: 0.0001)
        XCTAssertEqual(result.y, square.y, accuracy: 0.0001)
        XCTAssertEqual(result.width, result.height, accuracy: 0.0001)
        XCTAssertGreaterThan(result.width, square.width)
    }

    func testAspectLockedTopLeftDragNeverLeavesTheImageFrame() {
        let square = NormalizedCropRect(x: 0.2, y: 0.2, width: 0.4, height: 0.4)

        let result = CropDragMath.updatedCrop(
            base: square,
            handle: .topLeft,
            translation: CGSize(width: -1_000, height: -1_000),
            imageFrameSize: frame,
            normalizedAspectRatio: 1
        )

        XCTAssertGreaterThanOrEqual(result.x, 0)
        XCTAssertGreaterThanOrEqual(result.y, 0)
        XCTAssertLessThanOrEqual(result.x + result.width, 1.0001)
        XCTAssertLessThanOrEqual(result.y + result.height, 1.0001)
        XCTAssertEqual(result.width, result.height, accuracy: 0.0001)
    }

    func testDraggingACornerPastItsOppositeCornerFloorsAtTheMinimumSizeRatherThanInverting() {
        // Dragging bottomRight's opposite handle (topLeft) far past the
        // fixed bottom-right corner: known, documented limitation -- this
        // does not swap which handle is "top-left" vs "bottom-right"; it
        // just floors at NormalizedCropRect's own minimum dimension.
        let result = CropDragMath.updatedCrop(
            base: base, handle: .topLeft, translation: CGSize(width: 1_000, height: 1_000), imageFrameSize: frame
        )
        XCTAssertGreaterThanOrEqual(result.width, NormalizedCropRect.minimumDimension)
        XCTAssertGreaterThanOrEqual(result.height, NormalizedCropRect.minimumDimension)
    }

    func testZeroSizedImageFrameIsANoOpRatherThanDividingByZero() {
        let result = CropDragMath.updatedCrop(
            base: base, handle: .move, translation: CGSize(width: 20, height: 10), imageFrameSize: .zero
        )
        XCTAssertEqual(result, base)
    }

    // MARK: - W2-3: aspect-locked drags (shared by Mac and iPad)
    //
    // Frame 200x100 pt, so 20 pt horizontally = 0.1 and 10 pt vertically =
    // 0.1 normalized. `normalizedAspectRatio` is width/height in normalized
    // units, exactly what both overlays pass.

    private let lockedBase = NormalizedCropRect(x: 0.2, y: 0.2, width: 0.4, height: 0.4)

    private func assertRect(
        _ result: NormalizedCropRect,
        _ expected: NormalizedCropRect,
        _ message: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(result.x, expected.x, accuracy: 0.0001, "x: \(message)", file: file, line: line)
        XCTAssertEqual(result.y, expected.y, accuracy: 0.0001, "y: \(message)", file: file, line: line)
        XCTAssertEqual(result.width, expected.width, accuracy: 0.0001, "width: \(message)", file: file, line: line)
        XCTAssertEqual(result.height, expected.height, accuracy: 0.0001, "height: \(message)", file: file, line: line)
    }

    private func locked(
        _ base: NormalizedCropRect,
        _ handle: CropHandle,
        _ translation: CGSize,
        ratio: Double
    ) -> NormalizedCropRect {
        CropDragMath.updatedCrop(
            base: base,
            handle: handle,
            translation: translation,
            imageFrameSize: frame,
            normalizedAspectRatio: ratio
        )
    }

    /// Every corner, dragged outward mostly along the horizontal edge and
    /// mostly along the vertical edge, grows from the opposite (fixed)
    /// corner and keeps the ratio. Both drags request 0.6 on their dominant
    /// axis, so both land on the same rect.
    func testAspectLockedEveryCornerGrowsFromTheOppositeCornerAlongEitherEdge() {
        let cases: [(CropHandle, horizontal: CGSize, vertical: CGSize, expected: NormalizedCropRect)] = [
            (.topLeft, CGSize(width: -40, height: -5), CGSize(width: -4, height: -20),
             NormalizedCropRect(x: 0, y: 0, width: 0.6, height: 0.6)),
            (.topRight, CGSize(width: 40, height: -5), CGSize(width: 4, height: -20),
             NormalizedCropRect(x: 0.2, y: 0, width: 0.6, height: 0.6)),
            (.bottomLeft, CGSize(width: -40, height: 5), CGSize(width: -4, height: 20),
             NormalizedCropRect(x: 0, y: 0.2, width: 0.6, height: 0.6)),
            (.bottomRight, CGSize(width: 40, height: 5), CGSize(width: 4, height: 20),
             NormalizedCropRect(x: 0.2, y: 0.2, width: 0.6, height: 0.6))
        ]
        for (handle, horizontal, vertical, expected) in cases {
            assertRect(locked(lockedBase, handle, horizontal, ratio: 1), expected, "\(handle) horizontal-dominant")
            assertRect(locked(lockedBase, handle, vertical, ratio: 1), expected, "\(handle) vertical-dominant")
        }
    }

    /// The axis with the larger requested change drives the lock, so a
    /// mostly-horizontal or mostly-vertical inward drag shrinks the crop even
    /// while the pointer moves slightly outward on the other axis. The former
    /// iPad rule, `max(requestedWidth, requestedHeight * ratio)`, kept the
    /// crop at the larger size (0.42 here) and could not shrink this way.
    func testAspectLockedDominantAxisDrivesShrinkingOnEveryCorner() {
        let cases: [(CropHandle, horizontal: CGSize, vertical: CGSize, expected: NormalizedCropRect)] = [
            (.topLeft, CGSize(width: 20, height: -2), CGSize(width: -4, height: 10),
             NormalizedCropRect(x: 0.3, y: 0.3, width: 0.3, height: 0.3)),
            (.topRight, CGSize(width: -20, height: -2), CGSize(width: 4, height: 10),
             NormalizedCropRect(x: 0.2, y: 0.3, width: 0.3, height: 0.3)),
            (.bottomLeft, CGSize(width: 20, height: 2), CGSize(width: -4, height: -10),
             NormalizedCropRect(x: 0.3, y: 0.2, width: 0.3, height: 0.3)),
            (.bottomRight, CGSize(width: -20, height: 2), CGSize(width: 4, height: -10),
             NormalizedCropRect(x: 0.2, y: 0.2, width: 0.3, height: 0.3))
        ]
        for (handle, horizontal, vertical, expected) in cases {
            assertRect(locked(lockedBase, handle, horizontal, ratio: 1), expected, "\(handle) horizontal-dominant")
            assertRect(locked(lockedBase, handle, vertical, ratio: 1), expected, "\(handle) vertical-dominant")
        }
    }

    func testAspectLockedNonSquareRatiosFollowTheDominantAxis() {
        let wide = NormalizedCropRect(x: 0.1, y: 0.1, width: 0.4, height: 0.2)
        assertRect(
            locked(wide, .bottomRight, CGSize(width: 0, height: 20), ratio: 2),
            NormalizedCropRect(x: 0.1, y: 0.1, width: 0.8, height: 0.4),
            "a 0.2 height increase becomes a 0.4 width increase at ratio 2"
        )
        assertRect(
            locked(wide, .topLeft, CGSize(width: 40, height: -2), ratio: 2),
            NormalizedCropRect(x: 0.3, y: 0.2, width: 0.2, height: 0.1),
            "wide ratio horizontal-dominant shrink keeps bottom-right fixed"
        )

        let tall = NormalizedCropRect(x: 0.2, y: 0.1, width: 0.2, height: 0.4)
        assertRect(
            locked(tall, .bottomRight, CGSize(width: 40, height: 0), ratio: 0.5),
            NormalizedCropRect(x: 0.2, y: 0.1, width: 0.4, height: 0.8),
            "a 0.2 width increase becomes a 0.4 height increase at ratio 0.5"
        )
        assertRect(
            locked(tall, .bottomLeft, CGSize(width: 20, height: 2), ratio: 0.5),
            NormalizedCropRect(x: 0.3, y: 0.1, width: 0.1, height: 0.2),
            "tall ratio horizontal-dominant shrink keeps top-right fixed"
        )
    }

    /// Minimum size: both dimensions stay at or above
    /// `NormalizedCropRect.minimumDimension`, so for a wide ratio the
    /// minimum width is `minimumDimension * ratio`, and for a tall ratio the
    /// minimum height is `minimumDimension / ratio`, pinning the fixed corner
    /// for every handle.
    func testAspectLockedShrinkFloorsBothDimensionsAtTheMinimumAndKeepsTheRatio() {
        let wide = NormalizedCropRect(x: 0.1, y: 0.1, width: 0.4, height: 0.2)
        let wideCases: [(CropHandle, CGSize, NormalizedCropRect)] = [
            (.topLeft, CGSize(width: 78, height: 19), NormalizedCropRect(x: 0.48, y: 0.29, width: 0.02, height: 0.01)),
            (.topRight, CGSize(width: -78, height: 19), NormalizedCropRect(x: 0.1, y: 0.29, width: 0.02, height: 0.01)),
            (.bottomLeft, CGSize(width: 78, height: -19), NormalizedCropRect(x: 0.48, y: 0.1, width: 0.02, height: 0.01)),
            (.bottomRight, CGSize(width: -78, height: -19), NormalizedCropRect(x: 0.1, y: 0.1, width: 0.02, height: 0.01))
        ]
        for (handle, translation, expected) in wideCases {
            assertRect(locked(wide, handle, translation, ratio: 2), expected, "ratio 2 \(handle): minimum width is 0.01 * 2")
        }

        let tall = NormalizedCropRect(x: 0.1, y: 0.1, width: 0.2, height: 0.4)
        let tallCases: [(CropHandle, CGSize, NormalizedCropRect)] = [
            (.topLeft, CGSize(width: 39, height: 39), NormalizedCropRect(x: 0.29, y: 0.48, width: 0.01, height: 0.02)),
            (.topRight, CGSize(width: -39, height: 39), NormalizedCropRect(x: 0.1, y: 0.48, width: 0.01, height: 0.02)),
            (.bottomLeft, CGSize(width: 39, height: -39), NormalizedCropRect(x: 0.29, y: 0.1, width: 0.01, height: 0.02)),
            (.bottomRight, CGSize(width: -39, height: -39), NormalizedCropRect(x: 0.1, y: 0.1, width: 0.01, height: 0.02))
        ]
        for (handle, translation, expected) in tallCases {
            assertRect(locked(tall, handle, translation, ratio: 0.5), expected, "ratio 0.5 \(handle): minimum height is 0.01 / 0.5")
        }
    }

    /// Dragging a corner past its fixed opposite corner floors at the
    /// minimum size, the same as a free-form drag. Before W2-3 both
    /// overlays used `abs(dragged - fixed)`, so the crop grew again on the
    /// fixed side while the pointer moved away from it: the handle and the
    /// pointer separated, and this case returned the base rect unchanged.
    /// Pins the dominant-axis rule when only one axis crosses the fixed
    /// corner: the other axis has the larger requested change, so it drives
    /// the lock and the crop grows along it (Mac behavior adopted in W2-3).
    func testAspectLockedDragCrossingOneAxisFollowsTheDominantAxis() {
        assertRect(
            locked(lockedBase, .bottomRight, CGSize(width: -200, height: 200), ratio: 1),
            NormalizedCropRect(x: 0.2, y: 0.2, width: 0.8, height: 0.8),
            "height dominates"
        )
        assertRect(
            locked(lockedBase, .bottomRight, CGSize(width: -200, height: 20), ratio: 1),
            NormalizedCropRect(x: 0.2, y: 0.2, width: 0.01, height: 0.01),
            "crossed width dominates"
        )
    }

    func testAspectLockedDragPastTheFixedCornerFloorsAtTheMinimumRatherThanMirroring() {
        let cases: [(CropHandle, CGSize, NormalizedCropRect)] = [
            (.bottomRight, CGSize(width: -160, height: -60), NormalizedCropRect(x: 0.2, y: 0.2, width: 0.01, height: 0.01)),
            (.topLeft, CGSize(width: 160, height: 60), NormalizedCropRect(x: 0.59, y: 0.59, width: 0.01, height: 0.01)),
            (.topRight, CGSize(width: -160, height: 60), NormalizedCropRect(x: 0.2, y: 0.59, width: 0.01, height: 0.01)),
            (.bottomLeft, CGSize(width: 160, height: -60), NormalizedCropRect(x: 0.59, y: 0.2, width: 0.01, height: 0.01))
        ]
        for (handle, translation, expected) in cases {
            assertRect(locked(lockedBase, handle, translation, ratio: 1), expected, "\(handle)")
        }

        let wide = NormalizedCropRect(x: 0.1, y: 0.1, width: 0.4, height: 0.2)
        assertRect(
            locked(wide, .bottomRight, CGSize(width: -160, height: -40), ratio: 2),
            NormalizedCropRect(x: 0.1, y: 0.1, width: 0.02, height: 0.01),
            "ratio 2 past fixed corner floors at 0.02 x 0.01 rather than mirroring"
        )
    }

    /// When an extreme aspect ratio requires a minimum width larger than the
    /// space remaining between the fixed corner and the image edge, the drag
    /// stays inside `[0, 1]` rather than producing an out-of-bounds rect.
    func testAspectLockedExtremeRatioTighterThanRemainingSpaceStaysInsideTheFrame() {
        let nearRightEdge = NormalizedCropRect(x: 0.95, y: 0.5, width: 0.05, height: 0.01)
        let result = locked(nearRightEdge, .bottomRight, CGSize(width: 100, height: 100), ratio: 10)
        XCTAssertGreaterThanOrEqual(result.x, 0)
        XCTAssertGreaterThanOrEqual(result.y, 0)
        XCTAssertLessThanOrEqual(result.x + result.width, 1.0001)
        XCTAssertLessThanOrEqual(result.y + result.height, 1.0001)
        XCTAssertEqual(result.x, 0.95, accuracy: 0.0001)
        XCTAssertEqual(result.width, 0.05, accuracy: 0.0001)
        XCTAssertEqual(result.height, NormalizedCropRect.minimumDimension, accuracy: 0.0001)
    }

    /// Boundary clamp: the crop stops at the first image edge it reaches,
    /// keeps the fixed corner and the ratio, and never leaves the frame.
    func testAspectLockedGrowthStopsAtTheLimitingImageEdge() {
        let wide = NormalizedCropRect(x: 0.1, y: 0.1, width: 0.4, height: 0.2)
        assertRect(
            locked(wide, .bottomRight, CGSize(width: 1_000, height: 0), ratio: 2),
            NormalizedCropRect(x: 0.1, y: 0.1, width: 0.9, height: 0.45),
            "the right edge limits a wide crop"
        )

        let tall = NormalizedCropRect(x: 0.1, y: 0.1, width: 0.2, height: 0.4)
        assertRect(
            locked(tall, .bottomRight, CGSize(width: 0, height: 1_000), ratio: 0.5),
            NormalizedCropRect(x: 0.1, y: 0.1, width: 0.45, height: 0.9),
            "the bottom edge limits a tall crop"
        )

        let asymmetricTopLimited = NormalizedCropRect(x: 0.4, y: 0.1, width: 0.4, height: 0.4)
        assertRect(
            locked(asymmetricTopLimited, .topLeft, CGSize(width: -1_000, height: -1_000), ratio: 1),
            NormalizedCropRect(x: 0.3, y: 0, width: 0.5, height: 0.5),
            "top edge stops topLeft growth before left edge while pinning bottom-right at (0.8, 0.5)"
        )

        let off = CGSize(width: 1_000, height: 1_000)
        let cases: [(CropHandle, CGSize, NormalizedCropRect)] = [
            (.topLeft, CGSize(width: -off.width, height: -off.height), NormalizedCropRect(x: 0, y: 0, width: 0.6, height: 0.6)),
            (.topRight, CGSize(width: off.width, height: -off.height), NormalizedCropRect(x: 0.2, y: 0, width: 0.6, height: 0.6)),
            (.bottomLeft, CGSize(width: -off.width, height: off.height), NormalizedCropRect(x: 0, y: 0.2, width: 0.6, height: 0.6)),
            (.bottomRight, off, NormalizedCropRect(x: 0.2, y: 0.2, width: 0.8, height: 0.8))
        ]
        for (handle, translation, expected) in cases {
            assertRect(locked(lockedBase, handle, translation, ratio: 1), expected, "\(handle)")
        }
    }

    func testAspectLockedMoveTranslatesAndClampsAtEdgesWithoutResizing() {
        let wide = NormalizedCropRect(x: 0.2, y: 0.2, width: 0.4, height: 0.2)
        assertRect(
            locked(wide, .move, CGSize(width: 20, height: 10), ratio: 2),
            NormalizedCropRect(x: 0.3, y: 0.3, width: 0.4, height: 0.2),
            "the ratio lock does not affect move"
        )
        assertRect(
            locked(wide, .move, CGSize(width: -1_000, height: -1_000), ratio: 2),
            NormalizedCropRect(x: 0, y: 0, width: 0.4, height: 0.2),
            "clamping move at top-left preserves locked size and ratio"
        )
        assertRect(
            locked(wide, .move, CGSize(width: 1_000, height: 1_000), ratio: 2),
            NormalizedCropRect(x: 0.6, y: 0.8, width: 0.4, height: 0.2),
            "clamping move at bottom-right preserves locked size and ratio"
        )
    }

    func testNonFiniteTranslationOrImageFrameIsANoOp() {
        let invalidTranslations = [
            CGSize(width: CGFloat.nan, height: 10),
            CGSize(width: 10, height: CGFloat.nan),
            CGSize(width: CGFloat.infinity, height: 0),
            CGSize(width: 0, height: -CGFloat.infinity)
        ]
        for translation in invalidTranslations {
            XCTAssertEqual(
                CropDragMath.updatedCrop(base: lockedBase, handle: .bottomRight, translation: translation, imageFrameSize: frame),
                lockedBase
            )
            XCTAssertEqual(
                locked(lockedBase, .bottomRight, translation, ratio: 1),
                lockedBase
            )
        }

        let invalidFrames = [
            CGSize(width: CGFloat.nan, height: 100),
            CGSize(width: CGFloat.infinity, height: 100),
            CGSize(width: 200, height: -10)
        ]
        for badFrame in invalidFrames {
            XCTAssertEqual(
                CropDragMath.updatedCrop(
                    base: lockedBase,
                    handle: .bottomRight,
                    translation: CGSize(width: 20, height: 10),
                    imageFrameSize: badFrame,
                    normalizedAspectRatio: 1
                ),
                lockedBase
            )
        }
    }

    func testInvalidRatiosFallBackToFreeformResizing() {
        let translation = CGSize(width: 20, height: -10)
        let freeform = CropDragMath.updatedCrop(
            base: lockedBase, handle: .bottomRight, translation: translation, imageFrameSize: frame
        )
        for ratio in [0, -1, Double.nan, Double.infinity] {
            XCTAssertEqual(locked(lockedBase, .bottomRight, translation, ratio: ratio), freeform, "ratio \(ratio)")
        }
    }
}
