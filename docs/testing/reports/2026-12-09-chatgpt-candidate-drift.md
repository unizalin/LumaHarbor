# ChatGPT 照片分析候選分支漂移評估

日期 2026-12-09。評估結果 `DONE_WITH_CONCERNS`。**建議凍結候選。** Mac 單張功能移植工作量為 **M**，前提是真實帳號、方案與圖片模型可走通。實際合併演練發現 11 個內容衝突，Swift 建置與真人驗收均為 `NOT RUN`。

## 基準與範圍

| 項目 | Git 證據 |
| --- | --- |
| 本次主線 | `origin/main`，`43301998fea72e5253dc632880481c7ab0c4c072`。原工作樹為 detached HEAD，前後均乾淨 |
| 候選分支 | `codex/chatgpt-subscription-design`，HEAD `236d12f51d94405e229d7213c3b9b21984e23f51` |
| 共同基底 | `f416fece8324ba4d8f576db2399c3879892ed304`。主線獨有 109 個提交，候選獨有 3 個 |
| 候選提交 | `d1ecdf52cd7e13341d04638f32f1ac6e2d8db473` 規格，`712dcdf2168dabb301680f0e06699a064ecb6ce0` 產品與測試，`236d12f51d94405e229d7213c3b9b21984e23f51` 驗測與交接文件。兩個候選提交 `712dcdf` 與 `236d12f` 的差異均在 `docs/` |
| 協作紀錄 | `4330199` 的 `CURRENT.md` 記載整合主線為 `efaa668`、已安裝產品基準為 `5651a42`。`git diff --name-status efaa668..HEAD` 出碼 0，只列出 `docs/coordination/CURRENT.md`，因此採用指定的 `4330199` 做演練 |
| 本次交付 | Codex 只輸出儲存庫外的報告，Git 變更 0 檔、提交 0 筆，兩端 ref 未移動。Claude 以 `git merge-tree --write-tree --name-only` 獨立重現同樣 11 個衝突檔，再將報告提交到本路徑 |

依據為 `AGENTS.md`、`docs/coordination/{SHARED_AGENT_READ_PROTOCOL,SHARED_GIT_WORKFLOW,CURRENT,DECISIONS}.md`、多來源圖庫計畫、驗測規格與報告，以及協作設計、實作計畫和 iPad UI/UX 契約。功能比對使用 `docs/superpowers/specs/2026-12-03-product-gap-backlog.md` 的「ChatGPT 照片分析」段落，以及 `236d12f` 的候選設計、計畫、交接與原驗測報告。程式碼以 `f416fec`、`712dcdf`、`4330199` 三點比對。

## 合併演練

在 `../trial` 以候選的 detached HEAD 合入 `origin/main`。合併為 `FAIL`（出碼 1）。`git diff --name-status --diff-filter=U` 與 `git ls-files -u` 均出碼 0，確認 11 個檔案是雙方修改的內容衝突，各有 base、候選與主線的 index 項目。共 12 個衝突區塊。

| 衝突檔案 | 衝突實質 |
| --- | --- |
| `Sources/EditorCore/EditorSession.swift` | 兩處。① 候選對 `isShowingOriginal.didSet` 加入 AI 預覽失效。主線在同一區新增 iPad 筆刷遮罩覆蓋預覽狀態，顯示原圖時清除它。② 候選在 `setToolMode(_:)` 開頭使 AI 狀態失效，主線在同處離開白平衡工具時取消滴管。主線也在後續程式碼清除筆刷覆蓋預覽，整合時須保留這些效果 |
| `Sources/Localization/Resources/de.lproj/Localizable.strings` | 德文檔尾同點新增，候選 47 個 AI 鍵、主線 143 個鍵，交集 0 |
| `Sources/Localization/Resources/en.lproj/Localizable.strings` | 英文檔尾同點新增，候選 47 個 AI 鍵、主線 143 個鍵，交集 0 |
| `Sources/Localization/Resources/es.lproj/Localizable.strings` | 西班牙文檔尾同點新增，候選 47 個 AI 鍵、主線 143 個鍵，交集 0 |
| `Sources/Localization/Resources/fr.lproj/Localizable.strings` | 法文檔尾同點新增，候選 47 個 AI 鍵、主線 143 個鍵，交集 0 |
| `Sources/Localization/Resources/ja.lproj/Localizable.strings` | 日文檔尾同點新增，候選 47 個 AI 鍵、主線 143 個鍵，交集 0 |
| `Sources/Localization/Resources/ko.lproj/Localizable.strings` | 韓文檔尾同點新增，候選 47 個 AI 鍵、主線 143 個鍵，交集 0 |
| `Sources/Localization/Resources/zh-Hans.lproj/Localizable.strings` | 簡體中文檔尾同點新增，候選 47 個 AI 鍵、主線 143 個鍵，交集 0 |
| `Sources/Localization/Resources/zh-Hant.lproj/Localizable.strings` | 繁體中文檔尾同點新增，候選 47 個 AI 鍵、主線 143 個鍵，交集 0 |
| `Sources/LumaHarborApp/Views/SettingsView.swift` | 共用的 `.frame(width: 320)` 被候選改為固定 520 以容納 `ChatGPTAccountView`，主線改為 `.frame(minWidth: 320)` 並加上 `.font(.body)`、`.controlSize(.large)` |
| `docs/coordination/CURRENT.md` | 候選在開頭記錄 LH-AI-001 的歷史狀態，主線同位置改為「已驗證的產品基準」。主線的進行中分支與未通過項目已提到候選，可直接引用其歷史報告 |

