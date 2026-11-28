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
| 系統 Split View 與實體 iPad | NOT RUN，使用 460 pt 的受控視窗檢查窄欄。Device Hub 已開啟系統多工選單，點選「分割顯示」時桌面工具回報 `noWindowsAvailable`。CoreDevice 所列實體 iPad 未連線。實體觸控、硬體鍵盤與 VoiceOver 尚待人工驗測 |

SwiftPM 測試指令為 `swift test --scratch-path <QA>/mac-candidate -j 8`。iPad 建置指令為 `xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Debug -destination <destination> -derivedDataPath <QA> CODE_SIGNING_ALLOWED=NO build`，兩個目標使用 `generic/platform=iOS Simulator` 和 `generic/platform=iOS`。新增的測試涵蓋窄欄排列、無障礙字級和配色對比，既有測試涵蓋數值驗證、復原及匯出選項接線。

畫面副本用啟動參數提供合成 DNG 和驗測路徑，並以原生 AppKit／UIKit 欄位進行輸入。macOS 截圖由測試程序擷取自身視圖，iPad 使用 `xcrun simctl io screenshot`。前後對照圖存放在任務工作樹的忽略目錄 `build/ui-qa/`，左側為基準、右側為候選。實際分支上的程式碼與測試不含此驗測啟動路徑。
