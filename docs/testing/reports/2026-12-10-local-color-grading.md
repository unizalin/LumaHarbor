# T4a 局部雙色漸層與分離色調驗證

## 狀態

本機實作完成。Mac 與 iPad 共用局部調整面板。人工視覺檢查為 `NOT RUN`，兩次獨立審查待進行。

## Git 狀態

- 寫入者及任務工作樹擁有者為 Codex。分支 `codex/local-color-grading` 追蹤 `origin/main`，基底為 `f8b77092efdd1f682b43bff94bb05adcbbec0740`。
- 受驗產品 HEAD 為 `99f010bf8c7e8ebe2e9f56bc175bdbb2e5c58a41`，領先基底 3 筆、落後 0 筆。本報告與 `CURRENT.md` 另做協作提交。提交均留在本機。
- `git ls-remote origin refs/heads/main` 出碼 128。環境無法解析 GitHub 主機，使用本機與任務指定一致的基底。

## 變更

- **局部分離色調。** 陰影、亮部各有色相及飽和度，另有平衡。資料沿用 `SplitToning` 的五欄模型，渲染映射到現行全域 `ColorGradingAdjustments` 的對應色帶。使用全域預設混合值 50。局部遮罩滿權重時，與相同陰影、亮部及平衡的全域色彩分級一致。部分覆蓋依現有遮罩與不透明度混合。
- **線性雙色漸層。** `LocalAdjustmentPatch.gradientColors` 可分別設定起點與終點色票。插值取用基底線性遮罩的方向、範圍及羽化，反轉時對調兩端。任一端可留白，該端回到未套用雙色色票的像素。雙色覆蓋從全畫面開始，後續遮罩元件依既有順序限制或加回覆蓋。曝光等其他局部參數仍依各自原有的遮罩權重套用。
- **共用面板。** 線性基底顯示「漸層顏色」及兩個可個別清除的色票。局部調整可展開分離色調控制，繁中沿用既有「分割色調」字串。滑桿經既有連續預覽及單次提交路徑。補齊八語各三個漸層字串。
- **保存與分享。** 可選欄位隨 `PhotoAdjustments.localAdjustments` 寫入編輯文件和原生 v5 JSON sidecar。舊 v5 省略時解碼為 `nil`，零飽和度的兩組參數皆為無效果。Mac 的複製、貼上和同步，以及 iPad 的複製資料，沿用整組局部調整傳遞。現有 XMP 入口處理全域預設集欄位，局部遮罩的既有可攜路徑是 v5 JSON sidecar。

| 提交 | 內容 |
| --- | --- |
| `0c706f5` | 局部色彩資料、渲染、像素與持久化測試 |
| `4b40f48` | Mac／iPad 共用面板與八語字串 |
| `99f010b` | 局部分離色調對齊目前全域色彩分級 |

變更檔案

- `Sources/AdjustmentUI/LocalAdjustmentsPanel.swift`
- `Sources/Localization/Resources/{de,en,es,fr,ja,ko,zh-Hans,zh-Hant}.lproj/Localizable.strings`
- `Sources/RawProcessingCore/Kernels/AdjustmentKernels.metal`
- `Sources/RawProcessingCore/Model/LocalAdjustment.swift`
- `Sources/RawProcessingCore/Pipeline/LocalAdjustmentRenderer.swift`
- `Tests/AdjustmentUITests/PadAdjustmentClipboardTests.swift`
- `Tests/LumaHarborAppTests/AdjustmentClipboardWorkflowTests.swift`
- `Tests/PhotoLibraryCoreTests/PhotoDocumentStoreTests.swift`
- `Tests/PhotoLibraryCoreTests/SidecarMaskCombinationTests.swift`
- `Tests/RawProcessingCoreTests/LocalAdjustmentEffectsTests.swift`
- `docs/coordination/CURRENT.md`
- `docs/testing/reports/2026-12-10-local-color-grading.md`

## 驗證

在 arm64、macOS 26.7.4、Xcode 27.2 執行。預覽與 8-bit TIFF 匯出對照使用等尺寸合成 S1 影像，逐通道允許差 1，兩種效果各有一項獨立測試。其他像素測試涵蓋滿遮罩與全域分級的對照、遮罩與不透明度、雙色端點和中點、反轉、扣除遮罩、亮度與 alpha。中性回歸以完整浮點 RGBA 位元組比對既有曝光和色票的輸出，也驗證只設中性新欄位時仍直接回傳原影像。所有既有原始碼文字斷言照原樣執行。

