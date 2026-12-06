# LumaHarbor 目前協作狀態

## 已驗證的產品基準

- 2026-12-03 將 [PR #3](https://github.com/unizalin/LumaHarbor/pull/3) squash 合併至 `origin/main`。0.1.1 的產品提交為 `3b2fe57fec077c4e4f8ebdc1c5f361296c1f0c3d`。
- Mac 與實體 iPad 均從該提交建置、驗證本機簽章、安裝並啟動 0.1.1（build 5）。實體 iPad 快照冷啟驗收為 `PASS`。[0.1.1 驗測報告](../testing/reports/2026-12-03-ipad-snapshot-persistence.md)
- 規格與計畫經 [PR #4](https://github.com/unizalin/LumaHarbor/pull/4) 合入 `origin/main`，文件提交 `8cb2798306294f75a401a36233dc9b8cdf9edd8e` 是 B1 測試的分支基準。
- 2026-12-05 將 [PR #5](https://github.com/unizalin/LumaHarbor/pull/5) squash 合併至 `origin/main`，B1 的整合提交為 `163e067aebe403ac79596f3177fc1ff0162548cc`。
- 後續驗收細節寫入 `docs/testing/reports/`，本頁只更新基準、分支、待完成 gate 與下一步。[歷史原文](archive/CURRENT-history-2026-12-03.md)

## 進行中的分支

| 分支 | HEAD | Owner | 狀態 |
| --- | --- | --- | --- |
| `codex/0.2.0-brush-nan-release` | 驗證提交 `fbc22e41be5345035bd25dad85d999db99e15ae9` | Codex | 基準 `163e067`，NaN 放開回歸測試，工作樹乾淨，待草稿 PR 審查 |
| `codex/0.2.0-c1-wb-fixes` | 驗證提交 `3479ce0f8eef4e2818e93a8d863a5b3516cba94d` | Codex，Claude 唯讀審查 | 基準 `fa36a8a`，PR #9 第四輪 Mac 與未簽章 iPad Release 隱私掃描 `PASS`，完整測試 2,789 通過、10 跳過、0 失敗。工作樹乾淨，待 Claude 唯讀核對第四輪證據。簽章版 iPad 建置、雙端安裝及啟動、實機 C1 與第三輪 Mac 人工複驗為 `NOT RUN`。[第四輪報告](../testing/reports/2026-12-05-0.2.0-c1-fixes.md#ipad-release-隱私掃描) |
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

NaN 放開案例已在後續分支補回。NaN 與 `-1` 兩例均確認回傳 `false`、清除筆劃且無 Undo。Focused tests 126 項全數通過。完整 `swift test` 共 2,782 項，2,760 通過、22 跳過、0 失敗。

## C1 修正驗證

2026-12-06 第三輪。Focused tests `PASS`，138 項中 137 通過、1 跳過。完整 `swift test` `PASS`，2,799 項中 2,789 通過、10 跳過。S1–S4 實際 RAW 預覽的重取樣均達門檻。Mac Release、簽章及隱私掃描均為 `PASS`。第三輪 Mac 人工複驗、實體 iPad 正式 C1 與雙端安裝及啟動為 `NOT RUN`。[C1 第三輪修正驗證](../testing/reports/2026-12-05-0.2.0-c1-fixes.md#第三輪-c1-修正2026-12-06)

## 下一步

Claude 以第三輪 Mac 候選唯讀複驗 C1-11 與 C1-12。

審查 NaN 放開回歸測試的草稿 PR。Mac 與 iPad 實機驗收留待 0.2.0 計畫 PR 6。
