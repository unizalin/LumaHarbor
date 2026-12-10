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
| 從記憶卡「複製並匯入」到指定資料夾、匯入時改名、第二份備份 | 未找到。來源皆為原地讀取。**程式碼** | 加分。若使用者習慣 Lightroom 的「拷貝」匯入，每次拍完都會用到；現行「把資料夾加為來源」可先替代 |
| 連線拍攝（tethering） | 無 | 略過 |

### 1.2 篩選（culling）

| 項目 | 現況（證據） | 分類 |
| --- | --- | --- |
| 星等 0–5、留用／排除旗標 | 已有，Mac 快捷鍵 0–5、P、X、U 在 `LumaHarborCommands.swift`。**程式碼** | — |
| 色標（紅黃綠藍紫） | 未找到 `colorLabel` 類型。**程式碼** | 加分 |
| 比較檢視（2-up）／篩選檢視（survey）、全螢幕快速瀏覽 | 未找到。**程式碼** | 加分。挑片量大時最省時間 |
| 堆疊（stacks） | 未找到 | 略過 |

### 1.3 星等、關鍵字與詮釋資料

| 項目 | 現況（證據） | 分類 |
| --- | --- | --- |
| 關鍵字 | 已有。**程式碼** | — |
| IPTC 版權、作者、說明 | 未找到 `IPTC`、`copyright` 欄位。匯出只有 EXIF／GPS 保留政策。**程式碼** | 加分。對外發布照片時常用 |
| 收藏集、智慧收藏集 | 未找到 `smartCollection`。圖庫只有篩選與排序。**程式碼** | 加分 |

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
| 線性、放射、筆刷、亮度範圍、顏色範圍、主體、背景、增加／減去／交集 | 已有（`LocalMaskKind`）。線性雙色漸層與局部分離色調已併入（PR #58）。**程式碼** | — |
| 天空遮罩 | `LocalMaskKind` 沒有 `.sky`。[天空調查](../../reference/2026-12-10-ai-sky-model-survey.md) 第 4 節已提出接入設計。**程式碼** | **必要**（D-017 五項之一） |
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
| JPEG／PNG／TIFF／HEIC、縮放、命名範本、浮水印、EXIF／GPS 政策、批次佇列 | 已有。**程式碼** | — |
| 匯出時寫入版權與作者 | 未找到 | 加分（同 1.3） |
| 發布服務（Flickr 等） | 無 | 略過 |

### 1.8 圖庫目錄與備份

| 項目 | 現況（證據） | 分類 |
| --- | --- | --- |
| 預設集備份 | 已有，`PresetBackupArchive`。**程式碼** | — |
| 調整資料的安全寫入 | 已有，`PhotoDocumentStore` 以原子寫入，衝突時保留 `.backup` 檔。**程式碼** | — |
| 整個圖庫（評分、關鍵字、調整、快照）一鍵備份與還原 | 未找到。**程式碼** | 加分。資料分散在 sidecar 與 App 文件，換機或重灌容易遺漏；Lightroom 有定期目錄備份 |

**小結：** 必要缺口只剩 D-017 的 **AI 天空** 與 **AI 降噪**。其餘都是加分項，最常用的是挑片相關（色標、比較檢視）與「複製匯入」。

---

## 2. 效能空間

### 2.1 已量測的問題

| 問題 | 數字 | 來源 |
| --- | --- | --- |
| Mac RAW 冷開首幀慢 | T3 後實拍 RAW-A 首幀：曝光 413.3 ms（其中 `rawDecode` 411.8 ms），白平衡 284.4 ms（`rawDecode` 283.3 ms）。後續幀已降到約 1 ms | [T3 報告](../../testing/reports/2026-12-10-preview-fluency-2.md) 實拍 RAW 表 |
| 白平衡拖動近似的色偏 | RAW-A 色溫 −20 時 RGB 通道 p95 差 40／255，放手後 settle 120 ms 才校正 | [T3 報告](../../testing/reports/2026-12-10-preview-fluency-2.md) |
| Mac 大型圖庫完整結果慢、記憶體隨規模成長 | 50,000 筆首批約 40 ms，完整結果中位數約 5.2–5.5 s；記憶體峰值 10,000 筆約 42 MiB、50,000 筆約 140 MiB | [Mac 大型圖庫報告](../../testing/reports/2026-12-09-mac-large-library-query.md) |
| iPad JPEG 匯出記憶體 | 10 次峰值 655.17–670.42 MiB，上限 1,536 MiB，已 `PASS`，餘裕約 2.3 倍 | [C1 報告](../../testing/reports/2026-12-05-0.2.0-c1-fixes.md) |

