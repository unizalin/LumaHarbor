# 原始碼字串測試轉換第一批（W1-5）

- 日期：2026-12-11
- 分支：`claude/w1-string-tests`，基準 `origin/main` `0b01ec0`
- 寫入者：Claude；審查：Muse
- 計畫：`docs/superpowers/plans/2026-12-11-next-wave.md` W1-5；背景見 `docs/superpowers/plans/2026-12-10-next-opportunities.md` 第 3.3 節
- 範圍：只改 `Tests/`，沒有改產品碼、`CURRENT.md` 或 `LocalAdjustmentRenderer` 相關測試

## 結論

範圍內共 60 個測試方法讀取目標檔的原始碼文字。其中：

- 完整轉換 3 個（改成行為或型別契約測試，不再讀原始碼）。
- 部分轉換 1 個（模型那一半改為行為測試，並新增 1 個行為測試；視圖那一半仍是字串檢查）。
- 保留 56 個，原因分兩類：iPad App 目標無法從根套件測試匯入（24 個），以及 Mac SwiftUI 視圖的接線只存在 `private` 的 `body`／計算屬性內，沒有產品端可測入口（32 個）。

對後續重構的影響：

- W3-3（`EditorSession` 拆檔）：唯一讀 `Sources/EditorCore/EditorSession.swift` 的測試已轉換。拆檔後不會再因檔案位置失敗。
- W2-3（`CropDragMath` 搬到共用模組）：唯一以路徑讀 `CropDragMath.swift` 的測試已改為型別契約（改名為 `testCropTypesKeepTheShapesEditorViewUses`）。搬移後這個測試只需補 `import`，屬編譯期錯誤，不會靜默失敗。另外 `testCropOverlayViewRoutesEveryDragThroughEditorSessionUpdateAdjustments` 仍是字串測試，讀 `CropOverlayView.swift` 檢查呼叫端文字 `CropDragMath.updatedCrop(`：補 `import` 對它無效；W2-3 若保留型別與方法名稱、且呼叫不改寫成模組限定名稱（例如 `SharedModule.CropDragMath.updatedCrop(`），它才會繼續通過，否則需同步改這個字串。`PadCropOverlayView` 的 44 pt 與 L10n 字串測試，只要 W2-3 不改這兩段文字就不受影響。

## 盤點方法

在 `Tests/` 搜尋載入下列檔案的測試方法：`EditorSession.swift`、預設集（`PresetBrowserView`、`PresetLibraryViewModel`、`PadEditorPresetViews`、`PadPresetLibrary`）、匯出表單（`BatchExportSheet`、`ExportSheet`、`PadEditorExportViews`）、裁切（`CropDragMath`、`CropOverlayView`、`PadCropOverlayView`）。只在註解或斷言訊息提到檔名、或已經用型別做行為測試的檔案（例如 `PresetWorkflowTests`、`CropDragMathTests`、`SettingsViewContractTests`、`AppThemeTests`）不算。`PresetLibraryViewModel.swift` 沒有任何測試以原始碼文字讀取。

| 測試檔 | 範圍內方法數 |
| --- | ---: |
| `Tests/LumaHarborAppTests/EditorWorkflowUXContractTests.swift` | 2 |
| `Tests/LumaHarborAppTests/CropOverlayContractTests.swift` | 4 |
| `Tests/LumaHarborAppTests/PresetBrowserFoundationContractTests.swift` | 5 |
| `Tests/LumaHarborAppTests/BatchExportSheetContractTests.swift` | 13 |
| `Tests/LumaHarborAppTests/ExportSheetContractTests.swift` | 14 |
| `Tests/AdjustmentUITests/PadPresetContractTests.swift` | 13 |
| `Tests/AdjustmentUITests/PadEditorExportContractTests.swift` | 2 |
| `Tests/AdjustmentUITests/PadEditorCompositionContractTests.swift` | 1 |
| `Tests/LumaHarborAppTests/CrossDeviceParityVerificationTests.swift` | 6 |
| 合計 | 60 |

## 轉換對照表

