# LumaHarbor 下一步機會分析

> 2026-12-10。Claude 唯讀分析，基準為 `origin/main` `1212786`（PR #62 合併後）。本文件不改產品程式碼，只排序下一批工作。
> 範圍依 [D-017](../../coordination/DECISIONS.md#d-017--lumaharbor-targets-a-personal-lightroom-replacement) 與 [路線圖](../specs/2026-12-07-lightroom-replacement-roadmap.md)：取代使用者日常的 Lightroom Classic 流程。五項門檻功能為基本調整、漸變濾鏡、AI 天空、降噪、批次同步。

## 讀取來源

- [路線圖](../specs/2026-12-07-lightroom-replacement-roadmap.md)、[D-017](../../coordination/DECISIONS.md)、[CURRENT.md](../../coordination/CURRENT.md)
- [Codex 任務計畫](2026-12-09-codex-next-tasks.md)、[AI 天空模型調查](../../reference/2026-12-10-ai-sky-model-survey.md)
- 2026-12-10 報告：[T1 預覽流暢度](../../testing/reports/2026-12-10-preview-fluency.md)、[T2 圖庫查詢統一](../../testing/reports/2026-12-10-library-query-unify.md)、[T3 預覽流暢度二](../../testing/reports/2026-12-10-preview-fluency-2.md)、[T4a 局部色彩分級](../../testing/reports/2026-12-10-local-color-grading.md)、[T4b inspector 外殼](../../testing/reports/2026-12-10-inspector-shell.md)
- 程式碼：以 `grep`、`wc -l` 與直接閱讀檢查 `Sources/`、`Apps/LumaHarborPad.swiftpm/`、`Tests/`。

證據標記：**實測**＝報告內有量測數字；**程式碼**＝在原始碼中確認；**推測**＝未量測、未確認的判斷。

---

## 1. 與 Lightroom Classic 的功能差距

分類：**必要**＝不補就無法取代 Lightroom 日常流程（以 D-017 五項為準）；**加分**＝會常用但可以先忍；**略過**＝非目標或投入過大。

### 1.1 匯入

| 項目 | 現況（證據） | 分類 |
| --- | --- | --- |
| 資料夾來源、外接 SD 卡唯讀來源 | 已有。來源是資料夾，外接卡以可攜 sidecar 保存調整（PR #16、#23）。**程式碼** | — |
| 從記憶卡「複製並匯入」到指定資料夾、匯入時改名、第二份備份 | 未找到批次版本。Mac 來源為原地讀取；iPad 只有單檔「複製並驗證」匯入到 App 儲存區（`PhotoDocumentStore.importCopy`）。**程式碼** | 加分。若使用者習慣 Lightroom 的「拷貝」匯入，每次拍完都會用到；現行「把資料夾加為來源」可先替代 |
| 連線拍攝（tethering） | 無 | 略過 |

### 1.2 篩選（culling）

| 項目 | 現況（證據） | 分類 |
| --- | --- | --- |
| 星等 0–5、留用／排除旗標 | 已有，Mac 快捷鍵 0–5、P、X、U 在 `LumaHarborCommands.swift`。**程式碼** | — |
| 色標（紅黃綠藍紫） | 未找到 `colorLabel` 類型。**程式碼** | 加分 |
| 多張照片的比較檢視（2-up）／篩選檢視（survey） | 未找到。已有的是：Mac 專注模式（⌘⇧F）隱藏側欄，單張照片的前後對照（`.sideBySide`、`.verticalWipe`）與快照 A／B 比較。**程式碼** | 加分。挑片量大時最省時間 |
| 堆疊（stacks） | 未找到 | 略過 |

### 1.3 星等、關鍵字與詮釋資料

| 項目 | 現況（證據） | 分類 |
| --- | --- | --- |
| 關鍵字 | 已有。**程式碼** | — |
| IPTC 版權、作者、說明 | 未找到 `IPTC`、`copyright` 欄位。匯出只有 `ExifRetentionPolicy`（`.partial` 移除拍攝日期與相機、鏡頭資訊；`RawMetadata` 沒有 GPS 欄位）。**程式碼** | 加分。對外發布照片時常用 |
| 收藏集、智慧收藏集 | 未找到 `smartCollection`。圖庫有篩選與排序；iPad 另有內建範圍（全部、App 儲存區、最近編輯），但沒有使用者自訂收藏集。**程式碼** | 加分 |

### 1.4 編修

| 項目 | 現況（證據） | 分類 |
| --- | --- | --- |
| 基本調整、白平衡、HSL、色彩分級、裁切、污點修復、快照、虛擬複本、軟打樣、預設集、XMP 預設匯入 | 已有（`PhotoLibraryService.createVirtualCopy`、snapshots、soft proof、spot heal、PR #44 XMP 113 欄）。**程式碼** | — |
| 歷史記錄清單（可點回任一步） | 只有 Undo／Redo，沒有清單介面。**程式碼** | 加分 |
| 自動色調（Auto） | 未找到 `autoTone`。**程式碼** | 加分。可用直方圖統計做無模型版本 |
| HDR 合併、全景合併 | 無 | 略過（[Codex 任務計畫](2026-12-09-codex-next-tasks.md) 列為 L 級，需先定範圍） |

### 1.5 遮罩

| 項目 | 現況（證據） | 分類 |
| --- | --- | --- |
| 線性、放射、筆刷、亮度範圍、顏色範圍、主體、背景、增加／減去／交集 | 已有（`LocalMaskKind`；組合方式在 `LocalMaskOperation`）。線性雙色漸層與局部分離色調已併入（PR #58）。**程式碼** | — |
| 天空遮罩 | `LocalAdjustmentKind` 與 `LocalMaskKind` 都沒有 `.sky`。[天空調查](../../reference/2026-12-10-ai-sky-model-survey.md) 第 4 節已提出接入設計。**程式碼** | **必要**（D-017 五項之一） |
| 放射狀雙色漸層 | T4a 只做線性，放射狀第二色覆蓋區未定義（[T4a 報告](../../testing/reports/2026-12-10-local-color-grading.md)「範圍」段） | 加分，待使用者決定 |
| 人物細部（皮膚、眼睛、頭髮）、物件遮罩 | 無 | 略過 |

### 1.6 AI

| 項目 | 現況（證據） | 分類 |
| --- | --- | --- |
| 主體／背景分割 | 已有，`VisionSegmentationService`。**程式碼** | — |
| AI 天空 | 調查完成，尚未實作 | **必要** |
| AI 降噪 | 未開始，路線圖排在 0.4.0 | **必要**，在天空之後 |
| 生成式移除、AI 助手 | 無 | 略過（D-017 非目標） |

### 1.7 匯出

| 項目 | 現況（證據） | 分類 |
| --- | --- | --- |
| JPEG／PNG／TIFF／HEIC、縮放、詮釋資料保留政策、批次佇列 | 兩端已有。命名範本、浮水印、寬高分開設定只在 Mac；iPad 匯出只有單一最長邊。**程式碼** | — |
| 匯出時寫入版權與作者 | 未找到 | 加分（同 1.3） |
| 發布服務（Flickr 等） | 無 | 略過 |

### 1.8 圖庫目錄與備份

| 項目 | 現況（證據） | 分類 |
| --- | --- | --- |
| 預設集備份 | 已有，`PresetBackupArchive`。**程式碼** | — |
| 調整資料的安全寫入 | 已有。`PhotoDocumentStore` 以 `AtomicFileWriter` 原子寫入並保留 `.backup` 檔；Mac 圖庫 sidecar 由 `FileSidecarRepository` 原子寫入並隔離損毀檔。**程式碼** | — |
| 整個圖庫（評分、關鍵字、調整、快照）一鍵備份與還原 | 未找到。**程式碼** | 加分。資料分散在 sidecar 與 App 文件，換機或重灌容易遺漏；Lightroom 有定期目錄備份 |

### 1.9 批次同步（D-017 五項之一）

| 項目 | 現況（證據） | 分類 |
| --- | --- | --- |
| 選擇性批次同步、複製貼上設定、一次復原 | 已有（PR #12、#13；`LibraryViewModel` 的 Undo Batch Sync）。**程式碼** | — |

### 1.10 Lightroom Classic 16 新功能

使用者看到的 LrC 16 介紹列出五項新功能。下表對照 LumaHarbor 的現況。

| 項目 | 現況（證據） | 可行性與大小 | 分類 |
| --- | --- | --- | --- |
| 向量示波器（判斷色偏） | 只有直方圖，沒有向量示波器或波形圖。**程式碼** | 可行，不需模型：用預覽影像算 Cb／Cr 分佈，畫成圓形圖。S–M | 加分。小而獨立，適合交給 Codex |
| 光暈效果（泛光、暈光、動態） | 沒有 bloom、glow、halation 類效果。**程式碼** | 可行：取亮部、模糊後疊回。Core Image 可組合。難點是預覽與匯出一致，模糊半徑要隨解析度縮放（T4a 審查的 blocker 正是這類問題）。M | 加分 |
| 自動偵測並移除臉部瑕疵 | 有手動污點修復（`EditorToolMode`、`LocalAdjustmentsPanel`）；未使用 Vision 臉部偵測。**程式碼** | 偵測可用 Vision 臉部區域加局部異常偵測，移除沿用現有污點修復。要避免誤修痣、毛孔與眼睛，品質調校成本高。M–L | 加分，排在 AI 天空與降噪之後 |
| 顯示對焦點 | 沒有讀取對焦點的程式碼。**程式碼** | 部分可行：對焦點在各家相機的 MakerNote，格式不公開。需先用使用者的 Sony ARW 確認能否讀到（**推測**：Image I/O 不一定提供）。先做 S 調查再估 | 加分。直接幫助大量挑片，可與 #10 挑片流程一起做 |
| 清理歷史步驟 | `EditHistory` 只存在記憶體，上限 100 步（`limit: 100`），不寫入圖庫。**程式碼** | 不需要：沒有 LrC「目錄越存越大」的問題 | 略過 |

**小結：** D-017 五項中，基本調整、漸變濾鏡、批次同步已有；必要缺口只剩 **AI 天空** 與 **AI 降噪**。其餘都是加分項，最常用的是多張照片的挑片比較、色標與批次「複製匯入」。

---

## 2. 效能空間

### 2.1 已量測的問題

| 問題 | 數字 | 來源 |
| --- | --- | --- |
| Mac RAW 冷開首幀慢 | T3 最終受驗提交 `810f231`，單一實拍 RAW-A、XCTest 量測：曝光首幀 478.999 ms（`rawDecode` 477.258 ms），白平衡首幀 276.692 ms（`rawDecode` 275.580 ms）。後十幀中位數 1.273／1.032 ms。**實測** | [T3 報告](../../testing/reports/2026-12-10-preview-fluency-2.md) 審查修正後重測表 |
| 白平衡拖動近似的色偏 | RAW-A 色溫 −20 時 RGB 通道 p95 差 40／255。放手時立即送出精確渲染（`commitContinuousEdit` 傳 `settlePreviewImmediately: true`），只在拖動中看得到。**實測** | [T3 報告](../../testing/reports/2026-12-10-preview-fluency-2.md) |
| Mac 大型圖庫完整結果慢 | Debug XCTest，50,000 筆：首批中位數 39.789 ms，完整結果中位數 5,295.753 ms（五輪 5.21–5.43 s）。記憶體峰值約 140 MiB 是含 `LibraryViewModel.photos` 全量快照的整個程序；查詢本身只增加中位數 11.609 MiB。**實測** | [Mac 大型圖庫報告](../../testing/reports/2026-12-09-mac-large-library-query.md) 刷新修正後表 |
| 匯出記憶體 | iPad JPEG 10 次峰值 655.17–670.42 MiB；iPad 16-bit TIFF 751.30–870.25 MiB（中位數 865.33）；上限 1,536 MiB，最緊的 TIFF 餘裕約 1.77 倍。Mac 16-bit TIFF RSS 最高 1,120.14 MiB。均 `PASS`。**實測** | [C1 報告](../../testing/reports/2026-12-05-0.2.0-c1-fixes.md) |

說明：

- 冷開首幀幾乎全部花在 `rawDecode`，數字只來自一張 RAW。`DecodedPreviewCache` 最多保留 3 張解碼結果，最近看過的照片會命中快取。另外，`open()` 同時啟動 `requestInteractivePreview()` 與 `renderOriginalReference()`，**推測**可能並行解碼同一張 RAW 兩次（快取鍵不同，或 `materializing` 中的鍵繞過快取）。應先量測並排除重複解碼，再評估「先顯示內嵌 JPEG」；後者在已編修的照片上會先顯示錯誤的色調。
- 完整結果 5.3 s 不擋首批顯示。Mac 已用 200 筆分頁漸進發布，iPad 已用 100 × 3 視窗。PR #47 在 20,000 張圖庫上驗過排序、搜尋、評分切換 `PASS`，但未計時；PR #57 的 T2 後複驗仍為 `NOT RUN`。

### 2.2 尚未量測（只有推測）

| 項目 | 狀態 | 推測 |
| --- | --- | --- |
| M1 iPad 拖動滑桿手感、預覽幀率、記憶體峰值（T1、T3） | `NOT RUN` | T3 的 Mac 數據不一定能套用；M1 的 GPU 與記憶體頻寬較小，半解析度拖動應有幫助，但未證實 |
| Mac 前景拖動、Instruments 擷取 | `NOT RUN` | — |
| Mac 冷啟動 App、縮圖解碼、格狀檢視繪製（20,000／50,000 張） | `NOT RUN` | 首批降到 40 ms 後，縮圖解碼可能成為新的瓶頸 |
| 開啟 RAW 時是否重複解碼、內嵌預覽讀取時間 | 未量測 | 見 2.1 說明 |
| iPad 大型圖庫捲動 | `NOT RUN` | iPad 已共用 `LibraryQueryEngine`（PR #51），但未以大型圖庫實測 |
| AI 天空在 M1 iPad 的速度 | 未開始 | Apple 公開的 DETR `F16P8` 數據 1,224 ms 測於「iPad Pro 第 4 代」，表中未列尺寸與晶片（12.9 吋為 A12Z，11 吋為 M2），**不能**直接推論 M1 結果。官方 `.mlpackage` 輸入固定 448 × 448，若要換解析度需從 PyTorch 重新匯出。以 #3 的 M1 實測為準 |

**結論：** 先**補量測**，再決定優化哪一項。已量測且明顯可感的只有單張 RAW 冷開約 0.28–0.48 s。

---

## 3. 程式碼健康度

### 3.1 Mac／iPad 仍重複的部分

T4b 後 inspector 外殼已共用。其餘成對的實作（`wc -l`）：

| 區塊 | Mac | iPad | 判斷 |
| --- | --- | --- | --- |
| 預設集瀏覽與管理 | `PresetBrowserView` 545 + `PresetLibraryViewModel` 616 | `PadEditorPresetViews` 627 + `PadPresetLibrary` 267 | 重複最多。資料層（列表、搜尋、群組、匯入匯出）可抽到共用 view model，視圖各自保留 |
| 匯出表單 | `BatchExportSheet` 314 + `ExportSheet` 258 | `PadEditorExportViews` 275 | 兩端功能**不對等**：iPad 沒有命名範本、浮水印，只有單一最長邊。逐字重複（約 140 行選擇器、滑桿、浮水印控制）主要在 Mac 自己的兩張表單之間。**程式碼** |
| 裁切拖動數學 | `CropDragMath` 109（Mac 目標內） | `PadCropOverlayView` 內的 `private enum PadCropDragMath` | **未共用**，且鎖定比例的行為不同：Mac 依較大位移的軸調整，並把最小寬度乘上比例；iPad 用 `max(requestedWidth, requestedHeight * ratio)`，最小尺寸未乘比例。兩端手感可能不一致。**程式碼** |
| 圖庫狀態 | `LibraryViewModel` 1,449 | `LibraryBrowserSession` 533 | 查詢與選取錨點已由 `LibraryQueryEngine`（487）共用。`LibraryViewModel` 的主體是批次同步、復原與剪貼簿，圖庫掃描與虛擬複本，編輯器切換時的寫入排序，以及單張與批次匯出。**程式碼** |

iPad App 目錄共 6,715 行。過去的共用化淨刪行數：T4b −54 行、T2 −119 行。共用化的主要收益是兩端行為一致，不是大量刪碼。

### 3.2 大檔案

| 檔案 | 行數 | 判斷 |
| --- | --- | --- |
| `PhotoLibraryService.swift` | 2,681 | 最大，責任集中在圖庫 I/O，拆分風險高、收益不明顯 |
| `EditorSession.swift` | 2,341 | 以 `// MARK:` 分段：Opening、Editing、iPad adjustment-brush coverage preview、Adjustment brush gestures、Presets、Snapshots & Professional Preview、White balance eyedropper、Preview、Histogram、Saving。儲存屬性、巢狀型別與 `init`／`deinit` 約 603 行，無法搬到 extension；許多 `private` 屬性搬檔後須放寬為 `internal` |
| `PhotoDocumentStore.swift` | 2,209 | 持久化核心，暫不動 |
| `LocalAdjustmentsPanel.swift` | 1,625 | T4b 刻意不動；等放射雙色等決策定案後再整理 |
| `PhotoDocumentEditor.swift` | 1,584 | — |

`EditorSession` 拆分建議：第一步只把方法段落搬到 `EditorSession+Brush.swift`、`EditorSession+Preview.swift` 等 extension 檔，主檔預計仍有約 600–800 行（**推測**）。要真正縮小，第二步需把筆刷或預覽狀態抽成子物件，這會改型別，風險較高。

### 3.3 阻擋重構的原始碼字串測試

- 讀取原始碼檔案的測試共 43 個檔案（搜尋 `String(contentsOf`、`contentsOfFile`、`repositoryRoot` 等），其中 `contains(` 約 1,072 處。這是粗略上限，含少數不是檢查原始碼的 `contains`。**程式碼**
- T4b 的實際情況：搬動程式碼後，[T4b 報告](../../testing/reports/2026-12-10-inspector-shell.md) 的改寫表列出 10 列、12 個測試方法，全部因字串位置改變而失敗，行為沒變。
- 建議：不要一次全改。每個重構任務的第一個提交，先把**會被它碰到的**字串測試改成行為或型別契約測試。`EditorSession` 拆分前，先處理指向 `EditorSession.swift` 的字串測試。

---

## 4. 已知未完成項目

### 4.1 CURRENT.md 的 `NOT RUN`、`FAIL`、`BLOCKED`

| 狀態 | 項目 | 誰能處理 |
| --- | --- | --- |
| `NOT RUN` | T4b Mac／iPad inspector 人工目視比對 | 使用者，或 AI 截圖比對（Mac 用 computer use；iPad 用 Git 外 XCUITest） |
| `NOT RUN` | T4a 人工目視、實體 iPad 操作 | 同上 |
| `NOT RUN` | T1／T3 實體 iPad 拖動手感與記憶體峰值，Mac 前景拖動，T1 Instruments 擷取 | AI 可用 XCUITest + `devicectl` 量測數字；「手感」需使用者 |
| `NOT RUN` | T2 Shift 跨頁範圍、排序與評分篩選切換、實體 iPad | Mac 部分 AI 可在 20,000 張合成圖庫補驗，但先前背景自動化送不出 Shift 修飾鍵點擊，可能需要前景操作；實體 iPad 另需 XCUITest |
| `NOT RUN` | Mac 大型圖庫次要項目（首批縮圖、切換來源、方向鍵、選取錨點、空圖庫） | AI |
| `NOT RUN` | PR #44 XMP 確認匯入後結果畫面、iPad 模擬器 | AI（模擬器需使用者授權） |
| `NOT RUN` | IPAD-F2 從唯讀 SD 卡批次匯出全解析度並量記憶體 | 需 USB-C Hub 同時接卡與 Mac |
| `NOT RUN` | IPAD-F3 實體 iPad 拖遮罩把手與筆刷 | 使用者手部操作，或 XCUITest |
| `FAIL` | Lightroom Gate 2 正式 neutral 4/4、獨立 hold-out | 缺 Git 外的私人 reference，下一輪隔離 `BLOCKED` |
| `NOT RUN` | Lightroom XMP effect／final、像素對等 | 依賴 Gate 2 |
| `BLOCKED` | Pencil 平移、實體鍵盤數值與注音、VoiceOver 筆刷、B1 中斷筆劃、Pencil 效能、灰卡色差、PR #2 受控四色滴管、AI-F1 實機複驗、ChatGPT 候選登入 | 需實體配件、私人素材或使用者本人 |

### 4.2 待使用者決定

| 決定 | 選項 | 建議 |
| --- | --- | --- |
| App 版本號 | (a) 維持 0.1.1：不必重建，但版本號落後兩個里程碑；(b) 改 0.3.0：與路線圖一致，需改 `Package.swift` 等並依 D-011 重建安裝兩端；(c) 改 0.2.0：只對齊已驗收的 0.2.0 | (b)。之後回報與驗收紀錄較不易混淆 |
| W4 AI 天空模型與授權 | (a) 先用 Apple DETR 做對照；(b) 直接投入自訓 U²-NetP；(c) 兩者並行。另需決定是否要求訓練影像權利可追溯 | (a)，同時決定是否投入自訓 |
| AI 天空的架構細節 | 遮罩存入 sidecar 或每次重算；無天空或低信心時的處理；細化只在預覽或匯出也做（[天空調查](../../reference/2026-12-10-ai-sky-model-survey.md) 第 5 節） | 在 #3 spike 前決定 |
| 放射狀雙色漸層 | (a) 延後；(b) 定義第二色覆蓋區與外緣羽化後實作 | (a)，線性已涵蓋天空壓暗、地景暖化等主要用途 |
| 單一遮罩不透明度平方（50% 只混約 25%） | (a) 維持：既有編輯外觀不變，但滑桿數值與實際混合不符；(b) 修正並以文件版本號保留舊編輯外觀；(c) 修正並接受舊編輯外觀改變 | (b)。這也影響新的 `.sky` 單一元件遮罩 |
| 色標是否寫入 XMP sidecar | (a) 寫入，可與 Lightroom 互通；(b) 只存 App 內 | (a)，做 #9 前決定 |
| `codex/chatgpt-subscription-design` 去留 | 凍結、續做或關閉（漂移評估建議凍結） | 依漂移評估凍結 |
| Lightroom Gate 2 | 需使用者提供 Git 外的私人 reference | 不急，不影響 D-017 五項功能 |
| SD 卡與 USB-C Hub gate | 需要使用者準備硬體 | 有 Hub 時一次補完 IPAD-F2 與 AI-F1 |
| AI 速度上限最終值 | 暫定 Mac 0.5 s、iPad 1 s | 用暫定值當 #3 的量測門檻；#3 的實測是定案依據，不是前置 |

---

## 5. 優先排序：下一批 10 項

大小：S＝1 天內、M＝2–5 天、L＝1 週以上。代理分工：Claude 撰寫；agy 或 Muse 審查；Codex 有額度時可接手的另註。

| # | 任務 | 價值 | 大小 | 風險 | 依賴 | 代理分工 | 需使用者決定 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | **決策批次**：4.2 表內的版本號、W4 模型路線、天空架構細節、不透明度平方、放射雙色、色標寫入 XMP | 解鎖 #2b、#3、#9、#10；成本最低 | S | 低 | 無 | Claude 整理選項；使用者決定 | 全部 |
| 2 | **0.3.0 版本號落地**（若 #1 選 b）：改版本、依 D-011 重建並安裝 Mac 與 iPad | 版本與路線圖一致 | S | 低 | 1 | Claude | 無 |
| 3 | **AI 天空 spike**：Apple DETR `F16P8` 離線推論，在 M1 iPad 與 Mac 計時，輸出遮罩特性（解析度、邊緣） | 確認能否達到暫定上限、是否必須自訓；決定細化管線的設計 | M | 中（模型大小、授權） | 1（模型路線） | Claude 撰寫；Codex 可接 Core ML 轉換 | 無（速度上限是產出） |
| 4 | **AI 降噪模型與授權調查（R2）** | D-017 另一項必要功能；L 級工作的前置，延後會壓縮 0.4.0 時程 | S | 低（僅文件） | 無 | Codex 或 Claude 調查；agy 審查 | 無 |
| 5 | **AI 天空 A：`.sky` 種類 + 讀取內嵌天空遮罩** | 與模型無關，先建立資料模型與 UI；對 ProRAW／HEIC 立即生效（使用者常用的 Sony ARW 沒有內嵌遮罩，需等模型） | M | 中 | 1（天空架構、不透明度平方） | Claude 撰寫；agy + Muse 審查 | 無 |
| 6 | **補實機與效能量測**：M1 iPad 拖動幀率與記憶體峰值（T1／T3）、Mac 冷啟與縮圖解碼、開 RAW 是否重複解碼、內嵌預覽讀取時間、20,000 張切換排序與篩選的等待 | 把第 2 節的推測變成數字；#7、#10 的前置 | M | 低 | 實體 iPad 連線 | Claude 以 Git 外 XCUITest 量測；Codex 可寫量測腳本 | 無（手感評分需使用者） |
| 7 | **RAW 冷開首幀**：先排除重複解碼，必要時再評估內嵌預覽 | 單張 RAW 實測 0.28–0.48 s | M | 中（內嵌預覽在已編修照片上色調錯誤） | 6 | Claude 撰寫；agy 審查 | 無 |
| 8 | **字串測試轉換第一批**：指向 `EditorSession.swift`、預設集、匯出檔的字串測試改為行為測試 | #9、後續拆分與共用的前置 | S–M | 低 | 無 | Codex 適合（機械式、可平行）；Claude 審查 | 無 |
| 9 | **裁切拖動數學共用**：把 `CropDragMath` 移到共用模組，iPad 改用；對齊兩端鎖定比例行為 | 兩端行為不一致是實際使用者可感的差異；範圍小 | S | 中（iPad 裁切手感改變） | 8（相關字串測試） | Claude 撰寫；Muse 審查 | 無 |
| 10 | **挑片工作流程**：色標 + 多張照片 2-up 比較 | 最常用的 Lightroom 加分功能 | M | 低–中（XMP 互通） | 1（色標寫入 XMP） | Claude 撰寫；agy 審查 | 無（已在 #1） |

排在 10 項之外：

- **AI 天空 B：全解析度細化管線與模型接入**：L 級（路線圖估 2–4 週）。`LocalAdjustmentRenderer` 在 `GeometryRenderer` 後同步執行，沒有來源座標映射與遮罩快取，需新增。設計依 #3 的模型輸出而定，因此排在 #3、#5 之後。
- **`EditorSession` 拆檔**：M，依賴 #8。收益見 3.2，排在 AI 天空 A 合併之後以避免衝突。
- **預設集資料層共用**、**Mac 兩張匯出表單合併**：各為 M，分開做。主要收益是行為一致，刪碼有限。
- **大型圖庫記憶體**：要降低約 140 MiB 需移除 Mac 的全量 `LibraryViewModel.photos`，並重做全選、Shift 範圍、底片列與上一張／下一張，[產品缺口清單](../specs/2026-12-03-product-gap-backlog.md) 估為 L。先看 #6 的量測再決定。
- **AI 降噪實作（0.4.0）**：L 級，等 #4 調查與 AI 天空完成。
- **LrC 16 新功能（見 1.10）**：對焦點讀取調查（S）建議併入 #10 挑片流程之前做；向量示波器（S–M）可隨時交給 Codex；光暈（M）與自動臉部瑕疵移除（M–L）排在 AI 天空與降噪之後。
- **批次複製匯入、IPTC 版權、智慧收藏集、圖庫備份、自動色調、歷史清單**：加分項，依使用頻率再排。
- **補 `NOT RUN` 的目視與互動驗收**：可和 #6 同一輪實機作業一起做。

### 建議的執行順序

1. 可立即並行：#1（決策）、#4（降噪調查）、#6（量測）、#8（測試轉換）。
2. #1 決定後：#2、#3、#5 並行。
3. #6 完成後：#7。#8 完成後：#9。
4. #10 是排程偏好而非硬依賴：建議排在 #5 合併之後，避免同時改圖庫與遮罩的詮釋資料。

---

## 審查紀錄

第一版（`fabd528`）經 Antigravity `agy` 唯讀審查與 Muse 審查。Claude 逐項對照原始碼與報告後修正。

| 來源 | 項目 | 處理 |
| --- | --- | --- |
| agy B1 | 裁切數學並未共用（iPad 是 `private enum PadCropDragMath`，行為不同） | 屬實。改寫 3.1，新增排序 #9 |
| agy B2 | 白平衡放手不再等 120 ms | 屬實（`settlePreviewImmediately: true`）。改寫 2.1 |
| agy B3 | T4b 失敗數與報告不符 | 改引報告的改寫表（10 列、12 個測試方法） |
| agy B4 | T3 數字取自審查修正前的 `475b21b` | 改用最終受驗提交 `810f231` 的數字 |
| agy B5 | 匯出 GPS 政策不存在；iPad 匯出沒有命名範本與浮水印 | 屬實。改寫 1.3、1.7、3.1 |
| agy B6、Muse SF3、NIT4 | AI 天空 A 範圍過大、依賴未列 | 拆成 #3 spike、#5 `.sky` 與內嵌遮罩，細化管線另列 L 級 |
| agy SF1 | 圖庫數字、Debug 量測、記憶體歸屬、#10 描述與大小 | 改寫 2.1；圖庫記憶體移出前 10，標 L |
| agy SF2 | 只引 JPEG 記憶體 | 補 TIFF 數字，餘裕改為 1.77 倍 |
| agy SF3 | `LibraryViewModel` 組成猜錯 | 改為實際組成 |
| agy SF4 | 冷開只量一張、可能重複解碼；DETR 裝置非 M1、輸入固定；`EditorSession` 搬檔後仍大 | 改寫 2.1、2.2、3.2；#7 改為先排除重複解碼 |
| agy SF5、Muse SF1 | 前 10 缺 AI 降噪調查 | 新增 #4 |
| agy SF5 | 缺版本號落地、ChatGPT 候選決定 | 新增 #2 與 4.2 列 |
| agy SF6 | 已有專注模式與單張前後對照 | 1.2 改為「多張照片」比較才缺 |
| Muse SF2 | 速度上限與 spike 互為前置 | 速度上限改為 #3 的產出 |
| Muse SF4 | #6 量測範圍未涵蓋 #7、#10 的前置 | #6 補上重複解碼、內嵌預覽、排序切換，改為 M |
| Muse SF5 | 色標 XMP 決定不在 #1 | 併入 #1 |
| Muse SF6 | DETR 1,224 ms 不是 M1 | 同 agy SF4 |
| Muse NIT1 | 缺批次同步列 | 新增 1.9 |
| Muse NIT2 | 決策表缺對照選項 | 4.2 每列改列選項 |
| Muse NIT3 | 執行順序與依賴欄不一致 | 標明 #10 為排程偏好 |
| agy NIT1–5 | 遮罩列舉、`NOT RUN` 遺漏、證據標記、iPad 單檔匯入與內建範圍、sidecar 原子寫入、MARK 名稱 | 已修 |
