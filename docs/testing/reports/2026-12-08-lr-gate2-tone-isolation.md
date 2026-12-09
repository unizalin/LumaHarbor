# Lightroom Gate 2 色調與高光隔離

## 本輪結論

2026-12-09，`BLOCKED`。無法取得前次使用的正式 neutral 四組配對 TIFF，以及獨立 hold-out 的第五組配對 TIFF。三項單一變因、基準重跑與組合量測均為 `NOT RUN`，本輪沒有可接納的改善證據。Adobe renderer 維持 fail closed，兩個 production registry 仍為空。

## 素材與注入方式

[原驗收報告的層級隔離結果](2026-09-19-lightroom-neutral-raw-baseline-v1.md#layer-isolation-and-independent-hold-out2026-09-22)記錄正式四案皆 `FAIL`、獨立 hold-out `FAIL`。本輪需要原批次的全尺寸、16-bit、內嵌 sRGB neutral TIFF，以及與原始 RAW 對應的去識別化清單。

[既有 Gate 2 計畫的注入契約](../../superpowers/plans/2026-09-21-lightroom-gate2-calibration-and-controlled-enablement.md#private-input-contract)以 `LUMAHARBOR_GATE2_REFERENCE_MANIFEST` 指定 Git 外的配對清單，`LUMAHARBOR_GATE2_MATRIX` 與 `LUMAHARBOR_GATE2_IMAGES` 分別指定比較矩陣及影像目錄。正式四案使用 `LumaHarborReferenceCompare --all-neutral`，第五案獨立保留作 hold-out。

本次程序未收到上述變數，啟動環境與 shell 設定也未提供可用值。唯讀查找涵蓋原 Gate 2 工作樹的未追蹤與忽略項目、專案目錄、本機照片與文件目錄及暫存區，未定位到可確認為原批次的配對 TIFF。現有 RAW／XMP 無法單獨還原前次 Lightroom neutral 輸出，因此在比較前停止。

## 單一變因結果

| 變因 | 正式 neutral（四案） | 獨立 hold-out（一案） | MAE／P95／SSIM／highlight clipping delta |
| --- | --- | --- | --- |
| DNG／RAW `BaselineExposure`，含相機 metadata 曝光補償 | `NOT RUN` | `NOT RUN` | 無量測值 |
| Camera matrix 後的 Adobe Standard／Adobe Color 預設 tone curve 近似 | `NOT RUN` | `NOT RUN` | 無量測值 |
| 高光 clipping 與 recovery／reconstruction | `NOT RUN` | `NOT RUN` | 無量測值 |

基準複驗、候選組合、私人素材 admission、公開比較器契約測試、完整 `swift test`、XMP effect／final、Mac／iPad 像素對等與實機驗收均為 `NOT RUN`。本提交只記錄素材阻塞，未修改比較工具、測試或產品程式。

## Git 基準

`codex/lr-gate2-tone-isolation` 從 `origin/main` 的 `b61f755467f067a707cfbd13c9c8900b9b841c22` 開始，初始工作樹乾淨。`CURRENT.md` 記錄的產品基準 `9b791db` 至本分支基準之間，差異僅有該協作文件。這次提交的範圍是本報告。
