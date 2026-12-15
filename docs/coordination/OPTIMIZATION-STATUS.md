# LH-OPT-B 任務表

[主計畫](../superpowers/plans/MASTER-PLAN.md) · [正式產品狀態](CURRENT.md) · [派工](OPTIMIZATION-DISPATCH.md) · [接續](RESUME.md) · [驗收規格](../superpowers/specs/2026-12-15-core-architecture-optimization.md)

## 現在從哪裡接

| 項目 | 目前紀錄 |
| --- | --- |
| 日期與任務 | 2026-12-15 · `LH-OPT-B-0A` · `REVIEW` · 等待使用者確認文件 |
| 已授權 | [D-022](DECISIONS.md) 的單人文件建置。Codex 撰寫，Claude Code 後續主持。無產品開發、外部派工或整合授權 |
| 工作現場 | `codex/lh-opt-b-0a` · 基準 `1deed8ee4aec3f093b68a247f5d2fb20acfcd06f` · [最近交接及檔案清單](2026-12-15-lh-opt-b-0a-handoff.md) |
| 本機派工 | 編製時 `dev-flow list` 為 `[]`。文件工作未建立跨代理任務。無接手寫入者 |
| 唯一下一步 | 使用者審閱 Phase 0A。Claude 或 Codex 可唯讀核對本次文件。沒有新授權就停在此處 |

**確認文件與核准產品開發分開記錄。** 下表列的是提案，負責欄不構成指派。表中的 B1 編號屬於 LH-OPT-B，和 0.2.0 的 B1 筆刷驗收分開追蹤。

## 首輪提案

| ID | 工作和交付 | 建議執行／交叉審查 | 前置或限制 | 狀態 |
| --- | --- | --- | --- | --- |
| B0-01 | 比對 Git、安裝、開發分支與阻礙 | Claude 主持／Codex 核對 | 唯讀重查最新遠端 | PENDING_APPROVAL |
| B0-02 | 校對原計畫與實際結果，確認首輪任務單 | Claude 主持／Codex 核對 | B0-01，沿用本表 | PENDING_APPROVAL |
| B0-03 | PR #100 多選數字鍵、色點、iPad 比較與 XMP 複驗 | Codex／Gemini | B0-01，裝置可用 | PENDING_APPROVAL |
| B0-04 | PR #101 分平台天空速度、記憶體與品質報告 | Codex／Gemini | B0-01，與 B0-03 分時 | PENDING_APPROVAL |
| B0-05 | 查 iPad 描述檔效期與簽章需求 | Claude 安排／Codex 核對 | 首次紀錄到期日 2026-12-18，先核實。安裝另授權 | PENDING_APPROVAL |
| B0-06 | 工作樹歸屬、未提交與獨有差異清冊 | Gemini／Codex | 僅盤點 | PENDING_APPROVAL |
| B1-01 | 原地色標隔離重現、保存與復原設計、核准後修正 | Codex／Gemini＋Muse | B0-02，遷移另審 | PENDING_APPROVAL |
| B1-02 | D-021 與 DETR 輸出及實拍品質差異報告 | Gemini／Codex | B0-02，沿用 B0-04，無模型變更 | PENDING_APPROVAL |
| B1-03 | 記憶體警告與快照重複偵測的回歸測試、修正 | Codex／Gemini＋Muse | B0-02，先留原版證據 | PENDING_APPROVAL |
| B2-01 | 合成索引與線上圖庫量測 | Gemini／Codex | B0-02，先固定環境 | PENDING_APPROVAL |
| B2-02 | 解碼、縮圖、UI、Core Image 與 GPU 分項成本 | Codex／Gemini | 同 B2-01 基準。先量測 | PENDING_APPROVAL |

## 後續提案

B2-03 起先由 Claude 比對量測收益、回歸風險與估算，送使用者決定。每項大型重構和高風險變更另交 Muse，獨立驗證與最終驗收依派工規則執行。

