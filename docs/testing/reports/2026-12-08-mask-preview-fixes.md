# Mac 局部遮罩與調整操作修正驗證

## Git 與驗證範圍

- 分支為 `codex/mask-preview-fixes`，由 Codex 在使用者預先建立的工作樹實作。直接基底是 `codex/external-sidecar-authority` 的 `83fd41ef9c3b96461d46b8ca73f32b6741b79050`，上游整合基準是 `origin/main` 的 `acac409e13194ffa3f120772eeb434a64c151f99`。
- 產品與測試的受驗提交為 `79fc72d5d355535a20bdb88eafa60448b9f0a6e7`（`fix: smooth local masks and correct adjustment controls`）。`docs: record mask preview verification` 保存本報告與 `CURRENT.md`。兩筆均為本機提交。
- 開始與提交後的 Git 工作樹均乾淨。Sidecar 維持 v5。舊漸層含角度 `0` 或缺少角度時仍沿原方向呈現，新建線性遮罩及元件預設為上方作用的水平漸層。

## 修正與基準

| 項目 | 根因與修正 | `acac409` |
| --- | --- | --- |
| F1 亮度範圍 | 256 階灰階 LUT 同時量化遮罩並在範圍兩端形成凹谷。改用浮點亮度與平滑羽化。範圍內權重為 1，羽化由範圍邊界向外延伸。`0` 和 `1` 保持該端開放。單獨遮罩與相交元件共用同一取樣。色彩範圍沿用連續的色相與通道運算。 | 既有，單獨遮罩合成測試與 S1 均重現。相交自後續堆疊引入。 |
| F2 線性漸層 | 舊預設角度 `0` 指向右方，亮度效果沿 x 軸增加。預設範圍與羽化使 7,008 像素寬的測試影像在約 77% 寬度進入全權重區，接近觀察到的右側區域。以舊版顯式方向 `−90°` 控制曝光和取樣範圍後，各欄權重相同。新建時使用該方向，Inspector 的角度以漸層邊界為準，水平顯示 `0°`。 | 既有，合成測試與 S1 均重現。色票出現在後續堆疊。 |
| F3 同步結果 | Mac 已把來源排除在寫入目標之外，但會把兩個集合的數量差顯示為跳過。提示改用目標的寫入結果。兩張選取的測試由「1 張已同步, 1 張跳過」變成「1 張已同步」。 | 既有，上一版明確同步流程也將來源計入跳過。 |
| F4 數值輸入 | 提交與微調共用有限數解析，接受半形與全形數字、句點、逗點及阿拉伯小數點。原生欄位保留 IME 組字，Return 交給輸入法處理，成功提交會清除驗證訊息。合成測試中 ASCII 的 `0.5` 原本可提交，全形和阿拉伯格式原本會被拒絕。 | 共用解析與組字處理缺口均已存在。S1 原生操作中滑桿已更新但訊息仍在的完整事件序列未重演。 |
| F5 Undo | 文字編輯器有待執行的復原或重做時優先執行該動作；該方向的文字紀錄用完後，選單和快捷鍵直接走照片歷史。自動 AppKit 測試在文字欄仍聚焦時，確認照片曝光由 1.25 復原至 0，之後可重做至 1.25。 | 既有，舊 AppKit 選單驗證將空的文字歷史視為無法復原。 |

## 合成影像像素量測

使用 7,008 × 4,672 的浮點合成影像與非零原點。F1 以 −1 EV 的輸出反推遮罩權重，量測亮度由 0.35 到 0.55 時相鄰像素的最大變化。F2 使用含高亮右側四分之一的水平亮度坡道，在 −2 EV 反推每個像素的遮罩權重，並對照同一列的整列與局部渲染。修正前數值取自直接基底。

