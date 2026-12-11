# Sony ARW 對焦點顯示可行性調查

> 2026-12-11。Claude 唯讀調查，供 [下一步機會分析](../superpowers/plans/2026-12-10-next-opportunities.md) 第 1.10 節「顯示對焦點」與 #10 挑片流程使用。本文件不含產品程式碼變更。

## 結論

**可行，屬於 (b)：需要自己寫一個小型 MakerNote 讀取器。** Image I/O 與 `CIRAWFilter` 都不提供 Sony 的對焦資料。但 Sony MakerNote 主表中的 `FocusLocation`（`0x2027`）是未加密的明文，用約 150–250 行的唯讀 TIFF/IFD 讀取器即可取得。

- 777 張實拍 ARW 全部讀得到 `FocusLocation`（82 張 ILCE-6400、695 張 ILCE-7CM2）。**實測**
- 在三張縮圖上畫出換算後的對焦框，人像照的框落在人物眼睛上（眼部對焦），座標與方向換算正確。**實測**
- 估計大小：讀取器與測試 S，Mac 與 iPad 疊加顯示 S–M，合計 **M**。可放在 #10 挑片流程中一起做。

## 1. Apple API 提供什麼

測試環境：macOS SDK 27.2，`swiftc` 編譯的一次性腳本，放在 Git 以外的暫存資料夾，未提交。

| 介面 | 結果 | 狀態 |
| --- | --- | --- |
| `CGImageSourceCopyPropertiesAtIndex` | 頂層鍵只有 `ColorModel`、`Depth`、`Orientation`、`PixelHeight`、`PixelWidth`、`ProfileName`、`{ExifAux}`、`{Exif}`、`{IPTC}`、`{PictureStyle}`、`{TIFF}`。沒有 `{MakerSony}`，`{Exif}` 也沒有 `SubjectArea` 或 `SubjectLocation`。 | **實測** |
| `kCGImagePropertyMakerSonyDictionary` | 不存在。SDK 的 `CGImageProperties.h` 只有 Apple、Canon、Fuji、Minolta、Nikon、Olympus、Pentax 七個 MakerNote 字典。對焦相關鍵只有 `kCGImagePropertyCIFFFocusMode`、`kCGImagePropertyMakerNikonFocusMode`、`kCGImagePropertyMakerNikonFocusDistance`，都不是座標。 | **實測**（編譯錯誤 `cannot find 'kCGImagePropertyMakerSonyDictionary' in scope`） |
| `CGImageSourceCopyMetadataAtIndex` | 52 個 XMP／EXIF 標籤，沒有對焦位置。 | **實測** |
| `CIRAWFilter.properties` | 與 Image I/O 相同的 11 個鍵。`nativeSize` 為 6000×4000（ILCE-6400）與 7008×4672（ILCE-7CM2），`orientation` 與 EXIF 一致。 | **實測** |

**結論：(a) 不成立。** Apple API 不提供 Sony 對焦座標，也不提供 MakerNote 原始位元組。

## 2. Sony MakerNote 對焦標籤

