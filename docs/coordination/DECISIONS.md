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
- Update 2026-12-31: D-081 changes how saved `brushStrokes` with gaps between their points are drawn. The data contract stays the same.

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

## D-024 至 D-031　跨工作樹決策索引

以下是原決策生效範圍的摘要。原文、授權時點及限制保存在 `codex/lh-opt-b-0` 的 `docs/coordination/DECISIONS.md`，由[交接](2026-12-18-lh-opt-b-15-handoff.md)記錄版本。主線在本次盤點時只收錄至 D-023。以下沒有重新授權已結束的工作。

- D-024、D-025　原 Phase 0 局部延續、iPad 重新簽署與測試、搜尋欄及首次偵測補驗。當時的個別裝置與測試檔授權不延伸到新操作。
- D-026、D-027　天空首次延遲與未生成遮罩的調查，含 Mac 同程序預先準備候選。舊候選保留作比較，準備策略以 D-028 為準。
- D-028　保留隨 App 提供的原模型。點擊時才開始準備新天空偵測，立刻給回饋，準備與推論分段驗收。保留既有編輯、重開、快取與匯出。
- D-029　VoiceOver 人工驗收和跨裝置 XMP 同步延後，保留本機 XMP 與無障礙能力。
- D-030　僅首次及更新後首次的 iPad 準備上限調成 15 秒。Mac 維持 8 秒。壓力後兩端重載各 8 秒。保持回饋 300 ms、就緒後粗遮罩 500 ms、主執行緒最大間隔 100 ms 與原畫質。保留原判。
- D-031　使用者確認 v1.4，先進行 PLAN-14、B0-DIAG、AI-0、AI-1。只確認文件與規格，沒有產品接入權。

## D-032　補記 v1.4 隔離原型和實機對照

使用者另准 AI-2 一鍵初修隔離原型和 iPad 卡頓對照，維持原畫質與正式圖庫隔離。Claude 已限定驗收[兩項交付](OPTIMIZATION-STATUS.md)。第 11 版自動觸發與第 12 版未簽章工具分列。未授權安裝第 12 版、讀取實拍或開發 AI-3。後續不得把先前的審查內容授權當成對其他檔案的外送許可。

## D-033　架構方向與開發主持分工

2026-12-18，使用者指定 Codex 主持整體架構、優化方向、技術優先級和進度盤點。Claude Code 保留開發主持、派工及技術終驗。沿用 D-022 的獨立交叉審查與中斷保護。使用者保留方向變更與階段放行權。

本次僅授權文件整理。採用[先比對證據再決定重測](OPTIMIZATION-DISPATCH.md)的原則，保留差異、失敗和未測條件。v1.5 的具體批次、順序與派工細則送使用者確認。未啟動新任務、產品修改、裝置操作或 Git 整合。

## D-034　核准 v1.5 與首批三項工作

2026-12-18。使用者確認 D-033 分工，明確啟動 B0-RECON、AI-2P 與 B0-DIAG-03。核准的交付、審查邊界與實機授權見[首批交接](2026-12-18-lh-opt-b-15-batch1.md)。獨立 QA 12 的一次更新和六輪已完成，後續只讀既有證據。使用者另准 GPT-6.2 Sol 限本批唯讀驗證。

Claude Code 已分別完成兩件匯出技術驗收及 QA 12 限定量測驗收。依 E1 至 E3、S2 至 S4 分開標記實機條件。不能把 QA 11 分享或 QA 12 自動樣本登為另一版與手動操作通過。保留 D-029、D-030 及 B0-03 至 05 未過條件。整合、產品修改及下一階段仍待使用者另准。

## D-035　首批限定交付完成

2026-12-18。Claude Code 終驗 LH-AI-2P，已登錄 VERIFIED。連同兩件匯出終驗及 QA 12 自動對照，首批交付完成。證據見[首批交接](2026-12-18-lh-opt-b-15-batch1.md)的 E3、S4 與 A2。使用者保留後續範圍及階段決定權，Phase 0 未整體放行。

## D-036　核准 QA 13 隔離整合、單張初修與卡頓處理

2026-12-18。沿用 D-033 分工。授權範圍、必要審查、證據與安裝前提見[QA 13 交接](2026-12-18-lh-opt-b-15-qa13.md)。Claude Code 另派工處理隔離組裝發現的兩次多餘通知，不改天空模型、既有持久格式或原作者樹。使用者保留下一階段決定權。

## D-037　QA 13 技術終驗與隔離安裝紀錄

2026-12-19。依 D-036 完成 ENGINE、PUBLISH、EDITOR 三項同版驗證及 Claude Code 技術終驗。使用者已交回 Muse 六段複審。核對簽章、權限及模型後，僅更新獨立 QA 12 至 QA 13，放入一份本機合成 DNG 並啟動。此次安裝額度已使用。操作觀察、剩餘證據及唯一接續點見[QA 13 交接](2026-12-18-lh-opt-b-15-qa13.md)。未核准擴大樣本、進入 Phase 1、合併或發布。

## D-038　QA 13 本機 Git 備份與後續驗證

2026-12-19。使用者核准在單獨本機備份分支分兩筆提交 QA 13 程式和交接文件，不推送、不合併。由 Codex 主持架構與優化，Claude Code 主持開發、派工與終驗。只補 iPad 卡頓、AI 初修效能與畫質驗證的缺口，保留原畫質。已通過的項目不重做，正式圖庫不存取。外送、實機簽裝和實拍使用遵循各自授權。後續交使用者決定是否進入 Phase 1。見[本批交接](2026-12-18-lh-opt-b-15-qa13.md)。

## D-039　QA 13 本機備份與限定驗證結案

2026-12-19。使用者核准最多八份本批驗證資料與去識別數字，指定 GPT-6.2 Sol 並要求收斂。本次使用六份，Gemini 唯讀交叉審查及 Sol 獨立驗證皆無阻斷。Claude Code 已接受 S5、A4a、A4b，狀態為 `DONE_WITH_CONCERNS`。備份的兩筆本機提交未變更。詳見[D-038 結案報告](../testing/reports/2026-12-19-d038-isolated-validation.md)。

手點超標維持 FAIL，無法確認主因。iPad 初修效能及實拍畫質未驗。B0-03、04、05 其餘項目不自動延期或通過。沒有剩餘人工操作。未批准 Phase 1、合併、推送、安裝、發布或存取正式圖庫。

