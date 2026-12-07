# 局部調整遮罩組合驗證

驗證日期 2026-12-07。使用既有 `codex/mask-combination` worktree，基準為 `origin/main` 的本機追蹤提交 `acac409e13194ffa3f120772eeb434a64c151f99`。

## 行為與相容性

- Mac 與 iPad 共用局部調整面板。所選調整可用「加入」、「減去」、「交集」建立元件。可個別選取並編輯幾何或範圍、反轉和移除。既有畫布手勢會寫入所選元件。
- 第一次組合以原有遮罩為基底。移除基底後由下一個元件接替。移除最後一個元件會刪除該筆局部調整。每筆調整維持一份參數和不透明度。
- Core Image Metal kernel 在相同畫面範圍按順序計算遮罩權重。預覽與匯出共用渲染器。預覽與 8-bit TIFF 以相同合成來源和原始尺寸對照，像素通道最大允許差為 1。
- Sidecar 維持 v5。新增的 `components` 欄位可省略，解碼缺省值為 `nil`，沿用單一遮罩。編碼同步保留既有基底欄位，供較舊版本讀取基底。

## Mac 24 MP 效能

Mac16,10、arm64、macOS 26.7.4、Xcode 27.2。使用 6000 × 4000 合成影像，停用 Core Image 中間結果快取，重複使用同一個 CIContext 和 RGBA8 輸出緩衝區。計時從建立局部調整渲染圖開始，到輸出完整像素緩衝區為止。每組暖機 2 次、計時 10 次，單位為毫秒。每組參數使用相同的線性漸層、放射狀漸層、亮度範圍和 +0.5 曝光。組合順序為線性基底，加入放射狀漸層，再與亮度範圍取交集。

| 測試 | 中位數 | 最小 | 最大 |
| --- | ---: | ---: | ---: |
| 舊版單遮罩 | 17.83 | 17.18 | 18.44 |
| 舊版三筆獨立調整 | 36.53 | 35.99 | 36.99 |
| 新版單遮罩 | 17.91 | 17.34 | 18.67 |
| 新版三筆獨立調整 | 36.82 | 36.46 | 37.17 |
| 新版單筆三元件組合 | 27.28 | 27.07 | 27.47 |

舊版基準以三筆各自套用曝光的局部調整處理相同三種遮罩。新版組合只套用一次曝光。兩組量測可比較執行成本，輸出影像各自依其調整方式變化。量測涵蓋渲染及像素輸出，素材為合成影像。效能數字不作為驗收門檻。

## 驗證

| 命令 | 出碼 | 結果 |
| --- | ---: | --- |
| `swift test` | 0 | `PASS`。共 2,825 項，2,815 通過，10 跳過，0 失敗。 |
| `swift test -c release --filter MaskCombinationBenchmarkTests` | 0／0 | `PASS`。舊版及新版各執行 1 項量測測試。 |
| `LUMAHARBOR_SCRATCH_PATH=.build/mask-combination-mac Scripts/build-app-bundle.sh release` | 0 | `PASS`。Mac Release 建置成功。 |
| `xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Release -destination 'generic/platform=iOS' -derivedDataPath .build/mask-combination-ipad -jobs 4 CODE_SIGNING_ALLOWED=NO build` | 0 | `PASS`。iPad 未簽章 Release 建置成功。 |
| `Scripts/verify-release-privacy.sh build/LumaHarbor.app` | 0 | `PASS`。 |
| `Scripts/verify-release-privacy.sh .build/mask-combination-ipad/Build/Products/Release-iphoneos/LumaHarborPad.app` | 0 | `PASS`。 |
| `codesign --verify --deep --strict build/LumaHarbor.app` | 0 | `PASS`。Mac ad-hoc 簽章驗證。 |
| `plutil -lint Sources/Localization/Resources/*.lproj/Localizable.strings` | 0 | `PASS`。八種語言各補齊七個字串。 |
| `git diff --check`、`git diff --cached --check` | 0 | `PASS`。新增文字的私人路徑掃描也通過。 |

新增的九項測試全數通過。測試涵蓋三種運算及越界限制、線性漸層與亮度範圍交集、元件順序與反轉、基底移除、預覽與 TIFF 匯出、v5 fixture、元件 round-trip 與預設值，以及畫布所選元件的幾何編輯與還原。10 項 `SKIPPED` 為既有的選用效能測試與素材檢查。

