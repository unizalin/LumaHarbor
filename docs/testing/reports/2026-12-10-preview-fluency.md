# T1 滑桿拖曳預覽驗證

## 基準與重現

分支為 `codex/preview-fluency`，產品基準為 `a15b4fa701a26c5c57a352d17ec73981d3322f4b`。本機 `origin/main` 同 SHA。與 `CURRENT.md` 記載的 `c8da6d0` 相比，差異僅有協作文件。遠端查詢因沙盒 DNS 受限無法執行。

原本每個拖曳 tick 都遞增 `previewIntentVersion`。在途 frame 的 context 因此失效，即使成功產生也會被編輯器捨棄。80 ms 節流期滿後，新要求還會取消同張照片的在途渲染。放開後，350 ms 的 settle 計時從提交編輯當下起算，與最後的互動渲染重疊。

## 合成拖曳量測

在 Apple Silicon Mac 上以 `swift test --filter EditorSessionPreviewFluencyTests` 執行。每輪先等開圖的高品質 frame，再以單調時鐘送出 120 個曝光 tick，歷時 2 秒。每張合成圖編碼觸發它的 tick 與品質，於 `renderState.previewImage` 發布時取樣。p50／p95 使用最鄰近排名法，僅計入拖曳期間發布的 frame。放開延遲取放開至最後 tick 的高品質 frame 發布時間。

| 階段 | 渲染延遲 | 拖曳出圖 | 每秒出圖 | tick 到發布 p50 | p95 | 放開到高品質 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 修正前 | 150 ms | 0 | 0 | 無樣本 | 無樣本 | 505.24 ms |
| 修正前 | 400 ms | 0 | 0 | 無樣本 | 無樣本 | 752.60 ms |
| 修正後，第 1 輪 | 150 ms | 13 | 6.5 | 160.35 ms | 168.27 ms | 502.57 ms |
| 修正後，第 2 輪 | 150 ms | 13 | 6.5 | 159.12 ms | 168.62 ms | 502.51 ms |
| 修正後，第 3 輪 | 150 ms | 13 | 6.5 | 161.11 ms | 170.88 ms | 505.00 ms |
| 修正後，第 1 輪 | 400 ms | 4 | 2.0 | 403.51 ms | 417.70 ms | 807.01 ms |
| 修正後，第 2 輪 | 400 ms | 4 | 2.0 | 403.86 ms | 419.59 ms | 808.65 ms |
| 修正後，第 3 輪 | 400 ms | 4 | 2.0 | 402.61 ms | 417.05 ms | 805.45 ms |

修正前測試出碼 1。共 2 項、0 通過、0 跳過、2 失敗，均為拖曳出圖數低於門檻，兩輪都收到最後的高品質 frame。

修正後在 `11f7475` 的產品程式碼上執行 `swift test --skip-build --filter EditorSessionPreviewFluencyTests` 三輪。每輪出碼 0，2 項通過、0 跳過、0 失敗。150 ms 組高於每秒 5 幀門檻，400 ms 組每輪都持續出圖。150 ms 組的 p95 目標為 166.67 ms，三輪均超出 1.60–4.21 ms，記為 `FAIL`。合成渲染與 tick 的計時器在修正後指定零容忍排程。p95 保留為實際經過時間的量測項，包含計時器喚醒、排程與影格發布。套件的回歸斷言驗證拖曳出圖數，最新要求和開始順序另由受控測試驗證。

400 ms 組的放開至高品質出圖比基準多約 53–56 ms。同一張照片的在途互動渲染先完成，高品質要求在 350 ms 後進入最新待處理欄位。

