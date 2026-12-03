# LumaHarbor 產品缺口與 0.2.0 建議範圍

日期 2026-12-03。盤點基準為 `origin/main` 的 `230ce362c49961b86194b364690b35331a188d97`，已部署產品為 `e7a2ca4` 的 0.1.0（build 4）。狀態依程式碼及既有報告判定。本次只盤點，優先順序與實作由使用者決定。

S 為單一可驗證的小改動，M 為需跨模組或硬體驗收的功能，L 為需要獨立設計或分階段的工作。估計涵蓋實作和驗收。P0 是建議列入下一版的工作，P1 是有價值的後續項目，P2 是需要先驗證或可延後的方向。

## P0

### iPad 編輯快照持久化

- **現況與證據**　iPad 檢閱器已掛載快照面板。它使用的 `PhotoDocumentEditor` 只注入調整值讀寫，`EditorSession.persistSnapshots` 在沒有寫入回呼時直接返回。Mac 的服務已有快照讀寫。iPad 建立後關閉及冷啟重開的實際持久化仍待驗證。 [iPad 檢閱器](../../../Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadInspectorHost.swift) · [文件編輯器](../../../Sources/EditorCore/PhotoDocumentEditor.swift) · [快照寫入入口](../../../Sources/EditorCore/EditorSession.swift) · [Mac 服務](../../../Sources/LumaHarborApp/AppServices.swift)
- **價值與工作量**　M。確保使用者可依賴快照保留並恢復不同編輯版本。
- **依賴與風險**　沿用 Sidecar v5 與原子寫入，連通 iPad 快照讀存。用同一張合成 RAW 驗證建立、還原、重啟和刪掉最後一個快照，檢查快速切圖不會寫到錯誤文件。

### 色彩與相機支援

- **現況與證據**　RAW 實際支援由作業系統的 `CIRAWFilter` 判定。副檔名清單用於掃描，Sony ARW 與合成 DNG 有既有驗測。Lightroom neutral 4/4 和獨立 hold-out 均為 `FAIL`，校正產物未接納，Adobe renderer 預設關閉。 [RAW 解碼器](../../../Sources/RawProcessingCore/Decoding/CoreImageRawDecoder.swift) · [RAW fixture 測試](../../../Tests/LumaHarborIntegrationTests/RawFixtureTests.swift) · [實機 DNG 報告](../../testing/reports/2026-11-28-mac-ipad-input-legibility.md) · [Lightroom Gate 2](../../testing/reports/2026-09-19-lightroom-neutral-raw-baseline-v1.md)
- **價值與工作量**　M。使用者可以事先知道哪些機身與 RAW 檔能可靠開啟、調白平衡及匯出。
- **依賴與風險**　先由使用者選定優先相機，備妥可用於驗收的 RAW 與受控色彩資料。記錄機身、作業系統、預覽和 16-bit TIFF 匯出，明列不支援或尚未驗證的組合。Adobe 色彩對等是後續 L 級工作，獨立保留合格 16-bit paired reference 和 hold-out gate。

### 大型圖庫效能

- **現況與證據**　iPad 已有 SQL 分頁和 100 筆 × 3 頁的記憶體視窗。Mac 逐頁查詢，但 `runVisibleQuery` 會累積整批 `visiblePhotos`。既有 10,000 筆合成 SQLite 測試涵蓋分頁，首頁 p95 門檻為 250 ms；複合篩選另有 1,000 筆測試。真實 RAW 冷啟、縮圖、搜尋排序、捲動、記憶體與來源重連的端到端大型圖庫結果待補。 [iPad 圖庫狀態](../../../Sources/EditorCore/LibraryBrowserSession.swift) · [Mac 圖庫查詢](../../../Sources/LumaHarborApp/ViewModels/LibraryViewModel.swift) · [效能預算測試](../../../Tests/PhotoLibraryCoreTests/LibraryPerformanceBudgetTests.swift) · [多來源圖庫實機報告](../../testing/reports/2026-08-26-ipad-multi-source-library.md)
- **價值與工作量**　M，限量測雙端並修一項優先瓶頸。若 Mac 需要全面改成有界分頁，另估 L。可改善大量匯入後的首次瀏覽、查找與反覆切換。
- **依賴與風險**　一份可重現的樣本集，涵蓋本機與外接來源，記冷暖狀態、p95 及峰值記憶體。保留排序、選取、分頁及重連正確性，避免只優化單次 SQL 查詢。

## P1

### Mac 與 iPad 編輯同步