| 命令 | 狀態 | 出碼 | 總數 | 通過 | 跳過 | 失敗 |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| `swift test`（Release 建置完成後重跑） | `PASS` | 0 | 2,954 | 2,930 | 24 | 0 |
| `swift test`（與 Release 併行的第一輪） | `FAIL` | 1 | 2,954 | 2,929 | 24 | 1 |
| `swift test --filter 'LocalAdjustmentEffectsTests\|SidecarMaskCombinationTests\|AdjustmentClipboardWorkflowTests\|PadAdjustmentClipboardTests\|testReopeningLoadsTheSavedAdjustments'` | `PASS` | 0 | 35 | 35 | 0 | 0 |
| `swift test --filter 'InspectorCrossPlatformHierarchyContractTests\|EightLanguageLocalizationGateTests\|LocalizationKeyParityContractTests\|LinearGradientOverlayContractTests\|AdvancedMaskPanelContractTests'` | `PASS` | 0 | 49 | 49 | 0 | 0 |
| `swift test --filter LocalAdjustmentEffectsTests`（對齊全域色彩分級後） | `PASS` | 0 | 12 | 12 | 0 | 0 |

24 項 `SKIPPED` 為 6 項選用效能與 ABBA 測試、3 項私人 RAW 解碼測試、3 項 Lightroom XMP 素材測試，以及 12 項需要實拍 RAW 的整合測試。新增的合成像素與保存測試全數執行。

第一輪完整測試中，`MultiSourceBoundedScanTests.testSelectedSourcePriorityIsHonoredThroughScanLibraries` 的兩個來源啟動順序斷言失敗。該測試建立選取來源的非同步任務後直接釋放掃描槽，沒有等候選取來源已登記。先前已在併行建置期間記錄相同失敗。T4a 的差異未涉及掃描測試或排程程式，建置完成後的完整重跑包含該案例並通過。[前案紀錄](2026-12-03-ipad-snapshot-persistence.md)

實作前的 focused `swift test` 出碼 1，編譯時找不到新模型 `LinearGradientColors`。接上欄位後，測試修正了以絕對藍通道增量代表偏藍的斷言，並使用組合遮罩驗證 50% 不透明度。以現行全域色彩分級為對照的單項 focused 測試在改接渲染前出碼 1，9 組色彩通道超過容差。改接後 12 項局部效果測試全數通過。

| 命令 | 狀態 | 出碼 |
| --- | --- | ---: |
| `LUMAHARBOR_SCRATCH_PATH=.build/t4a-mac-release Scripts/build-app-bundle.sh release` | `PASS` | 0 |
| `xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Release -destination 'generic/platform=iOS' -derivedDataPath .build/t4a-ipad-release -jobs 4 CODE_SIGNING_ALLOWED=NO build` | `PASS` | 0 |
| `Scripts/verify-release-privacy.sh build/LumaHarbor.app` | `PASS` | 0 |
| `Scripts/verify-release-privacy.sh .build/t4a-ipad-release/Build/Products/Release-iphoneos/LumaHarborPad.app` | `PASS` | 0 |
| `codesign --verify --deep --strict build/LumaHarbor.app` | `PASS` | 0 |
| `plutil -lint Sources/Localization/Resources/*.lproj/Localizable.strings` | `PASS` | 0 |
| `git diff --check`、`git diff --check f8b7709..HEAD` | `PASS` | 0 |

兩端 Release bundle 都讀回 0.1.1（build 5），內含具 `localGradientColors` 與 `localColorOverlay` 的 `CoreImageKernels.metallib`。以 `git diff --no-color f8b7709..HEAD` 和 `git log -p --no-color --format= f8b7709..HEAD` 檢查新增行，私人絕對路徑、私鑰標頭與簽章設定命中皆為 0。原始執行紀錄保存在忽略路徑 `.build/t4a-evidence/`。

## 工作樹

