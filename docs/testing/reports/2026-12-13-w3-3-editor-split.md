# W3-3 `EditorSession` 拆檔第一步

- 分支 `codex/w3-3-editor-split`，基準 `75d4f69bd5b2e81be9a4540270a946c3b6148ca9`。
- 受驗程式碼提交 `abb8a378d2c58478b4123b8413521526c1727baa`。以下驗證均在該提交的工作樹執行，報告另行提交。
- 依原本的 10 個 `MARK` 搬移方法及計算屬性。主檔保留儲存屬性、巢狀型別、初始化、解構及第一個 `MARK` 之前的成員。擴充宣告繼承 `EditorSession` 的 `@MainActor` 隔離，`nonisolated` 宣告差異為 0。

## 檔案與提交

以下 Swift 檔案均位於 `Sources/EditorCore/`，行數以 `wc -l` 計算。新增檔案的拆分前行數計為 0。

| 檔案 | 原 `MARK` | 拆分前 | 拆分後 | 提交 |
| --- | --- | ---: | ---: | --- |
| `EditorSession.swift` | 主檔 | 2,409 | 619 | 隨各段提交 |
| `EditorSession+Opening.swift` | Opening | 0 | 154 | `81a557b` |
| `EditorSession+Editing.swift` | Editing | 0 | 240 | `8c3a2e9` |
| `EditorSession+BrushCoverage.swift` | iPad adjustment-brush coverage preview | 0 | 82 | `e4d37ba` |
| `EditorSession+BrushGestures.swift` | Adjustment brush gestures | 0 | 305 | `c1c1914` |
| `EditorSession+Presets.swift` | Presets | 0 | 110 | `caa25ae` |
| `EditorSession+Snapshots.swift` | Snapshots & Professional Preview | 0 | 217 | `f1eefb9` |
| `EditorSession+WhiteBalance.swift` | White balance eyedropper | 0 | 365 | `d37b67b` |
| `EditorSession+Preview.swift` | Preview | 0 | 180 | `3eac4f2` |
| `EditorSession+Histogram.swift` | Histogram | 0 | 47 | `7340d3d` |
| `EditorSession+Saving.swift` | Saving | 0 | 139 | `abb8a37` |
| **合計** | | **2,409** | **2,458** | |

移除各擴充檔的匯入及外層宣告，再按原始順序拼回主檔後，逐行比對只出現下列 83 項存取權限調整。方法本體、參數、回傳型別及段內順序一致。主檔剩餘 `MARK` 數量為 0。

## 原始碼字串測試

搬移前以 `git grep -n -F 'EditorSession.swift' -- Tests Apps` 搜尋，出碼 0。唯一命中是 `EditorWorkflowUXContractTests.testEditorSessionExposesCompareModeAndClampedWipePosition` 上方的 W1-5 註解。該測試已經直接呼叫 `EditorSession`，檢查比較模式型別、尚未開圖時的比較限制與分隔線界限。這輪需轉換的原始碼字串測試為 0 項，測試檔改動為 0。

## 存取權限調整

主檔共 63 個宣告。所有放寬的權限均止於 `EditorCore` 模組內。

- `private(set)` → `internal(set)`（21 個公開屬性）。`photo`、`sourceURL`、`originalImage`、`focusLocation`、`adjustmentRevision`、`whiteBalanceCapability`、`whiteBalanceDiagnostic`、`eyedropperIssue`、`isBrushMaskPreviewVisible`、`brushMaskPreviewImage`、`compareMode`、`wipePosition`、`toolMode`、`selectedAdjustmentIdentity`、`selectedBrushMaskID`、`snapshots`、`comparisonSnapshot`、`whiteBalanceBaseline`、`isCommittingBrushMaskGesture`、`presetPreviewDiagnostics`、`previewRenderFailureMessage`。
- `private(set)` → `internal` setter（1 個模組內屬性）。`focusLocationLoadsSettled`。
- `private` → `internal`（33 個儲存成員）。`interruptedGestureDelay`、`focusLocationTask`、`selectedLocalMaskComponentID`、`history`、`batchUndoActions`、`lastSavedAdjustments`、`saveOperationGeneration`、`services`、`eventTask`、`settleTask`、`autosaveTask`、`histogramTask`、`originalRenderTask`、`previewSubmissionTask`、`isReadOnlyLibrary`、`lastDisplayedGeneration`、`editRevision`、`eyedropperCandidateRevision`、`eyedropperCandidatePhotoID`、`eyedropperCandidateDiagnostic`、`committedWhiteBalanceDiagnostic`、`activeEyedropperContext`、`eyedropperRefinementTask`、`requiresFreshEyedropperGesture`、`displayedFrameContext`、`activeBrushMaskGesture`、`activeBrushMaskPreviewRequest`、`previewedPresetAdjustments`、`previewedEyedropperAdjustments`、`continuousEdit`、`previewIntentVersion`、`orderedSnapshotWrites`、`snapshotWrites`。
- `private` → `internal`（3 個巢狀型別）。`FrameContext`、`ActiveBrushMaskGesture`、`SnapshotWrite`。這也讓其既有成員與合成的 memberwise initializer 可在模組內使用。
- `fileprivate` → `internal`（5 個成員）。`BrushMaskGestureSettings.validated()`、`BrushMaskGestureContext.id`、`BrushMaskGestureContext.init(photoID:revision:mapping:settings:id:)`、`EditorSession.EyedropperSamplingContext.id`、`EditorSession.EyedropperSamplingContext.request`。後兩者的變更也使合成的 `EyedropperSamplingContext.init(photoID:revision:generation:id:request:)` 可在白平衡擴充檔呼叫。