- **現況與證據**　兩端共用 Sidecar v5。Mac 使用來源圖庫的 sidecar，iPad 單張編輯使用本機 `PhotoDocumentStore` 的文件 UUID。iPad 已驗收同一視窗跨照片貼上與單次復原。未找到雙端自動同步、共同照片識別及衝突處理流程。 [Sidecar v5](../../../Sources/PhotoLibraryCore/Sidecar/PhotoSidecar.swift) · [Mac 儲存服務](../../../Sources/PhotoLibraryCore/Service/PhotoLibraryService.swift) · [iPad 文件儲存](../../../Sources/PhotoLibraryCore/Documents/PhotoDocumentStore.swift) · [跨照片驗收](../../testing/reports/2026-11-28-mac-ipad-input-legibility.md)
- **價值與工作量**　M 可先驗證手動雙向交接；L 為自動同步。完成後可在 iPad 調完再到 Mac 接手，帶著遮罩、快照和其他編輯值。
- **依賴與風險**　先修 iPad 快照保存，決定權威儲存位置、照片比對、schema 相容、離線重連與雙端同時修改的衝突處理。驗證原檔與舊 sidecar 可保全，並能辨識任何未對應的編輯值。

### iPhone 版

- **現況與證據**　2026-09-17 已有 Universal app 行動編輯器規格，iPad 檢閱器來源整併已有驗證。Xcode 的 `TARGETED_DEVICE_FAMILY` 仍為 2，App Playground 設定仍為 `.pad`，未找到 iPhone 容器或產品驗收。 [iPhone 規格](2026-09-17-cross-device-workspace-and-iphone-editor-design.md) · [iPad 整併驗測](../../testing/reports/2026-09-17-ipad-inspector-source-consolidation.md) · [Xcode 裝置設定](../../../Apps/LumaHarborPad.xcodeproj/project.pbxproj) · [App Playground 設定](../../../Apps/LumaHarborPad.swiftpm/Package.swift)
- **價值與工作量**　L。可在手機開 RAW、做主要調整並匯出。先完成共享檢閱器內容，再做手機容器。
- **依賴與風險**　沿用已核准首版邊界，局部遮罩以唯讀摘要呈現且能保留。驗證窄畫布、記憶體、最大字級、匯入及儲存相容；自動同步另外規劃。

### ChatGPT 照片分析

- **現況與證據**　僅有 Mac 單張候選。分支 `codex/chatgpt-subscription-design` 基準 `f416fec`，產品 `712dcdf`，驗測報告 HEAD `236d12f`，均未合入主線。候選含確認後傳送去除來源中繼資料的縮圖、曝光等五欄建議及單次復原。帳號、傳輸及套用的測試使用合成資料或 stub。真實登入、方案與模型接受圖片、完整 RAW 操作及六張樣本品質仍為 `NOT RUN`。候選程式為 `712dcdf:Sources/PhotoAnalysisCore/` 與 `712dcdf:Sources/LumaHarborApp/PhotoAnalysis/`，原報告可用 `git show 236d12f:docs/testing/reports/2026-10-25-chatgpt-photo-analysis.md` 查閱。
- **價值與工作量**　M 先核實真實流程，正式整合依結果重估。可提供可預覽、可撤回的起始修圖建議。
- **依賴與風險**　取得使用者明確同意後，以受允許帳號、可用模型與非敏感測試照驗證；核對照片外傳提示、錯誤、取消、帳號變動、資料範圍和主線衝突。服務尚未驗證，先保留獨立候選。

### 公開散布與外部測試

- **現況與證據**　Mac 有 Developer ID、Hardened Runtime、notarization、staple、Gatekeeper 與校驗腳本。build 4 已本機安裝與啟動，Mac 使用 ad-hoc、iPad 使用開發簽署。未找到已完成的 Apple 公證產物或 TestFlight 外部上傳、邀請及首啟證據。 [Mac 封裝腳本](../../../Scripts/package-mac-release.sh) · [小組 Alpha 指引](../../testing/beta/SMALL_GROUP_ALPHA.md) · [部署狀態](../../coordination/CURRENT.md)
- **價值與工作量**　M，加上 Apple 審核等待。可讓外部測試者用可追溯的正常安裝流程取得經驗證版本。
- **依賴與風險**　需要 Apple Developer／App Store Connect 角色、合適簽署憑證、Beta 發送對象與隱私資訊。Mac 從已公證的封裝做 Gatekeeper 及乾淨電腦首啟，iPad 從外部邀請驗證安裝與啟動。

### 六種機器輔助翻譯

- **現況與證據**　八語資源已有鍵、空白值與格式等自動檢查。日文、韓文、簡體中文、德文、法文、西班牙文仍待母語審校。德文有部分 iPad 大字級實測，未涵蓋六語完整視窗與使用流程。 [八語測試](../../../Tests/LumaHarborAppTests/EightLanguageLocalizationGateTests.swift) · [人工驗收缺口](../../coordination/PHASE5_RC_VERIFICATION.md) · [iPad 大字級報告](../../testing/reports/2026-11-28-mac-ipad-input-legibility.md)
- **價值與工作量**　L，可按語言平行做。提高修圖術語、存檔／匯出、隱私與錯誤訊息的理解度。
- **依賴與風險**　母語審閱者、術語表、長字串與 VoiceOver 情境。先審安全敏感與常用字串，再驗雙平台窄窗和最大字級，避免機翻在檔案處理上誤導使用者。

### iPad 實體輸入與畫布驗收

