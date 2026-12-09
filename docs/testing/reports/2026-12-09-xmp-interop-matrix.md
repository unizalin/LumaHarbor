# XMP 預設集互通矩陣與匯入摘要

## 範圍與受驗版本

2026-12-09，Codex 在 `codex/xmp-interop-matrix` 實作。分支從本機 `origin/main` 的 `43301998fea72e5253dc632880481c7ab0c4c072` 起始，受驗產品提交為 `fe415a5ed91ba153a5b8b3e2f81accf5bec15b5d`（`feat: report XMP preset field compatibility on import`）。使用 macOS 26.7.4、arm64、Xcode 27.2（27B52）、Apple Swift 6.4.2。測試素材為合成 XMP 與 Git 內既有 fixture。歷史背景見 [2026-09-17 XMP 套用修正](2026-09-17-lightroom-xmp-application-fix.md)。

## 欄位矩陣

能力表列有 113 個命名空間限定的 `crs:` 欄位，包含 62 個可來回、28 個近似、23 個僅保留。另驗證不支援的代表性輸入。分類以每個 XMP 頂層屬性為單位。空值或格式錯誤依實際解析結果處理。預設集名稱、ProcessVersion、WhiteBalance 模式等既有管理欄位排除於計數。

| 分類 | XMP 欄位 | 數量 | 匯入及重新匯出 |
| --- | --- | ---: | --- |
| 可來回 | `Exposure2012`、`Vibrance`、`Saturation` | 3 | 讀入基本調整，從 patch 產生 XMP。 |
| 可來回 | `Temperature`、`Tint` | 2 | 以 Adobe 絕對白平衡數值保存及寫回。將預設集套用至照片時，需要該照片的白平衡基準。 |
| 可來回 | `HueAdjustment`、`SaturationAdjustment`、`LuminanceAdjustment` 各搭配 `Red`、`Orange`、`Yellow`、`Green`、`Aqua`、`Blue`、`Purple`、`Magenta` | 24 | 八色 HSL 的三個控制各自保存及寫回。 |
| 可來回 | `SplitToningShadowHue`、`SplitToningShadowSaturation`、`SplitToningHighlightHue`、`SplitToningHighlightSaturation`、`SplitToningBalance` | 5 | 分割色調欄位各自保存及寫回。 |
| 可來回 | `ToneCurvePV2012`、`ToneCurvePV2012Red`、`ToneCurvePV2012Green`、`ToneCurvePV2012Blue` | 4 | 四條點曲線以 0–255 座標讀寫。無點的個別色版曲線可省略。 |
| 可來回 | `ConvertToGrayscale`、`GrayMixerRed`、`GrayMixerOrange`、`GrayMixerYellow`、`GrayMixerGreen`、`GrayMixerAqua`、`GrayMixerBlue`、`GrayMixerPurple`、`GrayMixerMagenta` | 9 | 黑白開關及八色混合欄位可獨立讀寫。 |
| 可來回 | `ColorGrade` 搭配 `Shadow`、`Midtone`、`Highlight`、`Global` 和 `Hue`、`Sat`、`Lum` 的 12 種組合，加上 `ColorGradeBlending`、`ColorGradeBalance` | 14 | 四區色彩分級與混合、平衡值可寫回。 |
| 可來回 | `LensProfileEnable` | 1 | 對應 LumaHarbor 的自動鏡頭校正開關，實際校正視 RAW 解碼器支援而定。 |
| 近似 | `Contrast2012`、`Highlights2012`、`Shadows2012`、`Whites2012`、`Blacks2012` | 5 | 匯入本機明暗控制。數值可寫回。 |
| 近似 | `Texture`、`Clarity2012`、`Dehaze` | 3 | 匯入本機質感控制。數值可寫回。 |
| 近似 | `Sharpness`、`SharpenRadius` | 2 | 銳利化強度套用 1.5 倍比例，匯出時反向換算。半徑直接讀寫。 |
| 近似 | `LuminanceSmoothing`、`LuminanceNoiseReductionDetail`、`ColorNoiseReduction`、`ColorNoiseReductionDetail` | 4 | 四個數值可寫回。Core Image 將降噪控制合併處理。 |
| 近似 | `PostCropVignetteAmount`、`PostCropVignetteMidpoint`、`PostCropVignetteFeather`、`PostCropVignetteRoundness` | 4 | 匯入本機暈影，數值可寫回。 |
| 近似 | `GrainAmount`、`GrainSize`、`GrainFrequency` | 3 | 匯入本機顆粒，第三欄對應粗糙度。數值可寫回。 |
| 近似 | `ParametricShadows`、`ParametricDarks`、`ParametricLights`、`ParametricHighlights`、`ParametricShadowSplit`、`ParametricMidtoneSplit`、`ParametricHighlightSplit` | 7 | 四區與三個分界值可寫回，套用時由本機曲線近似處理。 |
| 僅保留 | `CameraProfile` | 1 | 寫入描述檔名稱請求，可從 patch 重建 XMP 欄位。啟用中的渲染設定不會因匯入而套用該描述檔。 |
| 僅保留 | `RGBTable`、`Look`、`LensBlur` | 3 | 保留原始封包的屬性。從空白封包匯出時不產生這些屬性。 |
| 僅保留 | `SharpenDetail`、`SharpenEdgeMasking`、`LuminanceNoiseReductionContrast`、`ColorNoiseReductionSmoothness` | 4 | 保留原始屬性，無調整映射。 |
| 僅保留 | `RedHue`、`RedSaturation`、`GreenHue`、`GreenSaturation`、`BlueHue`、`BlueSaturation` | 6 | 保留原始校正欄位，無調整映射。 |
| 僅保留 | `DefringePurpleAmount`、`DefringePurpleHueLo`、`DefringePurpleHueHi`、`DefringeGreenAmount`、`DefringeGreenHueLo`、`DefringeGreenHueHi` | 6 | 保留原始色邊欄位，無調整映射。 |
| 僅保留 | `PointColors`、`ColorVariance`、`CurveRefineSaturation` | 3 | 保留原始點色彩欄位，無調整映射。 |
| 不支援 | 例如 `crs:Exposure` 舊欄位、`crs:SyntheticFutureField`、其他命名空間的 `Exposure2012`、格式錯誤的 `Contrast2012` | — | 略過調整映射。測試確認這些原始值仍能隨封包匯出。 |
| 不支援 | 缺少 ProcessVersion、舊版本 `5.0`、非有限或無法解析的版本 | — | 封包可保留，各調整欄位均略過映射。 |