實作前執行 `swift test --filter 'LocalMaskCombinationTests|SidecarMaskCombinationTests'`，出碼 1，確認新增測試依賴的 API 尚未存在。實作後初次執行同一命令，出碼 1，發現合成影像的亮度門檻需涵蓋渲染色彩空間。首次面板 focused build 出碼 1，修正了污點修復預覽所傳入的型別。修正後 focused test 出碼 0，共 39 項通過。新版效能試跑出碼 1，當時建置讀到了不同階段的 API 和呼叫端。固定原始碼後重跑出碼 0，表格採用重跑結果。

效能原始樣本與量測程式保留在本機忽略路徑 `.build/mask-combination-evidence/`。

## Git 狀態

- 寫入者與 worktree 擁有者為 Codex。分支 `codex/mask-combination` 追蹤 `origin/main`。
- 受驗產品提交 `c3a57c17bca9c3041d3def79b6d9a5bfcfd732ed`，訊息為 `feat: combine masks within local adjustments`。本驗證報告與 `CURRENT.md` 另做本機文件提交。
- `git ls-remote origin refs/heads/main` 出碼 128，環境無法解析遠端主機。工作依使用者指定的本機追蹤基準進行。
- 標準 `git commit` 出碼 128，原因為環境拒絕建立 worktree 的 Git index lock。以相同暫存內容的本機索引副本重試後成功。僅進行本機提交。

## 變更檔案

- `Sources/AdjustmentUI/LocalAdjustmentsPanel.swift`
- `Sources/AdjustmentUI/MaskOverlayViews.swift`
- `Sources/AdjustmentUI/PadAdvancedMaskOverlayViews.swift`
- `Sources/EditorCore/EditorSession.swift`
- `Sources/EditorCore/LocalMaskEditTarget.swift`
- `Sources/Localization/Resources/de.lproj/Localizable.strings`
- `Sources/Localization/Resources/en.lproj/Localizable.strings`
- `Sources/Localization/Resources/es.lproj/Localizable.strings`
- `Sources/Localization/Resources/fr.lproj/Localizable.strings`
- `Sources/Localization/Resources/ja.lproj/Localizable.strings`
- `Sources/Localization/Resources/ko.lproj/Localizable.strings`
- `Sources/Localization/Resources/zh-Hans.lproj/Localizable.strings`
- `Sources/Localization/Resources/zh-Hant.lproj/Localizable.strings`
- `Sources/LumaHarborApp/Views/LinearGradientOverlayView.swift`
- `Sources/PhotoLibraryCore/Sidecar/PhotoSidecar.swift`
- `Sources/RawProcessingCore/Kernels/AdjustmentKernels.metal`
- `Sources/RawProcessingCore/Model/LocalAdjustment.swift`
- `Sources/RawProcessingCore/Pipeline/AdjustmentPipeline.swift`
- `Sources/RawProcessingCore/Pipeline/LocalAdjustmentRenderer.swift`
- `Tests/EditorCoreTests/EditorSessionEditingTests.swift`
- `Tests/LumaHarborAppTests/LinearGradientOverlayContractTests.swift`
- `Tests/PhotoLibraryCoreTests/SidecarMaskCombinationTests.swift`
- `Tests/RawProcessingCoreTests/LocalMaskCombinationTests.swift`
- `docs/coordination/CURRENT.md`
- `docs/testing/reports/2026-12-07-mask-combination.md`

## 未驗項目與風險

- `NOT RUN`。Mac 與實體 iPad 的互動操作、VoiceOver、Pencil 與真實 RAW 上的主體／背景取樣對照。自動對照固定相同解碼尺寸。不同預覽解析度的 Vision 與範圍遮罩邊緣仍需實拍素材驗證。
- 舊版 v5 App 可讀取基底。若舊版重新寫入新版 sidecar，可能遺失其無法辨識的元件欄位。
- 產品提交後工作樹乾淨。驗證文件另以協調提交記錄。

## 下一步

以 Mac 與實體 iPad 的 S1 檢查新增、選取、反轉、移除、還原和重開後的遮罩組合。
