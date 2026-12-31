# LumaHarbor Agent Rules

The product name is Rinascura since D-082. The GitHub repository is `unizalin/Rinascura` since D-083. Modules, targets, bundle identifiers and data folders keep the name LumaHarbor.

## Language

- All user-facing replies, progress updates, questions, and summaries use Traditional Chinese (`zh-TW`).
- Code, commands, paths, identifiers, and original error messages may remain in English with a Traditional Chinese explanation.

## Required startup reading

Before modifying this repository, every agent must read:

1. `docs/coordination/SHARED_AGENT_READ_PROTOCOL.md`
2. `docs/coordination/SHARED_GIT_WORKFLOW.md`
3. `docs/coordination/CURRENT.md`
4. `docs/coordination/DECISIONS.md`
5. The plan, spec, verification spec, and report linked under Canonical project artifacts below.

Confirm the current branch, HEAD, worktree, and dirty files against `CURRENT.md`. If they disagree, stop writing and resolve the source-of-truth mismatch first. A later coordination-only commit may legitimately follow the validated product SHA recorded in `CURRENT.md`; inspect that diff and continue only when it is limited to coordination documents.

## LH-OPT-B continuity

- On startup or resume, including after context compaction or a quota interruption, start read-only. Read the [master plan](docs/superpowers/plans/MASTER-PLAN.md), [task register](docs/coordination/OPTIMIZATION-STATUS.md) and the checkpoint it links to.
- Follow the [resume procedure](docs/coordination/RESUME.md). Match the task, authorization, writer, branch, base, HEAD, dirty files and evidence revision against Git and the actual assignment.
- Claude Code coordinates assignments and final acceptance under the [dispatch rules](docs/coordination/OPTIMIZATION-DISPATCH.md). Only the assigned writer may resume approved work. A task row, a request to continue, a quota reset or a change of account grants no additional authority.
- Check [prior evidence](docs/coordination/OPTIMIZATION-STATUS.md) before requesting manual verification. Record which behavior changed and why automation cannot close the gap. Keep all required reviews and release checks.
- Preserve prior decisions and unfinished gates. Add new ideas to the backlog. Obtain user approval for changes to goals, order or scope.

## Codex, Claude, and Gemini collaboration

- This file is the shared project-rule source for Codex, Claude, and Gemini.
- Claude imports this file through root `CLAUDE.md`; do not duplicate these rules there.
- Gemini enters through root `GEMINI.md`; it must defer to this file instead of defining another rule set.
- `origin/main` is the only integrated and current product baseline. Agent branches are task workspaces, not competing latest versions.
- Every editing task starts from the current `origin/main` in a separate branch and worktree. Use `codex/<task>`, `claude/<task>`, or `gemini/<task>` according to the active writer.
- Never reuse a stale worktree for a new task merely because its branch name looks newer. Verify its base and create a fresh task worktree when needed.
- When multiple agents edit the project, each uses a different Git branch and worktree.
- If a worktree is shared, only one agent may edit; the other is review-only.
- Do not overwrite, restore, or delete another agent's or the user's uncommitted changes.
- Before transferring ownership, update `docs/coordination/CURRENT.md`, use `docs/coordination/HANDOFF_TEMPLATE.md`, and commit the handoff state.

## Git and worktree safety

- Do not push, merge, rebase, delete branches, remove worktrees, or perform destructive cleanup without explicit user authorization.
- Do not update every historical branch to `main`. Preserve old branches as reviewable snapshots; start new work from a fresh task branch instead.
- Preserve unrelated dirty files and stage files by exact path.
- Use a separate commit for coordination-only changes when they need independent review.
- Never treat a branch as integrated only because its patch has a different SHA; inspect ancestry, equivalent behavior, tests, and remaining unique changes.

## Verification evidence

