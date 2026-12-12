# W2-2 RAW 冷開首幀

分支 `codex/w2-2-raw-cold-open`，基底 `caebb80c92ca95dc33c07848794569f3031f2bd3`。[W2-2 計畫](../../superpowers/plans/2026-12-11-next-wave.md)與 [W1-6 實機量測](2026-12-12-w1-6-device-measurement.md)提供驗收範圍與延遲基準。

## 修正前重現

以新的 `EditorSession` 和空的解碼快取開啟一張合成 RAW。互動預覽、原始對照及高品質靜定預覽共用同一個正式渲染器。測試只替換解碼器，並在第一個互動解碼時保留並行窗口。測試使用曝光調整，讓互動圖與原始對照共用解碼鍵，同時保有各自的渲染結果。

| 解碼範圍 | 修正前呼叫數 |
| --- | ---: |
| 同鍵的互動預覽與原始對照 | 2 |
| 獨立鍵的高品質靜定預覽 | 1 |
| 整次開圖 | 3 |

在修正前執行 `swift test --filter RawColdOpenTests`，出碼 1，1 項、0 通過、0 跳過、1 失敗。新增的同鍵回歸斷言預期 1 次，實際為 2 次。兩張編輯預覽及原始對照均發布。解碼器替身以品質區分兩種輸出，保留靜定預覽的獨立驗證。

| 幀 | 修正前像素 SHA-256 |
| --- | --- |
| 互動 | `8087b01d5d304c4a8126a9329f10d1e73addba5e5f27d1ddd13541cf01ef15b7` |
| 靜定 | `1e444d386ec8c4897826a5f6836e8bf7bee3533308c13e4d0044f2cabf8352ea` |
| 原始對照 | `ae530de42b999ee112698ab8dde08794c707d7a3d0b40a4cd58f3558415afc42` |

## 修正後與像素比對

| 解碼範圍 | 修正前 | 修正後 |
| --- | ---: | ---: |
| 同鍵的互動預覽與原始對照 | 2 | 1 |
| 獨立鍵的高品質靜定預覽 | 1 | 1 |
| 整次開圖 | 3 | 2 |

快取以原有 `DecodedPreviewCache.Key` 管理在途任務。同鍵請求共用解碼和可容納的材質化結果，各自繼續渲染調整。高品質預覽關閉 draft mode，仍使用自己的解碼鍵。白平衡或其他解碼輸入不同時，原始對照與編輯圖也使用各自的鍵。取消的等待者不會發布影像，共用解碼仍可完成。清空快取會切換世代，舊任務無法回填。

互動、靜定與原始對照的合成影像 SHA-256 與上表逐一相同。既有測試也確認，暖快取不再次求值 RAW 圖形、快取與未快取輸出的像素差維持既有容差，以及記憶體預算與淘汰照常運作。

`LumaHarbor` 子系統的 `RAWDecode` 類別記錄 `RAW Decode` 區間，以及 `Decoded Preview Cache Hit`、`Decoded Preview Cache Miss` 和 `Decoded Preview Cache In-Flight Join` 三種事件。所有正式預覽、縮圖和匯出的 RAW 解碼均經過 `CoreImageRawDecoder.decode` 的區間。區間計數涵蓋解碼器入口，Core Image 延遲求值的成本另發生於渲染或材質化階段。事件不含檔名或路徑。

## 內嵌 JPEG

W1-6 的 Image I/O 暖讀 p95 為 **18.007 ms**，六張 Sony ARW 首讀 p95 為 **145.651 ms**。內嵌 JPEG 可在完整 RAW 首幀算完前提供暫時畫面。此變更沿用目前的 RAW 首幀。已編修照片如何從內嵌預覽切換到編輯結果，仍待使用者決定。[W1-6 實機量測](2026-12-12-w1-6-device-measurement.md)

## 變更檔案