說明：

- 冷開首幀幾乎全部花在 `rawDecode`。常見做法是先顯示 RAW 內嵌的 JPEG 預覽，背景解碼完成後再換。這是**推測**的改善方向，需先在 Mac 與 M1 iPad 量測內嵌預覽的讀取時間。
- 圖庫 5–6 s 的完整結果不擋首批顯示，使用者主要在捲到底或切換排序時感受到。是否值得優化，要先補量「切換排序與篩選」的實際等待（目前 `NOT RUN`）。

### 2.2 尚未量測（只有推測）

| 項目 | 狀態 | 推測 |
| --- | --- | --- |
| M1 iPad 拖動滑桿手感、預覽幀率、記憶體峰值（T1、T3） | `NOT RUN` | T3 的 Mac 數據不一定能套用；M1 的 GPU 與記憶體頻寬較小，半解析度拖動應有幫助，但未證實 |
| Mac 前景拖動、Instruments 擷取 | `NOT RUN` | — |
| Mac 冷啟動 App、縮圖解碼、格狀檢視繪製（20,000／50,000 張） | `NOT RUN` | 首批降到 40 ms 後，縮圖解碼可能成為新的瓶頸 |
| iPad 大型圖庫捲動 | `NOT RUN` | iPad 已共用 `LibraryQueryEngine`（PR #51），但未以大型圖庫實測 |
| AI 天空在 M1 iPad 的速度 | 未開始 | 調查引用 Apple 公開數據：DETR `F16P8` 在 iPad Pro 第 4 代約 1,224 ms，**超過**路線圖暫定的 iPad 1 秒上限，因此需要更小的模型或降解析度推論 |

**結論：** 先**補量測**，再決定優化哪一項。已量測且明顯可感的只有 RAW 冷開首幀約 0.3–0.4 s。

---

## 3. 程式碼健康度

### 3.1 Mac／iPad 仍重複的部分

T4b 後 inspector 外殼已共用。其餘成對的實作（`wc -l`）：

| 區塊 | Mac | iPad | 判斷 |
| --- | --- | --- | --- |
| 預設集瀏覽與管理 | `PresetBrowserView` 545 + `PresetLibraryViewModel` 616 | `PadEditorPresetViews` 627 + `PadPresetLibrary` 267 | 重複最多。資料層（列表、搜尋、群組、匯入匯出）可抽到共用 view model，視圖各自保留 |
| 匯出表單 | `BatchExportSheet` 314 + `ExportSheet` 258 | `PadEditorExportViews` 275 | 表單欄位（格式、尺寸、命名、浮水印、詮釋資料）可共用，檔案選擇器保留各平台 |
| 裁切疊圖 | `CropOverlayView` 144 + `CropDragMath` 109 | `PadCropOverlayView` 177（已用 `CropDragMath` 兩處） | 數學已共用，剩餘重複小，優先度低 |
| 圖庫狀態 | `LibraryViewModel` 1,449 | `LibraryBrowserSession` 533 | 查詢已由 `LibraryQueryEngine`（487）共用。`LibraryViewModel` 仍大，**推測**多數是 Mac 專屬（選取錨點、多視窗），未逐段確認 |

iPad App 目錄共 6,715 行。

### 3.2 大檔案

| 檔案 | 行數 | 判斷 |
| --- | --- | --- |
| `PhotoLibraryService.swift` | 2,681 | 最大，責任集中在圖庫 I/O，拆分風險高、收益不明顯 |
| `EditorSession.swift` | 2,341 | 已用 `// MARK:` 分成 Opening、Editing、iPad brush coverage、Brush gestures、Presets、Snapshots and Professional Preview、WB eyedropper、Preview、Histogram、Saving。可依段落拆成 extension 檔；筆刷與預覽段落最適合先拆 |
| `PhotoDocumentStore.swift` | 2,209 | 持久化核心，暫不動 |
| `LocalAdjustmentsPanel.swift` | 1,625 | T4b 刻意不動；等放射雙色等決策定案後再整理 |
| `PhotoDocumentEditor.swift` | 1,584 | — |