- 追蹤檔內容經 `git diff --exit-code HEAD --` 驗證與提交一致。替代索引的 `git status` 乾淨。
- 沙箱拒絕建立預設 Git `index.lock`，`git add` 出碼 128。使用 `.build/t4a-evidence/git-index` 依精確路徑暫存及提交。預設索引停留在基底，一般 `git status` 可能同時顯示反向暫存差異和工作檔差異。

## 風險與未驗項目

- `NOT RUN`。Mac／iPad 手動視覺檢查、VoiceOver、實拍 RAW 的視覺與不同解碼尺寸對照，以及雙端安裝與啟動。iPad 產物為未簽章 Release。
- 雙色功能適用於線性基底。放射狀的中心和邊緣還需定義第二色的覆蓋區與外緣羽化，本輪保留線性範圍。局部分離色調可套用放射狀遮罩。
- Adobe XMP 的局部遮罩與色彩互通維持待辦。用舊版 App 重寫新版 v5 sidecar 時，舊版可能略過這兩個選用欄位。

## 下一步

由 Claude 與獨立 Codex 唯讀審查 `f8b7709..99f010b` 的局部遮罩混合、持久化及兩種像素對照，再依既有權限分工處理 PR。

## 審查修正

獨立唯讀 Codex 審查（基於 `8e3a6c7`）回報 1 個 blocker、3 個 should-fix、2 個 nit。Codex 在額度用完前完成第 1 項；Claude 接手其餘項目，分支改為 `claude/local-color-grading`。

| 項目 | 處理 | 提交 |
| --- | --- | --- |
| Blocker：色彩分級模糊半徑固定 15 px，縮小預覽與全尺寸匯出的過渡不同 | 局部與全域色彩分級的模糊半徑都乘上解碼 `scaleFactor`。新增 1024 px 與 256 px 兩種尺寸的對應取樣測試。全域色彩分級在預覽（`scaleFactor < 1`）的輸出因此改變，匯出不變。 | `6d538c6`、`b5f80b1` |
| Should-fix：雙色漸層的覆蓋與同遮罩其他參數不同 | **不修，設計取捨。** 雙色漸層的線性漸層只決定兩色的內插位置，整張畫面都會套色；其他元件（亮度範圍、減去、交集）才限制覆蓋。改成與曝光相同的覆蓋，終點端的權重會變 0，終點色就永遠不會出現。「加入」元件對雙色漸層沒有作用。 | — |
| Should-fix：單一元件 50% 不透明度只混合約 25% | **不修，既有行為。** `origin/main` 的局部調整在單一遮罩時已同時縮放遮罩 RGB 與 alpha，所有局部參數都一樣。新效果沿用以保持一致。修正會改變既有編輯的外觀，需另案決定。 | — |
| Should-fix：局部分離色調提高半透明像素的 alpha | 局部效果套用後以 `localRestoreAlpha` 核心恢復來源 alpha。新增半透明測試：未修正時 alpha 0.83，修正後 0.50。 | `b5f80b1` |
| Nit：VoiceOver 只念「色相」 | `AdjustmentSliderRow` 新增 `accessibilityName`，局部分離色調的滑桿念出區段名稱，例如「陰影 色相」。沿用既有字串，八種語系不需新增翻譯。 | `5d65c18` |
| Nit：缺少只設起點色的同步與還原測試 | 新增測試：同步後目標的終點色為 `nil`，還原後取回目標原本的色票。 | `5d65c18` |

Claude 在 `5d65c18` 執行完整 `swift test`：出碼 0，2,957 項，2,933 通過、24 跳過、0 失敗。

### 修正後的獨立審查

Codex 額度用完，修正部分（`8e3a6c7..349661e`）改由使用者交給 Muse 做唯讀審查：無 blocker。四項修正正確，兩項「不修」的決定合理。處理如下：

- Should-fix：跨尺寸測試依賴 `blending` 預設值。測試改為明確設定 `blending: 50`，並斷言局部路徑使用的預設值為 50。修正前此測試有 16 處通道超出容差（Codex 紀錄）。
- Should-fix：VoiceOver 名稱沒有測試。`NOT RUN`：專案沒有 SwiftUI 檢視檢查工具，也不新增比對原始碼字串的測試。
- Nit：在 `localRestoreAlpha` 加註呼叫端的 alpha 前提。
- Nit：單一遮罩不透明度平方的問題，需要全域一起處理，另案決定。
