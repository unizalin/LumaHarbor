# Agent Handoff Template

Copy the headings below into a handoff report and replace every instruction sentence with concrete evidence. Do not omit a section; write `None` only when the section genuinely has no entries.

## Status

State exactly one of: `DONE`, `DONE_WITH_CONCERNS`, `BLOCKED`, or `IN_PROGRESS`.

## 接續紀錄

使用[中斷接續流程](RESUME.md)保存以下欄位。保留歷次紀錄，最新一筆置頂。表內的任務狀態與上方的交付狀態分開。沒有指派時明記原因。

| 欄位 | 要保存的內容 |
| --- | --- |
| 任務 | 日期、計畫與任務 ID、原任務 ID、dev-flow ID、版本或分支識別 |
| 授權 | 已核准的目標、寫入範圍、禁止操作、是否允許移交及整合 |
| 責任 | 寫入者、交叉審查者、必要加審、Claude 驗收狀態。改派前確認原作者已停手 |
| 中斷 | 任務狀態、原階段、原因、最後確認完成的動作、仍在進行或結果不明的命令 |
| 現場 | 下方 Git state、Changes、Dirty files 的核對日期、revision 或指紋、是否僅原工作樹可恢復 |
| 證據 | 受驗版本、檢查與審查結果、尚缺的素材或裝置、過期需重做的項目 |
| 分工 | 架構決策與邊界、實際指派與技術判定、獨立審查者、使用者的核准或待決事項 |
| 驗收差異 | 每列一個行為。記證據 ID、出處、平台／build／revision、輸入與快取條件、原結論、程式與依賴差異、沿用理由、須補的最小檢查 |
| 人工操作 | 已回報結果、尚在等候的請求、是否已寫入或傳送、不能自動判定的原因。無新缺口就填「不用操作」 |
| 接續 | 指向下方唯一 Next action，註明允許操作、必要前提與停止條件 |

實際核對後才恢復原授權範圍。不得透過交接文件傳送登入資料、原始聊天、內部狀態或私人絕對路徑。

## Git state

- Record the writing agent and worktree owner.
- Record the source branch.
- Record the full HEAD commit SHA.
- Record the base branch and exact base SHA; new tasks should normally use the then-current `origin/main`.
- Record ahead and behind counts.
- State whether the branch has an upstream.
- State whether the branch/worktree is task-scoped, a preserved snapshot, or the integrated `main` baseline.
- State explicitly whether push, merge, or rebase occurred.

## Changes

- List every commit created during the task.
- List every modified, added, moved, or deleted file.
- Explain behavior changes without copying the entire diff.

## Verification

- List each command that actually ran.
- Record exit code, executed test count, skip count, and failure count when available.
- Record unavailable tests as `SKIPPED` or `NOT RUN`; never report them as `PASS`.
- Link to committed reports or repository-relative ignored evidence paths without exposing private absolute paths.

## Dirty files

- List each remaining dirty file.
- Identify its owner or origin.
- State whether the next agent may modify it.

## Concerns and blockers

- Describe each known correctness, durability, privacy, performance, or verification concern.
- State the exact condition required to clear each blocker.

## Next action

- Give the next agent one bounded objective.
- Name the files and verification gates in scope.
- Repeat prohibited operations, including push, merge, rebase, destructive cleanup, and modification of preserved dirty files when those restrictions still apply.

## Suggested skills

- Name only the skills that directly apply to the next bounded objective.
- Use `using-git-worktrees` before isolated implementation work.
- Use `test-driven-development` for product behavior changes.
- Use `verification-before-completion` before reporting completion.
- Use `handoff` whenever ownership changes again.