`EditorSession` 拆分建議：第一步只把段落搬到 `EditorSession+Brush.swift`、`EditorSession+Preview.swift` 等 extension 檔，不改型別與行為；之後再考慮抽子物件。

### 3.3 阻擋重構的原始碼字串測試

- 讀取原始碼檔案的測試共 43 個檔案（搜尋 `String(contentsOf`、`contentsOfFile`、`repositoryRoot` 等），其中 `contains(` 約 1,072 處。這是粗略上限，含少數不是檢查原始碼的 `contains`。
- T4b 的實際情況：搬動程式碼後 11 個測試、21 項失敗，全部因字串位置改變，行為沒變（[T4b 報告](../../testing/reports/2026-12-10-inspector-shell.md)）。
- 建議：不要一次全改。每個重構任務的第一個提交，先把**會被它碰到的**字串測試改成行為或型別契約測試。`EditorSession` 拆分前，先處理指向 `EditorSession.swift` 的字串測試。

---

## 4. 已知未完成項目

### 4.1 CURRENT.md 的 `NOT RUN`、`FAIL`、`BLOCKED`

| 狀態 | 項目 | 誰能處理 |
| --- | --- | --- |
| `NOT RUN` | T4b Mac／iPad inspector 人工目視比對 | 使用者，或 AI 截圖比對（Mac 用 computer use；iPad 用 Git 外 XCUITest） |
| `NOT RUN` | T4a 人工目視、實體 iPad 操作 | 同上 |
| `NOT RUN` | T1／T3 實體 iPad 拖動手感與記憶體峰值，Mac 前景拖動 | AI 可用 XCUITest + `devicectl` 量測數字；「手感」需使用者 |
| `NOT RUN` | T2 Shift 跨頁範圍、排序與評分篩選切換、實體 iPad | AI 可在 Mac 20,000 張合成圖庫補驗 |
| `NOT RUN` | Mac 大型圖庫次要項目（首批縮圖、切換來源、方向鍵、選取錨點、空圖庫） | AI |
| `NOT RUN` | IPAD-F2 從唯讀 SD 卡批次匯出全解析度並量記憶體 | 需 USB-C Hub 同時接卡與 Mac |
| `NOT RUN` | IPAD-F3 實體 iPad 拖遮罩把手與筆刷 | 使用者手部操作，或 XCUITest |
| `FAIL` | Lightroom Gate 2 正式 neutral 4/4、獨立 hold-out | 缺 Git 外的私人 reference，下一輪隔離 `BLOCKED` |
| `NOT RUN` | Lightroom XMP effect／final、像素對等 | 依賴 Gate 2 |
| `BLOCKED` | Pencil 平移、實體鍵盤數值與注音、VoiceOver 筆刷、B1 中斷筆劃、Pencil 效能、灰卡色差、AI-F1 實機複驗、ChatGPT 候選登入 | 需實體配件、私人素材或使用者本人 |

### 4.2 待使用者決定

| 決定 | 影響 | 建議 |
| --- | --- | --- |
| App 版本號 0.1.1 → 0.3.0 | 改版觸發 Mac 與 iPad 重建安裝；0.3.0 功能已全部合併 | 建議改。版本號落後兩個里程碑，回報與驗收紀錄容易混淆 |
| W4 AI 天空模型與授權 | 自訓 U²-NetP、先用 Apple DETR 對照，或兩者；是否要求訓練影像權利可追溯 | 先做「內嵌天空遮罩 + DETR 離線對照」，同時決定是否投入自訓 |
| 放射狀雙色漸層 | 需定義第二色覆蓋區與外緣羽化 | 可延後，線性已涵蓋主要用途（天空壓暗、地景暖化） |
| 單一遮罩不透明度平方（50% 只混約 25%） | 修正會改變既有編輯的外觀（[T4a 報告](../../testing/reports/2026-12-10-local-color-grading.md) 審查表） | 建議修，但要以文件版本號保留舊編輯外觀，或附變化說明 |
| Lightroom Gate 2 | 需使用者提供 Git 外的私人 reference | 不急，不影響 D-017 五項功能 |
| SD 卡與 USB-C Hub gate | 需要使用者準備硬體 | 有 Hub 時一次補完 IPAD-F2 與 AI-F1 |
| AI 速度上限最終值 | 目前暫定 Mac 0.5 s、iPad 1 s | 在 DETR 實測後再定 |

