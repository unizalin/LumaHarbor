# 修改地圖

想改一個功能時，先在這裡找它在哪裡，以及會不會影響另一個平台。內容在 2026-12-30 對照程式 `b8dbba25`。字級與間距看[畫面規則表](ui-rules.md)。

## 程式分成幾層

```text
LumaHarborApp (Mac)   LumaHarborPadApp (iPad)   畫面，兩端各做各的
        └──────────┬──────────┘
             AdjustmentUI                       兩端共用的面板與元件
              EditorCore                        修圖流程、圖庫查詢、復原
           PhotoLibraryCore                     來源、掃描、存檔、縮圖
              PresetCore                        預設集、Lightroom 格式
          RawProcessingCore                     解碼、算圖、匯出檔案
             Localization                       八種語言的文字
```

上層可以用下面任何一層，下層不能反過來用上層。改下層會同時影響 Mac 和 iPad。

表格裡的路徑都從 `Sources/` 開始；`iPad/` 代表 `Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/`。

## 改一處，兩端都會變

| 想改什麼 | 去哪裡 |
| --- | --- |
| 標題大小、框、分隔線與收合 | `AdjustmentUI/TouchPanelControls.swift`、`AdjustmentUI/Level2DisclosureGroup.swift`。兩端的數字不同，但寫在同一處 |
| 滑桿、加減按鈕、數值欄 | `AdjustmentUI/AdjustmentSliderRow.swift`、`AdjustmentUI/AdjustmentValueInput.swift` |
| 色彩、細節、曲線等面板的內容 | `AdjustmentUI/` 裡名稱以 `Panel.swift` 結尾的檔案 |
| 工具的名稱與搜尋 | `AdjustmentUI/InspectorCatalog/InspectorCatalog.swift` |
| 照片算出來的樣子 | `RawProcessingCore/Pipeline/AdjustmentPipeline.swift`；局部調整在 `RawProcessingCore/Pipeline/LocalAdjustmentRenderer.swift` |
| 開照片與拖滑桿時的預覽、快取、先準備下一張 | `RawProcessingCore/Preview/`、`EditorCore/EditorSession+Preview.swift`。下一張是哪一張由 `LibraryViewModel.swift` 決定，iPad 還沒開啟 |
| 一鍵初修 | 分析 `RawProcessingCore/FirstEdit/`、流程 `EditorCore/EditorSession+FirstEdit.swift`、畫面 `AdjustmentUI/FirstEditPanel.swift` |
| 第一次掃描與重新掃描 | `PhotoLibraryCore/Scanning/`、`PhotoLibraryCore/Service/PhotoLibraryService.swift`。最多同時讀 6 張，數量是 `filesReadAtOnce` |
| 批次匯出的順序與結果 | `RawProcessingCore/Export/BatchExportQueue.swift`。iPad 再經過 `AdjustmentUI/PadBatchExporter.swift`，會列出因修圖檔損壞而沒有匯出的照片 |
| 星空疊圖 | 算法 `RawProcessingCore/Stacking/`，從 `StarStacker.swift` 開始看；流程 `EditorCore/StarStackSession.swift`；兩端共用的照片比較、照片列與文字 `AdjustmentUI/StarStackViews.swift`。量測與試疊用 `LumaHarborStackTrial`，不進 App |
| 星空顏色與星圖 | 算法 `RawProcessingCore/NightSky/`（認星 `SkyRecognizer.swift`、顏色 `StarColors.swift`、時間與地點 `SkyClock.swift`、要畫什麼 `SkyChart.swift`）；清理 `RawProcessingCore/Stacking/CleanSky.swift`；終極版與自然版的數值 `RawProcessingCore/Stacking/SkyVersion.swift`；流程 `EditorCore/SkyColorSession.swift`；兩端共用的星圖 `AdjustmentUI/SkyChartOverlay.swift`、地點選單與說明文字 `AdjustmentUI/SkyPlacePicker.swift`；修圖畫面的星圖 `EditorCore/SkyMapState.swift`、`AdjustmentUI/SkyMapLayer.swift` |
| 星星、星座連線、城市與星名的資料 | `RawProcessingCore/Resources/` 的四個 csv 檔。星星由 `Scripts/make-star-table.py` 從 Wikidata（CC0）產生，不要手改 |
| 縮圖上的疊圖張數 | 標記 `StarStackMark` 在 `AdjustmentUI/StarStackViews.swift`；張數由 `RawProcessingCore/Decoding/RawMetadata.swift` 讀出，存進圖庫索引 |
| 圖庫的篩選與排序 | `EditorCore/LibraryQueryEngine.swift`、`PhotoLibraryCore/Index/PhotoIndexStore.swift` |
| 連拍分組與照片比較 | `EditorCore/PhotoBurstGrouping.swift`、`AdjustmentUI/PhotoBurstPickView.swift`、`AdjustmentUI/PhotoComparisonView.swift` |
| 同步設定時會複製什麼 | `AdjustmentUI/AdjustmentSyncGroup.swift`、`PhotoLibraryCore/Batch/BatchAdjustmentSyncService.swift` |
| 複製、貼上與同步設定的視窗 | `AdjustmentUI/AdjustmentSettingsSheet.swift`，裡面兩端各有一種排法 |
| 搬入 Lightroom 修圖 | `PresetCore/XMP/LightroomPhotoEdits.swift`、`EditorCore/LightroomImport.swift`、`AdjustmentUI/LightroomImportView.swift` |
| 縮圖怎麼產生 | `PhotoLibraryCore/Cache/ThumbnailProvider.swift` |
| 修圖檔的格式 | `PhotoLibraryCore/Sidecar/PhotoSidecar.swift`。會影響舊照片，先問使用者 |
| 修圖檔損壞時 | 不會提示使用者的地方不能移走壞檔，要用 `PhotoLibraryService.readAdjustments` 或 `PhotoDocumentStore.readAppCopyAdjustments` 讀取。iPad 外接資料夾的壞檔，只在開啟或存檔會提示時用 `PhotoDocumentStore.setAsideDamagedEdits` 移走。Mac 由 `LibraryViewModel.handlePhotoSelectionChange` 在提示時移走，而且要在照片可以編輯以前。新的修圖檔要沿用圖庫裡的評分、旗標與關鍵字，App 內照片由 `PhotoDocumentStore.libraryIndex` 查詢 |
| 介面文字 | `Localization/Resources/` 的八個語言檔，要一起改 |
| 品牌圖示、字標、首次使用與「關於」的內容 | `AdjustmentUI/BrandViews.swift`；圖檔由 `Scripts/generate-app-icons.sh` 從 `Resources/Brand/` 產生，不要手改；App 圖示是 `Resources/AppIcon.icon`。A、D 兩版的分工見 [D-082](../coordination/DECISIONS.md) |