| 原測試 | 新測試 | 保護的行為 |
| --- | --- | --- |
| `EditorWorkflowUXContractTests.testEditorSessionExposesCompareModeAndClampedWipePosition`：讀 `EditorSession.swift`，找 `enum CompareMode`、三個 `case`、`func setCompareMode`、`func setWipePosition`、`minimumWipePosition`、`maximumWipePosition` 字串 | 同名，型別與行為契約：對 `EditorSession.CompareMode` 做窮舉 `switch`（增減 case 會編譯失敗）；新 `EditorSession` 預設 `.single`；`setCompareMode` 以函式參照固定簽章，沒有照片時切到 `.sideBySide`／`.verticalWipe` 會被拒絕、維持 `.single`；`0 < minimumWipePosition < maximumWipePosition < 1`；`setWipePosition(0.3)` 保持 0.3、`-1` 夾到最小、`2` 夾到最大 | 比較模式剛好三種，比較 API 存在，分隔線位置會被夾在合理範圍。進入並排與分割比較的正向路徑仍由 `EditorSessionCompareModeTests` 覆蓋 |
| `CropOverlayContractTests.testEveryNewCropSourceFileExists`：以路徑讀 `AspectFitRect.swift`、`CropDragMath.swift`、`CropOverlayView.swift`，只檢查非空 | 改名為 `testCropTypesKeepTheShapesEditorViewUses`（舊名描述的是檔案存在，已不符內容），型別契約：呼叫 `AspectFitRect.fitting`（200×100 放進 400×400 得完整矩形 `(0, 100, 400, 200)`）；以函式參照固定 `CropDragMath.updatedCrop(base:handle:translation:imageFrameSize:normalizedAspectRatio:)` 簽章並驗證零位移 `.move` 不改裁切；以 `editor:imageFrame:` 建立 `CropOverlayView` | 裁切三個型別存在，且具備 `EditorView` 使用的形狀；不再綁定檔案位置 |
| `PresetBrowserFoundationContractTests.testCopyDestinationNeverOffersBuiltInAsATarget`：找 `case .builtIn: return .mine` 字串 | 同名，行為：對 `hasLibraryScope` 兩種值，`PresetCopyDestination.destination(for: .builtIn, …)` 都是 `.mine`；對 `PresetScopeKind.allCases` 每一種來源都不會回傳 `.builtIn` | 內建預設集只能複製到「我的預設集」；任何範圍都不會把「內建」當成複製目的地 |
| `EditorWorkflowUXContractTests.testBatchExportMakesRejectInclusionAnExplicitChoice`：讀 `BatchExportSheet.swift` 與 `LibraryViewModel.swift`，其中模型端找 `includeRejected \|\| $0.flag != .reject` 字串 | 部分轉換：移除 `LibraryViewModel.swift` 字串斷言；新增 `testBatchExportExcludesRejectedPhotosByDefault`（新 `LibraryViewModel` 的 `includeRejectedInBatchExport` 為 `false`）；篩選行為本來就由 `ExportOptionsWiringTests.testBatchExportExcludesRejectedPhotosUnlessExplicitlyIncluded` 實際跑批次匯出驗證。表單上的 `Include rejected photos` 開關仍是字串檢查 | 批次匯出預設排除退件照片，只有使用者明確開啟才包含 |

## 保留項目與原因

### A. iPad App 目標無法從根套件測試匯入（24 個）

`Apps/LumaHarborPad.swiftpm` 是獨立套件，根 `Package.swift` 的測試目標無法 `import` 它的型別。不改產品碼就沒有可呼叫的入口，因此保留：

- `PadPresetContractTests`：13 個（讀 `PadPresetLibrary.swift` 6 個、`PadEditorPresetViews.swift` 7 個）。
- `PadEditorExportContractTests`：`testBatchExportShowsProgressUntilTheQueueReturns`、`testBatchExportReportsTotalAndSkippedAndExplainsAnEmptyBatch`。
- `CropOverlayContractTests`：`testIPadCropHandlesKeepA44PointTouchTarget`、`testIPadCropHandleAccessibilityLabelsAreLocalized`。
- `CrossDeviceParityVerificationTests`：6 個（`padEditorSource()` 合併含 `PadEditorPresetViews.swift` 的 9 個 iPad 檔）。
- `PadEditorCompositionContractTests.testFocusedEditorSourcesArePresentAndInTheXcodeTarget`：本來就是檢查檔案存在且列在 `project.pbxproj`，意圖就是檔案路徑與 Xcode 目標成員，不適合改成行為測試。

合計：13 + 2 + 2 + 6 + 1 = 24。

### B. Mac SwiftUI 視圖接線沒有可測入口（32 個，另有 1 個部分轉換的殘留）

下列測試保護的是「視圖 `body` 有沒有呈現某個控制項、標籤或呼叫某個 view model 方法」。這些邏輯都在 `private var`／`private func` 或 `body` 內，沒有 `internal` 的靜態函式或模型可呼叫：

