# LumaHarbor 開發流程整理提案

日期 2026-12-03。供使用者審查，核准後才修改流程規則或清理工作範圍。

## 1. 分支與工作目錄盤點

唯讀快照以 `origin/main` 的 `230ce362c49961b86194b364690b35331a188d97` 為基準，包含 `git branch -a` 的 52 個項目及 `git worktree list` 的 36 個項目。活動日期取各 HEAD 的 Git 提交日期，未提交變更用 `git status --porcelain` 計數。以一般未追蹤檔案模式計數時，一個未追蹤目錄可只顯示一筆。忽略的產物另行保全。路徑依主 repo、共享專案、Codex 管理及暫存目錄列出，現場可用原命令取得實際位置。

先以 `git merge-base --is-ancestor` 判定祖先，再對照主線歷史的 Git tree、`git cherry`、差異路徑及已知整合提交。對有共同祖先的分支，以分岔後改動路徑與主線相比。對無共同祖先的分支，以該 HEAD 的全部路徑與主線相比。一致路徑數和補丁數只供定位，部分整合及重寫歷史仍須看對應成果。

本次發現的已知整合關係：

- PR #2 的 `7938aa4` 與主線 squash `8e64407` 完整樹相同。它涵蓋 `1de07dc`、`eae3012` 的歷史。PR #2 仍保留 [D-014](DECISIONS.md#d-014--pr-2-may-enter-main-as-a-bounded-alpha-exception) 的 Alpha gate 邊界。
- 多來源圖庫 `b998178` 與主線 merge `11dfb93` 的第二親代 `e98a5d7` 只差六份舊協作文件。專業編輯 `021f6f0` 和主線 `d759c11` 只差一份視覺規格。這兩組可驗證產品內容已吸收，舊歷史仍有追溯價值。
- 開源準備的遠端舊樹 `34e8c14` 可對到改寫後的 `01c17a5`，之後的發行腳本另有變更。同名本機分支 `5a80e96` 則是白平衡與 iPad 選擇性移植的來源，另有未提交變更，須分開保留。
- Lightroom 候選 `94caaeb` 的 fail-closed 基礎與主線 `c524f8c` 近似，程式差為一個尾端空行，另有驗測文件差異。[Gate 2 原報告](../testing/reports/2026-09-19-lightroom-neutral-raw-baseline-v1.md)記錄了未通過的比較與禁止啟用的界線。
- ChatGPT 分支在快照時是 `236d12f`，功能提交 `712dcdf`。兩者都還沒有進入主線。部分早期分支沒有共同祖先，主線已有相關功能只能用來定位重疊內容。

### 分支