矩陣測試逐一匯入已登錄的欄位，檢查分級與 patch，移除來源封包後再匯出並重匯。這可驗證欄位由調整模型重建。僅保留案例另驗證原始封包匯出結果。混合案例涵蓋點曲線與參數曲線並存、顯式零值、錯誤數值、舊版欄位、未知結構與同名不同命名空間。

## 修正與摘要行為

- **參數曲線修正匯入分類。** 能力表原已標示近似。匯入預覽現在也將七個欄位逐一列為近似。Mac 沿用純量近似欄位的勾選功能。共享同一個 patch 欄位的點曲線保有獨立清單，參數曲線不出現在該純量勾選區。
- **CameraProfile 修正能力表方向。** 既有匯出器可從保存的名稱請求重建欄位。方向因此標為 `roundTrip`，支援層級維持 `preserved`。其他已知的僅保留欄位仍依原始封包回寫。
- **原生 XMP 匯出補上流程版本。** 先前沒有來源封包時，匯出會漏寫 `ProcessVersion`，LumaHarbor 重匯時便略過調整。新封包使用既有支援門檻 `6.7`。既有封包的版本照原值保留。匯入拒絕使用非有限的流程版本進行調整映射。
- **兩端在儲存後顯示結果。** Mac 在原匯入視窗顯示，iPad 從預設集面板開啟結果頁。每份預設集皆有「已套用」、「近似套用」及「不支援」計數，可展開欄位明細。兩端的「不支援」總數包含僅保留的欄位，展開時列出各自的名稱。Mac 主動取消勾選的欄位列為「已排除」，近似計數隨儲存內容調整。混合批次只顯示儲存成功的預設集欄位，並回報成功檔案數。
- **既有格式與設定。** `.lhpreset` 摘要按檔案內的 patch 欄位計數。來源 XMP 保留在封包內，包括使用者排除的值，日後從該封包匯出時仍可能帶出。欄位摘要描述匯入結果，照片上的實際效果取決於套用情境。Adobe renderer 開關未異動。

## 驗證

兩端 Release 產物的 Info.plist 均讀回版本 0.1.1（build 5）。

