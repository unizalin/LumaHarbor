# Cross-Agent Decisions

This file is append-only. When a decision is replaced, retain the original entry and add a link to the replacing decision.

## D-001 — Git-backed Markdown is the shared coordination source

- Date: 2026-08-31
- Decision: Project rules, current validated state, durable decisions, and handoff requirements live in committed Markdown.
- Reason: Both Codex and Claude can read the same versioned content without sharing internal tool state.
- Impact: Chat summaries and temporary files may assist a session but are not authoritative project state.

## D-002 — Agents edit through separate worktrees

- Date: 2026-08-31
- Decision: Codex and Claude use separate branches and worktrees whenever either agent edits files.
- Reason: Concurrent writes in one worktree can overwrite uncommitted user or agent changes.
- Impact: If a worktree is shared, one agent is the sole writer and the other is review-only.

## D-003 — `CURRENT.md` records the last validated baseline

- Date: 2026-08-31
- Decision: `CURRENT.md` records the full SHA of the latest fully validated product/evidence commit, not the SHA of the commit containing `CURRENT.md` itself.
- Reason: A file cannot contain its own final Git commit SHA without creating recursive self-reference.
- Impact: Coordination-only commits after the recorded baseline must be inspected before product editing begins.

## D-004 — Evidence states remain distinct

- Date: 2026-08-31
- Decision: `PASS`, `FAIL`, `SKIPPED`, and `NOT RUN` are recorded as separate states.
- Reason: Unavailable fixtures or hardware do not prove product behavior.
- Impact: Final sign-off remains blocked while any required real-device gate is `NOT RUN`.

## D-005 — Local settings and sensitive data stay outside coordination commits

- Date: 2026-08-31
- Decision: Credentials, chat state, private fixture paths, private absolute paths, tool caches, and local Xcode signing changes are not committed as shared coordination data.
- Reason: The agents need shared project facts, not shared identity or machine-private state.
- Impact: Handoffs use repository-relative paths and redact private filesystem details.

## D-006 — Sidecar schema v3 ships without `snapshots`

- Date: 2026-09-10
- Decision: `PhotoSidecar.currentSchemaVersion = 3` adds `curation` only. The approved professional editing completion spec's §6.1 bundles `curation` and `snapshots` into one version bump; `docs/superpowers/plans/2026-09-10-curation-sidecar-v3-and-migration.md` implements P1 only (curation) and defers `EditSnapshot`/`snapshots` to P6, where it will ship as its own schema version.
- Reason: The task authorizing that plan explicitly excludes P2 and later phases, including P6 (Snapshot). Defining `EditSnapshot` now, only to satisfy a version-number bundling in the spec text, would be scope creep with no test coverage or consumer.
- Impact: A future P6 plan bumps `PhotoSidecar.currentSchemaVersion` again (to 4) when it adds `snapshots`; that plan must re-verify v1/v2/v3 sidecars all still decode.

## D-007 — P4 manual/profile lens correction runs after decoder-baked white balance, not literally before it

- Date: 2026-09-11
- Decision: The professional editing completion design spec's §8 canonical render order lists "Lens correction" as step 2, before "White balance, exposure" (step 3). `CoreImageRawDecoder` already bakes white balance into `CIRAWFilter`'s demosaic (`filter.neutralTemperature`/`neutralTint`, set before `outputImage` is read) — there is no post-decode hook that runs before that baking. Automatic mode (`CIRAWFilter.isLensCorrectionSupported`/`isLensCorrectionEnabled`) genuinely runs at decode time, before/alongside white balance, matching the spec exactly. Manual and bundled-profile mode correction (geometric distortion, vignetting, TCA), which cannot use `CIRAWFilter`'s internal correction, instead runs as the first stage of `AdjustmentPipeline.apply`, immediately after the decoder's already-white-balanced output.
- Reason: White balance is a uniform per-channel gain applied during demosaic; it is not achievable to defer it until after a post-decode filter without re-implementing demosaicing. A uniform gain commutes with geometric warps and per-channel radial scaling to first order, so the visual difference between the spec's idealized ordering and this implementation is negligible. Re-deriving RAW decoding to expose a pre-white-balance geometry hook is out of scope for P4 and would risk the decoder's own correctness guarantees.
- Impact: P4's spec and its golden-pixel render tests document this explicitly rather than silently matching the letter of §8. Any future phase that revisits RAW decoding architecture should re-check whether a true pre-white-balance hook becomes available and, if so, migrate manual/profile lens correction to it as a non-breaking render-order change (with a new golden-image regression test per §8's own rule that any order change is a compatibility change).