| 分支／遠端追蹤指標 | HEAD | 最後提交 | 未提交變更 | 整合判定 | 建議與理由 |
| --- | --- | --- | --- | --- | --- |
| `antigravity/task6-durability-fixes` | `a905d5d` | 2026-08-25 | 乾淨 | 未確認整批整合，無共同祖先，與現行主線同內容 71/202 路徑 | 保留，尚未證明獨有差異都已吸收 |
| `archive/local-main-pre-sync-20260916` | `9d1d2d2` | 2026-09-07 | 無直接工作目錄 | 內容已整合，與主線歷史 `189bc6d` 的完整樹相同 | 保留，現有改寫前的來源快照 |
| `claude/app-icon-user-guide` | `049731e` | 2026-09-07 | 乾淨 | 未確認整批整合，無共同祖先，與現行主線同內容 220/395 路徑 | 保留，尚未證明獨有差異都已吸收 |
| `claude/awayphotoraweditor-parity-phase2-geometry` | `e8792a8` | 2026-09-06 | 乾淨 | 產品已整合，對照主線 `f9c9823` 後僅有文件差異 | 可封存，保留舊歷史及獨有文件 |
| `claude/codex-project-analysis-87c74b` | `f416fec` | 2026-10-11 | 0 筆已追蹤／1 筆未追蹤 | 已整合，祖先或同一提交 | 保留，工作目錄有本機變更或無法確認狀態 |
| `claude/ipad-adaptive-workspace` | `c25497b` | 2026-08-25 | 乾淨 | 內容已整合，與主線歷史 `cdfb46d` 的完整樹相同 | 可封存，主線已有相同內容，先保留查證入口 |
| `claude/ipad-beta-test-kit` | `1e53e97` | 2026-08-31 | 乾淨 | 部分整合，主線對應 `8bd9110`，MVP 驗收 runner 有實質差異 | 保留，待核對 runner（可先存工作目錄快照） |
| `claude/ipad-curve-inspector-polish` | `4cd43e5` | 2026-09-10 | 乾淨 | 產品已整合，有改寫歷史，仍有文件差異 | 可封存，保留舊歷史及獨有文件供追溯 |
| `claude/ipad-editor-vertical-path` | `f1f7e36` | 2026-08-25 | 乾淨 | 未確認整批整合，無共同祖先，與現行主線同內容 71/202 路徑 | 保留，尚未證明獨有差異都已吸收 |
| `claude/ipad-multi-source-library` | `7c37a48` | 2026-08-29 | 乾淨 | 未確認整批整合，無共同祖先，與現行主線同內容 74/213 路徑 | 保留，尚未證明獨有差異都已吸收 |
| `claude/ipad-photo-document-store` | `f495c93` | 2026-08-25 | 乾淨 | 內容已整合，與主線歷史 `0b348ae` 的完整樹相同 | 可封存，主線已有相同內容，先保留查證入口 |
| `claude/ipad-ui-polish-finish` | `5df93ae` | 2026-09-12 | 1 筆已追蹤／0 筆未追蹤 | 未確認整批整合，無共同祖先，與現行主線同內容 129/278 路徑 | 保留，工作目錄有本機變更或無法確認狀態 |
| `claude/ipad-vertical-slice-acceptance` | `1f3283c` | 2026-08-26 | 乾淨 | 未確認整批整合，無共同祖先，與現行主線同內容 71/206 路徑 | 保留，尚未證明獨有差異都已吸收 |
| `claude/preset-xmp-compatibility` | `a78752e` | 2026-08-24 | 乾淨 | 內容已整合，與主線歷史 `28d088b` 的完整樹相同 | 可封存，主線已有相同內容，先保留查證入口 |
| `claude/professional-editing-completion` | `021f6f0` | 2026-09-15 | 3 筆已追蹤／1 筆未追蹤 | 產品已整合，有改寫歷史，仍有文件差異 | 保留，工作目錄有本機變更或無法確認狀態 |
| `codex/awayphotoraweditor-parity-phase1` | `fb7109a` | 2026-09-02 | 乾淨 | 產品已整合，對照主線 `c949310` 後僅有文件差異 | 可封存，保留舊歷史及獨有文件 |
| `codex/brush-overlay-exit` | `470b481` | 2026-10-11 | 乾淨 | 未確認整批整合，1 筆分支提交、0 筆等價補丁；5/5 個改動的非文件路徑內容不同 | 保留，尚未證明獨有差異都已吸收 |
| `codex/brush-performance-acceptance-repair` | `eae3012` | 2026-10-07 | 乾淨 | 內容已整合，PR #2 候選祖先，最終樹在 `8e64407` | 可封存，主線已有相同內容，先保留查證入口 |
| `codex/chatgpt-photo-analysis` | `f416fec` | 2026-10-11 | 乾淨 | 已整合，祖先或同一提交 | 可封存，主線已有相同內容，先保留查證入口 |
| `codex/chatgpt-subscription-design` | `236d12f` | 2026-10-25 | 23 筆已追蹤／3 筆未追蹤 | 未確認整批整合，3 筆分支提交、0 筆等價補丁；28/28 個改動的非文件路徑內容不同 | 保留，候選尚未整合且工作目錄另有變更 |
| `codex/cross-platform-adjustments-design` | `dacdb5a` | 2026-08-25 | 無直接工作目錄 | 內容已整合，與主線歷史 `e42dd86` 的完整樹相同 | 可移除，無工作目錄且提交已由主線保留 |
| `codex/ipad-compact-inspector` | `f416fec` | 2026-10-11 | 26 筆已追蹤／0 筆未追蹤 | 已整合，祖先或同一提交 | 保留，工作目錄有本機變更或無法確認狀態 |
| `codex/ipad-multi-source-library-durability` | `b998178` | 2026-09-01 | 1 筆已追蹤／0 筆未追蹤 | 產品已整合，有改寫歷史，仍有舊工作文件差異 | 保留，工作目錄有本機變更或無法確認狀態 |
| `codex/ipad-multi-source-library-spec` | `150bc7d` | 2026-08-26 | 乾淨 | 內容已整合，與主線歷史 `f25af58` 的完整樹相同 | 可封存，主線已有相同內容，先保留查證入口 |
| `codex/ipad-ui-ux-state-feedback-polish` | `819ea8c` | 2026-09-02 | 無直接工作目錄 | 產品已整合，對照主線 `4c2c8b5` 後僅有文件差異 | 可封存，保留舊歷史及獨有文件 |
| `codex/lr-neutral-baseline-v1` | `94caaeb` | 2026-09-27 | 乾淨 | 部分整合，fail-closed 基礎可對到 `c524f8c`，Gate 2 差異仍在 | 保留，尚未證明獨有差異都已吸收 |
| `codex/lr-profile-application` | `8e15843` | 2026-09-18 | 30 筆已追蹤／5 筆未追蹤 | 未確認整批整合，7 筆分支提交、0 筆等價補丁；10/17 個改動的非文件路徑內容不同 | 保留，工作目錄有本機變更或無法確認狀態 |
| `codex/mac-inspector-typography` | `a1f6b6b` | 2026-09-16 | 乾淨 | 未確認整批整合，2 筆分支提交、0 筆等價補丁；15/15 個改動的非文件路徑內容不同 | 保留，尚未證明獨有差異都已吸收 |
| `codex/mainline-wb-brush-integration` | `1de07dc` | 2026-10-06 | 乾淨 | 內容已整合，PR #2 候選祖先，最終樹在 `8e64407` | 可封存，主線已有相同內容，先保留查證入口 |
| `codex/open-source-release-prep` | `5a80e96` | 2026-10-01 | 24 筆已追蹤／10 筆未追蹤 | 未確認整批整合，無共同祖先，與現行主線同內容 285/484 路徑 | 保留，工作目錄有本機變更或無法確認狀態 |
| `codex/preserve-main-kernel-fixes` | `c879cbf` | 2026-08-25 | 無直接工作目錄 | 內容已整合，與主線歷史 `01a9c1e` 的完整樹相同 | 可移除，無工作目錄且提交已由主線保留 |
| `codex/process-and-backlog` | `c6c1e3f` | 2026-12-03 | 乾淨 | 未確認整批整合，1 筆分支提交、0 筆等價補丁；0/0 個改動的非文件路徑內容不同 | 保留，本次文件工作分支 |
| `codex/release-device-sync-rule` | `e890d40` | 2026-09-28 | 無法讀取（已標記 prunable） | 已整合，祖先或同一提交 | 保留，工作目錄有本機變更或無法確認狀態 |
| `codex/semver-release-versioning` | `2905314` | 2026-09-28 | 無法讀取（已標記 prunable） | 已整合，祖先或同一提交 | 保留，工作目錄有本機變更或無法確認狀態 |
| `codex/shared-git-workflow` | `f694308` | 2026-09-16 | 乾淨 | 已整合，祖先或同一提交 | 可封存，主線已有相同內容，先保留查證入口 |
| `codex/task6-integration` | `c9f3c9b` | 2026-08-25 | 乾淨 | 內容已整合，與主線歷史 `bc9eb23` 的完整樹相同 | 可封存，主線已有相同內容，先保留查證入口 |
| `codex/task7-integration` | `114b1f6` | 2026-08-25 | 無直接工作目錄 | 內容已整合，與主線歷史 `cdfb46d` 的完整樹相同 | 可移除，無工作目錄且提交已由主線保留 |
| `codex/ui-input-legibility` | `5471838` | 2026-12-03 | 乾淨 | 已整合，祖先或同一提交 | 保留，對照已驗收的來源與本機交付 |
| `luna/brush-preview-performance-fix` | `7938aa4` | 2026-10-10 | 乾淨 | 內容已整合，與主線歷史 `8e64407` 的完整樹相同 | 可封存，主線已有相同內容，先保留查證入口 |
| `main` | `230ce36` | 2026-12-03 | 乾淨 | 已整合，祖先或同一提交 | 保留，主線或遠端預設指標 |
| `origin/HEAD → origin/main` | `230ce36` | 2026-12-03 | 無直接工作目錄 | 已整合，祖先或同一提交 | 保留，主線或遠端預設指標 |
| `origin/claude/ipad-adaptive-workspace` | `d372497` | 2026-08-25 | 無直接工作目錄 | 已整合，祖先或同一提交 | 可封存，主線已有相同內容，先保留查證入口 |
| `origin/claude/ipad-vertical-slice-acceptance` | `11a2651` | 2026-08-26 | 無直接工作目錄 | 未確認整批整合，14 筆分支提交、0 筆等價補丁；2/2 個改動的非文件路徑內容不同 | 保留，尚未證明獨有差異都已吸收 |
| `origin/claude/preset-xmp-compatibility` | `28d088b` | 2026-08-24 | 無直接工作目錄 | 已整合，祖先或同一提交 | 可封存，主線已有相同內容，先保留查證入口 |
| `origin/claude/professional-editing-completion` | `0eb827f` | 2026-09-13 | 無直接工作目錄 | 未確認整批整合，48 筆分支提交、0 筆等價補丁；113/203 個改動的非文件路徑內容不同 | 保留，尚未證明獨有差異都已吸收 |
| `origin/claude/professional-editing-completion-codex` | `fc356cb` | 2026-09-15 | 無直接工作目錄 | 產品已整合，有改寫歷史，仍有文件差異 | 可封存，保留舊歷史及獨有文件供追溯 |
| `origin/codex/lightroom-xmp-visual-parity-spec` | `ab2dc86` | 2026-09-16 | 無直接工作目錄 | 已整合，祖先或同一提交 | 可封存，主線已有相同內容，先保留查證入口 |
| `origin/codex/open-source-release-prep` | `34e8c14` | 2026-09-10 | 無直接工作目錄 | 部分整合，歷史來源已重寫，發行設定後續亦有變更 | 可封存，保留舊歷史及獨有文件供追溯 |
| `origin/codex/professional-editing-completion-latest` | `021f6f0` | 2026-09-15 | 無直接工作目錄 | 產品已整合，有改寫歷史，仍有文件差異 | 可封存，保留舊歷史及獨有文件供追溯 |
| `origin/codex/white-balance-ipad-fixes-20261001` | `5a80e96` | 2026-10-01 | 無直接工作目錄 | 未確認整批整合，無共同祖先，與現行主線同內容 285/484 路徑 | 保留，尚未證明獨有差異都已吸收 |
| `origin/luna/brush-preview-performance-fix` | `7938aa4` | 2026-10-10 | 無直接工作目錄 | 內容已整合，與主線歷史 `8e64407` 的完整樹相同 | 可封存，主線已有相同內容，先保留查證入口 |
| `origin/main` | `230ce36` | 2026-12-03 | 無直接工作目錄 | 已整合，祖先或同一提交 | 保留，主線或遠端預設指標 |

