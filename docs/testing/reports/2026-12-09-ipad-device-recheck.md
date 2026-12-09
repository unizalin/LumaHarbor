# iPad 實機複驗（7741c1a）

## 環境與安裝

- 日期：2026-12-09。
- 裝置：11 吋 iPad Pro（第 3 代），iPadOS 27.3，以 USB 連線。
- 產品基準：`origin/main` `7741c1af978ae291a74e7df7a503bfc5fcc203ce`。之後的 `c7a358b` 只改 `CURRENT.md`。
- 建置：Claude 以 `xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Release -destination 'generic/platform=iOS' DEVELOPMENT_TEAM=<team> build` 建置簽章 Release，出碼 0。
  - Team 以命令列參數傳入，沒有寫進專案檔，工作樹保持乾淨。
  - `codesign --verify --deep --strict` 與 `Scripts/verify-release-privacy.sh` 均為 `PASS`。
- 安裝：`xcrun devicectl device install app` 出碼 0。讀回版本為 0.1.1，build 5。
- 啟動冒煙：`devicectl device process launch` 出碼 0。程序存在，截圖顯示繁中圖庫。結果為 `PASS`。

## 操作方式

- `devicectl` 無法點按，所以 Claude 在 Git 外建立一個只含 UI 測試 bundle 的 XCUITest 專案，以 `XCUIApplication(bundleIdentifier:)` 操作已安裝的 App。
  - 這個專案沒有改動 App，也沒有提交進 repo。
  - 測試 runner 使用本機既有的開發描述檔。
- 每一步都讀取 accessibility tree，並以 `XCTAttachment` 截圖。
- 含使用者照片的截圖留在本機，沒有提交。
- 測試照片使用 App 複本 `A7C03452.ARW`、`A7C01020.ARW`、`Layout Split QA.ARW`。

## 結果