## D-008 — Codex, Claude, and Gemini use one shared read protocol

- Date: 2026-09-12
- Decision: `docs/coordination/SHARED_AGENT_READ_PROTOCOL.md` is the single cross-agent protocol for startup reading order, source precedence, evidence labels, privacy scanning, Git safety, and handoff output. `AGENTS.md` remains the stable project-rule entrypoint; `CLAUDE.md` imports it; `GEMINI.md` is an entrypoint that does not define a second rule set.
- Reason: Separate agent-specific instructions caused inconsistent baselines, duplicated reading protocols, and a risk that an agent would treat a stale handoff or partial spec as the current product state.
- Impact: Every agent must begin with the same Git/status snapshot and shared documents. The former Gemini protocol remains only as a compatibility reference. Any future change to the shared workflow must update the shared protocol and this append-only decision log together.

## D-009 — `origin/main` is the sole integrated baseline; agent branches are task-scoped

- Date: 2026-09-16
- Decision: Codex、Claude 與 Gemini 的新工作都從當時最新的 `origin/main` 建立獨立短期 branch/worktree，分別使用 `codex/<task>`、`claude/<task>`、`gemini/<task>`。不再以 `*-latest`、`*-current` 或任何長期代理分支表示最新版，也不把所有歷史 branch 強制移動到 `main`。
- Reason: 多個長期代理分支與舊 worktree 會讓 branch 名稱看起來像不同最新版，且歷史重寫後 SHA 無法只靠名稱或日期判斷。單一整合基準加上 task-scoped worktree 能保留差異、避免覆蓋 dirty files，並讓三個代理使用同一個起點。
- Impact: `origin/main` 是唯一正式版本；舊 branch/worktree 只作為 snapshot 或未整合工作保留。開始新任務前必須遵循 `docs/coordination/SHARED_GIT_WORKFLOW.md`；更新、整合或清理既有 branch/worktree 仍需先保全獨有內容並取得使用者明確授權。

## D-010 — iPhone joins the universal iOS app through a dedicated mobile shell

- Date: 2026-09-17
- Decision: iPhone 與 iPad 使用同一個 Universal iOS App、服務與資料層。iPhone 首版採行動編輯器範圍，以全螢幕畫布和單一工具工作區呈現共享 Inspector 內容；不建立第三份調整實作，也不把 iPad 可移動浮動面板縮到手機。既有 Local Adjustments 在 iPhone 必須渲染並保存，但首版僅顯示唯讀摘要。
- Reason: 共用核心已能承載手機，但現有 iPad Inspector 尚有 standalone／inlined 雙份來源。先整併來源並共享 Inspector composition，可避免三平台在欄位、狀態與調整行為上漂移；手機另用符合有限畫面與單手觸控的殼層，才能保留照片作為主要內容。
- Impact: 實作依 `docs/superpowers/specs/2026-09-17-cross-device-workspace-and-iphone-editor-design.md` 分成獨立 Phase。Phase 0 必須先完成 iPad 來源整併；後續才可啟用 phone device family。Mac、iPad、iPhone 共用 catalog、editing state 與資料契約，但可使用不同平台容器與密度。

## D-011 — Public releases use semantic versions

- Date: 2026-09-28
- Decision: Public releases use `MAJOR.MINOR.PATCH` as the product version. The current public version is `0.1.0`; internal build `3` remains separate deployment metadata for Mac and iPad.
- Reason: Product names and public archive names must remain stable and understandable, while Apple deployment metadata still needs a synchronized, positive build number.
- Impact: Public artifacts use only the product version. Technical evidence records product version, internal build, and tested commit separately. Repeated distribution requires a patch bump rather than reusing the same public version with a different build.

## D-012 — Mainline integration adopts Sidecar v5 for brush-mask coexistence

