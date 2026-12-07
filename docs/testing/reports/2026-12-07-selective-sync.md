# 選擇性調整同步驗證

## 狀態

`DONE_WITH_CONCERNS`。四項實作均已提交至本機工作分支。自動驗證及雙端 Release 建置已完成。Mac 與實體 iPad 的互動驗收為 `NOT RUN`。

## Git 狀態

- 日期為 2026-12-07。Codex 沿用 `codex/selective-sync` 工作樹。
- 直接基底為 `codex/batch-sync-audit` 的 `d0bb6a74dd5dcca52e9da78b1d064b8da9d1ee8f`，依序疊在 `codex/local-color-and-params` 的 `ceb8d7c906e5e7817b189e7e8fdcdfdf74f84c5e`、`codex/mask-combination` 的 `0816ba9b776c0cc8083fd6882262e521d3fa259a`，及 `origin/main` 的 `acac409e13194ffa3f120772eeb434a64c151f99`。
- 初始化時 HEAD 等於直接基底，工作樹乾淨。此分支未設定遠端追蹤分支。
- 受驗產品 HEAD 為 `bcbc537da8647d767e19195f1342cc635a1ad4e2`。產品 HEAD 比直接基底領先 4 筆、落後 0 筆，比 `origin/main` 領先 10 筆、落後 0 筆。後續一筆文件提交記錄本報告與 `CURRENT.md`。提交留在本機。

## 變更

- `e1eb93e65dc1806066b7243f7868c8fa1510f2ac`。統一 iPad 外接來源的本機調整儲存與遷移。
- `a6f028d1f0051f0bcb8b7871054eb367650109c1`。在同一步復原自動同步來源與目標。
- `2fa48e676e6c548bfdceeab4a3cd52b950a0d62a`。接上進階調整滑桿的自動同步。
- `bcbc537da8647d767e19195f1342cc635a1ad4e2`。加入跨平台群組對話框、剪貼簿與掃描識別備份。

### iPad 外接來源的編輯儲存

iPad 使用掃描所得的 `PhotoID` 指向 App 內的 v5 sidecar。文件記錄仍持有 RAW 書籤和文件 ID，並以可選欄位綁定掃描 ID。圖庫批次、編輯器開啟與儲存、自動同步復原及明確批次復原都沿用該 ID 的調整。iPad 匯出從目前編輯器狀態取得調整，因此重開後的匯出會採用同一來源。縮圖顯示 RAW 預覽，圖庫徽章讀取由該 sidecar 更新的索引。重新掃描時會還原這份編輯狀態，可攜 manifest 缺失時以本機備份維持既有掃描 ID。

首次存取會比較可攜 sidecar 與匹配的舊文件 sidecar。以 `modifiedAt` 選較新調整，時間相同時以檔案修改時間判定。中性設定也能成為最新結果。快照依 ID 合併，重複 ID 優先採用較新 sidecar 內容。兩份舊 sidecar 都保留在原處，遷移測試逐位元組比較原檔，並覆蓋兩種新舊順序。可攜評等、旗標與關鍵字留在原 sidecar。Mac 沿用原本的可攜編輯儲存。

### 自動同步和復原

起始手勢固定來源和選取範圍。提交比對手勢前後欄位。Mac Cmd-Z 與 iPad 編輯器 Undo 都在來源的同一歷程步驟觸發目標復原。成功寫入的目標逐張比對本次同步後值，目標後續修改同一欄位時略過，其他欄位的後續修改予以保留。若正在開啟的目標有待存編輯，明確的「復原批次同步」會在比對前先完成寫入。

HSL、銳化、亮度與色彩降噪、鏡頭修正、暗角、顆粒、紋理、清晰度及去朦朧使用相同手勢流程。鏡頭修正沿用現有的單一調整欄位。幾何、局部遮罩、遮罩元件、污點修復與獨立筆刷只參與明確同步。

### 同步設定與剪貼簿

Mac 圖庫工具列、Mac 編輯器調整選單及 iPad 批次工具列提供「同步設定…」。iPad 編輯器也有同一入口。圖庫表單可從選取照片中指定來源，編輯器以目前照片為來源。複製、貼上與明確同步共用十組勾選、全部勾選與全部取消勾選。八個全域群組預設勾選，裁切／幾何及局部調整預設關閉。每台裝置在確認時記住選擇。貼上可從已複製的群組再選子集。

