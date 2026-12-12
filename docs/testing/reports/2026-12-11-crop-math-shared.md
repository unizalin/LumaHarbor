# 裁切拖動數學 Mac／iPad 共用（W2-3）

- 日期：2026-12-11
- 分支：`gemini/w2-crop-math`，基準 `origin/main`（`d2261cd`）
- 撰寫：Claude（初始搬移與整合）＋ Gemini（防護補齊、測試擴充與報告）；審查：Muse（待審）
- 計畫：`docs/superpowers/plans/2026-12-11-next-wave.md` W2-3；背景見 `docs/superpowers/plans/2026-12-10-next-opportunities.md` 第 3.1 節與 `docs/testing/reports/2026-12-11-string-test-conversion-1.md`
- 範圍：只修改裁切拖動數學、Mac／iPad 裁切疊加層、`Package.swift` 測試目標相依與相關測試；不碰畫布視圖、`Localization` 與 `docs/coordination/CURRENT.md`

## 變更

| 檔案 | 變更內容 |
| --- | --- |
| `Sources/AdjustmentUI/CropDragMath.swift` | 自 `Sources/LumaHarborApp/Views/CropDragMath.swift` 搬移至 Mac 與 iPad 共用的 `AdjustmentUI` 模組。`CropHandle` 改為 `Hashable, Sendable`（供 SwiftUI `ForEach(..., id: \.self)` 使用）。修正鎖定比例下拖越對面固定角時的 `abs` 鏡射錯誤，並補上 `imageFrameSize` 與 `translation` 的 `isFinite` 防護。 |
| `Sources/LumaHarborApp/Views/CropOverlayView.swift` | 新增 `import AdjustmentUI`。維持無模組前綴的 `CropDragMath.updatedCrop(` 呼叫，與 `CropOverlayContractTests.testCropOverlayViewRoutesEveryDragThroughEditorSessionUpdateAdjustments` 相容。 |
| `Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadCropOverlayView.swift` | 新增 `import AdjustmentUI`，移除 `private enum PadCropDragMath` 與 `enum PadCropHandle`，改用共用 `CropHandle` 與 `CropDragMath.updatedCrop(...)`。以 `private extension CropHandle` 保留 `padCorners` 與 5 組 `L10n.t(...)` 無障礙標籤，不變動 44 pt 觸控熱區。 |
| `Package.swift` | 為 `LumaHarborAppTests` 補上直接相依 `"AdjustmentUI"`（該測試目標已直接 `import AdjustmentUI`）。確認根套件已匯出 `AdjustmentUI` library product，且 `Apps/LumaHarborPad.swiftpm/Package.swift` 與 `Apps/LumaHarborPad.xcodeproj/project.pbxproj` 皆已連結 `AdjustmentUI`，iPad 套件清單無需修改。 |
| `Tests/AdjustmentUITests/CropDragMathTests.swift` | 自 `Tests/LumaHarborAppTests/CropDragMathTests.swift` 搬移，改為 `@testable import AdjustmentUI`，由 10 項擴充至 20 項（詳見下方測試清單）。 |
| `Tests/LumaHarborAppTests/CropOverlayContractTests.swift` | 新增 `import AdjustmentUI` 供 `testCropTypesKeepTheShapesEditorViewUses` 使用；新增 `testMacAndIPadCropOverlaysShareTheAdjustmentUICropDragMath` 驗證兩端共用 `AdjustmentUI.CropDragMath` 與 `AdjustmentUI.CropHandle`。 |

## 行為改變說明

### iPad 行為改變（對齊 Mac）

原本 iPad 在 `PadCropOverlayView.swift` 內維護私有副本 `PadCropDragMath`，與 Mac 在鎖定比例時有三處差異，本次改用共用 `AdjustmentUI.CropDragMath` 後全部對齊：

