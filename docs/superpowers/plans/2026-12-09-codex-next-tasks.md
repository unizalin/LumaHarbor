# Codex 下一輪任務計畫

日期 2026-12-09。基準為 `origin/main` 的 `efaa668`。產品安裝版為 `5651a42` 的 0.1.1（build 5），之後的提交均為文件。

## 背景

[CURRENT.md](../../coordination/CURRENT.md) 列出的驗收 gate 都需要實體配件、使用者本人或私人素材，AI 無法推進。本計畫改從 [產品缺口 backlog](../specs/2026-12-03-product-gap-backlog.md) 挑出不需要這些條件、可用合成資料與自動測試驗證的工作，交給 Codex 實作，由 Claude 審查。

不列入本輪：

- Files「打開方式」直接交件：[D-016](../../coordination/DECISIONS.md) 已延到正式發行前。
- iPhone 版、生成式移除、HDR、全景、Core ML 降噪：L 級，需要使用者先決定範圍。
- 相機與色彩驗收、Lightroom Gate 2：需要使用者選相機並提供素材。

## 共同規則

- 每個任務從當時的 `origin/main` 開新的 `codex/<task>` 分支與 worktree。不重用舊 worktree。
- 開工前讀 `AGENTS.md` 的必讀清單。
- Codex 只寫自己任務的檔案。Claude 只審查，不改 Codex 的分支。
- 完成時提交：完整 `swift test` 的指令、出碼、總數、通過、跳過、失敗；Release 建置與 `Scripts/verify-release-privacy.sh` 結果；`git status` 乾淨。
- `PASS`、`FAIL`、`SKIPPED`、`NOT RUN` 分開記錄。
- 不 push、不合併、不安裝。Claude 審查後推分支並開 PR；合併到 `main` 與安裝需要使用者逐次同意。

## 任務 1：ChatGPT 候選分支漂移評估（唯讀）

- **結果**（2026-12-09）：建議凍結，移植工作量 M。[漂移評估報告](../../testing/reports/2026-12-09-chatgpt-candidate-drift.md)

- **分支**：不建分支，只讀。輸出寫到 Codex 自己的 worktree 外的報告檔，由 Claude 轉成文件提交。
- **現況**：`codex/chatgpt-subscription-design`（`236d12f`）從 `f416fec` 分出，自身 3 個提交，`origin/main` 已多 109 個提交。
- **要做**：
  1. 在暫時 worktree 試做 `git merge --no-commit origin/main`（或 rebase 到 `origin/main`），列出衝突檔案與衝突性質，完成後丟棄。
  2. 確認候選程式（`Sources/PhotoAnalysisCore/`、`Sources/LumaHarborApp/PhotoAnalysis/`）所依賴的主線 API 是否已改名或移除。
  3. 估計重新接上主線的工作量（S／M／L），並列出真實登入驗收仍需使用者本人的項目。
- **完成條件**：一份短報告，含衝突清單、API 差異、工作量估計、建議（續做、凍結或關閉）。不改任何分支。
- **用途**：讓使用者決定這個候選的去留。

## 任務 2：Mac 大型圖庫可見查詢有界化（P0）

- **分支**：`codex/mac-library-bounded-query`
- **現況**：`LibraryViewModel.runVisibleQuery`（[LibraryViewModel.swift](../../../Sources/LumaHarborApp/ViewModels/LibraryViewModel.swift)）以每頁 200 筆迴圈讀完整個來源，再一次寫入 `visiblePhotos`。大型圖庫的首張縮圖要等全部頁面讀完，記憶體也隨圖庫大小成長。iPad 的 `LibraryBrowserSession` 已用 100 筆 × 3 頁的視窗。
- **要做**：
  1. 先量測：在合成 SQLite 索引（10,000 與 50,000 筆）上量 `runVisibleQuery` 首頁可見時間、完成時間與峰值記憶體。記錄現況數字。
  2. 修一個瓶頸，二選一並在報告說明理由：
     - A：首頁先發布，後續頁面背景追加（改動小，記憶體不變）。
     - B：改用與 iPad 相同的有界視窗（改動大，需處理全選、範圍選取、鍵盤導覽）。
  3. 保留既有行為：搜尋、排序、篩選切換時的 generation 取消；全選與 Shift 範圍選取涵蓋整個結果集；選取錨點。
  4. 新增回歸測試：首頁先可見、舊查詢不覆蓋新查詢、全選數量等於結果總數。
  5. 在 `LibraryPerformanceBudgetTests` 加入 50,000 筆的首頁門檻。
- **完成條件**：完整 `swift test` 0 失敗；修正前後的量測數字寫入 `docs/testing/reports/2026-12-xx-mac-large-library-query.md`；Mac Release 建置、簽章與隱私掃描 `PASS`。
- **Claude 後續**：以 computer-use 在 Mac Release 操作大型合成圖庫，確認捲動、搜尋、全選與範圍選取。

## 任務 3：XMP 預設互通能力報告（P1）

- **分支**：`codex/xmp-interop-matrix`
- **現況**：[XMPFeatureCapability.swift](../../../Sources/PresetCore/XMP/XMPFeatureCapability.swift) 已有欄位能力表，但使用者在匯入預設時看不到哪些欄位被近似、保留或忽略。
- **要做**：
  1. 以合成 XMP（只用 repo 內可公開的 fixture，不用私人檔）逐欄驗證四類：可來回、近似、僅保留、無效。測試結果應與能力表一致，不一致時修能力表或修程式，並在報告說明。
  2. 匯入預設後，Mac 與 iPad 顯示一則摘要：套用 N 欄、近似 N 欄、未支援 N 欄，可展開看欄位名。字串補齊八語，通過 `EightLanguageLocalizationGateTests`。
  3. 不改 Adobe renderer 開關，不宣稱影像與 Lightroom 一致。
- **完成條件**：完整 `swift test` 0 失敗；欄位矩陣寫入 `docs/testing/reports/2026-12-xx-xmp-interop-matrix.md`；Mac 與 iPad Release 建置、隱私掃描 `PASS`。
- **Claude 後續**：Mac Release 以 computer-use 匯入合成 XMP 檢查摘要；iPad 以模擬器檢查。

## 排程

| 順序 | 任務 | 寫入者 | 可並行 |
| --- | --- | --- | --- |
| 1 | 任務 1 漂移評估 | 無（唯讀） | 可與 2、3 並行 |
| 2 | 任務 2 Mac 圖庫查詢 | Codex | 與 3 檔案不重疊，可用不同 worktree 並行 |
| 3 | 任務 3 XMP 互通 | Codex | 同上 |

每個任務完成後，Claude 審查差異與測試證據，推分支、開 PR，並更新 `CURRENT.md` 的「進行中的分支」。

## 派工方式

- Claude 用 `codex exec -s workspace-write --add-dir <repo>/.git` 在 Codex 自己的 worktree 執行，提示檔放 `~/.codex/worktrees/<task>/prompt.md`，背景執行加 `< /dev/null`。
- 派工後檢查 `run.log` 確認 Codex 收到完整提示。
