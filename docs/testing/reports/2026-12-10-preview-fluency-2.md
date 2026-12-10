# 預覽流暢度第二階段

## 修改前基準

受驗產品基準為 `bbbf3d2654e92b029ce897b5bd1d1fd929cbf05b`。在 Apple Silicon Mac 以同一份本機 Sony ARW（RAW-A）依序執行曝光與白平衡滑桿值。兩組各自建立渲染器，長邊目標為 1,600 px，原輸出為 1,067 × 1,600 px。以下單位均為 ms，首幀與後續十幀的中位數分開呈現。此時 `rawDecode` 量到解碼器建圖或快取查找，Core Image 在 `finalMakeCGImage` 才求值。

| RAW-A | 樣本 | `rawDecode` | `globalAdjustmentGraph` | `finalMakeCGImage` | 總耗時 |
| --- | --- | ---: | ---: | ---: | ---: |
| 曝光 | 首幀 | 185.028 | 0.005 | 317.629 | 502.881 |
| 曝光 | 後十幀中位數 | 0.020 | 0.028 | 47.460 | 47.564 |
| 白平衡 | 首幀 | 40.832 | 0.006 | 250.937 | 291.817 |
| 白平衡 | 後十幀中位數 | 36.630 | 0.006 | 254.696 | 290.761 |

合成測試透過 `EditorSession`、`PreviewScheduler` 與 T1 的 signpost 路徑發送 120 個 tick，歷時 2 秒。影像編碼觸發它的 tick，於預覽發布時記錄延遲。合成渲染器只有模擬延遲及小型影像建立，RAW 解碼、調整圖和實際轉圖階段均無對應值。

| 滑桿 | 模擬延遲 | 幀數 | tick 到發布 p50 | p95 | 放開到高品質 | 渲染總耗時 p50 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 曝光 | 150 | 13 | 161.08 | 169.84 | 504.64 | 150.764 |
| 曝光 | 400 | 4 | 403.80 | 416.98 | 805.55 | 400.880 |
| 白平衡 | 150 | 13 | 158.60 | 169.93 | 505.78 | 151.121 |

`LUMAHARBOR_RAW_FIXTURE_DIR=<本機素材目錄> swift test --filter 'EditorSessionPreviewFluencyTests|RawFixtureTests.testInteractivePreviewLatencyForARealPhoto'` 出碼 0，4 項通過、0 跳過、0 失敗。兩個 150 ms 組的 p95 均超過 166.67 ms，基準為 `FAIL`。

## 實作與取捨

