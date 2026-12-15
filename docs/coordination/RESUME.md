# 中斷交接與恢復工作

適用於新會話、上下文壓縮、工具中斷、重啟、額度不足及經授權的換人。Claude 與 Codex 均從同一組專案文件開始。此流程由代理在工作節點執行，沒有背景程式，也不依賴舊聊天。

## 一句接續指令

```text
接續 LumaHarbor 方案 B。先依 AGENTS.md 與 docs/coordination/RESUME.md 唯讀核對
原任務、最近交接、Git 差異、dev-flow、有效授權及唯一下一步。保留未提交變更。
若仍待使用者確認，只回報現況。只有自己原已獲准且核對一致的任務才可繼續。
```

## 1. 找到正確現場

從專案根目錄查 `git worktree list --porcelain`，用交接記載的完整分支比對 `branch refs/heads/…`。進入對應工作樹，請勿在別人的目錄切換分支。若從舊工作目錄進入，`PROJECT-ENTRY.md` 只存在於儲存庫外的歷史入口。已在主專案內可直接使用 Git 查詢。

尚未整合時，新文件可能只在該工作樹。只開啟舊的 `main`、只讀 `git show HEAD:…` 或重新 clone 可能看不到未提交檔。原工作樹找不到時先找最近已提交的交接，再查有無未交付差異。不得推定工作已清空。

## 2. 唯讀核對

依[共用協定](SHARED_AGENT_READ_PROTOCOL.md)讀入口、[CURRENT](CURRENT.md)、[決策](DECISIONS.md)、[主計畫](../superpowers/plans/MASTER-PLAN.md)、[任務表](OPTIMIZATION-STATUS.md)和該列交接。先核對授權，後核對版本。以下輸出只供本機查驗，對外摘要使用相對路徑與分支名稱。

```sh
git rev-parse --show-toplevel
git branch --show-current
git rev-parse HEAD
git rev-parse origin/main
git --no-optional-locks status --short --branch --untracked-files=all
git --no-optional-locks diff --cached --name-status --no-renames
git --no-optional-locks diff --name-status --no-renames
git ls-files --others --exclude-standard
git ls-files --unmerged
git rev-list --left-right --count origin/main...HEAD
git log --oneline -8
~/.local/bin/dev-flow list
```

- 以 `git ls-remote origin refs/heads/main` 核對遠端。離線時標明未核實，僅整理既有證據，不從未確認的基準開新任務。若主線前進，先比較歷史及檔案，區分協調文件與產品差異。不得自動更新工作樹。
- 有指派時在指定工作樹用實際 ID 查 `~/.local/bin/dev-flow status ID` 與 `~/.local/bin/dev-flow brief ID`。核對目標、原作者、分支、base、HEAD、files、changed、revision、checks、reviews 及 state。已關閉的任務只查狀態與證據。
- `list` 為空僅表示本機沒有列出的開放任務。若交接要求有登記卻找不到、工作樹換了或工具不可用，保留現有成果，請 Claude 核對。單人文件工作依使用者授權與交接查驗，無須為了復原而補建假任務。
- 同名檔案仍可能變更。比對已核准路徑的 staged、unstaged、未追蹤內容與最近指紋。在任務工作樹檢查 `git diff --cached` 和 `git diff`，未追蹤檔另查。對不明、敏感或超出範圍的檔案，只記有差異，先查明歸屬。

## 3. 每次保存什麼

開始長步驟前、完成一個可驗證改動後、測試或審查結束、切換階段或暫停前，更新[交接模板](HANDOFF_TEMPLATE.md)的「接續紀錄」。在能保存時立即記錄，避免只在會話結束時處理。

1. 每個任務在開始時指定一份交接文件，建議 `docs/coordination/YYYY-MM-DD-任務ID-handoff.md`，由指定的協調文件寫入者維護。未獲共用文件寫入範圍的開發者只交回摘要。指揮把交接連結、狀態和唯一下一步同步至[任務表](OPTIMIZATION-STATUS.md)及 `CURRENT.md`。
2. 捕捉修改前後的實際 HEAD、base、檔案清單與狀態。登記中的任務用 `dev-flow status` 的 revision 綁定測試及審查。協調文件另行記錄，避免在受審差異中寫入自己的 revision。
3. 無登記的文件工作可在專案根目錄對明列的非敏感一般檔執行 `shasum -a 256 -- 檔案…`。記錄交接檔以外的 SHA-256，再列出交接檔本身。比對清單和檔案狀態，防止只看 HEAD 漏掉未提交變更。指紋只能比對內容，不能復原檔案。
4. 記錄最後確定完成的操作、正在進行的命令、出碼、測試數、證據、未驗項、阻塞原因與一個下一步。缺出碼標「結果不明」並重查，不得填 `PASS`。僅保存去識別的摘要。必要的原始輸出或測試資料保留在經授權的本機位置。
5. 保留原工作樹及未提交檔。若尚未獲准提交，明列「僅原工作樹可恢復」。正式移交寫入權前，依[共用 Git 流程](SHARED_GIT_WORKFLOW.md)完成經授權的交接提交，核對提交後版本。不得將未提交目錄的寫入權直接交給另一代理。

## 4. 恢復判斷

| 查到的狀態 | 下一步 |
| --- | --- |
| 等待使用者確認、`PENDING_APPROVAL` 或只授權審查 | 只回報差異和待決事項。不得執行下一張任務 |
| 同一寫入者、授權有效、原工作樹與版本一致 | 從最後已驗證步驟後繼續，先確認沒有重複執行中的命令。僅有測試待補時先補測 |
| 意外終止，沒有最後一次交接 | 從上次已知基準、Git 與本機派工重建。列出可證實與不明部分，先查命令是否已生效。不得盲目重跑遷移、安裝或寫入 |
| 額度不足 | 保留任務所有權，記 `PAUSED`、原因 `PAUSED_QUOTA` 和原階段。可用時重新核對。不得自動切帳號、轉派或授予權限 |
| 分支、權限、檔案或版本不符、出現衝突 | 記 `NEEDS_CONTEXT`，暫停受影響寫入。逐項釐清原作者和差異，禁止自動 stash、reset、還原、覆寫或清理 |
| 只有測試或審查證據 `STALE` | 舊證據留存但不沿用通過判定。釐清新 revision，按原範圍重驗、重審 |
| 已驗收或合併 | 核對受驗版本與最新差異。已完成事項不重做，未通過的實機項目繼續保留 |

**需要換寫入者時**，Claude 先確認原作者已停手、交接已保存且有改派授權。核對受影響檔案及已允許的交付方式。若使用 `dev-flow`，僅在原工作樹用原 ID 與真實原因辦理 `release`。新寫入者使用新 ID、最新基準和獨立分支，連回原任務並核對既有差異。未整合成果須經授權才可帶入，重作版本驗證與必要審查。`release` 不會搬移檔案或轉交證據。

## 5. 接續回報

先說明任務 ID 與目前狀態、已確認的分支及版本、有效授權、原作者與差異、最後完成的步驟、待補證據與唯一下一步。不要複製聊天、帳號、憑證、工具快取或內部狀態庫。沒有改派時保留原寫入者。