| 量測 | 修正前 | 修正後 |
| --- | ---: | ---: |
| F1 相鄰像素最大權重跳幅，羽化 50 | 0.029827 | 0.001713 |
| F1 相鄰像素最大權重跳幅，羽化 100 | 0.030676 | 0.000856 |
| F1 亮度 0.45 的權重，羽化 50／100 | 0.213823／0.525204 | 0.499144／0.843429 |
| F1 亮度 0.995 的權重，羽化 50／100 | 0.004087／0.001921 | 1.000000／1.000000 |
| F2 預設漸層同列最大權重差 | 1.000000 | 0.000000119 |
| F2 顯式水平對照同列最大權重差 | 0.000000119 | 0.000000119 |

F1 單獨與相交遮罩測得相同數值。色彩範圍的合成紅色坡道通過連續性測試，相鄰權重最大跳幅為 0.0001003。F2 整列與局部取樣的差異均低於 0.001。色票 hue 38、強度 0.8 的同列權重最大差為 0.000000894。2,048 × 1,024 合成影像經完整預覽和無損 PNG 匯出，15 個取樣點的 8-bit 通道最大差為 0。

## S1 無介面量測

從已設定的素材集合，以橫幅與既有驗收記錄的拍攝白平衡 6,808 K 找到唯一候選。以 2,400 像素高品質 RAW 解碼，在影像高度 30%、50%、70% 的列對照 −2 EV，逐欄排除原亮度 ≤0.01 的像素。亮度範圍以 −1 EV、下限 0.5、上限 1.0、羽化 50，取上半部數列並依原亮度分組。S1 的身分來自這兩項特徵比對。

| S1 量測 | `acac409` | 修正後 |
| --- | ---: | ---: |
| 三列中同列權重最大差 | 1.000000 | 0.000000417 |
| 亮度 0.45 ± 0.005 的平均權重 | 0.214406 | 0.496625 |
| 亮度 0.52 ± 0.005 的平均權重 | 0.033727 | 1.000000 |
| 亮度 0.99 ± 0.005 的平均權重 | 0.009428 | 1.000000 |

## 命令與證據

| 命令 | 出碼 | 結果 |
| --- | ---: | --- |
| `swift test --filter MaskPreviewRegressionTests` | 1 | 修正前 `FAIL`。兩項核心測試在 `83fd41e` 有 20 個失敗斷言。封存的 `acac409` 用同一組測試省去相交元件，有 12 個失敗斷言。 |
| `swift test --filter 'testLibrarySyncUsesSavedSourceAndReportsOnlyTargets\|testLuminanceMinimumAcceptsIMEWidthAndDecimalVariantsAndClearsValidation\|testFocusedTextUsesItsOwnUndoAndRedoBeforePhotoHistory'` | 1 | 修正前 `FAIL`，重現來源計數、非 ASCII 數值拒絕與空文字歷史攔截。 |
| `swift test --filter testReturnDuringIMECompositionLeavesTheNumericDraftUnsubmitted` | 1 | 修正前 `FAIL`，3 個斷言。組字期間 Return 提交了草稿。 |
| `swift test --filter 'testSyncAdjustmentsToSelectedPhotosAppliesOnlyGlobalFieldsAndReportsASummary\|testLuminanceMinimumAcceptsIMEWidthAndDecimalVariantsAndClearsValidation\|testReturnDuringIMECompositionLeavesTheNumericDraftUnsubmitted\|testNativeMenuDispatchesCommandZAndShiftCommandZWithAnEmptyFocusedTextHistory'` | 1 | 封存的 `acac409` 為 `FAIL`，4 項合計 19 個失敗斷言。來源被計入跳過，焦點在空文字歷史的快捷鍵無法復原照片，數值格式與 IME 提交也重現。 |
| `swift test --filter 'MaskPreviewRegressionTests\|AdjustmentValueInputNativeTests\|LumaHarborAppDelegateUndoRedoTests\|LocalAdjustmentTests\|PreviewExportRecipeParityTests'` | 0 | 修正後 `PASS`，33 項。 |
| `swift test` | 0 | `PASS`，2,861 項，2,851 通過、10 跳過、0 失敗。 |
| `LUMAHARBOR_SCRATCH_PATH=.build/mask-preview-mac Scripts/build-app-bundle.sh release` | 0 | `PASS`，Mac Release。 |
| `xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Release -destination 'generic/platform=iOS' -derivedDataPath .build/mask-preview-ipad -jobs 4 CODE_SIGNING_ALLOWED=NO build` | 0 | `PASS`，未簽章 iPad Release。 |
| `Scripts/verify-release-privacy.sh build/LumaHarbor.app` | 0 | `PASS`，Mac 產物。 |
| `Scripts/verify-release-privacy.sh .build/mask-preview-ipad/Build/Products/Release-iphoneos/LumaHarborPad.app` | 0 | `PASS`，iPad 產物。 |
| `Scripts/verify-release-privacy.sh .build/mask-preview-evidence/added-lines.txt` | 0 | `PASS`，本任務新增內容。 |
| `codesign --verify --deep --strict build/LumaHarbor.app` | 0 | `PASS`，Mac ad-hoc 簽章。 |
| `git diff --check 83fd41e..HEAD` | 0 | `PASS`。 |