已勾選群組套用來源的完整值，包括中性值及空遮罩集合。未勾選群組保留目標原值。HSL／色彩也包含分割色調、色彩分級、黑白與描述檔。明確同步透過「復原批次同步」一次還原各成功目標的原值。新增字串提供八語。

### 變更檔案

- `Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadAppServices.swift`
- `Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadBatchAdjustmentCoordinator.swift`
- `Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorToolbar.swift`
- `Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorView.swift`
- `Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadLibraryGrid.swift`
- `Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadLibraryView.swift`
- `Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadRootView.swift`
- `Sources/AdjustmentUI/AdjustmentSettingsSheet.swift`
- `Sources/AdjustmentUI/AdjustmentSyncGroup.swift`
- `Sources/AdjustmentUI/ColorAdjustmentPanel.swift`
- `Sources/AdjustmentUI/DetailAdjustmentPanel.swift`
- `Sources/AdjustmentUI/EffectsAdjustmentPanel.swift`
- `Sources/AdjustmentUI/GeometryAdjustmentPanel.swift`
- `Sources/AdjustmentUI/PadAdjustmentClipboard.swift`
- `Sources/AdjustmentUI/PresenceAdjustmentPanel.swift`
- `Sources/EditorCore/EditorDependencies.swift`
- `Sources/EditorCore/EditorSession.swift`
- `Sources/EditorCore/LibraryBrowserDependencies.swift`
- `Sources/EditorCore/PhotoDocumentEditor.swift`
- `Sources/Localization/Resources/de.lproj/Localizable.strings`
- `Sources/Localization/Resources/en.lproj/Localizable.strings`
- `Sources/Localization/Resources/es.lproj/Localizable.strings`
- `Sources/Localization/Resources/fr.lproj/Localizable.strings`
- `Sources/Localization/Resources/ja.lproj/Localizable.strings`
- `Sources/Localization/Resources/ko.lproj/Localizable.strings`
- `Sources/Localization/Resources/zh-Hans.lproj/Localizable.strings`
- `Sources/Localization/Resources/zh-Hant.lproj/Localizable.strings`
- `Sources/LumaHarborApp/LumaHarborCommands.swift`
- `Sources/LumaHarborApp/Models/AdjustmentClipboard.swift`
- `Sources/LumaHarborApp/ViewModels/LibraryViewModel.swift`
- `Sources/LumaHarborApp/Views/InspectorView.swift`
- `Sources/LumaHarborApp/Views/LibraryGridView.swift`
- `Sources/LumaHarborApp/Views/RootView.swift`
- `Sources/PhotoLibraryCore/Batch/BatchAdjustmentSyncService.swift`
- `Sources/PhotoLibraryCore/Documents/PhotoDocument.swift`
- `Sources/PhotoLibraryCore/Documents/PhotoDocumentStore.swift`
- `Sources/PhotoLibraryCore/Index/PhotoIndexStore.swift`
- `Sources/PhotoLibraryCore/Model/EditHistory.swift`
- `Sources/PhotoLibraryCore/Service/PhotoLibraryService.swift`
- `Tests/AdjustmentUITests/PadAdjustmentClipboardTests.swift`
- `Tests/AdjustmentUITests/PadBatchContractTests.swift`
- `Tests/AdjustmentUITests/PadEditorCompositionContractTests.swift`
- `Tests/AdjustmentUITests/PadEditorExportContractTests.swift`
- `Tests/EditorCoreTests/LibraryBrowserSessionTests.swift`
- `Tests/EditorCoreTests/PhotoDocumentEditorLibraryOpenTests.swift`
- `Tests/LumaHarborAppTests/AdjustmentClipboardWorkflowTests.swift`
- `Tests/LumaHarborAppTests/BatchAdjustmentGestureIntegrationTests.swift`
- `Tests/LumaHarborAppTests/EditorWorkflowUXContractTests.swift`
- `Tests/PhotoLibraryCoreTests/BatchAdjustmentSyncServiceTests.swift`
- `docs/coordination/CURRENT.md`
- `docs/testing/reports/2026-12-07-selective-sync.md`

