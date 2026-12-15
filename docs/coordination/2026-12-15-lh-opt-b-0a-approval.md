# 方案 B｜Phase 0A 核准與整合交接

## Status

`IN_PROGRESS` · 2026-12-15 修訂送驗快照。使用者已確認文件。此快照本身不證明已整合，後續以主線祖先關係及最新交接為準。

## 接續紀錄

- `LH-OPT-B-0A-REVIEW` 接續 [LH-OPT-B-0A](2026-12-15-lh-opt-b-0a-handoff.md)。適用 [D-023](DECISIONS.md)，已取代舊交接的等待使用者確認。Claude Code 主持，Codex 單人更新文件，Gemini 唯讀交叉審查，Claude 最終驗收。送驗時 `dev-flow list` 為空，無跨代理寫入。
- 初審 Claude Code 判定 `NEEDS_REVISION`。已區分主持與執行、依本機設定補上 Sol 定義、說明歷史入口在儲存庫外、分開 B0 核准與後續提案。六項均已核准，B0-02 至 B0-04 仍受 B0-01 的前置條件限制。實機僅限已安裝版本。
- 審查時用當前提交的完整 SHA 交叉核對，後續以新交接或驗收紀錄保存判定，不把審查結果預填為通過。

## Git state

- 分支 `codex/lh-opt-b-0a`。基準 `1deed8ee4aec3f093b68a247f5d2fb20acfcd06f`。更新前 HEAD 為送審稿 `fab861e902a1c9237855d78985fd90d49994bc55`，當時無未提交變更。原交接內的指紋只適用於該版。
- 此刻尚未推送、合併或 rebase。用 `git log -1 --format=%H -- docs/coordination/2026-12-15-lh-opt-b-0a-approval.md` 找本次提交，核對驗收 SHA，再用 `git merge-base --is-ancestor <驗收SHA> origin/main` 確認主線收錄，並以 `git ls-remote origin refs/heads/main` 比對。若未收錄或證據不符，先查原審查結果，勿重複整合。

## Changes

原稿 11 檔見[歷史清單](2026-12-15-lh-opt-b-0a-handoff.md)。本次修訂列表如下。

- [CURRENT.md](CURRENT.md)、[DECISIONS.md](DECISIONS.md)、[OPTIMIZATION-STATUS.md](OPTIMIZATION-STATUS.md)
- [OPTIMIZATION-DISPATCH.md](OPTIMIZATION-DISPATCH.md)、[RESUME.md](RESUME.md)、[MASTER-PLAN.md](../superpowers/plans/MASTER-PLAN.md)
- 本交接檔 `docs/coordination/2026-12-15-lh-opt-b-0a-approval.md`

## Verification

原稿的 `git diff --check`、`git diff --cached --check`、10 份文件 SHA-256 核對、`swift test --filter ReleaseVersionContractTests.testAgentAndWorkflowDocsSeparateProductVersionFromInternalBuild` 均出碼 0，執行 1 項，0 失敗、0 跳過。修訂後重驗差異、路徑、隱私、連結及同一測試，依實際結果送審。完整產品與實機驗收 `NOT RUN`。沒有產品變更。

## Dirty files

送驗準備時只改動上述七份文件，均屬 Codex。提交後應為乾淨工作樹。交叉審查只讀，沒有寫入權移交。

## Concerns and blockers

若審查、驗收或遠端收錄缺證，維持待驗收。先核對 iPad 描述檔與可用性，保留歷史手動缺口，不重新簽章或安裝。

## Next action

Claude Code 核實修訂版驗收及主線收錄後，依[任務表](OPTIMIZATION-STATUS.md)先派 B0-01。只執行 Phase 0，彙整後交使用者確認。

## Suggested skills

使用 dev-orchestrator 及 verification-before-completion 核對權限和證據。
