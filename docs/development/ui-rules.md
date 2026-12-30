# 畫面規則表

修圖面板與視窗的字級、間距與按鈕規則，Mac 和 iPad 並排。改版面前先看這一頁。

- 內容在 2026-12-27 對照程式 `54f44737` 與分支 `claude/mac-windows-layout` 的 Mac 視窗，單位是點，以系統預設字級計算。
- 規則由使用者核准：面板 [D-072](../coordination/DECISIONS.md)，iPad 視窗與圖庫側欄 [D-073](../coordination/DECISIONS.md)，Mac 視窗 [D-075](../coordination/DECISIONS.md)，iPad 直式面板的高度 [D-071](../coordination/DECISIONS.md)。

## 改版面的規則

1. 先給使用者看草圖，同意後才改程式（[D-070](../coordination/DECISIONS.md)）。
2. 改了一端，就問另一端要不要一起改。
3. 標題不能比它底下的設定名稱小。同一層的標題，在每一頁都一樣大。
4. 不縮排。層次只靠字級、框和線。
5. 每一個滑桿列都一直顯示加減按鈕。iPad 上能按的東西至少 44 × 44。
6. 不要在單一頁面自己指定標題字級，用下方「要改數字時去哪裡」列的共用元件。

## 標題與文字

| 層次 | 粗細 | Mac | iPad |
| --- | --- | --- | --- |
| 頁名 | 粗 | 17，只用在視窗；面板不顯示頁名 | 22 |
| 大項 | 粗 | 17 | 20 |
| 細項 | 半粗 | 14 | 17 |
| 小標 | 半粗 | 13 | 16 |
| 設定名稱 | 一般 | 13 | 16 |
| 說明文字 | 一般 | 12 | 13 |

同一個名稱在兩端的層次可能不同，因為 Mac 把所有調整放在同一頁。「細節」在 Mac 是大項，在 iPad 直式是頁名；「降噪」在 Mac 是細項，在 iPad 是大項；「明度」在 Mac 是小標，在 iPad 是細項。用共用元件時，層次會自動算好。

## 面板的間距與位置

| 項目 | Mac | iPad |
| --- | --- | --- |
| 面板大小 | 寬 280–420，預設 300 | 橫式寬 360–440；直式貼底，高度分 27%、44%、64% 三段，最少 300 |
| 左緣 | 面板寬不到 360 時 20，360 以上 24 | 頁名 16，其他 28 |
| 右緣 | 和左緣相同 | 16 |
| 大項怎麼分開 | 每個大項一個框，框與框之間 8 | 分隔線，展開的大項下方多 12 |
| 細項怎麼分開 | 上方一條線，第一個沒有 | 相同 |
| 標題列高度 | 30 | 44 |
| 展開箭頭 | 最右邊 | 最右邊 |

## 設定列

| 項目 | Mac | iPad |
| --- | --- | --- |
| 由左到右 | 名稱、重設、數值、−、＋ | 名稱、重設、−、＋、數值 |
| 重設按鈕 | 改過才顯示，位置一直留著 | 相同 |
| 按鈕可按的範圍 | 24 | 44 |
| 數值欄（寬 × 高） | 56 × 22 | 72 × 32，可按的高度 44 |
| 滑桿的藍色從哪裡開始 | 有正負值的從 0，色溫從照片原本的色溫（macOS 26 以上） | 相同（iPadOS 26 以上） |

## 視窗與圖庫側欄

| 項目 | Mac | iPad |
| --- | --- | --- |
| 標題 | 左上，17 粗（設定用系統視窗的標題列） | 中間 |
| 一列設定 | 名稱欄寬 106，控制項在右邊 | 名稱在左、控制項在右，高至少 52，列與列之間一條線 |
| 主要按鈕 | 右下，Return 鍵也可以按（設定立刻生效，沒有按鈕） | 固定在底部，整條寬 |
| 離開 | 左下，Escape 鍵也可以按（設定用系統視窗的關閉鈕） | 左上（設定只有「關閉」，在右上） |
| 視窗寬與邊距 | 寬 440（匯出 460，搬入 Lightroom 修圖與星空疊圖 620，星空顏色與星圖 1040，因為要對著照片調），邊距 20，列距 10 | 左右 24 |
| 重設一個滑桿 | 數值右邊的箭頭，改過才出現，位置一直留著（`SheetPercentSlider` 的 `usual`） | 和面板的滑桿相同 |
| 選項放不下時 | 一排按鈕自動改成選單 | 相同 |
| 哪些視窗照做 | 設定、篩選、關鍵字、匯出、預設集、同步與複製貼上、搬入 Lightroom 修圖、星空疊圖、星空顏色與星圖、筆刷重新命名 | 設定、篩選、關鍵字、匯出、預設集、同步設定等所有視窗 |

iPad 圖庫側欄分「圖庫」與「來源」兩組，組名用細項字級，每列高 52。

## 目前不一致的地方

- Mac 的匯出、批次匯出、建立與編輯預設集比 `SheetWindow` 早完成，數字相同，但各自寫在自己的檔案裡。「設定」（`SettingsView.swift`）沒有標題與按鈕，只用 `SheetRow`，寬度、邊距與列距也寫在自己的檔案裡。改 Mac 視窗的邊距或按鈕位置時要一起改。
- Mac 的「建立預設集」在西班牙文時，「儲存至」的選項太寬，會把視窗左邊推出畫面。改用 `sheetChoices()` 就能解決。
- 日文與韓文的「重新命名」視窗，標題寫成「命名規則」。這個字和匯出視窗的檔名規則共用同一個翻譯（`Rename`），兩端都一樣。
- 進度紀錄記下、還沒改的：iPad 最大字級時，「預設集」頁的三個圖示會重疊，圖庫側欄的長來源名稱會被截短；Mac 面板寬 280 時，德文的分頁名稱會被截短。

## 要改數字時去哪裡

| 規則 | 位置（沒寫資料夾的在 `Sources/AdjustmentUI/`） |
| --- | --- |
| 兩端的標題與文字字級 | `TouchPanelControls.swift` 的 `PanelTitleLevel`、`panelSettingFont`、`panelNoteFont` |
| 兩端的間距、框與線 | `Level2DisclosureGroup.swift` 的 `InspectorHierarchyMetrics`、`PanelSection` |
| 設定列的按鈕與數值欄 | `AdjustmentControlMetrics.swift` |
| iPad 直式面板高度與橫式寬度 | `PadEditorLayoutPolicy.swift`、`PadPanelPage.swift` |
| iPad 視窗 | `TouchWindow.swift` |
| Mac 視窗與它的一列設定 | `SheetWindow.swift` |
| Mac 面板寬度 | `Sources/LumaHarborApp/Models/WorkspaceLayoutState.swift` |

新增一區設定時用 `Level2Section`（一直展開）或 `Level2DisclosureGroup`（可以收合）。新的 iPad 視窗用 `TouchWindow`，新的 Mac 視窗用 `SheetWindow`。內容會在視窗開著時整個換掉的話，外面再包一層 `SheetHost`；少了它，內容可能被壓扁，開著旁白時 App 會卡住。

這些數字有測試把關，改數字時要一起改：`Tests/AdjustmentUITests/` 的 `InspectorHierarchyMetricsTests.swift`、`AdjustmentControlMetricsTests.swift`、`TouchWindowContractTests.swift`、`SheetWindowContractTests.swift`。`Tests/LumaHarborAppTests/InspectorLayoutTests.swift` 會檢查 Mac 面板在最窄時沒有東西超出邊界。

改了上面任何一個數字，同一次修改就更新這一頁和開頭的版本。
