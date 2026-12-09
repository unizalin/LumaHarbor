# PR #29 獨立審查與 iPad 實機複驗

日期 2026-12-09。審查者與工作樹負責人為 Codex。

## 受驗基準

- 分支 `codex/review-pr29-device-recheck`，起始 HEAD 與 `origin/main` 均為 `847f4a7c6220bedf1b6c64fa3e02d53282b3fbcd`。開始時工作樹乾淨。`git ls-remote origin refs/heads/main` 亦回傳相同 SHA，出碼 `0`。
- 以 `git diff e8036d4^1 e8036d4` 審查 PR #29。`e8036d463c2def2b30b83ceba7f0e6584512a620` 是受驗基準的祖先。兩個提交之間只變更 `docs/coordination/CURRENT.md`，因此從 `847f4a7` 建置與測試的產品程式碼和 PR #29 合併時相同。
- USB 實機為 11 吋 iPad Pro（第 3 代，`iPad13,4`），iPadOS `27.3`（`24C5058a`），直向畫面為 834 × 1194 pt。簽章建置使用 Xcode `27.2`（`27B52`）。裝置讀回 `org.lumaharbor.LumaHarborPad` 版本 `0.1.1`、build `5`，與建置產物相符。

## 程式碼審查

**未發現 PR #29 引入的產品缺陷。** 審查以比較模式共用縮放和平移的行為為準，並核對 iPad 與 Mac 的實作。[編輯器工作流程規格 §6.1](../../superpowers/specs/2026-09-08-editor-workflow-ux-optimization.md#61-beforeafter-比較)