語系衝突區的主線新增鍵涵蓋遮罩、XMP、批次同步及匯出。比對每份完整字典後，候選新增的 47 個鍵與主線所有鍵也沒有碰撞。`Package.swift`、`README.md`、`EditorView.swift` 由 Git 自動合併。這三個檔案仍須在移植時核對 target 依賴、工具列與雲端傳送說明。

## 既有 API 與行為漂移

下表的舊端以 `f416fec` 為基底，也列出 `712dcdf` 如何使用它。候選自有的 `PhotoAnalysisContext`、`makePhotoAnalysisContext()`、`renderPhotoAnalysisImage(context:)`、`isPhotoAnalysisContextCurrent(_:)`、`previewPhotoAnalysis(_:context:)`、`cancelPhotoAnalysisPreview(context:)`、`applyPhotoAnalysis(_:context:)` 與 `canApplyPhotoAnalysis` 均屬新增功能，`4330199` 尚無這組入口。

| 範圍 | 舊端 | 主線 `4330199` 與移植影響 |
| --- | --- | --- |
| EditorSession 生命週期 | `EditorSession()`、`attach(dependencies:)`、`open(photo:sourceURL:adjustments:isReadOnly:snapshots:)`、`close()`。候選仰賴 `photo.id`、`sourceURL`、`adjustmentRevision`、私有 `editRevision`、`isReadOnlyLibrary` | 原位置與呼叫入口保留。切圖、工具、筆刷、比較與快照清理有新行為。整合 AI context 失效時應沿用現有 revision 與清理順序 |
| 預覽與渲染 | `displayedAdjustments`、`previewIntentVersion`、`requestPreview(quality:)`、`restoreAuthoritativePreview()`。舊 `FrameContext` 直接持有 `recipe`。候選另用 `EditorDependencies.previewRenderer.render(_:)` 從正式設定產生上傳縮圖 | 入口及 `PreviewRequest`、`PreviewScheduler` 保留。`FrameContext.recipe` 由 `request.adjustments` 推導，另存 `eyedropperGestureID`。主線增加 `finishEyedropper(at:in:context:)` 的非同步細化與筆刷覆蓋預覽。AI 預覽需保有自己的 owner，取消或遲到時遵循現有 frame 判定。重驗相機 profile 與主線以解碼縮放比渲染局部調整後的縮圖 |
| 五項調整與白平衡 | `PhotoAdjustments.{exposure,highlights,shadows,temperature,tint}`、`clamped()`、`AdjustmentCatalog.definition(for:).contains(_:)`、`WhiteBalancePresentation.{isValidBaseline,allowedStoredOffsetRange,kelvinIfResolvable,storedOffsetIfResolvable}` | 使用中的符號與 Kelvin 轉換保留原位置。`WhiteBalancePresentation.storedTemperatureOffset(forRedToBlueRatio:)`、`eyedropperTemperatureSensitivityKelvin` 已移除，滴管由 `WhiteBalanceEyedropper.delta(neutralizing:)` 改為 `delta(neutralizing:currentKelvin:)`，仍使用 `applyingResolved(delta:to:baselineKelvin:)`，放開時另走 `refine(_:baselineKelvin:sample:)`。候選的 Kelvin 路徑未引用移除的符號 |
| 其他調整與保存 | `PhotoAdjustments.localAdjustments`、`brushMasks`、`PhotoSidecar.currentSchemaVersion == 5`、`didChangeAdjustments()`、`flushPendingEdits()`。候選從完整 recipe 複製後只寫五個欄位 | 容器、版本和保存入口保留。`LocalAdjustment.{kind,geometry,isInverted}` 變成存取相容的屬性，新增 `components`。局部參數新增色票、清晰度、去朦朧、銳利度與降噪；共用的 `PhotoDocumentEditor` 也啟用排序快照寫入。重驗套用、Undo／Redo 和重開後保留複合遮罩、兩種筆刷、其他編輯與 sidecar 資料 |
| Undo／Redo 與批次同步 | `EditHistory.record(_:)`、`current`、`EditorSession.undo()/redo()`。候選 `applyPhotoAnalysis` 一次 `history.record(recipe)`，接著 `didChangeAdjustments()` | 同名入口保留。新的 `EditHistory.currentEditID`、`containsEdit(_:)` 供 `registerBatchUndo(id:action:)` 將目標照片回復綁到來源編輯，`undo()` 走 `performUndo(revertBatchTargets:)`。批次入口由 `LibraryViewModel.syncAdjustmentsToSelectedPhotos()` 改為 `syncSettings(groups:sourceID:targetIDs:)`。AI 應維持單張交易，驗證啟用自動同步且多選時只有目前照片新增一筆歷史與保存 |
| Mac 還原焦點與 App 組裝 | `LumaHarborAppDelegate.focusedEditableTextView` 先把 Undo／Redo 交給有焦點的文字欄。服務透過 `AppServices.makeDefault()` → `AppServices.editorDependencies` → `LibraryViewModel.install(services:)`。候選由 `EditorView` 與 `SettingsView` 使用 `PhotoAnalysisModel.shared` | 原生選單入口留用，內部改為 `focusedTextHistory`，由 `firstResponderProvider`、欄位起始文字與組字狀態判斷，預覽點擊可用 `NSWindow.endFieldEditing()`。服務組裝未移動，`addingBatchGestureHooks(onBegin:onEnd:)` 的兩個 callback 從 `@Sendable` 改為 `@MainActor @Sendable`。AI singleton 與 `PhotoAnalysisCore` target 均為候選新增，未取代 `AppServices` |
| 在地化 | `L10n.t(_:)`。候選沿用 `Apply`、`Cancel`、`Close`、`Exposure`、`Highlights`、`Shadows`、`Tint`、`This drive is read-only, so edits can't be saved.` | API 和這八個重用鍵均留在八語。每語另帶入 47 個候選新增鍵。主線相鄰功能用 `Snapshot %d` 取代 `Snapshot` 加手動串接，用 `Sync Settings`／`Sync Settings…` 取代既有同步入口使用的 `Sync to Selected Photos`。合入後重驗 `EightLanguageLocalizationGateTests` |

