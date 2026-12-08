# LumaHarbor 目前協作狀態

## 已驗證的產品基準

- 2026-12-03 將 [PR #3](https://github.com/unizalin/LumaHarbor/pull/3) squash 合併至 `origin/main`。0.1.1 的產品提交為 `3b2fe57fec077c4e4f8ebdc1c5f361296c1f0c3d`。
- Mac 與實體 iPad 均從該提交建置、驗證本機簽章、安裝並啟動 0.1.1（build 5）。實體 iPad 快照冷啟驗收為 `PASS`。[0.1.1 驗測報告](../testing/reports/2026-12-03-ipad-snapshot-persistence.md)
- 規格與計畫經 [PR #4](https://github.com/unizalin/LumaHarbor/pull/4) 合入 `origin/main`，文件提交 `8cb2798306294f75a401a36233dc9b8cdf9edd8e` 是 B1 測試的分支基準。
- 2026-12-05 將 [PR #5](https://github.com/unizalin/LumaHarbor/pull/5) squash 合併至 `origin/main`，B1 的整合提交為 `163e067aebe403ac79596f3177fc1ff0162548cc`。
- B1 的 NaN 座標放開回歸測試已 squash 合併至 `origin/main`，整合提交為 `fc78f8fd8601f7ee1f83a99ed05f8593aa98e65c`。[PR #6](https://github.com/unizalin/LumaHarbor/pull/6)
- 0.2.0 自用驗收範圍已更新為 Sony ARW，合入 `origin/main` 的提交 `fa36a8ac34f2590329aa69bfec7905fe80561b50` 為 PR #9 的基準。[PR #7](https://github.com/unizalin/LumaHarbor/pull/7)
- 2026-12-07 將 [PR #9](https://github.com/unizalin/LumaHarbor/pull/9) squash 合併至 `origin/main`，C1 修正（C1-01 至 C1-18）的整合提交為 `44ba843`，樹與受驗候選 `5693ba3` 相同。Claude 從 `44ba843` 建置 Mac Release 0.1.1（build 5），隱私掃描與簽章驗證 `PASS`。`/Applications/LumaHarbor.app` 已經過垃圾桶替換，與建置產物逐檔一致，啟動冒煙測試 `PASS`。Codex 從 `44ba843` 建置 iPad Release 0.1.1（build 5），嚴格簽章驗證、隱私掃描及原位覆蓋安裝均為 `PASS`。實體裝置回報相同版本與 build，啟動後進入圖庫並開啟 S1，預覽正常出圖，冒煙測試 `PASS`。[C1 修正驗證](../testing/reports/2026-12-05-0.2.0-c1-fixes.md)
- 後續驗收細節寫入 `docs/testing/reports/`，本頁只更新基準、分支、待完成 gate 與下一步。[歷史原文](archive/CURRENT-history-2026-12-03.md)

## 進行中的分支

| 分支 | HEAD | Owner | 狀態 |
| --- | --- | --- | --- |
| `codex/chatgpt-subscription-design` | `236d12f51d94405e229d7213c3b9b21984e23f51`（產品提交 `712dcdf`） | Codex | 獨立候選，尚未合入 `origin/main`，待決定是否續驗 |
| `codex/mask-combination` | `c3a57c17bca9c3041d3def79b6d9a5bfcfd732ed`（受驗產品提交） | Codex | 局部調整遮罩組合使用者任務。本機實作與自動驗證完成，待雙端互動複驗。[驗證報告](../testing/reports/2026-12-07-mask-combination.md) |
| `codex/local-color-and-params` | `23ec67892c775aa8fda4036d747eadeffea296a7`（受驗產品提交） | Codex | 局部色票、細節滑桿與八語內建預設。本機實作與自動驗證完成，待 Mac 與實體 iPad 互動複驗。[驗證報告](../testing/reports/2026-12-07-local-color-and-params.md) |
| `codex/batch-sync-audit` | `d1904ce6fe3f3abbe9379702cd70f7353bf3edbc`（受驗產品提交） | Codex | 既有工作樹，基底為 `codex/local-color-and-params` `ceb8d7c`。批次同步稽核與回歸修正已本機驗證，外接來源與實機複驗仍待處理。[稽核報告](../testing/reports/2026-12-07-batch-sync-audit.md) |
| `codex/selective-sync` | `bcbc537da8647d767e19195f1342cc635a1ad4e2`（受驗產品提交） | Codex | 既有工作樹，直接基底為 `codex/batch-sync-audit` `d0bb6a74dd5dcca52e9da78b1d064b8da9d1ee8f`。選擇性同步已通過本機自動驗證，待雙端互動驗收。[驗證報告](../testing/reports/2026-12-07-selective-sync.md) |
| `codex/external-sidecar-authority` | `7a6fc8f00ace67510a2d8219252f8b156bd5a8f2`（受驗產品提交） | Codex | 既有工作樹，直接基底為 `codex/selective-sync` `8a4ee82e7796f90ad364657e1ef95183fa6e885f`。可攜 sidecar 與唯讀備援已通過本機驗證，待實體 iPad 與 Mac 換接同一顆 USB。[驗證報告](../testing/reports/2026-12-07-external-sidecar-authority.md) |
| `codex/mask-preview-fixes` | `79fc72d5d355535a20bdb88eafa60448b9f0a6e7`（受驗產品提交） | Codex | 既有工作樹，直接基底為 `codex/external-sidecar-authority` `83fd41ef9c3b96461d46b8ca73f32b6741b79050`。Mac Release 複驗 F1、F2、F4 為 `PASS`，F5 為 `FAIL`，由 `codex/undo-focus-fix` 接續。[驗證報告](../testing/reports/2026-12-08-mask-preview-fixes.md) |
| `codex/undo-focus-fix` | `97a96959a13ee921d95cc7dd98ab6a506e0e9eab`（受驗產品提交） | Codex | 既有工作樹，直接基底為 `codex/mask-preview-fixes` `556fdecf935106f6a695f96dcafebb42158782a3`。F5 AppKit 自動驗證通過，待 Mac Release 人工複驗。[F5 follow-up](../testing/reports/2026-12-08-mask-preview-fixes.md#f5-follow-up) |

## 局部調整遮罩組合

以 `acac409e13194ffa3f120772eeb434a64c151f99` 為分支基準。完整 `swift test` 2,825 項，2,815 通過、10 跳過、0 失敗。Mac 與 iPad Release 建置及兩端隱私掃描為 `PASS`。Mac 24 MP 舊版三筆獨立調整中位數 36.53 ms，新版單筆三元件組合 27.28 ms。產品提交後工作樹乾淨。Mac 與實體 iPad 面板、Pencil、VoiceOver 與真實 RAW 的 Vision 遮罩對照維持 `NOT RUN`。下一步以 S1 複驗雙端的操作與重開後保存。[驗證報告](../testing/reports/2026-12-07-mask-combination.md)

## 局部色票與細節參數

使用既有 `codex/local-color-and-params` worktree，分支基底為 `codex/mask-combination` 的 `0816ba9b776c0cc8083fd6882262e521d3fa259a`，其上游整合基準為 `origin/main` 的 `acac409e13194ffa3f120772eeb434a64c151f99`。完整 `swift test` 共 2,833 項，2,823 通過、10 跳過、0 失敗。Mac 與未簽章 iPad Release 建置及兩端隱私掃描均為 `PASS`。產品提交後工作樹乾淨。雙端互動、實體 iPad、與 Lightroom 的實拍視覺對照均為 `NOT RUN`。下一步以 S1 在 Mac 與實體 iPad 複驗漸層色票、預設切換、復原與重開後的結果。[驗證報告](../testing/reports/2026-12-07-local-color-and-params.md)

## 批次同步稽核

直接基底為 `codex/local-color-and-params` 的 `ceb8d7c906e5e7817b189e7e8fdcdfdf74f84c5e`，疊在 `codex/mask-combination` 的 `0816ba9` 及本機 `origin/main` 的 `acac409` 上。完整 `swift test` 共 2,838 項，2,828 通過、10 跳過、0 失敗。兩端 Release 建置與隱私掃描為 `PASS`。Mac 明確同步的所有成功目標可一次復原，包含裁切、遮罩元件與局部新欄位。iPad App Copies 已接到文件儲存層。自動同步的一次復原仍只涵蓋目標，iPad 外接來源仍使用兩套 ID 與 sidecar，皆為 `FAIL`。雙端互動與實拍視覺對照為 `NOT RUN`。工作樹只含本機提交且乾淨。批次同步下一步以 S1、S2 釐清 iPad 外接來源的 sidecar 權威，驗證同步、重開與復原。[稽核報告](../testing/reports/2026-12-07-batch-sync-audit.md)

## 選擇性調整同步

使用既有 `codex/selective-sync` 工作樹，直接基底為 `codex/batch-sync-audit` 的 `d0bb6a74dd5dcca52e9da78b1d064b8da9d1ee8f`，整合基準為 `origin/main` 的 `acac409e13194ffa3f120772eeb434a64c151f99`。iPad 外接來源以本機 v5 sidecar 保存掃描 ID 的調整，兩份舊 sidecar 保留。Mac Cmd-Z 與 iPad 編輯器 Undo 可一次復原自動同步來源和成功目標。兩端同步、複製及貼上共用十組設定。完整 `swift test` 共 2,846 項，2,836 通過、10 跳過、0 失敗。Mac 和未簽章 iPad Release 建置及雙端隱私掃描均為 `PASS`。受驗產品與驗證文件提交後工作樹乾淨。雙端人工操作與實體 iPad 為 `NOT RUN`。下一步以 S1、S2 驗證自動同步復原、選擇群組後重開及匯出。[驗證報告](../testing/reports/2026-12-07-selective-sync.md)

## 外接來源的可攜編輯

可寫來源的編輯與快照保存於共用 v5 sidecar。iPad 寫入因權限被拒時暫存到 `IndexedEdits`；恢復可寫後，在載入時回寫較新的本機副本並保留備份。完整 `swift test` 共 2,854 項，2,844 通過、10 跳過、0 失敗。Mac 與未簽章 iPad Release 建置、兩端隱私掃描及八語字串檢查皆為 `PASS`。本機提交後工作樹乾淨。下一步以 S1、S2 在實體 iPad 和 Mac 換接同一顆 USB，核對照片 ID、編輯、快照與批次復原。[驗證報告](../testing/reports/2026-12-07-external-sidecar-authority.md)

## 局部遮罩預覽與調整操作

F1、F2 在 `acac409` 的合成測試與 S1 無介面量測均重現。修正後，F1 羽化 50 的相鄰像素最大權重跳幅由 0.029827 降到 0.001713，F2 預設水平漸層的同列最大權重差由 1.000000 降到 0.000000119。合成全解析度預覽與 PNG 匯出 15 個取樣點逐通道一致。完整 `swift test` 2,861 項，2,851 通過、10 跳過、0 失敗。Mac 與未簽章 iPad Release 建置及兩端隱私掃描均為 `PASS`。實體 iPad 安裝、啟動及複驗為 `NOT RUN`。使用者在 `556fdec` 的 Mac Release 以 S1 複驗，F1、F2、F4 為 `PASS`，F5 為 `FAIL`。[驗證報告](../testing/reports/2026-12-08-mask-preview-fixes.md)

`codex/undo-focus-fix` 的 F5 回歸測試以原生欄位編輯器重現搜尋清空後的歷史攔截，並涵蓋曝光 Return、選單和快捷鍵。完整 `swift test` 2,863 項，2,853 通過、10 跳過、0 失敗。Mac Release 建置、簽章與隱私掃描均為 `PASS`。本機提交後工作樹乾淨。修正後的 Mac Release 鍵盤、輸入法及預覽點擊為 `NOT RUN`。下一步以 S1 在 Mac Release 重演搜尋清空、預覽點擊和曝光 Return。[F5 follow-up](../testing/reports/2026-12-08-mask-preview-fixes.md#f5-follow-up)

## 尚未通過的 gate

| 狀態 | Gate | 證據 |
| --- | --- | --- |
| `NOT RUN` | F5 修正後的 Mac Release 預覽點擊、實體鍵盤及輸入法複驗 | [F5 follow-up](../testing/reports/2026-12-08-mask-preview-fixes.md#f5-follow-up) |
| `NOT RUN` | iPad 與 Mac 換接同一顆 USB，核對照片 ID、編輯、快照和批次復原 | [外接來源驗證](../testing/reports/2026-12-07-external-sidecar-authority.md) |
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

2026-12-07。iPad JPEG 在 `44ba843` 重跑 `PASS`，10／10 成功，系統終止 0 次，有效 n=10，physical footprint 區間峰值最高 670.42 MiB。Mac TIFF、Mac JPEG、iPad TIFF 依使用者決定沿用既有結果。前次 iPad JPEG 組的 `FAIL` 保留。[C1 實機報告](../testing/reports/2026-12-05-0.2.0-c1-fixes.md)

## 下一步

由 Claude 唯讀核對 `44ba843` 的 iPad JPEG 10 次試次、ImageIO 證據與另外三組的沿用依據。USB 離線來源確認框、軌跡板懸停、VoiceOver 朗讀及母語審校維持 `NOT RUN`。[C1 實機報告](../testing/reports/2026-12-05-0.2.0-c1-fixes.md)