- **現況與證據**　一般觸控、部分 VoiceOver 選取／預覽、遮罩保存與復原已有實機驗測。這輪 VoiceOver 手指直通繪製／擦除、實體鍵盤 Return／Esc 仍待補測。PR #2 另保留實體 Pencil 與未完成的真機效能 gate。 [iPad build 4 交接](../../coordination/2026-12-03-ipad-narrow-build-4-handoff.md#待補測) · [筆刷效能報告](../../testing/reports/2026-10-07-brush-preview-performance-fix.md#gate-狀態)
- **價值與工作量**　S 為兩項既定手動驗收，發現問題另估。搶救真實輸入無法操作或意外提交的案例。
- **依賴與風險**　已配對 iPad、實體鍵盤、熟悉 VoiceOver 的測試者及合成 RAW。保持與原通過案例分開記錄，避免把程式模擬輸入當成實際手勢或實體按鍵。

### XMP 預設互通

- **現況與證據**　已有 XMP 預設讀寫與欄位能力表，區分可來回及單向匯入，另有 XMP pipeline 驗證。跨產品預設應用與最終視覺一致性仍受欄位支援及 Adobe renderer Gate 2 限制。 [XMP 能力表](../../../Sources/PresetCore/XMP/XMPFeatureCapability.swift) · [XMP 驗測報告](../../testing/reports/2026-09-17-lightroom-xmp-application-fix.md)
- **價值與工作量**　M。讓使用者知道匯入、重新匯出後哪些調整可用，哪些欄位只能保留或無法對等。
- **依賴與風險**　採用有權使用的代表性 XMP，以可來回、近似、保留或無效欄位分別驗證，並明示結果，避免把解析成功當成影像一致。

## P2

### 本機 Core ML 降噪

- **現況與證據**　目前有降噪調整，渲染使用 Core Image 降噪。未在主線找到 Core ML 降噪模型、對應推論或編輯入口。 [降噪模型](../../../Sources/RawProcessingCore/Model/NoiseReduction.swift) · [渲染管線](../../../Sources/RawProcessingCore/Pipeline/AdjustmentPipeline.swift)
- **價值與工作量**　L，技術驗證可先限 M。改善高 ISO RAW 的細節、色噪與平滑度。
- **依賴與風險**　可散布模型與授權、合格高 ISO 樣本、Mac／iPad 的記憶體與熱負載預算，及可取消的預覽和原尺寸匯出。要防止細節被抹平、色偏及預覽與匯出不一致。

### 生成式移除

- **現況與證據**　已有修復點、仿製及去紅眼等局部工具。現行修復／仿製使用同張影像的像素，未找到生成式填補工作流。 [局部渲染器](../../../Sources/RawProcessingCore/Pipeline/LocalAdjustmentRenderer.swift) · [專業編輯範圍](2026-09-10-professional-editing-completion-design.md)
- **價值與工作量**　L。處理複雜背景上的物件移除。
- **依賴與風險**　需決定本機或服務架構、授權、可重現品質樣本、填補結果的版本保存與復原；若用外部服務，另要評估實際傳輸、隱私提示及等待／取消行為。

### HDR 合成

- **現況與證據**　已有單影像 RAW 渲染及 TIFF 等匯出。現行規格排除多張 HDR merge，未找到包圍曝光選片、對齊、去鬼影或融合。 [專業編輯範圍](2026-09-10-professional-editing-completion-design.md) · [匯出管線](../../../Sources/RawProcessingCore/Export/PhotoExporter.swift)
- **價值與工作量**　L。合併不同曝光，兼顧高光與陰影。
- **依賴與風險**　包圍曝光素材、對齊和動體測試、融合後色彩與輸出定義、產生新文件時的原檔保護，以及峰值記憶體控制。

### 全景合成

- **現況與證據**　已有單影像幾何修正。現行規格排除全景 merge，未找到多張匹配、投影及接縫混合的工作流。 [幾何渲染器](../../../Sources/RawProcessingCore/Pipeline/GeometryRenderer.swift) · [專業編輯範圍](2026-09-10-professional-editing-completion-design.md)
- **價值與工作量**　L。支援多張接片並保留較大的視角與像素量。
- **依賴與風險**　需要代表性重疊照片、鏡頭畸變及移動物體素材，還有記憶體上限與失敗回復。要能辨識低重疊、接縫錯位與邊緣裁切。

## 建議 0.2.0 只做這三項

1. **iPad 快照保存與重開**。補齊現有面板的儲存路徑，驗證快照建立、復原、刪除及重啟。
2. **原生 RAW 相機與色彩驗收**。按優先機型公布已驗證範圍，涵蓋解碼、白平衡、預覽與原尺寸匯出。Adobe renderer 繼續遵守 Gate 2。
3. **大量圖庫瀏覽**。用同一份代表性圖庫量測 Mac／iPad 的冷啟、搜尋、捲動與記憶體，解決第一個可重現的高影響瓶頸。

需要使用者選定優先相機和可供驗收的圖庫。若 0.2.0 的首要目標改為外部 Beta，請決定要以公開散布取代哪一項。其餘缺口保留在 backlog，兩項 iPad 手動驗收依既有安排延後。