來源只用 [ExifTool Sony 標籤文件](https://exiftool.org/TagNames/Sony.html) 公開的標籤編號、格式與說明。未參考或複製 ExifTool（GPL／Artistic）的程式碼。

| 標籤 | 編號 | 格式 | 文件說明 | 本機樣本 |
| --- | --- | --- | --- | --- |
| `FocusLocation` | `0x2027` | `int16u[4]` | 無附註。實測四個值為完整影像寬、高、對焦點 x、y。 | 777／777 存在 |
| `FocusLocation2` | `0x204a` | `int16u[4]` | 無附註 | 0／777，兩個機身都沒有 |
| `FocusFrameSize` | `0x2037` | 文件列為不可寫 | 對焦框的寬與高，以 `FocusLocation` 為中心 | ILCE-7CM2 有，ILCE-6400 沒有 |
| `FlexibleSpotPosition` | `0x201d` | `int16u[2]` | 只在 AF 區域模式為「自由點」時有效的 AF 點座標 | 777／777 存在，但座標系不同（見下） |
| `AFAreaModeSetting` | `0x201c` | `int8u` | 值表依機型分 SLT、NEX／ILCE、ILCA | 值為 0、3、11、12 |
| `FocalPlaneAFPointsUsed` | `0x2022` | — | 有混合式 AF 的 ILCE 機身的相位 AF 點 | 0／777 |
| `AFPointInFocus`、`AFPointsUsed` 等 | `0x940e`（AFInfo）子表 | — | 文件註明只適用 SLT 機身 | 不使用 |

**加密子表不採用。** ExifTool 文件說明 `0x9050`、`0x94xx` 與 `0x2010` 的資料以簡單替換密碼加密。本方案只讀主表的明文標籤，不實作任何解密，以符合 D-017「不逆向閉源軟體」。

### 2.1 本機樣本統計

| 項目 | 數量 |
| --- | --- |
| 掃描檔案 | 777（專案私有 Sony 測試檔 82 張 ILCE-6400；使用者 2026-10／11 實拍 695 張 ILCE-7CM2） |
| `FocusLocation` 存在 | 777 |
| 對焦點正好在畫面中心 | 38（**推測**：可能是手動對焦或中央固定點，未逐張確認） |
| `FocusFrameSize` 非零 | 553 |
| `FocusFrameSize` 全零 | 142（**推測**：對焦未成功或手動對焦） |
| `FocusFrameSize` 不存在 | 82（全部 ILCE-6400） |
| `AFAreaModeSetting` 值分布 | 3：600、0：87、11：87、12：3 |
| EXIF 方向 | 1：163、8：571、6：43 |

### 2.2 欄位解讀

- **`FocusLocation` 的座標系是感光元件方向（橫幅、左上原點）**，前兩個值等於 `PixelWidth`／`PixelHeight`。直拍照片仍以橫幅座標記錄，必須再套用 EXIF 方向。**實測**
- **`FocusFrameSize` 是 6 位元組（TIFF type 7）。** 依小端序讀成兩個 `UInt16` 寬、高，再加兩個旗標位元組。常見值為 153×154、153×156（眼部／小框）、350×351、548×548、1073×808（大區域）。**實測**
  - 第 5 位元組常為 `01`，偶爾為 `00`。**推測**：可能表示「已合焦」，文件未說明，不可作為合焦判斷。
- **`FlexibleSpotPosition` 不是影像像素座標。** 值例如 405,78、229,178，範圍約 0–640 × 0–480，看來是 AF 格點座標。只在自由點模式有效，不採用。**實測＋推測**

## 3. 讀取方式

ARW 是小端序 TIFF。讀取路徑如下：

1. 讀 TIFF 標頭與 IFD0。
2. 由 IFD0 的 `0x8769` 找 Exif IFD，再由 `0x927C` 找 MakerNote 位移。
3. 本機兩個機身的 MakerNote 直接以 IFD 開頭，沒有 `SONY DSC` 標頭。讀取器仍應相容 12 位元組 `SONY DSC \0\0\0` 標頭的變體。
4. MakerNote 內的位移相對於 TIFF 檔頭，與 Exif 相同。
5. 讀 `0x2027`（必要）與 `0x2037`（選用）。其他標籤一律忽略。

只需讀檔案前段。本機樣本在前 4 MB 內即可完成，不需解碼 RAW，也不碰影像資料。`RawMetadata` 目前由 `CoreImageRawDecoder` 透過 Image I/O 建立，對焦點可作為選用欄位加入，並寫入既有的 SQLite 索引快取。

**安全要求：** 每次讀取都要檢查邊界與 IFD 項數上限，避免損壞檔或惡意檔造成越界或無限迴圈。可沿用 `Fixtures/Private` 中的損壞檔案測試。

## 4. 座標換算

```
感光元件像素 (x, y)，影像 W × H
→ 正規化 (u, v) = (x / W, y / H)
→ 套用 EXIF 方向，得到「已轉正來源影像」的正規化座標
     1：(u, v)
     3：(1 − u, 1 − v)
     6：(1 − v, u)      框的寬高互換
     8：(v, 1 − u)      框的寬高互換
     2、4、5、7：鏡像變體，依 TIFF 定義補齊（相機不會寫出，但要有測試）
→ BrushCoordinateMapping.sourceToDisplay(_:)
     套用 GeometryAdjustments 的裁切、90° 旋轉、翻轉、拉直、透視
→ 檢視座標
```

- `BrushCoordinateMapping` 已是筆刷遮罩「來源 ↔ 顯示」的唯一權威換算，輸入是 `[0, 1]` 的已轉正來源座標。對焦點應重用它，不另寫一套。
- 對焦點落在裁切範圍外時，`sourceToDisplay` 拋出 `outsideDisplay`。這時隱藏疊加層，或在畫面邊緣顯示箭頭。
- 框的尺寸用框的兩個角點各自換算，拉直或透視後會變成四邊形，畫多邊形即可。
- 實測驗證（縮圖由 `CGImageSourceCreateThumbnailAtIndex` 產生，已套用方向）：

| 樣本 | 方向 | 結果 |
| --- | --- | --- |
| 人像（ILCE-7CM2） | 8 | 153×154 的框落在人物眼睛上，與眼部對焦一致。**實測 PASS** |
| 風景（ILCE-7CM2） | 1 | 框落在遠方山脊稜線上，合理。**實測 PASS** |
| 夜景（ILCE-7CM2） | 6 | 1073×808 的大框在畫面中央天空，旗標位元組為 `00`。座標位於中心線上，無法區分 x 方向是否換算正確。**方向 6 的 x 換算為 `NOT RUN`**，需另找偏離中心的直拍樣本 |

## 5. Mac 與 iPad 介面草圖

LrC 16 是在放大檢視中切換「顯示對焦點」。建議做法：

- **開關位置：**
  - Mac：放大檢視與挑片比較的檢視選單「顯示對焦點」，快捷鍵 `⇧F`（待確認不與現有快捷鍵衝突）。
  - iPad：放大檢視的資訊按鈕選單加一個開關。
  - 狀態存在 App 偏好，不寫入 sidecar 或 XMP。
- **畫法：**
  - 2 pt 細框，不填色，以高對比描邊（白框加黑色外描邊），不受照片亮度影響。
  - 沒有 `FocusFrameSize` 的機身（如 ILCE-6400）畫固定大小的小框加中心點。
  - 框隨縮放與平移移動，線寬固定不縮放。
- **挑片流程：** 多張比較時，每格都畫框，方便確認每張是否對到眼睛。另可加一鍵「放大到對焦點」，以對焦點為中心放大到 100%。這是大量挑片最實用的部分。
- **沒有資料時：** 非 Sony 機身、JPEG、讀取失敗時，開關變灰，並顯示「此照片沒有對焦點資料」。不猜測、不顯示錯誤的框。
- **無障礙：** 框加上 VoiceOver 標籤「對焦點」，並說明大致位置。

## 6. 工作大小

| 項目 | 內容 | 大小 |
| --- | --- | --- |
| F1 讀取器 | `RawProcessingCore` 新增唯讀 Sony MakerNote 讀取器，回傳選用的對焦點與框；`RawMetadata` 加選用欄位，舊快取解碼為 `nil`；索引快取遷移；邊界、損壞檔與方向 1–8 的單元測試 | S |
| F2 疊加顯示 | 共用換算（方向 → `BrushCoordinateMapping`）；Mac 與 iPad 放大檢視疊加層與開關；挑片比較格；「放大到對焦點」 | S–M |
| F3 驗收 | 每個方向各一張偏離中心的實拍、有裁切與旋轉的照片、ILCE-6400 與 ILCE-7CM2 各一張；Mac 與實體 iPad 目視 | S |

**合計 M。** F1 可獨立交給 Codex。F2 建議跟 #10 挑片流程一起做，避免重複修改放大檢視與比較格。

## 7. 風險

| 風險 | 影響 | 對策 |
| --- | --- | --- |
| 標籤含義來自社群整理的文件，不是 Sony 官方規格 | 新機身可能改格式（例如改用 `0x204a`） | 只讀明文主表；未知機身或值不合理（超出 W×H、W／H 與影像尺寸不符）時不顯示。新機身用實拍樣本驗證後再加入允許清單 |
| D-017 的「不逆向閉源軟體」 | 須確認符合 | 本方案只使用公開文件中的標籤編號（屬事實資訊），不反組譯任何軟體、不複製 GPL 程式碼、不實作加密子表的解密。**需使用者確認此解讀** |
| 「對焦點」不等於「合焦點」 | 框只是相機選用的 AF 位置。追焦、手動對焦或失焦時，框可能落在模糊處 | 介面文字用「對焦點」，不說「合焦」。旗標位元組的意義未經證實，不使用 |
| 方向 6 的 x 換算尚未目視確認 | 直拍照片的框可能左右顛倒 | F1 單元測試涵蓋 8 種方向；F3 用偏離中心的直拍樣本驗收 |
| 中心值與全零框 | 38 張中心點、142 張全零框，意義未確認 | 全零框時退回固定小框；中心點照常顯示 |
| 只驗證兩個機身 | ILCE-7M4、ILCE-1 等未測 | 依允許清單逐步擴充；其他品牌（Canon、Nikon、Fuji）另案調查 |
| 損壞或惡意檔 | 讀取器越界 | 嚴格邊界檢查與 IFD 項數上限，讀取失敗回傳 `nil` 而不是錯誤 |
| 匯出 | 無影響 | 疊加只用於顯示，不寫入匯出影像、sidecar 或 XMP |

## 8. 證據與重現

- 調查分支：`claude/focus-point-survey`，基準 `origin/main` `9d4658f`。
- 一次性腳本放在 Git 外的暫存資料夾，未提交：
  - Image I/O 與 `CIRAWFilter` 屬性傾印。
  - 唯讀 TIFF／MakerNote 探針：輸出機型、`0x2027`、`0x204a`、`0x2037`、`0x201d`、`0x201c`、`0x2022`、`0x202a`。
  - 縮圖疊加：依第 4 節公式畫框並輸出 PNG。
- 樣本路徑屬私有資料，報告中已省略。
- 狀態：Apple API 檢查 `PASS`（確認不提供）；MakerNote 讀取 777／777 `PASS`；方向 1、8 目視 `PASS`；方向 6 的 x 換算 `NOT RUN`；實體 iPad 與產品程式碼 `NOT RUN`（不在本次範圍）。
