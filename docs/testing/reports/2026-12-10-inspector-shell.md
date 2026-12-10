# T4b：Mac 與 iPad Inspector 共用外殼

- 日期：2026-12-10
- 分支：`claude/t4b-inspector-shell-a66089`
- 基底：`origin/main` `2b22f0b`
- 撰寫：Claude；審查：Antigravity `agy`（唯讀）、Muse（使用者貼上）

## 設計筆記（動手前）

### 比對結果：真正重複的部分

| 區塊 | Mac `InspectorView.swift` | iPad `PadInspectorHost.swift` | 處理 |
| --- | --- | --- | --- |
| 第一層群組標題列 | 自己內嵌一份 chevron／標題／摘要／按鈕（約 100 行，含註解） | 使用共用 `InspectorLevel1DisclosureGroup` | Mac 改用共用元件。元件新增 `trailing` 配件槽（Mac 的收藏星號與動作選單）及 `InspectorLevel1Style`（`.standard`／`.sidebar`），用參數保留 Mac 的置中對齊、無動畫、由宿主畫分隔線 |
| 合併摘要計數 | `summarySections` 的 `reduce` | 同一段 `reduce` | 抽成 `InspectorGroupSummary.combined(_:in:)` |
| 展開狀態 | 私有 `InspectorGroup` enum ＋ `macGroup(for:)` | `Set<InspectorSectionID>` ＋ 兩處 `whiteBalance → hsl` 對應 | Mac 改用 `Set<InspectorSectionID>`；共用 `InspectorSectionExpansionPolicy.hostSection(for:)` 與 `Binding.isExpanded(_:)` |
| 搜尋欄＋清除鈕 | 28 pt 清除鈕、`.plain` | 44 pt 清除鈕、無障礙識別碼 | 抽成 `InspectorSearchField`，差異由 `InspectorShellMetrics.pointer`／`.touch` 決定 |
| 釘選鈕 | 小尺寸控制 | 44 pt 觸控區 | 抽成 `InspectorPinButton` |
| 收藏文字 | 選單內「加入／移除收藏」 | 兩處星號按鈕各寫一次 | 共用 `InspectorFavoriteAction.title(isFavorite:)`；iPad 兩顆星號合為一個私有函式 |
| 區段／領域重設 | `updateAdjustments { resetting(...) }` 與停用條件 | 同一段 | 抽成 `EditorSession.resetInspectorSections(_:)`、`resetInspectorDomain(_:)`、`canResetInspectorDomain(_:)` |

### 保留為平台專屬的部分

- Mac 的分頁列（segmented／可捲動按鈕）、`Reset All`、複製／貼上／同步選單、Info 分頁的中繼資料面板。
- iPad 的 Tools／Adjusted 瀏覽器、子模式選擇器、VoiceOver 焦點交接（遮罩摘要 → Local 標題）、白平衡滴管按鈕（iPad 版本有無障礙尺寸的圖示模式）。
- 捲動與 smart follow：兩邊都「等一次 `Task.yield()` 再 `scrollTo`」，但 iPad 另有 VoiceOver 延遲聚焦與重複請求防護，Mac 有搜尋結果後換分頁。共用的只剩 `hostSection(for:)` 對應，其餘保留在宿主，避免為了共用而引入複雜 adapter。

### 不變的約束

- 不改調整演算法、不碰 `RawProcessingCore`、不重寫 `LocalAdjustmentsPanel`／`AdjustmentSliderRow`。
- 不用 `#if os` 分支；平台差異全由參數（`InspectorLevel1Style`、`InspectorShellMetrics`）傳入。
- 已知唯一的可感知差異：Mac 第一層標題鈕改用共用元件後，會多出 `.isHeader` 特性與「已展開／已收合」無障礙值（iPad 原本就有）。畫面不變。
- 實作中追加：Mac `EditorView.swift` 與 iPad `PadEditorCanvasView.swift` 各有一份完全相同的 `EditorRenderObservedContent`／`EditorHistoryObservedContent`（兩個 inspector 的 Info 頁都用），合併為 `Sources/AdjustmentUI/EditorObservedContent.swift`。
- 實作中追加：iPad 搜尋欄清除鈕與工具列星號改用最小尺寸框（`minWidth/minHeight`）；Mac 清除鈕同理改為最小 28 pt。一般字級下畫面相同；只有 iPad 無障礙大字級時，工具列表格列的星號可超過 44 pt 而不被裁切。

## 提交

| 提交 | 內容 |
| --- | --- |
| `ea38cef` | 新增 `InspectorShell.swift`，`InspectorLevel1DisclosureGroup` 加 `trailing` 與 `InspectorLevel1Style`；Mac `InspectorView` 改用 |
| `ab2b4b3` | iPad `PadInspectorHost` 改用共用外殼；合併兩個 Level 1 建構函式與兩個子模式選擇器；移除未使用的 `unavailablePlaceholder` |
| `e986bb1` | 字串測試改寫為共用元件的行為與合約測試 |
| `cb1f6ff` | 共用 render／history observed-content 包裝；精簡 `InspectorShellMetrics` |