1. **主導軸判定**：舊版 iPad 使用 `max(requestedWidth, requestedHeight * ratio)`，只要其中一軸微幅向外偏移，裁切框就會被拉大而無法往內縮小。改用共用版後，改以與 `base.width` 變化量較大的軸（`abs(pointerWidth - base.width) >= abs(widthFromHeight - base.width)`）主導，沿水平或垂直邊往內拖動時都能順暢縮小。
2. **最小尺寸維持比例**：舊版 iPad 只將寬度夾在 `NormalizedCropRect.minimumDimension`（`0.01`）。當比例為寬幅（`ratio > 1`）時，`height = clampedWidth / ratio` 會低於 `0.01`，再被 `NormalizedCropRect` 單獨拉回 `0.01`，導致縮到最小尺寸時比例失真。共用版使用 `minWidthForRatio = max(minimumDimension, minimumDimension * ratio)`，寬比例時最小寬度為 `0.01 * ratio`、高比例時最小高度為 `0.01 / ratio`，兩邊皆維持 ≥ `0.01` 且符合鎖定比例。
3. **極端比例與剩餘空間不足時的邊界保護**：舊版 iPad 以 `max(maxWidth, minimumDimension)` 作為寬度上限，在固定角距離邊界小於 `minWidthForRatio` 時可能超出可用範圍；共用版先以 `guard maxWidthForRatio >= minWidthForRatio` 退回 `maxWidthForRatio` 並由 `NormalizedCropRect` 夾於 `[0, 1]` 內。

### Mac（與 iPad）既有錯誤修正

比對原本的 Mac `CropDragMath`（與舊版 iPad `PadCropDragMath`）時發現一項共同錯誤，本次採用較正確的實作：

- **鎖定比例拖越固定對角不再鏡射放大**：舊版 Mac（原 `Sources/LumaHarborApp/Views/CropDragMath.swift` 第 73–74 行）使用 `abs(draggedX - fixedX)` 與 `abs(draggedY - fixedY)` 計算需求尺寸。當使用者把任一角拖越對面的固定角時，負距離被 `abs` 翻正，裁切框會在固定角原本那一側重新長大，導致把手與游標／手指分離（與自由比例拖越對角會停在最小尺寸的行為矛盾）。
- **修正做法**：改以沿把手放大方向的有號距離（`movesLeft ? fixedX - draggedX : draggedX - fixedX` 與 `movesTop ? fixedY - draggedY : draggedY - fixedY`）再以 `max(..., NormalizedCropRect.minimumDimension)` 下限夾限。拖越固定對角時會停在維持鎖定比例的最小尺寸，與自由比例拖動一致。
- **非有限數值防護**：`updatedCrop` 補上 `imageFrameSize` 與 `dx`／`dy` 的 `isFinite` 檢查；若傳入 `.nan` 或 `.infinity`，直接回傳 `base`，避免自由比例路徑因 `NormalizedCropRect` 的非有限值退回機制意外重設為全圖。

### 補充：把手種類

Mac（`CropOverlayView`）與 iPad（`PadCropOverlayView`）目前均僅提供四個角點把手（`.topLeft`、`.topRight`、`.bottomLeft`、`.bottomRight`）與內部平移（`.move`），沒有獨立的邊中點把手。測試已針對四個角點各自涵蓋「水平邊主導」與「垂直邊主導」的放大與縮小拖動，以及 `.move` 的四邊夾限。

## 測試清單

### `Tests/AdjustmentUITests/CropDragMathTests.swift`（20 項）

