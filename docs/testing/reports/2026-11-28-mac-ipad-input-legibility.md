# Mac 與 iPad 輸入欄位與文字可讀性驗測

日期為 2026-11-28。任務分支為 `codex/ui-input-legibility`，起點為 `origin/main` 的 `f416fece8324ba4d8f576db2399c3879892ed304`。驗測候選提交為 `74814b8f05d4dfe990a62da0a9eb6055f8c3cce7`。以自行產生的測試 DNG 和隔離的圖庫擷取前後畫面。

## 基準與調整

- Mac 在 300 pt 檢閱器實際顯示的數值欄寬為 68 pt，扣除內距僅剩 48 pt。AppKit 量得原始錯誤提示中的範圍文字在單行需要約 153 pt。改為 84 pt 欄寬、14 pt 數值和垂直置中，並把錯誤提示移到完整調整列下方。
- iPad 原生數值字級在標準和無障礙大字級下皆為 17 pt。改成依 Dynamic Type 縮放，標準寬度改為 96 pt 並保有至少 44 pt 欄高。需要時標籤及微調按鈕會分列，調整分類會改用選單。寬度不足時，復原與重做以可輔助辨識的圖示呈現。
- 兩平台原先在淺色模式仍用白色加減圖示。新配色讓數值和主要標籤維持高對比，提示文字淡一階，錯誤搭配訊息、圖示和外框。以 sRGB 公式在指定的欄位及參考面色上檢查，標準配色文字最低為 6.30:1。自動測試也覆蓋提高對比的配色和欄位邊框。這是指定色對的量測。
- Mac 的單張與批次匯出共用最大寬、高與 DPI 欄。iPad 的尺寸和 DPI 保留各自的欄位。兩平台的進階篩選有常駐標籤，檢閱器搜尋和關鍵說明套用相同的文字層級。

