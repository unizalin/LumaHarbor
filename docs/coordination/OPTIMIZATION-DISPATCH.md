# LH-OPT-B 派工與審查

[主計畫](../superpowers/plans/MASTER-PLAN.md) · [任務表](OPTIMIZATION-STATUS.md) · [中斷接續](RESUME.md) · [交接模板](HANDOFF_TEMPLATE.md)

## 給 Claude Code 的首次指令

```text
請以 Claude Code 主持 LumaHarbor 方案 B。先唯讀，依 AGENTS.md 讀取共用文件。
若主線尚未收錄 Phase 0A，從 git worktree list 找到 codex/lh-opt-b-0a 並進入原工作樹查閱。
從 CURRENT.md、MASTER-PLAN.md、OPTIMIZATION-STATUS.md 和最近交接還原進度。
核對遠端、實際工作樹、原任務與 dev-flow。分開列已實作、已安裝及通過驗收的項目。
回報與上次的差異、有效授權、負責人、未過項及唯一下一步。
若仍在 Phase 0A 送審，只交付文件審查結果，等使用者確認。
未核准的任務維持待核准，不啟動代理、建置、簽章、安裝或 Git 整合。
已有有效指派時，只恢復相同範圍，不重排、重做或自行擴張權限。
```

## 角色與權限

Claude Code 拆解目標、核對使用者授權、指派單一寫入者、檢查證據並最終驗收。Codex 寫入時由 Gemini（agy）唯讀審查，Gemini 寫入時由 Codex 唯讀審查。審查者不得直接修改受審成果。發現缺失交原作者修正。

- 依本機 `~/.ai-rules/development.md`、`~/.ai-rules/agent-index.md` 與 `dev-orchestrator` 現行規則核對實際可用角色。共用文件不保存登入、配額、模型內部狀態或私人工作目錄。
- 資料遷移、權限、並行一致性、不可逆操作與介面相容性屬 `high_risk`。大型重構使用 `refactor`。兩者均須另交 Muse 人工審查。依本機 `dev-orchestrator` 的 `balanced` 規則，非小型實作另由 Sol（Codex 的唯讀 `verify` 角色）核對驗收證據。Sol 不取代交叉審查或 Claude 驗收。
- 指派角色不授予執行或對外傳送權限。缺代理、模型、授權或必要證據時明列缺口，保留成果，僅繼續不受影響且已核准的工作。不得代簽、調整帳號或自行啟動付費代理。
- 新任務依[共用 Git 工作流程](SHARED_GIT_WORKFLOW.md)及實際授權，從核實過的最新 `origin/main` 建立專用分支及 worktree。不得讓兩位作者共用可寫目錄或重疊檔案。已中斷的任務先走[復原流程](RESUME.md)。
- 多個代理各自回傳任務結果，指定的協調文件寫入者統一更新任務表及當前狀態。保存交接與核准 Git 整合是兩個步驟。

## 本次 Phase 0 的界線

依 [D-023](DECISIONS.md)，整合 0A 後只派 B0-01 至 B0-06。Claude 負責派工與驗收，實際查核者和交叉審查者見[任務表](OPTIMIZATION-STATUS.md)。B0-03、B0-04 以已安裝版進行實機驗收，只用隔離測試資料。B0-05 先核實描述檔，過期或無法連線的 iPad 項目記 `BLOCKED`，實測記 `NOT RUN`，不重新簽章或安裝。可另跑既有自動測試，須分開記錄環境與限制。B0-06 只盤點。交付後等使用者確認。

## 每次派工必填

將以下欄位填成一份任務單供指定代理核對。僅使用經核准的工具與工作階段。路徑使用 repo 相對路徑，工作樹的本機位置透過分支與 `git worktree list` 查詢。

```text
專案與計畫        LumaHarbor / LH-OPT-B
任務識別          計畫 ID、dev-flow ID、原任務 ID（如改派）
實際授權          日期、核准者、可執行動作、禁止事項與停止條件
版本與所有權      工作樹分支、base 完整 SHA、HEAD、寫入者、交叉審查者
目標與限制        可觀察的結果、依賴、不得改變的行為、復原方案
規則與模式        適用文件及修訂、實際已讀確認、工作模式、工具與權限
獨占檔案          逐檔列出可新增或修改的路徑，其他路徑唯讀
驗證              每個檢查名稱、完整命令、預期結果、實機或素材條件
交回              實際差異、出碼、測試數與跳過、revision、風險、下一步
審查與驗收        各必要角色、證據位置、Claude 判定，未執行保留 NOT RUN
```

**給 Codex 或 Gemini 的接單指令**

```text
只接收本任務單列明的工作。先回報你實際讀到的規則、任務 ID、角色、工作樹分支、
base、HEAD、修改範圍與驗收條件。與實際授權或 dev-flow 不一致就保持唯讀。
若你是審查者，只回報受審版本、位置、證據、風險和建議。若你是寫入者，
只改指定檔案。每次中斷依 RESUME.md 留下接續點，不得自行通過或整合成果。
```

## 首輪任務單的技術範圍

下表是開工前核對的候選路徑。不得整個目錄授權。若需新檔，先指定完整檔名及核准範圍。測試共用同一檔或同一裝置時改為串行。

