# AI 補驗：9b791db 之後的未完成 gate

## 範圍

- 使用者在 2026-12-08 指示所有剩餘驗收項由 AI 執行，不再交給使用者。本報告記錄 Claude 實際執行的項目、無法由 AI 執行的原因，以及交給 Codex 的後續工作。
- 受驗產品為 `origin/main` `9b791db38b873a4ca13306ef3c42f412778cf826`（文件提交 `b61f755` 之後產品樹未變）。Mac 使用 `/Applications/LumaHarbor.app`，即從 `9b791db` 建置的 Release 0.1.1（build 5）。
- Mac 操作以 computer-use 執行。背景模式打不開的彈出選單（「調整動作」）改用短暫的全螢幕控制。所有操作都在測試來源 `LumaHarbor-accept-AE` 進行，結束後已將測試照片恢復原狀。

## 結果

| Gate | 結果 | 證據 |
| --- | --- | --- |
| Mac F3 同步提示用字 | `PASS` | 測試來源選取兩張，同步設定只勾「局部調整」，按「同步」後提示為「1 張已同步」，沒有把來源計為跳過。之後以「相片 › 復原批次同步」還原，提示「1 張已還原」。 |
| Mac 複製貼上群組：排除 | `PASS` | 來源 A7C01616 曝光設為 +0.5。「複製調整」只勾「局部調整」。「貼上調整」面板只開放已複製的群組，其餘為灰色。貼到 A7C03452 後，目標原有的曝光 −1.0 與飽和度 30 都不變。 |
| Mac 複製貼上群組：包含 | `PASS` | 再次複製並勾「基本色調」。貼上後目標曝光變為 +0.5，飽和度變為來源的 0（飽和度屬於基本色調）。兩次貼上以「編輯 › 還原」撤銷，目標回到 −1.0／30；來源曝光重設為 0。 |
| B1 Mac 正常退出後保留 | `PASS` | 在 A7C01616 新增調整筆刷（曝光 −2.0）並畫一筆。以「LumaHarbor › 結束」退出，1 秒內結束，無當機報告。重開並回到同一張後，筆刷與筆劃仍在，曝光仍為 −2.0。筆刷「尺寸」回到 0.05 是下一筆的工具設定，不屬於已存筆劃。驗證後刪除測試筆刷。 |
| B1 Mac 筆劃中途中斷（換工具／快照／取消） | `BLOCKED` | 需要按住滑鼠的同時切換工具。computer-use 的拖曳是一次完成的動作，無法在拖曳中途插入其他操作。自動測試已涵蓋這些中斷順序（[B1 驗測報告](2026-12-04-0.2.0-brush-races.md)）。 |
| 外接 SD 卡根目錄管理檔 | `FAIL`（已確認） | SD 卡掛在 Mac 時，只讀檢查發現根目錄有 `.lumaharbor/library.json`（102 bytes，`photos` 為空，寫入時間與誤選根目錄時相符）。DCIM 與其他資料夾沒有管理檔，照片未被改動。見 [AI-F1](#ai-f1-移除來源後留下空的管理檔)。 |
| iPad 2.4、4.9、5.5 複驗 | `NOT RUN` | 實體 iPad 未連線（`devicectl` 只看到 iPhone）。iPad 模擬器的存取請求沒有回應，依規則不改用其他方式操作模擬器。三項的核心邏輯已有單元測試，`9b791db` 完整 `swift test` 0 失敗。 |
| PR #2 模擬器 Files 交件、儲存模式、精確縮放座標 | `NOT RUN` | 同上，等待模擬器存取。 |
| iPad 實體鍵盤（2.5、3.9、曝光欄 Return／Esc） | `BLOCKED` | 需要實體鍵盤連接實體 iPad。 |
| Mac F4 實體注音組字 | `BLOCKED` | 需要切換系統輸入法並以實體鍵盤組字；合成輸入已在先前 `PASS`。 |
| iPad VoiceOver 手指直通、Pencil 與真機效能、B1 iPad 背景終止冷啟 | `BLOCKED` | 需要實體 iPad 與手部操作。 |
| PR #2 四色滴管方向、灰卡色差 | `BLOCKED` | 規格要求合格 RAW 灰卡素材，缺素材時不得以數值方向測試代替。 |
| ChatGPT 候選真實登入 | `BLOCKED` | 需要使用者自己的帳號登入，AI 不輸入憑證。 |
| Lightroom Gate 2 neutral 4/4、hold-out | `BLOCKED` | 缺少 Git 外的私人 reference（正式四組與 hold-out 配對 TIFF），也沒有設定 `LUMAHARBOR_GATE2_*` 注入變數。見 [Codex 後續](#codex-後續)。 |

## 發現

### AI-F1 移除來源後留下空的管理檔

- 現象：把外接卡根目錄誤加為來源後再移除，App 在卡片根目錄留下 `.lumaharbor/library.json`。檔案很小且是隱藏檔，但會留在使用者的卡上。
- 影響：低。不影響照片與其他來源；之後若再次把根目錄加為來源，會沿用這個空的管理檔。
- 處理：Claude 嘗試把該資料夾移到卡片的垃圾桶，被自動模式的權限規則擋下，檔案仍在卡上，待使用者決定。產品面的改善方向是：移除來源時，若管理檔沒有照片也沒有編輯，就一併移除；或在加入看起來像卡片根目錄（含 `DCIM`）的資料夾時提示確認。

## Codex 後續

- `codex/empty-manifest-cleanup`（[PR #23](https://github.com/unizalin/LumaHarbor/pull/23)）：修正 AI-F1。本機移除成功後，只有在 `.lumaharbor` 內僅有 libraryID 相符、`photos` 為空的 `library.json`（加上經檔頭確認的 AppleDouble 檔）時才清理。其他內容一律保留；唯讀、權限或離線錯誤只記錄，不影響移除來源。Codex 完整 `swift test` 為 2,882 項，2,859 通過、23 跳過、0 失敗；Claude 另外在同一分支重跑。Mac 與未簽章 iPad Release 建置 `PASS`。實體 iPad 用外接 SD 卡複驗為 `NOT RUN`。
- `codex/lr-gate2-tone-isolation`（[PR #22](https://github.com/unizalin/LumaHarbor/pull/22)）：`BLOCKED`。三項單一變因（BaselineExposure、Adobe 預設 tone curve、高光處理）都是 `NOT RUN`，因為缺少私人 reference。Claude 在本機做了唯讀搜尋，也沒有找到。Adobe renderer 維持 fail closed，沒有改產品程式。