介面參考 [Adobe Lightroom 工作區指南](https://helpx.adobe.com/lightroom/desktop/introduction/customize-lightroom-workspace.html) 與 [Apple「照片」iPad 使用手冊](https://support.apple.com/zh-tw/guide/ipad/ipad735956e8/27/ipados/27)。驗測參考 [Apple 介面無障礙指南](https://developer.apple.com/design/human-interface-guidelines/accessibility)。

## 驗測結果

| 項目 | 狀態及證據 |
| --- | --- |
| 修改前完整 SwiftPM 測試 | PASS，2,733 項，22 項跳過，零失敗 |
| 修改後完整 SwiftPM 測試 | PASS，2,736 項，22 項跳過，零失敗。跳過項目是需要外部 RAW／Lightroom 素材或明確啟用的效能測試 |
| Mac 完整並行檢查建置 | PASS，`swift build -Xswiftc -strict-concurrency=complete` exit 0 |
| iPad 應用程式建置 | PASS，模擬器及通用 iOS 裝置目標各 exit 0，後者使用 `CODE_SIGNING_ALLOWED=NO` |
| Mac 原生 UI | PASS，繁中、300 pt 檢閱器、淺色／深色、匯出、篩選與設定。原生數值欄提交 `-1,5` 得 `-1.5`，取消和非法文字保留 `-1.5`；候選版畫面顯示錯誤提示和外框 |
| iPad 模擬器原生 UI | PASS，iPad Pro 11 吋（M4）、iPadOS 18.6。繁中直向編輯、匯出、篩選與設定，及候選版橫向檢閱器均擷取並檢查。另以 Device Hub 點選加號和重設，曝光從 0.0 到 0.1 再回到 0.0 |
| iPad 窄欄與大字級 | PASS，460 pt 模擬視窗、德文、深色與「提高對比」。原生數值字級從基準版 17 pt 到候選版 31 pt，候選欄高 48 pt。輸入 `-1,5` 得 `-1.5`，非法文字保留值，原生欄附驗證提示 |
| 系統 Split View 與實體 iPad | 初次驗測未執行。原生並排視窗的結果見下方補測。 |

SwiftPM 測試指令為 `swift test --scratch-path <QA>/mac-candidate -j 8`。iPad 建置指令為 `xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Debug -destination <destination> -derivedDataPath <QA> CODE_SIGNING_ALLOWED=NO build`，兩個目標使用 `generic/platform=iOS Simulator` 和 `generic/platform=iOS`。新增的測試涵蓋窄欄排列、無障礙字級和配色對比，既有測試涵蓋數值驗證、復原及匯出選項接線。

畫面副本用啟動參數提供合成 DNG 和驗測路徑，並以原生 AppKit／UIKit 欄位進行輸入。macOS 截圖由測試程序擷取自身視圖，iPad 使用 `xcrun simctl io screenshot`。前後對照圖存放在任務工作樹的忽略目錄 `build/ui-qa/`，左側為基準、右側為候選。實際分支上的程式碼與測試不含此驗測啟動路徑。

## 系統分割視窗補測

候選版為 `codex/ui-input-legibility` 的 `0e346d880befa76a94efeb9ac1a18b2c811678af` 加本機的三份產品來源和一份版面測試差異。測試時這四份差異的 SHA-256 為 `4f291463bb02a3c5d993858fbd19e7a3aa096710a2e118a2f5c82debf53c1c7e`。

- 320 pt 系統分割窗原先讓重設按鈕超出視窗右緣。浮動檢閱器改為遵守可用的寬高，調整列依實際寬度將數值欄與操作按鈕分列。窄窗和鍵盤遮擋的版面規則均有 SwiftPM 測試。
- iPadOS 18.6 模擬器的原生 Split View 縮至 320 pt。淺色標準字級的曝光數值為 17 pt，欄高 44 pt。深色、提高對比及無障礙大字級的數值為 31 pt，欄高 48 pt。XCTest 確認兩種模式均可輸入 `-2.3` 並重設。深色大字級捲動後，數值欄與 44 × 44 pt 的重設按鈕都完整可見。兩次 XCTest 各 1 項通過，exit 0。
- iPad Pro 11 吋（第 3 代，iPadOS 27.3）以獨立 QA App 與系統 App 並排。XCTest 透過原生分隔線將視窗從 592 pt 拉到 405.5 pt。兩次測試均通過負小數輸入、拒絕超出範圍的 `-6.0`、顯示錯誤、微調與重設。標準模式數值為 17 pt，欄高 44 pt。針對 QA App 設定無障礙大字級與提高對比後，數值為 31 pt，欄高 48 pt。兩次 XCTest 各 1 項通過，exit 0。實體鍵盤與 VoiceOver 未測。
- 原生輸入欄回報的數值文字與產品欄位底色對應至淺色 14.69:1、深色 12.48:1。以 sRGB 配色計算。配色測試涵蓋標準及提高對比模式的數值、提示與錯誤文字，門檻為 4.5:1。
- `swift test --scratch-path <QA-build> -j 8` 共 2,738 項，2,716 通過、22 跳過、0 失敗，exit 0。`swift build --scratch-path <QA-build> -Xswiftc -strict-concurrency=complete -j 6` exit 0，輸出既有並行警告。產品的 `xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Debug -destination <destination> CODE_SIGNING_ALLOWED=NO build` 在 `generic/platform=iOS Simulator` 和 `generic/platform=iOS` 皆 exit 0。並排 XCTest 使用 `xcodebuild -project <QA-project> -scheme SplitViewQA -destination <destination> -parallel-testing-enabled NO -only-testing:<case> test`。模擬器使用 `CODE_SIGNING_ALLOWED=NO`，實機使用本機簽章。

截圖收錄於工作樹的 `build/ui-qa/`。實機圖擷取 QA App 的視窗區域。

- [模擬器 320 pt 淺色](../../../build/ui-qa/ipad-split-320-light.png)
- [模擬器 320 pt 深色大字級](../../../build/ui-qa/ipad-split-320-dark-large.png)
- [實機 405.5 pt 標準字級與錯誤提示](../../../build/ui-qa/ipad-split-device-validation.png)
- [實機 405.5 pt 大字級與提高對比](../../../build/ui-qa/ipad-split-device-large.png)

## 實體 iPad 鍵盤遠端補測

在同一候選版的實體 iPadOS 27.3、405.5 pt 原生並排窄窗，XCTest 以拉丁輸入配置逐鍵輸入 `-2.3` 和 `-1.4`。QA App 記錄兩個值都進入曝光欄草稿，進入草稿時的已提交值為 `0.0`。

硬體 Return 與 Esc 仍待驗證。遠端測試發送 `XCUIKeyboardKeyReturn`、`XCUIKeyboardKeyEscape` 和對應的 HID 事件後，QA App 仍回報焦點在曝光欄，已提交值為 `0.0`，最後的草稿為 `-1.4`。未觀察到這兩個控制鍵進入 App 的事件紀錄，無法用這次結果判定 App 對實體控制鍵的處理。完整鍵盤案例以 exit 65 結束。測後以實機畫面確認切回原本的注音輸入法。旁白維持關閉。

11 月 28 日另以 XCTest 送出換行，曝光從 `0.0` 提交為 `-2.3`。11 月 30 日重讀實機紀錄，仍無 `physicalKey` 事件。實體 Return 提交與 Esc 取消維持 `NOT RUN`。

## iPad 匯出與檢閱器補測

在 `0e346d880befa76a94efeb9ac1a18b2c811678af` 的候選工作樹補兩項修正。匯出表單原先用整數顯示已選 DPI，重開時將 `72.5` 顯示為 `72`。現在保留小數，整數仍顯示為 `300`。檢閱器的釘選按鈕原生可操作區域原為 `38.5 × 43 pt`。釘選、收藏、重設及清除搜尋改由按鈕內容提供至少 `44 × 44 pt` 的點按範圍。

- iPadOS 18.6 模擬器。修正前的 `testExportKeepsFractionalDPIWhenReopened` 與 `testInspectorPinRespondsAtTapTargetEdge` 各有一項斷言失敗，exit 65。修正後兩項均通過，`testExportDisplaysWholeDPIWithoutTrailingDecimal` 同時通過。無障礙大字級全寬版的釘選區域量得 `44 × 44 pt`，從區域角落點按可切換狀態。該次共 3 項、0 失敗，exit 0。
- `testSystemSplitViewInput` 另以原生並排將視窗從 504 pt 調至 320 pt。釘選和收藏區域完整可見，釘選區域為 `44 × 44 pt`，角落點按可切換。1 項、0 失敗，exit 0。兩次使用 `xcodebuild -project <QA-project> -scheme SplitViewQA -destination <iPad-simulator> -parallel-testing-enabled NO -only-testing:<case> CODE_SIGNING_ALLOWED=NO test`。
- `swift test --scratch-path <QA-build> -j 6 --filter 'PadExportOptionsTests|PadEditorLayoutPolicyTests|InspectorNavigationModelTests|PadEditorCompositionContractTests'` 共 63 項、0 失敗，exit 0。

## 實體 iPad 匯出 DPI 與工具列複驗

2026-11-28 使用 iPad Pro 11 吋（第 3 代，iPadOS 27.3）和獨立簽署的 QA App。以合成 DNG、預填 DPI 及預填搜尋詞驗測。候選基準為 `0e346d880befa76a94efeb9ac1a18b2c811678af`。驗測前逐檔比對工作樹與 QA 工程的五份產品來源差異，該批差異的 SHA-256 為 `c5527551b841fcf564ee317920d3e414239880f68927a982904c05d14acf3e6e`。

| 項目 | 405.5 pt 並排窄窗結果 |
| --- | --- |
| 匯出 DPI | `testPhysicalFractionalDPIAfterReopening` 與 `testPhysicalWholeDPIAfterReopening` 皆通過。關閉表單後，由編輯器工具列重新開啟，顯示值仍分別為 `72.5` 與 `300`。 |
| 釘選、收藏及重設 | `testPhysicalNarrowInspectorToolbarTargets` 通過。三個點按範圍皆為 `44 × 44 pt` 並完整在視窗內。從左上角內縮 3 pt 點按可切換釘選與收藏。以加號調整曝光至 `0.1` 後，點按工具列重設的角落可恢復 `0.0`。 |
| 清除搜尋 | `testPhysicalNarrowInspectorClearSearchTarget` 通過。無障礙大字級下仍有完整 `44 × 44 pt` 點按範圍。從左上角內縮 3 pt 點按會清除 `Exposure` 搜尋詞並回到調整欄。 |

使用 `xcodebuild -project <QA-project> -scheme SplitViewQA -destination <physical-iPad> -parallel-testing-enabled NO -only-testing:<case> test` 選跑上述 4 項。4 項通過、0 失敗、0 跳過，exit 0。透過 `xcrun devicectl device info voiceover` 確認旁白關閉。鍵盤驗收暫緩。

## iPad 圖庫批次選取

320 pt 原生並排、德文、最大無障礙字級下，原本的選取數量顯示省略號。全選和清除仍擠在同一列，單字被拆成數行。調整後，選取數量可換行，操作依可用寬度同行或分列。操作至少有 `44 × 44 pt` 的點按範圍，批次選單圖示也收在此範圍內。八種語言各自提供「取消選取」與「批次操作」文案。

- iPadOS 18.6 模擬器。原版 `testLibrarySelectionControlsFitNarrowGermanLargeText` 以同列擠壓的斷言失敗，exit 65。最終候選在 320 pt 通過德文最大字級分列、批次選單開啟與取消選取，以及英語標準字級同行。快取設定也通過邊角點按及重新啟動後的選項保存。最終共 3 項、0 失敗、0 跳過，exit 0。
- 實體 iPad Pro 11 吋（第 3 代，iPadOS 27.3）。`testPhysicalLibrarySelectionControlsAtLargestText` 在 405.5 pt 並排窄窗確認德文最大字級下的三個操作完整可見，可以開啟批次選單、進入並關閉關鍵字表單，再取消選取。1 項、0 失敗、0 跳過，exit 0，旁白關閉。兩個目標使用 `xcodebuild -project <QA-project> -scheme SplitViewQA -destination <destination> -parallel-testing-enabled NO -only-testing:<case> test`。
- `swift test --scratch-path <QA-build> -j 5 --filter 'PadLibraryAccessibilityContractTests|PadBatchContractTests|LibraryBrowserGridFlowTests|PadLibraryCompositionContractTests|EightLanguageLocalizationGateTests|LocalizationKeyParityContractTests'` 共 79 項、0 失敗，exit 0。

本輪新增的 `PadLibraryGrid.swift` 與八份語系差異 SHA-256 為 `9d17793bd2df6fe6166dae95f04dba4a3047cc9e3dafc40e767f34f39da7f323`，已和獨立 QA 工程逐檔比對。前後畫面使用合成 DNG。[修正前](../../../build/ui-qa/ipad-library-selection-320-before.png)・[修正後](../../../build/ui-qa/ipad-library-selection-320-after.png)

## iPad 進階篩選（2026-11-30）

在 320 pt 並排窄窗用德文與最大無障礙字級重現入口難以找到、標題與評分值截斷、日期控制超出視窗。實機前次測得原生工具列的「取消」高度為 36 pt。修正後，「進階篩選」排在選單首項。標題與目前的評分、旗標值可分行顯示，大字級的「取消」固定在表單上方，「套用」和「清除篩選」固定在下方，並依可用寬度排列。起訖日期各自分列，日期控制使用原生精簡樣式。

- **320 pt 原生分割窗模擬器 `PASS`**。iPadOS 18.6，德文。透過獨立 QA App，`testAdvancedFilterHeadingAtLargestText`、`testNarrowAdvancedFilterActionsAtStandardText`、`testNarrowAdvancedFiltersAtLargestText` 共 3 項通過，0 失敗、0 跳過，exit 0。最大字級下目視確認標題完整，三個操作各至少 `44 × 44 pt`。驗證評分與旗標的目前值、切換評分、啟用日期篩選、起訖日期欄位落在視窗內，以及套用、取消與清除後重新開啟表單的結果。[標題截圖](../../../build/ui-qa/ipad-advanced-filter-320-heading.png)・[日期截圖](../../../build/ui-qa/ipad-advanced-filter-320-dates.png)
- **iPad 產品建置 `PASS`**。`xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -destination 'generic/platform=iOS' -derivedDataPath <build-dir> -jobs 5 CODE_SIGNING_ALLOWED=NO build` exit 0。

候選工作樹為 `codex/ui-input-legibility`，HEAD `0e346d880befa76a94efeb9ac1a18b2c811678af`。進階篩選相關的 `PadLibraryFilterSheet.swift`、`PadLibraryGrid.swift` 與八份語系差異 SHA-256 為 `78a03c2dd975cffc42c55a80ab6620d56362a625ae9e7c8a0bef79f07401207a`。兩個 QA 目標都使用逐檔比對相同的來源，透過 `xcodebuild -project <QA-project> -scheme SplitViewQA -destination <destination> -derivedDataPath <build-dir> -parallel-testing-enabled NO -only-testing:SplitViewUITests/SplitViewTests/<case> test` 選跑測試。鍵盤驗收暫緩。

- **405.5 pt 實體 iPad 並排窄窗 `PASS`**。iPad Pro 11 吋（第 3 代，iPadOS 27.3），德文與最大無障礙字級。`testPhysicalNarrowAdvancedFiltersAtLargestText` 最終執行 1 項，1 通過、0 失敗、0 跳過。畫面確認標題完整換行。取消、套用、清除篩選的點按區域均位於視窗內，分別為 `262 × 63.5 pt`、`299 × 77.5 pt`、`318.5 × 125.5 pt`。起訖日期控制均完整可見且可操作。重開表單驗證套用會保存日期範圍，取消會保留上次套用的範圍，清除後日期篩選關閉。較早的測試曾在準備並排視窗與尋找工具列入口時中斷。最終結果由 `xcresulttool get test-results summary` 和 XCTest 紀錄交叉核對。測後以 `devicectl device info voiceover` 確認旁白關閉。[標題截圖](../../../build/ui-qa/ipad-advanced-filter-405-heading.png)・[日期截圖](../../../build/ui-qa/ipad-advanced-filter-405-dates.png)
- **候選工作樹完整 SwiftPM `PASS`**。`swift test --scratch-path <QA-build> -j 6` 執行 2,738 項，2,716 通過、22 跳過、0 失敗，exit 0。與實機 QA 工程逐檔核對兩份篩選來源與八份語系檔，10 份均相符。

### 大字級表單操作列

最大無障礙字級下，固定在底部的「清除篩選」可能換成多行，佔用大量表單空間。將它移至可捲動表單末端，底部保留「套用」。取消仍在表單上方。此版面適用於無障礙字級，標準字級採原有的操作列。

- **320 pt 模擬器**。德文最大無障礙字級的「套用」底緣距視窗底部由 `228.5 pt` 降至 `33 pt`，表單可視高度增加 `195.5 pt`。修改前新增的版面斷言失敗，exit 65。修改後 `testAdvancedFilterHeadingAtLargestText`、`testNarrowAdvancedFilterActionsAtStandardText` 與 `testNarrowAdvancedFiltersAtLargestText` 均通過。共 3 項、0 失敗、0 跳過，exit 0。
- **405.5 pt 實體 iPad**。同一台 iPad 在德文最大無障礙字級下，表單可視高度增加 `133.5 pt`。「套用」底緣距視窗底部由 `161.5 pt` 降至 `28 pt`。捲至表單末端的「清除篩選」可點按，區域為 `365.5 × 155.5 pt`。`testPhysicalNarrowAdvancedFiltersAtLargestText` 驗證套用會保存日期範圍，取消會保留上次套用的範圍，清除後日期篩選關閉。共 1 項、0 失敗、0 跳過，exit 0。測前與測後皆確認旁白關閉。[實機修改前](../../../build/ui-qa/ipad-advanced-filter-405-heading.png)・[實機修改後](../../../build/ui-qa/ipad-advanced-filter-405-compact-footer.png)
- **回歸與建置**。沿用上方 `SplitViewQA` 的 `xcodebuild test` 指令和獨立 QA App。模擬器及實機 QA 工程的 `PadLibraryFilterSheet.swift` 與候選工作樹逐檔比對相符，檔案 SHA-256 為 `92bf948f940ce716788a3a9a72c13a3aa5240fe2d2aac5298984dbdffa6536df`。`swift test --scratch-path <QA-build> -j 6` 共 2,738 項，22 跳過、0 失敗，exit 0。iPad 產品以 `generic/platform=iOS` 和 `CODE_SIGNING_ALLOWED=NO` 建置，exit 0。

### 日期範圍與套用按鈕

無障礙字級使用較短的「日期範圍」文案，切換開關的輔助使用名稱仍為「依拍攝日期篩選」。八種語言均提供短版。底部操作列在無障礙字級下每側留白由 `16 pt` 改為 `8 pt`，讓「套用」可使用更多橫向空間。

- **320 pt 模擬器**。德文最大無障礙字級。修改前新增的兩項版面斷言均失敗，exit 65。「套用」由 `139.5 pt` 降至 `77.5 pt`，可完整顯示在一行。日期開關由 `395.5 pt` 降至 `147.5 pt`。修改後 `testAdvancedFilterHeadingAtLargestText`、`testNarrowAdvancedFilterActionsAtStandardText` 與 `testNarrowAdvancedFiltersAtLargestText` 皆通過。共 3 項、0 失敗、0 跳過，exit 0。
- **405.5 pt 實體 iPad**。德文最大無障礙字級。日期開關的標籤由四行降為一行，點按區由 `365.5 × 279.5 pt` 變為 `365.5 × 93.5 pt`。XCTest 仍可用完整的輔助使用名稱尋找並切換開關。起訖日期欄完整可見且可操作。`testPhysicalNarrowAdvancedFiltersAtLargestText` 通過套用日期範圍、取消保留原範圍與清除重設。共 1 項、0 失敗、0 跳過，exit 0。測前和測後均確認旁白關閉。[實機修改前](../../../build/ui-qa/ipad-advanced-filter-405-date-toggle-before.png)・[實機修改後](../../../build/ui-qa/ipad-advanced-filter-405-date-toggle-after.png)
- **回歸與建置**。沿用 `SplitViewQA` 獨立 QA 工程與上方的 `xcodebuild test` 指令。兩個 QA 目標與產品工作樹逐檔核對 `PadLibraryFilterSheet.swift` 和八份語系檔，9 份均相符。表單來源 SHA-256 為 `99b15a0944d2c80124ec9f8a616794f01d49873997477afc9e2741f036ff37ed`。`swift test --scratch-path <QA-build> -j 6` 執行 2,738 項，22 跳過、0 失敗，exit 0。`plutil -lint` 檢查八份語系檔全部通過。iPad 產品以 `generic/platform=iOS` 和 `CODE_SIGNING_ALLOWED=NO` 建置，exit 0。

## iPad 檢閱器工具與已調整（2026-11-30）

窄窗的「工具」入口整合分類、搜尋和收藏。「已調整」只列目前照片有修改的區段。三種列表使用相同的展開與定位路徑，重複選同一工具也可定位。最大字級的浮動面板縮短頂欄，儲存資訊可在「資訊」查看。曲線展開後先顯示通道與圖表，重設可從下方選單操作。

| 驗測 | 結果 |
| --- | --- |
| 405.5 pt 實體並排窄窗 | iPad Pro 11 吋（第 3 代，iPadOS 27.3），德文最大無障礙字級。兩入口各 `344 × 53 pt`，搜尋欄 `328 × 74 pt`。輸入 `Kurve` 可找到曲線，收藏後捲離畫面，再點收藏列可回到完整 `284 × 170 pt` 曲線圖與 RGB 選單。白平衡跳轉讓滴管完整可見。曝光調整後，從「已調整」回到「基本」仍保有調整值。`testPhysicalInspectorBrowseAtLargestText` 1 通過、0 跳過、0 失敗，exit 0。 |
| 320 pt 模擬器 | iPadOS 18.6，德文最大無障礙字級。`testNarrowInspectorEntriesAtLargestText` 覆蓋相同的搜尋、收藏、完整曲線圖、白平衡與曝光往返。1 通過、0 跳過、0 失敗，exit 0。 |
| SwiftPM 與 iPad 建置 | `swift test --scratch-path <QA-build> -j 6` 共 2,744 項，2,722 通過、22 跳過、0 失敗，exit 0。`xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build` exit 0。8 份語系檔語法檢查與 `git diff --check` 皆通過。 |

候選分支 `codex/ui-input-legibility`，HEAD `0e346d880befa76a94efeb9ac1a18b2c811678af`。兩台驗測環境使用同一批候選產品來源和合成 DNG。獨立 `SplitViewQA` 工程使用 `xcodebuild -scheme SplitViewQA -destination <destination> -parallel-testing-enabled NO -only-testing:SplitViewUITests/SplitViewTests/<case> test`。兩端各核對 22 份產品來源，來源 SHA-256 清單摘要為 `415c3437ae95bf22f63ec3ab5f203ceff42757142682313cc8b6ee1c4383a2cf`。實機測前後的旁白均為關閉。Hands-on VoiceOver 為 `NOT RUN`。

- [實機工具搜尋](../../../build/ui-qa/ipad-inspector-tools-2026-11-30/device-graph-touch-inspector-search-curve.png)
- [實機曲線與 RGB 通道](../../../build/ui-qa/ipad-inspector-tools-2026-11-30/device-graph-touch-inspector-curve-target.png)
- [實機已調整清單](../../../build/ui-qa/ipad-inspector-tools-2026-11-30/device-graph-touch-inspector-adjusted-basic.png)


## iPad 調整畫筆遮罩快速預覽（2026-11-30）

- **候選**　`codex/ui-input-legibility`，HEAD `0e346d880befa76a94efeb9ac1a18b2c811678af` 與本機差異。27 份同步產品來源逐檔 SHA-256 核對一致。預覽的工作包括 `LocalAdjustmentsPanel`、`BrushMaskOverlayView`、`BrushMaskRenderer`、`EditorSession`、兩個 iPad 接點及八語字串。
- **實機**　iPad Pro 11 吋（第 3 代，iPadOS 27.3），原生 405.5 pt 並排窄窗。獨立 `SplitViewQA` 使用德文、`accessibilityExtraExtraExtraLarge` 與合成 DNG。 `testPhysicalMaskPreviewAtLargestText` 1 項，0 跳過、0 失敗，exit 0。預覽隱藏時按鈕為 276 × 125.5 pt。實機截圖確認 Mask A、Mask B 及「Maske anzeigen」完整可讀。這一輪驗收時旁白關閉，另見下方補測。
- **模擬器**　320 pt 並排窄窗使用相同語言、字級與 RAW。`testNarrowMaskPreviewAtLargestText` 1 項，0 跳過、0 失敗，exit 0。德文按鈕完整換行。
- **覆蓋證據**　兩端各通過 8 項截圖固定區域像素檢查。只顯示所選遮罩，關閉時還原原區域。保持預覽開啟時，從 1 筆增加至 2 筆畫筆，再提交第 3 筆擦除。擦除區與繪畫前取樣一致。切換遮罩清除先前覆蓋，手動開啟時顯示新遮罩。眼睛按鈕切換時筆數不變。
- **命令**　`swift test --scratch-path <qa-root>/swiftpm -j 6` 共 2,750 項、22 跳過、0 失敗，exit 0。`xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build` exit 0。`plutil -lint Sources/Localization/Resources/*.lproj/Localizable.strings` 與 `git diff --check` 通過。
- **本機證據**　 [405.5 pt 實機按鈕](../../../build/ui-qa/ipad-mask-preview-2026-11-30/device/device-brush-mask-toggle.png)、[實機畫筆覆蓋](../../../build/ui-qa/ipad-mask-preview-2026-11-30/device/device-mask-painted.png)、[實機擦除後覆蓋](../../../build/ui-qa/ipad-mask-preview-2026-11-30/device/device-mask-erased.png)。同一忽略目錄保存 `device/`、`sim/`、來源摘要、測試流程、合成 DNG 和驗測摘要。首次功能通過但文字截斷的畫面保留在 `first-device/`、`first-sim/`。


### VoiceOver 實機補測

- **條件**　同一候選版，以獨立 `SplitViewQA` 在 iPad Pro 11 吋（第 3 代、iPadOS 27.3）、原生 405.5 pt 並排窄窗、德文最大無障礙字級開啟合成 RAW。與工作樹逐檔核對 27 份產品來源，SHA-256 一致。
- **播報與焦點**　XCTest 的 iPadOS VoiceOver 服務擷取 `Mask A Button`。用旁白雙點預覽按鈕後，依序擷取 `Maske ausblenden`（隱藏遮罩）及 `Maske anzeigen`（顯示遮罩）。每次雙點之後未發送移焦手勢，且兩張系統焦點框截圖均框住預覽按鈕。通用 XCTest `hasFocus` 欄位在此實機回傳 `false`，焦點以旁白目前播報及系統焦點框判定。
- **完整流程**　已以旁白雙點從未選取狀態選取 Mask A。選取前預覽按鈕不存在，選取後顯示「Maske anzeigen」。用旁白的「下一項」捲到預覽按鈕，維持旁白啟用完成顯示和隱藏。實機已獨立確認三張原生焦點框，分別是選取前的遮罩名稱、顯示後與隱藏後的同一個預覽按鈕。
- **結果**　完整補跑 `testPhysicalMaskVoiceOverAtLargestText` 1 項通過，0 跳過、0 失敗，exit 0。先前補跑在選取後查詢離屏按鈕的 XCTest hittability 時中止，改用旁白導覽後通過。測前旁白關閉，測後已還原關閉。產品程式碼沿用同一候選版。
- **證據**　[選取前的遮罩焦點](../../../build/ui-qa/ipad-mask-preview-2026-11-30/voiceover/final/voiceover-mask-name.png)、[顯示後的旁白焦點](../../../build/ui-qa/ipad-mask-preview-2026-11-30/voiceover/final/voiceover-shown.png)、[隱藏後的旁白焦點](../../../build/ui-qa/ipad-mask-preview-2026-11-30/voiceover/final/voiceover-hidden.png)、[實機播報摘要](../../../build/ui-qa/ipad-mask-preview-2026-11-30/voiceover/final/test-summary.txt)。


### VoiceOver 從 Mask A 切換到 Mask B

- **條件**　同一候選版、405.5 pt iPad Pro 11 吋（第 3 代，iPadOS 27.3）並排窄窗、德文最大無障礙字級。QA 專用合成遮罩置於照片左右側，畫布區為 405.5 × 270 pt，面板保持開啟可同時擷取覆蓋與焦點。
- **播報與焦點**　Mask A 的覆蓋已開啟。旁白導覽到 Mask B 時念出 `Mask B Button`，雙點後立即擷取 `Mask B`。中間沒有移焦手勢，原生焦點框仍在 Mask B。之後用旁白「下一項」到達預覽按鈕，雙點後念出 `Maske ausblenden`，焦點框留在預覽按鈕。
- **覆蓋**　6 項固定區域像素比對通過。從 Mask A 切到 B 後，A 左側覆蓋區回到原本的取樣值，最大通道差 0.0。B 右側區保持原色，手動開啟 B 後右側出現覆蓋，A 區仍為原色。
- **結果**　`testPhysicalSwitchMasksWithVoiceOverAtLargestText` 1 項通過，0 跳過、0 失敗，exit 0。27 份產品來源 SHA-256 一致。旁白已還原關閉。
- **證據**　[Mask A 覆蓋已開啟](../../../build/ui-qa/ipad-mask-preview-2026-11-30/voiceover/mask-switch/device-voiceover-switch-a-shown.png)、[選取後的 Mask B 焦點](../../../build/ui-qa/ipad-mask-preview-2026-11-30/voiceover/mask-switch/device-voiceover-switch-b-selected.png)、[手動開啟 Mask B 覆蓋](../../../build/ui-qa/ipad-mask-preview-2026-11-30/voiceover/mask-switch/device-voiceover-switch-b-shown.png)、[像素比對](../../../build/ui-qa/ipad-mask-preview-2026-11-30/voiceover/mask-switch/pixel-summary.txt)。


### VoiceOver 從 Mask B 切回 Mask A

- **條件與流程**　同一候選版與同一 iPad，405.5 pt 並排窄窗、德文最大無障礙字級。依序開啟 A，切到 B 並手動開啟 B。旁白用「上一項」回到 A 時念出 `Mask A Button`。在 B 預覽仍開啟時雙點選取 A，旁白目前播報立即為 `Mask A`，原生焦點框在雙點前後都框住 Mask A。
- **覆蓋**　右側 B 在切回 A 前有橘色覆蓋，切回後恢復未覆蓋的 RGB 取樣，最大通道差 0.0。左側 A 曾在同一輪顯示，切回後仍與最初未覆蓋時的 RGB 取樣相同，最大通道差 0.0。A 的預覽按鈕顯示 `Maske anzeigen`。
- **結果**　`testPhysicalReturnToMaskWithVoiceOverAtLargestText` 1 項通過，0 跳過、0 失敗，exit 0。10 項像素比對通過，包含切回 A 的 4 項比對。旁白已還原關閉。27 份同步產品來源 SHA-256 與工作樹一致。
- **證據**　[切回前 B 的覆蓋仍開啟](../../../build/ui-qa/ipad-mask-preview-2026-11-30/voiceover/mask-return/device-voiceover-switch-a-return-focused.png)、[切回後的 Mask A 焦點與覆蓋](../../../build/ui-qa/ipad-mask-preview-2026-11-30/voiceover/mask-return/device-voiceover-switch-a-returned.png)、[像素比對](../../../build/ui-qa/ipad-mask-preview-2026-11-30/voiceover/mask-return/pixel-summary.txt)。


### VoiceOver 手動重開 Mask A 預覽

- **條件**　405.5 pt iPad Pro 11 吋（第 3 代，iPadOS 27.3）實機並排窄窗、最大無障礙字級。繁體中文介面，用獨立 QA App 與合成遮罩驗收。
- **播報與焦點**　同一輪開啟 Mask A、切到 Mask B 並開啟 B，再以旁白切回 A。A 維持隱藏時，以「下一項」聚焦「顯示遮罩」並雙點。旁白立即播報「隱藏遮罩」。未額外移動焦點，按鈕前後兩張截圖的原生焦點框均留在 A 的預覽按鈕。
- **畫布覆蓋**　重開前後，A 區最大色彩通道差為 52.0。重開後 A 區與首次開啟 A 的取樣相同，B 區仍等於未覆蓋基準，兩項最大通道差均為 0.0。
- **結果**　`testPhysicalReopenMaskWithVoiceOverAtLargestText` 1 項通過，0 跳過、0 失敗，exit 0。13 項像素比對皆通過。27 份產品來源摘要與工作樹一致。已恢復旁白關閉。
- **證據**　[開啟前的按鈕焦點](../../../build/ui-qa/ipad-mask-preview-2026-11-30/voiceover/mask-reopen/device-voiceover-switch-a-reopen-focused.png)、[開啟後的按鈕焦點](../../../build/ui-qa/ipad-mask-preview-2026-11-30/voiceover/mask-reopen/device-voiceover-switch-a-reopened.png)、[旁白播報](../../../build/ui-qa/ipad-mask-preview-2026-11-30/voiceover/mask-reopen/test-summary.txt)、[像素比對](../../../build/ui-qa/ipad-mask-preview-2026-11-30/voiceover/mask-reopen/pixel-summary.txt)。


### VoiceOver 關閉重開後的 Mask A 預覽

- **條件與流程**　405.5 pt iPad Pro 11 吋（第 3 代，iPadOS 27.3）並排窄窗、繁體中文最大無障礙字級。在同一輪開啟 A、切到 B 並開啟 B、切回 A、重開 A。維持預覽按鈕焦點，雙點 A 的「隱藏遮罩」。
- **畫布覆蓋**　關閉前後 A 區最大色彩通道差為 52.0。關閉後 A 和 B 各自回到或維持原始未覆蓋取樣，兩區與基準的最大差均為 0.0。
- **播報與焦點**　雙點後旁白立即播報「顯示遮罩」。未移動焦點，關閉前後同一顆預覽按鈕的原生焦點框可見。按鈕實測 276 × 63.5 pt。
- **結果**　`testPhysicalCloseReopenedMaskWithVoiceOverAtLargestText` 1 項通過，0 跳過、0 失敗，exit 0。16 項像素比對通過。27 份同步產品來源 SHA-256 與工作樹一致，iPad 旁白已還原關閉。
- **證據**　[關閉前的覆蓋與焦點](../../../build/ui-qa/ipad-mask-preview-2026-11-30/voiceover/mask-close/device-voiceover-switch-a-reopened.png)、[關閉後的覆蓋與焦點](../../../build/ui-qa/ipad-mask-preview-2026-11-30/voiceover/mask-close/device-voiceover-switch-a-closed-again.png)、[旁白播報](../../../build/ui-qa/ipad-mask-preview-2026-11-30/voiceover/mask-close/test-summary.txt)、[像素比對](../../../build/ui-qa/ipad-mask-preview-2026-11-30/voiceover/mask-close/pixel-summary.txt)。


### VoiceOver 離開畫筆再返回 Mask A

- **環境**　405.5 pt iPad Pro 11 吋（第 3 代、iPadOS 27.3）並排窄窗、繁體中文最大無障礙字級。原隔離暫存已清除，從候選版本、保留的 QA 專案與合成 DNG 重建。27 份同步產品來源 SHA-256 與候選一致。
- **流程**　選取 Mask A 並開啟預覽。先以一般手勢切換檢閱器及將控制項捲進可視範圍，旁白用於執行「編輯裁切」、選回 Mask A 及重開預覽。進入裁切後畫筆畫布移除，預覽清空。選回 Mask A 後旁白念出名稱，原生焦點框仍在該列。手動重開時播報「隱藏遮罩」，焦點框留在預覽按鈕。
- **覆蓋**　返回後 A 區等於未覆蓋基準。手動重開後 A 區等於離開畫筆前的取樣，B 區在各次取樣保持隱藏。比對左右兩個固定區域共 8 項，均通過。
- **結果**　`testPhysicalExitAndReturnToBrushWithVoiceOverAtLargestText` 1 項通過，0 跳過、0 失敗，exit 0。測後還原旁白關閉。兩次前置測試卡在開啟自動化，關閉控制中心後解除。另一次純旁白導覽未能定位離屏的「裁切」，最終流程先將控制項捲入再用旁白操作。
- **證據**　[選回 Mask A 預覽關閉](../../../build/ui-qa/ipad-mask-preview-2026-11-30/voiceover/tool-exit/device-voiceover-tool-exit-a-returned.png)、[手動重開覆蓋](../../../build/ui-qa/ipad-mask-preview-2026-11-30/voiceover/tool-exit/device-voiceover-tool-exit-a-reopened.png)、[播報與測試摘要](../../../build/ui-qa/ipad-mask-preview-2026-11-30/voiceover/tool-exit/test-summary.txt)、[像素比對](../../../build/ui-qa/ipad-mask-preview-2026-11-30/voiceover/tool-exit/pixel-summary.txt)。


## iPad 最大字級的畫筆模式

- **環境**　iPad Pro 11 吋（第 3 代、iPadOS 27.3）的 405.5 pt 並排窄窗、德文最大無障礙字級。以獨立 QA App 與合成 RAW 使用一般觸控。
- **舊版與新版**　分段控制的「Malen／Löschen」原各為 138 × 32 pt。iPad 無障礙字級改為兩個全寬按鈕，實測各 276 × 75.5 pt，名稱完整，勾號跟隨模式。沿用原畫筆模式設定，標準字級仍使用分段控制。
- **操作**　從兩個按鈕右側 90% 的位置點按，先在照片提交 `erase`，再提交 `paint`。實機 `testPhysicalBrushModeAtLargestText` 1 項通過，0 跳過、0 失敗，exit 0。VoiceOver 為 `NOT RUN`。
- **回歸**　`swift test --scratch-path <qa-root>/swiftpm -j 6` 2,750 項，22 跳過、0 失敗，exit 0。正式 iPad `xcodebuild` generic device build exit 0，`git diff --check` 通過。已核對 27 份產品來源 SHA-256。
- **證據**　[舊版分段](../../../build/ui-qa/ipad-mask-preview-2026-11-30/brush-mode/brush-mode-before.png)、[新版兩個模式](../../../build/ui-qa/ipad-mask-preview-2026-11-30/brush-mode/brush-mode-after.png)、[擦除選取狀態](../../../build/ui-qa/ipad-mask-preview-2026-11-30/brush-mode/brush-mode-erase-selected.png)。


## iPad 最大字級的畫筆參數

- **環境與基準**　iPad Pro 11 吋（第 3 代、iPadOS 27.3）405.5 pt 原生並排窄窗，德文最大無障礙字級，使用獨立 QA App、合成 RAW 與一般觸控。尺寸、羽化、流量、密度的滑桿各 276 × 31 pt，數值欄各 250.5 × 71 pt。欄位無重疊，現有滑桿與欄位可同步。
- **修正**　這四條滑桿與既有原生數值欄仍使用共用調整列。iPad 無障礙字級加大滑桿至 276 × 44 pt，中央沿用原生控制，額外的上下觸控區辨識橫向拖曳，垂直滑動交由面板。保留原生輸入、範圍與步進。
- **調整實測**　四個德文標籤與數值完整顯示，羽化名稱換行。從滑桿中線上方與下方各 20 pt 起手，每條均能調值且同步到數值欄。分別提交 `0,64`、`0,36`、`0,52`、`0,74`，再核對欄位與滑桿一致。
- **捲動實測**　從尺寸滑桿下緣垂直滑動，面板實測移動 118 pt，兩邊讀值前後均為 0.05。實機 `testPhysicalBrushParametersWithLargeSliderTargets` 與 `testPhysicalBrushSliderEdgeScrollsInspector` 2 項通過，0 跳過、0 失敗。
- **回歸**　正式 iPad generic device build 通過。SwiftPM 2,750 項、22 跳過、0 失敗。已核對實機 QA 的 28 份產品來源 SHA-256。
- **證據**　[尺寸](../../../build/ui-qa/ipad-mask-preview-2026-11-30/brush-parameters/after/brush-parameter-size-committed.png)、[羽化](../../../build/ui-qa/ipad-mask-preview-2026-11-30/brush-parameters/after/brush-parameter-feather-committed.png)、[流量](../../../build/ui-qa/ipad-mask-preview-2026-11-30/brush-parameters/after/brush-parameter-flow-committed.png)、[密度](../../../build/ui-qa/ipad-mask-preview-2026-11-30/brush-parameters/after/brush-parameter-density-committed.png)、[實機紀錄](../../../build/ui-qa/ipad-mask-preview-2026-11-30/brush-parameters/device-summary.txt)。


## iPad 調整筆刷遮罩重新命名

- **環境**　iPad Pro 11 吋（第 3 代、iPadOS 27.3）、405.5 pt 並排窄窗、德文最大無障礙字級。使用獨立 QA App 與合成 RAW，以一般觸控驗收。
- **版面**　改名按鈕實測 44 × 44 pt；名稱欄 365.5 × 73 pt，且有明確的「Name」輔助使用名稱；取消／儲存按鈕各 365.5 × 77.5 pt。改長名回到清單後，`Himmel am Horizont` 完整換成兩列。
- **實機流程**　取消不寫入歷史，空白不可儲存，提交時去除首尾空白。復原回到 `Mask A`，重做恢復新名稱。可用原選取遮罩顯示覆蓋，另一遮罩仍然存在。關閉文件並重新啟動 QA App，重新開啟同一個文件仍顯示新名稱。 `testPhysicalBrushMaskRenameAtLargestText` 1 項通過，0 跳過、0 失敗，exit 0。VoiceOver 操作未執行。
- **回歸**　完整 SwiftPM 2,751 項，22 跳過、0 失敗；正式 iPad 建置、`git diff --check` 通過。已核對實機 QA 的 28 份候選產品來源 SHA-256。
- **證據**　[改名表單](../../../build/ui-qa/ipad-mask-preview-2026-11-30/brush-rename/brush-rename-form.png)、[改名後預覽](../../../build/ui-qa/ipad-mask-preview-2026-11-30/brush-rename/brush-rename-preview.png)、[重新開啟後](../../../build/ui-qa/ipad-mask-preview-2026-11-30/brush-rename/brush-rename-reopened.png)、[測試摘要](../../../build/ui-qa/ipad-mask-preview-2026-11-30/brush-rename/device-summary.txt)。


## iPad「已調整」遮罩摘要

- **環境**　iPad Pro 11 吋（第 3 代、iPadOS 27.3）、405.5 pt 原生並排窄窗、德文最大無障礙字級。使用獨立 QA App、合成 RAW 與一般觸控。VoiceOver 結果見下方補測。
- **標記**　含已套用筆刷與全域曝光的測試照片，「局部調整」列完整顯示「Mit Maske」，實測 276 × 244.5 pt。全域曝光列沒有標記。模型驗證單純修復仍在「已調整」，啟用的漸層會標記，未套用的筆刷不會標記。
- **導覽**　點選有標記的列即顯示已展開的局部調整，不需額外捲動到區段。預覽、遮罩選取與復原歷史維持初始狀態。手動選取 Mask A 後預覽也保持關閉，點眼睛才產生覆蓋。工具搜尋的局部調整仍正常，只有「已調整」使用標記。
- **回歸**　`testPhysicalAdjustedMaskSummaryAtLargestText`、`testPhysicalAdjustedMaskSummaryIgnoresUnappliedBrushes`、`testPhysicalAdjustedMaskSummaryOnNeutralPhoto` 3 項通過、0 跳過、0 失敗，exit 0。正式 iPad 建置通過，SwiftPM 2,753 項、22 跳過、0 失敗，八語字串與差異檢查通過。核對 28 份 QA 與候選產品來源 SHA-256。
- **證據**　[已調整清單的遮罩標記](../../../build/ui-qa/ipad-mask-preview-2026-11-30/adjusted-mask-summary/adjusted-mask-summary.png)、[跳轉後局部調整與預覽關閉](../../../build/ui-qa/ipad-mask-preview-2026-11-30/adjusted-mask-summary/adjusted-mask-local-destination.png)、[草稿與停用遮罩](../../../build/ui-qa/ipad-mask-preview-2026-11-30/adjusted-mask-summary/adjusted-mask-drafts.png)、[實機摘要](../../../build/ui-qa/ipad-mask-preview-2026-11-30/adjusted-mask-summary/device-summary.txt)。


### VoiceOver 補測「已調整」遮罩摘要（2026-11-30）

- **環境**　同一台實機 405.5 × 834 pt 左側原生並排窄窗，繁體中文最大無障礙字級。XCTest 重開 App 後用 iPad 原生視窗控制恢復並排。
- **修正前**　摘要播報包含「局部調整、使用遮罩」，雙點後焦點落在「新增遮罩」。預覽仍關閉。[修正前焦點框](../../../build/ui-qa/ipad-mask-preview-2026-11-30/adjusted-mask-summary/voiceover/adjusted-voiceover-destination-before.png)
- **修正後**　原生旁白擷取到 `局部調整 , 使用遮罩 Button`。雙點之後未再發送移焦手勢，播報 `局部調整 展開 Button Heading`。原生焦點框從摘要列移到獨立的局部調整標頭。[摘要](../../../build/ui-qa/ipad-mask-preview-2026-11-30/adjusted-mask-summary/voiceover/adjusted-voiceover-summary.png) · [雙點後焦點](../../../build/ui-qa/ipad-mask-preview-2026-11-30/adjusted-mask-summary/voiceover/adjusted-voiceover-destination.png)
- **預覽**　雙點前後皆為 `none off empty`。左右兩側露出畫布各 34 × 515 px，前後 SHA-256 分別相同。復原仍無項目。
- **回歸**　`testPhysicalAdjustedMaskSummaryWithVoiceOverAtLargestText` 與原有 3 項觸控案例都通過，0 跳過、0 失敗、exit 0。正式 iPad 建置、SwiftPM 2,753 項（22 跳過、0 失敗）及差異檢查通過。29 份產品來源與隔離 QA 副本一致，VoiceOver 已還原關閉。[實機摘要](../../../build/ui-qa/ipad-mask-preview-2026-11-30/adjusted-mask-summary/voiceover/device-summary.txt)


### VoiceOver 從「局部調整」回到「已調整」（2026-12-01）

- **實機**　405.5 × 834 pt 左側原生並排窗，繁體中文最大無障礙字級。從「局部調整」聚焦「已調整」並雙點。修正前旁白仍念出「已選取，已調整」。[修前焦點](../../../build/ui-qa/ipad-mask-preview-2026-11-30/adjusted-mask-summary/voiceover/return/adjusted-voiceover-return-before.png)
- **回程**　雙點後直接擷取原生播報 `局部調整 , 使用遮罩 Button`。焦點框回到出發時的遮罩摘要。雙點後未再移焦。[出發摘要](../../../build/ui-qa/ipad-mask-preview-2026-11-30/adjusted-mask-summary/voiceover/return/adjusted-voiceover-summary.png) · [回到摘要](../../../build/ui-qa/ipad-mask-preview-2026-11-30/adjusted-mask-summary/voiceover/return/adjusted-voiceover-return.png)
- **預覽**　往返三個階段皆為 `none off empty`，兩側露出畫布各 34 × 515 px 的取樣 SHA-256 分別相同，復原維持無項目。
- **回歸**　XCTest 4 項通過，0 跳過、0 失敗，exit 0。正式 iPad 建置和 SwiftPM 2,753 項（22 跳過、0 失敗）通過。29 份來源與隔離 QA 副本一致，VoiceOver 已還原關閉。[實機摘要](../../../build/ui-qa/ipad-mask-preview-2026-11-30/adjusted-mask-summary/voiceover/return/device-summary.txt)


### VoiceOver 回到遮罩摘要後再次進入「局部調整」（2026-12-01）

- **條件**　405.5 × 834 pt iPad 實機左側原生並排窄窗，繁體中文最大無障礙字級。
- **操作**　VoiceOver 回到遮罩摘要後，直接在摘要列範圍外雙點。兩次操作之間未發送移焦手勢。原生焦點框再次移到「局部調整」標頭，播報 `局部調整 展開 Button Heading`。[回到摘要](../../../build/ui-qa/ipad-mask-preview-2026-11-30/adjusted-mask-summary/voiceover/reentry/adjusted-voiceover-return.png) · [再次進入的焦點框](../../../build/ui-qa/ipad-mask-preview-2026-11-30/adjusted-mask-summary/voiceover/reentry/adjusted-voiceover-reentry.png)
- **預覽**　四個階段皆為 `none off empty`。兩處露出畫布的 SHA-256 分別相同，復原無項目。
- **結果**　1 項 XCTest 通過，0 跳過、0 失敗、exit 0。29 份產品來源符合上一輪候選與隔離 QA。VoiceOver 已還原關閉。[實機摘要](../../../build/ui-qa/ipad-mask-preview-2026-11-30/adjusted-mask-summary/voiceover/reentry/device-summary.txt)


### VoiceOver 再次進入「局部調整」後手動開啟 Mask A 預覽（2026-12-01）

- **實機**　405.5 × 834 pt iPad 左側原生並排窄窗，繁體中文最大無障礙字級。從第二次進入局部調整接續，VoiceOver 全程開啟。
- **選取與播報**　選取時為 `Mask A off empty`。雙點「顯示遮罩」後為 `Mask A on ready`，旁白念出「隱藏遮罩」。開啟前後原生焦點框都在同一顆預覽按鈕。[預覽關閉](../../../build/ui-qa/ipad-mask-preview-2026-11-30/adjusted-mask-summary/voiceover/reentry/mask-a/adjusted-voiceover-mask-off.png) · [預覽開啟](../../../build/ui-qa/ipad-mask-preview-2026-11-30/adjusted-mask-summary/voiceover/reentry/mask-a/adjusted-voiceover-mask-on.png)
- **覆蓋**　A、B 兩個筆刷均啟用。兩側筆劃各取 9 × 9 px，A 出現橙色覆蓋，最大通道差 75.4。B 維持原色，最大通道差 0.0。[像素結果](../../../build/ui-qa/ipad-mask-preview-2026-11-30/adjusted-mask-summary/voiceover/reentry/mask-a/pixel-summary.txt)
- **結果**　1 項 XCTest 通過，0 跳過、0 失敗、exit 0。29 份候選產品來源與上一輪及隔離 QA 相同。VoiceOver 已還原關閉。[實機摘要](../../../build/ui-qa/ipad-mask-preview-2026-11-30/adjusted-mask-summary/voiceover/reentry/mask-a/device-summary.txt)


### 畫筆模式與四個參數的 VoiceOver（2026-12-01）

- **環境與基準**　405.5 pt iPad 原生並排左窗，繁體中文最大無障礙字級。重建隔離 QA 並核對 29 份候選來源。Mask A 基準及 A／B 畫布像素比對通過。[Mask A 基準](../../../build/ui-qa/ipad-mask-preview-2026-11-30/brush-voiceover/mask-a-baseline/device-summary.txt)
- **模式**　依序切換擦除與繪製。旁白分別念出「已選取，擦除」及「已選取，繪製」，焦點框留在剛切換的按鈕。[擦除](../../../build/ui-qa/ipad-mask-preview-2026-11-30/brush-voiceover/mode/brush-voiceover-mode-erase.png) · [繪製](../../../build/ui-qa/ipad-mask-preview-2026-11-30/brush-voiceover/mode/brush-voiceover-mode-paint.png)
- **參數**　旁白聚焦四個滑桿時可讀到名稱、數值及可調整。逐一以單指上滑和下滑改值，旁白念出更新值，與滑桿及原生數值欄一致。用旁白雙點原生數值欄，在 VoiceOver 開啟時輸入並以鍵盤送出尺寸 0.64、羽化 0.36、流量 0.52、密度 0.74，再核對滑桿和可操作焦點。[參數播報與數值](../../../build/ui-qa/ipad-mask-preview-2026-11-30/brush-voiceover/parameters/device-summary.txt)
- **結果**　Mask A 基準、畫筆模式、四個參數三個 XCTest 案例各自通過。VoiceOver 已還原關閉，候選產品來源與基準相同。


### 工具搜尋、收藏與白平衡的 VoiceOver（2026-12-01）

- **實機**　405.5 pt iPad 原生並排左窗，繁體中文最大無障礙字級。使用隔離 SplitViewQA 和合成 DNG。
- **曲線搜尋與收藏**　VoiceOver 搜尋 `curve` 後雙點，焦點落在「曲線」展開標頭。加入收藏後由收藏區再次開啟，焦點落在「色調曲線」RGB 選單，四通道值仍為 52%。[搜尋焦點](../../../build/ui-qa/ipad-mask-preview-2026-11-30/tools-voiceover/tools-voiceover-destination-search.png) · [收藏焦點](../../../build/ui-qa/ipad-mask-preview-2026-11-30/tools-voiceover/tools-voiceover-destination-favorites.png)
- **通道播報與寫入**　基準選單的輔助使用值為空。修正後念出目前通道。逐個通道以上滑將中點輸出由 50% 調為 52%，QA 讀取已提交曲線，依序為 `50 52 50 50`、`50 52 52 50`、`50 52 52 52` 和 `52 52 52 52`。
- **白平衡**　用 VoiceOver 在即時搜尋結果雙點「白平衡」。焦點落到「色溫 (K)」欄位，色溫欄與白平衡滴管可見。[白平衡焦點](../../../build/ui-qa/ipad-mask-preview-2026-11-30/tools-voiceover/tools-voiceover-destination-white-balance.png)
- **驗證**　實機 XCTest 2 項通過、0 跳過、0 失敗，exit 0。正式 iPad 建置通過，SwiftPM 2,753 項、22 跳過、0 失敗。VoiceOver 恢復關閉。[實機摘要](../../../build/ui-qa/ipad-mask-preview-2026-11-30/tools-voiceover/device-summary.txt)


### 遮罩改名的 VoiceOver 實機驗收（2026-12-02）

- **實機環境**　405.5 pt iPad 原生並排左窗、繁體中文最大無障礙字級，使用隔離 SplitViewQA 與合成 DNG。
- **開啟**　修正前聚焦「重新命名」標題。修正後自動聚焦名稱欄並念出 `名稱 Mask A 文字欄位`。[修前](../../../build/ui-qa/ipad-mask-preview-2026-11-30/rename-voiceover/rename-voiceover-before.png) · [修後](../../../build/ui-qa/ipad-mask-preview-2026-11-30/rename-voiceover/rename-voiceover-open-0.png)
- **表單及回程**　空字串及純空白均不可儲存。取消後回到原遮罩列，沒有新增復原。儲存後同一識別碼的按鈕顯示 Sunset Glow，旁白念出新名。[空白](../../../build/ui-qa/ipad-mask-preview-2026-11-30/rename-voiceover/rename-voiceover-blank.png) · [取消焦點](../../../build/ui-qa/ipad-mask-preview-2026-11-30/rename-voiceover/rename-voiceover-cancelled.png) · [儲存焦點](../../../build/ui-qa/ipad-mask-preview-2026-11-30/rename-voiceover/rename-voiceover-saved.png)
- **重新開啟**　關閉照片及 App 再開啟同一份文件，同遮罩識別碼仍顯示 Sunset Glow。[重開照片](../../../build/ui-qa/ipad-mask-preview-2026-11-30/rename-voiceover/rename-voiceover-reopened.png)
- **回歸**　1 項 XCTest、0 跳過、0 失敗，exit 0。正式 iPad 建置及 SwiftPM 2,753 項（22 跳過、0 失敗）通過。29 份候選與 QA 產品來源相符，VoiceOver 已還原關閉。[實機摘要](../../../build/ui-qa/ipad-mask-preview-2026-11-30/rename-voiceover/device-summary.txt)


### Mask A 預覽開啟時往返「已調整」的 VoiceOver（2026-12-02）

- **實機**　405.5 pt 原生並排左窗、繁體中文最大無障礙字級，使用隔離 SplitViewQA 與合成 DNG。
- **往返**　Mask A 已顯示預覽。用 VoiceOver 返回「已調整」，焦點到摘要並念出「局部調整、使用遮罩」。直接再雙點，焦點到標頭並念出「局部調整，展開」。[摘要焦點](../../../build/ui-qa/ipad-mask-preview-2026-11-30/adjusted-mask-summary/voiceover/preview-round-trip/preview-round-trip-summary.png) · [標頭焦點](../../../build/ui-qa/ipad-mask-preview-2026-11-30/adjusted-mask-summary/voiceover/preview-round-trip/preview-round-trip-header.png)
- **覆蓋與關閉**　A 與 B 均啟用。進出時只顯示 A 的橙色覆蓋。手動關閉後，A 恢復未覆蓋基準，B 全程維持原色。旁白念出「顯示遮罩」，焦點框留在原預覽按鈕。[關閉前](../../../build/ui-qa/ipad-mask-preview-2026-11-30/adjusted-mask-summary/voiceover/preview-round-trip/preview-round-trip-button.png) · [關閉後](../../../build/ui-qa/ipad-mask-preview-2026-11-30/adjusted-mask-summary/voiceover/preview-round-trip/preview-round-trip-hidden.png) · [取樣比較](../../../build/ui-qa/ipad-mask-preview-2026-11-30/adjusted-mask-summary/voiceover/preview-round-trip/pixel-summary.txt)
- **結果**　1 項 XCTest、11 項畫布取樣通過，exit 0。候選與 QA 的 29 份產品來源相符。VoiceOver 已還原。[實機紀錄](../../../build/ui-qa/ipad-mask-preview-2026-11-30/adjusted-mask-summary/voiceover/preview-round-trip/device-summary.txt)


### 曝光欄實體鍵盤補測（2026-12-02）

- **實機**　405.5 × 834 pt 原生並排左窗、繁體中文最大無障礙字級，曝光欄為 250.5 × 71 pt。QA 的 `GCKeyboard.coalesced` 未回報相連的實體鍵盤，實按案例跳過。
- **遠端診斷**　XCTest 換行將曝光由 0.0 提交為 -2.3。下一次輸入 -1.4 草稿，XCTest 注入 Esc 後草稿未變，已提交曝光仍為 -2.3。實體 Return 和 Esc 皆為 `NOT RUN`。
- **驗測**　1 項遠端 XCTest、9 項 SwiftPM 數值欄測試，0 失敗。1 項實機硬體前置跳過。隔離 QA 已備妥實按流程，31 份候選來源吻合。[實機紀錄](../../../build/ui-qa/ipad-mask-preview-2026-11-30/exposure-keyboard/device-summary.txt)


## iPad 窄窗交付驗測（2026-12-02）

候選位於 `codex/ui-input-legibility`，HEAD `0e346d880befa76a94efeb9ac1a18b2c811678af` 加本機差異，基準 `origin/main` `f416fece8324ba4d8f576db2399c3879892ed304`。來源補丁 SHA-256 為 `b01e98e64288aa642347d8ab416b23b7f041514a5f82841fc7e72ff7e21f5afc`。在乾淨基準套用後核對 535 份產品及測試檔案。最後的隔離 QA 與產品逐檔核對 533 份來源及測試。另兩份為 QA 配置及合成照片的啟動入口。

### 完整測試

- `swift test --scratch-path <SwiftPM QA> --jobs 6`，exit 0。共 2,755 項，2,733 通過、22 跳過、0 失敗。跳過項目需私人 RAW／Lightroom 樣本或選開效能驗收。
- `plutil -lint Sources/Localization/Resources/*.lproj/Localizable.strings` 8 份全部通過。`git diff --check origin/main` 通過。
- 新增或更新測試涵蓋比較時關閉遮罩覆蓋、零值遮罩摘要、窄窗儲存失敗提示、小數 DPI。儲存失敗分支與 DPI 輸入規則以自動測試涵蓋，未列入本輪實機主要流程。

### iPad Release 建置

`xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Release -destination generic/platform=iOS -derivedDataPath <Release QA> -jobs 5 DEVELOPMENT_TEAM=<本機設定> build`，exit 0。驗證 arm64、產品版本 0.1.0、build 3、`org.lumaharbor.LumaHarborPad`。本機開發簽章以 `codesign --verify --deep --strict` 驗證，壓縮檔解開後亦通過。產品 App 安裝、啟動驗測及公開發布 `NOT RUN`。實機驗收使用獨立 QA App。

### iPad 實機主要流程

實機為 iPad Pro 11 吋第 3 代，iPadOS 27.3。原生並排左窗 405.5 × 834 pt，字級 `accessibilityExtraExtraExtraLarge`。使用合成 DNG，VoiceOver 案例採繁體中文。完成後確認 VoiceOver 恢復到執行前的關閉狀態。

| 流程 | iPad 實機結果 |
| --- | --- |
| 「已調整」及遮罩預覽 | VoiceOver 念出「局部調整、使用遮罩」，再次進入時聚焦「局部調整，展開」。選取 Mask A 時預覽保持關閉。開啟後往返維持 A 覆蓋，B 取樣維持原色。手動關閉後念出「顯示遮罩」，焦點在預覽按鈕。 |
| 遮罩改名 | 開啟時焦點到名稱欄。空白無法儲存，取消回 Mask A，儲存後焦點回原遮罩列並念出 Sunset Glow。重開同一張合成照片仍保留新名稱。 |
| 畫筆模式 | 擦除與繪製都可用 VoiceOver 雙點切換，旁白念出新模式及「已選取」。 |
| 畫筆參數 | 尺寸、羽化、流量、密度的滑桿均可上下調整，數值欄同步。數值欄分別提交 0.64、0.36、0.52、0.74，滑桿亦同步。 |
| 工具搜尋與收藏 | 搜尋曲線跳到展開標頭，收藏可再次開啟曲線。紅、綠、藍、RGB 的中點都能由 50% 調到 52%。 |
| 白平衡 | 跳到色彩中的色溫欄，VoiceOver 念出「色溫 (K)」和目前值。 |
| 進階篩選 | 德文最大字級的一般觸控可操作「套用／取消／清除」與日期欄。取消保留上次套用值，清除移除日期條件。 |

- 第一輪用 `xcodebuild test` 選跑 7 項，5 通過、2 失敗、0 跳過，exit 65。畫筆模式的播報偶發失焦，進階篩選停在系統分窗選單，尚未進入產品流程。
- 修正畫筆模式選取後的焦點，調整隔離 QA 分窗前置後，最後一輪在同一台 iPad 選跑遮罩摘要往返、畫筆模式和進階篩選。3 通過、0 失敗、0 跳過，exit 0。兩輪合計 7 種流程各有通過紀錄。其他已通過的 4 種流程使用修正畫筆模式焦點前的候選來源。兩輪的遮罩往返各完成 11 項畫布取樣比對。
- 實體鍵盤依使用者指示跳過，Return／Esc 實按 `NOT RUN`。

[來源、驗測與交接封裝](../../../build/ui-qa/ipad-narrow-candidate-2026-12-02/LumaHarbor-iPad-narrow-0.1.0-source-and-QA.zip) · [驗證摘要與截圖](../../../build/ui-qa/ipad-narrow-candidate-2026-12-02/evidence/) · [簽署版](../../../build/ui-qa/ipad-narrow-candidate-2026-12-02/LumaHarborPad-0.1.0-iPad-Release-local.zip)

## 正式 iPad Release 安裝與補驗（2026-12-02）

### 安裝與啟動

- 來源為候選 `codex/ui-input-legibility`、HEAD `0e346d880befa76a94efeb9ac1a18b2c811678af` 加先前驗證的差異。使用既有 `LumaHarborPad-0.1.0-iPad-Release-local.zip`，SHA-256 為 `06802af9df618fefa25d1b1d23ff7e2ee4ff9455c19b88b7020e9170863775d7`。
- `codesign --verify --deep --strict`、`xcrun devicectl device install app` 均 exit 0。以 `device info apps` 確認 `org.lumaharbor.LumaHarborPad` 0.1.0、build 3。 `device process launch --terminate-existing` exit 0，並確認新程序出現在 `device info processes`。正式 App 的「開啟 RAW…」可操作至系統檔案選擇器。安裝與啟動均 **PASS**。

### 窄窗、字級與 VoiceOver

- iPad Pro 11 吋（第 3 代）、iPadOS 27.3。測得正式 App 視窗 403.5 × 834 pt。透過 `device settings appearance` 設定最大字級並讀回 `Accessibility Extra Extra Extra Large`。測後確認恢復原本的 Large 字級，較大輔助使用字級與 VoiceOver 均曾依原設定還原為關閉。
- XCTest runner 使用 `UseDestinationArtifacts` 直接操作已裝的正式產品。前兩輪各 1 項案例進入檔案選擇器後失敗，皆 exit 65。已確認合成 DNG 在測試 App 的 Documents 中。最後一次 `xcodebuild -xctestrun <runner> -destination <iPad> test-without-building` 的 runner 在第一個案例開始前逾時，exit 65。系統錯誤為 `Timed out while enabling automation mode`，使用裝置截圖另確認 iPad 顯示「Enable UI Automation」。
- 「工具」、「已調整」及遮罩預覽的正式 Release VoiceOver 驗收為 `NOT RUN`，阻塞在 iPad 系統授權。實體鍵盤依指示跳過。此回合只更新驗測紀錄，產品來源與本機簽署產物沿用先前候選。

[安裝與裝置狀態](../../../build/ui-qa/ipad-release-installed-2026-12-02/release-device-status.json)

## 正式 iPad Release VoiceOver 補驗完成（2026-12-02）

上一節的自動化授權已完成。沿用已裝的 `org.lumaharbor.LumaHarborPad` Release 0.1.0（build 3）。獨立 runner 以 `UseDestinationArtifacts` 直接操作已安裝的正式 App。沒有重建或重裝產品。

### 合成 DNG 與窄窗

- 原生選檔器在最大字級下將「位置」收合，點資料夾的換行標籤也未進入資料夾。調整驗測工具，展開位置並點選測試資料夾圖示後，從「開啟 RAW…」匯入合成 DNG，選「複製到這台 iPad」。匯入後的一輪卡在右側 App 視窗查詢，已改為直接量測正式 App 視窗。
- 最終案例從產品中開啟同一份合成副本，量得 403.5 × 834 pt。iPadOS 27.3 系統設定讀回 `Accessibility Extra Extra Extra Large`，App 顯示無障礙字級的分列畫筆模式。使用產品介面調整曝光並在合成照片上畫筆。

### 工具、已調整與遮罩預覽

| 驗收 | 正式 App 結果 |
| --- | --- |
| 工具 | VoiceOver 念出「已選取，工具」與搜尋結果「曲線」。雙點後曲線標頭顯示「展開」。 |
| 已調整 | VoiceOver 念出「局部調整、使用遮罩」。雙點後焦點移到「局部調整，展開」。預覽仍顯示「顯示遮罩」，表示保持關閉。 |
| 遮罩預覽 | 雙點開啟後念出「隱藏遮罩」，關閉後念出「顯示遮罩」。按鈕框前後均為 (86.0, 693.5, 276.0, 63.5) pt，截圖確認 VoiceOver 焦點留在同一顆。固定畫布取樣開啟時最大 RGB 通道差值 57.0，關閉後差值 0.0。 |

`xcodebuild -xctestrun <runner> -destination <iPad> test-without-building` 最終 exit 0。XCTest 1 通過、0 失敗、0 跳過。實體鍵盤依指示跳過。已核對字級恢復 Large，較大無障礙字級與 VoiceOver 恢復測前的關閉狀態。產品來源及簽署產物沿用原候選。

[實機檢查紀錄](../../../build/ui-qa/ipad-release-installed-2026-12-02/evidence/device-checks.txt) · [遮罩畫布比對](../../../build/ui-qa/ipad-release-installed-2026-12-02/evidence/mask-pixels.txt)

## 正式 iPad Release 畫筆補驗（2026-12-02）

已安裝的 `org.lumaharbor.LumaHarborPad` Release 0.1.0（build 3）。沿用既有合成 DNG 副本和遮罩，iPadOS 27.3、403.5 × 834 pt 窄窗，系統讀回 `Accessibility Extra Extra Extra Large`。以 `UseDestinationArtifacts` 執行獨立 XCTest runner，直接操作產品。

### 預覽開啟時繪製與擦除

- 保持遮罩預覽開啟，以直接觸控在既有筆劃旁畫新線，再切擦除、沿同路徑擦回。新筆劃區的最大 RGB 通道差值為 83.9，擦除後回到畫前像素，最大差值 0.0。
- 既有筆劃的覆蓋在繪製、擦除和調整參數後維持，固定畫布取樣的最大變動為 0.0。返回檢閱器後，預覽按鈕仍為「隱藏遮罩」。
- 收合檢閱器露出畫布，恢復檢閱器後經「已調整」回到原局部調整。第一輪驗測工具在恢復檢閱器後仍停在「工具」而找不到預覽按鈕。改走原局部調整後完成驗收。

### VoiceOver 模式與四組參數

- 實際播報「已選取，繪製」與「已選取，擦除」。用旁白操作模式和參數，畫布筆劃階段暫停旁白。
- 四條滑桿各用 VoiceOver 上滑、下滑，旁白念出更新值，數值欄立即跟隨。雙點數值欄，用螢幕鍵盤提交後，四條滑桿同步換成對應值。
- 尺寸 0.64、羽化 0.36、流量 0.52、密度 0.74。滑桿可操作區均為 276 × 44 pt，數值欄均為 250.5 × 71 pt。

`xcodebuild -xctestrun <runner> -destination <iPad> test-without-building` 最終 exit 0，1 項通過、0 失敗、0 跳過。測後將預覽、字級與 VoiceOver 還原。實體鍵盤依指示跳過。

[實機播報和數值](../../../build/ui-qa/ipad-release-installed-2026-12-02/brush/evidence/device-checks.txt) · [畫布取樣](../../../build/ui-qa/ipad-release-installed-2026-12-02/brush/evidence/brush-pixels.txt)

## 正式 iPad Release VoiceOver 畫布直通（2026-12-02）

沿用已安裝的 `org.lumaharbor.LumaHarborPad` Release 0.1.0（build 3）和原合成 DNG。iPadOS 27.3，403.5 × 834 pt 窄窗，系統回報 `Accessibility Extra Extra Extra Large`。已安裝的 Release 與產品來源均沿用原候選。

### VoiceOver 全程開啟

獨立 XCTest runner 先以連續觸控的普通雙點確認 VoiceOver 能操作預覽按鈕。收合檢閱器後，先做一次單一長按拖曳，然後用同一事件記錄執行雙點、第二下持續按住約 1.9 秒、不抬指沿畫布拖曳。切成擦除後用同一路徑重做。期間未呼叫關閉 VoiceOver，並在每次觸控前後確認它開啟。恢復檢閱器後，按鈕仍顯示「隱藏遮罩」。

`xcodebuild -xctestrun <runner> -destination <iPad> test-without-building`，XCTest 1 項完成，exit 0。續跑畫布比對，繪製和擦除各階段的新筆劃區最大 RGB 差值都是 0.0，繪製判定失敗，擦除成功與否尚未驗證。原筆劃在各階段的取樣變動為 0.0，覆蓋仍可見。

### 對照與待驗

第二輪重做後仍讀不到新覆蓋。按住約 1.15 秒的雙點拖曳也沒有改變像素。之後在獨立對照階段暫停 VoiceOver，對相同畫布中央路徑送同類觸控，該位置有新覆蓋，最大 RGB 差值 96.1。對照筆劃已用復原撤銷，字級與 VoiceOver 已調回測前設定，預覽已關閉。實體鍵盤依使用者指示跳過。

目前證據無法確認 iPadOS 是否把合成的長按拖曳辨識為 VoiceOver 直通。仍需用實體手指重做雙點、按住等三聲音效、繪製和沿原路擦除。請沿用同一張合成 DNG 和同一路徑，保留原筆劃與畫布對照。[Apple 的 iPad VoiceOver 手勢說明](https://support.apple.com/en-mide/guide/ipad/ipad9a246584/ipados)

[連續旁白畫布比對](../../../build/ui-qa/ipad-release-installed-2026-12-02/passthrough/evidence/continuous/passthrough-pixels.txt) · [觸控對照](../../../build/ui-qa/ipad-release-installed-2026-12-02/passthrough/evidence/direct-control/passthrough-controls.json)

## iPad Release 標準字級一般觸控續驗（2026-12-03）

以 `devicectl device settings appearance` 還原字級 Large，關閉較大輔助使用字級，並讀回 VoiceOver 關閉。從既有 Release 0.1.0（build 3）開啟原合成 DNG，實機視窗為 403.5 × 834 pt。

開啟遮罩預覽，驗證標準字級的分段控制可在繪製與擦除間切換。畫布以同路徑依序繪製、擦除。新增覆蓋的最大 RGB 差值為 83.9。擦除後回到畫前，最大差值 0.0。既有筆劃於開啟預覽、繪製與擦除期間的最大變化為 0.0。

`xcodebuild -xctestrun <runner> -destination <iPad> test-without-building`，exit 0。實機 XCTest 1 通過、0 失敗、0 跳過。截圖像素比對通過。測後選回繪製，預覽已關閉，旁白與字級維持原設定。依使用者指示，VoiceOver 開啟時的手指畫布繪製與擦除留待補測，實體鍵盤跳過。

[觸控實機紀錄](../../../build/ui-qa/ipad-release-installed-2026-12-02/standard-touch/evidence/device-checks.txt) · [畫布取樣](../../../build/ui-qa/ipad-release-installed-2026-12-02/standard-touch/evidence/brush-pixels.txt)

## iPad Release 遮罩復原／重做實機驗收（2026-12-03）

沿用 `org.lumaharbor.LumaHarborPad` Release 0.1.0（build 3）與原合成 DNG，403.5 × 834 pt 實機窄窗、字級 Large。VoiceOver 保持關閉，實體鍵盤依指示跳過。從正式 App 的「已調整」進入局部調整，選取同一遮罩。

開啟遮罩預覽後，用一般觸控繪製，再用檢閱器的「復原」與「重做」。切到擦除並沿原路擦，再做一輪復原與重做。預覽按鈕在每次歷程操作前後均顯示「隱藏遮罩」。

| 階段 | 新筆劃取樣與預期畫面的最大 RGB 通道差值 |
| --- | --- |
| 復原繪製，相對畫前 | 0.0 |
| 重做繪製，相對繪製後 | 0.0 |
| 擦除，相對畫前 | 0.0 |
| 復原擦除，相對繪製後 | 0.0 |
| 重做擦除，相對畫前 | 0.0 |

新筆劃首次繪製後的最大通道差值是 83.9，原有左側筆劃在預覽開啟的各階段最大變動為 0.0。XCTest 使用已安裝的產品，`test-without-building` exit 0，1 項通過、0 失敗、0 跳過。測後切回繪製並關閉預覽。

[實機操作紀錄](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-undo-redo/evidence/device-checks.txt) · [畫布取樣](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-undo-redo/evidence/undo-redo-pixels.json)

## 正式 iPad Release 遮罩存檔與照片重開（2026-12-03）

11 吋 iPad Pro（第 3 代），iPadOS 27.3。裝置讀回正式 App `org.lumaharbor.LumaHarborPad` 0.1.0（build 3）。左側實機窄窗 403.5 × 834 pt，標準字級 Large，較大輔助使用字級與 VoiceOver 關閉。實體鍵盤依指示跳過。XCTest 透過一般觸控操作已安裝的 Release。

1. 開啟同一份合成 DNG `LH-Release-Narrow-Check-20261202`，選取原遮罩並開啟預覽。
2. 新增筆劃，沿同一路徑擦除，接著依序復原擦除、重做擦除。
3. 預覽仍開啟時按編輯器的「關閉」，無儲存錯誤，從圖庫開啟既有副本。
4. 在「已調整」開啟局部調整，重新選到相同識別碼的遮罩。「顯示遮罩」按鈕與畫布取樣均確認重開的預覽為關閉。
5. 手動開啟預覽，確認原筆劃保留且被擦除的新筆劃未重現。測後已關閉預覽。

| 畫布取樣 | 最大 RGB 通道差值 |
| --- | --- |
| 初次繪製的新筆劃相對畫前 | 83.9 |
| 重做擦除後相對畫前 | 0.0 |
| 重開且預覽關閉，原筆劃位置相對關閉前的無預覽基準 | 0.0 |
| 重開後手動顯示預覽，新筆劃位置相對重做擦除後 | 0.0 |
| 預覽開啟各階段中，原筆劃位置的最大變化 | 0.0 |

另比對新筆劃路徑及原筆劃周圍的兩塊畫布。以任一色彩通道差值大於 12 為變動，繪製後新筆劃路徑有 3124 個像素變動。重開後手動開啟預覽相對重做擦除後，該路徑有 0 個像素變動，原筆劃周圍有 0 個像素變動。

實機 XCTest 1 通過、0 失敗、0 跳過，exit 0。回歸腳本與實機畫布已保存。起始遮罩與上一輪復原／重做驗收的遮罩識別碼相同。圖庫測試從縮圖的「App 複本」標籤定位同一份照片。

[實機結果](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-save-reopen/evidence/mask-save-reopen-summary.json) · [關閉前覆蓋](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-save-reopen/evidence/release-brush-redo-erase.png) · [重開預覽關閉](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-save-reopen/evidence/release-brush-reopened-hidden.png) · [手動顯示預覽後](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-save-reopen/evidence/release-brush-reopened-preview.png) · [像素證據](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-save-reopen/evidence/mask-save-pixels.json)

## 正式 iPad Release 冷啟動後的遮罩存檔（2026-12-03）

11 吋 iPad Pro（第 3 代），iPadOS 27.3。沿用裝置上的 `org.lumaharbor.LumaHarborPad` Release 0.1.0（build 3）、左側 403.5 × 834 pt 窄窗及 Large 字級。較大輔助使用字級與 VoiceOver 關閉，實體鍵盤依指示跳過。

1. 沿用上一輪擦除後已存檔的合成 DNG。使用一般觸控選取原遮罩，手動開啟預覽並擷取畫布與預覽按鈕。
2. 保持照片和預覽開啟，以 `XCUIApplication.terminate()` 完全關閉正式 App，斷言程序狀態為 `notRunning`。以 `launch()` 啟動，確認 `runningForeground`。
3. 重新啟動時，App 自動回到原合成 DNG。核對同一遮罩識別碼。「顯示遮罩」和畫布取樣確認預覽預設關閉。
4. 手動開啟，逐一比對原筆劃和上一輪擦除路徑。測後關閉預覽。

| 取樣 | 最大 RGB 通道差值 |
| --- | --- |
| 上一輪的新筆劃在繪製後與擦除後的差異 | 83.9 |
| 冷啟動後手動開啟預覽，原筆劃相對終止前 | 0.0 |
| 冷啟動後手動開啟預覽，擦除區相對上一輪已儲存結果 | 0.0 |
| 冷啟動後預覽關閉，原筆劃位置相對上一輪無預覽基準 | 0.0 |

以任一色彩通道差值大於 12 為變動，上一輪繪製與擦除後的路徑有 3124 個像素變動。這輪冷啟動後開啟預覽，該路徑相對已儲存的擦除基準有 0 個像素變動，原筆劃區相對終止前有 0 個像素變動。

`xcodebuild -xctestrun <runner> -destination <iPad> test-without-building` exit 0，實機 1 通過、0 失敗、0 跳過。

[實機結果](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-cold-launch/evidence/mask-cold-launch-summary.json) · [終止前畫布](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-cold-launch/evidence/release-brush-cold-before-preview.png) · [冷啟動預覽關閉](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-cold-launch/evidence/release-brush-cold-after-hidden.png) · [手動顯示預覽後](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-cold-launch/evidence/release-brush-cold-after-preview.png) · [像素證據](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-cold-launch/evidence/mask-cold-pixels.json)

## 正式 iPad Release 重啟後的遮罩復原／重做（2026-12-03）

11 吋 iPad Pro（第 3 代），iPadOS 27.3。沿用裝置上的 `org.lumaharbor.LumaHarborPad` Release 0.1.0（build 3）、左側 403.5 × 834 pt 窄窗及 Large 字級。較大輔助使用字級與 VoiceOver 關閉，依指示跳過實體鍵盤。

使用 XCTest 終止已安裝的 App，確認 `notRunning` 後重新啟動。開回原合成 DNG，核對上一輪已儲存的遮罩識別碼。選取後先檢查兩個歷程按鈕，再手動開啟遮罩預覽。在畫布寬度 64% 處，以一般觸控從高度 41% 拖至 59%。原筆劃與先前擦除路徑位於寬度 4% 與 28% 處。

| 階段 | 復原 | 重做 | 新筆劃 |
| --- | --- | --- | --- |
| 重啟後，開啟預覽前及開啟後 | 停用 | 停用 | 畫前基準 |
| 繪製後 | 可用 | 停用 | 新覆蓋出現 |
| 復原後 | 停用 | 可用 | 回到畫前 |
| 重做後 | 可用 | 停用 | 回到繪製後 |
| 測後再次復原 | 停用 | 可用 | 回到畫前 |

新筆劃繪製後的最大 RGB 通道差值為 100.2。復原相對畫前為 0.0，重做相對繪製後為 0.0。在基準、繪製、復原、重做與清理各階段，相對上一輪存檔的原筆劃和擦除區取樣最大差值分別為 0.0 和 0.0。測後再次復原並關閉預覽，App 目前的工作階段仍可重做測試筆。

`xcodebuild -xctestrun <runner> -destination <iPad> test-without-building` exit 0，實機 1 通過、0 失敗、0 跳過。

[實機結果](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-restart-history/evidence/mask-restart-history-summary.json) · [重啟後按鈕狀態](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-restart-history/evidence/release-brush-history-empty-after-restart-controls.png) · [繪製後](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-restart-history/evidence/release-brush-history-painted.png) · [復原後](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-restart-history/evidence/release-brush-history-undone.png) · [重做後](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-restart-history/evidence/release-brush-history-redone.png) · [像素證據](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-restart-history/evidence/mask-history-pixels.json)

## 正式 iPad Release 遮罩重做存檔與重啟（2026-12-03）

11 吋 iPad Pro（第 3 代），iPadOS 27.3。使用已安裝的 Release 0.1.0（build 3）、同一份合成 DNG、左側 403.5 × 834 pt 窄窗及 Large 字級。較大輔助使用字級與 VoiceOver 關閉，實體鍵盤跳過。

1. 連到上一輪仍開啟的編輯工作階段，核對同一張照片及遮罩識別碼。「復原」停用而「重做」可用。
2. 以一般觸控按「重做」回復已復原的測試筆劃。「復原」轉為可用而「重做」停用。等檢閱器顯示「已儲存」，保留照片開啟，手動開啟預覽並擷取畫布基準。
3. 使用 XCTest 終止正式 App，確認 `notRunning`，再重新啟動。重啟後 App 自動回到原合成 DNG。
4. 選回同一遮罩，預覽預設關閉，「復原」與「重做」均停用。手動開啟預覽後，兩個歷程按鈕仍停用。比對三處畫布，測後保留已儲存的筆劃並關閉預覽。

| 重啟後開啟預覽的取樣位置 | 與上一輪重做畫面的最大 RGB 通道差值 |
| --- | --- |
| 新筆劃（畫布寬度 64%） | 0.0 |
| 原筆劃（畫布寬度 4%） | 0.0 |
| 先前擦除路徑（畫布寬度 28%） | 0.0 |

上一輪復原與重做後，新筆劃位置的最大通道差值為 100.2。這輪重啟後手動開啟預覽，新、舊筆劃位置相對預覽關閉的最大通道差值分別為 107.4 和 61.6。三個區域相對上一輪重做畫面的像素比對皆通過。

`xcodebuild -xctestrun <runner> -destination <iPad> test-without-building` exit 0，實機 1 通過、0 失敗、0 跳過。

[實機結果](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-redo-save-restart/evidence/mask-redo-save-restart-summary.json) · [重做後的已儲存狀態](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-redo-save-restart/evidence/release-brush-resave-saved-controls.png) · [重啟後的歷程按鈕](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-redo-save-restart/evidence/release-brush-resave-empty-after-restart-controls.png) · [重啟後的遮罩覆蓋](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-redo-save-restart/evidence/release-brush-resave-restarted-preview.png) · [像素證據](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-redo-save-restart/evidence/mask-resave-pixels.json)

## 正式 iPad Release 重啟後擦除已儲存的筆劃（2026-12-03）

11 吋 iPad Pro（第 3 代），iPadOS 27.3。沿用已安裝的 Release 0.1.0（build 3）、同一份合成 DNG、左側 403.5 × 834 pt 窄窗及 Large 字級。較大輔助使用字級與 VoiceOver 關閉，實體鍵盤跳過。

1. 完全停止 App 並重新啟動，核對原合成 DNG 及遮罩識別碼。
2. 開啟預覽，切到「擦除」。以前一輪重啟後的遮罩畫面為擦除前基準，從畫布寬度 64%、高度 41% 沿原路拖到高度 59%。
3. 保持預覽開啟，先復原擦除，再重做擦除。原筆劃與舊擦除區分別取樣畫布寬度 4% 和 28% 處。
4. 檢閱器顯示「已儲存」後關閉預覽，保留重做擦除的結果。

| 階段 | 復原 | 重做 | 新筆劃位置與對照畫面的最大 RGB 通道差值 |
| --- | --- | --- | --- |
| 重啟後選取擦除 | 停用 | 停用 | 相對上一輪已存畫面為 0.0 |
| 沿原路擦除 | 可用 | 停用 | 相對無新筆劃的基準為 0.0 |
| 復原擦除 | 停用 | 可用 | 相對上一輪已存畫面為 0.0 |
| 重做擦除 | 可用 | 停用 | 相對無新筆劃的基準為 0.0 |

擦除前後新筆劃位置最大通道差值 100.2。以任一通道差值大於 12 為變動，擦除區域有 3022 個像素變動。原筆劃與先前擦除區相對上一輪存檔的最大差值分別為 0.0 和 0.0。

`xcodebuild -xctestrun <runner> -destination <iPad> test-without-building` exit 0。實機 1 通過、0 失敗、0 跳過。首輪在點選「擦除」時遇到裝置鎖定，尚未執行擦除。解鎖後完整重跑通過。[首輪中斷紀錄](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-post-restart-erase/attempt-locked/mask-post-restart-erase-locked-summary.json)

[實機結果](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-post-restart-erase/evidence/mask-post-restart-erase-summary.json) · [擦除前](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-post-restart-erase/evidence/release-brush-restart-erase-before.png) · [擦除後](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-post-restart-erase/evidence/release-brush-restart-erase-after.png) · [復原後](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-post-restart-erase/evidence/release-brush-restart-erase-undone.png) · [重做後](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-post-restart-erase/evidence/release-brush-restart-erase-redone.png) · [像素證據](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-post-restart-erase/evidence/mask-post-restart-erase-pixels.json)

## 正式 iPad Release 重做擦除的存檔與重啟（2026-12-03）

11 吋 iPad Pro（第 3 代），iPadOS 27.3。沿用已安裝的 Release 0.1.0（build 3）、同一張合成 DNG、403.5 × 834 pt 左側窄窗與 Large 字級。較大輔助使用字級與 VoiceOver 關閉，實體鍵盤跳過。

1. 核對上一輪的遮罩識別碼。檢閱器顯示「已儲存」。開啟預覽並把畫布與上一輪已儲存的重做擦除畫面比對。
2. 保持照片和預覽開啟，以 XCTest 終止正式 App，確認 `notRunning`，再重新啟動。重啟後 App 自動回到同一張合成 DNG。
3. 重新選取同一遮罩。按鈕顯示「顯示遮罩」，「復原」和「重做」均停用。比對畫布與無預覽基準。
4. 手動開啟預覽，確認原筆劃仍在、兩處擦除結果保留，歷程按鈕維持停用。測後關閉預覽。

| 畫布區域 | 重啟後開啟預覽，相對上一輪重做擦除的最大 RGB 通道差值 | 相對覆蓋狀態不同的對照畫面 |
| --- | --- | --- |
| 原筆劃，寬度 4% | 0.0 | 相對本輪預覽關閉，差 61.6 |
| 第一處擦除，寬度 28% | 0.0 | 相對該筆劃仍可見時，差 83.9 |
| 上一輪重做擦除，寬度 64% | 0.0 | 相對該筆劃仍可見時，差 100.2 |

`xcodebuild -xctestrun <runner> -destination <iPad> test-without-building` exit 0。實機 1 通過、0 失敗、0 跳過。

[實機結果](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-erase-save-restart/evidence/mask-erase-save-restart-summary.json) · [關閉 App 前](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-erase-save-restart/evidence/release-brush-erase-save-before-restart.png) · [重啟後預覽關閉](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-erase-save-restart/evidence/release-brush-erase-save-restarted-hidden.png) · [手動開啟預覽](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-erase-save-restart/evidence/release-brush-erase-save-restarted-preview.png) · [像素證據](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-erase-save-restart/evidence/mask-erase-save-restart-pixels.json)

## 正式 iPad Release 遮罩刪除的復原與重做（2026-12-03）

11 吋 iPad Pro（第 3 代），iPadOS 27.3。已安裝 Release 0.1.0（build 3）、同一張合成 DNG、403.5 × 834 pt 左側窄窗及 Large 字級。較大輔助使用字級與 VoiceOver 關閉，實體鍵盤跳過。

1. 選取原調整筆刷遮罩，開啟預覽並取畫布基準。
2. 以一般觸控按該列的「刪除調整筆刷」。局部調整仍顯示新增按鈕，清單變成 0 個調整筆刷。刪除按鈕與遮罩預覽按鈕消失。
3. 按「復原」，確認相同遮罩識別碼和名稱，清單回到 1 個筆刷。選取原列，手動開啟預覽，確認原筆劃還在，兩處已擦除的筆劃沒有重現。
4. 按「重做」，清單回到 0 個調整筆刷，預覽按鈕再次消失。留下實機證據後，再次復原以保留合成照片的遮罩，等「已儲存」並確認預覽關閉。

| 復原後畫布取樣區 | 相對前次儲存畫面的最大 RGB 通道差值 |
| --- | --- |
| 原筆劃，寬度 4% | 0.0 |
| 第一處擦除，寬度 28% | 0.0 |
| 第二處擦除，寬度 64% | 0.0 |

`xcodebuild -xctestrun <runner> -destination <iPad> test-without-building` exit 0。實機 1 通過、0 失敗、0 跳過。

[實機結果](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-delete-undo-redo/evidence/mask-delete-undo-redo-summary.json) · [刪除後](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-delete-undo-redo/evidence/release-brush-delete-deleted-controls.png) · [復原後的覆蓋](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-delete-undo-redo/evidence/release-brush-delete-undone.png) · [重做後](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-delete-undo-redo/evidence/release-brush-delete-redone-controls.png) · [像素證據](../../../build/ui-qa/ipad-release-installed-2026-12-02/mask-delete-undo-redo/evidence/mask-delete-undo-redo-pixels.json)

## iPad 窄窗跨照片複製調整（2026-12-03）

根畫面持有同一 iPad 視窗的剪貼簿，並透過繫結提供給編輯器。關閉 A 返回圖庫時，剪貼簿仍可用於 B。實機初跑發現工具列「更多」中的圖示選單沒有顯示名稱，已改用八語既有的「調整動作」。

實體 iPad 405.5 × 834 pt 窄窗、繁體中文最大無障礙字級，隔離 QA 1 項 XCTest 通過。從 A 複製並勾選局部調整，關閉照片回圖庫後，點開 B 仍可貼上。B 成功取得來源曝光與具名遮罩，單次復原後回到原曝光及原遮罩。兩張相片為隔離 App 副本。來源曝光 1.25，來源與目的相片各含一個不同名稱的筆刷遮罩。局部調整由勾選明確納入，幾何保留原預設。

首次實機執行停在無名稱的「調整動作」選單。修正後以實機觸控進入子選單、回圖庫、開 B、貼上及復原。隔離圖庫先依本輪檔名篩選兩張合成照片。最新回歸包含剪貼簿的視窗生命週期與選單名稱。SwiftPM 共 2,756 項，2,734 通過、22 跳過、0 失敗。iPad Release 產品建置通過。實機使用獨立 QA App。

[實機摘要](../../../build/ui-qa/ipad-clipboard-2026-12-03/evidence/clipboard-device-summary.json) · [貼上入口](../../../build/ui-qa/ipad-clipboard-2026-12-03/evidence/clipboard-destination-paste.png) · [貼上的遮罩](../../../build/ui-qa/ipad-clipboard-2026-12-03/evidence/clipboard-destination-mask.png) · [復原結果](../../../build/ui-qa/ipad-clipboard-2026-12-03/evidence/clipboard-destination-undo.png)

## 正式 iPad Release 跨照片複製調整實機驗收（2026-12-03）

候選 `codex/ui-input-legibility`，HEAD `0e346d880befa76a94efeb9ac1a18b2c811678af`，產品及測試補丁 SHA-256 `0a8933c121b43a2c27f176e1e263cdd3ad20acce9c81fd978b434319fdb8fcc4`。使用 `xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Release -destination generic/platform=iOS CURRENT_PROJECT_VERSION=4 build` 加本機簽署設定，exit 0。通過 `codesign --verify --deep --strict`，裝置回報 `org.lumaharbor.LumaHarborPad` 0.1.0（build 4）。build 4 由本輪建置參數指定。

11 吋 iPad Pro（第 3 代），iPadOS 27.3。左側實機窄窗 403.5 × 834 pt，繁體中文最大無障礙字級。以正式的 `PhotoDocumentStore` 事先製作兩張獨立的合成 App 副本，由 XCTest 直接操作已安裝的產品 App。複製時勾選「包含局部調整」，關閉 A 回圖庫後開啟 B，仍可貼上。B 的曝光顯示由 −0.5 變成與 A 相同的 1.2，遮罩換成 A 的同一識別碼。按一次「復原」後，B 的曝光回到 −0.5，原遮罩以相同識別碼回來。

| 階段 | 介面上的曝光 | 調整筆刷遮罩 |
| --- | --- | --- |
| A 來源 | 1.2 | Clipboard Source Mask |
| B 貼上前 | −0.5 | Clipboard Original Mask |
| B 貼上後 | 1.2 | 與 A 同識別碼的 Clipboard Source Mask |
| B 單次復原後 | −0.5 | 與 B 初始同識別碼的 Clipboard Original Mask |

合成 A 的曝光儲存值為 1.25，數值欄顯示到 1 位小數。從 iPad 讀回合成 B 的調整檔，貼上後的保存值為 1.25，遮罩內容與 A 完全相符。單次復原後，B 的調整與自身初始值一致。先前測試在數值顯示和觸控定位上修正後重跑。

`xcodebuild -xctestrun <runner> -destination <iPad> test-without-building` exit 0，1 項通過、0 失敗、0 跳過。測後系統字級還原為 Large，較大輔助使用字級與 VoiceOver 維持關閉。遮罩舊案例和實體鍵盤依指示跳過。

[實機結果](../../../build/ui-qa/ipad-clipboard-release-installed-2026-12-03/evidence/clipboard-release-summary.json) · [B 的貼上入口](../../../build/ui-qa/ipad-clipboard-release-installed-2026-12-03/evidence/clipboard-release-paste.png) · [貼上的遮罩](../../../build/ui-qa/ipad-clipboard-release-installed-2026-12-03/evidence/clipboard-release-pasted-mask.png) · [單次復原後](../../../build/ui-qa/ipad-clipboard-release-installed-2026-12-03/evidence/clipboard-release-restored-mask.png) · [存檔檢查](../../../build/ui-qa/ipad-clipboard-release-installed-2026-12-03/evidence/clipboard-release-sidecar-proof.json)

## iPad 窄窗 build 4 交付封裝（2026-12-03）

封裝使用已安裝的 Release 0.1.0（build 4）原始本機簽署成品。工作樹 `codex/ui-input-legibility`，HEAD `0e346d880befa76a94efeb9ac1a18b2c811678af`，基準 `f416fece8324ba4d8f576db2399c3879892ed304`，對應來源及測試補丁 SHA-256 `0a8933c121b43a2c27f176e1e263cdd3ad20acce9c81fd978b434319fdb8fcc4`。

- `codesign --verify --deep --strict` 在壓縮前及解壓後皆 exit 0。解壓後 App 與原 App 逐檔相同，為 arm64、`org.lumaharbor.LumaHarborPad`、0.1.0（build 4）。
- 將來源補丁套用至基準快照前，`git apply --check` exit 0。套用後相對路徑、檔案內容及執行位元與候選全數相符，共 535 份產品與測試檔案、64 份差異。
- 兩份 ZIP 的完整性及 SHA-256 校驗通過。簽署包適用於開發佈建已登錄的裝置。來源與驗測包保存已整理的紀錄，build 3 證據分開標示。
- 沿用最新 SwiftPM 2,756 項及正式 build 4 實機跨照片複製的通過結果。本輪未重跑功能案例。VoiceOver 手指直通繪製／擦除與實體鍵盤 Return／Esc 依指示延後。

[封裝摘要](../../../build/ui-qa/ipad-narrow-0.1.0-build-4-delivery/delivery-summary.json) · [交付說明](../../../build/ui-qa/ipad-narrow-0.1.0-build-4-delivery/README.md) · [SHA-256 校驗檔](../../../build/ui-qa/ipad-narrow-0.1.0-build-4-delivery/SHA256SUMS.txt)

程式及測試已提交為 `0cd666dc778b38e26555fb03b5160a2055b84dba`。Git 補丁摘要與本節的封裝紀錄相符，沿用原驗收結果。[交接紀錄](../../coordination/2026-12-03-ipad-narrow-build-4-handoff.md)
