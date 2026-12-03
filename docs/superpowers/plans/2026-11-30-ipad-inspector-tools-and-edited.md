# iPad 檢閱器工具與已調整實作計劃

**目標**　在 iPad 窄窗以「工具」找分類、搜尋或收藏，以「已調整」找這張照片修改過的區段。從任一入口點選曲線等工具後，直接展開並定位到對應控制。

**任務**　`LH-IPAD-INSPECTOR-BROWSE` · `codex/ui-input-legibility` · `DONE`

**基準**　HEAD `0e346d880befa76a94efeb9ac1a18b2c811678af`，基於 `origin/main` `f416fece8324ba4d8f576db2399c3879892ed304`。接續已驗證的窄窗候選工作樹，沿用原有未提交的版面、在地化和驗測差異。

## 進度表

| 階段 | 狀態 | 交付與驗收 |
| --- | --- | --- |
| 0. 記錄基準與接手方式 | 完成 | 確認工作樹、HEAD、既有差異和共用進度入口。 |
| 1. 共用資料與精確定位 | 完成 | 共用目錄支援收藏、搜尋、非中性調整清單。同一區段可反覆跳轉。白平衡、曲線、色彩分級、效果等有對應可見位置。 |
| 2. 窄窗入口與八語文案 | 完成 | 工具入口整合分類、搜尋、收藏。已調整入口使用同一組導覽。預設與資訊仍可從工具入口抵達。最大字級顯示完整名稱並保有 44 pt 以上點按範圍。 |
| 3. 回歸與 iPad 實機驗收 | 完成 | SwiftPM、iPad 產品建置、320 pt 模擬器及 405.5 pt 實機。用德文最大無障礙字級驗證工具搜尋、收藏、空清單、已調整和曲線重複跳轉。 |
| 4. 回填驗收與交接 | 完成 | 記錄完整測試結果、未驗證項目及截圖，更新本表和 `CURRENT.md`。 |

