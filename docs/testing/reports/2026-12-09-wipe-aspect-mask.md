# Mac 與 iPad 分割滑動比較留白修正

## 受驗基準

- 受驗分支為 `codex/wipe-aspect-mask`，起始 HEAD、`origin/main` 與遠端 `main` 均為 `48b307cc0dbb3164d3fbed95b4424db56dc0e7e9`。開始時工作樹乾淨。該基準相較 `CURRENT.md` 記載的產品提交 `e8036d463c2def2b30b83ceba7f0e6584512a620`，只增加協作狀態與複查報告的變更。
- 受驗產品與測試提交為 `dbcfee45d0c699284f26d38ca91454e93f5ce6ac`。環境為 Apple Silicon、Swift 6.4.2、Xcode 27.2（`27B52`）。
- 原工作樹的 Git 索引禁止寫入。`git add` 出碼 `128`，建立 `index.lock` 時回報 `Operation not permitted`。產品與報告依指定路徑分開暫存及提交至工作區內的獨立 `codex/wipe-aspect-mask` 分支。兩筆提交以 `.build/wipe-evidence/wipe-aspect-mask.bundle` 交付。原工作樹的 HEAD 仍為起始提交，兩份產品原始碼、兩份測試與本報告皆保存在原工作樹。

## 根因與修正

兩張圖各自等比例適配完整比較區。原本只有上層原圖套用左側遮罩，底層編輯圖仍橫跨比較區。兩張圖長寬比不同時，原圖左側的透明留白會露出編輯圖。[PR #29 複查報告「既有疊圖限制」](2026-12-09-codex-review-pr29-device-recheck.md#程式碼審查)

Mac 和 iPad 都先將兩張影像各自等比例適配完整比較區，再套用互補遮罩。分隔線位置為 `x = W × p`。原圖由左側顯示至 `x`，編輯圖由 `x` 顯示至右側。每側的留白都顯示該平台原有的畫布背景。分隔線移動時只調整遮罩寬度，兩張影像的適配尺寸保持固定。[Mac `EditorView.swift`](../../../Sources/LumaHarborApp/Views/EditorView.swift) · [iPad `PadEditorCanvasView.swift`](../../../Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorCanvasView.swift)

iPad 的遮罩、2 pt 分隔線和 44 pt 觸控帶共用 `dividerX`，兩層仍一起套用外層的縮放和平移。Mac 的分隔線和把手沿用原本的位置計算。兩端沿用原本的拖曳公式與 `EditorSession.setWipePosition` 的 `0.02…0.98` 範圍。既有契約斷言皆保留。[編輯器工作流程規格 §6.1](../../superpowers/specs/2026-09-08-editor-workflow-ux-optimization.md#61-beforeafter-比較)

## 自動測試

Mac 的回歸測試以 `ImageRenderer` 渲染實際 `EditorView`，使用黑色正方形原圖與紅色寬幅／直幅編輯圖取樣。寬幅情境在分隔線比例 `0.25`、`0.5`、`0.75` 檢查左側留白及右側編輯圖。直幅情境另外確認右側留白顯示背景且左側保有原圖。iPad app 是獨立套件，根套件測試以原始碼契約檢查兩層遮罩的方向及互補寬度。既有 `testIPadVerticalWipeFitsBothImagesToTheFullViewport` 與 Mac 拖曳及比較契約均通過。[Mac 像素測試](../../../Tests/LumaHarborAppTests/WipeCompareRenderingTests.swift) · [iPad 契約測試](../../../Tests/LumaHarborAppTests/CropOverlayContractTests.swift)

兩輪以相同的最終回歸測試執行下列命令。修正前在起始提交的來源副本中只加入測試。Mac 在三個分隔線位置的左側留白都取到紅色，iPad 契約也偵測到編輯圖缺少右側遮罩。兩項測試共觸發 6 條斷言失敗。修正後兩項均通過。

```sh
swift test --filter 'WipeCompareRenderingTests|testIPadVerticalWipeMasksImagesOnOppositeSidesOfTheDivider'
swift test --filter 'WipeCompareRenderingTests|CropOverlayContractTests|EditorWorkflowUXContractTests|EditorSessionCompareModeTests'
swift test
```

| 驗證 | 狀態 | 出碼 | 總數 | 通過 | 跳過 | 失敗 |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| 新增回歸測試，修正前 | `FAIL` | 1 | 2 | 0 | 0 | 2 |
| 新增回歸測試，修正後 | `PASS` | 0 | 2 | 2 | 0 | 0 |
| 比較相關測試 | `PASS` | 0 | 54 | 54 | 0 | 0 |
| 完整 `swift test` | `PASS` | 0 | 2,889 | 2,866 | 23 | 0 |

完整測試取七個 XCTest 套件的頂層統計，分別為 792、203、625、55、530、298、386 項。跳過的 23 項包括 14 項私人 RAW 素材、3 項私人 Lightroom XMP 素材，以及 6 項需另行啟用的筆刷或效能驗收。

## Release 建置

| 命令 | 狀態 | 出碼 | 產物 |
| --- | --- | ---: | --- |
| `Scripts/build-app-bundle.sh release` | `PASS` | 0 | `build/LumaHarbor.app`，0.1.1（build 5） |
| `xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Release -destination 'generic/platform=iOS' -derivedDataPath .build/wipe-ipad-release CODE_SIGNING_ALLOWED=NO build` | `PASS` | 0 | 一份未簽章 `LumaHarborPad.app`，0.1.1（build 5） |

兩份 App 均通過 `Scripts/verify-release-privacy.sh`（出碼 `0`）。Mac App 的 `codesign --verify --deep --strict build/LumaHarbor.app` 出碼 `0`。產品差異的 `git diff --cached --check` 出碼 `0`。

## 實機驗證

Mac Release 人工操作與實體 iPad 安裝、啟動及操作均為 `NOT RUN`。由 Claude 從受驗產品提交使用長寬比明顯不同的影像複驗。在兩端拖曳分隔線，確認兩側留白只顯示背景，並在 iPad 放大、平移後再拖曳分隔線。
