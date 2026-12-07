# LumaHarbor 目前協作狀態

## 已驗證的產品基準

- 2026-12-03 將 [PR #3](https://github.com/unizalin/LumaHarbor/pull/3) squash 合併至 `origin/main`。0.1.1 的產品提交為 `3b2fe57fec077c4e4f8ebdc1c5f361296c1f0c3d`。
- Mac 與實體 iPad 均從該提交建置、驗證本機簽章、安裝並啟動 0.1.1（build 5）。實體 iPad 快照冷啟驗收為 `PASS`。[0.1.1 驗測報告](../testing/reports/2026-12-03-ipad-snapshot-persistence.md)
- 規格與計畫經 [PR #4](https://github.com/unizalin/LumaHarbor/pull/4) 合入 `origin/main`，文件提交 `8cb2798306294f75a401a36233dc9b8cdf9edd8e` 是 B1 測試的分支基準。
- 2026-12-05 將 [PR #5](https://github.com/unizalin/LumaHarbor/pull/5) squash 合併至 `origin/main`，B1 的整合提交為 `163e067aebe403ac79596f3177fc1ff0162548cc`。
- B1 的 NaN 座標放開回歸測試已 squash 合併至 `origin/main`，整合提交為 `fc78f8fd8601f7ee1f83a99ed05f8593aa98e65c`。[PR #6](https://github.com/unizalin/LumaHarbor/pull/6)
- 0.2.0 自用驗收範圍已更新為 Sony ARW，合入 `origin/main` 的提交 `fa36a8ac34f2590329aa69bfec7905fe80561b50` 為 PR #9 的基準。[PR #7](https://github.com/unizalin/LumaHarbor/pull/7)
- 後續驗收細節寫入 `docs/testing/reports/`，本頁只更新基準、分支、待完成 gate 與下一步。[歷史原文](archive/CURRENT-history-2026-12-03.md)

## 進行中的分支

| 分支 | HEAD | Owner | 狀態 |
| --- | --- | --- | --- |
| `codex/0.2.0-c1-wb-fixes` | 第八輪本機產品提交 `2d47006366ac40d6d1780af820d2e6403c2fe2f3`。遠端追蹤 `4f288de`。 | Codex，Claude 唯讀審查 | 基準 `fa36a8a`。PR #9 C1-18 修正 metallib 絕對建置路徑。聚焦測試 98 項通過，完整測試 2,816 項中 2,806 通過、10 跳過、0 失敗。S1–S4 無介面 RAW 探針 `PASS`。Mac 與 iPad 皆在工作樹內完成 Release 建置及隱私掃描，兩端 metallib 絕對路徑字串各 0 筆。安裝、啟動及 iPad 實機 kernel 渲染 `NOT RUN`。C1-17 繁中面板與 VoiceOver 複驗、C1-16 USB 離線確認仍為 `NOT RUN`。原 JPEG 組保留 `FAIL`。[第八輪 C1 修正](../testing/reports/2026-12-05-0.2.0-c1-fixes.md#第八輪-c1-修正) · [第七輪 C1 修正](../testing/reports/2026-12-05-0.2.0-c1-fixes.md#第七輪-c1-修正) · [第六輪實機補驗](../testing/reports/2026-12-05-0.2.0-c1-fixes.md#第六輪實機補驗) |
| `codex/chatgpt-subscription-design` | `236d12f51d94405e229d7213c3b9b21984e23f51`（產品提交 `712dcdf`） | Codex | 獨立候選，尚未合入 `origin/main`，待決定是否續驗 |

## 尚未通過的 gate

| 狀態 | Gate | 證據 |
| --- | --- | --- |
| `NOT RUN` | iPad 窄窗、最大字級時以 VoiceOver 手指直通繪製與擦除遮罩 | [iPad 驗測報告](../testing/reports/2026-11-28-mac-ipad-input-legibility.md) |
| `NOT RUN` | iPad 實體鍵盤在曝光欄以 Return 提交、Esc 取消 | [iPad 驗測報告](../testing/reports/2026-11-28-mac-ipad-input-legibility.md) |
| `FAIL` | Lightroom Gate 2 正式 neutral 4/4，Adobe renderer 維持關閉 | [Lightroom 驗測報告](../testing/reports/2026-09-19-lightroom-neutral-raw-baseline-v1.md#layer-isolation-and-independent-hold-out2026-09-22) |
| `FAIL` | Lightroom Gate 2 獨立 hold-out，校正產物未接納 | [Lightroom 驗測報告](../testing/reports/2026-09-19-lightroom-neutral-raw-baseline-v1.md#layer-isolation-and-independent-hold-out2026-09-22) |
| `NOT RUN` | Lightroom XMP effect／final、Mac／iPad 像素對等及 renderer 開啟後的實機驗收 | [Lightroom 驗測報告](../testing/reports/2026-09-19-lightroom-neutral-raw-baseline-v1.md) |
| `NOT RUN` | PR #2 延後的受控四色滴管與晚到結果 | [筆刷效能驗收](../testing/reports/2026-10-07-brush-preview-performance-fix.md#gate-狀態) |
| `NOT RUN` | B1 Mac 人工重演與 App 正常退出、實體 iPad 離開前景結束 App 與冷啟驗收 | [B1 驗測報告](../testing/reports/2026-12-04-0.2.0-brush-races.md) |
| `NOT RUN` | PR #2 模擬器 Files 直接交件、儲存模式及精確縮放的座標對照 | [筆刷效能驗收](../testing/reports/2026-10-07-brush-preview-performance-fix.md#ipad-simulator-slice) |
| `NOT RUN` | PR #2 實體 Pencil 與真機前景效能量測 | [筆刷效能驗收](../testing/reports/2026-10-07-brush-preview-performance-fix.md#gate-狀態) |
| `NOT RUN` | 合格灰卡與指定 ROI 的色差驗收 | [筆刷效能驗收](../testing/reports/2026-10-07-brush-preview-performance-fix.md#gate-狀態) |
| `NOT RUN` | ChatGPT 候選的真實登入與方案、圖片模型、Mac 完整流程及六張樣本品質 | [候選驗測索引](../superpowers/specs/2026-12-03-product-gap-backlog.md#chatgpt-照片分析)，原報告可用 `git show 236d12f:docs/testing/reports/2026-10-25-chatgpt-photo-analysis.md` 讀取 |

PR #2 的延後項沿用 [D-014](DECISIONS.md#d-014--pr-2-may-enter-main-as-a-bounded-alpha-exception)。後續 iPad 窄窗、遮罩保存與部分 VoiceOver 控制已有個別驗測紀錄。

## B1 自動測試

2026-12-05 `PASS`。七個重現案例已納入預設執行。15 個具名案例各通過 20 輪，共 300 次。Focused tests 125 項全數通過。完整 `swift test` 共 2,781 項，2,759 通過、22 跳過、0 失敗。正常 paint／erase 每筆各新增一筆 Undo 和一次存檔。[B1 驗測報告](../testing/reports/2026-12-04-0.2.0-brush-races.md)

PR #6 已將 NaN 座標放開的回歸測試補入 `origin/main`（`fc78f8f`）。NaN 與 `-1` 兩例均確認回傳 `false`、清除筆劃且無 Undo。Focused tests 126 項全數通過。完整 `swift test` 共 2,782 項，2,760 通過、22 跳過、0 失敗。B1 的 Mac 與實體 iPad 人工驗收留待 0.2.0 自用候選驗收。[0.2.0 實作計畫](../superpowers/plans/2026-12-04-0.2.0-self-use-stability.md)

## C1 修正驗證

2026-12-06 第三輪。Focused tests `PASS`，138 項中 137 通過、1 跳過。完整 `swift test` `PASS`，2,799 項中 2,789 通過、10 跳過、0 失敗。S1–S4 實際 RAW 預覽的重取樣均達門檻。Mac Release、簽章及隱私掃描均為 `PASS`。Claude 在 `ee1163b` 的 Mac Release 候選以實際點擊複驗，C1-11 與 C1-12 均為 `PASS`。[C1 第三輪修正驗證](../testing/reports/2026-12-05-0.2.0-c1-fixes.md#第三輪-c1-修正2026-12-06)

2026-12-06 第四輪。完整 `swift test` `PASS`，2,799 項中 2,789 通過、10 跳過、0 失敗。Claude 在 `1778173` 獨立重建未簽章 iPad Release，Mac 與 iPad Release 隱私掃描均為 `PASS`。Mac 實際點擊複驗的 S1 近黑取樣、來源確認框與同路徑重建對照均為 `PASS`。選單「還原」可用，實體鍵盤 ⌘Z／⇧⌘Z 在第四輪仍為 `NOT RUN`，本輪實體鍵盤結果另見人工驗收。[Claude Mac 複驗](../testing/reports/2026-12-05-0.2.0-c1-fixes.md#claude-mac-複驗第三四輪)

2026-12-06 第五輪。C1-14 補齊八語 112 鍵並加入原始碼覆蓋測試。C1-13 加上 Mac 十字游標、iPad 懸停十字標記和兩端選取樣式。Focused tests 199 項中 197 通過、2 跳過。完整 `swift test` 2,804 項中 2,781 通過、23 跳過、0 失敗。Mac 與未簽章 iPad Release 隱私掃描為 `PASS`，兩端成品均讀回「儲存狀態」。[第五輪驗證](../testing/reports/2026-12-05-0.2.0-c1-fixes.md#第五輪-c1-修正2026-12-06)

## 下一步

由 Claude 唯讀審查 PR #9 的第八輪 C1-18，核對 Metal 的標準輸入編譯、metallib 位元組回歸測試與 Mac／iPad 工作樹內 Release 證據。[第八輪 C1 修正](../testing/reports/2026-12-05-0.2.0-c1-fixes.md#第八輪-c1-修正)