| ID | 路徑或證據入口 | 交付與檢查 |
| --- | --- | --- |
| B0-01、B0-02 | [CURRENT](CURRENT.md)、[舊計畫](../superpowers/plans/2026-12-11-next-wave.md)、[任務表](OPTIMIZATION-STATUS.md) | 核對 PR、SHA 與核准範圍，只記錄有差異的狀態 |
| B0-03 | [PR #100 複驗步驟](../testing/reports/2026-12-14-w3-device-fixes-2.md) | Mac 多選、輸入法、色點 AXHelp。iPad 三種觸點變化、無捲動快切、可寫與拒寫 XMP。逐項留證 |
| B0-04、B0-05 | [天空實機項目](../testing/reports/2026-12-14-w3-2-ai-sky-b.md)、[裝置同步規則](SHARED_GIT_WORKFLOW.md) | 先核實效期、實際安裝版和模型。M1 iPad、M1 Mac、ProRAW 與 VoiceOver 分列，無裝置不推定通過 |
| B0-06 | `git worktree list --porcelain`、各分支的 `git status`、基準與差異 | 清冊只列分支、版本、是否整合、未提交歸屬。禁止清理 |
| B1-01 | `Sources/PhotoLibraryCore/Service/PhotoLibraryService.swift`、`Index/PhotoIndexStore.swift`、`Index/SQLiteDatabase.swift`、`Access/ApplicationSupportLocations.swift`、`Sidecar/PhotoLabelSidecar.swift`，後四項同屬 `Sources/PhotoLibraryCore/` | 先由 `Tests/PhotoLibraryCoreTests/PhotoDocumentStoreListingTests.swift` 建隔離案例。核對 `PhotoIndexMigrationTests`、`CurationDurabilityTests` 與 `LibraryLifecycleTests`。先送保存與回復設計 |
| B1-02 | `Sources/RawProcessingCore/Vision/DETRSkyModel.swift`、同目錄 `SkyMaskConfidence.swift`、`Tests/RawProcessingCoreTests/DETRSkyMaskTests.swift` | 比較 `classIDs` 與機率輸出，對照 [W1-1](../testing/reports/2026-12-11-ai-sky-spike.md)。唯讀查證，不下載模型或改 D-021 |
| B1-03 | `Sources/EditorCore/EditorSession+SkyMask.swift`、同目錄 `EditorSession+Preview.swift`、`Tests/EditorCoreTests/EditorSessionSkyMaskTests.swift` | 測試三個警告時點與快照比較。需改 `SkyMask.swift` 或 `DETRSkyModel.swift` 時先確認新增範圍並與 B1-02 錯開 |
| B2-01 | `Sources/LumaHarborApp/ViewModels/LibraryViewModel.swift`、`Sources/EditorCore/LibraryQueryEngine.swift`、`Tests/LumaHarborAppTests/LibraryQueryWiringTests.swift` | 分開量測首批、完整結果、掃描與同查詢刷新。保留 Mac 全選及 iPad 視窗語意 |
| B2-02 | `Sources/PhotoLibraryCore/Cache/ThumbnailProvider.swift`、`Sources/RawProcessingCore/Preview/DecodedPreviewCache.swift`、`Sources/RawProcessingCore/Pipeline/ImageRenderService.swift` | 依[驗收規格](../superpowers/specs/2026-12-15-core-architecture-optimization.md)比對解碼、UI、GPU。兩項 B2 任務均不改產品 |

## dev-flow 操作順序

下列查詢只預覽分工。`plan` 不建立指派，`list` 只列本機未結案任務。

```sh
~/.local/bin/dev-flow list
~/.local/bin/dev-flow plan --task high_risk --writer codex
~/.local/bin/dev-flow plan --task existing_system_feature --writer gemini
```

1. 以下 `dev-flow` 指 `~/.local/bin/dev-flow`，`ID` 代入實際登記識別碼。先核對實際核准範圍。單人文件整理與純唯讀調查可用 Git 文件留證。跨代理寫入前，Claude 在乾淨的任務工作樹核對 `dev-flow start --help`。以未使用的 ID 登記 `--task`、`--writer`、`--goal`、`--base`、每一個 `--file` 與每一個 `--check '名稱=完整命令'`。只有真實授權已具備時才可傳入 `--approved`。
2. Claude 核對 `dev-flow brief ID`。寫入者先查 `dev-flow status ID`。核對分支、檔案、revision、負責人、必要審查及測試。以下為已核准後可選用的測試命令，各項分別登記，不得把規劃中的命令記成已執行。
3. 透過 `dev-flow run ID 名稱 -- 命令及參數` 執行同一命令。檢查實際測試數、出碼、失敗與跳過。產品變更另核對完整測試、兩端適用的 Release 建置、隱私掃描及實機證據。開啟真模型測試需另有可用的已驗證模型。
4. 再查 `status`。以 `dev-flow packet ID --part 1` 起逐段核對差異，確認授權及去識別後再送審。以真實回覆、同一 revision、每段 END 尾碼和證據登錄 `dev-flow review`。任何 `STALE` 均須重驗受影響的測試與審查。
5. `dev-flow verify ID` 回報 `READY_FOR_ACCEPTANCE` 後，Claude 仍須核對實機、差異與全部條件。只有 Claude 可在對應工作樹執行 `dev-flow finish`。未達條件記 `NEEDS_REVISION` 或 `BLOCKED`。結案不授權提交、合併、推送或發布。

```sh
swift test --filter 'PhotoDocumentStoreListingTests|PhotoIndexMigrationTests|CurationDurabilityTests|LibraryLifecycleTests'
swift test --filter 'EditorSessionSkyMaskTests|DETRSkyMaskTests|SkyMaskConfidenceTests|SkyMaskRenderTests'
swift test --filter 'LibraryQueryWiringTests|LibraryBrowserSessionTests|ThumbnailProviderTests'
swift test
git diff --check
```