可追溯的主要程式證據位於 `Sources/EditorCore/{EditorSession,EditorDependencies,PhotoDocumentEditor}.swift`、`Sources/PhotoLibraryCore/{Model/EditHistory,Sidecar/PhotoSidecar}.swift`、`Sources/RawProcessingCore/Model/{PhotoAdjustments,AdjustmentCatalog,WhiteBalancePresentation,WhiteBalanceEyedropper,LocalAdjustment}.swift`、`Sources/LumaHarborApp/{AppServices,LumaHarborMainApp,ViewModels/LibraryViewModel}.swift`。主要主線變更為 B1 `163e067`、C1 `44ba843`、遮罩組合 `c3a57c1`、批次還原 `a6f028d` 與 F5 `97a9695`。候選意圖與驗收依 `236d12f:docs/superpowers/specs/2026-10-25-chatgpt-photo-analysis-design.md` §5–9。

## 工作量

**M（限 Mac 單張候選，包含實作與回歸）。** `PhotoAnalysisCore` 的 JPEG、建議驗證、帳號與串流模組可作為移植起點。八語衝突可按鍵合併，設定視窗需配合目前的文字與版面。主要工作是把獨立 AI 預覽接入現在的 frame／revision 流程，重驗切圖、滴管、遮罩、唯讀來源、單張 autosave 與一次 Undo／Redo。回歸包含既有 39 個候選測試、主線相關測試及完整 `swift test`、Mac Release 與隱私檢查、iPad 通用建置。**若現有方案或模型無法完成真實圖片分析，且需要重做授權或推論路徑，另估 L。** 目前沒有合併後編譯結果可用來確認估計。

## 需使用者親自驗收

目前五項皆為 `NOT RUN`。使用者在系統瀏覽器自行輸入帳密、通過 MFA 並授權。AI 不輸入、讀取或代填任何憑證。每次圖片傳送由使用者在 App 確認。