每一步都以 `swift build` 與未簽章 iPad Release 建置確認可編譯。

## 淨行數（`2b22f0b..cb1f6ff`，`git diff --numstat`）

| 範圍 | 新增 | 刪除 | 淨變化 |
| --- | --- | --- | --- |
| 產品碼（`Sources`、`Apps`） | +413 | −467 | **−54** |
| 測試（`Tests`） | +310 | −218 | +92 |

產品碼明細：`InspectorView.swift` −153、`PadInspectorHost.swift` −112、`EditorView.swift` −33、`PadEditorCanvasView.swift` −30、`PadEditorInspectorContainer.swift` 0；新增共用 `InspectorShell.swift` +173、`EditorObservedContent.swift` +31、`InspectorLevel1DisclosureGroup.swift` +70。

測試淨增是因為新增 17 項行為測試，取代原本散在兩個宿主檔的字串比對。

## 改寫的字串測試

| 測試 | 原本比對 | 改為 | 理由 |
| --- | --- | --- | --- |
| `InspectorSharedCatalogContractTests.testInspectorViewExposesASearchFieldBoundToTheSharedModel` → `testInspectorViewHostsTheSharedSearchField` | Mac 檔含 `navigation.searchQuery`、`"Search Adjustments"` | Mac 使用 `InspectorSearchField(..., metrics: .pointer)` | 綁定與標籤已移到共用元件，保留舊字串等於保留重複程式 |
| `testInspectorViewExposesAPinToggle` → `testInspectorViewHostsTheSharedPinButton` | Mac 檔含 `togglePin()`、`isPinned` | Mac 使用 `InspectorPinButton` | 同上；釘選行為由共用元件提供 |
| `testInspectorViewOffersSectionAndDomainResetThroughTheSharedCatalog` | Mac 檔含 `InspectorCatalog.resetting(` | Mac 呼叫 `resetInspectorDomain(domain)`／`canResetInspectorDomain(domain)` | 重設改由共用 `EditorSession` 擴充執行；舊字串只剩註解命中，屬假通過 |
| `testInspectorViewUsesAllSummarySectionsForAVisualGroupReset` | `InspectorCatalog.resetting(actionSectionIDs` | `resetInspectorSections(actionSectionIDs)` | 同上；行為由 `InspectorShellTests.testSectionResetClearsOnlyTheBundledSectionsAsOneUndoableEdit` 驗證 |
| `testLevel1ExpandedContentIsIndentedRelativeToItsOwnHeader`、`testLevel1HeaderRowHasAFullHitTargetAtTheMinimumRowHeight`、`testLevel1TitleFontIsAppliedUnconditionallyAndUsesTheSharedSize` → `testInspectorGroupUsesTheSharedLevel1ComponentWithMacSidebarChrome` | 解析 Mac 內嵌標題列的版面細節 | Mac 走共用 `InspectorLevel1DisclosureGroup`、`style: .sidebar`、動作選單在 `trailing` 槽 | 版面細節移到共用元件，改由新檔 `InspectorLevel1DisclosureGroupContractTests` 對共用元件檢查一次，平台差異以 `InspectorLevel1Style` 值測試 |
| `ZeroRenderPresentationContractTests.testInspectorViewDisclosureToggleOnlyMutatesLocalExpansionState` | Mac 切換鈕內 `expandedGroups.insert/remove` | Mac 綁定 `$expandedSections.isExpanded(host)` | 切換鈕在共用元件；綁定行為與元件不依賴 `EditorSession` 分別由行為測試與合約測試覆蓋 |
| `InspectorCrossPlatformHierarchyContractTests.testDedicatedIPadDomainsKeepTheirLevel1PageHost` | `domainSection(`、`summary.localizedText` | `level1Section(.geometry/.local`、`InspectorGroupSummary.combined(` | 兩個建構函式合一；合併摘要改共用函式並有行為測試 |
| `testMacDedicatedDomainsKeepTheSameLevel1PageHost` | `expandedGroups.insert(.geometry/.local)` | `expandedSections.insert(...)` | Mac 展開狀態改用與 iPad 相同的 `Set<InspectorSectionID>` |
| `testIPadInspectorToolbarControlsKeepStableTouchHeights` | iPad 搜尋列 `.frame(minHeight: 44)`；選擇器換行格式 | iPad 使用 `InspectorSearchField(..., metrics: .touch)`；選擇器同一行 | 44 pt 由 `InspectorShellMetrics.touch` 提供並有行為測試 |
| `PadCatalogWiringContractTests.testPadEditorViewExposesSearchFavoritePinAndReset` | `navigation.searchQuery`、`togglePin`、`InspectorCatalog.resetting(` | 共用搜尋欄、釘選鈕、`resetInspectorDomain(domain)` | 同上 |

新增測試：`InspectorShellTests`（11 項：主區段對應、展開綁定、合併摘要、收藏文字、平台尺寸、區段／領域重設與復原、無照片時不可重設）與 `InspectorLevel1DisclosureGroupContractTests`（6 項）。