## D-040　確認 QA 13 限定結案並啟動 Phase 1

2026-12-19。使用者確認 D-039，未解項目延後追蹤，不改判為通過。Codex 主持整體架構與優化，Claude Code 主持開發、派工及技術終驗。優先順序為 B1-01 保護原地色標、B1-03 保護編輯正確性與流暢度。B1-02 平行查證輸出合約，不換模型。沿用已驗證據，不接觸正式圖庫。見[三項調查與接續條件](2026-12-19-lh-opt-b-phase1.md)。

本輪先做本機隔離調查，已確認色標及跨解碼快照風險。開發工作樹與新審查範圍依本批授權，先前的裝置及外送授權不延用。資料遷移、主線整合、安裝、發布及下一階段均未核准。完成後交使用者確認。

## D-041　Phase 1 三項獨立開發與審查

2026-12-19。使用者明確同意從同版主線建立三個獨立本機分支及工作樹。Codex 主持架構及優化。Claude Code 主持開發、派工與技術終驗。限本批最多 12 個不同檔案的必要差異、報告及去識別數字交由 Gemini 唯讀複核及 Claude Code 終驗，Sol 使用 GPT-6.2。兩項高風險修改另交 Muse 人工審查。見[本輪交接](2026-12-19-lh-opt-b-phase1.md)。

優先防止重建導致原地色標失效，保留快照效果並減少重算。禁止使用正式圖庫、私人照片、憑證、原始裝置紀錄及雲端資料。不授權遷移、模型更換、安裝、提交、推送、合併或發行。完成後交使用者確認。

## D-042　先讓 0.3.1 可用於日常修圖

2026-12-20。使用者指定 Codex 主持架構與優化，Claude Code 主持開發派工與技術終驗。優先整合既有成果、保護資料並改善編輯卡頓。訂閱判圖研究同步做離線準備。保留既有有效證據，先不動正式圖庫，成果交使用者確認。Phase 1 的三個原任務已通過限定終驗。新整合版本另驗，原審查和裝置授權不跨批次。見[交接與範圍](2026-12-20-lh-031-daily.md)。

## D-043　建立 0.3.1 隔離候選，優先保護色標及減少編輯停頓

2026-12-20。使用者同意建立本機分支 `codex/lh-031-rc` 與獨立工作樹。本批上限為 40 份必要差異及去識別數字。Claude Code 主持開發派工與技術終驗，Codex 主持架構優化。指定唯一程式作者為 Codex Luna，Gemini 唯讀審查，GPT-6.2 Sol 獨立驗證。實際派工 `LH-031-RC` 固定為[交接清單](2026-12-20-lh-031-daily.md)中的 39 檔。高風險整合另由使用者將同版差異交給 Muse。Phase 1 舊回條保留，不重送。

沿用未變更的實機操作證據。只以合成圖、獨立測試庫和隔離建置驗證新整合，保留原模型與畫質門檻。QA 初修與訂閱判圖不進入本候選。禁止存取正式圖庫或傳送影像、原始紀錄、憑證及本機絕對路徑。未授權安裝、提交、推送、合併及發布。完成後交使用者確認。

## D-044　確認 0.3.1 限定終驗，分開保存本機成果

2026-12-20。使用者確認 LH-031-RC 限定技術結案，同意將 39 檔程式與交接文件分別提交到各自的本機分支，禁止推送、合併或接觸正式圖庫。原驗收使用未提交差異的 revision。提交後改以完整 Git SHA 和 39 個內容雜湊對照[受驗紀錄](2026-12-20-lh-031-daily.md)，不修改歷史審查。

Codex 主持架構及優化，Claude Code 主持開發與派工。下一項為 LH-031-DAILY。只用合成資料與隔離 App 進行 Mac 及 iPad 日常操作驗收。先查既有證據，不要求重做不受影響的手勢、鍵盤、色標、分享、儲存或 Muse 審查。安裝、實機、發布和本機技術結案分列，未獲裝置授權前不得安裝。完成後交使用者確認。

## D-045　使用者確認本機 0.3.1 候選

2026-12-21。`codex/lh-031-rc` 的 `299465146208ceede42f8d88452d569863c24db9` 已包含父提交 `afb4f56f` 與最後七檔。沿用原驗收、保存清單及 636 個輸入比對。版本仍為 0.3.1（7）。不再拼接其他工作樹的補丁。iPad 031 QA 8 保持原狀。主線及正式圖庫未變更。

## D-046　核准方案 B v1.6 當前範圍

2026-12-21。使用者核准 Codex 主持架構與優化、Claude Code 主持開發與派工。先處理 Mac 隔離日常驗證，同步啟動 B2-01、02 量測及現有訂閱判圖的離線研究，更新計畫與交接。Claude 指定 Codex 分開準備三組測試，協調樹單一作者。只允許本批最多 12 檔必要文字差異及去識別數字交 Gemini 唯讀審查、Claude Code 終驗，另核准 GPT-6.2 Sol 唯讀驗證。排除影像、原始紀錄、絕對路徑與憑證。

[本批交接](2026-12-21-lh-opt-b-16.md)列明已沿用與待補證據。傳圖須另行確認。不得改正式圖庫、更新 iPad、發布或整合。超過主執行緒 100 ms 時記錄並停止該項。產品修正、架構改寫與下一階段另交使用者決定。

## D-047　只准使用者自行在既有 Claude 對話試 R1

2026-12-21。已展示第一張合成圖和完整文字，使用者確認自行手動傳送一張、一次，再貼回結果。沿用訂閱，有額外費用即停。等候回覆，未確認是否送出。不得從「繼續」推定尚未傳送或已取得其他圖的核准。代理不得代送、要求重送或啟動 API。此例外僅適用於使用者手動試驗，D-046 的審查範圍不變。

## D-048　Codex 停止，方案 B 由 Claude Code 接手

2026-12-22。使用者表示 Codex 已中途停止，將工作全部交給 Claude Code。D-033 指派給 Codex 的架構、優化方向與進度盤點，改由 Claude Code 承接。使用者保留方向變更與階段放行權。寫入者仍不得審查自己的成果，須由另一個代理獨立審查。高風險與大型重構仍由使用者另交 Muse。

D-046 的 LH-OPT-B-16 已限定驗收並登錄 VERIFIED。D-047 的 R1 規則不變，仍等使用者貼回結果。接手本身不核准新功能、正式圖庫存取、傳圖或下一階段。