- **影像與遮罩。** iPad 的原圖與編輯圖各自在同一個 `GeometryReader` 提供的寬高內置中 `scaledToFit`。原圖完成適配後再套用靠左遮罩。Mac 同樣將兩張影像各自適配到完整比較區，再遮罩原圖。兩端保留各張圖的長寬比，照片本身的旋轉或透視調整仍可在接縫看出，拖曳分隔線時影像的取景與比例保持固定。[iPad `PadEditorCanvasView.swift:172–188`](../../../Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorCanvasView.swift#L172-L188) · [iPad `canvasImage`](../../../Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorCanvasView.swift#L276-L279) · [Mac `EditorView.swift:420–442`](../../../Sources/LumaHarborApp/Views/EditorView.swift#L420-L442)
- **既有疊圖限制。** 底層編輯圖涵蓋整個比較區。兩圖長寬比差異大時，原圖的透明留白可能露出編輯圖。例如 800 × 600 pt 的比較區內，正方形原圖置中後左側留白 100 pt，這 100 pt 會露出底層的 4:3 編輯圖。合併前的 iPad 和現行 Mac 同樣把原圖疊在整張編輯圖上。這是由排版推得的限制，本次實機素材未出現此現象。[iPad `PadEditorCanvasView.swift:174–188`](../../../Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorCanvasView.swift#L174-L188) · [Mac `EditorView.swift:422–436`](../../../Sources/LumaHarborApp/Views/EditorView.swift#L422-L436)
- **分隔線與手勢。** 設內層比較區寬度為 `W`，`wipePosition` 為 `p`。原圖遮罩右緣與 2 pt 分隔線中心均在 `W × p`，44 pt 觸控帶也以該位置為中心。代入 `p = 0、0.5、1`，其位置依序為 `0、W/2、W`。App 的 `setWipePosition` 將實際拖曳限制在 `0.02…0.98`，因此兩個理論端點以讀碼檢查。拖曳以起始比例加上手勢的水平位移除以 `W` 計算。實機也從分隔線右側約 14 pt 處起拖，確認觸控帶可帶動分隔線。[iPad `PadEditorCanvasView.swift:183–218`](../../../Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorCanvasView.swift#L183-L218) · [共用 `EditorSession.swift:261–266`](../../../Sources/EditorCore/EditorSession.swift#L261-L266) · [`setWipePosition`](../../../Sources/EditorCore/EditorSession.swift#L1354-L1358)
- **視窗變化與畫布縮放。** 直向、橫向與 Split View 的排版都將畫布交給 `PadEditorCanvasView`，比較幾何以畫布當下的可用寬高計算。兩層影像、遮罩、分隔線與觸控帶共用外層 `scaleEffect` 和 `offset`，之後一起受畫布裁切。畫布縮放與平移已在直向實機驗證，橫向和 Split View 的實機操作為 `NOT RUN`，這兩種尺寸只有程式碼審查。[iPad `PadEditorView.swift:309–359`](../../../Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorView.swift#L309-L359) · [iPad `PadEditorCanvasView.swift:97–131`](../../../Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorCanvasView.swift#L97-L131)
- **契約測試的涵蓋範圍。** 對 PR 第一父提交及受驗提交的原始碼各自驗算新增測試的三條字串斷言，結果分別為 `false / false / false` 與 `true / true / true`。這能攔下原本把原圖框到分隔線寬度的寫法。記憶體內試改遮罩寬度為固定半寬，三條斷言仍全數成立。只將同一個 `.frame` 呼叫換行則會失敗。測試可防止舊寫法回流，遮罩位置、手勢和實際排版仍依賴行為驗證。[`CropOverlayContractTests.swift:87–108`](../../../Tests/LumaHarborAppTests/CropOverlayContractTests.swift#L87-L108)

## 自動測試

| 命令 | 狀態 | 出碼 | 總數 | 通過 | 跳過 | 失敗 |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| `swift test --filter CropOverlayContractTests` | `PASS` | 0 | 7 | 7 | 0 | 0 |
| `swift test` | `PASS` | 0 | 2,887 | 2,864 | 23 | 0 |

完整測試的總數取自七個 XCTest 測試套件的頂層統計，分別為 792、203、625、55、528、298、386 項。23 項 `SKIPPED` 包含 14 項未設定私人 RAW 素材、3 項未設定私人 Lightroom XMP 素材及 6 項需另行啟用的效能或筆刷驗收。新增的 IPAD-F4 契約測試在兩輪都通過。`git diff e8036d4^1 e8036d4 --check` 出碼 `0`。

## 實機安裝與啟動

| 命令或操作 | 狀態 | 出碼 | 觀察 |
| --- | --- | ---: | --- |
| `xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Release -destination 'generic/platform=iOS' -derivedDataPath "$PWD/.build/ipad-dd" DEVELOPMENT_TEAM="$TEAM" build` | `PASS` | 0 | `BUILD SUCCEEDED` |
| `codesign --verify --deep --strict <app>` | `PASS` | 0 | 嚴格驗證簽章成功 |
| `xcrun devicectl device info details --device <id> --json-output <local-json>` | `PASS` | 0 | 裝置回報 USB 有線連線、型號和 iPadOS 版本 |
| `xcrun devicectl device install app --device <id> <app>` | `PASS` | 0 | 覆蓋安裝成功 |
| `xcrun devicectl device info apps --device <id> --bundle-id org.lumaharbor.LumaHarborPad --json-output <local-json>` | `PASS` | 0 | 讀回 `0.1.1`、build `5` |
| XCUITest `launch` | `PASS` | 0 | `library-launch` 截圖顯示 `LumaHarbor` 圖庫與縮圖網格。證據 `out/codex-pr29-f4-open/`。 |

## IPAD-F4 分割滑動比較

**`PASS`（直向實機）。** 開啟 `A7C03452.ARW, App 複本`，依序點「比較」「分割滑動」「隱藏檢閱器」。讀取居中、左拖與右拖三張 PNG，分隔線約從 `x = 416 pt` 移到 `230 pt`，再移到 `619 pt`。三張圖中，原圖都從照片上緣延伸到底部，遮罩邊緣與白色分隔線重合。星空、木牆與地面維持同一取景，原圖左側上下都沒有露出編輯後影像。兩側各自仍可見的共同區域以截圖像素比較，原圖 95,700 像素與編輯圖 69,600 像素各在兩組前後比對中均有 0 個差異像素。證據 `out/codex-pr29-f4-open/`、`out/codex-pr29-f4-drag/`，兩輪 XCUITest 出碼均為 `0`。

**`PASS`（直向放大後）。** 將分隔線移回中央，送出 `pinch:1.7,1`，在分隔線外水平拖曳畫布，兩側星點與分隔線一起向右移動。再拖分隔線，只有分割位置移動，影像仍維持放大取景，遮罩邊緣持續貼齊分隔線。最後點「關閉」返回圖庫。證據 `out/codex-pr29-f4-zoom/`，XCUITest 出碼 `0`。

## IPAD-F2（4.9）批次匯出

**`PASS`（直向實機）。** 在圖庫點「選取」，選擇 `A7C01020.ARW, App 複本` 和 `Layout Split QA.ARW, App 複本`。畫面顯示「2 已選取」。點「批次操作」→「匯出…」→「選擇資料夾…」，保留預設 JPEG 品質 90%。檔案選擇器開在「我的 iPad」→「未命名檔案夾」，截圖顯示原有 `A7C01020.jpg` 與 `Layout Split QA.jpg` 共兩個項目。點「打開」後，匯出結果顯示「照片總數 2」「成功 2」「失敗 0」。證據 `out/codex-pr29-f2-picker/`、`out/codex-pr29-f2-exports/`，兩輪 XCUITest 出碼均為 `0`。

點結果頁的「完成」，保留兩張已選照片，重新經批次匯出開啟選擇器。同一資料夾顯示四個項目，兩個原檔仍在，新檔為 `A7C01020-1.jpg`（7.6 MB）和 `Layout Split QA-1.jpg`（1.3 MB）。關閉選擇器，依序點「取消」「取消選取」，截圖確認回到一般圖庫。證據 `out/codex-pr29-f2-confirm/`，XCUITest 出碼 `0`。

首輪截圖拍到選擇器和結果，中間的進度畫面很短。為捕捉進度，在同一目的地建立空的 `Qa` 子資料夾，對同兩張照片再次匯出。PNG 依序顯示「正在匯出」`0 / 2`、`1 / 2`，接著是「照片總數 2」「成功 2」「失敗 0」。`Qa` 保留兩個補拍用 JPEG。補拍後首次連回測試工具時，XCTest runner 回報 `LaunchServicesDataMismatch`，出碼 `65`。重試出碼 `0`。關閉選擇器、取消匯出與取消選取後，最終 PNG 確認 App 停在一般圖庫。證據 `out/codex-pr29-f2-progress/`、`out/codex-pr29-f2-picker-state/`、`out/codex-pr29-final-library/`。

## 與 Claude 結果對照

IPAD-F4 與 IPAD-F2（4.9）的實機判定都與 Claude 一致。這次在 `847f4a7` 另確認了分割滑動在放大平移後仍可操作，以及目的資料夾已有同名檔案時會保留原檔並產生兩個新檔。[Claude 的 IPAD-F4 紀錄](../../coordination/CURRENT.md) · [Claude 的 IPAD-F2 紀錄](2026-12-09-ipad-device-recheck.md)

`DONE_WITH_CONCERNS`。指定的兩項直向實機重驗均通過。橫向與 Split View 的實機操作為 `NOT RUN`。

**進度顯示 `PASS`。** 首輪拍到檔案選擇器正在關閉及後續結果。為捕捉中間狀態，以相同兩張照片和匯出選項重跑到本次建立的暫存子資料夾。PNG 依序顯示「正在匯出 0 / 2」「正在匯出 1 / 2」，隨後再次顯示「照片總數 2」「成功 2」「失敗 0」。證據 `out/codex-pr29-f2-progress-prep/`、`out/codex-pr29-f2-progress-folder/`、`out/codex-pr29-f2-progress/`，三輪 XCUITest 出碼均為 `0`。

## 與 Claude 紀錄比對

本次獨立量測的 F4 直向結果、4.9 批次匯出結果與完整測試總數皆和 Claude 的紀錄一致。本次另外取得放大後拖曳、進度 `1 / 2` 及同名匯出自動加尾碼的證據。[協作狀態](../../coordination/CURRENT.md) · [前次 iPad 複驗](2026-12-09-ipad-device-recheck.md)