## 兩端各有一份，改一邊要問另一邊

| 想改什麼 | Mac | iPad |
| --- | --- | --- |
| 修圖面板的外框與分頁 | `LumaHarborApp/Views/InspectorView.swift` | `iPad/PadInspectorHost.swift`、`iPad/PadEditorInspectorContainer.swift` |
| 修圖畫面 | `LumaHarborApp/Views/EditorView.swift` | `iPad/PadEditorView.swift`、`iPad/PadEditorCanvasView.swift` |
| 圖庫與縮圖格 | `LumaHarborApp/Views/LibraryGridView.swift`、`LumaHarborApp/Views/ThumbnailView.swift` | `iPad/PadLibraryGrid.swift`、`iPad/PadThumbnailCell.swift` |
| 資料夾側欄 | `LumaHarborApp/Views/LibrarySidebarView.swift` | `iPad/PadLibrarySidebar.swift` |
| 底片列 | `LumaHarborApp/Views/FilmstripView.swift` | `iPad/PadEditorFilmstrip.swift` |
| 裁切框 | `LumaHarborApp/Views/CropOverlayView.swift` | `iPad/PadCropOverlayView.swift` |
| 線性漸層與局部修護的拖曳 | `LumaHarborApp/Views/LinearGradientOverlayView.swift`、`LumaHarborApp/Views/SpotHealOverlayView.swift` | `AdjustmentUI/PadAdvancedMaskOverlayViews.swift` |
| 資訊頁 | `LumaHarborApp/Views/InspectorView.swift` | `iPad/PadEditorInfoViews.swift` |
| 預設集頁 | `LumaHarborApp/Views/PresetBrowserView.swift` | `iPad/PadEditorPresetViews.swift` |
| 建立與編輯預設集的視窗 | `LumaHarborApp/Views/CreatePresetSheet.swift`、`LumaHarborApp/Views/EditPresetSheet.swift` | `iPad/PadEditorPresetViews.swift` |
| 視窗的共用排法 | `AdjustmentUI/SheetWindow.swift` | `AdjustmentUI/TouchWindow.swift` |
| 篩選視窗 | `LumaHarborApp/Views/LibraryFilterSheets.swift` | `iPad/PadLibraryFilterSheet.swift` |
| 關鍵字視窗 | `LumaHarborApp/Views/LibraryFilterSheets.swift` | `iPad/PadLibraryGrid.swift` |
| 設定視窗 | `LumaHarborApp/Views/SettingsView.swift` | `iPad/PadLibrarySettingsView.swift` |
| 還沒加入照片來源的畫面 | `LumaHarborApp/Views/RootView.swift` | `iPad/PadLibraryGrid.swift` |
| 「關於 Rinascura」 | `LumaHarborApp/Views/AboutWindow.swift` | `iPad/PadLibrarySettingsView.swift` |
| 匯出畫面 | `LumaHarborApp/Views/ExportSheet.swift`、`LumaHarborApp/Views/BatchExportSheet.swift` | `iPad/PadEditorExportViews.swift` |
| 開照片與存檔 | `LumaHarborApp/ViewModels/LibraryViewModel.swift` → `PhotoLibraryCore/Service/PhotoLibraryService.swift` | `EditorCore/PhotoDocumentEditor.swift` → `PhotoLibraryCore/Documents/PhotoDocumentStore.swift` |
| 圖庫的操作流程 | `LumaHarborApp/ViewModels/LibraryViewModel.swift` | `EditorCore/LibraryBrowserSession.swift` |
| 星空疊圖與星空顏色的視窗內容 | `AdjustmentUI/StarStackWindow.swift`、`AdjustmentUI/SkyColorWindow.swift` | `AdjustmentUI/TouchStarStackWindow.swift`、`AdjustmentUI/TouchSkyColorWindow.swift` |
| 兩個星空視窗的入口 | `LumaHarborApp/Views/LibraryGridView.swift`（工具列）、`LumaHarborApp/LumaHarborCommands.swift`（選單） | `iPad/PadLibraryGrid.swift`；星空顏色另外在 `iPad/PadEditorToolbar.swift` |
| 疊圖的進度列與完成後的提示 | `LumaHarborApp/Views/RootView.swift`，外觀是 `AdjustmentUI/StarStackViews.swift` 的 `StarStackBar` | `iPad/PadRootView.swift`，外觀是 `iPad/PadStarStackWindow.swift` 的 `PadFinishedStackBar` |
| 星空成品的存檔與自動開啟 | `LumaHarborApp/ViewModels/LibraryViewModel.swift` | `iPad/PadNightSkyCoordinator.swift`、`iPad/PadAppServices.swift`、`EditorCore/NightSkyPhotoOpening.swift` |
| 疊圖與星空存檔的背景時間 | `LumaHarborApp/ViewModels/LibraryViewModel.swift` | `iPad/PadNightSkyActivity.swift`、`EditorCore/NightSkyBackgroundWork.swift` |
| 同時修改多張 | `LumaHarborApp/ViewModels/LibraryViewModel.swift` | `iPad/PadBatchAdjustmentCoordinator.swift` |