- Date: 2026-10-05
- Decision: The mainline integration target raises `PhotoSidecar.currentSchemaVersion` to v5. It reads v1–v5, preserves unknown data, rejects v6+ without overwrite, and writes v5 at the shared effective-save boundary. The v5 contract includes `adjustments.brushMasks` while retaining curation and snapshots.
- Reason: Mainline already carries the v4 snapshot contract; the integration must add brush-mask data without reverting to the source experiment's v3 or discarding mainline fields.
- Impact: Curation migration and snapshot deletion paths must be rechecked against v5. Existing v3 decision D-006 remains historical and is not rewritten; no source signing or private fixture state enters the target.

## D-013 — Legacy local brush and new brush masks coexist independently

- Date: 2026-10-05
- Decision: Existing `LocalAdjustmentKind.brush` / `LocalAdjustmentGeometry.brushStrokes` remain unchanged. New ordered `PhotoAdjustments.brushMasks` use their own model, coordinate mapping, render stage, preview/export wiring, and persistence; both may be present and render once each.
- Reason: The two brush systems have different data contracts and compatibility histories. Reinterpreting or automatically converting the legacy local brush would risk data loss and alter established rendering semantics.
- Impact: Integration tests must cover side-by-side persistence, rendering, undo/snapshot behavior, and removal of one system without mutating the other. No automatic legacy conversion or XMP mapping is introduced.

## D-014 — PR #2 may enter main as a bounded Alpha exception

- Date: 2026-10-10
- Decision: The user explicitly accepts `DONE_WITH_CONCERNS` for PR #2 and authorizes the validated white-balance／ordered-brush／performance candidate to enter `main` as an Alpha exception. The exact validated product candidate is `5530e91f8f7cae86b6d6633cfd38f13d72bc896b`; the reviewed pre-decision PR head is `f6954887b593b774ae7df1049ba99ee4dd2e7e8e`. This decision and any later coordination-only commit do not change the validated product tree.
- Reason: Required automated rendering, performance, parity, cancellation, memory, persistence, Release regression, Mac foreground and 30-gesture PERF-UI gates pass with no known unresolved data, pixel, or cancellation regression. Physical iPad／Pencil／keyboard／hands-on VoiceOver, qualified gray-card verification, controlled eyedropper directions, precise Simulator storage／zoom proof, and mid-gesture human race cases remain unavailable or only partially executed.
- Impact: PR #2 may be marked Ready and squash-merged while retaining `DONE_WITH_CONCERNS`; the remaining `PARTIAL`／`NOT RUN` items stay mandatory follow-up work and are not converted to PASS or waived for future versions. The branch and worktree remain preserved after integration. The pushed `main` SHA must be used for the required Mac Release rebuild／installation check, while unavailable physical-device deployment remains `NOT RUN` or `BLOCKED`.

## D-015 — iPad 筆刷以 fit、2×、4× 驗證畫布落點

- Date: 2026-12-09
- Decision: 使用者選擇精確縮放決策的選項 A。畫布縮放驗收矩陣移除 0.75×，採用 fit（1×）、2×、4×。UI 測試只透過 Debug 建置的啟動參數設定精確倍率。
- Reason: `PadCanvasViewport` 將倍率限制在 fit 至 5×，產品無法縮小到 0.75×。
- Impact: 更新筆刷驗收與主線整合規格的倍率矩陣。Release 行為與使用者介面維持原樣。

## D-016 — iPad 不實作 Files 直接交件，改以 App 內取檔驗收

- Date: 2026-12-09
- Decision: 使用者選擇 Files 交件決策的選項 B。0.2.0 不宣告 RAW／DNG 文件類型，也不處理 `onOpenURL`。`UI-SIM-01` 的「Files 開啟」改為經「開啟 RAW…」（App 複本）或「加入來源」（原位）從 Files 取檔。
- Reason: 0.2.0 是自用穩定版，實際流程從圖庫來源與「開啟 RAW…」進入，這兩條路徑已在實體 iPad 驗證。直接交件是新功能，會帶來重複匯入、冷啟動交件與失敗提示等新邊界。
- Impact: 更新筆刷驗收修正規格的 `UI-SIM-01`。Files「打開方式」直接交件列為正式發行前的功能待辦，屆時以決策提案的選項 A 另案規劃。產品程式不變。

## D-017 — LumaHarbor targets a personal Lightroom replacement

