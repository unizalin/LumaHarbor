# Sony ARW 對焦點顯示可行性調查

> 2026-12-11。Claude 唯讀調查，供 [下一步機會分析](../superpowers/plans/2026-12-10-next-opportunities.md) 第 1.10 節「顯示對焦點」與 #10 挑片流程使用。本文件不含產品程式碼變更。第二版依 agy 唯讀審查修正，處理結果見第 9 節。

## 結論

**可行，屬於 (b)：需要自己寫一個小型 MakerNote 讀取器。** Image I/O 與 `CIRAWFilter` 都不提供 Sony 的對焦資料。但 Sony MakerNote 主表中的 `FocusLocation`（`0x2027`）是未加密的明文，一個只讀、逐段 seek 的 TIFF/IFD 讀取器即可取得。

- 777 張實拍 ARW 都有 `FocusLocation`。其中 776 張的值有效，1 張四個值全為 0（ILCE-7CM2），應視為「沒有資料」。**實測**
- 在三張縮圖上畫出換算後的對焦框，人像照的框落在人物眼睛上（眼部對焦），EXIF 方向換算正確。**實測**
- **既有問題：** 筆刷座標換算在「拉直」與「90°／270° 旋轉後透視」下與實際渲染有偏差（第 4.2 節）。對焦點若重用這個換算，會一起偏移。修正屬於產品程式碼，另案處理。
- 估計大小：
  - 讀取器 S。
  - 疊加顯示 M，以預覽解析度放大為準。
  - 合計 **M**。若要求真正 1:1 原生像素放大，或要先修第 4.2 節的偏差，合計 **M–L**。

## 1. Apple API 提供什麼

測試環境：macOS SDK 27.2，`swiftc` 編譯的一次性腳本，放在 Git 以外的暫存資料夾，未提交。

| 介面 | 結果 | 狀態 |
| --- | --- | --- |
| `CGImageSourceCopyPropertiesAtIndex` | 頂層鍵只有 `ColorModel`、`Depth`、`Orientation`、`PixelHeight`、`PixelWidth`、`ProfileName`、`{ExifAux}`、`{Exif}`、`{IPTC}`、`{PictureStyle}`、`{TIFF}`。沒有 `{MakerSony}`。`{Exif}` 沒有 `SubjectArea`、`SubjectLocation`，也沒有 `MakerNote`（SDK 有 `kCGImagePropertyExifMakerNote` 常數，但 Sony ARW 的字典中不存在）。`{ExifAux}` 只有 `FlashCompensation`、`ImageStabilization`、`LensID`、`LensInfo`、`LensModel`。 | **實測** |
| `kCGImagePropertyMakerSonyDictionary` | 不存在。SDK 的 `CGImageProperties.h` 只有 Apple、Canon、Fuji、Minolta、Nikon、Olympus、Pentax 七個 MakerNote 字典。對焦相關鍵只有 `kCGImagePropertyCIFFFocusMode`、`kCGImagePropertyMakerNikonFocusMode`、`kCGImagePropertyMakerNikonFocusDistance`，都不是座標。 | **實測**（編譯錯誤 `cannot find 'kCGImagePropertyMakerSonyDictionary' in scope`） |
| `CGImageSourceCopyMetadataAtIndex` | 52 個 XMP／EXIF 標籤，沒有對焦位置。 | **實測** |
| `CIRAWFilter.properties` | 與 Image I/O 相同的 11 個鍵。`nativeSize` 為 6000×4000（ILCE-6400）與 7008×4672（ILCE-7CM2），`orientation` 與 EXIF 一致。 | **實測** |

**結論：(a) 不成立。** Apple API 不提供 Sony 對焦座標，也不提供 MakerNote 原始位元組。

## 2. Sony MakerNote 對焦標籤