### 工作目錄

| 工作目錄 | 分支 | HEAD | 最後提交 | 未提交變更 | 整合判定 | 建議與理由 |
| --- | --- | --- | --- | --- | --- | --- |
| `主 repo` | `main` | `230ce36` | 2026-12-03 | 乾淨 | 已整合，祖先或同一提交 | 保留，主線或本次文件工作仍在使用 |
| `暫存目錄/lumaharbor-release-device-sync` | `codex/release-device-sync-rule` | `e890d40` | 2026-09-28 | 無法讀取（已標記 prunable） | 已整合，祖先或同一提交 | 可移除，目錄已無法讀取且提交已在主線，仍須先查快照與授權 |
| `暫存目錄/lumaharbor-semver-versioning` | `codex/semver-release-versioning` | `2905314` | 2026-09-28 | 無法讀取（已標記 prunable） | 已整合，祖先或同一提交 | 可移除，目錄已無法讀取且提交已在主線，仍須先查快照與授權 |
| `Codex 管理目錄/ui-input-legibility/LumaHarbor` | `codex/ui-input-legibility` | `5471838` | 2026-12-03 | 乾淨 | 已整合，祖先或同一提交 | 保留，仍存有 build 4 交付物與實機證據 |
| `共享專案目錄/.worktrees/claude-professional-editing-completion` | `claude/professional-editing-completion` | `021f6f0` | 2026-09-15 | 3 筆已追蹤／1 筆未追蹤 | 產品已整合，有改寫歷史，仍有文件差異 | 保留，先由擁有者辨識與保存本機變更 |
| `共享專案目錄/codex-ipad-multi-source-library-durability` | `codex/ipad-multi-source-library-durability` | `b998178` | 2026-09-01 | 1 筆已追蹤／0 筆未追蹤 | 產品已整合，有改寫歷史，仍有舊工作文件差異 | 保留，先由擁有者辨識與保存本機變更 |
| `共享專案目錄/codex-open-source-release-prep` | `codex/open-source-release-prep` | `5a80e96` | 2026-10-01 | 24 筆已追蹤／10 筆未追蹤 | 未確認整批整合，無共同祖先，與現行主線同內容 285/484 路徑 | 保留，先由擁有者辨識與保存本機變更 |
| `主 repo/.claude/worktrees/codex-project-analysis-87c74b` | `claude/codex-project-analysis-87c74b` | `f416fec` | 2026-10-11 | 0 筆已追蹤／1 筆未追蹤 | 已整合，祖先或同一提交 | 保留，先由擁有者辨識與保存本機變更 |
| `主 repo/.worktrees/antigravity-task6-durability-fixes` | `antigravity/task6-durability-fixes` | `a905d5d` | 2026-08-25 | 乾淨 | 未確認整批整合，無共同祖先，與現行主線同內容 71/202 路徑 | 可封存，保留 Git 分支與證據供後續按內容核對 |
| `主 repo/.worktrees/claude-app-icon-user-guide` | `claude/app-icon-user-guide` | `049731e` | 2026-09-07 | 乾淨 | 未確認整批整合，無共同祖先，與現行主線同內容 220/395 路徑 | 可封存，保留 Git 分支與證據供後續按內容核對 |
| `主 repo/.worktrees/claude-awayphotoraweditor-parity-phase2-geometry` | `claude/awayphotoraweditor-parity-phase2-geometry` | `e8792a8` | 2026-09-06 | 乾淨 | 產品已整合，對照主線 `f9c9823` 後僅有文件差異 | 可封存，保留舊歷史及獨有文件 |
| `主 repo/.worktrees/claude-ipad-adaptive-workspace` | `claude/ipad-adaptive-workspace` | `c25497b` | 2026-08-25 | 乾淨 | 內容已整合，與主線歷史 `cdfb46d` 的完整樹相同 | 可封存，舊工作已整合，先保全忽略目錄中的證據 |
| `主 repo/.worktrees/claude-ipad-beta-test-kit` | `claude/ipad-beta-test-kit` | `1e53e97` | 2026-08-31 | 乾淨 | 部分整合，主線對應 `8bd9110`，MVP 驗收 runner 有實質差異 | 保留，待核對 runner（可先存工作目錄快照） |
| `主 repo/.worktrees/claude-ipad-curve-inspector-polish` | `claude/ipad-curve-inspector-polish` | `4cd43e5` | 2026-09-10 | 乾淨 | 產品已整合，有改寫歷史，仍有文件差異 | 可封存，保留 Git 分支與證據供後續按內容核對 |
| `主 repo/.worktrees/claude-ipad-editor-vertical-path` | `claude/ipad-editor-vertical-path` | `f1f7e36` | 2026-08-25 | 乾淨 | 未確認整批整合，無共同祖先，與現行主線同內容 71/202 路徑 | 可封存，保留 Git 分支與證據供後續按內容核對 |
| `主 repo/.worktrees/claude-ipad-multi-source-library` | `claude/ipad-multi-source-library` | `7c37a48` | 2026-08-29 | 乾淨 | 未確認整批整合，無共同祖先，與現行主線同內容 74/213 路徑 | 可封存，保留 Git 分支與證據供後續按內容核對 |
| `主 repo/.worktrees/claude-ipad-photo-document-store` | `claude/ipad-photo-document-store` | `f495c93` | 2026-08-25 | 乾淨 | 內容已整合，與主線歷史 `0b348ae` 的完整樹相同 | 可封存，舊工作已整合，先保全忽略目錄中的證據 |
| `主 repo/.worktrees/claude-ipad-ui-polish-finish` | `claude/ipad-ui-polish-finish` | `5df93ae` | 2026-09-12 | 1 筆已追蹤／0 筆未追蹤 | 未確認整批整合，無共同祖先，與現行主線同內容 129/278 路徑 | 保留，先由擁有者辨識與保存本機變更 |
| `主 repo/.worktrees/claude-ipad-vertical-slice-acceptance` | `claude/ipad-vertical-slice-acceptance` | `1f3283c` | 2026-08-26 | 乾淨 | 未確認整批整合，無共同祖先，與現行主線同內容 71/206 路徑 | 可封存，保留 Git 分支與證據供後續按內容核對 |
| `主 repo/.worktrees/claude-preset-xmp` | `claude/preset-xmp-compatibility` | `a78752e` | 2026-08-24 | 乾淨 | 內容已整合，與主線歷史 `28d088b` 的完整樹相同 | 可封存，舊工作已整合，先保全忽略目錄中的證據 |
| `主 repo/.worktrees/codex-awayphotoraweditor-parity-phase1` | `detached` | `5bbeb06` | 2026-09-02 | 乾淨 | 未確認整批整合，無共同祖先，與現行主線同內容 136/289 路徑 | 可封存，保留 Git 分支與證據供後續按內容核對 |
| `主 repo/.worktrees/codex-awayphotoraweditor-parity-phase1-from-documents` | `codex/awayphotoraweditor-parity-phase1` | `fb7109a` | 2026-09-02 | 乾淨 | 產品已整合，對照主線 `c949310` 後僅有文件差異 | 可封存，保留舊歷史及獨有文件 |
| `主 repo/.worktrees/codex-brush-overlay-exit` | `codex/brush-overlay-exit` | `470b481` | 2026-10-11 | 乾淨 | 未確認整批整合，1 筆分支提交、0 筆等價補丁；5/5 個改動的非文件路徑內容不同 | 可封存，保留 Git 分支與證據供後續按內容核對 |
| `主 repo/.worktrees/codex-brush-performance-acceptance-repair` | `codex/brush-performance-acceptance-repair` | `eae3012` | 2026-10-07 | 乾淨 | 內容已整合，PR #2 候選祖先，最終樹在 `8e64407` | 可封存，舊工作已整合，先保全忽略目錄中的證據 |
| `主 repo/.worktrees/codex-chatgpt-photo-analysis` | `codex/chatgpt-photo-analysis` | `f416fec` | 2026-10-11 | 乾淨 | 已整合，祖先或同一提交 | 可封存，舊工作已整合，先保全忽略目錄中的證據 |
| `主 repo/.worktrees/codex-chatgpt-subscription-design` | `codex/chatgpt-subscription-design` | `236d12f` | 2026-10-25 | 23 筆已追蹤／3 筆未追蹤 | 未確認整批整合，3 筆分支提交、0 筆等價補丁；28/28 個改動的非文件路徑內容不同 | 保留，先由擁有者辨識與保存本機變更 |
| `主 repo/.worktrees/codex-cross-platform-adjustments` | `codex/task6-integration` | `c9f3c9b` | 2026-08-25 | 乾淨 | 內容已整合，與主線歷史 `bc9eb23` 的完整樹相同 | 可封存，舊工作已整合，先保全忽略目錄中的證據 |
| `主 repo/.worktrees/codex-ipad-compact-inspector` | `codex/ipad-compact-inspector` | `f416fec` | 2026-10-11 | 26 筆已追蹤／0 筆未追蹤 | 已整合，祖先或同一提交 | 保留，先由擁有者辨識與保存本機變更 |
| `主 repo/.worktrees/codex-ipad-multi-source-library-spec` | `codex/ipad-multi-source-library-spec` | `150bc7d` | 2026-08-26 | 乾淨 | 內容已整合，與主線歷史 `f25af58` 的完整樹相同 | 可封存，舊工作已整合，先保全忽略目錄中的證據 |
| `主 repo/.worktrees/codex-lr-neutral-baseline-v1` | `codex/lr-neutral-baseline-v1` | `94caaeb` | 2026-09-27 | 乾淨 | 部分整合，fail-closed 基礎可對到 `c524f8c`，Gate 2 差異仍在 | 可封存，保留 Git 分支與證據供後續按內容核對 |
| `主 repo/.worktrees/codex-lr-profile-application` | `codex/lr-profile-application` | `8e15843` | 2026-09-18 | 30 筆已追蹤／5 筆未追蹤 | 未確認整批整合，7 筆分支提交、0 筆等價補丁；10/17 個改動的非文件路徑內容不同 | 保留，先由擁有者辨識與保存本機變更 |
| `主 repo/.worktrees/codex-mac-inspector-typography` | `codex/mac-inspector-typography` | `a1f6b6b` | 2026-09-16 | 乾淨 | 未確認整批整合，2 筆分支提交、0 筆等價補丁；15/15 個改動的非文件路徑內容不同 | 可封存，保留 Git 分支與證據供後續按內容核對 |
| `主 repo/.worktrees/codex-mainline-wb-brush-integration` | `codex/mainline-wb-brush-integration` | `1de07dc` | 2026-10-06 | 乾淨 | 內容已整合，PR #2 候選祖先，最終樹在 `8e64407` | 可封存，舊工作已整合，先保全忽略目錄中的證據 |
| `主 repo/.worktrees/codex-process-and-backlog` | `codex/process-and-backlog` | `c6c1e3f` | 2026-12-03 | 乾淨 | 未確認整批整合，1 筆分支提交、0 筆等價補丁；0/0 個改動的非文件路徑內容不同 | 保留，主線或本次文件工作仍在使用 |
| `主 repo/.worktrees/codex-shared-git-workflow` | `codex/shared-git-workflow` | `f694308` | 2026-09-16 | 乾淨 | 已整合，祖先或同一提交 | 可封存，舊工作已整合，先保全忽略目錄中的證據 |
| `主 repo/.worktrees/luna-brush-preview-performance-fix` | `luna/brush-preview-performance-fix` | `7938aa4` | 2026-10-10 | 乾淨 | 內容已整合，與主線歷史 `8e64407` 的完整樹相同 | 可封存，舊工作已整合，先保全忽略目錄中的證據 |