其餘 20 項是擴充檔內被其他檔案呼叫的 `private` → `internal` 方法。只在同一擴充檔使用的 helper 保持 `private`。

| 擴充檔 | 放寬的方法 |
| --- | --- |
| `EditorSession+BrushCoverage.swift` | `resetBrushMaskPreviewState()`、`invalidateBrushMaskPreviewImage()` |
| `EditorSession+BrushGestures.swift` | `invalidateEyedropperInteraction()` |
| `EditorSession+Snapshots.swift` | `saveErrorAlert(for:)`、`userMessage(for:)`、`applying(_:mode:)` |
| `EditorSession+WhiteBalance.swift` | `refreshWhiteBalanceDiagnostic()`、`resolveNewTemperature(_:)`、`restoreAuthoritativePreview(rerenderOnlyDisplayedPreview:settleImmediately:)`、`advanceAdjustmentRevision(notifyObservers:)`、`didChangeAdjustments(notifyAdjustmentObservers:settlePreviewImmediately:)`、`refreshUndoState()` |
| `EditorSession+Preview.swift` | `requestInteractivePreview(dragTick:)`、`refreshPreview(settleImmediately:)`、`scheduleSettledPreview(immediately:)`、`renderOriginalReference()`、`startObservingPreviews(scheduler:)` |
| `EditorSession+Histogram.swift` | `scheduleHistogramComputation(for:generation:)` |
| `EditorSession+Saving.swift` | `scheduleAutosave()`、`cancelPendingWork()` |

## 驗證

| 命令 | 出碼 | 結果 |
| --- | ---: | --- |
| `swift test` | 0 | `PASS`。7 套 XCTest 共 3,233 項，3,208 通過、25 跳過、0 失敗。比較模式的型別與行為契約通過。 |
| `swift build --target EditorCore` | 0 | `PASS`。10 個段落提交各編譯一次。 |
| `LUMAHARBOR_SCRATCH_PATH="$PWD/.build/w3-3/mac-release" Scripts/build-app-bundle.sh release` | 0 | `PASS`。Mac Release App bundle。 |
| `codesign --verify --deep --strict build/LumaHarbor.app` | 0 | `PASS`。Mac ad hoc 簽章。 |
| `Scripts/verify-release-privacy.sh build/LumaHarbor.app` | 0 | `PASS`。Mac 發行產物隱私掃描。 |
| `xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Release -destination 'generic/platform=iOS' -derivedDataPath "$PWD/.build/w3-3/ipad-release" -clonedSourcePackagesDirPath "$PWD/.build/w3-3/ipad-source-packages" -disablePackageRepositoryCache -jobs 4 CODE_SIGNING_ALLOWED=NO build` | 0 | `PASS`，`BUILD SUCCEEDED`。編譯含全部擴充檔的 `EditorCore` 並產出未簽章通用 iOS Release。 |
| `Scripts/verify-release-privacy.sh .build/w3-3/ipad-release/Build/Products/Release-iphoneos/LumaHarborPad.app` | 0 | `PASS`。iPad 發行產物隱私掃描。 |
| `python3 .build/w3-3/check-layout.py` | 0 | `PASS`。逐行比對重組的主檔與原始檔，並核對 10 個段落及 actor 宣告。 |
| `awk '/\/\/ MARK:/ { print; found = 1 } END { exit found }' Sources/EditorCore/EditorSession.swift` | 0 | `PASS`。無輸出，主檔沒有剩餘的 `MARK`。 |
| `git diff --check`、`git diff --check 75d4f69..HEAD` | 0、0 | `PASS`。 |


- `SKIPPED` 25 項。16 項需私有 RAW，3 項需私有 Lightroom XMP，6 項需明確啟用效能驗收。
- `NOT RUN` 為 Mac／iPad 安裝、啟動及實機操作。這輪的裝置驗證範圍是 Release 建置。
- 首次試編 Opening 時，`swift build --target EditorCore` 出碼 1，原因是模組內可見的 `displayedFrameContext` 仍使用 `private` 型別。將 `FrameContext` 放寬為 `internal` 後才提交。表內為各段提交前的通過結果。
- Release 建置仍顯示未改動檔案的 Swift 警告，包含 `PhotoDocumentStore.swift` 與 `AdjustmentNativeTextField.swift` 的隔離警告，以及 `LocalAdjustmentsPanel.swift` 的捕獲警告。拆分後的檔案沒有編譯警告。
- 本機 `origin/main` 指向指定基準。向遠端執行 `git ls-remote origin refs/heads/main` 時，環境無法解析 GitHub 主機，出碼 128。
- 測試與建置紀錄位於 Git 忽略的 `.build/w3-3/`。新增的 Git 文字經檢查，未命中私人絕對路徑或私鑰樣式。
