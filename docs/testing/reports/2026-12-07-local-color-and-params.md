# 局部色票與細節參數驗證

## 狀態

`DONE_WITH_CONCERNS`。本機實作、兩端 Release 建置與自動驗證完成。雙端互動及實拍視覺對照待驗。

## Git 狀態

- 寫入者與 worktree 擁有者為 Codex。使用既有任務分支 `codex/local-color-and-params`，無 upstream。
- 基底為 `codex/mask-combination` 的 `0816ba9b776c0cc8083fd6882262e521d3fa259a`。其整合基準為本機追蹤的 `origin/main`，SHA 為 `acac409e13194ffa3f120772eeb434a64c151f99`。
- 受驗產品提交 `23ec67892c775aa8fda4036d747eadeffea296a7`，訊息為 `feat: add local color and detail adjustments`。產品提交領先基底 1 筆、落後 0 筆，領先 `origin/main` 3 筆、落後 0 筆。
- 本報告與 `CURRENT.md` 另以 `docs: record local color verification` 記錄。所有提交均留在本機。
- 首次建立文件提交時，`git commit` 因環境拒絕建立 index lock 而出碼 128。重試時使用工作樹內的同內容暫存索引。

## 變更

- `LocalAdjustmentPatch` 新增色票、清晰度、去朦朧、銳化與降噪。Sidecar 保持 v5，省略的欄位解碼為 `nil`。
- 色票以其飽和度為混合強度，保留線性 sRGB 亮度與 alpha，再依單一或組合遮罩混合。清晰度、去朦朧、銳化與降噪沿用全域設定尺度及渲染器。局部降噪量同時提供給全域降噪的亮度與色彩強度。預覽沿用解碼比例縮放濾鏡半徑。
- Mac 與 iPad 在共用局部調整面板顯示色相、色票飽和度和四個滑桿。五項內建預設的顯示名稱由 `PresetDisplayText` 依八種語言提供。切換預設取代整組局部調整值，保留遮罩的位置、元件與不透明度。兩個 ND 預設分別降低曝光 1 EV、2 EV。暖色天空和冷色天空套用不同色票，日落另降低曝光 0.35 EV。

### 變更檔案

- `Sources/AdjustmentUI/LocalAdjustmentsPanel.swift`
- `Sources/Localization/Resources/de.lproj/Localizable.strings`
- `Sources/Localization/Resources/en.lproj/Localizable.strings`
- `Sources/Localization/Resources/es.lproj/Localizable.strings`
- `Sources/Localization/Resources/fr.lproj/Localizable.strings`
- `Sources/Localization/Resources/ja.lproj/Localizable.strings`
- `Sources/Localization/Resources/ko.lproj/Localizable.strings`
- `Sources/Localization/Resources/zh-Hans.lproj/Localizable.strings`
- `Sources/Localization/Resources/zh-Hant.lproj/Localizable.strings`
- `Sources/PhotoLibraryCore/Preset/BuiltInLocalPreset.swift`
- `Sources/PhotoLibraryCore/Preset/PresetDisplayText.swift`
- `Sources/RawProcessingCore/Export/PhotoExporter.swift`
- `Sources/RawProcessingCore/Kernels/AdjustmentKernels.metal`
- `Sources/RawProcessingCore/Model/LocalAdjustment.swift`
- `Sources/RawProcessingCore/Pipeline/LocalAdjustmentRenderer.swift`
- `Sources/RawProcessingCore/Preview/CoreImagePreviewRenderer.swift`
- `Tests/LumaHarborAppTests/PresetDisplayLocalizationTests.swift`
- `Tests/PhotoLibraryCoreTests/SidecarMaskCombinationTests.swift`
- `Tests/RawProcessingCoreTests/LocalAdjustmentEffectsTests.swift`
- `Tests/RawProcessingCoreTests/LocalAdjustmentTests.swift`
- `docs/coordination/CURRENT.md`
- `docs/testing/reports/2026-12-07-local-color-and-params.md`

## 驗證

在 arm64、macOS 26.7.4、Xcode 27.2 執行。

| 命令 | 出碼 | 結果 |
| --- | ---: | --- |
| `swift test` | 0 | `PASS`。2,833 項，2,823 通過，10 跳過，0 失敗。 |
| `swift test --filter 'LocalAdjustmentEffectsTests\|LocalAdjustmentPatchTests\|LocalMaskCombinationTests\|SidecarMaskCombinationTests\|PresetDisplayLocalizationTests'` | 0 | `PASS`。26 項通過，0 跳過，0 失敗。 |
| `LUMAHARBOR_SCRATCH_PATH=.build/local-color-mac Scripts/build-app-bundle.sh release` | 0 | `PASS`。Mac Release。 |
| `xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Release -destination 'generic/platform=iOS' -derivedDataPath .build/local-color-ipad -jobs 4 CODE_SIGNING_ALLOWED=NO build` | 0 | `PASS`。iPad 未簽章 Release。 |
| `Scripts/verify-release-privacy.sh build/LumaHarbor.app` | 0 | `PASS`。Mac Release 隱私掃描。 |
| `Scripts/verify-release-privacy.sh .build/local-color-ipad/Build/Products/Release-iphoneos/LumaHarborPad.app` | 0 | `PASS`。iPad Release 隱私掃描。 |
| `codesign --verify --deep --strict build/LumaHarbor.app` | 0 | `PASS`。Mac ad-hoc 簽章。 |
| `plutil -lint Sources/Localization/Resources/*.lproj/Localizable.strings` | 0 | `PASS`。八種語言。 |
| `git diff --check`、`git diff --cached --check`、`git diff --check codex/mask-combination..HEAD` | 0 | `PASS`。暫存內容另通過私人絕對路徑掃描。 |

兩端 Release bundle 內均找到 `CoreImageKernels.metallib` 及 `localColorOverlay`。合成影像測試包含 sRGB 與 Display P3 工作空間、HDR 亮部、半透明色彩像素及漸層羽化。線性亮度容差為 0.002。等尺寸預覽與 8-bit TIFF 的最大允許通道差為 1。四個新滑桿各自與全域渲染結果對照。遮罩組合與舊 v5 載入一併通過。

- `SKIPPED` 10 項。6 項為選用效能或 ABBA 測試，3 項未配置 Lightroom XMP 素材庫，1 項需要設定 TIFF 輸出目錄。
- `FAIL` 歷史紀錄。實作前的重點測試出碼 1，確認新增欄位與渲染介面尚不存在。實作後首輪出碼 1，遮罩外浮點像素因半精度渲染出現約 0.00013 差異。斷言改用 0.0003 容差後重跑通過。
- `git ls-remote origin refs/heads/main` 出碼 128。環境無法解析遠端主機，使用指定的本機基底繼續。

測試與建置紀錄留在本機忽略路徑 `.build/local-color-evidence/`。

## 工作樹

產品提交後工作樹乾淨。協調提交只包含 `CURRENT.md` 與本報告。

## 風險與未驗項目

- `NOT RUN`。Mac 與實體 iPad 互動、VoiceOver、實拍 RAW 的 Lightroom 色彩比對，以及不同預覽尺寸的實拍視覺對照。自動對照使用等尺寸合成影像。
- 舊版 App 若重寫新版 v5 sidecar，可能省略它無法辨識的局部調整欄位。

## 下一步

以 Mac 與實體 iPad 的 S1 複驗色票與四個滑桿、預設切換、一次復原及重開後的保存結果。