| 類別 | 測試方法 | 驗證內容 |
| --- | --- | --- |
| 既有自由比例與基本鎖定（搬移，10 項） | `testMoveTranslatesWithoutResizing` | `.move` 平移不改寬高 |
| | `testMoveClampsAtTheFrameEdgeRatherThanLeavingTheCanvas` | `.move` 觸及邊界時夾在框內並保留尺寸 |
| | `testBottomRightHandleGrowsFromTheFixedTopLeftCorner` | 自由比例 `.bottomRight` 固定左上角 |
| | `testTopLeftHandleResizesFromTheFixedBottomRightCorner` | 自由比例 `.topLeft` 固定右下角 |
| | `testTopRightHandleKeepsTheBottomLeftCornerFixed` | 自由比例 `.topRight` 固定左下角 |
| | `testBottomLeftHandleKeepsTheTopRightCornerFixed` | 自由比例 `.bottomLeft` 固定右上角 |
| | `testAspectLockedBottomRightDragKeepsTheTopLeftAnchorAndRatio` | 鎖定 1:1 `.bottomRight` 維持左上錨點與比例 |
| | `testAspectLockedTopLeftDragNeverLeavesTheImageFrame` | 鎖定 1:1 `.topLeft` 不超出 `[0, 1]` |
| | `testDraggingACornerPastItsOppositeCornerFloorsAtTheMinimumSizeRatherThanInverting` | 自由比例拖越對角停在最小尺寸 |
| | `testZeroSizedImageFrameIsANoOpRatherThanDividingByZero` | `imageFrameSize == .zero` 不除以零且回傳 `base` |
| W2-3 新增鎖定比例與邊界測試（10 項） | `testAspectLockedEveryCornerGrowsFromTheOppositeCornerAlongEitherEdge` | 四個角點在水平邊主導與垂直邊主導向外拖動時皆固定對角並維持比例 |
| | `testAspectLockedDominantAxisDrivesShrinkingOnEveryCorner` | 四個角點在水平主導與垂直主導向內縮小（含另一軸微幅外偏）時由主導軸縮小（對照舊 iPad `max` 行為） |
| | `testAspectLockedNonSquareRatiosFollowTheDominantAxis` | 寬比例（`ratio = 2`）與高比例（`ratio = 0.5`）沿主導軸放大與縮小並固定對角 |
| | `testAspectLockedShrinkFloorsBothDimensionsAtTheMinimumAndKeepsTheRatio` | 四個角點在 `ratio = 2`（最小 `0.02 × 0.01`）與 `ratio = 0.5`（最小 `0.01 × 0.02`）縮到最小時雙邊 ≥ `0.01`、維持比例且固定對角 |
| | `testAspectLockedDragPastTheFixedCornerFloorsAtTheMinimumRatherThanMirroring` | 四個角點（`ratio = 1`）與寬比例（`ratio = 2`）拖越對面固定角時停在最小尺寸，不鏡射放大 |
| | `testAspectLockedExtremeRatioTighterThanRemainingSpaceStaysInsideTheFrame` | 極端比例（`ratio = 10`）在剩餘空間小於 `minWidthForRatio` 時仍落在 `[0, 1]` 內 |
| | `testAspectLockedGrowthStopsAtTheLimitingImageEdge` | 寬比例受右邊界限制、高比例受下邊界限制、非對稱位置受上邊界先於左邊界限制，以及四個角點放大至邊界皆固定對角且不超框 |
| | `testAspectLockedMoveTranslatesAndClampsAtEdgesWithoutResizing` | 鎖定比例下 `.move` 平移與夾在左上／右下邊界時保留原寬高與比例 |
| | `testNonFiniteTranslationOrImageFrameIsANoOp` | `translation` 或 `imageFrameSize` 含 `.nan`／`.infinity`（或負值）時回傳 `base` |
| | `testInvalidRatiosFallBackToFreeformResizing` | `ratio` 為 `0`、`-1`、`.nan`、`.infinity` 時退回自由比例調整 |

### `Tests/LumaHarborAppTests/CropOverlayContractTests.swift`（10 項，列出本次直接相關項目）

| 測試方法 | 說明 |
| --- | --- |
| `testCropOverlayViewRoutesEveryDragThroughEditorSessionUpdateAdjustments` | 維持檢查 `CropOverlayView.swift` 含 `editor.updateAdjustments`、`CropDragMath.updatedCrop(` 與 `DragGesture` |
| `testCropTypesKeepTheShapesEditorViewUses` | 補 `import AdjustmentUI`，型別契約持續固定 `CropDragMath.updatedCrop(...)` 簽章與 `CropOverlayView` 介面 |
| `testMacAndIPadCropOverlaysShareTheAdjustmentUICropDragMath` | 新增：以 `String(reflecting:)` 驗證 `CropDragMath` 與 `CropHandle` 皆來自 `AdjustmentUI`（無 `LumaHarborApp` 重複定義），並檢查 Mac `CropOverlayView.swift` 與 iPad `PadCropOverlayView.swift` 皆 `import AdjustmentUI`、呼叫 `CropDragMath.updatedCrop(`，且 iPad 已移除 `PadCropDragMath` 與 `PadCropHandle` |
| `testIPadCropHandlesKeepA44PointTouchTarget`、`testIPadCropHandleAccessibilityLabelsAreLocalized` 等其餘 7 項 | 保留未變動，確認 iPad 44 pt 觸控目標、`L10n` 無障礙標籤與分割比較合約不受影響 |

