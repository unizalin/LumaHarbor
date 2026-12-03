# iPad 窄窗 build 4 交接（2026-12-03）

## 狀態

`DONE`。iPad 窄窗與跨照片複製調整已在本機提交。兩項實機驗收延後，已通過的案例沿用原紀錄。

## Git 狀態

- 本輪由 Codex 在既有任務工作樹整理。接手者使用同一工作樹，原寫入者停止修改後再接手。
- 分支 `codex/ui-input-legibility`，本機基準 `origin/main` 為 `f416fece8324ba4d8f576db2399c3879892ed304`。完成交接後相對基準超前 6、落後 0，分支未設 upstream。
- 已驗收的產品提交為 `0cd666dc778b38e26555fb03b5160a2055b84dba`。交接提交的完整 SHA 可用 `git log -1 --format=%H -- docs/coordination/2026-12-03-ipad-narrow-build-4-handoff.md` 讀取，同機交接入口也記有該 SHA。
- 提交留在本機，未推送、合併或重定基底。

## 變更

- `0cd666dc778b38e26555fb03b5160a2055b84dba` — iPad 窄窗大字級版面、工具搜尋與收藏、已調整導覽、遮罩預覽及畫筆，以及跨照片剪貼簿和單次復原。
- 本文件所在的交接提交更新協作狀態、計劃、驗測報告和交接紀錄。

<details>
<summary>本輪提交的檔案</summary>

- `Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorCanvasView.swift`
- `Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorExportViews.swift`
- `Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorInspectorContainer.swift`
- `Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorToolbar.swift`
- `Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorView.swift`
- `Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadInspectorCoordinator.swift`
- `Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadInspectorHost.swift`
- `Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadLibraryFilterSheet.swift`
- `Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadLibraryGrid.swift`
- `Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadRootView.swift`
- `Sources/AdjustmentUI/AdaptiveRowContainer.swift`
- `Sources/AdjustmentUI/AdjustmentSliderRow.swift`
- `Sources/AdjustmentUI/AdjustmentValueInput.swift`
- `Sources/AdjustmentUI/BrushMaskOverlayView.swift`
- `Sources/AdjustmentUI/CurveAdjustmentPanel.swift`
- `Sources/AdjustmentUI/InspectorCatalog/InspectorCatalog.swift`
- `Sources/AdjustmentUI/InspectorCatalog/InspectorNavigationModel.swift`
- `Sources/AdjustmentUI/InspectorGroupSummary.swift`
- `Sources/AdjustmentUI/InspectorLevel1DisclosureGroup.swift`
- `Sources/AdjustmentUI/LocalAdjustmentsPanel.swift`
- `Sources/AdjustmentUI/PadAdjustmentPolicy.swift`
- `Sources/AdjustmentUI/PadEditorLayoutPolicy.swift`
- `Sources/EditorCore/EditorSession.swift`
- `Sources/Localization/Resources/de.lproj/Localizable.strings`
- `Sources/Localization/Resources/en.lproj/Localizable.strings`
- `Sources/Localization/Resources/es.lproj/Localizable.strings`
- `Sources/Localization/Resources/fr.lproj/Localizable.strings`
- `Sources/Localization/Resources/ja.lproj/Localizable.strings`
- `Sources/Localization/Resources/ko.lproj/Localizable.strings`
- `Sources/Localization/Resources/zh-Hans.lproj/Localizable.strings`
- `Sources/Localization/Resources/zh-Hant.lproj/Localizable.strings`
- `Sources/RawProcessingCore/Pipeline/BrushMaskRenderer.swift`
- `Tests/AdjustmentUITests/InspectorCrossPlatformHierarchyContractTests.swift`
- `Tests/AdjustmentUITests/InspectorGroupSummaryTests.swift`
- `Tests/AdjustmentUITests/InspectorNavigationModelTests.swift`
- `Tests/AdjustmentUITests/PadEditorCompositionContractTests.swift`
- `Tests/AdjustmentUITests/PadEditorLayoutPolicyTests.swift`
- `Tests/AdjustmentUITests/PadExportOptionsTests.swift`
- `Tests/EditorCoreTests/EditorSessionBrushMaskGestureTests.swift`
- `Tests/EditorCoreTests/EditorSessionCompareModeTests.swift`
- `Tests/EditorCoreTests/PadLibraryCompositionContractTests.swift`
- `Tests/LumaHarborAppTests/AdvancedMaskPanelContractTests.swift`
- `Tests/LumaHarborAppTests/CrossDeviceParityVerificationTests.swift`
- `Tests/RawProcessingCoreTests/BrushMaskRendererTests.swift`
- `docs/coordination/CURRENT.md`
- `docs/superpowers/plans/2026-11-30-ipad-inspector-tools-and-edited.md`
- `docs/testing/reports/2026-11-28-mac-ipad-input-legibility.md`
- `docs/coordination/2026-12-03-ipad-narrow-build-4-handoff.md`