放射狀遮罩、筆刷、對焦點與一鍵初修的畫面疊層是共用的，不在這張表裡。

## 新增一個滑桿要改哪些地方

1. 數值與預設值：`RawProcessingCore/Model/PhotoAdjustments.swift`。會多存一個欄位，要確認舊照片仍讀得到、外觀不變。
2. 算圖：`RawProcessingCore/Pipeline/AdjustmentPipeline.swift`。
3. 預設集：`PresetCore/Model/` 的 `AdjustmentFieldID.swift`、`AdjustmentPatch.swift`、`PhotoAdjustmentsFieldAccess.swift`，以及 `PresetCore/Application/PresetApplicator.swift`。
4. Lightroom 對照：`PresetCore/XMP/XMPMappingRegistry.swift`、`PresetCore/XMP/XMPImportExport.swift`。
5. 同步分組：`AdjustmentUI/AdjustmentSyncGroup.swift`。
6. 畫面：對應的面板，以及 `AdjustmentUI/InspectorCatalog/InspectorCatalog.swift`。
7. Mac 建立預設集的選項：`LumaHarborApp/Views/CreatePresetSheet.swift`。iPad 的選項跟著第 5 步的分組。
8. 八種語言的名稱，以及 `PresetCore/Model/AdjustmentFieldID+DisplayName.swift`。

## 修改前要知道

- 最常改的檔案是 `EditorCore/EditorSession.swift`、`LibraryViewModel.swift` 和 `PhotoLibraryService.swift`，後兩個也很大。兩件工作都會動到同一個時，不要同時進行。
- 改圖庫索引的欄位時，`PhotoLibraryCore/Index/PhotoIndexStore.swift` 的 `schemaVersion` 要加 1，並寫好舊索引怎麼升級。安裝後第一次打開會升級索引，所以安裝指令會回報 `DIFFERENT`，要逐欄核對資料。
- 完整測試、開隔離的測試版和安裝都有固定指令，寫在 [README](../../README.md#開發者驗證)。
- 改 `TouchPanelControls.swift` 或 `Level2DisclosureGroup.swift` 會同時影響兩端的每一頁，兩端都要看過。
- `AdjustmentUI` 有四個檔案直接使用 `PresetCore`，但 `Package.swift` 沒有寫這個關係。目前能建置，還沒修正。
- 8 月的[跨平台設計](../superpowers/specs/2026-08-24-cross-platform-adjustments-design.md)寫 `AdjustmentUI` 只使用 `EditorCore`，現在已不是這樣，以這一頁為準。

新增、搬移或刪除表中的檔案時，同一次修改就更新這一頁。
