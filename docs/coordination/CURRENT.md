# LumaHarbor 目前協作狀態

## 已驗證的產品基準

- `origin/main` 於 2026-12-03 核對為 `9b86f81cbac4237e565c4225ec67fe5446fcecae`。
- 已裝置驗證的產品提交為 `e7a2ca412e3dcf3e1e86957832106cb27b836845`。Mac 與實體 iPad 均安裝並啟動 0.1.0（build 4）。[既有驗測報告](../testing/reports/2026-11-28-mac-ipad-input-legibility.md)
- 後續驗收細節寫入 `docs/testing/reports/`，本頁只更新基準、分支、待完成 gate 與下一步。[歷史原文](archive/CURRENT-history-2026-12-03.md)

## 進行中的分支

| 分支 | HEAD | Owner | 狀態 |
| --- | --- | --- | --- |
| `codex/ipad-snapshot-persistence` | `75722c0` 為已驗證的程式與測試基準，另有交接提交 | Codex | 0.1.1（build 5）草稿，Claude 已審查，P2 建議合併前修正，實機冷啟待補測 |
| `codex/chatgpt-subscription-design` | `236d12f51d94405e229d7213c3b9b21984e23f51`（產品提交 `712dcdf`） | Codex | 獨立候選，尚未合入 `origin/main`，待決定是否續驗 |

## 尚未通過的 gate

| 狀態 | Gate | 證據 |
| --- | --- | --- |
| `BLOCKED` | 0.1.1 唯讀審查 P2，照片開啟時若 sidecar 損毀，保存失敗後缺少復原或離開流程 | [0.1.1 驗測報告](../testing/reports/2026-12-03-ipad-snapshot-persistence.md) |
| `NOT RUN` | iPad 0.1.1 建立快照、完全終止 App、重開後讀回 | [0.1.1 驗測報告](../testing/reports/2026-12-03-ipad-snapshot-persistence.md) |
| `NOT RUN` | iPad 窄窗、最大字級時以 VoiceOver 手指直通繪製與擦除遮罩 | [iPad 驗測報告](../testing/reports/2026-11-28-mac-ipad-input-legibility.md) |
| `NOT RUN` | iPad 實體鍵盤在曝光欄以 Return 提交、Esc 取消 | [iPad 驗測報告](../testing/reports/2026-11-28-mac-ipad-input-legibility.md) |
| `FAIL` | Lightroom Gate 2 正式 neutral 4/4，Adobe renderer 維持關閉 | [Lightroom 驗測報告](../testing/reports/2026-09-19-lightroom-neutral-raw-baseline-v1.md#layer-isolation-and-independent-hold-out2026-09-22) |
| `FAIL` | Lightroom Gate 2 獨立 hold-out，校正產物未接納 | [Lightroom 驗測報告](../testing/reports/2026-09-19-lightroom-neutral-raw-baseline-v1.md#layer-isolation-and-independent-hold-out2026-09-22) |
| `NOT RUN` | Lightroom XMP effect／final、Mac／iPad 像素對等及 renderer 開啟後的實機驗收 | [Lightroom 驗測報告](../testing/reports/2026-09-19-lightroom-neutral-raw-baseline-v1.md) |
| `NOT RUN` | PR #2 延後的受控四色滴管與晚到結果 | [筆刷效能驗收](../testing/reports/2026-10-07-brush-preview-performance-fix.md#gate-狀態) |
| `NOT RUN` | PR #2 延後的筆劃中途切圖、切工具、快照、取消及關閉競態 | [筆刷效能驗收](../testing/reports/2026-10-07-brush-preview-performance-fix.md#gate-狀態) |
| `NOT RUN` | PR #2 模擬器 Files 直接交件、儲存模式及精確縮放的座標對照 | [筆刷效能驗收](../testing/reports/2026-10-07-brush-preview-performance-fix.md#ipad-simulator-slice) |
| `NOT RUN` | PR #2 實體 Pencil 與真機前景效能量測 | [筆刷效能驗收](../testing/reports/2026-10-07-brush-preview-performance-fix.md#gate-狀態) |
| `NOT RUN` | 合格灰卡與指定 ROI 的色差驗收 | [筆刷效能驗收](../testing/reports/2026-10-07-brush-preview-performance-fix.md#gate-狀態) |
| `NOT RUN` | ChatGPT 候選的真實登入與方案、圖片模型、Mac 完整流程及六張樣本品質 | [候選驗測索引](../superpowers/specs/2026-12-03-product-gap-backlog.md#chatgpt-照片分析)，原報告可用 `git show 236d12f:docs/testing/reports/2026-10-25-chatgpt-photo-analysis.md` 讀取 |

PR #2 的延後項沿用 [D-014](DECISIONS.md#d-014--pr-2-may-enter-main-as-a-bounded-alpha-exception)。後續 iPad 窄窗、遮罩保存與部分 VoiceOver 控制已有個別驗測紀錄。

## 下一步

先處理 0.1.1 候選的損毀 sidecar 復原或離開流程。實體 iPad 冷啟依使用者安排補測。0.2.0 範圍待使用者決定。