- `BatchExportSheetContractTests`：13 個（選項標籤、`private var options: MacExportOptions` 組裝、命名範本與檔名衝突選擇器、`.ask` 停用開始、浮水印控制、`presentBatchExportPanel`、逐檔列、六種狀態圖示、失敗訊息、總計、取消、關閉）。
- `ExportSheetContractTests`：14 個（同上的單張匯出版本，另含 RAW 安全說明、`exportState` 進行中與完成狀態、`private var watermark` 的空白文字防護、略過狀態）。
- `PresetBrowserFoundationContractTests`：4 個（內建預設集的選單不提供重新命名／編輯／刪除、`Edit…` 入口開啟 `EditPresetSheet`、`private var sourceBadge` 的來源標籤、備份與還原入口）。
- `CropOverlayContractTests.testCropOverlayViewRoutesEveryDragThroughEditorSessionUpdateAdjustments`：拖曳手勢在 `private func dragGesture(for:)` 內。裁切數學本身已由 `CropDragMathTests` 做行為測試。
- 部分轉換那一個的表單開關（見對照表；該方法計入轉換，不計入保留）。

合計：13 + 14 + 4 + 1 = 32。A 類 24 個加 B 類 32 個，保留 56 個。

### 試過但放棄的做法

把 `BatchExportSheet` 放進 `NSHostingView` 與隱藏視窗，想從 macOS 無障礙樹讀控制項標籤。測試行程沒有輔助技術用戶端時，SwiftUI 不建立無障礙子元素，整棵樹只有一個空的 `AXGroup`，因此不可行。探針測試沒有提交。

## 後續建議（不在本項範圍）

- 若要再降低 B 類，需要產品端把邏輯抽成可測的 `internal` 型別，例如把 `MacExportOptions` 的組裝與浮水印防護抽成 `ExportSheetOptionsModel`，兩張 Mac 匯出表單共用；這正好也是 next-opportunities 3.1 節「Mac 兩張表單約 140 行逐字重複」的整理方向。
- A 類要轉換，需要把 iPad 的資料層（例如 `PadPresetLibrary`）搬到根套件的共用模組，與 3.1 節「預設集資料層抽到共用 view model」同一件事。

## Muse 審查

結論 No blocker，沒有 SHOULD-FIX，6 項 NIT，處理如下：

1. 裁切型別契約測試改名為 `testCropTypesKeepTheShapesEditorViewUses`，註解保留舊名以便追溯。
2. `AspectFitRect.fitting` 改為斷言完整矩形（含原點）。
3. 比較模式：`EditorSessionCompareModeTests` 已測切到 `.sideBySide`／`.verticalWipe`（有可比內容時）；本測試另補沒有照片時這兩種模式會被拒絕的斷言，空實作不再能通過。
4. `includeRejectedInBatchExport` 是 `LibraryViewModel` 的 `@Published var`，不是 `@AppStorage` 或 `UserDefaults`，不會受其他測試殘留狀態影響。
5. 以 `grep -rn` 重新核對：`Tests/` 中 `EditorSession.swift` 只剩新測試的註解；`CropDragMath.swift` 與 `PresetLibraryViewModel.swift` 都沒有出現。三句說法成立。
6. 已修正 W2-3 段落：補 `import` 只適用於型別契約測試，`CropOverlayView` 的呼叫端字串測試另需注意。

## 驗證

| 項目 | 命令 | 出碼 | 結果 |
| --- | --- | ---: | --- |
| 前測（`0b01ec0`，未改動） | `swift test` | 0 | 3,025 項：3,001 通過、24 跳過、0 失敗 |
| 後測 `d770f3c` | `swift test` | 0 | 3,026 項：3,002 通過、24 跳過、0 失敗 |
| 後測（處理 Muse NIT 後） | `swift test` | 0 | 3,026 項：3,002 通過、24 跳過、0 失敗 |

- 測試總數 +1：新增 `testBatchExportExcludesRejectedPhotosByDefault`；`testEveryNewCropSourceFileExists` 改名，其餘轉換保留原方法名稱，數量不變。
- 24 個跳過與前測相同，都不在本次改動的檔案內。
- 已確認轉換後的 3 個方法不再讀任何原始碼檔；`Tests/` 中已沒有測試讀 `Sources/EditorCore/EditorSession.swift`，也沒有測試以路徑讀 `CropDragMath.swift`。
- 只改測試，依合併規則不需重建或安裝 Mac／iPad App。