- Date: 2026-12-07（2026-12-09 記入 main；原草稿編號 D-015 已被 iPad 筆刷決策使用）
- Decision: LumaHarbor 以取代使用者日常的 Lightroom Classic 流程為目標，不用訂閱。優先順序依使用者最常用的五項功能：基本調整、漸變濾鏡、AI 天空、降噪、批次同步。0.3.0 的漸變濾鏡、遮罩組合、局部顏色與選擇性批次同步已併入 main（PR #10–#16）。下一步為 0.3.x 的 AI 天空，再來是 0.4.0 的 AI 降噪。Mac 與 iPad 編輯自動同步、生成式功能、Lightroom 的 AI 助手目前為非目標。
- Reason: 使用者要 Lightroom 常用的功能、快速的 AI（Luminar 的 AI 好用但太慢）、比 Photomator 好用的圖庫，且不用訂閱。五項功能是不再需要 Lightroom 的最低門檻。
- Impact: 規劃新功能前先讀 [路線圖](../superpowers/specs/2026-12-07-lightroom-replacement-roadmap.md)。實作只用公開技術、Apple Vision／Core ML／Core Image／Metal，以及寬鬆授權的程式與模型。不逆向閉源軟體，不使用非官方散布的版本。GPL 程式只參考概念。每個模型都要核對程式碼與權重的授權，每個 AI 功能都要有可在實機量測的速度上限。

## D-018 — 2026-12-10 決策批次：版本號、AI 天空、遮罩不透明度與色標

- Date: 2026-12-10
- Decision: 使用者依 [下一步機會分析](../superpowers/plans/2026-12-10-next-opportunities.md) 第 4.2 節選定：
  1. App 版本號由 0.1.1 改為 0.3.0，依 D-011 重建並安裝 Mac 與 iPad。
  2. AI 天空先用 Apple DETR 做離線對照，在 M1 iPad 與 Mac 實測速度與品質後，再決定是否自訓 U²-NetP。
  3. 天空粗遮罩存入 App 快取，編輯只記參數；快取消失時重算，sidecar 不存遮罩影像。
  4. 未偵測到天空或模型信心不足時，建立空遮罩並提示使用者，可改用筆刷補畫。
  5. 天空邊緣細化在預覽與匯出都做，以同一份粗遮罩與參數重建，兩者結果一致。
  6. 修正單一遮罩不透明度平方（50% 只混約 25%）。新編輯使用線性不透明度；既有編輯以文件版本號沿用舊算法，外觀不變。
  7. 挑片色標（紅、黃、綠、藍、紫）寫入 XMP sidecar，可與 Lightroom 互通。
  8. 放射狀雙色漸層延後。
- Reason: 解除下一批任務（版本號落地、AI 天空 spike、`.sky` 資料模型、挑片流程）的前置決定。
- Impact: AI 速度上限仍採暫定值（Mac 0.5 s、iPad 1 s）作為 spike 的量測門檻，以實測結果定案。修正不透明度時需新增文件版本號與舊編輯外觀不變的回歸測試，`.sky` 單一元件遮罩也套用新規則。

## D-019 — Clean-room reading of public Sony MakerNote tags complies with D-017

- Date: 2026-12-11
- Decision: 使用者確認，依 [對焦點調查](../reference/2026-12-11-focus-point-survey.md) 第 2.1 節的 clean-room 規則讀取 Sony ARW 的明文 MakerNote 標籤，符合 D-017 的「不逆向閉源軟體」與 GPL 限制。規則為：只使用公開文件中的標籤編號與資料格式（例如 `FocusLocation` `0x2027`、`FocusFrameSize` `0x2037`）；不反組譯任何軟體；不閱讀、不複製 ExifTool 的原始碼、對照表與文件說明文字；不解密 Sony 加密子表（`0x9050`、`0x94xx`、`0x2010`）。
- Reason: 標籤編號與格式屬互通所需的事實資料。對焦點顯示能直接幫助大量挑片，而 Apple Image I/O 與 `CIRAWFilter` 不提供 Sony 的對焦資料。
- Impact: 對焦點功能可依調查報告實作自有的 TIFF／MakerNote 讀取器。之後新增其他相機廠或其他標籤時，沿用同一組 clean-room 規則；超出規則的做法需另立決策。

## D-020 — ChatGPT 照片分析候選結案，移出路線

