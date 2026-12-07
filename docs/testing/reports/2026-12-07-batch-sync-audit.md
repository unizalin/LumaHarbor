# 批次同步與調整剪貼簿稽核

## 狀態

`DONE_WITH_CONCERNS`。Mac 明確同步已能搬移勾選的裁切與局部調整，並以一次「復原批次同步」還原所有成功寫入的目標。iPad App Copies 的批次讀寫已接到編輯器使用的文件儲存層。iPad 外接來源及自動同步的來源照片復原仍與規格有落差。

## Git 狀態

- 日期 2026-12-07。寫入者與工作樹擁有者為 Codex。沿用既有 `codex/batch-sync-audit`，無 upstream。
- 直接基底為 `codex/local-color-and-params` 的 `ceb8d7c906e5e7817b189e7e8fdcdfdf74f84c5e`。其父層候選為 `codex/mask-combination` 的 `0816ba9b776c0cc8083fd6882262e521d3fa259a`，本機 `origin/main` 為 `acac409e13194ffa3f120772eeb434a64c151f99`。
- 稽核起點 `HEAD` 為 `ceb8d7c906e5e7817b189e7e8fdcdfdf74f84c5e`，工作樹乾淨。已核對兩個上游驗證提交之後的差異均為協作紀錄及驗證報告。
- 受驗產品 `HEAD` 為 `d1904ce6fe3f3abbe9379702cd70f7353bf3edbc`，提交訊息為 `fix: preserve opted-in batch adjustments and undo`。產品提交比直接基底領先 1 筆、落後 0 筆，比本機 `origin/main` 領先 5 筆、落後 0 筆。其後的 `docs: record batch sync audit` 提交只包含本報告及 `CURRENT.md`。文件提交的完整 SHA 可由該分支的 Git 歷史取得。
- 所有提交留在本機。遠端 Git 查詢受環境的 DNS 限制，均以指定的本機 Git refs 核對祖先關係。

## 調整群組

「手勢服務」指 `beginGesture`／`commitGesture` 有收到來源前後值時的結果。「日常自動同步」指 Mac 與 iPad 面板實際接上的手勢。「明確同步」將剪貼簿套用到目前選取的其他照片。iPad 欄位規則與儲存結果須連同下方的外接來源限制一起閱讀。

| 調整群組 | 手勢服務 | 日常自動同步 | 明確同步（修正後） | 複製及貼上 |
| --- | --- | --- | --- | --- |
| 基本 | 同步 | 同步基本滑桿拖曳及 `resetAdjustment`。數值輸入與滴管各走單張提交 | 同步 | 有。色溫與色調使用各照片基準上的 LumaHarbor 偏移值 |
| 色調曲線 | 同步 | 同步曲線圖拖曳 | 同步，Composite、R、G、B 作為同一欄 | 有，完整四條曲線 |
| HSL | 同步 | HSL 滑桿未接自動同步 | 同步 | 有，八色各有色相、飽和度、明亮度 |
| 細節 | 同步 | 銳化及降噪滑桿未接自動同步 | 同步 | 有，包含銳化與亮度／色彩降噪 |
| 鏡頭 | 同步 | 鏡頭控制項未接自動同步 | 同步，整份鏡頭修正值 | 有。自動鏡頭修正仍依目標 RAW 解碼器支援而定 |
| 幾何／裁切 | 不同步 | 不同步 | 勾選「包含幾何調整」才同步。修正前一律略過 | 勾選才複製及貼上。涵蓋裁切、比例鎖定、旋轉、翻轉、拉正、透視及角點 |
| 局部調整／遮罩 | `localAdjustments` 不同步。`brushMasks` 有變動時同步 | 畫布筆劃、遮罩元件及局部滑桿未接自動同步。整張重設可同步清除獨立筆刷 | 勾選「包含局部調整」才同步兩個集合。修正前只傳獨立筆刷 | 勾選才複製及貼上。保留元件順序、運算、反轉及整份局部參數，包括色票、清晰度、去朦朧、銳化、降噪 |
| 污點修復 | 不同步 | 不同步 | 隨勾選的局部調整同步。修正前一律略過 | 隨勾選的局部調整複製及貼上，包含手動修復取樣點 |

