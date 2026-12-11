# 單一遮罩不透明度改線性（W1-3，D-018 第 6 點）

- 日期：2026-12-11
- 分支：`claude/w1-opacity-linear`，基準 `origin/main` `607c87c`
- 寫入者：Claude；審查：agy（`gemini-4-neon-high`）、Muse
- 計畫：`docs/superpowers/plans/2026-12-11-next-wave.md` W1-3（PR #76）

## 問題

`LocalAdjustmentRenderer.blend` 在非組合遮罩時，用 `CIColorMatrix` 同時把不透明度乘到遮罩 RGB 與 alpha。Core Image 預乘 alpha 後再由 `CIBlendWithMask` 取用，不透明度等於套用兩次：50% 只混約 25%。組合遮罩與漸層色原本就保留遮罩 alpha，是線性的。

修正前的失敗測試重現了這點：灰階 0.3、曝光 +1 的單一遮罩在 50% 時輸出 0.375，線性預期為 0.45（等於只混 25%）。

## 變更

- `LocalAdjustment.blendVersion`（`Int`）：
  - `legacyBlendVersion = 1`：舊算法（不透明度平方）。
  - `linearBlendVersion = 2`：線性。`currentBlendVersion` 指向它。
  - 以 `init` 建立的新局部調整用 `currentBlendVersion`。
  - sidecar 沒有 `blendVersion` 鍵時解碼為 1，所以既有編輯外觀不變。
  - 只在不等於 1 時編碼，舊編輯存檔後 JSON 位元組不變。未知的較新版本號原樣保留。
- `LocalAdjustmentRenderer.applyMaskedAdjustment`：組合遮罩或 `blendVersion >= 2` 時保留遮罩 alpha（線性）；版本 1 沿用舊路徑。`makeMask` 由 `private` 改為 internal，只供測試 oracle 使用。
- 複製貼上（`PadAdjustmentClipboard`，Mac 與 iPad 共用）、批次同步（`BatchAdjustmentSyncService`）與「複製遮罩」（`duplicating`）都整筆攜帶 `LocalAdjustment`，版本號隨之保留，沒有修改這些產品檔，只加測試。
- 沒有改 `EditorSession.swift`、UI 或 `CURRENT.md`。

## 相容性

- 新 App 讀舊 sidecar：沒有鍵 → 版本 1 → 外觀不變。
- 舊 App（0.3.0 build 6 以前）讀新 sidecar：忽略未知鍵，新編輯在舊 App 上會以舊算法（較淡）顯示。只影響降版開啟，不影響資料。
- 合併遮罩後再移除到只剩一個元件時，會回到該局部調整自己的版本號規則（行為與修正前相同）。

## 測試（TDD）

新增 `Tests/RawProcessingCoreTests/LocalAdjustmentOpacityVersionTests.swift`（12 項），並在既有檔加 3 項：

| 測試 | 驗證 |
| --- | --- |
| `testLinearFiftyPercentBlendsHalfway` | 新編輯 50% = 全效果與原圖的平均（容差 0.002） |
| `testLinearHalfOpacityHalvesTheEffectAcrossFeatheredMasks` | 羽化放射、線性與筆刷遮罩在 50% 時，每個像素（含羽化區）都是全效果的一半（容差 0.003） |
| `testLegacyFiftyPercentStillBlendsAboutAQuarter` | 舊編輯 50% 仍只混 25% |
| `testLegacyVersionMatchesPreFixAlgorithmPixelForPixel` | 舊版與修正前算法（測試內逐字複製）RGBAf 位元組完全相同；放射、線性（反轉）、亮度範圍、色彩範圍、筆刷 × 6 種不透明度 |
| `testFullOpacityLooksTheSameInBothVersions` | 100% 時兩版位元組相同 |
| `testCombinedMasksAndGradientColorsIgnoreBlendVersion` | 組合遮罩與漸層色兩版位元組相同 |
| `testPreviewAndTIFFExportMatchForBothVersionsAtHalfOpacity` | 兩版各自預覽與 8-bit TIFF 匯出差 ≤ 1；兩版之間明顯不同 |
| `testNewAdjustmentsUseLinearBlendVersion` 等 5 項 | 預設版本、舊 JSON 解碼為 1 且重新編碼不加鍵、`PhotoAdjustments` 往返、未知版本保留、複製遮罩保留 |
| `PadAdjustmentClipboardTests.testCopyAndPasteKeepEachLocalAdjustmentsBlendVersion` | 複製貼上保留各自版本號 |
| `BatchAdjustmentSyncServiceTests.testSpatialSyncKeepsEachLocalAdjustmentsBlendVersion` | 批次同步保留各自版本號 |
| `EditorSessionPasteAdjustmentsTests.testPasteAdjustmentsKeepsEachLocalAdjustmentsBlendVersion` | 編輯器貼上保留各自版本號 |

紅燈：只加模型欄位、未改渲染時，`testLinearFiftyPercentBlendsHalfway`（0.375 ≠ 0.45）與預覽／匯出測試的「兩版不同」斷言 `FAIL`；舊版逐像素 oracle 在修正前即 `PASS`。修正後全部 `PASS`。

既有 `LocalAdjustmentTests.testEncodesEveryDocumentedKey` 的預期鍵加入 `blendVersion`（新編輯會寫此鍵），獨立提交 `bdc18b6`。

## 驗證結果

| 項目 | 命令 | 結果 |
| --- | --- | --- |
| 完整測試（`d930c7f`） | `swift test` | `FAIL`：出碼 1，1 項失敗（`testEncodesEveryDocumentedKey` 預期鍵缺 `blendVersion`），以 `bdc18b6` 修正 |
| 完整測試（`bdc18b6`） | `swift test` | `PASS`：出碼 0，3,023 項，2,999 通過、24 跳過、0 失敗 |
| 完整測試（`7523ede`，最終） | `swift test` | `PASS`：出碼 0，3,025 項，3,001 通過、24 跳過、0 失敗 |
| Mac Release（`bdc18b6`） | `Scripts/build-app-bundle.sh release` | `PASS`：出碼 0，0.3.0（build 6），`codesign --verify --deep --strict` `PASS` |
| Mac 隱私 | `Scripts/verify-release-privacy.sh build/LumaHarbor.app` | `PASS` |
| iPad Release（`bdc18b6`） | `xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Release -destination 'generic/platform=iOS' build`（簽章團隊只在命令列傳入） | `PASS`：`BUILD SUCCEEDED`，0.3.0（build 6），codesign `PASS` |
| iPad 隱私 | `Scripts/verify-release-privacy.sh <LumaHarborPad.app>` | `PASS` |
| agy 審查 | `agy --model gemini-4-neon-high --mode plan`（只讀差異檔） | No blocker；3 項 SHOULD-FIX 為測試缺口與呼叫點清查，已在 `7523ede` 補測試；`LocalAdjustment(` 呼叫點清查只有新建遮罩（`LocalAdjustmentsPanel`）與測試 |
| Muse 審查 | 使用者手動貼 | 見 PR 留言 |
| 舊編輯照片實機目視（Mac、iPad） | — | `NOT RUN`，交給使用者 |

`bdc18b6` 與 `7523ede` 的產品程式相同（後者只改測試）。合併後依 `AGENTS.md` 從 `main` 重建並安裝兩端，安裝結果記在 PR 與協調工作階段。