- Date: 2026-12-11
- Decision: 使用者決定結案 ChatGPT 照片分析候選（`codex/chatgpt-subscription-design`，`236d12f`），不再續驗，也不列入任何版本路線。`origin/main` 的 `Sources`、`Apps`、`Tests` 與 `Package.swift` 都沒有這個候選的程式碼，不需要搬移。本機分支保留為歷史快照，沒有遠端分支；刪除需使用者另行明確同意。
- Reason: 候選依賴 ChatGPT 訂閱與雲端上傳，與路線圖的「不用訂閱、完全本機」定位衝突。[漂移評估](../testing/reports/2026-12-09-chatgpt-candidate-drift.md) 也已建議凍結。使用者要先完成已排定的工作。
- Impact: `CURRENT.md` 中「ChatGPT 候選的真實登入與方案……」這列 `BLOCKED` gate 不再追蹤，於下次更新 `CURRENT.md` 時移除或標為已結案。之後若要重新評估雲端 AI 功能，需另立決策。

## D-021 — W3-2 AI 天空 B：背景偵測、速度上限與模型來源

- Date: 2026-12-13（2026-12-14 寫入）
- Decision: 使用者對 W3-2 AI 天空 B 做出以下決定：
  - 天空偵測在背景執行，不得讓編輯器卡頓。拖動滑桿、縮放與平移維持流暢，遮罩完成後淡入。
  - 速度上限從已解碼預覽算到粗遮罩：Mac ≤ 0.5 s、iPad ≤ 1 s。RAW 解碼不計入。首次模型編譯在背景完成。
  - 驗收以 W1-6 方法量測偵測進行中與閒置時的拖動幀間隔並比較。
  - 不自行訓練 U²-NetP；改用能輸出天空機率的 DETR 版本（依 [W1-1 spike](../testing/reports/2026-12-11-ai-sky-spike.md) 建議）。
  - W3-2 在 W3-3（`EditorSession` 拆檔）合併後開工，因為兩者都改 `EditorSession`。
- Reason: 使用者優先要求編輯手感不受偵測影響。速度上限採用 W1-1 spike 的建議值。W1-1 也建議先轉出既有 DETR 版本，不自行訓練。
- Impact: W3-3 已由 [PR #95](https://github.com/unizalin/LumaHarbor/pull/95) 合併，W3-2 可以開工。2026-12-14 使用者確認 DETR 訓練資料權利可以接受，DETR 可進入發行版，並核准 W3-2 開工。模型（Apple `apple/coreml-detr-semantic-segmentation` `F16P8`，Apache-2.0）不提交進 Git，以固定 commit 與 SHA-256 取得。

## D-022 — 方案 B 的計畫管理與中斷交接

- 日期為 2026-12-15。使用者選定方案 B，授權 Codex 先將 Phase 0A 的計畫、派工與接續方式寫進專案，完成後送使用者確認。
- 依 D-001、D-003 與 D-008，保留 Git 文件和共同入口。[主計畫](../superpowers/plans/MASTER-PLAN.md)延續 D-017 至 D-021 的產品方向。[任務表](OPTIMIZATION-STATUS.md)追蹤工作，[CURRENT.md](CURRENT.md)記錄正式產品狀態。
- Claude Code 主持跨代理派工與最終驗收。額度用盡、換帳號或換會話時，先按[接續流程](RESUME.md)核對原任務與權限。不得自動轉移寫入權。
- 此決策只確認 Phase 0A 的建置範圍。第一輪派工、新效能目標、資料遷移、模型變更和 Git 整合仍待核准。

## D-023 — 確認 Phase 0A，整合後只執行 Phase 0

- 2026-12-15 使用者確認 Phase 0A 文件。先由 Claude Code 審查，處理意見並驗收通過才可將這批文件整合至 `origin/main`。保留 D-022 與原送審快照。
- 核實遠端收錄後，由 Claude Code 主持[六項工作](OPTIMIZATION-STATUS.md) B0-01 至 B0-06，指派執行與獨立審查，彙整證據後交使用者確認。只核對既有版本、隔離測試、盤點與留證。無法驗證的步驟逐項保留，禁止用自動化替代實機通過。
- 未授權 Phase 1 以後、產品修改、重新簽章、安裝、部署、下載模型、清理工作樹或操作正式圖庫。Phase 0 的交付另候確認，不隨 Phase 0A 授權整合。