| 項目 | 結果 | 證據 |
| --- | --- | --- |
| IPAD-F1（2.4）繁中局部預設按鈕 | `PASS` | 局部調整 → 選取線性漸層 → 捲到羽化下方。按鈕的 accessibility label 為「預設集」，沒有 `Preset`。展開後的選單項目為「ND 減光一級」「ND 減光兩級」「暖色天空」「冷色天空」「日落」。檢閱器工具清單的 `ipad-inspector-tool-presets` 也顯示「預設集」。 |
| IPAD-F3（5.5）放大後平移 | `PASS`（手指） | 幾何調整 → 隱藏檢閱器 → 雙指放大（XCUITest `pinch`）。先向左拖曳 267 pt，再向右拖曳 283 pt。兩次拖曳後，畫面中的星點位置都跟著手指方向移動。 |
| IPAD-F3 裁切框仍可拖曳 | `PASS` | 適合畫面狀態下進入「編輯裁切」，把右下角把手從 (401.5, 627.5) 拖到 (520, 740)。裁切框依正方形比例擴大，右下把手移到 (506.5, 686)，畫布沒有被平移。之後以「重設裁切」還原。 |
| IPAD-F3 比較分隔線仍可拖曳 | `PASS` | 「比較」→「分割滑動」，把分隔線從 x≈465 pt 拖到 x≈250 pt，分隔線跟著移動。 |
| IPAD-F3 遮罩把手、筆刷在放大後操作 | `NOT RUN` | 本輪只驗裁切框與分隔線。 |
| IPAD-F3 Pencil 平移 | `BLOCKED` | 需要實體 Pencil。XCUITest 無法合成 Pencil 輸入。 |
| IPAD-F2（4.9）批次匯出 | `7741c1a`：`FAIL`；修正分支：`PASS` | `7741c1a` 的情形見 [IPAD-F2b](#ipad-f2b-批次匯出沒有輸出任何檔案)。安裝 [PR #26](https://github.com/unizalin/LumaHarbor/pull/26) 的簽章 Release 後重做同一流程：匯出時顯示「正在匯出 0 / 2」，完成後顯示「照片總數 2、成功 2、失敗 0」，資料夾裡有 `A7C01020.jpg`（7.6 MB）和 `Layout Split QA.jpg`（1.3 MB）。 |
| IPAD-F2 唯讀 USB 來源、全解析度記憶體峰值 | `NOT RUN` | 前一項 `FAIL`，而且 iPad 沒有接外接卡。 |
| AI-F1 移除外接來源後清理空管理檔 | `BLOCKED` | SD 卡沒有插在 iPad 上。`devicectl` 也讀不到「我的 iPad」裡的隱藏檔案，無法以其他資料夾代替驗證。要把 SD 卡插到 iPad，加入再移除來源，最後把卡接回 Mac 檢查根目錄。 |

## 發現

### IPAD-F2b 批次匯出沒有輸出任何檔案

- 現象：圖庫選取兩張 App 複本 → 「批次操作」→「匯出…」→ JPEG 90% →「選擇資料夾…」→ 在 Files 選擇器進入「我的 iPad」的空資料夾 → 點「打開」。
  - 選擇器關閉後，畫面立刻顯示「匯出結果：成功 0、失敗 0」，沒有出現進度畫面。
  - 等 15 秒後仍是 0/0。
  - 再次開啟選擇器，目標資料夾仍是「檔案夾是空的」。
- 重現：連續三次都相同，其中一次是重新開啟匯出面板後再做。
- 影響：iPad 批次匯出仍然無法使用。PR #20 的單元測試沒有涵蓋「選取 → 面板 → 匯出流程」這段交接。
- 根因：匯出面板以 `.sheet(isPresented:)` 開啟，再從 closure 讀取另一份選取狀態，因此拿到初始的空陣列，流程以總數 0 立即結束。
- 處理：Codex 改用 `.sheet(item:)` 帶著選取快照，並在結果畫面顯示總數與略過數（[PR #26](https://github.com/unizalin/LumaHarbor/pull/26)）。Claude 在實機上複驗為 `PASS`。

### IPAD-F4 分割滑動比較時原圖沒有填滿左半邊

- 現象：照片有旋轉與透視調整時，「分割滑動」左半邊的原圖以較小的矩形顯示。原圖上方與下方露出調整後的影像。
- 影響：比較畫面會誤導使用者。分隔線本身可以正常拖曳。
- 處理：記錄為新發現，尚未修正。

## 模擬器項目（PR #2 延後項）

模擬器 `LumaHarbor C1 QA`（iPadOS 26.5）已取得存取授權，Debug 建置出碼 0。測試素材是先前 QA 留下的合成 `QA-Gradient.dng`（製造商標記為 LumaHarbor QA Synthetic Bayer）。

| 項目 | 結果 | 說明 |
| --- | --- | --- |
| Files 直接交給 App | `FAIL`（產品缺口） | 在 Files 長按 DNG →「打開方式」只顯示「沒有 App」。App 的 Info.plist 沒有 `CFBundleDocumentTypes`，程式也沒有 `onOpenURL`。這是未實作的功能，需要先做產品決策，不是測試能通過的項目。 |
| Files app-copy／in-place 可辨識 | `PASS` | 實體 iPad 圖庫的 accessibility label 會標示儲存模式。App 複本標示「App 複本」，原位來源標示來源名稱（例如 `LumaHarbor-QA-5797883`、`ipadtest`）。 |
| 畫布 0.75×、精確 2× 座標對照 | `BLOCKED` | 畫布倍率限制在 1×～5×，所以 0.75× 不可達。UI 也沒有可精確設定 2× 的控制。需要修訂規格或加入測試掛鉤。 |

## 對使用者資料的影響

- 測試照片 `A7C03452.ARW`（App 複本）進入過「編輯裁切」，之後已用「重設裁切」還原。圖庫仍標示「已編輯」，原有的線性漸層遮罩沒有變動。
- 修正分支的複驗在「我的 iPad／未命名檔案夾」寫出兩張 JPEG（`A7C01020.jpg`、`Layout Split QA.jpg`），保留作為證據。
- 目前 iPad 安裝的是 PR #26 分支（`3002b76`）的簽章 Release，不是 `main` 的版本。PR #26 合併後，需要從 `main` 重新安裝。
- 模擬器的「我的 iPad」新增了 `PR2 QA/PR2-Handoff.dng`，只是合成素材。
