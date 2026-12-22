# 方案 B v1.5｜架構盤點與接續交接

## Status

DONE_WITH_CONCERNS

文件整理交由使用者確認。沒有派工、產品開發、裝置驗收或放行。正式圖庫完全隔離。

## 接續紀錄

| 欄位 | 紀錄 |
| --- | --- |
| 日期與工作 | 2026-12-18，LH-OPT-B-15，單人協調文件。原工作 LH-OPT-B-0 與各自 dev-flow 任務保留，見[證據索引](OPTIMIZATION-STATUS.md) |
| 授權與分工 | 使用者已指定 Codex 主持架構、優化方向與進度盤點。Claude Code 主持開發、派工及技術終驗。本文件由 Codex 單獨撰寫，無跨代理寫入、無開發任務登記，未另送審、未獲本批技術終驗 |
| 接續狀態 | PENDING_APPROVAL。最後一項為文件與來源核對。無執行中的產品命令，不啟動建置或簽裝。僅原工作樹可恢復 |
| 驗收差異 | 本次只改文件，沿用 K1、P1、P2、E1、E2、S1、S2、S3、A1、D1 的原版結果及限制。沒有新版實機結論 |
| 人工操作 | 不用操作。只有 v1.5 計劃待決。未授權第 12 版獨立 QA 簽裝、提交或後續產品任務 |

## Git state

- 寫入者與文件樹所有人為 Codex。`codex/lh-opt-b-15` 基於經核對的 `origin/main`。建立時 base 與 HEAD 都是 `c8caa3d56e473494c67c27fac07c4c66a565eb97`，領先與落後均為 0，沒有 upstream。
- 產品基準為 `df9800ba559e4875ea1d1984c57fa1097d4a8af1`。其後至本次主線只有文件差異。原 v1.4 位在 `codex/lh-opt-b-0` 的 `cb2b9182e4b45d70e144608ffa48c2f063dcd6bb` 加原未提交內容。本次沒有切換或覆蓋其他工作樹。
- 沒有新 commit、push、merge、rebase、清理或所有權移交。其他工作樹、遠端與新 clone 尚不會自動讀到本文件。

## Changes

### 主線與 v1.4 的實際差異

| 查核點 | 專案現場 | v1.5 建議 |
| --- | --- | --- |
| 進度與任務 | 主線的任務入口仍停在 D-023。原協調樹到 D-031，仍將已驗收的 AI-2 和 B0-DIAG-02 列為下一批。只看 `dev-flow list` 會漏掉已結案的成果 | [任務表](OPTIMIZATION-STATUS.md)記錄十個原任務的 revision 和十組驗收證據。切換帳號先核對原分支與檔案，不用任務清單的空白推論進度 |
| 天空策略 | [開圖流程](../../Sources/EditorCore/EditorSession+Opening.swift)仍呼叫 `startSkyModelPrewarm()`。[天空工作](../../Sources/EditorCore/EditorSession+SkyMask.swift)執行預熱。按需候選移除了開圖呼叫 | 以 D-028 按需候選為比較對象。避免把舊預熱實驗疊回去。D-030 上限獨立於主執行緒反應及成像品質 |
| 編輯生命週期 | [EditorSession](../../Sources/EditorCore/EditorSession.swift)仍持有天空、預覽、直方圖與自動儲存等任務。[排程器](../../Sources/RawProcessingCore/Preview/PreviewScheduler.swift)已有 token 與取消，[預覽](../../Sources/EditorCore/EditorSession+Preview.swift)檢查 generation，[儲存](../../Sources/EditorCore/EditorSession+Saving.swift)有延遲及沖清機制 | 先測切圖、手勢、取消與晚到回傳。初修提案綁照片、修訂、裁切和請求版本，僅套用才進正式歷史。不重寫已存在的排程器 |
| AI 範圍 | 主線 Sources 與 Apps 找不到 `OneTapAnalyzer`。原型能用真 Vision 建議保護高光，並非曝光、色溫、陰影、Tint 都已接通。天空模型和初修前景分析有不同用途 | 延續 A1 做隔離預覽，以原始參數與同值渲染作對照，先證明取消不寫入。產品入口仍在 AI-3，盲評與跨端驗收仍在 AI-4 |
| 資料保護 | [PhotoLibraryService](../../Sources/PhotoLibraryCore/Service/PhotoLibraryService.swift)有 XMP 拒寫時的索引回退和 `resetRebuildableLocalData()`。[PhotoIndexStore](../../Sources/PhotoLibraryCore/Index/PhotoIndexStore.swift)保存原地色標 | 拒寫後重開成功無法證明重建資料仍在。B1-01 先驗唯一副本的復原風險。沒有執行重建、清庫或遷移 |
| 大型圖庫 | [LibraryQueryEngine](../../Sources/EditorCore/LibraryQueryEngine.swift)分頁累積及發布。[ThumbnailProvider](../../Sources/PhotoLibraryCore/Cache/ThumbnailProvider.swift)已有同鍵等待者管理 | 先比較查詢、可見縮圖、介面刷新與記憶體成本。同鍵合併不代表跨照片已有資源上限。證據不足不指定瓶頸 |

### 舊候選的取捨

以 `git status --porcelain -uall` 列原工作樹變動路徑，逐檔比對交集與 SHA-256。以下均以 `codex/lh-b0-sky-on-demand` 的 23 檔為對照，未執行套用或試合併。