| 驗收 | 使用者需完成的操作 |
| --- | --- |
| 真實登入 | 在隔離的 Mac 候選啟動登入，選帳號與工作區，完成授權並確認瀏覽器回呼回到同一候選 App、可恢復帳號狀態及登出 |
| 方案與額度 | 用實際帳號確認工作區允許這項授權、請求能使用其 ChatGPT 方案或額度，並核對使用量入口 |
| 模型圖片支援 | 從該帳號能用的模型選一個，核對待傳縮圖後親自同意送出一張非敏感測試照。確認串流完成，收到可驗證的五欄建議。模型出現在清單上不足以證明能收圖 |
| 真實 RAW 的 Mac 流程 | 開啟同意用於驗收的真實 RAW，檢視傳送確認與建議。操作預覽／取消、套用、一次 ⌘Z／⇧⌘Z、保存、關閉並重開，確認只改五欄、其他編輯保留，原始 RAW 的雜湊前後一致 |
| 六張目視品質 | 選擇已同意傳送的日光人像、逆光人像、風景、夜景、剪影、混合光各一張。目視比較原設定與建議，逐張記錄保留或拒絕與原因，尤其留意夜景與剪影氛圍、膚色和高光 |

OpenAI 公開文件描述開源／本機應用程式的方案授權，並以選定模型是否接受圖片為輸入條件。這是公開介面查核，帳號的可用性仍待上述實測。[方案使用概覽](https://developers.openai.com/siwc/token-sharing-open-source) · [模型與推論](https://developers.openai.com/siwc/token-sharing-open-source/models-and-inference) · [預覽限制](https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations)

## 指令與驗測紀錄

命令以原工作樹根目錄為基準。標示「暫用」的指令在 `../trial` 執行。

| 命令／驗測 | 狀態與出碼 | 結果 |
| --- | --- | --- |
| `git merge-base origin/main codex/chatgpt-subscription-design` | `PASS`，0 | `f416fece8324ba4d8f576db2399c3879892ed304` |
| `git rev-list --left-right --count origin/main...codex/chatgpt-subscription-design` | `PASS`，0 | `109  3` |
| `git worktree add --detach ../trial codex/chatgpt-subscription-design` | `PASS`，0 | detached HEAD 在 `236d12f51d94405e229d7213c3b9b21984e23f51` |
| `git merge --no-commit --no-ff origin/main`（暫用） | `FAIL`，1 | 11 檔內容衝突 |
| `git diff --name-status --diff-filter=U`、`git ls-files -u`（暫用） | `PASS`，各 0 | 11 檔皆有三階段 index 項目 |
| `git merge --abort`（暫用） | `PASS`，0 | 恢復到候選 HEAD |
| `git status --porcelain=v1 --branch --untracked-files=all`、`git status --porcelain=v1 --ignored=matching`、`git rev-parse HEAD`、`test ! -e "$(git rev-parse --git-path MERGE_HEAD)"`（暫用） | `PASS`，各 0 | 乾淨、沒有 ignored 或未追蹤檔案、HEAD 仍為 `236d12f`，合併狀態已清除 |
| `git worktree remove ../trial`、`test ! -e ../trial` | `PASS`，各 0 | 移除成功，無需 `--force` |
| `git status --short --branch --untracked-files=all`、`git rev-parse HEAD origin/main codex/chatgpt-subscription-design f416fec 712dcdf`、`git diff --check`、`git ls-files --unmerged` | `PASS`，各 0 | 原工作樹仍為乾淨 detached HEAD，兩端與基準 SHA 相符 |
| `swift build`（暫用） | `NOT RUN` | 合併有衝突，未進入建置條件 |
| `swift test`、雙平台建置、Release 隱私掃描、實機流程與品質驗收 | `NOT RUN` | 本輪測試執行 0。總數及通過／跳過／失敗數無測試輸出可列，沒有框架回報的 `SKIPPED` |

**歷史證據（候選 `712dcdf`，本輪未重跑）。** 原報告記錄 filtered 測試 39 項，39 通過／0 跳過／0 失敗，出碼 0。最終 `swift test` 共 2,772 項，2,750 通過／22 跳過／0 失敗，出碼 0。一般 strict-concurrency build、Mac Release、iPad generic Simulator 建置及 Release 路徑掃描均通過。額外的 `swift build -Xswiftc -strict-concurrency=complete -Xswiftc -warnings-as-errors` 出碼 1，原報告歸因於當時未改動的筆刷渲染 Sendable 警告。原始證據可用 `git show 236d12f:docs/testing/reports/2026-10-25-chatgpt-photo-analysis.md` 查閱。

## 建議

**凍結，保留候選分支與驗測證據。** 候選的五欄驗證、縮圖及單張交易設計仍有移植價值，主要 API 也留在主線。投入整合前最值得先確認的是這個功能能否用使用者自己的方案完成一次圖片分析。若使用者決定續驗，先在隔離的 Mac 候選上親自登入，送出一張明確同意的非敏感 RAW 縮圖，取得有效建議並走完一次套用、還原和重開。取得這筆實測後，再決定是否從當時的 `origin/main` 移植並完成六張目視品質及主線回歸。

`DONE_WITH_CONCERNS`