- Keep `PASS`, `FAIL`, `SKIPPED`, and `NOT RUN` distinct.
- Do not claim completion while a required automated or real-device gate remains `NOT RUN`.
- Record exact commands, exit codes, executed tests, skips, failures, branch, and validated commit.
- Prefer repository-relative links to committed reports and ignored evidence artifacts.

## Installed app synchronization

- Public releases use `MAJOR.MINOR.PATCH` as the product version. The internal build remains separate deployment metadata and never becomes the product name or release archive name.
- After an explicitly authorized product-version push to `origin/main`, build the macOS Release app from that exact pushed SHA and keep `/Applications/Rinascura.app` on the same version and build number. Replace an older installed copy through recoverable Trash handling, then verify bundle version, build number, code signature, and a launch smoke test.
- If a paired physical iPad is reachable over USB or Wi-Fi, build the signed iPad Release app from the same pushed SHA, install it over the existing app, verify the installed version and build number, and run a launch smoke test. Never commit signing identities, device identifiers, or provisioning details.
- Use `Scripts/install-release.sh mac` and `Scripts/install-release.sh ipad` for these steps. Use `Scripts/run-isolated-mac.sh` to open the Mac app for testing.
- If the Mac installation or physical iPad deployment cannot run, record it as `NOT RUN` or `BLOCKED` in `CURRENT.md` and the user-facing summary. Do not describe the device as updated merely because a generic build passed.
- Documentation-only or coordination-only pushes do not trigger app rebuild and deployment unless they also change the product version or build artifact.
- Installation and launch smoke tests do not replace feature-specific manual acceptance, Lightroom parity, performance, privacy, or other release gates.

## Privacy and local-only state

- Do not commit credentials, provisioning secrets, chat history, tool caches, internal state databases, or private fixture paths.
- Redact private user, mount, temporary, and fixture paths from reports and summaries.
- Treat Xcode-generated signing team and local package-formatting changes as local-only unless the user explicitly authorizes committing them.
- Keep Codex-specific settings in `.codex/`, Claude-specific settings in `.claude/`, and Gemini-specific settings in `.gemini/`; never merge credentials or internal state between them.

## Canonical project artifacts

- Shared agent read protocol: `docs/coordination/SHARED_AGENT_READ_PROTOCOL.md`
- Shared Git workflow: `docs/coordination/SHARED_GIT_WORKFLOW.md`
- Multi-source implementation plan: `docs/superpowers/plans/2026-08-26-ipad-multi-source-photo-library.md`
- Shared coordination design: `docs/superpowers/specs/2026-08-31-shared-agent-coordination-design.md`
- Shared coordination implementation plan: `docs/superpowers/plans/2026-08-31-shared-agent-coordination.md`
- Multi-source verification spec: `docs/testing/2026-08-29-ipad-multi-source-library-verification-spec.md`
- Multi-source acceptance report: `docs/testing/reports/2026-08-26-ipad-multi-source-library.md`
- iPad UI/UX state contract: `docs/superpowers/specs/2026-08-30-ipad-ui-ux-state-contract.md`
- Current coordination state: `docs/coordination/CURRENT.md`
- Cross-agent decisions: `docs/coordination/DECISIONS.md`
- Product direction and version roadmap (read before planning new features): `docs/superpowers/specs/2026-12-07-lightroom-replacement-roadmap.md`
- Handoff template: `docs/coordination/HANDOFF_TEMPLATE.md`
- Legacy Gemini reading protocol (compatibility reference): `docs/superpowers/specs/2026-09-10-gemini-project-spec-reading-protocol.md`

## Completion and handoff

- Run verification proportional to the change before reporting completion.
- Update `CURRENT.md` whenever the validated product baseline, ownership, dirty files, test evidence, blockers, or next action changes.
- A handoff must identify branch, full HEAD SHA, base, commits, changed files, tests, skipped or unrun gates, dirty files, concerns, and one bounded next action.
- Handoff records supplement Git commits, plans, specs, and reports; they do not replace them.
