# LumaHarbor 目前協作狀態

## 已驗證的產品基準

- 2026-12-03 將 [PR #3](https://github.com/unizalin/LumaHarbor/pull/3) squash 合併至 `origin/main`。最新產品提交為 `3b2fe57fec077c4e4f8ebdc1c5f361296c1f0c3d`。
- Mac 與實體 iPad 均從該提交建置、驗證本機簽章、安裝並啟動 0.1.1（build 5）。實體 iPad 快照冷啟驗收為 `PASS`。[0.1.1 驗測報告](../testing/reports/2026-12-03-ipad-snapshot-persistence.md)
- 規格與計畫經 [PR #4](https://github.com/unizalin/LumaHarbor/pull/4) 合入 `origin/main`，文件提交 `8cb2798306294f75a401a36233dc9b8cdf9edd8e` 是 B1 測試的分支基準。
- 後續驗收細節寫入 `docs/testing/reports/`，本頁只更新基準、分支、待完成 gate 與下一步。[歷史原文](archive/CURRENT-history-2026-12-03.md)

## 進行中的分支

| 分支 | HEAD | Owner | 狀態 |
| --- | --- | --- | --- |
| `codex/0.2.0-brush-races` | 測試提交 `34e2a0393434e20de51edbccab97323b604a94f1` | Codex | 基準 `8cb2798306294f75a401a36233dc9b8cdf9edd8e`，只含測試與文件，待 Claude 審查 |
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
| `FAIL` | B1 自動化重現的五種中斷競態 | 七個具名重現案例失敗，預設 focused 與完整套件均通過。[B1 重現報告](../testing/reports/2026-12-04-0.2.0-brush-races.md) |
| `NOT RUN` | B1 Mac App 退出、實體 iPad 離開前景結束 App 與冷啟驗收 | [B1 重現報告](../testing/reports/2026-12-04-0.2.0-brush-races.md) |
| `NOT RUN` | PR #2 模擬器 Files 直接交件、儲存模式及精確縮放的座標對照 | [筆刷效能驗收](../testing/reports/2026-10-07-brush-preview-performance-fix.md#ipad-simulator-slice) |
| `NOT RUN` | PR #2 實體 Pencil 與真機前景效能量測 | [筆刷效能驗收](../testing/reports/2026-10-07-brush-preview-performance-fix.md#gate-狀態) |
| `NOT RUN` | 合格灰卡與指定 ROI 的色差驗收 | [筆刷效能驗收](../testing/reports/2026-10-07-brush-preview-performance-fix.md#gate-狀態) |
| `NOT RUN` | ChatGPT 候選的真實登入與方案、圖片模型、Mac 完整流程及六張樣本品質 | [候選驗測索引](../superpowers/specs/2026-12-03-product-gap-backlog.md#chatgpt-照片分析)，原報告可用 `git show 236d12f:docs/testing/reports/2026-10-25-chatgpt-photo-analysis.md` 讀取 |

PR #2 的延後項沿用 [D-014](DECISIONS.md#d-014--pr-2-may-enter-main-as-a-bounded-alpha-exception)。後續 iPad 窄窗、遮罩保存與部分 VoiceOver 控制已有個別驗測紀錄。

## 下一步

Claude 審查 B1 自動化事件重現草稿。PR 5 的產品修正待另行開始。
