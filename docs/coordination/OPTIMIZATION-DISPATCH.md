# LH-OPT-B 派工與審查

[主計畫](../superpowers/plans/MASTER-PLAN.md) · [任務表](OPTIMIZATION-STATUS.md) · [中斷接續](RESUME.md) · [交接模板](HANDOFF_TEMPLATE.md)

依 [D-048](DECISIONS.md)，Claude Code 自 2026-12-22 起承接原由 Codex 負責的架構與優化方向。

## 方案 B 的接單指令

```text
Claude Code 主持架構與開發。先依 AGENTS.md 核對 CURRENT、MASTER-PLAN、OPTIMIZATION-STATUS、
RESUME 與最近交接。使用者決定方向與核准範圍。
先回報已授權的任務 ID、差異、可用證據、缺口和唯一下一步。
若只有文件確認或「繼續」，不推定已核准新開發、更新裝置或整合。
有明確任務授權後，先逐項判斷能否沿用證據，再指定一位作者、獨占路徑與必要審查。
不接觸正式圖庫。沒有新的判定目的，不請使用者重做已完成的操作。
```

## 分工與決策權

| 角色 | 必須交付 | 邊界 |
| --- | --- | --- |
| Claude Code，架構與優化方向 | 依使用者目標提出優先級、依賴、資料與畫質限制、量測方法、成功及停止條件。核對實際進度與技術偏差 | 重大取捨先附替代方案與風險，交使用者決定。架構提案不等於開工授權 |
| Claude Code，開發負責人 | 在核准範圍內決定實作拆分、作者、順序細節與互斥路徑，安排審查，處理阻礙，核對證據並技術終驗 | 牽涉目標、架構、跨模組邊界、優先級或門檻的變更，先附原因、成本與回復方法，等使用者決定。Claude 若經使用者核准親自寫入，須由另一代理獨立審查 |
| Codex 或 Gemini | 一任務一位作者，另一方唯讀交叉審查 | 作者修正發現，審查者不可改檔代修。Sol、Muse 依下列規則另審 |
| 使用者 | 確認產品方向、範圍與階段放行，決定尚未授權的外送、安裝及整合 | 不要求逐筆扮演自動測試。技術驗收和產品放行分開記錄 |

## 先看差異，再決定驗收

1. Claude 先查[證據 ID](OPTIMIZATION-STATUS.md)。一列只回答一個可觀察行為。以「平台、流程、預期結果、受影響的程式與依賴、輸入、環境、操作與快取條件」核對，保留原 build、revision、日期、來源及限制。
2. 比較基準、實際工作樹、未追蹤檔與依賴。共用編輯器、模型、渲染、資料格式、資源設定和作業系統互動也算影響範圍。無法確定影響時，先列不確定點並做最小自動檢查。
3. 同一行為、條件與依賴未變，引用原紀錄並寫出依據。沿用只說明舊版確實驗過哪些行為，不登錄為新版新測 PASS。缺口保留原狀。新版次、換帳號或交接本身都不要求重做整批。
4. 有實質變更，只補受影響測試和相鄰回歸。先比對程式、合成輸出與自動測試，能據此回答就不再要求人工操作。原定完整套件、同版審查、隱私、實機與發布必要條件照舊，不因沿用操作紀錄而免除。
5. 只在新行為、明確受影響的既驗功能、證據互相衝突或必要實機缺口無法自動判定時，才安排人工驗收。Claude 在同一候選穩定後集中一次提出，列明原證據、這次差異、操作、判準與停止條件。已回報的結果立即登記。若裝置不可用，記 NOT RUN，先做其他已授權工作。

| 變動 | 沿用 | 最小新增檢查 |
| --- | --- | --- |
| 只改文件、報表或判讀器 | 原 UI 操作與原始樣本 | 文件差異、測例及邊界。新算法另列分析，不改舊判、不重做天空操作 |
| 調整實機計時點 | 已驗天空功能、匯出與色標 | 只補新量測缺少的欄位，先自動對照。不得把自動、手點、冷載、快取相互代換 |
| 匯出彈窗或目的地變更 | 未變的遮罩生成與鍵盤操作 | 僅補受影響的顯示、格式、取消或權限。原分享取消沒有外送許可，新增照片也不沿用上次授權 |
| 共用渲染、儲存或模型變更 | 不受波及的獨立操作 | 先評估兩平台依賴，補同值預覽、無損匯出、重開與復原。涉及資料、並行或大重構另走加審 |

