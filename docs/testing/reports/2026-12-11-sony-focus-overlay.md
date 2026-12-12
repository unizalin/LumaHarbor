# Sony 對焦點疊加顯示與驗收計畫（W2-4，F2／F3，D-019）

- 日期：2026-12-11
- 分支：`gemini/w2-focus-overlay`，基準 `origin/main` `d2261cd`
- 寫入者：Gemini（預先失敗測試由 Claude 建立）
- 設計與前作參考：
  - [對焦點調查](../../reference/2026-12-11-focus-point-survey.md)（第 4–6 節）
  - [F1 讀取器報告](2026-12-11-sony-focus-reader.md)
  - [D-019](../../coordination/DECISIONS.md#d-019--clean-room-reading-of-public-sony-makernote-tags-complies-with-d-017)
- 範圍：
  - **納入（F2）**：方向 1–8 換算、四角投影與多邊形裁切（裁切、90° 旋轉、翻轉、拉直、透視）；Mac 與 iPad 放大檢視的對焦點疊加層與顯示開關；`.scaleEffect` 線寬補償；以預覽解析度放大至對焦點；無 `FocusFrameSize` 機身的固定小框加中心點；8 語系在地化與 VoiceOver 標籤。
  - **不納入**：真正 1:1 原生像素放大（另案 Z1）；2-up／多張比較格（隨 #10 挑片流程）；非 Sony 機身與加密子表；修改 `CropOverlayView`／`PadCropOverlayView`；修改 `EditorSession.swift`（既有 `focusLocation`、`photo?.metadata.orientation` 與 `displayedAdjustments.geometry` 已足敷使用）；修改 sidecar／XMP／SQLite 索引 schema；修改 `CURRENT.md`。

## 變更

### 核心座標投影（`RawProcessingCore`）

- `Sources/RawProcessingCore/Model/BrushCoordinateMapping.swift`
  - 新增 `projectSourceToNormalizedDisplay(_:)`：以既有的 `sourceToDisplayMatrix`（已含 PR #72 G1 的像素比例拉直與旋轉後透視修正）把正規化來源點投影到正規化顯示座標，不因落在 `[0, 1]²` 外而拋錯，僅拒絕非有限值或投影分母 `w <= 1e-12`（位於投影地平線或後方）。

### 兩端共用幾何、策略與疊加視圖（`AdjustmentUI`）

- 新增 `Sources/AdjustmentUI/FocusPointOverlayGeometry.swift`
  - `layout(for:orientation:geometry:imageFrame:)`：
    - EXIF 方向 1–8 透過 `SonyFocusLocation.orientedNormalizedPoint(_:orientation:)` 換算；缺漏或非法方向（`nil`、`0`、`9` 等）比照解碼器退回方向 1。
    - 方向 5–8 對調寬高建立已轉正 `uprightSourceSize`，交由 `BrushCoordinateMapping` 投影中心點與四個角點（順序：左上、右上、右下、左下；角點先限制在 `[0, 1]²`）。
    - 中心點落在顯示範圍 `[0, 1]²` 外、或 `imageFrame` 為空／非有限時回傳 `nil`（隱藏疊加層）。
    - 有 `FocusFrameSize` 時以 Sutherland-Hodgman（`clipToUnitSquare(_:)`，與多邊形繞向無關，適用鏡像與翻轉）裁切四邊形；無 `FocusFrameSize`（例如 ILCE-6400）或裁切後退化時退回 `.fixedMarker`。
  - `isCenterVisible(for:orientation:geometry:)`：判斷目前裁切與幾何下對焦中心是否可見，供「放大至對焦點」按鈕停用條件使用。
  - `Region`（9 區 3×3 分割）與 `accessibilityLabel(for:)`：產生在地化 VoiceOver 標籤（「對焦點，＜區域＞」）。
- 新增 `Sources/AdjustmentUI/FocusPointOverlayPolicy.swift`
  - `storageKey = "editorShowFocusPoint"`：純 App 偏好（預設關閉，不寫入 sidecar／XMP）。
  - `isToggleAvailable(focusLocation:)`、`toggleHelp(focusLocation:)`：無資料時停用開關並提供「此照片沒有對焦點資料」說明。
  - `shouldDraw(isEnabled:hasLocation:toolMode:compareMode:isShowingOriginal:)`：僅在單張檢視、`.adjust` 工具、未顯示原圖、開啟開關且有對焦資料時繪製；任何編輯工具接管畫布或進入並排／分割比較時自動隱藏。
  - `canZoomToFocusPoint(...)`：驗證是否可執行放大至對焦點（包含對焦中心未被裁切排除）。
  - `compensated(_:viewportScale:)`：依 `.scaleEffect` 倍率補償線寬與固定標記尺寸，非法倍率（`0`、負數、`NaN`、`∞`）退回原值。
  - `centeringOffset(for:scale:canvasSize:)`、`padZoomScale(current:)`：計算預覽解析度放大置中位移與 iPad 目標倍率（至少 3×，不縮小、不超過 `PadCanvasViewport.maximumScale`）。
- 新增 `Sources/AdjustmentUI/FocusPointOverlayView.swift`
  - 高對比無填色外框（2 pt 白線加 4 pt 黑底外描邊，皆經 `compensated(_:viewportScale:)` 補償）。
  - `.fixedMarker` 繪製 28 pt 固定小框加 4 pt 白點（6 pt 黑外圈），同樣補償倍率並以 `imageFrame` 遮罩避免超出照片邊界。
  - `.allowsHitTesting(false)` 不攔截任何畫布手勢；提供 `.accessibilityElement(children: .ignore)`、在地化 VoiceOver 標籤與 `focus-point-overlay` 識別碼。
- 修改 `Sources/AdjustmentUI/PadCanvasViewport.swift`
  - 公開 `maximumScale`（`5`），新增 `centered(on:scale:fittedContentSize:viewportSize:)` 並與 `applying(...)` 共用邊界夾限邏輯。

### Mac 接線（`LumaHarborApp`）

- 修改 `Sources/LumaHarborApp/Models/CanvasViewportState.swift`
  - 新增 `center(on:scale:imageSize:viewportSize:)` 與 `focusZoomScale(current:fitScale:)`（3× fit，不縮小，夾限至 `maximumScale`）；將 `fitScale` 調整為 internal 供 `EditorView` 共用。
- 修改 `Sources/LumaHarborApp/ViewModels/LibraryViewModel.swift`
  - 新增純 UI 觸發計數 `focusZoomRequestCount` 與 `requestZoomToFocusPoint()`，讓選單指令能觸發 `EditorView` 放大至對焦點，不污染 `EditorSession`。
- 修改 `Sources/LumaHarborApp/LumaHarborCommands.swift`
  - 「檢視」選單新增「顯示對焦點」（`⌥⌘F`）與「放大至對焦點」，依 `FocusPointOverlayPolicy` 停用。
- 修改 `Sources/LumaHarborApp/Views/EditorView.swift`
  - 單張檢視 `ZStack` 掛上 `FocusPointOverlayView`，傳入 `model.editor.displayedAdjustments.geometry`、`model.editor.photo?.metadata.orientation` 與 `viewport.scale`。
  - 工具列新增「顯示對焦點」開關按鈕與「放大至對焦點」按鈕，含無資料提示；視窗尺寸變化時同步更新 `viewportSize`。

### iPad 接線（`Apps/LumaHarborPad.swiftpm`）

- 修改 `Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorCanvasView.swift`
  - 單張檢視 `canvasImageWithOverlays` 掛上 `FocusPointOverlayView`，傳入 `editor.displayedAdjustments.geometry`、`editor.photo?.metadata.orientation` 與即時 `visibleViewport.scale`（捏合縮放途中線寬亦維持恆定）。
  - 監聽 `focusZoomTrigger`，以實際畫布 `viewportSize` 與 `imageFrame` 呼叫 `PadCanvasViewport.centered(...)` 放大至對焦點。
- 修改 `Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorToolbar.swift`
  - 比較模式選單新增「顯示對焦點」開關、無資料時的提示文字（「此照片沒有對焦點資料」）與「放大至對焦點」按鈕。
- 修改 `Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorView.swift`
  - 維護 `@State focusZoomTrigger`，串接工具列按鈕與兩套版面（`.trailingDock`／`.bottomDrawer`）的 `PadEditorCanvasView`。

### 8 語系在地化（`Localization`）

- 8 個 `Sources/Localization/Resources/<lang>.lproj/Localizable.strings`（`en`、`zh-Hant`、`zh-Hans`、`ja`、`ko`、`de`、`fr`、`es`）檔尾各新增 10 組鍵值：
  - `"Show Focus Point"`
  - `"Show or hide the camera's chosen focus point"`
  - `"This photo has no focus point data"`
  - `"Zoom to Focus Point"`
  - `"Zoom to the camera's chosen focus point"`
  - `"Focus Point, %@"`
  - `"Top"`、`"Left"`、`"Right"`、`"Bottom"`（與既有 `"Top Left"`、`"Top Right"`、`"Center"`、`"Bottom Left"`、`"Bottom Right"` 組成完整 9 區描述）
- 用語一律採用「對焦點」（不稱「合焦」），放大說明不標示 100%。非英文語系（除 `zh-Hant` 外之 `zh-Hans`、`ja`、`ko`、`de`、`fr`、`es`）為機器輔助翻譯，尚未經母語人工審校。

## 測試清單

既有由 Claude 預先建立的 3 份測試檔全部保留原始斷言未修改（測試本身無誤），並於幾何與策略檔各補測邊界案例：

| 測試檔 | 項目數 | 涵蓋範圍 |
| --- | --- | --- |
| `Tests/AdjustmentUITests/FocusPointOverlayGeometryTests.swift` | 25（原 21＋補測 4） | EXIF 方向 1–8、無效／缺漏方向退回方向 1、90° 方向對調框寬高、裁切平移、中心超出裁切隱藏、跨邊裁切為多邊形、90° 旋轉、旋轉後裁切、EXIF 方向與使用者旋轉複合、水平翻轉、拉直與 `BrushCoordinateMapping` 一致與傾角順序、無 `FocusFrameSize` 固定標記與裁切隱藏、空 `imageFrame` 隱藏、Sutherland-Hodgman 單邊／雙邊／全外裁切、9 區 3×3 分割與在地化唯一性；補測：VoiceOver 標籤含區域描述、直拍方向 6＋拉直 10° 使用直向 `4000×6000` 尺寸、透視四角獨立投影成梯形、貼近感光元件邊緣之框限制在影像內 |
| `Tests/AdjustmentUITests/FocusPointOverlayPolicyTests.swift` | 10（原 9＋補測 1） | 無資料時開關停用與提示字串、單張 `.adjust` 且非原圖時繪製、所有編輯工具接管畫布時隱藏、`UserDefaults` 預設關閉與持久化鍵值、線寬補償（含 0 與 `NaN` 防護）、畫布置中位移、iPad 置中與邊緣夾限、iPad 放大倍率不縮小且夾限至 5×；補測：`canZoomToFocusPoint` 在缺資料、非 `.adjust`、非單張、看原圖、對焦點被裁切出界時皆回傳 `false` |
| `Tests/LumaHarborAppTests/CanvasViewportFocusZoomTests.swift` | 3 | Mac 畫布置中位移、邊緣夾限、`focusZoomScale`（3× fit、不縮小、上限夾限） |
| 既有回歸測試（未改動） | — | `EightLanguageLocalizationGateTests`（11）、`LocalizationKeyParityContractTests`（9）、`PadEditorCompositionContractTests`（4）、`EditorWorkflowUXContractTests`（36）、`BrushCoordinateMappingTests`＋`BrushCoordinateMappingRealExtentTests`（17） |

## Clean-room 自我檢查（D-019）

| 規則 | 結果 |
| --- | --- |
| 只使用公開標籤編號與資料格式，透過 F1 `SonyFocusLocation` 取得正規化資料 | 符合 |
| 不反組譯任何軟體，不閱讀或複製 ExifTool 原始碼、對照表與文件文字 | 符合 |
| 不解密任何 Sony 加密子表，不解讀 `FocusFrameSize` 旗標位元組 | 符合 |
| 介面文字僅使用「對焦點」，不暗示已合焦 | 符合 |
| 疊加狀態只存於 App 偏好，不寫入 sidecar、XMP、SQLite 或匯出影像 | 符合 |

## F3 驗收計畫

由 Claude／實機驗證階段執行並回填結果：

1. **自動化全套與建置閘門**
   - 完整 `swift test`（確認所有 3,100+ 測試無回歸，包含 8 語系覆蓋與鍵值對等）。
   - Mac Release 建置（`Scripts/build-app-bundle.sh release`）、`codesign --verify --deep --strict`、`Scripts/verify-release-privacy.sh`。
   - iPad Release 建置（`xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Release -destination 'generic/platform=iOS' build`）、簽章與隱私掃描。
2. **EXIF 方向偏離中心實拍目視（Mac＋實體 iPad）**
   - 方向 1（橫拍）、方向 3（倒置，若有樣本或合成驗證）、方向 6（右轉直拍，偏離中心以確認 x 軸無左右顛倒）、方向 8（左轉直拍，例如眼部對焦人像）。
   - 確認對焦框精準落在實際對焦主體上，不偏移。
3. **機身差異對照**
   - ILCE-7CM2（具 `FocusFrameSize`）：顯示依比例投影之對焦框，切換大小框樣本時框尺寸隨之變化；`FocusFrameSize` 全零樣本退回固定小框加中心點。
   - ILCE-6400（無 `FocusFrameSize`）：顯示固定小框加中心點。
   - 非 Sony RAW、JPEG、全零 `FocusLocation` 樣本：開關變灰不可切，並顯示「此照片沒有對焦點資料」。
4. **幾何操作與裁切聯動**
   - 套用裁切（對焦點在裁切內、對焦框跨裁切邊、對焦中心在裁切外）：框跟隨移動、跨邊正確裁切為多邊形、中心出界時整組隱藏且「放大至對焦點」停用。
   - 進入裁切工具（`.crop`）與其他畫布工具（筆刷、漸層、白平衡滴管、修復）：疊加層隱藏；退出回 `.adjust` 後依原偏好恢復顯示。
   - 90°／180°／270° 旋轉、水平／垂直翻轉、拉直（非零角度）與透視：框隨影像同步旋轉、傾斜與變形，與主體對齊。
   - 並排比較、分割比較與按住檢視原圖：疊加層隱藏。
5. **縮放、線寬補償與放大至對焦點**
   - Mac：檢視選單「顯示對焦點」（`⌥⌘F`）、工具列開關與「放大至對焦點」按鈕；在 Fit 與高倍率（例如 400%）間切換，確認對焦框線寬維持約 2 pt、不會隨放大變粗；點擊「放大至對焦點」後以預覽解析度放大並將對焦點置中（貼邊時夾限在照片邊界內）。
   - 實體 iPad：比較模式選單開關與「放大至對焦點」；捏合縮放至 5× 過程中線寬保持恆定；橫直向旋轉與 Split View 切換後對焦框位置仍對齊。
6. **APS-C 裁切與其他長寬比樣本（調查第 2.3／3 節待驗證）**
   - 若取得 APS-C 裁切、16:9 或 1:1 實拍 ARW，核對 `FocusLocation` 寬高與 `PixelWidth`／`PixelHeight` 的比例換算是否落在正確位置。
7. **無障礙與匯出隔離**
   - VoiceOver 檢視對焦點疊加層可朗讀「對焦點，＜區域＞」。
   - 匯出 JPEG／TIFF 與檢查 sidecar／XMP：確認不含對焦框像素，亦無任何對焦疊加設定寫入檔案。

## 驗證結果與實拍比對（待 Claude 填入）

| 項目 | 命令／方式 | 結果 | 備註 |
| --- | --- | --- | --- |
| 焦點幾何與策略測試 | `swift test --filter FocusPoint` | `NOT RUN` | 待 Claude 複核填入 |
| Mac 畫布焦點放大測試 | `swift test --filter CanvasViewportFocusZoom` | `NOT RUN` | 待 Claude 複核填入 |
| 8 語系與契約測試 | `swift test --filter Localization` 等 | `NOT RUN` | 待 Claude 複核填入 |
| 完整測試 | `swift test` | `NOT RUN` | 待 Claude 填入 |
| Mac Release 建置／簽章／隱私 | `Scripts/build-app-bundle.sh release` 等 | `NOT RUN` | 待 Claude 填入 |
| iPad Release 建置／簽章／隱私 | `xcodebuild ... -configuration Release` 等 | `NOT RUN` | 待 Claude 填入 |
| F3 實拍比對（方向 1／6／8、機身、幾何、APS-C） | Mac 與實體 iPad 目視 | `NOT RUN` | 待 Claude／實機驗收填入 |
| VoiceOver 與匯出隔離檢查 | Mac 與實體 iPad | `NOT RUN` | 待 Claude／實機驗收填入 |

## Claude 驗證（2026-12-12）

撰寫者為 agy（`gemini-4-neon-high`，`--mode accept-edits`，僅放行唯讀指令與 `swift build`／`swift test`）。以下由 Claude 在同一工作樹執行：

| 指令 | 結果 | 出碼 |
| --- | --- | --- |
| `swift test`（完整） | `PASS`：3,122 項，3,097 通過、25 跳過、0 失敗 | 0 |
| `xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Release -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build` | `PASS` | 0 |
| `Scripts/verify-release-privacy.sh`（iPad 產物） | `PASS` | 0 |
| `Scripts/build-app-bundle.sh release` | `PASS` | 0 |
| `codesign --verify --deep --strict`（Mac 產物） | `PASS` | 0 |
| `Scripts/verify-release-privacy.sh`（Mac 產物） | `PASS` | 0 |

上方各處標為 `NOT RUN` 的完整測試與 Release 建置，以本節為準。實機目視仍為 `NOT RUN`。

## Muse 審查（2026-12-12）

審查結論為 No blocker；以下為各審查意見的處理方式：

| 編號 | 狀態 | 處理方式 |
| --- | --- | --- |
| SF1 | 已修正 | `Sources/AdjustmentUI/FocusPointOverlayGeometry.swift` 的 `layout(...)` 移除投影前將框角點 clamp 至 `[0, 1]²` 的步驟，改由 `BrushCoordinateMapping.projectSourceToNormalizedDisplay(_:)` 直接投影四個角點後再交由 `clipToUnitSquare(_:)` 裁切越界。`Tests/AdjustmentUITests/FocusPointOverlayGeometryTests.swift` 新增 `testFrameExtendingPastSensorEdgeWithStraightenMatchesProjectedClip`，精確比對框超出感光元件邊緣並加拉直 10° 時的多邊形角落與逐點投影後裁切結果，同時確認投影前 clamp 會導致變形。 |
| SF2 | 已修正 | `Tests/LumaHarborAppTests/EightLanguageLocalizationGateTests.swift` 新增 `testFocusPointOverlayStringsAreTranslatedInEveryRequiredLanguage`，比照既有 Phase 5／Phase 6 測試逐語系檢查 8 個 `Sources/Localization/Resources/*.lproj/Localizable.strings` 均包含對焦點功能全部 16 個字串鍵（含既有 `"Top Left"`、`"Top Right"`、`"Center"`、`"Bottom Left"`、`"Bottom Right"` 與本 PR 新增之 11 個鍵，含 SF4 新增鍵）且非空值。 |
| SF4 | 已修正 | 於 8 個 `Sources/Localization/Resources/*.lproj/Localizable.strings` 檔尾新增 `"Focus point is outside the current crop"` 翻譯（非英文語系除 `zh-Hant` 外為機器輔助翻譯）；`Sources/AdjustmentUI/FocusPointOverlayPolicy.swift` 新增 `Strings.focusPointOutsideCrop` 與 `zoomHelp(focusLocation:orientation:geometry:)`；Mac `Sources/LumaHarborApp/Views/EditorView.swift` 的 `.help(...)` 與 iPad `Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorToolbar.swift` 的 `.accessibilityHint(...)` 改接 `zoomHelp(...)`；`Tests/AdjustmentUITests/FocusPointOverlayPolicyTests.swift` 新增 `testZoomHelpExplainsMissingDataAndCroppedOutCenter`。 |
| SF5 | 已修正 | 放大至對焦點成功時若顯示開關為關則自動開啟顯示：Mac 於 `Sources/LumaHarborApp/Views/EditorView.swift` 抽出可測靜態入口 `EditorView.applyFocusZoom(...)` 並由 `zoomToFocusPoint()` 呼叫，於 `Tests/LumaHarborAppTests/CanvasViewportFocusZoomTests.swift` 新增 `testEditorViewFocusZoomAutomaticallyEnablesOverlayWhenZoomSucceeds`；iPad 於 `Sources/AdjustmentUI/FocusPointOverlayPolicy.swift` 新增 `applyPadFocusZoom(...)` 並由 `Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorCanvasView.swift` 的 `focusZoomTrigger` 處理呼叫，於 `Tests/AdjustmentUITests/FocusPointOverlayPolicyTests.swift` 新增 `testApplyPadFocusZoomEnablesOverlayAutomaticallyWhenZoomSucceeds`。 |
| SF6 | 已修正 | `Sources/LumaHarborApp/LumaHarborCommands.swift` 新增 `canZoomToFocusPoint`，比照工具列加入 `model.editor.displayedImage != nil` 條件後套用於「放大至對焦點」選單的 `.disabled(!canZoomToFocusPoint)`。 |
| NIT1 | 已修正 | `Sources/AdjustmentUI/FocusPointOverlayView.swift` 的 `.frame` 對焦框補上 `.mask { Path(imageFrame) }`，並將描邊 `StrokeStyle` 改為 `lineJoin: .round`。 |
| NIT3 | 已修正 | `Tests/AdjustmentUITests/FocusPointOverlayGeometryTests.swift` 將 `testStraightenTiltIsClockwiseForPositiveDegrees` 改名為 `testStraightenedFrameCornerMatchesBrushCoordinateMapping`，反映實際驗證內容（拉直後對焦框角點與 `BrushCoordinateMapping` 一致）。 |

### Muse 審查修正後驗證（2026-12-12）

| 指令 | 結果 | 出碼 |
| --- | --- | --- |
| `swift test --filter FocusPoint` | `PASS`：41 項執行（`SonyFocusLocationReaderTests` 2、`EightLanguageLocalizationGateTests` 1、`FocusPointOverlayGeometryTests` 26、`FocusPointOverlayPolicyTests` 12），0 失敗、0 跳過 | 0 |
| `swift test --filter CanvasViewportFocusZoom` | `PASS`：4 項執行（`CanvasViewportFocusZoomTests` 4），0 失敗、0 跳過 | 0 |
| `swift test --filter Localization` | `PASS`：49 項執行（`EightLanguageLocalizationGateTests` 12、`InspectorMetadataContractTests` 1、`LocalizationKeyParityContractTests` 10、`LocalizationSmokeTest` 19、`LumaHarborDiagnosticsRunnerTests` 1、`PresetDisplayLocalizationTests` 6），0 失敗、0 跳過 | 0 |
| `swift test --filter PadEditorCompositionContractTests` | `PASS`：4 項執行，0 失敗、0 跳過 | 0 |
| `swift test --filter EditorWorkflowUXContractTests` | `PASS`：36 項執行，0 失敗、0 跳過 | 0 |
| `git diff --check` | `PASS`（無格式或尾端空白問題） | 0 |
| 完整 `swift test`、Mac／iPad Release 建置（含 `Apps/LumaHarborPad.swiftpm` iOS 編譯）、實機目視 | `NOT RUN`（待後續驗證階段執行） | — |

## Claude 驗證（Muse 修正後，2026-12-12）

合入 `origin/main` `ad40bcf` 後重跑：完整 `swift test` 出碼 0，3,210 項，3,185 通過、25 跳過、0 失敗；iPad Release `xcodebuild` 與隱私掃描 `PASS`；Mac `Scripts/build-app-bundle.sh release`、codesign 與隱私掃描 `PASS`。實拍比對與 Mac／iPad 目視仍為 `NOT RUN`。