S1 暫存探針在兩個版本分別以 `swiftc -parse-as-library -module-cache-path .build/mask-preview-probe-clang -I .build/out/Products/Debug "$probe" .build/out/Products/Debug/{RawProcessingCore,Localization}.o -o .build/out/Products/Debug/mask-s1` 編譯，兩次出碼 0。執行 `.build/out/Products/Debug/mask-s1` 各出碼 0，已取得上表數值。

- `SKIPPED` 共 10 項。6 項需擇用開關的效能測試，3 項缺 Lightroom XMP 素材，1 項缺 16-bit TIFF 參考輸出設定。
- `NOT RUN`。Mac Release 的手動雲邊、搜尋欄實體鍵盤與輸入法複驗，實體 iPad 複驗與安裝，Lightroom 視覺對照。這一輪只做本機開發與建置，Mac Release 安裝及啟動也維持 `NOT RUN`。
- 下一步在 Mac Release 以 S1 實際切換羽化 50／100 和水平 ND 2 stops，核對雲邊及預覽／匯出，再從搜尋欄用實體鍵盤連續復原文字和照片編輯。

## 變更檔案

- 渲染及模型為 `Sources/RawProcessingCore/Kernels/AdjustmentKernels.metal`、`Sources/RawProcessingCore/Model/LocalAdjustment.swift`、`Sources/RawProcessingCore/Pipeline/LocalAdjustmentRenderer.swift`。
- 共用調整 UI 為 `Sources/AdjustmentUI/` 下的 `AdjustmentInputController.swift`、`AdjustmentInputState.swift`、`AdjustmentNativeTextField.swift`、`LocalAdjustmentsPanel.swift`、`PadAdjustmentPolicy.swift`。
- Mac 為 `Sources/LumaHarborApp/LumaHarborMainApp.swift`、`Sources/LumaHarborApp/ViewModels/LibraryViewModel.swift`。
- 回歸測試為 `Tests/RawProcessingCoreTests/` 下的 `LocalAdjustmentTests.swift`、`MaskPreviewRegressionTests.swift`、`PreviewExportRecipeParityTests.swift`，`Tests/LumaHarborAppTests/` 下的 `AdjustmentClipboardWorkflowTests.swift`、`LumaHarborAppDelegateUndoRedoTests.swift`，以及 `Tests/AdjustmentUITests/AdjustmentValueInputNativeTests.swift`。
- 協作狀態在 `docs/coordination/CURRENT.md`。

## F5 follow-up

`codex/undo-focus-fix` 沿用既有工作樹，直接基底為 `codex/mask-preview-fixes` 的 `556fdecf935106f6a695f96dcafebb42158782a3`。受驗產品提交為 `97a96959a13ee921d95cc7dd98ab6a506e0e9eab`（`fix: route macOS undo past finished text edits`）。起始工作樹乾淨，產品與報告各使用一筆本機提交。