- 解碼快取在第一次使用時，將 RAW 解碼圖算進工作色域的線性 RGBAh IOSurface。快取用 `IOSurface.allocationSize` 計入實際配置容量與對齊，每個渲染器最多保留 3 張、合計 48 MiB。RAW-A 一張 1,067 × 1,600 的基底約需 13.0 MiB，尚須加上配置對齊。48 MiB 約可容納三張這個尺寸的表面。超過單筆預算、無法建立表面或檔案識別資料不足時，當幀直接走解碼圖。48 MiB 限制涵蓋快取持有的表面，渲染中工作影像與 Core Image 暫存另計。
- 快取鍵含檔案路徑、檔案身分、大小、修改時間、可用的世代識別、解碼品質、白平衡、鏡頭校正、解碼器與渲染配方。主動清除會使正在算的舊世代無法回填。測試驗證曝光改動可重用已實體化的基底，解碼器呼叫維持一次，測試解碼圖的求值次數也沒有增加。與繞過快取的全尺寸合成路徑逐通道相差 ≤1。既有預覽／PNG 抽樣回歸最大通道差為 0。
- 連續手勢的互動要求在調整管線之前將兩軸縮至 50%，約處理原來四分之一的像素。降尺寸沿用同一個解碼基底，並以新尺寸計算後續調整比例與筆刷座標。放開後的 `.high` 保留完整目標預覽尺寸。曝光後十幀中位數在 P2 為 2.189 ms，加上降尺寸後為 1.031 ms，均低於約 80 ms 的目標。
- 高品質防抖由 350 ms 縮到 120 ms。採用建議區間的下界，並讓仍在進行的手勢停止排入高品質工作。受控測試改動預覽選項後暫停手勢 450 ms，期間高品質啟動 0 次，放開後 300 ms 內啟動。單獨改完防抖的一輪合成 150 ms 測試，放開到高品質由曝光／白平衡 504.64／505.78 ms 降到 421.65／421.08 ms。後續等待仍可能含在途渲染。
- 白平衡採用拖曳近似。P2 加降尺寸後，白平衡的總耗時中位數仍為 289.398 ms，單是解碼與實體化就占 288.320 ms。拖曳改用手勢起點的白平衡作為基底，在降尺寸後以 `CITemperatureAndTint` 調整色溫和色調。放開後的高品質預覽與匯出維持解碼時精確白平衡。色差如下表，放開時可能看到色彩校正跳動。[Apple Core Image 溫度與色調濾鏡](https://developer.apple.com/documentation/coreimage/cifilter-swift.class/temperatureandtint())
- 保留手勢識別、過期影格丟棄與互動工作搶占高品質渲染。慢速手勢渲染已用至少 80 ms，且待處理 tick 已等待至少 8 ms 時，給新 tick 最多 12 ms 先行的機會。舊的在途結果仍可發布。若輸入暫停，計時到點便啟動原本的待處理要求。受控測試涵蓋兩條路徑。

## 修改後量測

受驗產品提交為 `475b21b`。RAW-A 使用原本 1,600 px 的解碼目標，拖曳實際輸出為 534 × 800 px。各組均含一張冷啟影格與後續十幀。以下單位均為 ms。新增實體化成本計入 `rawDecode`，因此跨版本應比較總耗時。冷快取仍受 RAW 解碼限制。

| RAW-A | 樣本 | `rawDecode` | `globalAdjustmentGraph` | `finalMakeCGImage` | 總耗時 |
| --- | --- | ---: | ---: | ---: | ---: |
| 曝光 | 首幀 | 411.826 | 0.018 | 1.302 | 413.326 |
| 曝光 | 後十幀中位數 | 0.008 | 0.014 | 0.963 | 1.003 |
| 白平衡 | 首幀 | 283.308 | 0.009 | 1.078 | 284.423 |
| 白平衡 | 後十幀中位數 | 0.007 | 0.013 | 0.983 | 1.016 |

實拍後續幀的總耗時中位數，曝光由 47.564 ms 降至 1.003 ms，白平衡由 290.761 ms 降至 1.016 ms。兩組皆達約 80 ms 的目標。以上是 Mac 上的渲染時間。

白平衡近似與精確解碼的比較固定在同一拖曳解析度，以每 8 px 取樣 RGB 通道，統計 8 位元通道的絕對差（0–255）。色溫 20 滑桿單位為 900 K，色調 20 單位為 RAW 色調偏移 30。

| 色溫滑桿偏移 | 色調滑桿偏移 | 平均通道差 | p95 通道差 |
| ---: | ---: | ---: | ---: |
| +10 | 0 | 3.62 | 10 |
| +20 | 0 | 6.99 | 16 |
| −20 | 0 | 12.61 | 40 |
| 0 | +20 | 3.19 | 12 |
| 0 | −20 | 4.03 | 19 |

`LUMAHARBOR_RAW_FIXTURE_DIR=<本機素材目錄> swift test --skip-build --filter 'RawFixtureTests.testInteractive(WhiteBalanceApproximation|PreviewLatency)ForARealPhoto'` 出碼 0，2 項通過、0 跳過、0 失敗。

合成測試維持 120 個 tick，歷時 2 秒。三輪各執行 `swift test --skip-build --filter EditorSessionPreviewFluencyTests`，每輪出碼 0、3 項通過、0 跳過、0 失敗。

| 輪次 | 滑桿 | 模擬延遲 | 幀數 | tick 到發布 p50 | p95 | 放開到高品質 | 渲染總耗時 p50 |
| ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | 曝光 | 150 | 13 | 154.93 | 160.27 | 287.09 | 151.284 |
| 1 | 曝光 | 400 | 4 | 401.29 | 403.53 | 803.87 | 400.371 |
| 1 | 白平衡 | 150 | 13 | 152.76 | 157.24 | 421.31 | 150.720 |
| 2 | 曝光 | 150 | 13 | 154.18 | 156.96 | 285.16 | 151.027 |
| 2 | 曝光 | 400 | 4 | 401.21 | 403.83 | 804.30 | 400.360 |
| 2 | 白平衡 | 150 | 13 | 152.95 | 159.04 | 421.93 | 150.764 |
| 3 | 曝光 | 150 | 13 | 152.58 | 160.75 | 419.90 | 150.682 |
| 3 | 曝光 | 400 | 4 | 402.05 | 404.35 | 807.79 | 400.747 |
| 3 | 白平衡 | 150 | 13 | 152.23 | 159.40 | 423.39 | 150.955 |

150 ms 組在三輪均維持每秒 6.5 幀。曝光 p95 為 156.96–160.75 ms，白平衡為 157.24–159.40 ms，六次量測均低於 166.67 ms，記為 `PASS`。400 ms 組維持每秒 2 幀。

## 驗證

| 命令 | 狀態 | 出碼 | 總數 | 通過 | 跳過 | 失敗 |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| `swift test` | `PASS` | 0 | 2,942 | 2,918 | 24 | 0 |
| `swift test --filter 'CoreImagePreviewRendererTests|PreviewExportRecipeParityTests'`（P2） | `PASS` | 0 | 11 | 11 | 0 | 0 |
| `LUMAHARBOR_RAW_FIXTURE_DIR=<本機素材目錄> swift test --filter 'CoreImagePreviewRendererTests|RawFixtureTests.testInteractivePreviewLatencyForARealPhoto'`（P3a） | `PASS` | 0 | 11 | 11 | 0 | 0 |
| `swift test --filter 'EditorViewModelPreviewTests|EditorSessionPreviewFluencyTests'`（P3b） | `PASS` | 0 | 23 | 23 | 0 | 0 |
| `LUMAHARBOR_RAW_FIXTURE_DIR=<本機素材目錄> swift test --filter 'CoreImagePreviewRendererTests|PreviewExportRecipeParityTests|RawFixtureTests.testInteractive(WhiteBalanceApproximation|PreviewLatency)ForARealPhoto'`（P3c） | `PASS` | 0 | 15 | 15 | 0 | 0 |
| `swift test --filter 'PreviewSchedulerTests|EditorSessionPreviewFluencyTests|EditorViewModelPreviewTests|EditorSessionContinuousAdjustmentTests|EditorSessionEyedropperRenderingTests'` | `PASS` | 0 | 47 | 47 | 0 | 0 |

完整測試的 24 項 `SKIPPED` 包含 15 項需要本機 RAW 素材、3 項需要本機 Lightroom XMP、6 項需另行啟用的效能測試。本機 RAW 兩項定向量測另外執行且通過。完整測試中的 150 ms 曝光／白平衡 p95 分別為 159.88／161.14 ms。未調整或移除讀取原始碼文字的斷言。

新增回歸測試先在各階段舊實作重現問題，定向命令出碼 1。P2 快取命中仍重跑解碼圖，P3a 未降尺寸，P3b 手勢暫停仍啟動高品質且放開後超時，P3c 白平衡逐幀解碼，排程則先啟動已等待一段時間的 tick。修正後的定向測試列於上表。

| 命令 | 狀態 | 出碼 |
| --- | --- | ---: |
| `Scripts/build-app-bundle.sh release` | `PASS` | 0 |
| `Scripts/verify-release-privacy.sh build/LumaHarbor.app` | `PASS` | 0 |
| `codesign --verify --deep --strict build/LumaHarbor.app` | `PASS` | 0 |
| `xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Release -destination 'generic/platform=iOS' -derivedDataPath .build/t3-ipad-release -jobs 4 CODE_SIGNING_ALLOWED=NO build` | `PASS` | 0 |
| `Scripts/verify-release-privacy.sh .build/t3-ipad-release/Build/Products/Release-iphoneos/LumaHarborPad.app` | `PASS` | 0 |
| `git diff --check`、`git diff --check bbbf3d2..HEAD` | `PASS` | 0 |

兩端 Release 產物皆讀回 0.1.1（build 5）。分支新增內容經掃描，私人絕對路徑、私鑰標頭與簽章團隊設定均為 0 筆。Mac／iPad 安裝及啟動、Mac 前景手勢、Instruments 擷取與實體 iPad 手勢皆為 `NOT RUN`。實機目標為 11 吋 iPad Pro（第 3 代，Apple M1）。

## 交接

### 狀態

`DONE`。指派的效能、測試與 Release 檢查已完成。

### Git 狀態

寫入者與工作樹持有者為 Codex。任務分支 `codex/preview-fluency-2` 追蹤 `origin/main`，基底為 `bbbf3d2654e92b029ce897b5bd1d1fd929cbf05b`。受驗產品提交為 `475b21b8bb9e780c91b19fd554764ba204e95caa`。建置時分支 HEAD 為 `059af5c32e11c7437b11ff71b62fc52f0b70423b`，相較本機 `origin/main` 領先 7、落後 2。該遠端追蹤分支已前進至 `d58048d0c9c83281ae718311606b9c7e35cec4a5`，自基底起僅新增 AI 天空模型調查文件。T3 分支維持獨立工作樹，未 push、merge 或 rebase。交接 HEAD 另記於工作樹外的進度檔。

### 變更

| 提交 | 內容 |
| --- | --- |
| `ff17393` | 補曝光與白平衡的修改前量測 |
| `67950cf` | 以 IOSurface 實體化 RAW 預覽解碼快取 |
| `1723204` | 拖曳兩軸減半，沿用原解碼基底 |
| `ce6977a` | 縮短高品質防抖並處理手勢停頓 |
| `2108090` | 白平衡拖曳近似及視覺誤差量測 |
| `475b21b` | 改善慢速連續渲染的待處理 tick 排程 |
| `059af5c` | 提交修改後效能與色差數字 |
| 驗證與協作提交 | 補完整測試、Release、隱私與交接紀錄 |

- `Sources/EditorCore/EditorSession.swift`
- `Sources/RawProcessingCore/Decoding/CoreImageRawDecoder.swift`
- `Sources/RawProcessingCore/Pipeline/ImageRenderService.swift`
- `Sources/RawProcessingCore/Preview/CoreImagePreviewRenderer.swift`
- `Sources/RawProcessingCore/Preview/DecodedPreviewCache.swift`
- `Sources/RawProcessingCore/Preview/PreviewRequest.swift`
- `Sources/RawProcessingCore/Preview/PreviewScheduler.swift`
- `Tests/EditorCoreTests/EditorSessionPreviewFluencyTests.swift`
- `Tests/LumaHarborAppTests/EditorViewModelPreviewTests.swift`
- `Tests/LumaHarborIntegrationTests/RawFixtureTests.swift`
- `Tests/RawProcessingCoreTests/CoreImagePreviewRendererTests.swift`
- `Tests/RawProcessingCoreTests/PreviewSchedulerTests.swift`
- `docs/coordination/CURRENT.md`
- `docs/testing/reports/2026-12-10-preview-fluency-2.md`

### 證據

完整測試、定向測試，以及實拍與合成量測的命令和出碼見前述各節。建置產物和原始記錄留在本機。

### 未提交變更

無。

### 風險與待驗事項

RAW 冷快取首幀仍超過 80 ms。實拍白平衡冷色方向的近似差較大，RAW-A 在色溫 −20 時的 RGB 通道 p95 差為 40／255。實體 iPad 的拖曳手感、記憶體峰值與色彩跳動仍待實機複驗。

### 下一步

由 Claude 唯讀審查 RAW cache 的容量和失效、白平衡兩條路徑、以及慢速手勢的排程，並核對本報告的測試與 Release 證據。推送與整合依既有授權流程處理。

### 建議技能

`verification-before-completion` 適用於複驗命令證據。