---

## 5. 優先排序：下一批 10 項

大小：S＝1 天內、M＝2–5 天、L＝1 週以上。代理分工：Claude 撰寫；agy 或 Muse 審查；Codex 有額度時可接手的另註。

| # | 任務 | 價值 | 大小 | 風險 | 依賴 | 代理分工 | 需使用者決定 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | **決策批次**：版本號 0.3.0、W4 模型路線、不透明度平方、放射雙色 | 解鎖第 3 項與後續 UI 整理；成本最低 | S | 低 | 無 | Claude 整理選項；使用者決定 | 全部 |
| 2 | **AI 天空 A**：`.sky` 遮罩種類 + 讀取內嵌天空遮罩 + 全解析度細化管線 | D-017 必要功能的第一段，不需模型即可對 ProRAW／HEIC 生效，並建立模型接入點 | M | 中（遮罩合成與座標映射） | 無 | Claude 撰寫；agy + Muse 審查 | 無 |
| 3 | **AI 天空 B**：Apple DETR `F16P8` 離線推論 spike，在 M1 iPad 與 Mac 計時 | 確認 1 秒上限能否達成，決定是否必須自訓 | M | 中（模型大小、授權） | 1、2 | Claude 撰寫；Codex 可接 Core ML 轉換試作 | 模型路線、速度上限 |
| 4 | **補實機效能量測**：M1 iPad 拖動幀率與記憶體峰值（T1／T3）、Mac 冷啟與縮圖解碼 | 把第 2 節的推測變成數字，避免優化錯地方 | S | 低 | 實體 iPad 連線 | Claude 以 Git 外 XCUITest 量測；Codex 可寫量測腳本 | 無（手感評分需使用者） |
| 5 | **RAW 冷開首幀**：先顯示內嵌 JPEG 預覽，背景解碼後替換 | 已量測 0.3–0.4 s 等待，每開一張都會遇到 | M | 中（替換時閃爍、色彩差） | 4（先量內嵌預覽讀取時間） | Claude 撰寫；agy 審查 | 無 |
| 6 | **字串測試轉換第一批**：指向 `EditorSession.swift`、預設集、匯出檔的字串測試改為行為測試 | 第 7、8 項的前置，降低之後每次重構的成本 | S–M | 低 | 無 | Codex 適合（機械式、可平行）；Claude 審查 | 無 |
| 7 | **`EditorSession` 拆檔**：依既有 `MARK` 段落搬到 extension 檔，不改行為 | 2,341 行降到每檔約 300–500 行，接 AI 天空與降噪時衝突較少 | M | 中 | 6 | Claude 撰寫；Muse 審查 | 無 |
| 8 | **預設集與匯出表單的 Mac／iPad 共用資料層** | 預設集與匯出行為兩端一致；**推測**可刪 300–500 行重複 | M | 中（兩端 UI 回歸） | 6 | Claude 撰寫；agy + Muse 審查 | 無 |
| 9 | **挑片工作流程**：色標 + 2-up 比較檢視 | 最常用的 Lightroom 加分功能，大量挑片時省時間 | M | 低–中（要能和 XMP 互通） | 無 | Claude 撰寫；agy 審查 | 色標是否寫入 XMP sidecar |
| 10 | **大型圖庫完整結果與記憶體**：5.2–5.5 s 的完整查詢改為分頁或增量 | 已量測；圖庫越大越明顯 | M | 中（排序、選取錨點、捲動位置） | 4（先確認實際感受） | Claude 撰寫；Codex 可接（熟悉 PR #43、#51） | 無 |

排在 10 項之外、但已確認要做的：

- **AI 降噪（0.4.0）**：L 級，排在 AI 天空之後。模型選型與授權需另做調查，可沿用天空調查的格式。
- **複製匯入、IPTC 版權、智慧收藏集、圖庫備份、自動色調、歷史清單**：加分項，第 1–10 項完成後再依使用頻率排序。
- **補 `NOT RUN` 的目視與互動驗收**：可和第 4 項同一輪實機作業一起做。

### 建議的執行順序

1. 第 1 項（決策）與第 2、4、6 項可同時開始，彼此不依賴。
2. 第 3、5、7 項等前置完成後接續。
3. 第 8、9、10 項排在 AI 天空第一段合併之後。
