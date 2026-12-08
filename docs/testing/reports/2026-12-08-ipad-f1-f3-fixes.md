# iPad IPAD-F1 與 IPAD-F3 修正驗證

## 受驗版本

- 分支 `codex/ipad-f1-f3-fixes`
- 基準 `origin/main` 的本機參照 `0763105340550d880d7f6c6350d12a0453188c4c`。相較於 `CURRENT.md` 記載的產品基準 `5797883`，只有協作文件差異。
- 受驗產品提交 `e8b68631fc4cee36592a6d7af690eb99a478ff65`
- iPad Release 產物版本 0.1.1，build 5
- 狀態 `DONE_WITH_CONCERNS`，實體 iPad 複驗為 `NOT RUN`。

## IPAD-F1 繁中預設與位元深度

`zh-Hant` 的局部調整按鈕查詢 `Preset`，資源值直接回傳英文。八語字串測試的繁中白名單曾允許這個鍵與兩個位元深度鍵。逐鍵比對 `en`、`zh-Hant`、`zh-Hans` 各 903 個鍵後，修正三個繁中值等於英文、簡中已有翻譯的鍵，並統一單複數標籤。

**Claude 審查修正（`02c9e93`）**：「預設」已是 `Default` 的譯名，preset 不能共用。改用 Lightroom 繁中版的「預設集」，並把 zh-Hant 其餘 75 個沿用英文 Preset 的值一併改掉（例如「Preset 群組」改成「預設集群組」，「匯入開發預設」改成「匯入顯影預設集」）。八語字串測試改為檢查 `Preset`／`Presets` 為「預設集」、`Default` 為「預設」，且 zh-Hant 沒有任何值含 `Preset`。Claude 重跑完整 `swift test`：2,869 項，2,846 通過、23 跳過、0 失敗。

| 鍵 | 修正前 | 修正後 |
| --- | --- | --- |
| `Preset` | Preset | 預設集 |
| `Presets` | Preset | 預設集 |
| `8-bit` | 8-bit | 8 位元 |
| `16-bit` | 16-bit | 16 位元 |

八語檢查保留逐語言白名單，繁中同時比對英文顯示值與原始鍵。修正後再次掃描，繁中值等於英文顯示值或原始鍵，且簡中已翻譯的項目為零。另從 iPad Release 產物讀回以上四個繁中值，均與表列一致。

## IPAD-F3 幾何調整畫布

畫布原本只套用縮放倍率，沒有平移手勢與位移狀態。原有的零距離拖曳處理比較模式的垂直分隔線。幾何調整面板的拉直滑桿和啟用「編輯裁切」後的裁切手勢各有自己的輸入控制。

- 畫布記錄同一張照片的縮放與平移。照片和編輯疊圖一起變換，拖曳以固定畫布的座標計算。放大後位移限制在照片邊界，照片仍短於畫布的方向維持置中。縮回符合畫布或切換照片時，位移歸零。
- 畫布採用一般優先順序的 SwiftUI 手勢，裁切框、遮罩把手、筆刷和比較分隔線的手勢由子檢視優先處理。拉直滑桿位於 Inspector。畫布其餘區域可接收單指或 Pencil 拖曳，實際辨識與工具互動列入實機複驗。[Apple SwiftUI 手勢文件](https://developer.apple.com/documentation/swiftui/view/gesture%28_%3Aincluding%3A%29)
- 捏合時短暫顯示相對於符合畫布的倍率，例如 `2×`。
- 五項純函式測試涵蓋逐次拖曳、照片邊界與短軸置中、捏合優先與保持視窗中心、倍率上下限與符合畫布歸零，以及調整視窗大小後的第一次拖曳。既有文件切換測試也驗證位移隨文件重設。

## 變更檔案

- `Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorCanvasView.swift`
- `Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorView.swift`
- `Sources/AdjustmentUI/PadCanvasViewport.swift`
- `Sources/AdjustmentUI/PadEditorLayoutPolicy.swift`
- `Sources/Localization/Resources/zh-Hant.lproj/Localizable.strings`
- `Tests/AdjustmentUITests/PadCanvasViewportTests.swift`
- `Tests/AdjustmentUITests/PadEditorLayoutPolicyTests.swift`
- `Tests/LumaHarborAppTests/EightLanguageLocalizationGateTests.swift`

## 執行結果

| 指令或檢查 | 出碼 | 結果 |
| --- | --- | --- |
| 基準 `swift test` | 0 | `PASS`，2,863 項中 2,840 通過、23 跳過、0 失敗。 |
| 修正字串前，`swift test --filter EightLanguageLocalizationGateTests.testUntranslatedKeysOutsideTheAllowlistDoNotSilentlyMatchEnglish` | 1 | `FAIL`，1 項執行、0 跳過，因 `Preset`、`8-bit`、`16-bit` 產生 3 筆斷言失敗。 |
| 加入平移實作前，`swift test --filter PadCanvasViewportTests` | 1 | `FAIL`，編譯時找不到 `PadCanvasViewport`，執行 0 項測試。 |
| 受驗產品 `swift test` | 0 | `PASS`，2,869 項中 2,846 通過、23 跳過、0 失敗。 |
| `xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Release -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build` | 0 | `PASS`，未簽章 iPad Release。首次執行出碼 65，修正倍率格式化的型別歧義後重跑成功。 |
| `plutil -lint Sources/Localization/Resources/zh-Hant.lproj/Localizable.strings` | 0 | `PASS`，字串表格式正確。 |
| `Scripts/verify-release-privacy.sh "$PAD_RELEASE_APP"` | 0 | `PASS`，檢查上列建置產物。 |
| `git diff --check`、`git diff --cached --check` | 0 | `PASS`，變更與暫存差異檢查。 |

23 項 `SKIPPED` 與基準一致。6 項效能測試需選擇啟用，14 項 RAW 與 3 項 Lightroom XMP 測試需要本機未配置的私人素材。

工作內容以精確路徑加入暫存索引。預設 worktree 索引無法建立鎖檔，`git read-tree HEAD` 出碼 128，回報 `Operation not permitted`。因此以替代索引提交，預設索引仍反映基準，`git status` 可能顯示與提交方向相反的暫存差異。

## 實體 iPad 複驗

| Gate | 狀態 | 驗收方式 |
| --- | --- | --- |
| IPAD-F1 | `NOT RUN` | 繁中介面開啟 S2 的線性漸層，確認羽化下方的預設按鈕顯示「預設集」，並抽查預設集面板與匯入、備份等選單不再出現英文 Preset。 |
| IPAD-F3 | `NOT RUN` | 開啟 S1 並進入幾何調整。雙指放大，從中央用單指左右拖曳，再用 Pencil 重演。縮回符合畫布，確認照片回到置中。 |
| 工具互動 | `NOT RUN` | 放大後分別操作裁切框內部與角點、拉直滑桿、遮罩把手、筆刷和比較分隔線，確認每個控制維持原有拖曳行為。 |