[審查修正後的量測](#審查修正)接續記錄同一測試的三輪結果。

## Mac 真實 RAW 基準

以 `LUMAHARBOR_RAW_FIXTURE_DIR=<本機素材目錄> swift test --skip-build --filter RawFixtureTests.testInteractivePreviewLatencyForARealPhoto` 執行。出碼 0，1 項通過、0 跳過、0 失敗。單份 Sony ARW 匿名記為 RAW-A，長邊目標 1,600 px，輸出 1,067 × 1,600 px。依序渲染中性與三次不同曝光，單位為 ms。

| 取樣 | 解碼圖建構／快取查詢 | 調整圖建構 | 最終 bitmap | 整體 |
| --- | ---: | ---: | ---: | ---: |
| 冷啟 | 176.96 | 0.01 | 334.76 | 512.87 |
| 暖 1 | 0.02 | 0.07 | 48.70 | 49.08 |
| 暖 2 | 0.02 | 0.03 | 46.94 | 47.25 |
| 暖 3 | 0.02 | 0.03 | 46.03 | 46.34 |

另以同一份解碼圖直接生成 bitmap 三次，耗時 191.57、43.41、40.31 ms。快取存放 `CIRAWFilter` 產生的惰性 `CIImage`，`CIContext` 設定 `.cacheIntermediates: false`。暖機後每次仍有約 40 ms 的解碼圖求值與輸出成本。此探針包含 Core Image 其他內部工作與 bitmap 輸出，無法單獨歸因到 demosaic。這份 RAW 在本 Mac 暖機後約 46–49 ms，每輪合成的 150／400 ms 延遲用於重現慢渲染條件。

兩個量測都在產品程式碼維持基準版本時執行。

## Instruments 追蹤

加入 `LumaHarbor` subsystem 的 `PreviewLatency` 類別。三段 interval 依序為 `Drag Tick to Submit`、`Submit to Render Done`、`Render Done to Display`，同次要求共用 signpost ID。結束事件可區分顯示、捨棄、取消與失敗。發布終點為設定 `renderState.previewImage`，不含 SwiftUI／顯示硬體呈現時間。

只加入 signpost 後重跑合成測試，出碼 1，兩組仍為 0 幀、2 項預期失敗，確認量測插入時尚未修正行為。

## 排程與回歸驗證

- 同次手勢的 tick 共用預覽意圖與手勢 ID。顯示時核對照片、編輯版本、意圖、手勢及 frame generation。手勢提交或取消後，晚到的拖曳影格會被捨棄。
- `PreviewScheduler` 保留一個在途要求及一個可替換的待處理要求。同照的在途要求完成後立即啟動最新要求，切圖與 `cancelAll()` 仍會取消在途及待處理工作。編輯器移除 80 ms 節流。高品質 settle 維持 350 ms。
- `EditorSession` 以已顯示 frame 的 context 判斷是否要還原畫面。回歸測試重現第一個預設已顯示、第二個仍在渲染時取消，舊旗標遭第二次懸停重設，畫面未還原。修正後測試確認晚到影格不會發布，並涵蓋切圖、以只含診斷的預設取代已顯示的預覽、提交／取消拖曳及 Undo／Redo。
- 結構取捨保留 `EditorSession` 內的請求組裝與 frame relevance。移出完整流程需要重新接合滴管採樣的 frame context、直方圖 generation，以及提交、取消和開關照片的狀態。此輪將排程集中在 `PreviewScheduler`，並移除重複的已顯示預覽旗標。
- 測試改以實際 renderer 輸入確認調整和預設集突發更新合併至最後一筆、單次調整能到達 renderer。原本以固定時間間隔和最後一次曝光判斷懸停取消的測試，由上述受控出圖及還原測試接替。先前靠等待清除節流的晚到失敗測試，現在等 renderer 回報已開始。沒有修改原始碼字串斷言。

| 命令 | 狀態 | 出碼 | 總數 | 通過 | 跳過 | 失敗 |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| `swift test --skip-build --filter 'EditorViewModelPreviewTests\|PreviewSchedulerTests'`（P1c） | `PASS` | 0 | 18 | 18 | 0 | 0 |
| `swift test --filter 'EditorViewModelPreviewTests\|EditorSessionContinuousAdjustmentTests\|EditorSessionEyedropperRenderingTests\|PreviewSchedulerTests'` | `PASS` | 0 | 36 | 36 | 0 | 0 |

## 完整驗證

受驗提交為 `12a5fa9b489ead1af4e2fddad0d5d122a3a112c3`，使用 Apple Silicon Mac 與 Swift 6.4.2。

| 命令 | 狀態 | 出碼 | 總數 | 通過 | 跳過 | 失敗 |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| `swift test` | `PASS` | 0 | 2,921 | 2,898 | 23 | 0 |

23 項 `SKIPPED` 包含 14 項私人 RAW fixture、3 項私人 Lightroom XMP 樣本，以及 6 項需另行啟用的筆刷或全解析度效能驗收。

完整測試中的合成拖曳也各出 13／4 幀。150 ms 組 p50／p95 為 156.04／167.62 ms，放開至高品質 501.25 ms。400 ms 組為 403.36／421.12 ms，放開至高品質 807.19 ms。

| 命令 | 狀態 | 出碼 |
| --- | --- | ---: |
| `Scripts/build-app-bundle.sh release` | `PASS` | 0 |
| `Scripts/verify-release-privacy.sh build/LumaHarbor.app` | `PASS` | 0 |
| `codesign --verify --deep --strict build/LumaHarbor.app` | `PASS` | 0 |
| `git diff --check`、`git diff --check origin/main..HEAD` | `PASS` | 0 |

分支提交新增內容另經掃描，未找到私人絕對路徑、私鑰標頭或 signing team 設定。Mac 前景拖曳、Instruments 實際擷取和實體 iPad 拖曳為 `NOT RUN`。本次 Mac Release 僅建置、驗簽及掃描。

## 交接

### 狀態

`DONE_WITH_CONCERNS`。拖曳期間出圖與回歸測試已通過，150 ms 組的 p95 四次均未達目標。

### Git 狀態

Codex 持有工作樹 `codex/preview-fluency`，上游和任務基準為本機 `origin/main` 的 `a15b4fa701a26c5c57a352d17ec73981d3322f4b`。驗證時 HEAD 為 `12a5fa9b489ead1af4e2fddad0d5d122a3a112c3`，領先 7 筆、落後 0 筆。後續提交只補驗證與協作文件。分支維持獨立，尚未 push、merge 或 rebase。

### 變更

| 提交 | 內容 |
| --- | --- |
| `f5b3803` | 記錄合成拖曳與真實 RAW 基準 |
| `3f1d9ea` | 加入預覽延遲 signpost |
| `bddfe2a` | 以手勢為單位檢查預覽影格 |
| `3bf107d` | 保留在途渲染並合併待處理要求 |
| `ea428f6` | 移除固定節流並更新測試 |
| `11f7475` | 修正預設還原，加入切圖與手勢回歸測試 |
| `12a5fa9` | 記錄修正後合成量測 |
| 本報告所在的提交 | 補齊完整驗證與交接紀錄 |

- `Sources/EditorCore/EditorSession.swift`
- `Sources/RawProcessingCore/Preview/PreviewLatencyInterval.swift`
- `Sources/RawProcessingCore/Preview/PreviewRequest.swift`
- `Sources/RawProcessingCore/Preview/PreviewScheduler.swift`
- `Tests/EditorCoreTests/EditorSessionPreviewFluencyTests.swift`
- `Tests/LumaHarborAppTests/AppTestSupport.swift`
- `Tests/LumaHarborAppTests/EditorViewModelPreviewTests.swift`
- `Tests/LumaHarborIntegrationTests/RawFixtureTests.swift`
- `Tests/RawProcessingCoreTests/PreviewSchedulerTests.swift`
- `docs/coordination/CURRENT.md`
- `docs/testing/reports/2026-12-10-preview-fluency.md`

### 驗證

命令、出碼、測試數與 `SKIPPED`／`NOT RUN` 項目見上節完整驗證。合成、真實 RAW 基準及受控回歸證據見各量測節。

### 未提交變更

無。建置產物與執行記錄留在本機。

### 風險與待驗事項

150 ms 組 p95 為 167.62–170.88 ms，門檻 166.67 ms。400 ms 組在途渲染可能拉長放開到高品質的時間。實際顯示流暢度仍待 Mac 前景與實體 iPad 驗證。

### 下一步

由 Claude 審查 `EditorSession` 的影格還原及 `PreviewScheduler` 的取消順序，並核對完整測試、Release、隱私掃描與 p95 差距。審查時維持本工作樹唯讀，Git 整合依專案流程及使用者授權。

### 建議使用的技能

`verification-before-completion` 適用於獨立重跑驗證。

## 審查修正

受驗提交為 `fa0ab9dd7fa967e888e439e7c6ff956fe05906e3`，分支為 `codex/preview-fluency`，共用基底為 `a15b4fa701a26c5c57a352d17ec73981d3322f4b`。驗證期間本機 `origin/main` 前進至 `999af493758b9319f0b26b3528474d47616a3be9`，新增圖庫查詢相關變更。驗證使用原任務分支，分支未經推送、合併或變基。

- 已在畫面的影格符合已提交調整時，`restoreAuthoritativePreview()` 取消過期提交並依畫面品質同步 `isRendering`。畫面若為 `.interactive`，以目前意圖重新排程 `.high`。預設集、滴管與連續調整共用同一個還原流程。
- 同張照片有新的 `.interactive` 請求時，`PreviewScheduler` 取消在途的 `.high` 並計入 superseded，立即啟動互動渲染。在途 `.interactive` 仍可完成，後續要求合併到最新的待處理欄位。
- 拖曳期間每個 tick 都會取消可能由預覽選項等操作排入的 settle，即使數值重複也會取消。`Drag Tick to Submit` 只在確定要提交渲染時啟動。兩個 burst 測試都以 `.interactive` 篩選渲染紀錄。
- 全庫搜尋涵蓋 `Sources/`、`Apps/` 和 `Tests/`。`BrushMaskCancellationTests` 會傳入 `contextID`，`BrushMaskPerformanceTests` 還會比對結果 token 的 `contextID`。保留 `PreviewRequest` 與 `PreviewToken` 的公開欄位，移除 `EditorSession` 的 UUID 配置。

新增五個回歸案例。修正前測試出碼 1，五項皆失敗。診斷型預設集及中性滴管取消後各自無法收到 `.high`，在送出前取消預設集時渲染狀態仍為啟用，重複拖曳 tick 後仍送出 `.high`，互動畫面也無法在高品質渲染閘門釋放前出圖。修正後五項皆通過。送出前取消的案例檢查渲染狀態和 renderer 呼叫，未強制控制提交已等待進入 scheduler actor 的交錯順序。

修正前重現命令如下。

```sh
swift test --filter 'EditorViewModelPreviewTests.test(CancellingDiagnosticOnlyHoverReschedulesTheSettledFrame|CancellingNeutralEyedropperReschedulesTheSettledFrame|CancellingPresetBeforeSubmissionClearsRenderingOnTheSettledFrame|AnUnchangedDragTickCancelsSettleScheduledByPreviewOptions)|PreviewSchedulerTests.testInteractiveRenderStartsWhileSupersededHighQualityRenderIsStillBlocked'
```

| 命令 | 狀態 | 出碼 | 總數 | 通過 | 跳過 | 失敗 |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| `swift test --filter 'EditorViewModelPreviewTests\|EditorSessionContinuousAdjustmentTests\|EditorSessionEyedropperRenderingTests\|PreviewSchedulerTests'` | `PASS` | 0 | 41 | 41 | 0 | 0 |
| `swift test` | `PASS` | 0 | 2,926 | 2,903 | 23 | 0 |
| `swift test --skip-build --filter EditorSessionPreviewFluencyTests`（每輪） | `PASS` | 0 | 2 | 2 | 0 | 0 |

| 審查修正後 | 渲染延遲 | 拖曳出圖 | 每秒出圖 | tick 到發布 p50 | p95 | 放開到高品質 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 第 1 輪 | 150 ms | 13 | 6.5 | 153.91 ms | 168.73 ms | 504.12 ms |
| 第 2 輪 | 150 ms | 13 | 6.5 | 157.07 ms | 168.54 ms | 503.11 ms |
| 第 3 輪 | 150 ms | 13 | 6.5 | 164.02 ms | 172.05 ms | 504.73 ms |
| 第 1 輪 | 400 ms | 4 | 2.0 | 400.28 ms | 405.65 ms | 802.05 ms |
| 第 2 輪 | 400 ms | 4 | 2.0 | 402.72 ms | 416.88 ms | 807.83 ms |
| 第 3 輪 | 400 ms | 4 | 2.0 | 404.52 ms | 422.16 ms | 810.02 ms |

150 ms 組三輪都達到每秒 5 幀門檻，400 ms 組三輪均持續出圖。150 ms 組 p95 為 168.54–172.05 ms，三輪均高於 166.67 ms，延遲目標記為 `FAIL`。完整測試中的 150／400 ms 組分別出 13／4 幀，p50 為 161.98／405.59 ms，p95 為 169.86／424.97 ms，放開至高品質為 502.71／810.58 ms。

| 命令 | 狀態 | 出碼 |
| --- | --- | ---: |
| `Scripts/build-app-bundle.sh release` | `PASS` | 0 |
| `Scripts/verify-release-privacy.sh build/LumaHarbor.app` | `PASS` | 0 |
| `codesign --verify --deep --strict build/LumaHarbor.app` | `PASS` | 0 |
| `git diff --check`、`git diff --check a15b4fa..HEAD` | `PASS` | 0 |

Mac Release 安裝與啟動、Mac 前景拖曳、Instruments 實際擷取、實體 iPad 部署與拖曳均為 `NOT RUN`。本輪重跑合成量測，真實 RAW 的數字沿用最初的基準。

`fa0ab9d` 更新 `EditorSession.swift`、`PreviewScheduler.swift`、`AppTestSupport.swift`、`EditorViewModelPreviewTests.swift` 和 `PreviewSchedulerTests.swift`。本報告與 `docs/coordination/CURRENT.md` 另行提交。受驗產品提交後工作樹乾淨，相較當時本機 `origin/main` 領先 9 筆、落後 8 筆。後續交由 Claude 複驗審查修正，核對指定基底與主線的差異及仍待驗證的前景拖曳。
