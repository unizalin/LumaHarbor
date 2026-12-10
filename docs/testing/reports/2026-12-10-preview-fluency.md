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