## D-049　日期分頁修正與 0.3.1（7）整合安裝

2026-12-22。使用者依序核准日期由新到舊的分頁實驗、寫入產品、Gemini 唯讀審查、本機提交、併入候選版、更新 iPad 與 Mac 正式版、推送及合併。[PR #103](https://github.com/unizalin/LumaHarbor/pull/103) 與 [PR #104](https://github.com/unizalin/LumaHarbor/pull/104) 已合併。版本、測試與未驗項目見 [CURRENT.md](CURRENT.md)。

D-041 至 D-046 中不提交、不推送、不合併、不安裝與 iPad 凍結的限制，只由上述核准解除當次動作。後續的 Git 整合、安裝與發布仍須逐次取得同意。

## D-050　方案 B 文件整理後送 PR

2026-12-22。使用者核准將 `codex/lh-opt-b-15` 的文件整理到新分支並開 PR。合併另待確認。歷史交接、報告與量測證據逐位元組保留。任務表、主計畫、派工與復原文件更新到接手後的狀態。原工作樹及未提交檔案不動。

## D-051　一次核准降噪收尾、存檔演練結案與方案 B Phase 2 至 4

- 日期：2026-12-22
- 決定：使用者一次核准降噪拆分收尾、`LH-SAVE-DRILL-01` 補完複查並併入測試、B2-01 至 B2-07、B3-01 至 B3-07、B4-01 至 B4-05，做到台灣時間 2026-12-23 06:00。範圍含開發、提交、推送、開 PR、合併與更新 Mac 正式版。05:30 後只收尾。
- 作法：每項由新的子代理在獨立分支開發，同一時間只有一個代理改程式。Claude Code 派工、核對證據與合併，撰寫者以外的代理審查。沒有可量化收益或資料安全理由的項目保留現況並寫明依據。
- 限制：只用合成資料，不改正式圖庫、畫質或資料格式，不動 iPad，不清理工作樹。介面草圖、資料格式變更，以及須由使用者送 Muse 的高風險或大型重構，先備妥資料並跳過。
- 影響：D-048 至 D-050 的「尚無已核准的新開發」由本項取代。Codex 額度用完，它的複查標為 `NOT RUN`，不代簽。Phase 5、AI-3、AI-4 仍未核准。

## D-052　決定清單的七項規則

- 日期：2026-12-23
- 決定：使用者對[決定清單](../testing/reports/2026-12-23-user-decisions.md)七項都採用建議。(1) 內容相符時，虛擬副本跟著原檔的新路徑。(2) 原檔仍在時，複製檔視為沒有修圖的新照片。(3) 中間副本刪除後，下層副本改掛到原檔。(4) iPad 評分與存檔互相覆蓋，先重現，不改程式。(5) 回到 App 時自動重試離線的磁碟。(6) 結束 App 前等批次同步完成。(7) 裁切與遮罩拖曳維持只改目前照片。
- 範圍：核准上述開發與測試。推送、開 PR、合併、外送審查與安裝另待確認。

## D-053　iPad 照片紀錄檔共用寫入鎖

- 日期：2026-12-23
- 決定：使用者核准依[方案](../superpowers/plans/2026-12-23-ipad-sidecar-write-lock.md)開發，採用每張照片一把鎖。
- 範圍：開發、測試與 Gemini 唯讀審查。推送、開 PR、合併、iPad 更新，以及是否先送 Muse，另待使用者決定。

## D-054　一鍵初修第一版的方向，只寫規格

- 日期：2026-12-23
- 決定：使用者接受一鍵初修的操作草圖與自動拉雲的試做結果，並要求開始撰寫 App 版規格。
- 範圍：只核准撰寫[規格草案](../superpowers/specs/2026-12-23-one-tap-clouds-and-crop.md)。產品開發、提交、推送、開 PR、合併與安裝都未核准。規格第 10 節的五個問題等使用者決定。
- 影響：D-051 中「AI-3 仍未核准」維持有效，直到使用者確認規格並另行核准開發。

## D-055　一鍵初修第一版定案並核准開發

- 日期：2026-12-23
- 決定：使用者對[規格](../superpowers/specs/2026-12-23-one-tap-clouds-and-crop.md)第 10 節五項都採用建議，並核准連續開發四個步驟與驗測。
- 範圍：在工作分支開發與驗測。使用者同日另行核准提交、推送並開 PR。合併和安裝正式版未核准。AI-4 與批次初修未核准。
- 影響：取代 D-054 中「產品開發未核准」與 D-051 中 AI-3 的限制。主計畫的「AI 入口初期預設關閉」繼續有效，因此入口放在設定的開關後面。

## D-056　一鍵初修由 Claude 用新照片自評，通過才合併

- 日期：2026-12-24
- 決定：使用者核准 Claude 看新照片並自評，目標是照片好看、合理、構圖好，修法不必和試做相同。結果只能寫成「Claude 自評」，不是使用者認可。
- 合併條件：雲至少 90% 自然、裁切至少 80% 可用且 50% 以上第一個最好、完整測試 0 失敗、兩端建置通過、Mac 操作通過、最後版本經 Gemini `PASS`、功能仍預設關閉。缺一項就不合併，也不安裝。
- 結果：B 批雲層沒有達到門檻（1/2），因此當時沒有合併，Mac 正式版沒有更新。
- 使用者另外核准 C 批 25 張。最後版本 `2115fbe` 雲層 10/11、裁切可用 25/25、第一個最好 20/25，全部達到門檻，雲層剛好過。原本核准的合併時限已過，使用者於 2026-12-24 另外核准合併 PR #148 並更新 Mac 正式版，已完成。
- 第二段（色溫、明暗、加強主角）：至少 80% 比原圖好看並經新照片驗證，才可做進 App。這次沒有達到，只交報告。

## D-057　直立橢圓遮罩照框線大小作用，舊照片維持原樣

- 日期：2026-12-24
- 問題：放射漸層的垂直半徑大於水平半徑時，作用範圍的寬和高都放大「垂直半徑除以水平半徑」倍，和畫面上的框線不符。圓形和橫橢圓正確。
- 決定：使用者選擇修正，並讓舊照片維持現在的樣子。做法與 D-018 第 6 項相同。
- 做法：`blendVersion` 新增值 3。新遮罩用 3，照框線大小作用。值 1、2 或沒有這個值的舊紀錄照原算法繪製。沒有新增欄位，也不改寫舊紀錄。
- 限制：版本跟著整個調整圖層。在舊圖層裡再加一個橢圓元件，仍用舊的大小。舊照片要用正確大小，須刪除遮罩後重加。
- 相容：沒有這項修正的 App 讀到 3 時，不透明度正確，但直立橢圓仍畫成偏大。Mac 和 iPad 要一起更新，兩端看起來才會相同。

## D-058　一鍵初修改成自己的分頁，工具列按鈕加上文字

- 日期：2026-12-24
- 問題：入口藏在設定的開關後面，使用者找不到。工具列多數按鈕只有圖示，看不出用途。
- 決定：使用者看過草圖後選擇位置 A，並核准開發。一鍵初修成為第一個分頁，選主角、挑裁切、套用都在裡面。開啟照片時仍先顯示「調整」。
- 顯示：分頁預設顯示，可在設定關閉。取代 D-055 影響段中「入口放在設定的開關後面」。其他 AI 功能仍依主計畫，入口初期預設關閉。
- 工具列：Mac 和 iPad 的圖示下方加上文字。Mac 滑鼠移上去時顯示說明。面板內的小按鈕（＋、－、重設）只有說明，沒有文字。
- 不變：分析仍要使用者按下「開始分析」才執行。修圖演算法、資料格式與照片都沒有改變。
- 範圍：只核准開發與本機提交。推送、合併與安裝另外詢問。

## D-059　單獨的反轉遮罩要有作用，舊照片維持原樣

- 日期：2026-12-24
- 問題：只有一個放射漸層、線性漸層或筆刷遮罩並勾選「反轉」時，照片沒有任何變化。照片偵測不到主體時，反轉的主體遮罩，以及沒有反轉的背景遮罩也一樣。組合遮罩、亮度範圍、顏色範圍與天空遮罩正確。
- 決定：使用者選擇修正，並讓舊照片維持現在的樣子。做法與 D-057 相同。
- 做法：`blendVersion` 新增值 4。新遮罩用 4，反轉會作用在遮罩外面，背景遮罩等於反轉的主體遮罩。值 1、2、3 或沒有這個值的舊紀錄照原算法繪製。沒有新增欄位，也不改寫舊紀錄。
- 限制：版本跟著整個調整圖層。舊遮罩重新勾選「反轉」仍沒有作用，須刪除後重加。
- 範圍：使用者於同日核准一起修正背景遮罩，並授權完成驗測與後續操作。
- 相容：沒有這項修正的 App 讀到 4 時，反轉仍沒有作用。Mac 和 iPad 要一起更新，兩端看起來才會相同。

## D-060　一鍵初修加入自動放平

- 日期：2026-12-24
- 決定：使用者看過可以點的草圖後核准開發。放平是新增的建議，原有的拉雲、構圖與輔助線都保留。取代 D-055 規格中「第一版不做自動扶正水平線」。
- 規則：只有清楚又歪了的水平線才自動轉，沒把握就不轉。照片已有裁切、角度、透視或自己的遮罩時，不提供放平。
- 不變：沒有放平的照片結果和之前相同。資料格式沒有改變，使用既有的 `straightenDegrees`、`crop` 與 `cropAspectRatio`，舊版 App 讀得懂。
- 範圍：只核准開發與本機提交。推送、合併與安裝另外詢問。後續的「加強主角」等功能尚未核准開始。

## D-061　一鍵初修加入主角強調，並改用新版面

- 日期：2026-12-24
- 決定：使用者看過 12 張照片的對照與可以操作的草圖後，以「照草圖做」核准開發。
- 主角強調：主角變亮、周圍變暗，天空和白色不動。預設關閉，打開時強度 60。抓不到主角邊緣時只把周圍變暗。主角太小或本來就清楚時不提供。
- 版面：「光線與角度」標「可以一起開」，每項有自己的開關與強度。「構圖」標「選一個」。用不到的項目列在「這張不用做」並寫原因。最下面用一行列出會套用什麼。
- 2026-12-24 使用者補充決定：沒有天空的照片（例如純人像）不顯示「拉出雲層」，也不列原因。
- 修改先前的規則：D-055 規格的「不得隱式建立天空圖層」只對拉雲維持。主角強調的圖層含有天空遮罩元件，用來避開天空。
- 不變：資料格式沒有改變，全部使用既有的遮罩種類。分析在裝置上執行，按下「套用」前照片不變。
- 範圍：只核准開發與本機提交。推送、合併與安裝另外詢問。自動尋找引導線與對角線不在這次範圍。

## D-062　裁切過的照片，主體與背景遮罩要貼在主角身上

- 日期：2026-12-24
- 問題：照片裁切後，主體遮罩和背景遮罩的輪廓沒有跟著裁切移動，會落在主角旁邊。這是原有的錯誤，做主角強調時才發現，預覽和匯出都受影響。
- 決定：新遮罩的 `blendVersion` 為 5，輪廓貼在主角身上。沒有裁切的照片，新舊結果相同。
- 舊紀錄（版本 1 至 4）外觀不變。這是沿用 D-057 與 D-059「舊照片不變」的做法，由 Claude 決定，使用者可以改。
- 影響：Mac 與 iPad 必須一起更新。舊版 App 打開版本 5 的紀錄時，裁切過的照片會用舊的位置顯示。
- 資料格式沒有改變，沿用現有的 `blendVersion` 欄位。

## D-063　圖庫把連拍收成一組，並加入挑片畫面

- 日期：2026-12-24
- 決定：使用者操作草圖後，以「照草圖做」核准開發，Mac 與 iPad 一起做。
- 規則：相鄰兩張相差 6 秒以內而且畫面相似才收成一組。「拒絕」只做記號，不刪除照片。App 不自動選最好的一張。細節見[規格](../superpowers/specs/2026-12-24-burst-grouping.md)。
- 由 Claude 決定，使用者可以改：預設開啟、相似門檻 0.44、挑片畫面多一個「編輯這張」、iPad 圖庫的照片現在會顯示旗標。
- 不變：資料格式沒有改變，分組不存檔。旗標沿用原有的挑選與拒絕。
- 範圍：只核准開發與本機提交。推送、合併與安裝另外詢問。模糊與閉眼提示不在這次範圍。

## D-064　連續開發五項挑片與修圖功能

- 日期：2026-12-25
- 決定：使用者核准依序開發快速重掃、新照片自動出現、閉眼與模糊提示、縮圖顯示修圖後的樣子、搬入 Lightroom 修圖。Mac 與 iPad 都做。
- 授權：每項一個分支與 PR。提交、推送、Gemini 唯讀審查、合併與最後一次兩端安裝都已核准，中途不另外詢問。
- 合併條件：完整測試 0 失敗、兩端建置通過、Mac 隔離複本與 iPad 模擬器操作通過、最後版本經 Gemini `PASS`。缺一項就不合併。
- 不變：RAW 與 `.xmp` 原檔不改，資料格式不改，舊照片外觀不變。照片不送其他服務，不進 Git。
- 結果（2026-12-26）：五項都符合合併條件並已合併，`origin/main` 是 `03c413e`。閉眼提示未達 90%，維持預設關閉。安裝狀態見 [CURRENT.md](CURRENT.md)。

## D-065　新照片自動出現的規則

- 日期：2026-12-25
- 決定：依 D-064 第 2 項開發。細節見[規格](../superpowers/specs/2026-12-25-new-photos.md)。
- 由 Claude 決定，使用者可以改：3 秒內還在寫入的檔案先不顯示；打不開的新檔案最多等 2 分鐘；iPad 每 10 秒看一次；資料夾變成空的時當成離線；「新」標記不存檔。
- 手動「重新掃描」也先略過還在寫入的檔案，之後自動補上。

## D-066　閉眼與模糊提示預設關閉

- 日期：2026-12-25
- 決定：依 D-064 第 3 項開發。閉眼提示的正確率是 80%（5 個中 4 個），低於核准條件 90%。模糊沒有合適的照片可以驗證。兩者都標「未驗證」，預設關閉。數字與規則見[規格](../superpowers/specs/2026-12-25-burst-hints.md)。
- 「只看臉」只是放大，不做判斷，可以直接使用。
- 由 Claude 決定，使用者可以改：日後要預設開啟，至少要有 30 個提示，其中 90% 正確。

## D-067　縮圖顯示修圖後的樣子

- 日期：2026-12-25
- 決定：修過的照片，縮圖預設顯示修圖後的樣子，並可切回原始樣子。這取代先前「縮圖一律是原始樣子」的規則。
- 理由：使用者核准的[草圖與目標](../superpowers/specs/2026-12-25-edited-thumbnails.md)要求縮圖和編輯器一致。
- 不變：連拍分組仍比較原始照片；兩種縮圖都是可重建的快取，資料格式不變。

## D-068　搬入 Lightroom 修圖

- 日期：2026-12-26
- 決定：從資料夾的「⋯」選單，讀照片旁邊的 `.xmp`，把 Lightroom 的修圖搬進 LumaHarbor。先預覽再套用，可以取消、停止與復原。
- 理由：使用者核准的草圖與 [D-064](DECISIONS.md) 的目標。做法與界線見[規格](../superpowers/specs/2026-12-25-lightroom-edits.md)。
- 由 Claude 決定，使用者可以改：資料夾列新增「⋯」按鈕；取代時保留在這裡做的裁切與遮罩；「拍攝設定」的白平衡維持相機的白平衡；太舊的 Lightroom 版本直接略過。
- 不變：`.xmp` 與照片檔只讀不寫，資料格式不變。沒有搬入的照片外觀不變。

## D-069　同時修改多張時，色溫同步成相同的 K 值

- 日期：2026-12-26
- 決定：使用者選擇「同步成相同 K 值」，每張都變成畫面上的 K 值，不用相同變化量。自動同步和「同步設定」都適用。
- 由 Claude 決定，使用者可以改：把開著的照片重設回原始色溫時，其他照片也回到各自的原始色溫；讀不到 RAW 色溫的照片整張不寫入，並回報失敗。
- 不變：色調照舊同步畫面上的數字；修圖檔的格式不變。

## D-070　把 iPad 多選修圖、面板與挑片一次做完

- 日期：2026-12-26
- 決定：使用者核准「全部做完」，依序是：修好第二次審查的問題；合併 `claude/protect-edits` 與 PR #174；調整 iPad 所有面板的版面，直式與橫式都做；修正畫面說錯的地方；改善挑片速度與用詞；最後在 Mac 與 iPad 各安裝一次。
- 授權：提交、推送、開 PR、合併、把程式差異傳給 Gemini 唯讀審查、最後的兩端安裝，以及把三份舊的 iPad 備份移到垃圾桶（2026-12-26 已移，最新一份保留）。
- 版面要先給使用者看草圖，同意後才改程式。已定的規格：左邊留 28、右邊 16，展開箭頭在右端，每一列都顯示加減按鈕。
- 合併條件：完整測試 0 失敗、兩端建置通過、模擬器直式與橫式操作通過、最後版本經 Gemini `PASS`。缺一項就不合併。
- 草圖：使用者於 2026-12-27 核准（共六張），並同意照草圖調整所有面板、測完審過就合併；安裝要等使用者另外說開始。
- 不變：RAW 原檔與資料格式不改，照片不外傳，其他工作階段的分支不動。「貼上設定」的色溫與 Lightroom 匯入的三個舊問題不在範圍。

## D-071　iPad 標題分四級，直式面板貼齊底部

- 日期：2026-12-27
- 決定：使用者先核准標題分級，試看後指出直式排版很怪，再核准直式面板的草圖。兩項一起做。
- 標題（直式與橫式）：頁名 20 粗體；大項 18 粗體，上方多 12；細項 14 半粗、灰色；設定名稱 16 一般字重，不變。會跟著系統字級放大。
- 直式面板：貼齊底部與左右兩邊，四周沒有黑邊。標題列上下拖曳改高度，分矮、中、高三段；往下拉過最矮再放開就關閉。面板不能再移動。照片永遠在面板上方，不會被蓋住。
- 選好的高度在換頁、換照片、轉向與回圖庫後都不變。這一點取代 D-070 的「面板高度依頁面內容分三種」。
- 兩個例外，結束後都會回到原本的高度：裁切時用「矮」，把空間留給照片；檢查一鍵初修的建議時至少用「中」。系統開到輔助使用的大字級時，預設用「高」，裁切也不縮小。
- 不變：橫式的版面、Mac 的版面、左 28 右 16、每一列都顯示加減按鈕。
- 授權：完整測試 0 失敗、兩端建置與模擬器操作通過、最後版本經 Gemini `PASS` 就合併。安裝不在這次範圍，要另外問。

## D-072　Mac 與 iPad 每一頁用同一套版面

- 日期：2026-12-27
- 決定：使用者看過五版草圖後核准最後一版，Mac 和 iPad 一起改。起因是 Mac 的標題與設定看不出層次，同樣的東西在每一頁大小不同，縮排也不一致。
- 標題分四級，兩端共用一份規則，而且不比底下的設定小：頁名、大項、細項、小標在 iPad 是 22、20、17、16，設定 16；在 Mac 是 17、17、14、13，設定 13。頁名與大項粗體，其他半粗。會跟著系統字級放大。這一點取代 D-071 的字級。
- 不縮排。標題、設定和按鈕共用同一條左緣，層次只靠字級與分隔。
- Mac 每個大項是一個框；iPad 維持分隔線，左 28、右 16 不變。
- 展開箭頭都在右端。大項可以有自己的「⋯」選單，Mac 幾何分頁的重設也在這裡。
- 設定列：名稱與重設在左，加減按鈕每一列都顯示。Mac 的加減按鈕放在數值右邊，iPad 維持在數值左邊。
- 匯出、批次匯出、建立、編輯與匯入預設的視窗，用同一種「左邊名稱、右邊控制項」的列。（2026-12-27 更正：這次只有 Mac 做到，iPad 的視窗由 D-073 決定。）
- 資訊頁：Mac 的直方圖預設收合，iPad 維持展開；評分、色標、旗標與關鍵字合成一區「整理」；沒有內容的檔案資訊不顯示。
- 不變：RAW 原檔、資料格式、調整的算法、iPad 直式面板的三段高度（D-071）。
- 授權：完整測試 0 失敗、兩端建置與實際操作通過、最後版本經 Gemini `PASS` 就合併。安裝要另外問。

## D-073　iPad 所有視窗用同一種版面，圖庫側欄一起整理

- 日期：2026-12-27
- 決定：使用者看過六張草圖後選擇「全部照草圖改」，視窗、圖庫側欄與直式的來源視窗一起做。
- 視窗：左上角是離開，中間是標題；每列左邊名稱、右邊控制項，列與列之間一條線；主要按鈕只有一個，固定在底部，不跟著捲動。底色是實心的，不透出後面的照片。底下還有沒看到的列時，按鈕上方會有一條線。
- 適用：設定、篩選、關鍵字、匯出、批次匯出、建立與編輯預設集、同步設定。沒有草圖的三個視窗（預設集匯入結果、筆刷遮罩改名、搬入 Lightroom 修圖）由 Claude 決定跟著改，使用者可以改回。
- 圖庫側欄分「圖庫」與「來源」兩組，每列高 52，目前的位置用一塊底色標示。直式時同一份清單改成視窗，選了位置就關閉。
- 圖庫頁的標題固定在上方列裡，和修圖頁一樣，換頁時不會跳動。
- 不變：每個按鈕做的事、存檔與匯出的內容、RAW 原檔、資料格式。Mac 的視窗維持自己的版面。
- 授權：完整測試 0 失敗、兩端建置與模擬器操作通過、最後版本經 Gemini `PASS` 就合併。安裝要另外問。

## D-074　把加速方案剩下的部分做完

- 日期：2026-12-27
- 決定：使用者核准「照目標全部做完」，依序是：合併進度紀錄精簡與測試分組；固定的安裝指令與隔離測試版指令；看照片時先準備好下一張；第一次掃描同時處理多張；最後在 Mac 與 iPad 各安裝一次。細節見[方案](../superpowers/plans/2026-12-25-optimization-proposal.md)。
- 授權：提交、推送、開 PR、把程式差異傳給 Gemini 唯讀審查（先查隱私）、合併，以及最後的兩端安裝。
- 門檻，不可降低：
  - 依序看片時，下一張首次出現畫面的中位數至少快 3 倍。拖滑桿最慢的一幀不能慢超過 10%，快取上限不變。iPad 要在實機量過速度和記憶體才開啟。
  - 1,000 張合成照片的第一次掃描至少快 2 倍，結果和逐張掃描完全相同。取消、逾時、拔除磁碟的測試都通過。
- 合併條件：分組與依序的完整測試都 0 失敗、兩端建置通過、最後版本經 Gemini `PASS`。後兩項另需 Mac 隔離版與 iPad 模擬器操作通過，並附改前改後的實測數字。缺一項就不合併。
- 安裝條件：已合併、先備份、使用者的 LumaHarbor 沒有開著。不強制關閉 App。
- 不變：RAW 原檔、資料格式、照片外觀。不動正式圖庫，照片不外傳，只用合成照片量測。必讀清單要不要刪減，由使用者另外決定。

## D-075　Mac 其他七個視窗改用匯出視窗的版面

- 日期：2026-12-27
- 決定：使用者看過七張「現在／建議」草圖後，選擇「七個都照做」。設定、進階篩選、編輯關鍵字、同步設定（含複製與貼上調整）、搬入 Lightroom 修圖、匯入預設集、筆刷重新命名，都用「標題左上、名稱在左控制項在右、取消左下、主要按鈕右下」。「設定」是系統的設定視窗，改了立刻生效，所以只有「名稱在左控制項在右」，沒有頁內標題與按鈕。
- 一併修正「複製調整」的按鈕：原本寫成「副本」，改為「複製」。Mac 與 iPad 共用這個文字。
- 取代 D-073 裡「Mac 視窗先維持原樣」的部分。
- 不變：每個按鈕做的事、存檔與匯出的內容、RAW 原檔、資料格式、iPad 的版面。
- 授權：先只改程式、不提交。使用者看過結果後，核准提交、推送與開 PR，再核准把程式差異傳給 Gemini、兩項檢查都通過就合併，以及合併後安裝到 Mac 與 iPad。

## D-076　星空疊圖，銀河與星軌一起做

- 日期：2026-12-28
- 決定：使用者看過可以操作的草圖後，要求把星軌放進同一份 goal，兩種都做，並核准開始。細節見[規格](../superpowers/specs/2026-12-28-star-stacking.md)。
- 順序：核心與合成照片驗證；用使用者的 RAW 試疊銀河和星軌各一張，**停下來等使用者看過**；Mac 視窗；iPad 視窗；最後兩端各安裝一次。
- 授權：提交、推送、開 PR、把程式差異傳給 Gemini 唯讀審查（先查隱私）、條件都符合就合併；只讀使用者指定資料夾裡的那組 RAW；在 iPad 安裝獨立的測試版量測；最後的兩端安裝。
- 門檻，不可降低：原尺寸合成照片四個角落的對齊誤差最多 0.5 像素；16 張疊完，雜訊降到單張的三分之一以下；地面沒有重影；只出現在一張的亮線看不出來；星軌連續、背景不變灰；DNG 線性數值誤差最多 0.5%；記憶體不隨張數增加；失敗或取消不留半成品。
- 合併條件：分組與依序的完整測試都 0 失敗、兩端 Release 建置通過、Mac 隔離版與 iPad 模擬器操作通過、最後版本經 Gemini `PASS`，並附實測數字。缺一項就不合併。
- 安裝條件：已合併、先備份、使用者說 LumaHarbor 已關閉。不強制關閉。
- 不變：RAW 原檔、修圖檔格式、既有照片的外觀、版本號。照片不外傳、不進 Git，不碰正式圖庫，不加入第三方套件。
- 取代：[專業編輯範圍](../superpowers/specs/2026-09-10-professional-editing-completion-design.md)把多圖合成排除在外；這次只放行星空疊圖，HDR 與全景仍不做。

## D-077　疊好的星空照用真實星星校準顏色，並能對照星圖

- 日期：2026-12-29
- 決定：使用者看過兩組實拍成品後，要求照真實的星空修，而不是另外上色，並能輸入拍攝時間與地點來對照星圖，最後再自己修。使用者要求把討論寫成 goal，寫好就直接開發，不逐步等確認；需要時可以請 Codex 或 agy 協助。D-076 第 2 步的停點因此結束。
- 範圍：D-076 剩下的 Mac 與 iPad 疊圖視窗；加上認星、依星星的顏色校準、扣天空底光、縮星、星圖顯示，以及地面熱點和四邊淡框的修正。內容見[規格](../superpowers/specs/2026-12-28-star-stacking.md)第 6 節。
- 做法的界線：認星與校準不需要時間、地點或網路。地點用系統的時區城市表或經緯度，不連網。結果另存新檔，起始設定寫進現有的修圖檔，格式不變。星圖不會印進匯出的照片。
- 門檻，不可降低：D-076 的全部；認星認錯必須是 0；兩組照片相同的星星，校準後三色比例相差最多 10%；扣完底光的天空三色相差最多 5%；極光沒有斑點與過曝；既有照片與匯出結果不變。
- 授權：沿用 D-076，加上請 Codex 協助。照片與地點不外傳。
- 仍需使用者同意：下載星星資料表；安裝正式版前關閉 LumaHarbor。

## D-078　星空疊圖採用新的 goal

- 日期：2026-12-29
- 決定：使用者採用 Claude、Codex、Gemini 與 Muse 討論後的做法，取代 D-077 的步驟順序，並恢復 App 測試，從誤略過的照片開始修。
- 順序：Mac 疊圖視窗；iPad 小原型（只量記憶體和速度，不合併）；乾淨星空的核心；用第三組照片與 3 到 5 張補測；星星資料表、認星、依星星校準顏色與星圖**同一步做**；iPad 視窗；兩端各安裝一次。前四步不需要星星資料表。
- 做法：扣掉天空底光之後、拉亮之前降噪。顏色按顆粒大小分層，降得重。亮度只平滑一次，非星點留四成。暗星壓淡，不刪除。預設用折衷的程度，「暗星保留程度」滑桿可以還原全部的星。雜訊從疊好的畫面分區量，所以疊圖檔的格式不變。
- 新增的門檻，不可降低：同樣亮度下，銀河的色彩沙粒至少少 70%；較亮的星至少保留 99%，大小變化最多 10%；約 16 像素大小的暗雲對比至少保留 90%；沒有樣本的量測算失敗；四邊也要量。D-076 與 D-077 的門檻全部保留。
- 尚待決定：校準後和星星資料表的顏色誤差，以及扣底光後全黑像素的上限，第一次實測後由使用者決定。
- 授權與仍需同意的事項：和 D-076、D-077 相同。

## D-079　星空顏色的門檻，把星星合起來算

- 日期：2026-12-30
- 決定：使用者看過第一次實測後定案，並同意合併第 5 步（[PR #206](https://github.com/unizalin/LumaHarbor/pull/206)）。
- 兩組照片裡相同的星**合起來算**，校準後紅／綠與藍／綠的比例最多差 10%。實測最多 5.7%。
- 沒參與校準的星**合起來**和星星資料表比，最多差 4%。用 40 次隨機各半裡最差的一次。實測最多 2.6%。
- 決定後不放寬。逐顆的數字照樣量、照樣記錄，但不當門檻。
- 理由：白平衡是用幾百顆星一起算的。逐顆的誤差主要來自暗星的光太少，換成任何一組白平衡都降不到 10%。Codex 與 Gemini 也建議 10% 合起來看，4% 是 Gemini 的建議。
- 當時仍待決定：扣底光後全黑像素的上限。已由 [D-080](#d-080--星星亮度兩個版本與全黑像素的上限) 定為 0.8%。

## D-080　星星亮度、兩個版本與全黑像素的上限

- 日期：2026-12-30
- 決定：使用者看過試作後定案，並要求做完星空疊圖的最後三步：Mac、iPad、安裝。
- 加「星星亮度」滑桿，預設 40%。100% 時成品和之前完全相同。
- 加「終極版」和「自然版」兩個選項，預設終極版。取代 [D-078](#d-078--星空疊圖採用新的-goal) 的「預設用折衷的程度」。
  - 終極版：扣天空底光 98%、暗星保留 5%、星星亮度 40%。曝光比自動值多 0.5、亮部 −40、對比 +6、清晰度 +7、去霧 +3、質感 −35、鮮豔度 +14。
  - 終極版遇到明顯的極光：鮮豔度 +4、飽和度 0、亮部 −30。App 自己判斷有沒有極光。
  - 自然版：扣天空底光 92%、暗星保留 30%、星星亮度 100%、質感 −10，其他用自動值。
  - 選了版本後，每個滑桿仍可自己調，也能重設。
- 夜空全黑像素的上限是 0.8%，用三組實拍的成品量。
- 偏藍用現有的色溫滑桿調，不加選項，也不當預設。
- 新增的門檻：只調星星亮度時，銀河、天空和極光不變，星星旁沒有黑圈；終極版的顆粒最多是自然版的 1.5 倍；兩版的極光色相最多差 3 度；iPad 不能閃退，並回報實測的時間和記憶體。D-078 與 D-079 的門檻全部保留，量法如下。
- 舊門檻用原預設值量（扣天空底光 100%、暗星保留 50%、星星亮度 100%），證明清理沒有退步。使用者看過數字與對照圖後同意：兩個版本的預設值可以低於舊門檻，想要更多星星就拉滑桿。原因是「暗星保留 5%」本身就會壓掉中等亮度的星（終極版留 19% 到 43%，自然版 80% 到 99.8%），最亮的星兩版都留 100%。兩個版本照樣要通過上面新增的門檻與 0.8% 的上限。
- 安裝前先備份，並等使用者說 LumaHarbor 已經關閉。

## D-081　遮罩筆刷畫成連續的一筆，舊照片也一起修

- 日期：2026-12-31
- 問題：「遮罩」裡的筆刷只在記錄到的點上各畫一個圓。拖得快、筆刷又小的時候，點距比筆刷還寬，預覽和匯出會斷成一顆一顆的點，畫面上的外框卻是連續的。「調整筆刷」沒有這個問題。
- 決定：使用者看過修正前後的對照圖後，選擇「舊照片也一起修」。
- 做法：兩點相距超過半徑的四分之一時，用同樣大小的圓補滿，和「調整筆刷」的間隔相同。`blendVersion` 維持 5，沒有新增欄位，也不改寫舊紀錄。
- 舊照片的變化：
  - 點距在半徑四分之一以內的筆畫，修正前後逐像素相同。
  - 點距較寬但沒斷的柔邊筆畫，效果會稍微變強。一組星空實拍的亮度最多差約 5%。
  - 斷成點的筆畫變成連續的一筆。
- 和先前的做法不同：D-018 第 6 項、D-057、D-059 與 D-062 都讓舊照片維持原樣，這次是例外，不適用到其他修正。D-013 的「舊筆刷維持原樣」只剩資料格式仍然適用。
- 理由：斷點不是使用者要的效果。若舊圖層保留原畫法，在上面補畫也還是會斷，要刪掉重畫。檢查時連得上的 Mac 照片資料夾都沒有用過這種筆刷，iPad 備份裡只有一張測試照片用過，修正前後相同。離線的來源沒有檢查。
- 代價：長筆畫比較慢。150 個點時，預覽大小從約 0.05 秒變成 0.1 秒，全尺寸從約 0.75 秒變成 1.4 秒。10 到 40 個點的預覽差不到 3 毫秒。
- 相容：沒有這項修正的 App 仍會畫出斷點。Mac 和 iPad 要一起更新，兩端看起來才會相同。
- 範圍：只核准修正、測試與本機提交。推送、合併與安裝另外詢問。

## D-082　LumaHarbor 改名為 Rinascura，並採用「暗穹破曉」圖示

- 日期：2026-12-31
- 決定：使用者定案。Mac 與 iPad 都顯示 Rinascura，不加 Pad、Pro 等後綴。品牌字標 RINASCURA，圖示名稱「暗穹破曉」，中文標語「讓影像在暗處重生」，英文標語「Bring images to light.」。
- 兩版圖示分工，不重新設計、不重新投票：
  - D 版：App 圖示、App Store 圖示、兩端還沒加入照片來源時的首次使用畫面。
  - A 版：Mac「關於 Rinascura」視窗、iPad 設定裡的「關於 Rinascura」、README、未來官網。
  - 圖庫、修圖、全螢幕不放 Logo。不加啟動畫面、等待動畫或浮水印。沒有搜尋結果、離線、權限錯誤等畫面保留原本的功能圖示。
- 正式資產在 [`Resources/Brand`](../../Resources/Brand/README.md)。候選稿留在 `claude/brand-candidates`（`a4a3cd6f`），只作設計來源。
- **只改看得到的名稱。**下列內部識別都不改，因為舊圖庫、設定與授權靠它們找到資料：
  - Bundle Identifier（Mac `org.lumaharbor.LumaHarbor`、iPad `org.lumaharbor.LumaHarborPad`）、簽署、權限檔、執行檔名稱、Swift package、module 與 target 名稱。
  - `Application Support/LumaHarbor`、`library.sqlite`、`.lumaharbor`、偏好設定的 key、預設集與備份檔的格式、快取、照片來源授權、資料庫 schema。
  - 寫進檔案或用來算識別碼的字串，例如疊圖 DNG 的標記與照片指紋。
- 不做資料搬移。以後要改上面任何一項，先提出原因、備份、回復與驗證方式，等使用者同意。
- App 名稱與執行檔名稱分開：Mac 的檔案是 `Rinascura.app`，裡面的執行檔仍是 `LumaHarbor`。安裝腳本會先備份，再把 `/Applications` 裡識別碼相同的舊 `LumaHarbor.app` 移到垃圾桶，所以不會留下兩份。識別碼不同的 App 不會被動到。
- 圖示只有一份來源 `Resources/AppIcon.icon`，由系統加圓角並產生深色與單色版本。同時放舊式的小圖示時，Xcode 27.2 不會採用，所以 16、24、32 px 的微調版是另外的資產，不在 App 圖示裡。
- 不註冊商標或網域，不發布 App Store。合併與正式安裝要等使用者看過驗收結果。

## D-083　GitHub 倉庫改名為 Rinascura，專案資料夾只加捷徑

- 日期：2026-12-31
- 決定：使用者要求 GitHub 倉庫與專案資料夾也改名。倉庫從 `unizalin/LumaHarbor` 改為 `unizalin/Rinascura`，已完成。
- GitHub 會把舊網址、舊的 PR 連結與舊的 `git` 位址轉到新的。不要再用 `LumaHarbor` 建立新倉庫，否則轉址會失效。歷史文件裡的舊連結保留不改。
- 專案資料夾仍是 `LumaHarbor`。使用者選擇只在旁邊加一個捷徑（symlink）`Rinascura`，指到原資料夾。原因：正式圖庫的照片來源 `Sony-ARW` 在 `Fixtures/Private/Sony-ARW`，改資料夾名稱會改變照片的路徑，也會影響既有的 worktree。
- 新的 worktree、腳本與設定繼續使用原資料夾的路徑。刪除捷徑不會影響原資料夾。以後要真的改資料夾名稱，先用複本試做，再備份並取得使用者同意。
- D-082 列出的內部識別仍然不改：識別碼、執行檔、module、target 與資料路徑。
