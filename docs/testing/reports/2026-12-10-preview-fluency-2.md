# 預覽流暢度第二階段

## 修改前基準

受驗產品基準為 `bbbf3d2654e92b029ce897b5bd1d1fd929cbf05b`。在 Apple Silicon Mac 以同一份本機 Sony ARW（RAW-A）依序執行曝光與白平衡滑桿值。兩組各自建立渲染器，長邊目標為 1,600 px，原輸出為 1,067 × 1,600 px。以下單位均為 ms，首幀與後續十幀的中位數分開呈現。此時 `rawDecode` 量到解碼器建圖或快取查找，Core Image 在 `finalMakeCGImage` 才求值。

| RAW-A | 樣本 | `rawDecode` | `globalAdjustmentGraph` | `finalMakeCGImage` | 總耗時 |
| --- | --- | ---: | ---: | ---: | ---: |
| 曝光 | 首幀 | 185.028 | 0.005 | 317.629 | 502.881 |
| 曝光 | 後十幀中位數 | 0.020 | 0.027 | 47.385 | 47.615 |
| 白平衡 | 首幀 | 40.832 | 0.006 | 250.937 | 291.817 |
| 白平衡 | 後十幀中位數 | 36.630 | 0.006 | 254.696 | 290.761 |

合成測試透過 `EditorSession`、`PreviewScheduler` 與 T1 的 signpost 路徑發送 120 個 tick，歷時 2 秒。影像編碼觸發它的 tick，於預覽發布時記錄延遲。合成渲染器只有模擬延遲及小型影像建立，RAW 解碼、調整圖和實際轉圖階段均無對應值。

| 滑桿 | 模擬延遲 | 幀數 | tick 到發布 p50 | p95 | 放開到高品質 | 渲染總耗時 p50 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 曝光 | 150 | 13 | 161.08 | 169.84 | 504.64 | 150.764 |
| 曝光 | 400 | 4 | 403.80 | 416.98 | 805.55 | 400.880 |
| 白平衡 | 150 | 13 | 158.60 | 169.93 | 505.78 | 151.121 |

`LUMAHARBOR_RAW_FIXTURE_DIR=<本機素材目錄> swift test --filter 'EditorSessionPreviewFluencyTests|RawFixtureTests.testInteractivePreviewLatencyForARealPhoto'` 出碼 0，4 項通過、0 跳過、0 失敗。兩個 150 ms 組的 p95 均超過 166.67 ms，基準為 `FAIL`。