同版 `dev-flow` 仍須符合原核准命令、完整 revision 與各段 END。`STALE` 只讓該次證據失去當版效力。重跑必要檢查、交叉審查與終驗，人工部分依上表獨立判斷。不要為刷新敘述而改寫已驗的原型或報告，新增結論記入協調文件。若發現確切錯誤，仍由原作者修正並按新版本複審。

## 審查與安全

- 依本機 `~/.ai-rules/development.md`、`~/.ai-rules/agent-index.md` 與 `dev-orchestrator` 現行規則核對實際可用角色。共用文件不保存登入、配額、模型內部狀態或私人工作目錄。
- 資料遷移、權限、並行一致性、不可逆操作與介面相容性屬 `high_risk`。大型重構使用 `refactor`。兩者均須另交 Muse 人工審查。依本機 `dev-orchestrator` 的 `balanced` 規則，非小型實作另由 Sol（Codex 的唯讀 `verify` 角色）核對驗收證據。Sol 不取代交叉審查或 Claude 驗收。
- 指派角色不授予執行或對外傳送權限。缺代理、模型、授權或必要證據時明列缺口，保留成果，僅繼續不受影響且已核准的工作。不得代簽、調整帳號或自行啟動付費代理。
- 新任務依[共用 Git 工作流程](SHARED_GIT_WORKFLOW.md)及實際授權，從核實過的最新 `origin/main` 建立專用分支及 worktree。不得讓兩位作者共用可寫目錄或重疊檔案。已中斷的任務先走[復原流程](RESUME.md)。
- 多個代理各自回傳任務結果，指定的協調文件寫入者統一更新任務表及當前狀態。保存交接與核准 Git 整合是兩個步驟。

只有使用者明確准許的內容才可交給指定服務。上一批七份檔案與去識別數字的授權不擴及新檔、其他用途或正式資料。方案文件的單人整理不自動發起跨代理開發。

## 每次派工必填

將以下欄位填成一份任務單供指定代理核對。僅使用經核准的工具與工作階段。路徑使用 repo 相對路徑，工作樹的本機位置透過分支與 `git worktree list` 查詢。

```text
專案與計畫        LumaHarbor / LH-OPT-B
任務識別          計畫 ID、dev-flow ID、原任務 ID（如改派）
實際授權          日期、核准者、可執行動作、禁止事項與停止條件
版本與所有權      工作樹分支、base 完整 SHA、HEAD、寫入者、交叉審查者
架構依據          技術目標、順序、不可變條件與停止點
證據差異          舊證據 ID、版次與範圍、直接與間接依賴、沿用理由、新增檢查
人工缺口          無則填無。有則列無法自動判斷的原因及一次集中操作單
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

## Claude 首批工作單

依 D-034 啟動下列三項。這是原工作單，實際範圍、終驗、已用完的裝置授權與停止點以[首批交接](2026-12-18-lh-opt-b-15-batch1.md)為準。不得重新派出已結案項目。

| 工作單 | 建議執行與覆核 | 交付、拒收條件與分界 |
| --- | --- | --- |
| B0-RECON | Claude 唯讀核對兩筆 `READY_FOR_ACCEPTANCE`。Codex 評估候選與主線依賴 | 引用 E1、E2 和原 revision。只列仍缺的條件。不得以工作樹尚未整合為由重跑使用者流程。缺少同版必要證據不能結案 |
| AI-2P | Codex 受派開發，Gemini 唯讀審查，Sol 驗證 | 在新工作樹使用核准的原型副本，候選目錄 `Tools/OneTapPrototype/`。不得修改 A1 原樹、正式編輯器、圖庫或 XMP。先交 3 路預覽、手調鎖定、過期結果及零寫入證據；未達標不擴至 UI |
| B0-DIAG-03 | Claude 協調單一裝置時段，獲准的本機操作者執行，另一人核對去識別數字 | 使用已驗工具 `Tools/PadInteractionQA/`。先核對同一候選、有效簽章和 QA 身分，不清快取，不使用相簿或雲端。任一不符即停。自動記錄不能背書手勢或選單 |

開工前逐檔登記。僅本批的初修六檔限 Claude 及 Gemini，匯出四檔限 Claude，附必要派工摘要與去識別測試數字。未知版次、額外資料和後續任務不得沿用本次對外審查授權。整合與簽裝需分開確認。

## 舊任務路徑索引（不是新授權）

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