## 驗證

命令輸出保存在本機忽略目錄 `.build/selective-sync-evidence/`。樣本使用 S1–S6 代碼。

| 命令 | 出碼 | 結果 |
| --- | ---: | --- |
| `swift test --filter testIndexedExternalBatchSyncAndUndoReopenThroughEditor` | 1 | 修正前 `FAIL`。批次寫入後重開仍讀到舊曝光值。 |
| `swift test --filter 'testOneAutoSyncUndo'` | 1 | 修正前 `FAIL`。Cmd-Z 已復原來源，目標仍保留同步值。 |
| `swift test --filter testIndexedExternalEditsKeepTheirIDWhenThePortableManifestIsMissing` | 1 | 修正前 `FAIL`。缺失 manifest 時，重掃配發新 ID，編輯徽章及曝光值失去對應。 |
| `swift test --filter 'PhotoDocumentEditorLibraryOpenTests\|PadEditorCompositionContractTests\|PadEditorExportContractTests\|testBatchUndoKeepsTheOpenTargetsUnsavedEditToASyncedField'` | 0 | `PASS`。28 項，0 跳過、0 失敗。 |
| `swift test` | 0 | `PASS`。2,846 項，2,836 通過、10 跳過、0 失敗。 |
| `LUMAHARBOR_SCRATCH_PATH=.build/selective-sync-mac Scripts/build-app-bundle.sh release` | 0 | `PASS`。Mac Release。 |
| `xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Release -destination 'generic/platform=iOS' -derivedDataPath .build/selective-sync-ipad -jobs 4 CODE_SIGNING_ALLOWED=NO build` | 0 | `PASS`。未簽章 iPad Release。 |
| `Scripts/verify-release-privacy.sh build/LumaHarbor.app` | 0 | `PASS`。Mac Release。 |
| `Scripts/verify-release-privacy.sh .build/selective-sync-ipad/Build/Products/Release-iphoneos/LumaHarborPad.app` | 0 | `PASS`。iPad Release。 |
| `Scripts/verify-release-privacy.sh .build/selective-sync-evidence/added-lines.patch` | 0 | `PASS`。從直接基底起的新增內容。 |
| `codesign --verify --deep --strict build/LumaHarbor.app` | 0 | `PASS`。Mac ad-hoc 簽章。 |
| `plutil -lint -- Sources/Localization/Resources/*.lproj/Localizable.strings` | 0 | `PASS`。八個字串表。 |
| `git diff --check d0bb6a7`、`git diff --cached --check` | 0 | `PASS`。 |
| `git ls-remote origin refs/heads/main` | 0 | `PASS`。遠端 SHA 與本機整合基準一致。 |

- `SKIPPED`。6 項選用效能或 ABBA、3 項私有 Lightroom XMP 語料及 1 項 TIFF 參考輸出測試。
- 中間輪次的 `FAIL` 已修正。首次 iPad 建置出碼 65，缺少 Foundation 匯入及儲存到「照片」的狀態屬性。前兩次完整測試出碼 1，先發現西語詞條與英語相同，再發現兩個 iPad 原始碼契約仍指向舊工具列。最終命令結果列於上表。
- `NOT RUN`。實體 iPad 的 USB／Files provider 及唯讀磁碟互動、Mac 和 iPad 的實際點擊與鍵盤／VoiceOver、真實 RAW 匯出視覺核對，以及 Lightroom 端到端對照。

## 工作樹

產品及驗證文件提交後，工作樹乾淨。

## 剩餘風險

- 原先兩套 sidecar 若時間衝突，採用單一較新設定，原檔仍可供復原。初次遷移的效能與唯讀來源重新掛載仍待實機驗證。
- 來源的 Redo 沿用編輯器歷程。目標重套需重新執行同步動作。
- 新增翻譯已通過八語鍵值檢查。母語審校為 `NOT RUN`。

## 下一步

在 Mac 與實體 iPad 以 S1、S2 執行一次曝光自動同步與復原，再選擇細節群組同步，重開 S2 核對編輯徽章和匯出。