| 命令 | 出碼 | 結果 |
| --- | ---: | --- |
| `swift test` | 0 | `PASS`。總數 2,901，通過 2,878，跳過 23，失敗 0。 |
| `swift test --filter 'XMP\|PresetLibraryViewModelTests\|EightLanguageLocalizationGateTests\|PresetApplicatorTests\|PadPresetContractTests'` | 0 | `PASS`。總數 228，通過 225，跳過 3，失敗 0。八語 gate 11 項全數通過。 |
| `LUMAHARBOR_SCRATCH_PATH=.build/xmp-interop-mac Scripts/build-app-bundle.sh release` | 0 | `PASS`。Mac Release 建置成功。 |
| `xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Release -destination 'generic/platform=iOS' -derivedDataPath .build/xmp-interop-ipad -jobs 4 CODE_SIGNING_ALLOWED=NO build` | 0 | `PASS`。iPad 未簽章 Release 建置成功。 |
| `Scripts/verify-release-privacy.sh build/LumaHarbor.app` | 0 | `PASS`。Mac Release 產物隱私掃描。 |
| `Scripts/verify-release-privacy.sh .build/xmp-interop-ipad/Build/Products/Release-iphoneos/LumaHarborPad.app` | 0 | `PASS`。iPad Release 產物隱私掃描。 |
| `codesign --verify --deep --strict build/LumaHarbor.app` | 0 | `PASS`。Mac 產物的 ad-hoc 簽章驗證。 |
| `git diff --check`、`git diff --cached --check` | 0／0 | `PASS`。產品提交暫存新增行的私人路徑、簽章資料與憑證樣式掃描也通過。 |

- 修正前的 `swift test --filter 'XMPFeatureCapabilityTests|XMPCompositeImportTests'` 為 `FAIL`，出碼 1。13 項中 11 通過、0 跳過、2 項失敗（三個斷言），重現 CameraProfile 方向與參數曲線分級落差。
- 修正前的 `swift test --filter 'testExportOfNativePresetWithNoEnvelopeStillProducesValidXMP|testUnparsableProcessVersionIsNotRecognized'` 為 `FAIL`，出碼 1。2 項中 0 通過、0 跳過、2 項失敗，重現空白封包重匯與非有限版本的問題。上述案例均納入通過的完整測試。
- `SKIPPED` 共 23 項。私有 Lightroom XMP 3 項與 RAW 14 項缺少素材設定。另有 6 項選用筆刷、匯出或效能測試未啟用。
- `NOT RUN`。Mac UI、iPad 模擬器、實體 iPad 安裝與互動、照片輸出視覺對照。這輪建置未安裝至裝置。

## 交接

- 狀態 `DONE_WITH_CONCERNS`。工作樹擁有者與寫入者為 Codex，Claude 進行唯讀複驗。產品提交後相對 upstream `origin/main` 為 ahead 1、behind 0。報告及協作狀態另做一筆本機提交。產品提交後工作樹乾淨。遠端唯讀查詢 `git ls-remote origin refs/heads/main` 出碼 128，環境無法解析遠端主機，已用指定的本機追蹤提交核對。未推送、合併或 rebase。
- 核心變更位於 `Sources/PresetCore/XMP/` 的 `PresetImportSummary.swift`、`XMPFeatureCapability.swift`、`XMPImportExport.swift`、`XMPMappingRegistry.swift`。
- 介面變更包括 `Sources/AdjustmentUI/PresetImportResultsView.swift`、`Sources/LumaHarborApp/Views/` 的 `ImportPresetSheet.swift` 與 `PresetBrowserView.swift`、`Sources/LumaHarborApp/ViewModels/PresetLibraryViewModel.swift`、iPad 的 `PadEditorPresetViews.swift` 與 `PadPresetLibrary.swift`。八個 `Sources/Localization/Resources/*.lproj/Localizable.strings` 各補七個字串。
- 測試變更包括 `Tests/LumaHarborAppTests/PresetWorkflowTests.swift`，以及 `Tests/PresetCoreTests/` 的 `XMPCompositeImportTests.swift`、`XMPFeatureCapabilityTests.swift`、`XMPImportExportTests.swift`、`XMPInteropMatrixTests.swift`、`XMPMappingTests.swift`。

## 下一步

Claude 以 Mac UI 與 iPad 模擬器匯入 Git 內的 `Tests/PresetCoreTests/Fixtures/XMP/basic-hsl-curve.xmp`，確認儲存後顯示已套用 35、近似套用 16、不支援 3，展開可見欄位名稱及僅保留的 `CameraProfile`、`SharpenDetail`、`SharpenEdgeMasking`。Mac 再取消勾選 `basic.contrast` 後匯入，確認近似套用減為 15，明細的「已排除」列出 `Contrast2012`。記錄兩端結果並回報。遵循既有唯讀分工與 Git 操作限制。