| 檔案 | 變更 |
| --- | --- |
| `Sources/RawProcessingCore/Decoding/CoreImageRawDecoder.swift` | RAW 解碼入口區間。 |
| `Sources/RawProcessingCore/Preview/DecodedPreviewCache.swift` | 快取事件、同鍵共用解碼，以及世代清理。 |
| `Sources/RawProcessingCore/Preview/CoreImagePreviewRenderer.swift` | 使用共用解碼結果並保留材質化資源的生命週期。 |
| `Tests/LumaHarborIntegrationTests/RawColdOpenTests.swift` | 經 `EditorSession.open` 計數解碼呼叫，比對三幀像素雜湊。 |
| `Tests/RawProcessingCoreTests/CoreImagePreviewRendererTests.swift` | 驗證取消發起解碼的等待者後，另一個等待者仍收到共用結果。 |
| 本報告及 `docs/coordination/CURRENT.md` | 記錄驗證證據與交接。 |

原有 source-text 測試無須修改。

## 驗證

受驗產品提交為 `67f96de828994ca279c6b1b1eb6542f66db2f71c`。修正前含 signpost 的基線提交為 `49e6b23c6ac1f20369cef3ae8551616ed2b5eb9b`。

| 命令或驗證 | 出碼 | 狀態 | 結果 |
| --- | ---: | --- | --- |
| `swift test --filter RawColdOpenTests`（修正前） | 1 | `FAIL` | 1 項，0 通過、0 跳過、1 失敗。同鍵呼叫 2 次，重現重複解碼。 |
| `swift test --filter 'RawColdOpenTests\|CoreImagePreviewRendererTests'` | 0 | `PASS` | 15 項，15 通過、0 跳過、0 失敗。含冷開、取消、表面配置預算、淘汰及暖快取像素測試。 |
| `diff -u <(rg '^RAW cold open pixel SHA-256' "$BASELINE_LOG") <(rg '^RAW cold open pixel SHA-256' "$TARGETED_LOG")` | 0 | `PASS` | 兩份測試輸出的三個像素雜湊完全相同。變數代表隔離日誌。 |
| `swift test` | 0 | `PASS` | 3,212 項，3,187 通過、25 跳過、0 失敗。 |
| `Scripts/build-app-bundle.sh release` | 0 | `PASS` | Mac Release 組裝完成。 |
| `Scripts/verify-release-privacy.sh build/LumaHarbor.app` | 0 | `PASS` | App bundle 位元組掃描通過。 |
| `codesign --verify --deep --strict build/LumaHarbor.app` | 0 | `PASS` | Mac Release 本機簽章驗證通過。 |
| `git diff --check`、`git diff --check origin/main..HEAD` | 0／0 | `PASS` | 工作樹及整個分支差異均通過。 |
| Mac 與實體 iPad 冷開首幀重新量測 | — | `NOT RUN` | 需在量測裝置上以相同 RAW 與 W1-6 流程擷取追蹤。 |

完整測試的 25 項 `SKIPPED` 包含 16 項需私人 RAW 樣本、3 項需私人 Lightroom XMP 樣本，以及 6 項需明確啟用的效能驗收。以 W1-6 為實機基線，Mac 冷開首幀 p95 為 472.427 ms，iPad 為 656.323 ms。

## 交接

- 狀態為 `DONE_WITH_CONCERNS`。程式及自動驗證已完成，Mac 與 iPad 的首幀延遲和在途解碼的實機追蹤仍為 `NOT RUN`。
- Codex 擁有此任務工作樹。受驗產品提交之後只有報告和協作文件。工作樹乾淨，分支追蹤 `origin/main`，尚未推送或整合。
- 共用解碼開始後可在等待者取消時繼續完成。若快取無法保留材質化表面，同時等待的請求仍取得同一解碼結果，Core Image 可能在各自渲染時再次求值其延遲圖形。
- 下一步由 Claude 審查此分支的解碼共用、取消及驗證證據。