| 原候選 | 交集／該樹變動檔數 | 建議 |
| --- | --- | --- |
| `codex/lh-b0-sky` | 3／3 | 舊候選作回歸參考 |
| `codex/lh-b0-first`、`codex/lh-b0-recovery` | 各 4／4 | 查失敗恢復與遮罩正確性是否保留，不整批疊加 |
| `codex/lh-b0-mac-ready` | 8／8 | 保留壓力、取消及重試測例供比對，不恢復提前預熱 |
| `gemini/lh-b0-shortcut`、`codex/lh-b0-pad-swatches` | 各 0／2 | 保留獨立候選，未影響既驗流程時引用 K1、P2 |
| `codex/lh-b0-pad-export`、`codex/lh-b0-export-contract` | 0／3、0／1 | 兩件也彼此無同名路徑。待 Claude 核對兩份交付能否共同驗收，保留 E1、E2 的版本差異 |

有交集的四個舊天空分支，對應檔案均未逐位元組相同。路徑重疊無法證明行為都已涵蓋，路徑不同也無法證明整合沒有衝突。建議順序為先核對獨立操作及匯出契約，再單獨評估共用天空路徑。以後若獲准整合，按功能分批並保留可回復點。

## Verification

- 唯讀基準核對　`git ls-remote origin refs/heads/main`、`git rev-parse HEAD`、`git rev-list --left-right --count origin/main...HEAD`、`git worktree list --porcelain`、`git diff --name-only df9800b..origin/main` 均成功。產品路徑與舊產品基準的 `git diff --quiet` 出碼 0。
- 進度核對　`~/.local/bin/dev-flow list` 及各原工作樹的 `~/.local/bin/dev-flow status ID` 出碼 0。十筆內含七筆 VERIFIED、兩筆 READY_FOR_ACCEPTANCE、一筆 RELEASED。狀態不代表整合。另以 `rg` 和 `git grep` 查核上表列出的符號與路徑。
- 本批檢查　`git diff --check`、`git diff --quiet HEAD -- Sources Tests Apps Scripts Package.swift Tools`。使用 Python 3 標準函式庫核對清單、雜湊、相對連結、表格欄數、入口與證據 ID。兩項 Git 檢查及 Python 文件檢查的結束碼均為 0。已核對 10 份文件、202 處相對連結、29 項原任務與 10 組證據，未發現失效路徑或欄數錯誤。
- 產品測試執行 0 項。Swift、Xcode、簽章、裝置、介面、效能與實拍均 NOT RUN，沒有新增產品通過紀錄。未查正式圖庫，未啟動付費審查。

## Dirty files

下列九份文件和本交接 `docs/coordination/2026-12-18-lh-opt-b-15-handoff.md` 由 Codex 留在本樹，未暫存。不得用其他工作樹版本覆寫。主計劃與驗收規格承接原協調樹的 v1.4 內容。D-024 至 D-031 為跨樹索引，原文仍在原樹。其餘入口與派工記錄依 D-032、D-033 更新。以 `shasum -a 256 -- 檔案` 核對，交接本身不自算雜湊。

| 文件 | SHA-256 |
| --- | --- |
| `docs/superpowers/plans/MASTER-PLAN.md` | `686a2980d5f5bab63ea3116cea3160f7a341e8dba50ac2212fc7df09d2d1f81b` |
| `docs/superpowers/specs/2026-12-15-core-architecture-optimization.md` | `6a2dd2772a459901c2b0737de2989c7b8569ef8f0d03e8f3cb69a52db5ada34e` |
| `docs/coordination/OPTIMIZATION-STATUS.md` | `e0aade2f6e6f65e1b0a4e1d5ddf220f2a70d79f64520f6a14339035a49beae96` |
| `docs/coordination/OPTIMIZATION-DISPATCH.md` | `36fa020c6371d7bd05874c947bc6f0625d2e7276ad12d92aea7f0c1ad1cdb4d9` |
| `docs/coordination/RESUME.md` | `623a307fce14e0b2c0bb3b196cefb3007532b413243b3d78a29ac7d95b15d49f` |
| `docs/coordination/HANDOFF_TEMPLATE.md` | `836b718376c258f231749fdd4dda9e3f47d7e1178a9a4da973f4733b0dd54ed7` |
| `AGENTS.md` | `fe9d5b32885e7c5fffe632a34500d57dfb3ed9d10b5fefd2adab940ceb82d5d2` |
| `docs/coordination/DECISIONS.md` | `e6e96ebf07635703a6fde48b7736cba268c28d24421daadb0cd67474c1528aca` |
| `docs/coordination/CURRENT.md` | `ebbe2ff875c5657660e1d38ae7d022e514807d7d5185fb5728fec684ab837c19` |

## Concerns and blockers

- Phase 0 尚未整體放行。Mac 綠點提示、快捷鍵部分證據、天空卡頓、跨端差異及兩件匯出終驗分開處理。原機首次手點和自動組條件不同，不能推論卡頓成因。
- 原計劃、程式候選與證據仍分散。未核實原樹、版本或使用者範圍時只讀，缺證據先找交接，不要求使用者把所有動作重做。

## Next action

只請使用者審閱[方案 B v1.5](../superpowers/plans/MASTER-PLAN.md)及[派工規則](OPTIMIZATION-DISPATCH.md)。確認計劃不自動授權 QA 12 簽裝、下一批開發、Phase 1 或整合。維持正式圖庫隔離。

## Suggested skills

開發派工及換人時依 `dev-orchestrator` 與[復原流程](RESUME.md)核對。