**交付進度**　[iPad 窄窗 build 4 交付收尾](#ipad-窄窗-build-4-交付收尾2026-12-03)已完成。

**接續點**　以[build 4 交付收尾](#ipad-窄窗-build-4-交付收尾2026-12-03)為準。[窄窗現況](#窄窗現況與下一個功能2026-12-03)保留功能與驗收範圍。

## 邊界與設計

- 窄窗使用原有浮動檢閱器。入口共用既有的 `InspectorCatalog`、`InspectorNavigationModel`、收藏資料與編輯數值。iPad 寬窗仍可使用原有的工具列與導覽列。
- 「工具」入口先帶出搜尋、收藏與工具分類。搜尋結果和收藏列使用同一條導覽路徑。幾何、局部調整、預設和資訊都有入口。
- 「已調整」列出目前照片真正有修改的區段。範圍涵蓋共用目錄的區段及其顯示狀態，包括已套用的局部調整和筆刷。此入口只讀取編輯數值。
- 每次明確點選都建立導覽事件，即使目標和上次相同。解析工具所在大分類，展開外層顯示區段，再將實際控制捲入可視區。白平衡在「色彩」展開區內，需定位到其子區段。
- 工具導覽與編輯資料分開。開關入口、收藏、跳轉均可透過原有 `EditorSession` 和 `PhotoAdjustments` 觀察，歷史與儲存狀態應保持正確。保留 Smart Follow 的釘選語意。
- 使用 SwiftUI 系統字級。入口和可選取列至少 44 pt 高，長標籤可換行。瀏覽清單可捲動，操作不依賴水平捲動。

## 修改位置與檢查

| 位置 | 責任與檢查 |
| --- | --- |
| `Sources/AdjustmentUI/InspectorCatalog/InspectorNavigationModel.swift` | 暴露收藏區段與明確選取事件。補測同一目標重複選取，並確認釘選仍阻擋自動跟隨。 |
| `Sources/AdjustmentUI/InspectorGroupSummary.swift` 或共用目錄的查詢 | 以當前調整值產生已調整區段。聚焦檢查中性、基本、曲線、黑白與局部筆刷。 |
| `Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadInspectorHost.swift` | 窄窗兩個入口、可捲動分類與結果、同一位置的區段展開和精確定位。以曲線及色彩子區段驗證跨分類與同分類。 |
| `Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorView.swift` | 沿用目前目錄區段到 iPad 分類的路由，接入需要重複觸發的導覽事件。 |
| `Sources/Localization/Resources/*.lproj/Localizable.strings` | 優先沿用現有「收藏」「已調整」「搜尋調整工具」，新增必要入口的八語文案。執行 `plutil -lint`。 |
| `Tests/AdjustmentUITests/InspectorNavigationModelTests.swift` 與既有調整摘要測試 | 先驗證目錄與導覽的新增契約失敗，再驗證實作通過。聚焦測試後執行全套 SwiftPM。 |

## 驗收步驟

1. 執行 `swift test --filter 'InspectorNavigationModelTests|InspectorGroupSummaryTests|PadEditorCompositionContractTests|LocalizationKeyParityContractTests'`。確認中性照片、筆刷、重複點選與收藏都有斷言證據。
2. 執行 `swift test` 與 `xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build`。記錄測試數、跳過、失敗及 exit code。
3. 使用隔離圖庫和合成 DNG，在 320 pt 原生並排模擬器及實體 iPad 原生並排窄窗，以德文最大無障礙字級開啟檢閱器。確認兩個入口未截字且可點按。
4. 開啟「工具」，確認分類、搜尋欄和收藏。搜尋並點選曲線。確認「曲線」已展開且曲線控制進入檢閱器可視區。先移開捲動位置，再次點同一曲線，確認仍能跳回。以白平衡或另一跨分類工具確認路由。
5. 調整曝光，開啟「已調整」，確認基本區段出現，點選可回到對應控制。以全新測試照片確認空狀態。對照開啟入口與跳轉前後的編輯數值。確認收藏儲存後可從工具入口再開啟區段。
6. 用隔離 QA 測試工程完成自動化時，保留 XCTest 名稱、`.xcresult`、測試數與截圖。用實機人工補驗時，逐項記錄觀察結果。只標記有證據的項目。VoiceOver 維持關閉。公開紀錄使用遮蔽後的命令和相對證據路徑。

## 更換帳號時

1. 在同一台 Mac 從共用專案的 `verification/2026-11-30-ipad-inspector-tools-progress.md` 找到此工作樹與計劃。
2. 執行 `git branch --show-current`、`git rev-parse HEAD`、`git status --short`、`git diff --stat`。核對本表最後的基準與未提交變更，再從「接續點」繼續。一個工作樹只由一個帳號寫入。
3. 完成任一階段或暫停時，更新本表的階段狀態、「接續點」、最後一項已驗證結果與確切下一步。若簽章或裝置暫時不可用，留下 `NOT RUN` 與失敗原因。接手以 Git 和這份計劃為依據。

## 檢查點紀錄

- 2026-11-30。確認現有工作樹、基準 SHA 與窄窗驗測報告，完成計劃。產品實作與此輪驗證待開始。

- 2026-11-30 11:03 台北時間。共用模型聚焦測試 26 項通過。原版 320 pt 的 XCTest 正常打開合成 DNG，依預期找不到「工具」，exit 65。早期候選發現「工具」按鈕的邊界超出 320 pt 視窗。已讓兩入口按可用寬度同行或分列，並啟動新版實機、模擬器與全套 SwiftPM 驗證。

- 2026-11-30 11:15 台北時間。實機重現頂欄擠壓與曲線、白平衡控制太高。已縮短大字級的拖移頂欄、將曲線重設收進選單、縮成白平衡滴管圖示並保留輔助使用名稱。405.5 pt 實機已量到兩個入口皆為 `344 × 53 pt` 且可點按，並驗到收藏的曲線可重複定位、白平衡滴管完整可見。完整 SwiftPM 已通過 2,744 項測試中的 2,722 項，22 跳過、0 失敗。最終實機案例與模擬器仍在驗收。

- 2026-11-30 11:21 台北時間。最終 405.5 pt 實機和 320 pt 模擬器各 1 項 XCTest 通過。確認完整曲線圖與 RGB 通道可見、收藏的曲線可反覆跳轉、白平衡可定位、已調整清單可返回原曝光值。完整 SwiftPM 共 2,744 項，22 跳過、0 失敗，iPad 產品建置 exit 0。實機以獨立 QA App 及合成 DNG 驗證。此輪產品與交接紀錄留在候選工作樹。

## 驗收與本機證據

- [驗測報告與實機截圖](../../testing/reports/2026-11-28-mac-ipad-input-legibility.md#ipad-檢閱器工具與已調整2026-11-30)
- [產品來源摘要、合成 RAW 和獨立 XCTest](../../../build/ui-qa/ipad-inspector-tools-2026-11-30/)
- 產品新增差異集中於 `PadInspectorHost.swift`、`PadInspectorCoordinator.swift`、`PadEditorInspectorContainer.swift`、`PadEditorView.swift`、`CurveAdjustmentPanel.swift`、共用 Inspector 目錄與摘要，以及八份語系。雜湊清單包含用來核對同一候選版的 22 份產品來源，Git 還包含聚焦和相容性測試差異。
- 可使用 `sed -E 's/^([0-9a-f]{64}) /\1  /' build/ui-qa/ipad-inspector-tools-2026-11-30/candidate-source-sha256.txt | shasum -a 256 -c` 驗證與實機候選相符。實機旁白維持關閉，手動 VoiceOver 與實體鍵盤未列入本計劃驗收。

## 後續開發：iPad 遮罩快速預覽

**任務**　`LH-IPAD-MASK-QUICK-PREVIEW` · `codex/ui-input-legibility` · `DONE`

**目標**　選取一個調整畫筆遮罩後，一鍵顯示或隱藏該遮罩的實際覆蓋。顯示時仍可在照片上繪畫和擦除。以最大無障礙字級驗收 iPad 原生並排窄窗。

| 階段 | 狀態 | 交付與驗收 |
| --- | --- | --- |
| 0. 核對基準與承接方式 | 完成 | 與上一輪沿用同一工作樹，保存未提交差異。 |
| 1. 覆蓋繪製與狀態 | 完成 | 重用 `BrushMaskRenderer` 的 paint／erase 覆蓋。限制 UI 圖尺寸，背景繪製，取消過期請求。選取變動、畫筆模式離開和文件關閉會清除預覽。 |
| 2. 快速切換入口 | 完成 | 選取的調整畫筆有顯示／隱藏按鈕，控制項至少 44 pt，提供完整的輔助使用名稱與八語文字。覆蓋圖不接收觸控，原有畫筆手勢保持可用。 |
| 3. 測試及實機驗收 | 完成 | 聚焦測試、完整 SwiftPM、iPad 產品建置、320 pt 模擬器與 405.5 pt 實機。核對顯示、隱藏、顯示時繪畫與擦除，以及切換本來選取的遮罩後不沿用舊覆蓋。 |
| 4. 證據與交接 | 完成 | 更新此表、`CURRENT.md` 及報告，留下候選來源摘要、測試指令與確切接續步驟。 |

**遮罩接續點**　已通過本階段的產品、模擬器、實機和像素驗收。換帳號後使用同一候選工作樹，先讀下方驗收紀錄與協作狀態。若需重跑 UI 驗收，以 `qa-legibility-hashes.txt` 核對候選來源，再執行獨立 `SplitViewQA`。

### 實作與驗收邊界

- iPad 的即時切換接在現有 `LocalAdjustmentsPanel`、`BrushMaskOverlayView` 與 `EditorSession`。所選的調整畫筆使用真實的覆蓋演算，顯示筆劃完成後的 paint／erase 結果，筆刷游標和手勢走既有管道。Mac 沿用原有檢視行為。
- 顯示狀態是暫時的介面偏好。切換時側車檔、調整、Undo／Redo 和照片渲染不受影響。覆蓋視圖以低解析度使用同一坐標映射，並覆蓋最新筆劃，可觀察同步中的結果。
- 先執行 `swift test --filter 'BrushMaskRendererTests|BrushMaskGesture|EditorSessionEditingTests|LocalizationKeyParityContractTests'`，再執行完整 `swift test` 及 iPad `xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build`。
- 實機使用獨立 `SplitViewQA`、合成 DNG 與德文最大無障礙字級。先選取已畫一筆的遮罩，比對開關前後同區域的畫面。保持預覽開啟、在照片上再畫和擦除，檢查新筆劃與覆蓋變化。實機主要驗收使用原生 405.5 pt 並排視窗。VoiceOver 保持關閉。
- 等待額度或帳號切換時，在此表寫明當前階段、已驗證指令與唯一下一步。工作檔留在候選工作樹，共用接手入口繼續指向此計劃。

### 遮罩檢查點

- 2026-11-30。已核對 HEAD `0e346d880befa76a94efeb9ac1a18b2c811678af`、基準 `origin/main` `f416fece8324ba4d8f576db2399c3879892ed304` 與前一階段的實機驗測紀錄。本任務尚未寫入產品程式碼，實機驗收為 `NOT RUN`。
- 2026-11-30。320 pt 模擬器已用德文最大無障礙字級開啟合成 RAW、從「工具」搜尋調整畫筆並選取 Mask A。舊版缺少可見性按鈕，`testNarrowMaskPreviewAtLargestText` 如預期失敗（exit 65）。實機已確認可連線，候選驗收待執行。
- 2026-11-30 11:33（台北）。舊版在 405.5 pt 實機也確認可選取 Mask A，並於缺少可見性按鈕處預期失敗（exit 65）。驗測程式、合成 RAW、像素比對器與去識別化基準摘要已保存於 `build/ui-qa/ipad-mask-preview-2026-11-30/`。
- 2026-11-30 11:37（台北）。第一輪遮罩繪製、EditorSession 手勢及語系測試共 31 項，0 失敗（exit 0）。候選 27 份產品來源已同步到隔離 QA。模擬器、實機與產品建置仍在執行，通過與否以最終紀錄為準。
- 2026-11-30 11:42（台北）。初候選在 320 pt 模擬器及 405.5 pt 實機各通過 1 項 XCTest、8 項像素比對。兩端預覽開啟時均成功提交第 2 筆畫筆、第 3 筆擦除。實機截圖證實最長文字被截斷，已修正列版面。最終版來源摘要為 `build/ui-qa/ipad-mask-preview-2026-11-30/qa-legibility-hashes.txt`，XCTest 複驗已排程。
- 2026-11-30（台北）。最終版於 405.5 pt iPad Pro 11 吋（第 3 代，iPadOS 27.3）和 320 pt 模擬器完成德文最大無障礙字級流程，各 1 項 XCTest 與 8 項像素比對通過。實機截圖確認 Mask A、Mask B 與「Maske anzeigen」完整可讀。全套 SwiftPM 2,750 項、22 跳過、0 失敗，iPad 產品建置 exit 0，八語字串檢查及 `git diff --check` 通過。
- 本輪範圍是 iPad 單圖編輯的調整畫筆。測試用獨立 QA App 與合成 RAW，VoiceOver 為 `NOT RUN`。工作留在目前分支與本機差異。[最終驗測報告](../../testing/reports/2026-11-28-mac-ipad-input-legibility.md#ipad-調整畫筆遮罩快速預覽2026-11-30)


### VoiceOver 實機補測（2026-11-30）

| 驗收項目 | 結果 |
| --- | --- |
| 德文最大無障礙字級，原生 405.5 pt iPad 並排窄窗 | 通過，沿用獨立 QA App 與合成 DNG。 |
| 旁白焦點移到遮罩名稱 | 通過。系統播報 `Mask A Button`。 |
| 顯示與隱藏的播報可辨識 | 通過。顯示後播報 `Maske ausblenden`（隱藏遮罩），隱藏後播報 `Maske anzeigen`（顯示遮罩）。 |
| 切換後焦點留在預覽按鈕 | 通過。切換後未移動焦點即取得更新後的播報，兩張原生焦點框截圖皆框住眼睛按鈕。 |
| 用旁白手勢從未選取狀態選取遮罩 | 通過。旁白念出 `Mask A Button`，雙點選取後才出現預覽按鈕。用旁白「下一項」移到預覽。 |

完整補跑 `testPhysicalMaskVoiceOverAtLargestText` 1 項通過，0 跳過、0 失敗，exit 0。啟用旁白後，以雙點選取遮罩、用「下一項」聚焦預覽，並維持旁白開啟完成顯示與隱藏。XCTest VoiceOver 服務擷取系統播報，三張實機截圖保留原生焦點框。27 份產品來源摘要一致。測後還原原先「旁白關閉」設定。最終證據在 `build/ui-qa/ipad-mask-preview-2026-11-30/voiceover/final/`。


### VoiceOver 遮罩切換補測（2026-11-30）

| 驗收項目 | 結果 |
| --- | --- |
| 在 405.5 pt 實機窄窗使用德文最大無障礙字級 | 通過，使用同一候選產品程式碼與獨立 QA App。 |
| 由 Mask A 切換到 Mask B | 通過。Mask A 預覽開啟時，用 VoiceOver「下一項」移到 Mask B，系統念出 `Mask B Button`，雙點選取後念出 `Mask B`。 |
| 舊覆蓋關閉，新覆蓋保持關閉 | 通過。畫面左側 Mask A 回到未覆蓋時的像素，右側 Mask B 保持原色。手動開啟 Mask B 後，只有右側出現覆蓋。 |
| 焦點留在新遮罩 | 通過。雙點 Mask B 後未另外移動焦點，旁白目前播報及原生焦點框都仍指向 Mask B。後續以「下一項」移到預覽，開啟時焦點也留在該按鈕。 |

`testPhysicalSwitchMasksWithVoiceOverAtLargestText` 1 項通過，0 跳過、0 失敗，exit 0；實機截圖 6 項像素比對皆通過。已還原測前的旁白關閉設定。27 份同步產品來源摘要一致。測試原始碼、播報與畫面保存於 `build/ui-qa/ipad-mask-preview-2026-11-30/voiceover/mask-switch/`。


### VoiceOver 從 Mask B 切回 Mask A（2026-11-30）

| 驗收項目 | 結果 |
| --- | --- |
| 405.5 pt 實機並排窄窗、德文最大無障礙字級 | 通過。使用同一候選產品與獨立 QA App。 |
| 先開啟 Mask A，再切到 B 並開啟 B | 通過。同一輪測試的左右像素分別確認 A、B 曾各自顯示。 |
| 以 VoiceOver 從 B 切回 A | 通過。用旁白「上一項」回到 Mask A，念出 `Mask A Button`；雙點選取後仍念出 `Mask A`，原生焦點框留在該列。 |
| 關閉 B 的覆蓋，A 的舊覆蓋維持關閉 | 通過。切回 A 後右側 B 回到未覆蓋的基準，左側 A 和原本未顯示的畫面一致。兩區的最大取樣通道差均為 0.0。 |

`testPhysicalReturnToMaskWithVoiceOverAtLargestText` 1 項通過，0 跳過、0 失敗，exit 0。10 項像素比對通過，其中 4 項直接檢查切回 A。旁白已還原關閉。27 份同步產品來源摘要一致。證據保存在 `build/ui-qa/ipad-mask-preview-2026-11-30/voiceover/mask-return/`。


### VoiceOver 手動重開 Mask A 預覽（2026-11-30）

| 驗收項目 | 結果 |
| --- | --- |
| 在 iPad 實機 405.5 pt 並排窄窗、最大無障礙字級複驗 | 通過。本輪使用繁體中文介面，直接驗證「隱藏遮罩」播報。 |
| 同一輪從 A → B → A，再手動開啟 A | 通過。切回 A 時預覽維持關閉。由旁白移到「顯示遮罩」並雙點後，A 區出現覆蓋，與同一輪第一次開啟 A 時的取樣相同，B 區仍等於未覆蓋基準。 |
| 播報與焦點 | 通過。雙點後旁白念出「隱藏遮罩」，未發送移焦手勢。雙點前後的原生焦點框都框住 A 的預覽按鈕。 |

`testPhysicalReopenMaskWithVoiceOverAtLargestText` 1 項通過，0 跳過、0 失敗，exit 0。13 項像素比對通過，其中 3 項直接驗證重開 A。27 份同步產品來源摘要一致，旁白已恢復關閉。證據位於 `build/ui-qa/ipad-mask-preview-2026-11-30/voiceover/mask-reopen/`。


### VoiceOver 關閉重開後的 Mask A 預覽（2026-11-30）

| 驗收項目 | 結果 |
| --- | --- |
| 405.5 pt iPad 實機並排窄窗、繁體中文最大無障礙字級 | 通過。使用同一候選版本及獨立 QA App。 |
| A → B → A 後重開 A，再以旁白關閉 | 通過。重開後雙點「隱藏遮罩」，A 的覆蓋消失，B 繼續隱藏。關閉後兩處取樣與未覆蓋基準相同，最大色彩通道差均為 0.0。 |
| 旁白與焦點 | 通過。關閉後立即播報「顯示遮罩」。兩次雙點之間未移焦，關閉前後的原生焦點框均框住 A 的預覽按鈕。 |

`testPhysicalCloseReopenedMaskWithVoiceOverAtLargestText` 1 項通過，0 跳過、0 失敗，exit 0。16 項像素比對通過，其中 3 項直接檢查最後關閉。27 份產品來源摘要一致，旁白已還原關閉。證據位於 `build/ui-qa/ipad-mask-preview-2026-11-30/voiceover/mask-close/`。


### VoiceOver 離開畫筆再返回 Mask A（2026-11-30）

| 驗收項目 | 結果 |
| --- | --- |
| 405.5 pt iPad 實機並排窄窗、繁體中文最大無障礙字級 | 通過。同一候選版本與獨立 QA App。 |
| 開啟 A 預覽後以旁白進入「編輯裁切」 | 通過。畫筆畫布移除，A 覆蓋清除。未做裁切調整。 |
| 以旁白選回 Mask A | 通過。旁白念出 Mask A，預覽仍隱藏，畫面取樣與原先未覆蓋一致。 |
| 手動重開原有筆劃的預覽 | 通過。旁白念出「隱藏遮罩」，A 區與離開前的預覽取樣一致，B 區維持未覆蓋。 |

`testPhysicalExitAndReturnToBrushWithVoiceOverAtLargestText` 1 項通過，0 跳過、0 失敗，exit 0。8 項像素比對通過，旁白已還原關閉。測試以一般捲動先把離屏的控制項捲進可視範圍，實際進入裁切、選回 Mask A 及重開預覽皆用 VoiceOver 雙點。27 份同步產品來源摘要一致。證據與重建 QA 專案的檔案在 `build/ui-qa/ipad-mask-preview-2026-11-30/voiceover/tool-exit/`。


## iPad 最大字級的畫筆模式（2026-11-30）

**任務**　`LH-IPAD-BRUSH-MODE-LARGE-TEXT` · `codex/ui-input-legibility` · `DONE`

**目標**　iPad 窄窗使用無障礙字級時，完整顯示「繪製／擦除」並提供至少 44 pt 的獨立點按區域。以文字與勾號呈現選取狀態，沿用原有畫筆模式資料和動作。

| 步驟 | 狀態 | 檢查 |
| --- | --- | --- |
| 1. 重現 | 完成 | 405.5 pt 實機測得舊的繪製與擦除各 138 × 32 pt。版面回歸依預期失敗，保留舊版畫面。 |
| 2. 修正版面 | 完成 | 在 `LocalAdjustmentsPanel.swift` 的 iPad 無障礙字級分支，以獨立全寬按鈕顯示繪製與擦除。保留語系、選取輔助特徵及既有 Picker 入口。 |
| 3. 驗證並交接 | 完成 | 405.5 pt 實機德文最大字級下，各鈕 276 × 75.5 pt，兩個名稱都完整。從右側點按後確認提交 `erase` 和 `paint`。XCTest 1 項、產品建置及全套 SwiftPM 通過。 |

**接續點**　已完成本階段。實機 1 項 XCTest，0 失敗。SwiftPM 2,750 項、22 跳過、0 失敗，正式 iPad 建置 exit 0。27 份 QA 來源與候選一致。以一般觸控完成本輪驗收，畫筆模式的新按鈕 VoiceOver 為 `NOT RUN`。截圖、摘要和切換測試保存在 `build/ui-qa/ipad-mask-preview-2026-11-30/brush-mode/`。


## iPad 最大字級的畫筆參數（2026-11-30）

**任務**　`LH-IPAD-BRUSH-PARAMETER-LAYOUT` · `codex/ui-input-legibility` · `DONE`

| 步驟 | 狀態 | 驗收 |
| --- | --- | --- |
| 1. 實機重現 | 完成 | 德文最大無障礙字級與 405.5 pt 實機窄窗，四條滑桿各 276 × 31 pt，數值欄 250.5 × 71 pt。四組數值可正常同步。 |
| 2. 修正確認的問題 | 完成 | 四條畫筆滑桿在 iPad 無障礙字級下從 31 pt 增至 44 pt；延伸區接收橫向拖曳，垂直交給面板。保留原生數值欄。 |
| 3. 操作複驗與交接 | 完成 | 405.5 pt 實機德文最大字級下，四列從中線上下 20 pt 拖曳皆可調值，數值欄各自提交逗號小數後均同步。尺寸滑桿邊緣垂直拖曳使面板移動 118 pt，數值仍是 0.05。 |

**接續點**　2 項實機 XCTest 通過，0 跳過、0 失敗。四列數值欄實測各 250.5 × 71 pt，文字完整，羽化德文名稱可換行。全套 SwiftPM 2,750 項、22 跳過、0 失敗，正式 iPad 建置 exit 0。以一般觸控驗收。本輪實機 QA 核對 28 份產品來源，截圖與摘要在 `build/ui-qa/ipad-mask-preview-2026-11-30/brush-parameters/`。


## Luminar Neo 參考與後續次序（2026-11-30）

- 原始參考為對話提供的 [Luminar-AI GitHub 頁面](https://github.com/Luminar-AI) 與 [luminar-neo-1-24-pro 頁面](https://github.com/rushlegendlog/luminar-neo-1-24-pro)。功能依據為 Skylum 公開文件的工具、收藏、預覽覆蓋及遮罩管理說明。[編輯介面與收藏](https://support.skylum.com/editing-tools/start-editing-with-edit-view) · [遮罩操作](https://support.skylum.com/editing-tools/layers/layer-properties) · [遮罩命名與更新](https://skylum.com/hant/whats-new/luminar-neo)
- LumaHarbor 目前已完成工具／已調整導覽、遮罩快速預覽、畫筆模式與四個畫筆參數的實機大字級驗收。接下來先處理「同名遮罩難以分辨」，再評估在「已調整」直接辨識有局部遮罩的區段。跨照片複製涉及裁切、旋轉及位置語意，先記為待評估。
- 已驗收的本機參考包含 `PadInspectorHost.swift`（工具入口）、`InspectorCatalog.swift`（目錄）、`LocalAdjustmentsPanel.swift`（遮罩與畫筆操作）、`BrushMaskOverlayView.swift`（覆蓋）、`AdjustmentSliderRow.swift`／`AdjustmentValueInput.swift`（滑桿與數值欄）。

### iPad 調整筆刷遮罩重新命名

**任務**　`LH-IPAD-BRUSH-MASK-RENAME` · `codex/ui-input-legibility` · `DONE`

**目標**　iPad 可重新命名已選取的調整筆刷。名稱隨照片保存，操作可復原。實機使用並排窄窗與最大無障礙字級。

| 步驟 | 狀態 | 驗收 |
| --- | --- | --- |
| 1. 現況與回歸基準 | 完成 | 基準缺少改名 API。新增聚焦測試已驗證同一遮罩的名稱、選取、筆劃、復原／重做，以及儲存資料往返。 |
| 2. 進入改名與提交 | 完成 | 在 `EditorSession.swift` 對原遮罩 UUID 記錄單次改名編輯。 `LocalAdjustmentsPanel.swift` 加入已選遮罩的 44 pt 改名入口及可捲動輸入表單，重用八語既有「重新命名」「名稱」「儲存」「取消」。先後空白會去除，只含空白時不可提交。 |
| 3. 實機驗收與交接 | 完成 | 405.5 pt 德文最大字級。確認取消、空白驗證、儲存、復原、重做、覆蓋與重新開啟同一張照片。1 項 XCTest、正式 iPad 建置與完整 SwiftPM 通過。 |

**接續點**　改名已完成。實機改名入口 44 × 44 pt，名稱欄 365.5 × 73 pt，儲存／取消各 365.5 × 77.5 pt。測後重新開啟同一張照片仍有新名稱。完整 SwiftPM 2,751 項，22 跳過、0 失敗。改名表單以一般觸控驗收，VoiceOver 操作未執行。QA 匯出資料在 `build/ui-qa/ipad-mask-preview-2026-11-30/brush-rename/`。


### 「已調整」的遮罩摘要（2026-11-30）

**任務**　`LH-IPAD-ADJUSTED-MASK-SUMMARY` · `codex/ui-input-legibility` · `DONE`

| 順序 | 狀態 | 交付與驗收 |
| --- | --- | --- |
| 1 | 完成 | 以模型案例區分已使用遮罩、未生效的筆刷與單純修復。沿用 `InspectorCatalog.swift` 既有局部調整判定。 |
| 2 | 完成 | 只有「已調整」的局部調整列，在確實有使用遮罩時顯示可換行的「使用遮罩」。支援八語，保留 44 pt 最小點按範圍。點選經由 `PadInspectorHost.swift` 的既有路徑展開局部調整，過程不啟用遮罩預覽，也不寫入編輯。 |
| 3 | 完成 | 合成照片包含全域曝光、兩個已命名筆刷及後續可手動預覽的 Mask A。另驗證空白照片與未生效遮罩。使用 405.5 pt 實機並排窄窗及德文最大字級測試，更新計劃、驗測與交接。 |

**實機結果**　405.5 pt 並排窄窗、德文最大無障礙字級，「Lokale Anpassungen」完整換行，下方標記「Mit Maske」可讀，整列 276 × 244.5 pt。普通曝光列沒有標記。點選直接顯示已展開的局部調整，預覽仍關閉，沒有選取遮罩或記錄復原。手動選 Mask A 並開啟後有覆蓋，工具搜尋原本路徑正常。空照片、只有草稿與停用筆刷的照片皆維持「未調整」。

**接續點**　已完成。2 項模型回歸覆蓋單純修復、啟用漸層、空白、停用及已套用筆刷。3 項 iPad XCTest 和正式 iPad 建置通過。SwiftPM 2,753 項、22 跳過、0 失敗；八語字串及 `git diff --check` 通過。這輪使用一般觸控。VoiceOver 結果見下方補測。候選與隔離工程的 28 份產品來源摘要、7 張截圖與測試在 `build/ui-qa/ipad-mask-preview-2026-11-30/adjusted-mask-summary/`。


### VoiceOver 補測「已調整」遮罩摘要（2026-11-30）

**狀態**　實機通過。405.5 pt 左側原生並排窄窗，繁體中文最大無障礙字級。

| 驗收項目 | 結果 |
| --- | --- |
| VoiceOver 聚焦「已調整」的遮罩摘要 | 通過。旁白依序念出「局部調整、使用遮罩」。 |
| 雙點後焦點移到已展開的「局部調整」標頭 | 通過。修正前焦點落在「新增遮罩」。修正後，未再移焦就聽到「局部調整，展開」，原生焦點框也移到標頭。 |
| 開啟局部調整後，遮罩預覽維持關閉 | 通過。雙點前後皆未選取遮罩，預覽未開啟，兩側露出畫布的像素一致，復原仍無項目。 |

**修正**　`PadInspectorHost.swift` 只在 VoiceOver 啟用且從「已調整」的遮罩摘要進入時要求移焦。`InspectorLevel1DisclosureGroup.swift` 讓局部調整的標頭按鈕接收此焦點。原生視窗縮放和並排指令已加入獨立 QA 測試，能復原 XCTest 重開 App 後的全螢幕狀態。

**接續點**　實機 4 項 XCTest 通過，含 VoiceOver 和 3 項原有觸控案例。SwiftPM 2,753 項，22 跳過、0 失敗，正式 iPad 建置及差異檢查通過。VoiceOver 已回到關閉。前後截圖、播報、29 份產品來源摘要與重跑步驟在 `build/ui-qa/ipad-mask-preview-2026-11-30/adjusted-mask-summary/voiceover/`。

### VoiceOver 從「局部調整」回到「已調整」（2026-12-01）

**狀態**　完成。405.5 pt iPad 原生並排窄窗，繁體中文最大無障礙字級。

| 步驟 | 狀態 | 驗收 |
| --- | --- | --- |
| 1. 實機基準 | 完成 | 從摘要進入局部調整，再用 VoiceOver 雙點「已調整」。修正前焦點停在已調整入口，旁白念出「已選取，已調整」。 |
| 2. 回程焦點 | 通過 | `PadInspectorHost.swift` 記錄來源摘要，回到清單後定位並聚焦同一列。雙點後未再移焦，原生焦點框回到摘要，旁白念出「局部調整、使用遮罩」。 |
| 3. 預覽與交接 | 通過 | 出發、進入局部調整及返回時，預覽皆關閉。兩側露出畫布的取樣各自相同。焦點截圖、播報及重跑方式已保存。 |

**接續點**　實機 4 項 XCTest 全數通過，含 VoiceOver 往返和原有三項觸控案例。SwiftPM 2,753 項、22 跳過、0 失敗，正式 iPad 建置通過。VoiceOver 已恢復關閉。29 份產品來源摘要與驗收證據在 `build/ui-qa/ipad-mask-preview-2026-11-30/adjusted-mask-summary/voiceover/return/`。


### VoiceOver 回到遮罩摘要後再次進入「局部調整」（2026-12-01）

**狀態**　實機通過。405.5 pt 左側原生並排窄窗，繁體中文最大無障礙字級。

| 步驟 | 結果 |
| --- | --- |
| 回到摘要 | VoiceOver 焦點回到「局部調整、使用遮罩」原摘要。 |
| 直接雙點再進入 | 未再次移焦，直接在摘要列外雙點。焦點框移到已展開的「局部調整」標頭，旁白念出「局部調整，展開」。 |
| 檢查預覽 | 四個階段皆關閉，兩處畫布取樣各自一致，復原無項目。 |

**接續點**　實機 VoiceOver XCTest 1 項通過，0 跳過、0 失敗。延伸並保存既有實機測試，沿用上一輪的 29 份候選產品來源。VoiceOver 已恢復關閉。截圖、播報和重跑步驟在 `build/ui-qa/ipad-mask-preview-2026-11-30/adjusted-mask-summary/voiceover/reentry/`。


### VoiceOver 再次進入「局部調整」後手動開啟 Mask A 預覽（2026-12-01）

**狀態**　實機通過。405.5 pt 原生並排窄窗，繁體中文最大無障礙字級。

| 步驟 | 結果 |
| --- | --- |
| 第二次進入後選取 Mask A | 以 VoiceOver 選取。預覽保持關閉，按鈕為「顯示遮罩」。 |
| 手動開啟預覽 | 用 VoiceOver 雙點後，只顯示 Mask A 的橙色覆蓋。合成照片的 Mask A、B 皆啟用，Mask B 取樣最大色彩通道差 0.0。 |
| 核對播報與焦點 | 雙點後旁白念出「隱藏遮罩」。兩張原生焦點框都在同一預覽按鈕。 |

**接續點**　實機 XCTest 1 項通過，0 跳過、0 失敗，VoiceOver 已恢復關閉。沿用 29 份候選產品來源，延伸隔離 QA。截圖、兩處畫布取樣、播報與複驗方法在 `build/ui-qa/ipad-mask-preview-2026-11-30/adjusted-mask-summary/voiceover/reentry/mask-a/`。


## 目前進度與剩餘驗收（2026-12-01）

**範圍**　接續 iPad 檢閱器在實機並排窄窗與最大無障礙字級的驗收。優先補會影響非視覺操作的缺口，發現問題再依實機證據修正。

### 已有證據

| 項目 | 已驗收 |
| --- | --- |
| 工具與已調整 | 405.5 pt 實機及 320 pt 模擬器的觸控已通過。實機 VoiceOver 也已驗搜尋、收藏、曲線四個通道調整、白平衡與已調整遮罩摘要。 |
| 遮罩摘要與快速預覽 | 405.5 pt iPad 實機 VoiceOver。摘要往返、再次進入、選取 A 時預覽關閉，以及手動開啟只顯示 A，播報及焦點皆已確認。A／B 切換、手動關閉 A 與離開畫筆進入裁切也有各自的實機證據。 |
| 畫筆與改名 | 繪製／擦除、四個畫筆參數、遮罩改名皆通過實機觸控與 VoiceOver。改名包含表單焦點、取消、儲存及重開照片。 |
| 候選建置 | 遮罩改名焦點修正後，正式 iPad 建置與 SwiftPM 通過。SwiftPM 共 2,753 項，22 跳過、0 失敗。最新實機驗收核對了 29 份候選產品來源。 |

[完整驗測報告](../../testing/reports/2026-11-28-mac-ipad-input-legibility.md) · [最近一次 Mask A 實機結果](../../../build/ui-qa/ipad-mask-preview-2026-11-30/adjusted-mask-summary/voiceover/reentry/mask-a/device-summary.txt)

### 待辦與驗收條件

| 順序 | 目前缺口 | 實機驗收條件 |
| --- | --- | --- |
| 0. 還原 QA | **完成**。已重建隔離 `SplitViewQA` 並核對 29 份產品來源。 | Mask A 摘要往返、手動開預覽及 A／B 畫布比對重跑通過。 |
| 1. 畫筆操作 | **完成**。VoiceOver 能切換繪製／擦除並念出選取狀態。 | 四個滑桿均可增減。滑桿與原生數值欄雙向同步並能重新聚焦。 |
| 2. 工具導覽 | **完成**。搜尋、收藏與白平衡跳轉通過 VoiceOver 實機驗證。 | 曲線自動展開、焦點落在曲線區，紅／綠／藍與 RGB 均可實際調值。白平衡可直接操作。 |
| 3. 遮罩改名 | **完成**。VoiceOver 可直接進入名稱欄。 | 空白不可儲存，取消與儲存後焦點皆回原遮罩，同一照片重開後新名稱仍在。 |
| 4. 遮罩狀態補測 | **完成**。預覽開啟時往返「已調整」仍只顯示 A。 | 摘要與標頭焦點到位。手動關閉後覆蓋消失，旁白念出「顯示遮罩」，焦點留在預覽按鈕。 |
| 獨立項目 | **本輪跳過**。依使用者指示，缺少實體鍵盤，Return／Esc 實按維持 `NOT RUN`。 | 保留遠端診斷與隔離 QA，供日後需要時複驗。 |

### 重跑與交接

1. 在候選工作樹確認 `codex/ui-input-legibility`，HEAD 為 `0e346d880befa76a94efeb9ac1a18b2c811678af`。本機 `origin/main` 追蹤基準為 `f416fece8324ba4d8f576db2399c3879892ed304`。候選成果仍包含本機未提交差異。接手先比對 `git status --short` 和來源摘要。
2. 從[基礎 QA 工程與合成 DNG](../../../build/ui-qa/ipad-mask-preview-2026-11-30/voiceover/tool-exit/harness/README.md)重建隔離工程，再依[最近一輪測試](../../../build/ui-qa/ipad-mask-preview-2026-11-30/adjusted-mask-summary/voiceover/reentry/mask-a/harness/README.md)套用 QA 項目。使用 iPad 原生並排左窗、約 405.5 pt、繁體中文最大無障礙字級與 VoiceOver。工具字串需要時可沿用已驗過的德文觸控案例作版面對照。
3. 下一輪從[Mask A 預覽實機測試](../../../build/ui-qa/ipad-mask-preview-2026-11-30/adjusted-mask-summary/voiceover/reentry/mask-a/harness/README.md)接續。同步目前候選產品來源後，在同一案例中從預覽已開啟的狀態返回「已調整」、再次進入，最後手動關閉預覽。按 README 匯出焦點、播報及畫布取樣。
4. 每項保留實際窗寬、播報、焦點框和必要的數值或畫布取樣，更新計劃表、驗測報告和交接紀錄。待本輪驗收完成，再審查候選差異並整理可交付版本。跨照片複製延續原本的待評估狀態。

**接續點**　本輪窄窗 VoiceOver 項目已完成。實體鍵盤 Return／Esc 依使用者指示跳過。


### 畫筆模式與四個參數的 VoiceOver 執行紀錄（2026-12-01）

**狀態**　完成。405.5 pt iPad 原生並排窄窗、繁體中文最大無障礙字級。

- **基準**　已從封存資料還原隔離 QA 並核對 29 份產品來源。首次基準停在系統驗證。完成驗證後重跑 Mask A，XCTest 通過，A 覆蓋出現，B 的取樣差為 0.0。
- **畫筆模式**　用 VoiceOver 從繪製雙點切到擦除，再切回繪製。分別念出「已選取，擦除」與「已選取，繪製」。原生焦點框與按鈕選取狀態一致。
- **畫筆參數**　尺寸、羽化、流量、密度四個滑桿各用 VoiceOver 上滑與下滑一次。旁白念出新值，滑桿與數值欄同步。用旁白雙點原生數值欄，分別輸入並送出 0.64、0.36、0.52、0.74，滑桿同步且可重新聚焦。
- **驗收**　三個實機 XCTest 案例各自通過，VoiceOver 已恢復關閉。首次參數測試原要求調整後再念欄名，已按實際播報改為核對新值。本輪沿用產品來源，更新隔離 QA 測試和證據。截圖、播報與重跑步驟在 `build/ui-qa/ipad-mask-preview-2026-11-30/brush-voiceover/`。


### 工具搜尋、收藏與白平衡的 VoiceOver（2026-12-01）

**狀態**　完成。405.5 pt iPad 原生並排窄窗、繁體中文最大無障礙字級。

| 驗收 | 實機結果 |
| --- | --- |
| 搜尋與開啟曲線 | 用 VoiceOver 聚焦搜尋欄，輸入 `curve` 後雙點結果。曲線展開，焦點移到「曲線」展開標頭。 |
| 通道及控制點 | 修正曲線選單空白的輔助使用值，旁白可念出目前通道。用 VoiceOver 在紅、綠、藍及 RGB 各把中點輸出從 50% 調到 52%。獨立 QA 讀值確認四次寫入。 |
| 收藏 | 加入收藏後從收藏列開啟。焦點在「色調曲線」RGB 選單，四通道數值仍為 52%。 |
| 白平衡 | 搜尋 `white balance` 並雙點，焦點移到「色溫 (K)」欄位。白平衡滴管與色溫欄完整可見。 |

**驗證**　2 項實機 XCTest 通過，0 跳過、0 失敗。正式 iPad 建置通過，SwiftPM 2,753 項、22 跳過、0 失敗。產品修正位於 `Sources/AdjustmentUI/CurveAdjustmentPanel.swift`。實機截圖、播報與重跑方式在 `build/ui-qa/ipad-mask-preview-2026-11-30/tools-voiceover/`。VoiceOver 已還原。


### 遮罩改名的 VoiceOver 實機驗收（2026-12-02）

**狀態**　完成。405.5 pt iPad 原生並排窄窗、繁體中文最大無障礙字級。

| 步驟 | 實機結果 |
| --- | --- |
| 開啟表單 | 修正前停在「重新命名」標題。修正後兩次開啟表單均直接聚焦「名稱」欄，念出原值 Mask A。 |
| 驗證空白與取消 | 空字串、純空白都不可儲存。編輯後取消，焦點回到原遮罩列，名稱及復原狀態維持原樣。 |
| 儲存與重開照片 | 儲存後焦點回到原遮罩識別碼的按鈕，旁白念出 Sunset Glow。關閉 App 再打開同一張照片，仍可讀到同一遮罩的新名稱。 |

**驗證**　焦點修正位於 `Sources/AdjustmentUI/LocalAdjustmentsPanel.swift`。實機 XCTest、正式 iPad 建置、SwiftPM 2,753 項（22 跳過、0 失敗）通過。VoiceOver 已還原。證據和複驗方式在 `build/ui-qa/ipad-mask-preview-2026-11-30/rename-voiceover/`。


### Mask A 預覽開啟時往返「已調整」的 VoiceOver（2026-12-02）

**狀態**　完成。405.5 pt iPad 原生並排窄窗、繁體中文最大無障礙字級。

| 驗收 | 結果 |
| --- | --- |
| 預覽開啟時返回「已調整」 | 焦點回到遮罩摘要，念出「局部調整、使用遮罩」。 |
| 再次進入局部調整 | 焦點到標頭，念出「局部調整，展開」。往返都只顯示 A 的覆蓋，B 的取樣維持原色。 |
| 手動關閉 | A 的覆蓋消失。旁白念出「顯示遮罩」，原生焦點框留在同一顆預覽按鈕。 |

**證據**　1 項實機 XCTest、11 項取樣比較通過，VoiceOver 已還原。本輪沿用 29 份候選產品來源，延伸隔離 QA。截圖、播報、取樣與重跑方式位於 `build/ui-qa/ipad-mask-preview-2026-11-30/adjusted-mask-summary/voiceover/preview-round-trip/`。


### 曝光欄實體鍵盤補測（2026-12-02）

**狀態**　實體鍵盤本輪跳過，實按維持 `NOT RUN`。405.5 pt iPad 原生並排窄窗、繁體中文最大無障礙字級。

| 驗收 | 本次結果 |
| --- | --- |
| 實機欄位 | 曝光欄 250.5 × 71 pt。草稿可輸入負小數，輸入期間曝光維持已提交值。 |
| Return 提交 | XCTest 換行已提交 -2.3。硬體 Return 在前置跳過。 |
| Esc 取消 | 遠端注入 Esc 時，已提交值保持 -2.3，草稿仍為 -1.4。硬體 Esc 在前置跳過。 |

**日後複驗**　有實體鍵盤時，可在隔離 QA 根目錄執行 `zsh run-exposure-keyboard.zsh exposure-physical manual`，依提示實按 Return 和 Esc。診斷紀錄、9 項 SwiftPM 測試結果及重跑說明保存在 `build/ui-qa/ipad-mask-preview-2026-11-30/exposure-keyboard/`。

## iPad 窄窗交付審查（2026-12-02）

| 項目 | 目前狀態 |
| --- | --- |
| 原候選差異審查 | 3 位唯讀審查者檢視工具、局部調整、畫筆、儲存、圖庫及匯出。修正遮罩預覽與比較模式的狀態一致性、零值遮罩摘要、窄窗儲存失敗、DPI 的小數輸入。 |
| 實機發現的焦點問題 | 初次試跑曾通過。重跑時，VoiceOver 啟用「局部調整、使用遮罩」後，局部調整正常展開，但焦點移到右側行事曆。已調整焦點設定時機，等原焦點元素退出與目的地顯示完成。 |
| 畫筆模式焦點 | 第一輪重跑時，切到擦除後 VoiceOver 焦點離開按鈕。修正後雙向切換都會念出「已選取」及新模式。 |
| SwiftPM 與 iPad Release | **PASS**。2,755 項，2,733 通過、22 跳過、0 失敗。iPad 0.1.0（build 3）Release 採本機開發簽署，簽章與封裝皆驗證通過。 |
| 實機主要流程 | **PASS**。405.5 pt 原生窄窗、最大字級，分兩輪驗收共 7 種流程。最終來源補測遮罩摘要往返、繪製／擦除、進階篩選均通過。 |
| 交付封裝 | **完成**。在乾淨基準套用來源補丁後，與候選的 535 份來源及測試相符。保存來源、QA、證據、計劃和交接，另附本機簽署版。 |
| 實體鍵盤 | 本輪跳過。Return／Esc 實按 `NOT RUN`。 |

**交付**　[來源與證據](../../../build/ui-qa/ipad-narrow-candidate-2026-12-02/LumaHarbor-iPad-narrow-0.1.0-source-and-QA.zip) · [iPad Release 本機簽署版](../../../build/ui-qa/ipad-narrow-candidate-2026-12-02/LumaHarborPad-0.1.0-iPad-Release-local.zip) · [驗測報告](../../testing/reports/2026-11-28-mac-ipad-input-legibility.md#ipad-窄窗交付驗測2026-12-02)

**驗測差異**　第一輪 7 項中 5 項通過。畫筆模式在切換後漏讀，進階篩選在產品流程開始前停在系統分窗選單。第二輪只改畫筆模式的旁白焦點與 QA 的分窗前置，3 項複驗均通過。產品安裝與公開發布維持 `NOT RUN`。

## iPad Release 安裝與正式 App 補驗（2026-12-02）

| 項目 | 最終狀態 |
| --- | --- |
| 安裝、啟動與環境 | **PASS**。沿用已裝的 LumaHarbor Release 0.1.0（build 3），在 iPadOS 27.3 的 403.5 × 834 pt 窄窗驗收。裝置讀回最大無障礙字級。 |
| 合成 DNG | **PASS**。從正式 App 的「開啟 RAW…」選取測試檔，使用「複製到這台 iPad」。最後一輪開啟同一份合成副本建立筆刷。 |
| 工具 | **PASS**。VoiceOver 念出已選取的「工具」及搜尋結果「曲線」，雙點後曲線區段展開。 |
| 已調整 | **PASS**。VoiceOver 念出「局部調整、使用遮罩」。雙點後焦點移到「局部調整，展開」，預覽維持關閉。 |
| 遮罩預覽 | **PASS**。手動開關依序念出「隱藏遮罩」、「顯示遮罩」。焦點留在同一按鈕，畫布取樣確認覆蓋出現與消失。 |
| 實體鍵盤 | 依使用者指示跳過。 |

**完成紀錄**　iPad 系統授權已完成。修正獨立驗測工具在「檔案」中展開位置及開啟測試資料夾的操作後，正式 App 成功匯入。最後一輪 XCTest 1 通過、0 失敗、0 跳過，exit 0。測後還原字級與 VoiceOver。

[正式 App 驗測報告](../../testing/reports/2026-11-28-mac-ipad-input-legibility.md#正式-ipad-release-voiceover-補驗完成2026-12-02) · [裝置狀態與結果](../../../build/ui-qa/ipad-release-installed-2026-12-02/release-device-status.json)

### 正式 Release 畫筆補驗（2026-12-02）

| 驗收 | 最終狀態 |
| --- | --- |
| 預覽開啟時的繪製與擦除 | **PASS**。正式 Release 0.1.0（build 3）使用同一張合成 DNG。畫布以直接觸控描新筆劃，再沿原路擦除。既有筆劃仍有覆蓋。 |
| 畫筆模式的 VoiceOver | **PASS**。旁白念出「已選取，擦除」與「已選取，繪製」，切換期間預覽維持開啟。 |
| 尺寸、羽化、流量、密度 | **PASS**。VoiceOver 對四條滑桿各上滑、下滑一次，旁白與數值欄同步。從欄位分別提交 0.64、0.36、0.52、0.74，滑桿也同步。 |
| 窄窗與字級 | **PASS**。403.5 × 834 pt，系統最大無障礙字級。四條滑桿可操作區高 44 pt，四個原生數值欄高 71 pt。 |
| 實體鍵盤 | 依使用者指示跳過。 |

**完成紀錄**　獨立 runner 直接操作已安裝的正式 App。最終 XCTest 1 通過、0 失敗、0 跳過，exit 0。測後關閉預覽並將字級和 VoiceOver 還原至測前設定。畫布觸控時暫停 VoiceOver，模式與數值操作時啟用 VoiceOver。

[畫筆驗測報告](../../testing/reports/2026-11-28-mac-ipad-input-legibility.md#正式-ipad-release-畫筆補驗2026-12-02) · [畫筆驗測證據](../../../build/ui-qa/ipad-release-installed-2026-12-02/brush/evidence/brush-summary.json)

### 正式 Release 的 VoiceOver 畫布直通（2026-12-02）

| 驗收 | 實機結果 |
| --- | --- |
| 已安裝版本與環境 | Release 0.1.0（build 3），原合成 DNG，403.5 × 834 pt 窄窗、最大無障礙字級。 |
| VoiceOver 與遮罩預覽持續開啟 | **PASS**。逐次記錄手勢前後 VoiceOver 開啟。繪製及擦除期間保留同一遮罩，預覽按鈕仍為「隱藏遮罩」。 |
| 雙點按住後拖曳 | 自動化畫布驗收 **FAIL**。實機的兩組連續觸控未畫出新覆蓋，測試區最大 RGB 差值 0.0。實體手指的操作仍為 `NOT RUN`。 |
| 沿原路擦除 | 已切換並聽到「已選取，擦除」，也已送出相同路徑。由於新覆蓋未出現，移除新筆劃尚未驗證。 |
| 既有筆劃 | **PASS**。預覽開啟時，舊筆劃在各畫布截圖的最大 RGB 差值均為 0.0。 |
| 觸控對照 | 另跑 VoiceOver 關閉的同一路徑，確實出現新覆蓋，最大 RGB 差值 96.1。對照筆劃已復原。 |
| 實體鍵盤 | 依使用者指示跳過。 |

**接續點**　需用實體手指驗證同一個畫布。雙點後維持第二下按住，等三聲提示音，再沿畫布滑動，之後切換擦除重做。自動化確認了畫布對照與 VoiceOver 狀態，尚未能讀取 iPadOS 是否承認這段合成觸控為直通。測後字級與 VoiceOver 已恢復，預覽已關閉。

[畫布驗測報告](../../testing/reports/2026-11-28-mac-ipad-input-legibility.md#正式-ipad-release-voiceover-畫布直通2026-12-02) · [兩輪實機證據](../../../build/ui-qa/ipad-release-installed-2026-12-02/passthrough/evidence/passthrough-summary.json)

### 正式 Release 的手指直通補驗（2026-12-03）

**狀態**　依使用者指示列為待補，手指直通的繪製與擦除維持 `NOT RUN`。已保存同一張合成 DNG 的畫前基準。正式 Release 0.1.0（build 3）、403.5 × 834 pt 窄窗與最大字級已核對。

**本輪接續**　裝置已回報 VoiceOver 關閉、字級 Large、較大輔助使用字級關閉。以同一份合成 DNG 繼續一般觸控驗收。實體鍵盤照樣跳過。

[畫前基準](../../../build/ui-qa/ipad-release-installed-2026-12-02/passthrough/manual/evidence/before.png)

### 恢復原設定後的一般觸控驗收（2026-12-03）

**PASS**　沿用已安裝的 Release 0.1.0（build 3）、同一張合成 DNG、403.5 × 834 pt 窄窗。標準字級 Large，VoiceOver 關閉。

開著遮罩預覽，用一般觸控新增筆劃、切到擦除再沿原路擦回。新覆蓋出現，擦除後回到畫前像素。原筆劃維持。實機 XCTest 1 通過、0 失敗，exit 0。測後選回繪製並關閉預覽。旁白開著時的畫布繪製、擦除留待補測，實體鍵盤跳過。

[觸控驗測證據](../../../build/ui-qa/ipad-release-installed-2026-12-02/standard-touch/evidence/standard-touch-summary.json)

### 遮罩繪製與擦除的復原／重做（2026-12-03）

**PASS**　同一張合成 DNG、正式 Release 0.1.0（build 3）、403.5 × 834 pt 實機窄窗及標準字級 Large。遮罩預覽在繪製、擦除及四次歷程操作期間保持開啟。

| 操作 | 新覆蓋結果 |
| --- | --- |
| 復原繪製 | 消失，回到畫前。 |
| 重做繪製 | 重現，回到繪製後。 |
| 復原擦除 | 重現，回到擦除前。 |
| 重做擦除 | 再次消失，回到擦除後。 |

原有左側筆劃的畫布取樣全程無變化。實機 XCTest 1 通過、0 失敗，exit 0。測後選回繪製並關閉預覽。VoiceOver 和實體鍵盤照樣跳過。

[復原／重做驗測證據](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-undo-redo/evidence/mask-undo-redo-summary.json)

### 遮罩存檔與照片重開（2026-12-03）

**PASS**　沿用已安裝的 Release 0.1.0（build 3）、同一份合成 DNG、403.5 × 834 pt 實機窄窗與標準字級 Large。以一般觸控重做擦除，保持預覽開啟，從編輯器關閉照片並從圖庫重開原副本。

| 驗收 | 實機結果 |
| --- | --- |
| 重開預設狀態 | 從「已調整」進入局部調整，重新選取同一遮罩，按鈕顯示「顯示遮罩」，畫布無遮罩覆蓋。 |
| 手動開啟預覽 | 原筆劃保留，擦除的新筆劃未重現。重開前後，兩處取樣的最大 RGB 通道差值分別為 0.0 和 0.0。 |
| 系統設定 | VoiceOver 保持關閉，實體鍵盤跳過。測後已關閉預覽。 |

實機 XCTest 1 通過、0 失敗、0 跳過，畫布比對通過。

[驗測報告](../../testing/reports/2026-11-28-mac-ipad-input-legibility.md#正式-ipad-release-遮罩存檔與照片重開2026-12-03) · [實機證據](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-save-reopen/evidence/mask-save-reopen-summary.json)

### 完全關閉 App 後的遮罩存檔（2026-12-03）

**PASS**　沿用 Release 0.1.0（build 3）、原合成 DNG、403.5 × 834 pt 實機窄窗與原本的 Large 字級。保留上一輪已儲存的擦除結果，以一般觸控開啟遮罩預覽。保持照片和預覽開啟，終止 App 程序並核對 `notRunning`。

重新啟動時，App 自動回到原合成 DNG。重新選取同一遮罩後，預覽預設關閉。手動開啟後，原筆劃保留，先前擦掉的新筆劃未重現。實機 XCTest 1 通過，畫布比對通過。旁白與實體鍵盤跳過，測後已關閉預覽。

[驗測報告](../../testing/reports/2026-11-28-mac-ipad-input-legibility.md#正式-ipad-release-冷啟動後的遮罩存檔2026-12-03) · [實機證據](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-cold-launch/evidence/mask-cold-launch-summary.json)

### App 重啟後的遮罩復原／重做（2026-12-03）

**PASS**　沿用 Release 0.1.0（build 3）、原合成 DNG、403.5 × 834 pt 實機窄窗與原本的 Large 字級。確認 App 程序停止後重新啟動，選取同一遮罩。「復原」和「重做」在開啟預覽前後均停用。

一般觸控在畫布右側畫新筆劃。復原後新筆劃消失，重做後重現。各階段原筆劃保留，先前擦除的路徑無新增覆蓋。實機 XCTest 1 通過，畫布比對通過。測後再次復原測試筆並關閉預覽。旁白與實體鍵盤跳過。

[驗測報告](../../testing/reports/2026-11-28-mac-ipad-input-legibility.md#正式-ipad-release-重啟後的遮罩復原重做2026-12-03) · [實機證據](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-restart-history/evidence/mask-restart-history-summary.json)

### 遮罩重做存檔與 App 重啟（2026-12-03）

**PASS**　沿用 iPad 上的 Release 0.1.0（build 3）、原合成 DNG、403.5 × 834 pt 實機窄窗與 Large 字級。延續上一輪的編輯工作階段，按原本可用的「重做」還原測試筆劃。等檢閱器顯示「已儲存」後，在照片仍開啟時完整停止 App 並重啟。

重啟後 App 自動回到原合成 DNG。同一遮罩的「復原」和「重做」均停用。手動開啟預覽後，新筆劃與原筆劃保留，先前擦除的筆劃未重現。實機 XCTest 1 通過，三處畫布比對通過。測後保留已儲存的新筆劃並關閉預覽。旁白與實體鍵盤跳過。

[驗測報告](../../testing/reports/2026-11-28-mac-ipad-input-legibility.md#正式-ipad-release-遮罩重做存檔與重啟2026-12-03) · [實機證據](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-redo-save-restart/evidence/mask-redo-save-restart-summary.json)

### App 重啟後擦除已儲存的筆劃（2026-12-03）

**PASS**　沿用 iPad 上的 Release 0.1.0（build 3）、同一張合成 DNG、403.5 × 834 pt 實機窄窗與原本的 Large 字級。完整重啟後選取原遮罩，開啟預覽並切到擦除。用一般觸控沿上一輪存下的新筆劃原路擦除。復原後該筆劃重現，重做後再次消失。

三處畫布比對通過。原筆劃全程保留，先前擦除區未出現覆蓋。實機 XCTest 1 通過。檢閱器已顯示重做擦除完成儲存，測後關閉預覽。旁白和實體鍵盤跳過。

[驗測報告](../../testing/reports/2026-11-28-mac-ipad-input-legibility.md#正式-ipad-release-重啟後擦除已儲存的筆劃2026-12-03) · [實機證據](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-post-restart-erase/evidence/mask-post-restart-erase-summary.json)

### 重做擦除的存檔與 App 重啟（2026-12-03）

**PASS**　沿用已安裝的 Release 0.1.0（build 3）、同一張合成 DNG、403.5 × 834 pt 實機窄窗與原本的 Large 字級。檢閱器確認上一輪重做擦除已儲存，開著預覽完全關閉 App。重啟後 App 自動回到同一張合成 DNG。復原與重做均停用，重新選取同一遮罩時預覽預設關閉。

手動開啟預覽後，原筆劃仍在，兩處擦掉的筆劃均未重現。三處畫布比對通過，實機 XCTest 1 項通過。測後關閉預覽，保留已儲存的擦除結果。旁白和實體鍵盤跳過。

[驗測報告](../../testing/reports/2026-11-28-mac-ipad-input-legibility.md#正式-ipad-release-重做擦除的存檔與重啟2026-12-03) · [實機證據](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-erase-save-restart/evidence/mask-erase-save-restart-summary.json)

### 遮罩刪除的復原與重做（2026-12-03）

**PASS**　已安裝的 Release 0.1.0（build 3）、同一張合成 DNG、403.5 × 834 pt 實機窄窗與原本的 Large 字級。在原遮罩的列上以觸控按刪除，確認清單沒有調整筆刷，預覽按鈕也移除。復原後原遮罩識別碼和名稱一致。重新選取並手動開啟預覽，原筆劃重現，兩處已擦除的筆劃維持消失。重做後清單再次沒有調整筆刷。

實機 XCTest 1 項、三處畫布比對均通過。測後再復原一次並等「已儲存」，保留合成照片的遮罩供後續使用，預覽關閉。旁白和實體鍵盤跳過。

遮罩的一般觸控驗收已涵蓋筆劃繪製、擦除、復原與重做、關閉照片與 App 後的存檔，以及整個遮罩的刪除、復原與重做。

[驗測報告](../../testing/reports/2026-11-28-mac-ipad-input-legibility.md#正式-ipad-release-遮罩刪除的復原與重做2026-12-03) · [實機證據](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-delete-undo-redo/evidence/mask-delete-undo-redo-summary.json)

## 窄窗現況與下一個功能（2026-12-03）

| 項目 | 目前狀態 |
| --- | --- |
| 窄窗版面 | 完成。320 pt 模擬器與約 405 pt iPad 實機已驗最大無障礙字級。涵蓋調整欄位、按鈕、檢閱器、進階篩選與主要操作。 |
| 檢閱器導覽 | 完成。「工具」分類、搜尋、收藏、重複跳轉，以及「已調整」摘要與往返焦點已驗。曲線四通道與白平衡可操作。 |
| 遮罩功能 | 本輪收尾。快速預覽、切換、畫筆參數、改名、遮罩摘要、一般觸控的繪製與擦除、復原與重做、刪除與儲存已驗。已安裝 Release 0.1.0（build 3）有關閉照片、完整重啟和截圖比對證據。 |
| 待補實機 | VoiceOver 持續開啟時，手指直通畫布的繪製／擦除仍待手動驗證。實體鍵盤 Return／Esc 未實按。依指示保留紀錄，遮罩本輪到此收尾。 |
| 跨照片複製調整 | 完成。同一視窗可從 A 複製、回圖庫開 B，再貼上。隔離 QA 與簽署 Release 均有最大無障礙字級的單次復原證據。 |

### 跨照片複製調整

**範圍**　使用既有單張「複製調整／貼上調整」，讓剪貼簿保留到同一視窗的圖庫及另一張照片。幾何與局部調整沿用明確勾選，貼上沿用單次復原、儲存與標準化來源座標。批次同步則沿用既有規則。

1. 新增測試檢查圖庫與編輯器切換時，剪貼簿由同一視窗保有。
2. 讓剪貼簿由 iPad 視窗根畫面持有，編輯器以繫結讀寫。剪貼簿只保存在記憶體。
3. 跑剪貼簿、貼上及 iPad 組成測試與產品建置。實機使用兩張合成照片，在窄窗檢查 A 複製、關閉回圖庫、B 貼上，以及復原。

### 跨照片複製調整的驗收結果（2026-12-03）

**完成**　複製內容保存在同一 iPad 視窗的記憶體。從編輯器返回圖庫再開另一張照片，仍能使用「貼上調整」。窄窗工具列的「更多」會顯示「調整動作」，可開啟複製、貼上與原有選項。

實體 iPad 405.5 × 834 pt 窄窗、繁體中文最大無障礙字級，隔離 QA 1 項 XCTest 通過。從 A 複製並勾選局部調整，關閉照片回圖庫後，點開 B 仍可貼上。B 成功取得來源曝光與具名遮罩，單次復原後回到原曝光及原遮罩。SwiftPM 共 2,756 項，2,734 通過、22 跳過、0 失敗。iPad Release 產品建置通過。

[驗測報告](../../testing/reports/2026-11-28-mac-ipad-input-legibility.md#ipad-窄窗跨照片複製調整2026-12-03) · [實機證據](../../../build/ui-qa/ipad-clipboard-2026-12-03/evidence/clipboard-device-summary.json)

### 跨照片複製調整的簽署版實機驗收（2026-12-03）

**PASS**　新版 Release 0.1.0（build 4）使用本機開發簽章，已安裝至 iPad，裝置讀回相同版本及組建。使用 403.5 × 834 pt 實機窄窗、繁體中文最大無障礙字級及兩張合成 DNG。複製時勾選「包含局部調整」，關閉 A 回圖庫後開啟 B，仍可貼上。B 的曝光顯示由 −0.5 變成與 A 相同的 1.2，遮罩換成 A 的同一識別碼。按一次「復原」後，B 的曝光回到 −0.5，原遮罩以相同識別碼回來。

正式 App 實機 XCTest 1 項通過。測後還原系統字級。遮罩舊案例、旁白與實體鍵盤依指示跳過。

[驗測報告](../../testing/reports/2026-11-28-mac-ipad-input-legibility.md#正式-ipad-release-跨照片複製調整實機驗收2026-12-03) · [實機證據](../../../build/ui-qa/ipad-clipboard-release-installed-2026-12-03/evidence/clipboard-release-summary.json)

## iPad 窄窗 build 4 交付收尾（2026-12-03）

**狀態**　完成。Release 0.1.0（build 4）已在 iPad 安裝，本輪封裝同一個本機開發簽署版。簽署 ZIP 解壓後與原 App 逐檔相同，簽章通過。來源補丁已在乾淨基準套用，比對 535 份產品與測試檔案一致。

**既有驗收**　build 4 的跨照片複製、貼上與單次復原，已在 403.5 × 834 pt 實機窄窗、最大無障礙字級通過。沿用 SwiftPM 2,756 項（22 跳過、0 失敗）及既有窄窗導覽、遮罩的驗測紀錄。封裝輪未重跑案例。

**延後補測**

1. VoiceOver 畫布直通。用手指在旁白全程開啟時繪製及擦除，待補測。
2. 實體鍵盤。曝光欄實按 Return 提交及 Esc 取消，待補測。

[交付目錄說明](../../../build/ui-qa/ipad-narrow-0.1.0-build-4-delivery/README.md) · [簽署 Release](../../../build/ui-qa/ipad-narrow-0.1.0-build-4-delivery/LumaHarborPad-0.1.0-iPad-Release-local.zip) · [來源與驗測](../../../build/ui-qa/ipad-narrow-0.1.0-build-4-delivery/LumaHarbor-iPad-narrow-0.1.0-source-and-QA.zip) · [封裝報告](../../testing/reports/2026-11-28-mac-ipad-input-legibility.md#ipad-窄窗-build-4-交付封裝2026-12-03)

**本機提交**　程式與測試提交為 `0cd666dc778b38e26555fb03b5160a2055b84dba`，與本節的 build 4 封裝來源相符。接手位置和兩項延後補測見[交接紀錄](../../coordination/2026-12-03-ipad-narrow-build-4-handoff.md)。