- Mac `LibraryViewModel.copyAdjustments` 固定從當時的來源編輯狀態擷取相對於中性值變動的全域欄位。來源中性的欄位在目標上保留既有值。iPad `PadEditorToolbar` 呼叫 `PadAdjustmentClipboard.copying`，傳入初始值為 `AdjustmentFieldID.allCases` 的欄位集合，因此可用來源的中性值覆蓋目標全域欄位。兩端還會傳送存在感、分割色調、色彩分級、黑白、渲染／相機描述檔、暗角及顆粒。兩個空間群組的勾選預設關閉。明確選入中性幾何或空遮罩集合會清除目標的對應群組。
- 兩端的單張貼上都走 `EditorSession.pasteAdjustments`。套用全域 patch 後，再替換已勾選的空間群組。整次貼上是單一 Undo 步驟。批次明確同步使用上次複製的快照，之後修改目前照片或切換勾選也要重新複製才能改變要同步的值。
- `AdjustmentFieldID`、`AdjustmentPatchExtractionTests.testExtractingEveryFieldRoundTripsThroughApplication`、`EditorSessionPasteAdjustmentsTests` 及 `PadAdjustmentClipboardTests` 提供值層證據。自動同步入口以 `BasicAdjustmentPanel`、`CurveAdjustmentPanel` 與 `EditorSession` 的 begin/end 呼叫核對。[複製、貼上與同步規格 §6.2](../../superpowers/specs/2026-09-08-editor-workflow-ux-optimization.md#62-複製貼上與同步調整) · [iPad 多選規格 §7.4](../../superpowers/specs/2026-09-09-ipad-studio-rails-mac-feature-parity-design.md#74-多選同步與虛擬副本)

## 復原與異質照片

- `PASS` · 明確同步只寫入成功的目標。每張的前值各自存於交易中。回歸測試經真正的 `PhotoLibraryService` 寫入兩張合成 RAW 目標的 v5 sidecar，再讀回完整裁切、組合遮罩、污點修復、獨立筆刷及新增的局部參數。一次復原後，兩張各自恢復完整前值，來源維持複製時已完成的編輯。
- `PASS` · 同步可部分成功，復原會略過原先寫入失敗的目標。若目標後來改過本次同步欄位或空間群組，復原會保留該張並算入略過。不相干欄位的後續編輯可以保留。復原寫入失敗時可重試，兩端維持最近一筆批次交易。
- `FAIL` · 自動同步只用「復原批次同步」恢復其他成功寫入的照片。來源要另外使用編輯器的「復原」。筆刷清除的回歸測試驗證了這兩個步驟。目前自動同步與「一次復原包括目前照片及其他目標」的設計規格不一致。[批次編輯與批次復原規格 §6.9](../../superpowers/specs/2026-09-02-awayphotoraweditor-parity-design.md#69-批次編輯與批次復原)
- `PASS` · 混合 RAW／JPEG 的圖庫掃描測試使用 S1–S4，S4 為合成 JPEG 副檔名項目。預設候選清單只收 RAW，圖庫不會形成 RAW＋JPEG 混合選取。iPad 文件匯入也使用同一 RAW 候選清單。同步服務本身只收照片 ID 及調整值，沒有檔案格式或尺寸判斷。
- `PASS` · 兩種合成尺寸 6000 × 4000 及 4000 × 3000 使用相同的 0.5 × 0.5 裁切得到 3000 × 2000 及 2000 × 1500。批次同步保留裁切矩形的正規化分數及比例鎖定欄位，渲染按目標尺寸執行。兩張輸出比例各自取決於目標長寬比。
- `PASS` · 組合遮罩等值傳入兩張 v5 sidecar。局部遮罩與污點修復座標相對於目標的幾何處理後畫面，獨立筆刷點則相對於來源畫面座標系，經目標的幾何轉換。主體／背景遮罩依目標影像分割，亮度及色彩範圍依目標像素運算。相同參數可能落在不同主體或覆蓋不同畫面比例。跨長寬比的實拍視覺對照為 `NOT RUN`。

## 修正與剩餘風險

1. 明確同步漏傳已勾選的幾何和 `localAdjustments`。兩端現已轉交剪貼簿的空間資料。批次交易記錄各張圖的空間前值，並在復原前比對後值。測試涵蓋顯式空集合、污點修復、組合遮罩與五個新局部欄位，以及復原時保護後續裁切編輯。
2. 只有 `brushMasks` 變動時，服務會寫入目標，但 Mac 與 iPad 原先只按全域欄位判定是否保留復原交易。現在也識別獨立筆刷變動。
3. iPad App Copies 原先透過圖庫投影的合成根目錄讀寫目標，重開照片時編輯器則讀 `PhotoDocumentStore`。批次同步與復原現按文件 ID 讀寫同一個文件儲存層。證據為接線契約測試、既有文件儲存測試及 iPad Release 編譯。實機重開驗收為 `NOT RUN`。
4. iPad 外接來源仍為 `FAIL`。圖庫批次使用掃描取得的 `PhotoID` 和可攜 sidecar，編輯器開啟外部資產後改用獨立文件 ID 和文件 sidecar。批次存檔成功因此不能證明重開後載入同一筆調整，來源也可能因兩個 ID 互異而未從批次目標排除。修正需先釐清兩邊既有編輯的權威與保留方式。
5. Sidecar schema 保持 v5。舊 v5 缺少 `components` 或五個局部欄位時會解碼為 `nil`。較舊的 App 若重寫新版 v5，仍可能丟掉它未識別的欄位。

## 建議

**需要「選擇同步群組」對話框。** 日常處理曝光、HSL 或降噪時，使用者需要保留其他照片個別做過的全域調整。Mac 的稀疏複製依來源非中性欄位決定，iPad 則會帶入中性值，兩者都缺少按群組決定覆蓋範圍的操作。建議讓使用者從目前照片選群組並確認目標張數，裁切、局部遮罩與污點修復預設取消勾選。Adobe 的 Sync Settings 可挑選明確同步的設定，而 Auto Sync 另外處理互動中的變更。本次只交付稽核與上述修正。[Adobe Lightroom Classic 同步說明](https://helpx.adobe.com/lightroom-classic/desktop/process-and-develop-photos/develop-module-options.html) · [Adobe 剪貼設定說明](https://helpx.adobe.com/uk/lightroom-classic/desktop/help/copy-paste-settings.html)

## 變更檔案

- `Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadAppServices.swift`
- `Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadBatchAdjustmentCoordinator.swift`
- `Sources/LumaHarborApp/ViewModels/LibraryViewModel.swift`
- `Sources/PhotoLibraryCore/Batch/BatchAdjustmentSyncService.swift`
- `Tests/AdjustmentUITests/PadBatchContractTests.swift`
- `Tests/LumaHarborAppTests/AdjustmentClipboardWorkflowTests.swift`
- `Tests/LumaHarborAppTests/BatchAdjustmentGestureIntegrationTests.swift`
- `Tests/PhotoLibraryCoreTests/BatchAdjustmentSyncServiceTests.swift`
- `docs/coordination/CURRENT.md`
- `docs/testing/reports/2026-12-07-batch-sync-audit.md`

## 驗證

arm64、macOS 26.7.4、Xcode 27.2。記錄保存在本機忽略目錄 `.build/batch-sync-evidence/`。

| 命令 | 出碼 | 結果 |
| --- | ---: | --- |
| `swift test --filter 'testSyncOptedInCropAndCombinedLocalAdjustmentsAndUndoOnEveryTarget\|testBrushOnlyResetKeepsTheBatchTransactionUndoable'` | 1 | `FAIL`，修正前重現兩項缺陷。2 項測試共 8 個失敗斷言，0 跳過。 |
| `swift test --filter 'AdjustmentClipboardWorkflowTests\|BatchAdjustmentGestureIntegrationTests\|BatchAdjustmentSyncServiceTests\|PadBatchContractTests\|PadAdjustmentClipboardTests\|EditorSessionPasteAdjustmentsTests\|AdjustmentPatchExtractionTests\|SidecarMaskCombinationTests\|LocalMaskCombinationTests'` | 0 | `PASS`。空間群組與筆刷交易修正後第一輪重點測試共 88 項，0 跳過、0 失敗。 |
| `swift test --filter testAppCopyBatchReadsAndWritesUseTheEditorsDocumentStore` | 1 | `FAIL`，修正前重現 App Copies 缺少文件儲存接線。1 項測試有 4 個失敗斷言，0 跳過。 |
| `swift test` | 0 | `PASS`。2,838 項，2,828 通過，10 跳過，0 失敗。五項新增回歸及接線測試全數通過。 |
| `LUMAHARBOR_SCRATCH_PATH=.build/batch-sync-mac Scripts/build-app-bundle.sh release` | 0 | `PASS`。Mac Release。 |
| `xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Release -destination 'generic/platform=iOS' -derivedDataPath .build/batch-sync-ipad -jobs 4 CODE_SIGNING_ALLOWED=NO build` | 0 | `PASS`。iPad 未簽章 Release。 |
| `Scripts/verify-release-privacy.sh build/LumaHarbor.app` | 0 | `PASS`。 |
| `Scripts/verify-release-privacy.sh .build/batch-sync-ipad/Build/Products/Release-iphoneos/LumaHarborPad.app` | 0 | `PASS`。 |
| `codesign --verify --deep --strict build/LumaHarbor.app` | 0 | `PASS`。Mac ad-hoc 簽章。 |
| `git diff --check`、`git diff --cached --check` | 0 | `PASS`。新增行另以隱私腳本掃描。 |
| `git ls-remote origin refs/heads/main` | 128 | `FAIL`。環境無法解析遠端主機。 |

- `SKIPPED` 10 項。6 項選用效能或 ABBA 測試、3 項選用 Lightroom XMP 素材庫測試、1 項選用 TIFF 輸出測試。
- `NOT RUN`。Mac 與實體 iPad 互動、裝置重開與視覺驗收、不同長寬比的實拍遮罩對照、實際 Lightroom 端到端比對。本次依 Adobe 文件核對工作流程。

## 工作樹與下一步

產品及驗證文件提交後工作樹乾淨。下一步釐清 iPad 外接來源的編輯權威，並用 S1、S2 在 iPad 驗證明確同步、重開及復原均讀回同一份調整。所有整合與發布操作維持待授權。