## 驗證（`cb1f6ff`）

| 指令 | 結果 | 出碼 |
| --- | --- | --- |
| 基準 `swift test`（`2b22f0b`） | `PASS`：2,957 項、24 跳過、0 失敗 | 0 |
| `swift test`（`cb1f6ff`） | `PASS`：2,972 項、24 跳過、0 失敗 | 0 |
| `Scripts/build-app-bundle.sh release` | `PASS` | 0 |
| `codesign --verify --deep --strict build/LumaHarbor.app` | `PASS` | 0 |
| `Scripts/verify-release-privacy.sh build/LumaHarbor.app` | `PASS` | 0 |
| `xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Release -destination 'generic/platform=iOS' -derivedDataPath .build/t4b-ipad-release -jobs 4 CODE_SIGNING_ALLOWED=NO build` | `PASS` | 0 |
| `Scripts/verify-release-privacy.sh`（iPad Release app） | `PASS` | 0 |
| `swift test`（審查修正後 `c73e27e`） | `PASS`：2,975 項、24 跳過、0 失敗 | 0 |
| Mac 與 iPad 人工目視比對 inspector 外觀 | `NOT RUN` | — |

審查修正（`17233e4`、`c73e27e`）只改測試與一個屬性名稱，Mac／iPad Release 建置與隱私掃描以 `cb1f6ff` 為準；合併後的 `main` 會再建置一次供安裝。

## 審查

### Antigravity `agy`（唯讀，`--mode plan`，只讀 `t4b.diff`）

出碼 0，BLOCKER：無。

| 項目 | 處理 |
| --- | --- |
| SF1 `InspectorSearchField`／`InspectorPinButton` 本身沒有測試 | 採納。`InspectorShellTests` 新增兩項，對共用元件（唯一一份）檢查查詢綁定、標籤、清除動作、尺寸來源、釘選切換與 `.isSelected` 特性。套件內沒有 SwiftUI 渲染器，只能用原始碼合約 |
| SF2 無照片測試的斷言空洞 | 部分採納。改為「開啟並修改照片 → `close()` → 不可重設」。`close()` 會一併清空歷史，公開 API 無法單獨隔離 `photo != nil` 判斷，已在測試註解說明 |
| SF3 確認 `level1Section` 保留 `.id(sectionID)` | 已確認保留，不需修改 |
| SF4 確認 `initialExpanded` 只有 `.basic` | 已確認（`[.basic]`），Mac 初始展開不變 |
| NIT1 `usesPlainButtons` 名稱 | 採納，改為 `usesPlainClearButton` |
| NIT2 `@ObservedObject` 初始化寫法不一致 | 不採納。兩種寫法等效；`EditorObservedContent` 原樣搬移自既有程式碼 |
| NIT3 對空白敏感的字串斷言 | 採納，兩處改用正規表示式 |

### Muse（使用者貼回，審查 `17233e4` 的合併差異檔）

BLOCKER：無。Muse 表示輸入在最後一個 hunk 被截斷（差異檔在磁碟上完整，判斷是 Muse 的輸入上限）。Muse 確認以下等價：`EditorObservedContent`、`.sidebar`／`.standard` 外觀、`hostSection(for:)`、`.isExpanded(_:)`、`combined`、重設輔助（仍是一次可復原編輯）、Mac `GroupAnchor` 捲動（含 `.whiteBalance`／`.hsl` 錨點）。

| 項目 | 處理 |
| --- | --- |
| SF1 分隔線間距測試是否仍在 | 已存在且未改動：`InspectorSharedCatalogContractTests.testLevel1DividerIsASiblingOfTheHeaderContentStackNotGluedInsideIt` 仍檢查 Mac `inspectorGroup` 的 `Divider()` 是兄弟節點，完整測試通過。Muse 看到的正是被截斷的這段 |
| SF2 iPad `level1Section` 遺失 `.id(sectionID)` | 不成立：`PadInspectorHost.swift` 的 `level1Section` 仍以 `.id(sectionID)` 結尾，agy SF3 也確認過 |
| SF3 Mac 初始展開是否等於 `[.basic]` | 已有測試：`InspectorHierarchyMetricsTests` 斷言 `InspectorSectionExpansionPolicy.initialExpanded == [.basic]` |
| SF4 iPad 收藏星號的退回目標依賴目錄順序 | 採納：新增 `InspectorShellTests.testFirstCatalogSectionOfEachSubmodeAndDomainMatchesTheFavoriteFallback`，固定 light→`.basic`、color→`.whiteBalance`、detail→`.detail`、geometry→`.geometry`、local→`.local` |
| NIT1 兩處固定框改成最小框 | 不採納：一般字級下尺寸相同；最小框讓無障礙大字級的圖示不被裁切，已在設計筆記列為已知差異 |
| NIT2 切換測試少了「不碰 `model.editor`」的直接斷言 | 採納：`ZeroRenderPresentationContractTests` 加回對綁定行的直接斷言 |
| NIT3 `submodePicker` 測試改用正規表示式 | 記錄，無需修改 |