</details>

## 交付

Release 0.1.0（build 4）使用本機開發簽署，適用於佈建已登錄的裝置。建置時使用 `CURRENT_PROJECT_VERSION=4`。

- [簽署版 ZIP](../../build/ui-qa/ipad-narrow-0.1.0-build-4-delivery/LumaHarborPad-0.1.0-iPad-Release-local.zip)
- [來源與驗測 ZIP](../../build/ui-qa/ipad-narrow-0.1.0-build-4-delivery/LumaHarbor-iPad-narrow-0.1.0-source-and-QA.zip)
- [交付及重建入口](../../build/ui-qa/ipad-narrow-0.1.0-build-4-delivery/README.md) · [SHA-256 校驗檔](../../build/ui-qa/ipad-narrow-0.1.0-build-4-delivery/SHA256SUMS.txt)

交付檔和實機證據保存在同機工作樹的 `build/ui-qa/`，Git 提交包含來源與文字紀錄。

## 驗證

- 本輪 `git diff --check` 通過。用 `git diff --no-ext-diff --no-textconv --full-index --binary f416fece8324ba4d8f576db2399c3879892ed304 0cd666dc778b38e26555fb03b5160a2055b84dba -- Apps Sources Tests | shasum -a 256` 核對來源補丁，摘要為 `0a8933c121b43a2c27f176e1e263cdd3ad20acce9c81fd978b434319fdb8fcc4`，與 build 4 封裝一致。
- 本輪在交付目錄執行 `shasum -a 256 -c SHA256SUMS.txt`，兩份 ZIP 校驗通過，exit 0。
- 沿用 SwiftPM 2,756 項的紀錄，2,734 通過、22 跳過、0 失敗。沿用 build 4 實機 XCTest 1／1 的通過紀錄。iPad 窄窗 403.5 × 834 pt、最大無障礙字級下，從 A 複製曝光與遮罩，回圖庫開 B 後貼上，按一次復原即還原 B 原本的曝光與遮罩。[驗測報告](../testing/reports/2026-11-28-mac-ipad-input-legibility.md#ipad-窄窗-build-4-交付封裝2026-12-03)

## 未提交檔案

本輪產品和交接文件均納入上述兩筆提交。安裝包和實機證據維持在 Git 忽略的目錄。

## 待補測

1. `NOT RUN`。VoiceOver 維持開啟，在 iPad 窄窗、最大字級下手動開啟遮罩預覽。用手指直通手勢繪製，再沿原路擦除，確認新覆蓋出現又消失、原筆劃保留。
2. `NOT RUN`。備妥實體鍵盤後，在相同窄窗與字級的曝光數值欄實按 Return、Esc，分別確認提交新值及取消未提交輸入。

## 接手

先用 `git status --short --branch` 和 `git log -2 --oneline` 核對同一工作樹。若安排補測，先從 VoiceOver 手指直通開始，將結果寫回[計劃表](../superpowers/plans/2026-11-30-ipad-inspector-tools-and-edited.md#ipad-窄窗-build-4-交付收尾2026-12-03)。沿用已通過的案例。任何推送、合併或重定基底須另有使用者授權。

## 建議技能

補實機證據後更新交接時使用 `verification-before-completion` 與 `handoff`。