## 驗證結果

> 以下欄位先記為 `NOT RUN`，交由 Claude 統一執行完整驗證與建置後填寫。

| 項目 | 命令 | 出碼 | 結果 |
| --- | --- | --- | --- |
| 建置 | `swift build` | — | `NOT RUN` |
| 裁切數學單元測試 | `swift test --filter CropDragMath` | — | `NOT RUN` |
| 裁切疊加層合約測試 | `swift test --filter CropOverlay` | — | `NOT RUN` |
| 完整測試 | `swift test` | — | `NOT RUN` |
| Mac Release 建置／驗簽／隱私掃描 | `Scripts/build-app-bundle.sh release`、`codesign`、`Scripts/verify-release-privacy.sh` | — | `NOT RUN` |
| iPad Release 建置／隱私掃描 | `xcodebuild ... -scheme LumaHarborPad -configuration Release -destination 'generic/platform=iOS' build`、`Scripts/verify-release-privacy.sh` | — | `NOT RUN` |
| iPad 鎖定比例裁切手感目視 | 實體 iPad 操作 | — | `NOT RUN` |

## Claude 驗證（2026-12-12）

撰寫者為 agy（`gemini-4-neon-high`，`--mode accept-edits`，僅放行唯讀指令與 `swift build`／`swift test`）。以下由 Claude 在同一工作樹執行：

| 指令 | 結果 | 出碼 |
| --- | --- | --- |
| `swift test`（完整） | `PASS`：3,095 項，3,070 通過、25 跳過、0 失敗 | 0 |
| `xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Release -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build` | `PASS` | 0 |
| `Scripts/verify-release-privacy.sh`（iPad 產物） | `PASS` | 0 |
| `Scripts/build-app-bundle.sh release` | `PASS` | 0 |
| `codesign --verify --deep --strict`（Mac 產物） | `PASS` | 0 |
| `Scripts/verify-release-privacy.sh`（Mac 產物） | `PASS` | 0 |

上方各處標為 `NOT RUN` 的完整測試與 Release 建置，以本節為準。實機目視仍為 `NOT RUN`。

## Muse 審查（2026-12-12）

結論 No blocker。處理：

| 項目 | 處理 |
| --- | --- |
| SF1 iPad 未實際編譯 | 已實際編譯：Claude 驗證節的 iPad `xcodebuild` Release 建置 `PASS`；`Apps/LumaHarborPad.swiftpm/Package.swift` 已宣告 `AdjustmentUI` 相依 |
| SF2 兩端 ratio 換算可能不同 | 查證：Mac `CropOverlayView.normalizedAspectRatio` 與 iPad `PadCropOverlayView.aspectRatio` 的換算逐行相同（`.original` 為 1、`.square` 為 `imageFrame.height / imageFrame.width`、`.custom` 為 `(width / height) * imageFrame.height / imageFrame.width`）。抽成共用函式留待後續 |
| SF3 單軸越過固定角落時另一軸主導 | 屬主導軸規則的刻意結果（以 Mac 行為為準）。新增 `testAspectLockedDragCrossingOneAxisFollowsTheDominantAxis` 釘住兩種情況：另一軸主導時沿該軸成長；越過的軸主導時落到最小尺寸 |
| NIT 1–4 | 不改：主導軸切換點的不連續屬 Mac 既有規則；極端比例已有 ratio 10 測試；iPad 字串契約受套件邊界限制；自由拖曳舊測試沿用 |