只使用 [ExifTool Sony 標籤文件](https://exiftool.org/TagNames/Sony.html) 公開的標籤編號與資料格式。

### 2.1 Clean-room 規則

- 該頁面由 ExifTool（GPL／Artistic 授權）的 `Sony.pm` 自動產生。
- 實作只使用標籤編號與資料格式這類互通性事實。
- 不複製數值對照表，例如 `AFAreaModeSetting` 的值名稱或機型清單；也不複製文件中的說明文字。
- 實作期間不閱讀 `Sony.pm` 或其他 ExifTool 原始碼。
- 欄位意義以本機實拍樣本驗證，不以文件為準。
- 不實作加密子表（`0x9050`、`0x94xx`、`0x2010`，文件說明以簡單替換密碼加密）的解密。

### 2.2 標籤

| 標籤 | 編號 | 格式 | 用途（依公開文件，用自己的話描述） | 本機樣本 |
| --- | --- | --- | --- | --- |
| `FocusLocation` | `0x2027` | `int16u[4]`（TIFF type 3） | 實測四個值為完整影像寬、高、對焦點 x、y | 777／777 存在；776 有效，1 張全為 0 |
| `FocusLocation2` | `0x204a` | `int16u[4]` | 另一組對焦位置 | 0／777 |
| `FocusFrameSize` | `0x2037` | `undef[6]`（TIFF type 7），不可寫 | 以 `FocusLocation` 為中心的對焦框寬、高 | ILCE-7CM2 有，ILCE-6400 沒有 |
| `FlexibleSpotPosition` | `0x201d` | `int16u[2]` | 自由點模式下的 AF 點，非影像像素座標 | 777／777，不採用 |
| `AFAreaModeSetting` | `0x201c` | `int8u` | AF 區域模式；值的意義依機型而異 | 值為 0、3、11、12，不解讀 |
| `FocalPlaneAFPointsUsed` | `0x2022` | — | 相位 AF 點 | 0／777 |
| `Tag202a` 子表 | `0x202a` | 子表 | 相位 AF 點區域與位置 | 777／777 存在，未解碼，不採用 |
| `AFInfo` | `0x940e` | 加密子表 | 文件依機型給出不同版面，主要為 SLT、ILCA 與部分早期機身 | 不使用 |

### 2.3 本機樣本統計

| 項目 | 數量 |
| --- | --- |
| 掃描檔案 | 777（專案私有 Sony 測試檔 82 張 ILCE-6400；使用者實拍 695 張 ILCE-7CM2） |
| `FocusLocation` 的寬高 | 6000×4000：82；7008×4672：694；0×0：1 |
| 寬高與 `PixelWidth`／`PixelHeight` 相同 | 776／776 有效值 |
| 對焦點正好在畫面中心 | 38（**推測**：可能是手動對焦或中央固定點，未逐張確認） |
| `FocusFrameSize` 非零 | 553 |
| `FocusFrameSize` 全零 | 142（**推測**：對焦未成功或手動對焦） |
| `FocusFrameSize` 不存在 | 82（全部 ILCE-6400） |
| `AFAreaModeSetting` 值分布 | 3：600、0：87、11：87、12：3 |
| EXIF 方向 | 1：163、8：571、6：43 |
| MakerNote 在檔案中的位置 | 起點最早 5,222 位元組，IFD 本體最晚結束於 43,474 位元組 |

樣本都是全片幅讀出。APS-C 裁切模式、16:9 或 1:1 長寬比拍攝的 ARW 中，`FocusLocation` 的寬高是否仍等於 `PixelWidth`／`PixelHeight`，目前**未驗證**，列入 F3 驗收。

### 2.4 欄位解讀

- **`FocusLocation` 的座標系是感光元件方向（橫幅、左上原點）。** 前兩個值等於 `PixelWidth`／`PixelHeight`。直拍照片仍以橫幅座標記錄，必須再套用 EXIF 方向。**實測**
- **`FocusFrameSize` 的 6 位元組，依小端序讀成兩個 `UInt16` 寬、高，另有兩個旗標位元組。**
  - 常見值為 153×154、153×156（眼部／小框）、350×351、548×548、1073×808（大區域）。**實測**
  - 第 5 位元組常為 `01`，偶爾為 `00`。**推測**：可能表示「已合焦」，但意義未經證實，不可用於合焦判斷。

## 3. 讀取器要求

ARW 是 TIFF 結構。讀取路徑：

1. 用 `FileHandle` 依位移 seek 讀取小區塊，不預先讀入固定大小的檔頭。本機樣本只需讀到約 43 KB 處，加上 `0x2027` 指向的 8 位元組值。
2. 檢查位元組順序標記：`II`＋`0x002A`（小端序）或 `MM`＋`0x002A`（大端序）。遇到 BigTIFF（`0x002B`）或其他值，回傳 `nil`。
3. 讀 IFD0，由 `0x8769` 找 Exif IFD，再由 `0x927C` 找 MakerNote。
4. 本機兩個機身的 MakerNote 直接以 IFD 開頭，沒有 `SONY DSC` 標頭。仍要相容 12 位元組 `SONY DSC \0\0\0` 標頭的變體。MakerNote 內的位移相對於 TIFF 檔頭。
5. 逐項驗證：
   - `0x2027` 必須是 type 3、count 4。
   - `0x2037` 必須是 type 7、count ≥ 4。
   - `W > 0`、`H > 0`、`0 ≤ x ≤ W`、`0 ≤ y ≤ H`。
   - 所有位移與長度都在檔案範圍內。
   - IFD 項數設上限。不跟隨重複的 IFD 位移，避免迴圈。
   - 任何一項失敗都回傳 `nil`，不拋出錯誤、不猜測。
6. `W×H` 與影像像素尺寸不同時，先依比例換算，不直接拒絕。等 APS-C 與長寬比樣本驗證後，再決定是否收緊。

**讀取時機：** 開啟照片（放大檢視或挑片）時才讀，並放在記憶體快取。

- 不在圖庫掃描時讀，不改 SQLite 索引 schema。
- 對焦點不參與搜尋或排序。目前索引也沒有保存 `RawMetadata.focalLengthMillimeters`，沒有理由為對焦點做遷移。
- 測試可用專案既有的損壞 ARW 測試檔。

## 4. 座標換算

### 4.1 管線

```
感光元件像素 (x, y)，影像 W × H
→ 正規化 (u, v) = (x / W, y / H)；框的半寬高 (du, dv) = (fw / 2W, fh / 2H)
→ 對框的四個角 (u ± du, v ± dv) 與中心各自套用 EXIF 方向，得到「已轉正來源影像」的正規化座標
     1：(u, v)
     3：(1 − u, 1 − v)
     6：(1 − v, u)
     8：(v, 1 − u)
     2、4、5、7：鏡像變體，依 TIFF 定義補齊（相機不會寫出，但要有測試）
→ 角點先限制在 [0, 1] 範圍內
→ 以 GeometryAdjustments 換算到顯示座標（裁切、90° 旋轉、翻轉、拉直、透視）
→ 把四邊形裁切到顯示範圍，畫多邊形
```

必要條件：

- **四個角都要換算。** 拉直或透視後，框會變成任意四邊形，兩個角點無法還原。
- **`sourceExtent` 必須是已轉正的尺寸。** 方向 6、8 的照片，`RawMetadata` 與 `CIRAWFilter.nativeSize` 給的是橫幅尺寸（例如 7008×4672），要先對調寬高。`BrushMaskOverlayView` 由畫面上的 `imageFrame` 反推來源尺寸，可以參考。
- **使用 `EditorSession.displayedAdjustments.geometry`，不使用 `editor.adjustments.geometry`。** 裁切工具開啟時，`displayedAdjustments` 會拿掉 `geometry.crop`，顯示未裁切的畫面。
- **需要不拋錯的投影。** `BrushCoordinateMapping.sourceToDisplay(_:)` 只要點在 `[0, 1]` 之外就拋出 `outsideSource`／`outsideDisplay`。大框靠近邊緣或跨過裁切邊時，部分角點會落在外面，整個框會消失。F2 要新增一個「投影但不拒絕」的方法，再自行裁切多邊形。
  - 只有中心點落在裁切範圍外時才隱藏框，或在邊緣顯示指向箭頭。

### 4.2 既有問題：筆刷換算與渲染不一致

驗證方式：閱讀 `Sources/RawProcessingCore/Pipeline/GeometryRenderer.swift` 並手算比對。未用實際渲染量測，狀態為 **程式碼與數學確認，渲染量測 `NOT RUN`**。

- **拉直：**
  - 渲染時，`straightened(_:degrees:)` 以像素座標繞中心旋轉，等比例。
  - 筆刷換算時，`makeBrushGeometryTransform` 以 `Matrix3x3.rotationClockwise` 在正規化 `[0, 1]²` 空間旋轉。非正方形影像上，這不是等比例旋轉。
  - 例：6000×4000、拉直 15°、點 (0.8, 0.2)。像素旋轉得 (5049.2, 1306.7)，正規化旋轉得 (5204.4, 1151.5)，相差約 155 px，足以讓 153 px 的眼部對焦框完全離開眼睛。
  - 現有 `BrushCoordinateMappingTests` 用 64×48 影像、容差 3.5 px（寬的 5.5%），所以沒抓到。
- **90°／270° 旋轉後的透視：**
  - 渲染時，`perspectiveCorrected` 在旋轉之後執行，用的是旋轉後（寬高已對調）的 extent。
  - 筆刷換算的 `h`、`v` 除以旋轉前的 `sourceExtent.width`／`height`。非正方形影像會偏移。
- **影響範圍：** 筆刷遮罩（`CoreImagePreviewRenderer`、`PhotoExporter`、`BrushMaskOverlayView` 都用這個換算），不只對焦點。
- **處理：** 這份文件不改產品程式碼。建議另開修正任務，用實際尺寸的影像（例如 6000×4000）與 1 px 容差補測試。修正前，F2 在拉直或透視不為 0 時先隱藏對焦框，不顯示錯誤位置。

### 4.3 方向換算實測

縮圖由 `CGImageSourceCreateThumbnailAtIndex` 產生，已套用方向，未經 LumaHarbor 的幾何調整。

| 樣本 | 方向 | 結果 |
| --- | --- | --- |
| 人像（ILCE-7CM2） | 8 | 153×154 的框落在人物眼睛上，與眼部對焦一致。**`PASS`** |
| 風景（ILCE-7CM2） | 1 | 框落在遠方山脊稜線上，合理。**`PASS`** |
| 夜景（ILCE-7CM2） | 6 | 1073×808 的大框在畫面中央天空，旗標位元組為 `00`。座標在中心線上，無法區分 x 方向是否換算正確。**方向 6 的 x 換算 `NOT RUN`**，需另找偏離中心的直拍樣本 |

## 5. Mac 與 iPad 介面草圖

LrC 16 在放大檢視中切換「顯示對焦點」。建議做法：

- **開關位置：**
  - Mac：檢視選單加「顯示對焦點」，快捷鍵 `⌥⌘F`。`⌘⇧F` 已用於專注模式；不加 `⌘` 的字母會在文字欄位中直接打字，所以不用 `⇧F`。
  - iPad：工具列沒有資訊按鈕選單。改放在既有的比較模式選單（單張、並排、分割），或檢查器的資訊區塊。實作時再依版面決定。
  - 狀態存在 App 偏好，不寫入 sidecar 或 XMP。
- **畫法：**
  - 2 pt 細框，不填色，以高對比描邊（白框加黑色外描邊），不受照片亮度影響。
  - 沒有 `FocusFrameSize` 的機身（如 ILCE-6400）畫固定大小的小框加中心點。
  - Mac（`EditorView`）與 iPad（`PadEditorCanvasView`）都對整個影像與疊加層套用 `.scaleEffect`。線寬要除以 `viewport.scale`，或把疊加層移到 `.scaleEffect` 之外，否則放大時線會變粗。
- **放大到對焦點：** 一鍵以對焦點為中心放大。
  - 目前 Mac 預覽以螢幕尺寸解碼，縮放比例相對於「符合視窗」大小；iPad 也以螢幕尺寸的預覽放大。
  - 所以 F2 的範圍是「以預覽解析度放大」，介面不標示為 100%。
  - 真正的 1:1 原生像素檢查需要高解析度局部解碼，另列一項，大小 M。
- **挑片比較：** 多張比較格屬於 #10，尚未存在；既有的並排與分割比較沒有疊加層。對焦框在比較格中的顯示，隨 #10 一起做。
- **沒有資料時：** 非 Sony 機身、JPEG、讀取失敗或值無效時，開關變灰，並顯示「此照片沒有對焦點資料」。不猜測、不顯示錯誤的框。
- **在地化與無障礙：** 新字串加入全部 8 種語系（`Localization`），符合既有的在地化覆蓋測試。框加上 VoiceOver 標籤「對焦點」並說明大致位置。

## 6. 工作大小

| 項目 | 內容 | 大小 |
| --- | --- | --- |
| F1 讀取器 | `RawProcessingCore` 新增唯讀 Sony MakerNote 讀取器（第 3 節），開啟照片時讀取並放在記憶體快取；不改索引 schema。單元測試：位元組順序、BigTIFF、type／count、越界、迴圈、全零值、方向 1–8 | S |
| F2 疊加顯示 | 方向換算加四角投影與多邊形裁切；Mac 與 iPad 放大檢視的疊加層與開關；線寬補償；以預覽解析度放大到對焦點；8 語系字串；VoiceOver | M |
| F3 驗收 | 每個方向各一張偏離中心的實拍；有裁切與 90° 旋轉的照片；ILCE-6400 與 ILCE-7CM2 各一張；APS-C 裁切與 16:9／1:1 樣本；Mac 與實體 iPad 目視 | S |
| 另案 G1 | 第 4.2 節的筆刷換算修正（拉直、旋轉後透視）與大尺寸測試 | S–M |
| 另案 Z1 | 真正 1:1 原生像素放大（高解析度局部解碼） | M |

**合計：** F1–F3 為 **M**。若含 G1 讓拉直後也能顯示，或含 Z1，則為 **M–L**。F1 可獨立交給 Codex。F2 的比較格部分應與 #10 挑片流程一起做。

## 7. 風險

| 風險 | 影響 | 對策 |
| --- | --- | --- |
| 標籤含義來自社群整理的文件，不是 Sony 官方規格 | 新機身可能改格式（例如改用 `0x204a`） | 只讀明文主表。未知機身或值不合理時不顯示。新機身用實拍樣本驗證後再加入允許清單 |
| D-017 的「不逆向閉源軟體」與 GPL 限制 | 已確認符合（[D-019](../coordination/DECISIONS.md#d-019--clean-room-reading-of-public-sony-makernote-tags-complies-with-d-017)） | 依第 2.1 節 clean-room 規則：只用公開文件中的標籤編號與格式，不反組譯任何軟體、不讀不抄 ExifTool 原始碼與對照表、不解密加密子表。使用者已於 2026-12-11 確認此解讀（D-019） |
| 筆刷換算的既有偏差（第 4.2 節） | 拉直或旋轉後透視時框會偏移 | G1 修正前，這兩種情況隱藏對焦框 |
| 「對焦點」不等於「合焦點」 | 框只是相機選用的 AF 位置。追焦、手動對焦或失焦時，框可能落在模糊處 | 介面文字用「對焦點」，不說「合焦」。旗標位元組不使用 |
| 方向 6 的 x 換算尚未目視確認 | 直拍照片的框可能左右顛倒 | F1 單元測試涵蓋 8 種方向；F3 用偏離中心的直拍樣本驗收 |
| 全零值、中心點與全零框 | 1 張全零、38 張中心點、142 張全零框，意義未確認 | 全零 `FocusLocation` 視為沒有資料；全零框退回固定小框；中心點照常顯示 |
| APS-C 裁切與其他長寬比 | `W×H` 可能不同於影像尺寸 | 依比例換算；F3 補樣本後再定規則 |
| 只驗證兩個機身 | ILCE-7M4、ILCE-1 等未測 | 依允許清單逐步擴充；其他品牌另案調查 |
| 損壞或惡意檔 | 讀取器越界或迴圈 | 第 3 節的驗證規則；失敗回傳 `nil` |
| 匯出 | 無影響 | 疊加只用於顯示，不寫入匯出影像、sidecar 或 XMP |

## 8. 證據與重現

- 調查分支：`claude/focus-point-survey`，基準 `origin/main` `9d4658f`。
- 一次性腳本放在 Git 外的暫存資料夾，未提交：
  - Image I/O 與 `CIRAWFilter` 屬性傾印。
  - 唯讀 TIFF／MakerNote 探針：輸出機型、MakerNote 位移，以及 `0x2027`、`0x204a`、`0x2037`、`0x201d`、`0x201c`、`0x2022`、`0x202a` 是否存在與其值。
  - 縮圖疊加：依第 4.1 節的方向公式畫框並輸出 PNG。
- 樣本路徑與拍攝日期屬私有資料，報告中已省略。
- 狀態：
  - Apple API 檢查 `PASS`（確認不提供）。
  - MakerNote 讀取 777／777 `PASS`（776 個有效值）。
  - 方向 1、8 目視 `PASS`；方向 6 的 x 換算 `NOT RUN`。
  - 第 4.2 節偏差：程式碼與手算確認；渲染量測 `NOT RUN`。
  - 實體 iPad 與產品程式碼 `NOT RUN`（不在本次範圍）。

## 9. 審查紀錄

第一版（`5ddf68f`）經 agy 唯讀審查。Claude 逐項對照原始碼與樣本後處理。

| 來源 | 項目 | 核對結果 | 處理 |
| --- | --- | --- | --- |
| agy BLOCKER 1 | 兩個角點無法表示旋轉或透視後的四邊形；`sourceToDisplay` 遇到範圍外的角點會拋錯 | 屬實。`BrushCoordinateMapping` 對 `[0, 1]` 外的輸入與輸出拋出 `outsideSource`／`outsideDisplay` | 已修正。改為四角換算、限制來源範圍、不拋錯投影加多邊形裁切（4.1） |
| agy BLOCKER 2a | 非正方形影像拉直時，筆刷換算與渲染不一致（6000×4000、15° 約 155 px） | 屬實。手算得 (5204.4, 1151.5) 對 (5049.2, 1306.7)；現有測試 64×48、容差 3.5 px 抓不到 | 記為既有問題（4.2），另案 G1；本 PR 不改產品程式碼 |
| agy BLOCKER 2b | 90°／270° 旋轉後的透視使用旋轉前的寬高 | 屬實。渲染在旋轉後執行透視，換算除以旋轉前的 `sourceExtent` | 同上，併入 G1 |
| agy BLOCKER 2c | 缺少已轉正 `sourceExtent` 與裁切工具 `displayedAdjustments` 的要求 | 屬實。`GeometryRenderer` 文件註解說明裁切工具開啟時會拿掉 `geometry.crop` | 已補入 4.1 |
| agy SF1 | 不要改 SQLite、不要在掃描時讀 4 MB | 屬實。索引 schema 為 v5，且未保存焦距；MakerNote 實測在前 43 KB 內 | 已修正。開啟時以 seek 讀取並放在記憶體快取（3） |
| agy SF1 | 「100%」放大目前不是原生 1:1 | 屬實。Mac 預覽以螢幕尺寸解碼（`updatePreviewSize`），縮放比例相對於符合視窗大小；iPad 也以 `scaledToFit` 預覽放大 | 已修正。F2 改為以預覽解析度放大；1:1 另列 Z1 |
| agy SF1 | iPad 沒有資訊按鈕選單 | 屬實。`PadEditorToolbar` 只有關閉、調整、匯出、比較模式等按鈕 | 已修正（5） |
| agy SF1 | `⇧F` 與快捷鍵慣例衝突 | 部分屬實。`⌘⇧F` 已用於專注模式；但 App 也有不加 `⌘` 的單鍵（`P`、`X`、`U`、`\`、數字），所以「禁止不加 `⌘` 的字母」說法過強。`⇧F` 在文字欄位會打出字母仍是問題 | 已改為 `⌥⌘F`（5） |
| agy SF1 | `.scaleEffect` 下線寬會變粗 | 屬實。`EditorView` 與 `PadEditorCanvasView` 都套用 `.scaleEffect` | 已補線寬補償（5） |
| agy SF1 | 多張比較格不存在 | 屬實 | 已註明隨 #10 一起做（5） |
| agy SF1 | 大小應為 M–L | 部分採納。去掉 SQLite 並把放大限制為預覽解析度後，F1–F3 為 M；含 G1 或 Z1 為 M–L | 已修正（6） |
| agy SF2 | 加入 clean-room 規則 | 採納 | 已新增 2.1；標籤表的用途欄改用自己的話描述 |
| agy SF3 | 讀取器要檢查位元組順序、BigTIFF、type／count、範圍；不要固定讀 4 MB；驗證 APS-C 與長寬比 | 採納。另發現 1 張全零 `FocusLocation`，正需要值的檢查 | 已修正（3、2.3、6） |
| agy SF4 | 補充 `{ExifAux}` 內容與 `kCGImagePropertyExifMakerNote` 不存在 | 屬實。SDK 有此常數，但 Sony ARW 的 `{Exif}` 中沒有 | 已補入 1 |
| agy NIT1 | 探針有讀 `0x202a`，報告未提 | 屬實。777／777 存在 | 已加入標籤表（2.2） |
| agy NIT2 | `FocusFrameSize` 格式欄 | 屬實 | 已改為 `undef[6]`（TIFF type 7） |
| agy NIT3 | `0x940e` 不只適用 SLT | 採納 | 已改寫，不影響「不使用」的決定 |
| agy NIT4 | 拿掉拍攝月份 | 採納 | 已移除 |
| agy NIT5 | 8 語系在地化 | 屬實。`Sources/Localization/Resources` 有 8 個 `.lproj` | 已補入 5 與 6 |