有變更或讀取失敗的項目交由擁有者先處理。暫存 worktree 的 `prunable` 只是 Git 標記。所有「可封存」及「可移除」都需要另外授權，先核對分支、提交、未提交內容與忽略的實機證據。遠端追蹤列是本機看到的指標。此提案未移動任何既有指標，也未刪除工作目錄。

## 2. Alpha 驗收分級

| 時機 | 當次要做的檢查 | 可排入正式發行驗收的項目 |
| --- | --- | --- |
| 每次修改 | 文件核對差異、連結與隱私。產品改動重現受影響的案例、跑相關測試，整批準備送審時跑完整 `swift test`。保存、schema、匯出覆寫、授權、取消、像素與效能等風險，在修改當次跑相關安全與回歸 gate。 | 和改動無直接關係的裝置、語言、字級及舊功能組合。 |
| 併入 `main` 前 | 固定候選 SHA、確認受影響的測試、完成跨平台 build、差異與隱私掃描、Mac／iPad 主要流程 smoke、獨立唯讀審查。只改一端時，另一端的共用編譯和契約仍按影響範圍確認。版本推送後的精確 SHA 建置、裝置安裝、版本及啟動依現行規則執行。 | 與整合無直接關係的長時效能、完整無障礙輸入矩陣及裝置排列。當次功能主張若包含該路徑，安排當次驗收。 |
| 正式發行前 | 固定正式候選。安排實機、VoiceOver、實體鍵盤與 Pencil、相關灰卡與色差、代表性大型圖庫／效能、跨裝置及發布簽署。依實際證據列 `PASS`、`FAIL`、`SKIPPED`、`NOT RUN` 或 `BLOCKED`。 | 與發行承諾無關的實驗功能留在候選分支或維持關閉。 |