| ID | 工作與驗收重點 | 建議開發／交叉審查 | 狀態 |
| --- | --- | --- | --- |
| B2-03 | 縮圖並行上限，保留同鍵合併及取消 | Gemini／Codex | PENDING_APPROVAL |
| B2-04 | 增量掃描及排序，維持虛擬副本順序 | Codex／Gemini | PENDING_APPROVAL |
| B2-05 | 合併圖庫刷新，過期結果不得覆寫新查詢 | Codex／Gemini | PENDING_APPROVAL |
| B2-06 | 全選、跨頁範圍、錨點、底片列及前後張 | Codex／Gemini | PENDING_APPROVAL |
| B2-07 | 長時間壓測、記憶體回落、十萬筆合成圖庫 | Gemini／Codex | PENDING_APPROVAL |
| B3-01 | EditorSession 狀態責任與可測試的拆分順序 | Codex／Gemini | PENDING_APPROVAL |
| B3-02 | 預覽排程、取消、切圖後晚到結果 | Codex／Gemini | PENDING_APPROVAL |
| B3-03 | AI 與影像資源優先順序，避免拖曳卡頓 | Codex／Gemini | PENDING_APPROVAL |
| B3-04 | 筆刷、連續手勢及中斷復原 | Codex／Gemini | PENDING_APPROVAL |
| B3-05 | 儲存、快照、批次復原與重做 | Codex／Gemini | PENDING_APPROVAL |
| B3-06 | 共用調整面板，維持各平台操作與無障礙 | Gemini／Codex | PENDING_APPROVAL |
| B3-07 | 以行為測試保護每次重構與跨平台契約 | Gemini／Codex | PENDING_APPROVAL |
| B4-01 | 來源授權、離線與重新連線 | Codex／Gemini | PENDING_APPROVAL |
| B4-02 | 掃描與索引責任分離 | Codex／Gemini | PENDING_APPROVAL |
| B4-03 | Sidecar、XMP 與不可重建資料保護 | Codex／Gemini | PENDING_APPROVAL |
| B4-04 | 異常終止後復原及重試 | Codex／Gemini | PENDING_APPROVAL |
| B4-05 | 虛擬副本與資料完整性回歸 | Gemini／Codex | PENDING_APPROVAL |
| B5-01 | AI 降噪六項決策與原型提案 | Claude 主持，Gemini 調查，Codex 評估整合 | PENDING_APPROVAL |

## 更新規則

- `PENDING_APPROVAL` → `READY` → `IN_PROGRESS` → `REVIEW` → `VERIFY` → `DONE`。只有明確核准且前置就緒才轉 `READY`。修正退回原寫入者。Claude 確認必要證據後才轉 `DONE`，整合另記。
- 中斷時改 `PAUSED` 並記原因與原階段，缺必要條件改 `BLOCKED`。狀態不取代測試結果或 `dev-flow` 的狀態。復原核對失敗時保持唯讀。
- 每次核准、換手或階段變更時，Claude 指定一名協調文件寫入者更新本表，連結該任務交接。記錄日期、核准範圍、實際任務 ID、分支、基準、寫入者、審查者、revision、指令與證據、阻礙及下一步。舊紀錄保留，並行任務各有一個接續點。
- 產品基準、擁有者或下一步變更時同步 [CURRENT.md](CURRENT.md)。實作分支未包含協調檔案授權時，傳回證據供協調者另行更新，避免多個代理同改本表。

## 待辦清單

| 來源 | 保留項目 | 重新排程條件 |
| --- | --- | --- |
| [舊計畫](../superpowers/plans/2026-12-11-next-wave.md) | 預設集資料共用、匯出表單整併、智慧收藏集、圖庫備份、真正 1:1 放大 | 先說明用途及影響，使用者決定優先順序 |
| [產品路線](../superpowers/specs/2026-12-07-lightroom-replacement-roadmap.md) | AI 人物遮罩、自動水平與構圖等後續需求 | 保留在日常 Lightroom 流程之後 |
| [現有驗收缺口](CURRENT.md) | HEIC 開檔的產品決定、灰卡與 Lightroom 參考、實體鍵盤、Pencil、SD 卡和 VoiceOver | 既有 gate 仍有效，依素材、設備及原授權補驗 |
| 維運 | 清理歷史工作樹 | B0-06 盤點後逐項另核准，保留未提交與未整合成果 |

新增項目要記錄實際問題、證據、影響、建議優先度與確認條件。緊急資料風險先停受影響的寫入。一般建議不插隊。
