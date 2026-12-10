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

修正前測試出碼 1。共 2 項、0 通過、0 跳過、2 失敗，均為拖曳出圖數低於門檻，兩輪都收到最後的高品質 frame。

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