| 情境 | 修正前 | 修正後 |
| --- | --- | --- |
| S1 搜尋欄 | Mac Release（macOS 26.7.4）將曝光設為 1.0，輸入 `abc` 再按 Backspace 清空。點擊預覽後搜尋欄仍聚焦，Cmd-Z、Edit > Undo 及 Esc 後的 Cmd-Z 都保留 1.0。工具列 Undo 可回到 0。AppKit 測試也在清空後觀察到 `canUndo` 仍為真，Edit > Undo 保留 1.0。 | 搜尋文字與本次編輯開始時相同，Edit > Undo 將曝光從 1.0 復原至 0，Redo 回到 1.0，搜尋維持空白。選單啟用狀態與照片歷史一致。搜尋仍有文字變更時，快捷鍵優先使用文字歷史。 |
| S1 曝光欄 | 同一輪 Mac Release 複驗中，輸入 `0.5` 並按 Return 後，連按兩次 Cmd-Z 仍為 0.5。獨立 AppKit 測試可復原成功提交的 `0.5`，並另在 Return 拒絕無效輸入、欄位保留焦點時重現舊文字歷史攔截及範圍例外。 | 以 AppKit 欄位編輯器輸入 `0.5` 並送出 Return，Cmd-Z 回到 0，Shift-Cmd-Z 回到 0.5。無效輸入被拒絕並恢復欄位原值後，Edit > Undo／Redo 也可往返 0 與 0.5。 |
| 點擊預覽或選取搜尋結果 | 點擊預覽未結束側欄文字編輯。 | 兩個入口呼叫相同的焦點釋放方法。AppKit 測試確認焦點離開後，原生欄位清理文字歷史，Edit 選單與工具列使用同一份照片歷史。 |

AppKit 選單派送和選單驗證共用 Undo／Redo 路由。欄位開始編輯時保存文字快照，結束時丟棄快照。數值欄提交或取消時清理該欄的文字歷史。測試透過原生 `insertText`、刪除指令及 Return 事件產生真實的 AppKit Undo 紀錄。

| 命令 | 出碼 | 結果 |
| --- | ---: | --- |
| `swift test --filter 'LumaHarborAppDelegateUndoRedoTests/test(SearchTyping\|ExposureTyping)'` | 1 | 修正前 `FAIL`，2 項均重現，合計 4 個失敗，含 2 個 AppKit 例外。 |
| `swift test --filter 'MaskPreviewRegressionTests\|AdjustmentValueInputNativeTests\|LumaHarborAppDelegateUndoRedoTests\|LocalAdjustmentTests\|PreviewExportRecipeParityTests'` | 0 | 修正後 `PASS`，35 項，0 跳過、0 失敗。 |
| `swift test` | 0 | `PASS`，2,863 項，2,853 通過、10 跳過、0 失敗。 |
| `LUMAHARBOR_SCRATCH_PATH=.build/undo-focus-release Scripts/build-app-bundle.sh release` | 0 | `PASS`，Mac Release。 |
| `Scripts/verify-release-privacy.sh build/LumaHarbor.app` | 0 | `PASS`，Mac Release 產物。 |
| `Scripts/verify-release-privacy.sh .build/undo-focus-evidence/added-lines.txt` | 0 | `PASS`，本次差異新增內容。 |
| `codesign --verify --deep --strict build/LumaHarbor.app` | 0 | `PASS`，Mac ad-hoc 簽章。 |
| `git diff --check 556fdec` | 0 | `PASS`。 |

- `SKIPPED` 共 10 項。6 項效能測試需擇用開關，3 項缺 Lightroom XMP 素材，1 項缺 16-bit TIFF 參考輸出設定。
- 使用者在基底 Mac Release 的 F1、F2、F4 複驗為 `PASS`，F5 為 `FAIL`。
- `NOT RUN`。修正後的 Mac Release 安裝、啟動、預覽點擊、實體鍵盤及輸入法複驗。下一步以 S1 在 Mac Release 重演搜尋清空、點擊預覽與曝光 Return，再核對快捷鍵、Edit 選單和工具列。