建議延後的是既有完整人工矩陣，以及和改動無關的回歸重測。高風險 gate、使用者明訂的驗收及正式裝置同步依現行規則執行。若某次 Alpha 要帶著未通過的 gate 進主線，須事前記錄精確 SHA、風險和追蹤項並取得明確授權。[共用 Git 流程](SHARED_GIT_WORKFLOW.md) · [D-014](DECISIONS.md#d-014--pr-2-may-enter-main-as-a-bounded-alpha-exception)

## 3. 併入主線的方式

建議產品批次採 GitHub PR 並由另一位代理對指定 base／head 做唯讀審查。作者在原工作目錄修補，審查者核對差異及原始驗收證據，將會阻塞整合的問題和待補測寫清楚。產品範圍變動後再複核。依線性歷史採適合該批次的合併方式。若採 squash 或 rebase 導致 SHA 改變，先核對合併後的產品差異，再依正式部署流程從合併後的 SHA 建置。

純文件可採小型 PR 或在使用者明確授權後快轉。審查及驗收各有證據，建立 PR、推送與合併仍由使用者決定。

## 4. 文件寫入規則

| 文件 | 收錄內容 | 建議上限 |
| --- | --- | --- |
| `CURRENT.md` | 正式基準、版本、活躍分支、尚未通過 gate 的報告連結、一個下一步。 | 150 行。超過就把驗收細節移入對應報告。 |
| `docs/testing/reports/` | 範圍、版本與 SHA、設備及情境、命令與 exit code、執行／跳過／失敗數、證據連結與待補 gate。 | 每個報告 300 行。較長的案例矩陣以獨立報告或 evidence 檔連結。 |
| `DECISIONS.md` | 已核准且影響後續的決定、理由、適用範圍與替代決定連結。 | 每筆 25 行；索引到 300 行時提議依期分卷，維持編號及既有歷史。 |

流程修改後再更新 `AGENTS.md`、`SHARED_GIT_WORKFLOW.md` 及對應決定。這份提案先審查，不改現行規則。
