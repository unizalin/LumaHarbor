# T2 共用圖庫查詢

- 分支 `codex/library-query-unify`，基準 `origin/main` `a15b4fa701a26c5c57a352d17ec73981d3322f4b`。
- Codex 實作，Claude 審查。基準工作樹乾淨。自 `CURRENT.md` 記錄的產品提交 `c8da6d0` 至 `a15b4fa`，差異僅有 `CURRENT.md`。
- 下表記錄基準行為。Mac 入口在 `LibraryViewModel` 與 `LibraryGridView`，iPad 入口在 `LibraryBrowserSession` 與 `PadLibraryGrid`。

## 功能對照

| 行為 | Mac | iPad |
| --- | --- | --- |
| 來源與初始查詢 | 側欄以 `selectedLibraryID` 切換來源，經編輯儲存後才提交。單一 `.source`，等同來源的可開啟快照載入後才查詢；切換立即清空可見列。 | `LibrarySelection` 對應所有照片、App 內儲存、最近編輯、單一來源與含子資料夾的資料夾。啟動還原來源清單並載入預設所有照片。使用者先變更查詢時，仍發布來源清單，只略過啟動預設查詢。 |
| 搜尋 | `searchText` 即時更新，去掉首尾空白，空字串不加條件。取消舊查詢後等 250 ms；等候時保留舊列。排序、篩選或照片快照變更會取代計時中的請求。 | `searchText` 即時更新，保留首尾空白，空字串不加條件。等 250 ms 才發請求，立即讓舊 generation 與 cursor 失效、清除捲動請求、標為首批載入，暫時保留舊列。基準各自持有 debounce 與 page task，其他查詢轉換可能已讀目前文字，但較晚仍收到同一個 debounce。 |
| SQL 搜尋與排序 | `PhotoIndexStore.page` 以檔名包含查詢，處理 Unicode NFC、大小寫與 SQL 萬用字元；四種日期／檔名排序，預設拍攝日期由新到舊，以 ID 打破相同排序鍵。 | 使用相同 SQL。最近編輯由 SQL 固定排序，工具列顯示說明。 |
| Catalog 篩選 | 評分（任何、未評、指定值）、旗標（任何、無、挑選、拒絕）、有／無編輯、格式、相機、鏡頭、拍攝日期起／迄、關鍵字。快速選單直接改單一條件，進階表單清理文字空白後套用，清除只重置 catalog。含任一日期邊界時建立 `PhotoDateRange`。 | 條件相同，日期使用一個 `PhotoDateRange`。進階表單合併為一次更新；快速篩選保留其他條件。Session 經 `PhotoKeyword.make` 將空關鍵字轉為 nil。 |
| Generation 與取消 | 來源、快照、搜尋、排序、篩選變動會遞增 generation 並取消工作。在取頁前後檢查 generation 與取消狀態。失效工作不能發布列、套用待選取命令或清理新工作。 | 首頁、下一頁、啟動與捲動還原都有 generation 檢查。搜尋輸入同步清 cursor，避免舊 cursor 被新查詢拿去取下一頁。下一頁載入中及沒有 cursor 都不再發請求。 |
| 分頁及刷新 | 首批 200 筆，後續發布門檻倍增，最後發布完整結果。同一查詢若尚在分頁，資料更新後重讀且避免倒退；若已完整，刷新保留畫面、只在完成時整批替換。讀取失敗保留完整結果或可用的最新部分。 | 每頁 100 筆，最多保留 300 筆新列。接近網格末端才取下一頁；新查詢清空窗口，取頁失敗發布原有本地化提示。 |
| 資料變動 | 掃描批次、重載索引、badge 或 curation 寫回改變 `photos` 快照後觸發刷新。快照另供開啟照片、底片列、虛擬副本和既有批次流程使用。 | 掃描完成後只有涵蓋該來源的 scope 重載。虛擬副本等顯式 `refresh()` 清除選取。badge 或 curation 寫回直接更新窗口內目標列，保留選取及位置。 |
| 選取、清除與完成 | Cmd-click 或選取模式切換 ID，更新選取錨點。一般開圖若已在集合內則保留集合，否則改為該照片。關閉編輯器或切來源清空 ID；切來源也清除選取錨點。完成只離開模式並清錨點，顯式清除還會清空 ID 和待選取命令。 | Tap 在 view-local 選取模式切換 ID。切 scope、排序、改搜尋及窗口淘汰都保留既有 ID；顯式清除、離開選取模式及 `refresh()` 清空集合。 |
| 全選 | 合併目前查詢的完整集合，首筆為錨點。若仍在取第一輪完整結果，命令先排隊。在既有完整結果的同查詢刷新期間，立即以畫面上的完整結果套用。 | 合併當下最多 300 筆已保留窗口內的 ID，保留先前已選取、後來離開窗口的 ID。 |
| 範圍與選取錨點 | Shift-click 合併兩端點之間（含端點）的可見順序並把錨點移到終點。缺錨點就切換單張；端點尚未載入則排隊，完成後依原命令順序套用。查詢參數變更丟棄舊隊列；同查詢刷新保留。進入選取模式用編輯目標或現有選取作為錨點。 | 無 Shift 範圍指令及選取錨點，作品篩選與捲動捲過選取列不會把該 ID 移出選取集合。 |
| 返回格線與相鄰照片 | 返回記住編輯器最後實際開啟的 `PhotoID`。查詢忙碌時等下一次發布；列已存在才發出一次置中捲動請求，確認後清除。新查詢或完成後仍找不到則清除。前後張依原有 `photos` 快照順序（含虛擬副本排序），於邊界不動。 | 成功解析開圖資產時保存 `LibraryQuery` 與 `PhotoID`。返回按該查詢在 20 頁內找錨點，保留對應窗口並發一次捲動請求；找不到則回首頁。基準回填 scope、sort、search；處理下一頁依目前 query，沒有相鄰照片指令。 |
| UI 讀取 | `LibraryGridView` 與表單讀 `visiblePhotos`、搜尋／排序／篩選、`selectedPhotoIDs`、`isSelecting` 與 `pendingScrollAnchor`。側欄讀來源，編輯器與底片列讀快照及已開圖選取，批次操作讀 ID 集合。 | `PadLibraryModel` 是 session 的 typealias；側欄讀 `sources`、`selection`、掃描／作業狀態，格線讀 `photos`、`loadState`、`nextCursor`、`selectedPhotoIDs`、`pendingScrollAnchor`，工具列與表單讀搜尋、排序及 catalog。 |
| 本地化 | `L10n` 使用原本的八語資源；顯示由既有 View 負責。 | 同一資源，取頁錯誤仍經 `SafeErrorPresentation`。 |

## 方案

採用 B，在 `EditorCore` 抽出 `LibraryQueryEngine`，共用查詢參數、正規化入口、debounce／generation、取頁、選取與捲動請求。查詢引擎保留兩種分頁策略。Mac 漸進發布完整結果，iPad 維持有界窗口。將 Mac 直接接上 `LibraryBrowserSession`（方案 A）需要把 iPad 的來源生命週期與分頁狀態一併改成可選模式，並將 Mac 正在開啟的編輯器與可開啟來源快照接入 session。方案 B 可移除重複的查詢與選取流程，同時讓兩個介面保有各自的公開讀取入口。索引 SQL、編輯器、匯出、批次同步與掃描進度留在現有邊界。

## 實作步驟

1. 提交上表與設計，保留基準測試出碼與統計。
2. 抽出共用引擎並接上 Mac，複驗首批、刷新、跨頁選取與返回錨點。
3. 接上 iPad 並刪除舊狀態機。複驗取消、搜尋、複合篩選、有界窗口與還原。
4. 跑完整測試、Release 建置、隱私掃描與差異檢查，補上行數及 Claude 交接。

## 實作結果

`LibraryQueryEngine` 共用查詢參數、250 ms 搜尋延遲、失效與取消、取頁、選取及捲動請求。Mac 逐步發布完整結果，首批 200 筆。同一查詢刷新時，已發布的完整清單會保留到新結果完成，未完成的全選及範圍選取按原順序套用。iPad 每頁 100 筆，最多保留 300 筆，全選合併目前窗口的 ID。Mac 保留開啟編輯器用的來源快照，iPad 由 `LibraryBrowserSession` 負責來源生命週期及交接照片給編輯器。兩端既有的 SwiftUI 觀察入口由 adapter 轉送引擎的 `objectWillChange`。

iPad 返回格線時，還原完整的查詢參數（含 catalog 條件），讓錨點頁與下一頁使用同一查詢。返回也會取消先前待執行的搜尋。這兩個修正各有一個回歸案例，基準實作分別出現下一頁查詢不符及捲動錨點被清除。搜尋延遲期間仍保留畫面上的列，並立即使下一頁 cursor 失效。

### 變更行數

以基準 `a15b4fa` 及最終內容執行 `wc -l`。三個產品檔合計從 2,566 行減至 2,447 行，少 119 行。

| 檔案 | 基準 | 完成後 |
| --- | ---: | ---: |
| `Sources/LumaHarborApp/ViewModels/LibraryViewModel.swift` | 1,661 | 1,447 |
| `Sources/EditorCore/LibraryBrowserSession.swift` | 905 | 533 |
| `Sources/EditorCore/LibraryQueryEngine.swift` | 0 | 467 |
| `Tests/LumaHarborAppTests/EditorWorkflowUXContractTests.swift` | 509 | 503 |
| `Tests/LumaHarborAppTests/LibraryQueryWiringTests.swift` | 600 | 640 |
| `Tests/EditorCoreTests/LibraryBrowserGridFlowTests.swift` | 505 | 505 |
| `Tests/EditorCoreTests/LibraryBrowserSessionTests.swift` | 1,760 | 1,810 |
| `Tests/AdjustmentUITests/PadBatchContractTests.swift` | 104 | 98 |
| `docs/coordination/CURRENT.md` | 126 | 128 |
| `docs/testing/reports/2026-12-10-library-query-unify.md` | 0 | 144 |

### 原始碼文字測試

| 舊檢查 | 對應覆蓋 |
| --- | --- |
| `testMacLibraryExposesCurationFiltersAndCellBadges` 比對 `rating: ratingFilter`、`flag: flagFilter`、`hasEdits: hasEditsFilter` | `testAdvancedCurationFiltersComposeWithFilenameSearch` 對 SQLite 寫入資料，依序指定評分、旗標、關鍵字及編輯狀態，驗證每次可見結果。格線控制與 badge 檢查仍在原測試。 |
| `testMacLibraryExposesAdvancedCatalogFiltersAndKeywordEditing` 比對 `keyword: keywordFilter` | 同一行為測試驗證關鍵字縮小結果集合。進階表單與關鍵字編輯檢查仍在原測試。 |
| `testMacLibraryQueriesTheSharedIndexRatherThanReimplementingSearchAndSort` 比對 `LibraryQuery(` 建構文字 | Mac 查詢測試經既有入口執行 SQLite 搜尋、排序及分頁，並驗證 `%` 與 `_` 按字面搜尋。原測試保留呼叫 `indexStore.page` 的檢查。 |
| `testLibrarySessionRefreshClearsPresentationSelection` 比對 `selectedPhotoIDs.removeAll()`、`beginNewQuery()` | `testRefreshReloadsTheFilteredPageAndClearsSelection` 驗證呼叫 `refresh()` 會清除選取，且以相同 catalog 查詢取得更新列。`testSelectionBarExposesVirtualCopyAction` 保留虛擬副本操作呼叫 `library.refresh()` 的檢查。 |

`LibraryBrowserSessionTests` 與 `LibraryBrowserGridFlowTests` 使用 `LibraryQueryEngine.windowPageSize` 驗證 100 筆的頁面設定。Mac 的發布測試改觀察 `libraryQuery.$photos`，驗證的首批列、結果順序與更新時機仍走 `LibraryViewModel` 的實際入口。

## 驗證結果

### 自動測試

| 階段與命令 | 狀態 | 出碼 | 總數 | 通過 | 跳過 | 失敗案例 |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| 基準 `a15b4fa`，`swift test` | `PASS` | 0 | 2,917 | 2,894 | 23 | 0 |
| Mac 接線，`swift test --filter 'LibraryQueryWiringTests\|LibraryPerformanceBudgetTests\|EditorWorkflowUXContractTests\|LibraryViewModelTransitionTests\|LibraryGridMultiSelectContractTests\|VirtualCopyLibraryViewModelTests'` | `PASS` | 0 | 88 | 88 | 0 | 0 |
| iPad 接線前，`swift test --filter 'LibraryBrowserSessionTests/testRestoredCatalogQueryAlsoLoadsItsNextPage\|LibraryBrowserSessionTests/testRestoringGridCancelsTheSupersededSearchDebounce'` | `FAIL` | 1 | 2 | 0 | 0 | 2 |
| iPad 接線後，`swift test --filter 'LibraryBrowserSessionTests\|LibraryBrowserGridFlowTests\|LibraryQueryWiringTests\|LibraryPerformanceBudgetTests'` | `PASS` | 0 | 86 | 86 | 0 | 0 |
| 兩端接線後首輪 `swift test` | `FAIL` | 1 | 2,920 | 2,896 | 23 | 1 |
| 批次刷新覆蓋更新後，`swift test --filter 'PadBatchContractTests\|LibraryBrowserSessionTests'` | `PASS` | 0 | 61 | 61 | 0 | 0 |
| 最終 `swift test`（`b671376`） | `PASS` | 0 | 2,919 | 2,896 | 23 | 0 |

首輪完整測試在 iPad 批次刷新的一個原始碼文字測試出現兩個 assertion failure。上節列出行為覆蓋如何承接。最終 23 項 `SKIPPED` 的案例與基準相同，屬於需要私人素材或額外啟用的渲染、匯出、XMP 與效能測試。圖庫定向測試無跳過。

| 回歸條件 | 通過的驗證 |
| --- | --- |
| Mac 50,000 筆與首批發布 | `testFiftyThousandPhotosMacFirstPageIsUnderBudget` 驗證 SQLite 首頁 200 筆的既有 p95 < 250 ms。`testFiftyThousandRowsPublishTheMacFirstBatchWithinBudget` 驗證下一頁被測試閘門擋住時，前 200 筆已在 250 ms 內按順序發布。 |
| 新查詢與搜尋延遲 | `testLatePageCannotAppendAfterFilterResultIsPublished`、`testRapidSearchEditsOnlySurfaceTheLatestQueryResult`、`testRapidScopeSearchAndSortChangesShowOnlyTheFinalGeneration`、`testSearchDebounceOnlyLetsTheLastUpdateReachTheIndex`、`testUpdatingSearchTextImmediatelyInvalidatesTheCursorSoLoadNextPageCannotMixQueries`。 |
| Mac 全選、Shift 範圍與選取錨點 | `testSelectAllDuringPagingSelectsTheFullResultAndKeepsItsFirstPhotoAsAnchor`、`testDoneDuringPagingKeepsThePendingSelectAll`、`testShiftRangeUsesAnchorOutsideTheNewFirstPage`。 |
| Mac 返回格線 | `testGridReturnAnchorsTheLastPhotoAfterNavigatingWithoutEdits`、`testGridReturnWaitsForTheAnchorBeyondTheFirstPage`、`testGridReturnUsesThePhotoInTheSameQueryRefresh`、`testGridReturnDiscardsTheAnchorWhenAnEditFiltersOutThePhoto`。 |
| iPad 有界窗口與選取 | `testPageSizeDefaultsToOneHundredAndNeverExceedsTwoHundred`、`testPhotosArrayStaysBoundedToTheCurrentWindowPlusTwoPrefetchedPages` 驗證五頁載入時最多 300 筆、視窗保留最後三頁及全選範圍。 |
| iPad 查詢組合與還原 | `testCatalogFiltersReloadThroughTheSharedLibraryQuery`、`testQuickFilterUpdatesPreserveTheOtherCatalogFilters`、`testEditorReturnRestoresByPhotoIDAcrossPages`、`testRestoredCatalogQueryAlsoLoadsItsNextPage`、`testRestoringGridCancelsTheSupersededSearchDebounce`、`testRefreshReloadsTheFilteredPageAndClearsSelection`。 |
| 八語字串 | `EightLanguageLocalizationGateTests` 與 `LocalizationKeyParityContractTests` 通過。`git diff --exit-code origin/main -- Sources/Localization/Resources` 出碼 0。 |

### 建置與差異檢查

| 命令 | 狀態 | 出碼 |
| --- | --- | ---: |
| `LUMAHARBOR_SCRATCH_PATH=.build/t2-mac-release Scripts/build-app-bundle.sh release` | `PASS` | 0 |
| `Scripts/verify-release-privacy.sh build/LumaHarbor.app` | `PASS` | 0 |
| `codesign --verify --deep --strict build/LumaHarbor.app` | `PASS` | 0 |
| `xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Release -destination 'generic/platform=iOS' -derivedDataPath .build/t2-ipad-release CODE_SIGNING_ALLOWED=NO build` | `PASS` | 0 |
| `Scripts/verify-release-privacy.sh .build/t2-ipad-release/Build/Products/Release-iphoneos/LumaHarborPad.app` | `PASS` | 0 |
| `git diff --check` 與 `git diff --check origin/main..HEAD` | `PASS` | 0 |

雙端 Release 建置對應產品提交 `4cb9667753a81b9310726b33f2c699ba93b023a9` 的程式碼。其後的 `b671376` 只調整測試，最終完整測試在該提交執行。建置未觸發安裝流程。

## 交接

### 狀態

`DONE`。T2 實作、程式碼驗證及建置證據齊備，交由 Claude 複驗。

### Git 狀態

- `codex/library-query-unify` 為 T2 專用分支及工作樹，Codex 實作，Claude 審查。上游 `origin/main` 的基準是 `a15b4fa701a26c5c57a352d17ec73981d3322f4b`。
- 最終驗證 HEAD `b6713764b7342b9e2eb138a0f1840687a3d68d81`，比上游多四個提交，落後零個。驗證後另有本報告與 `CURRENT.md` 的文件提交。完整交接 HEAD 記於工作樹旁的 `progress.md`。
- push、merge、rebase 均未執行。

### 變更

- `59511408b16effa75f994ed96db295635512954a` 記錄功能對照及方案 B。
- `901e4ad86f948cbf3e0031d9573b123e75c86cfb` 抽出共用引擎及接上 Mac。
- `4cb9667753a81b9310726b33f2c699ba93b023a9` 接上 iPad 窗口、還原與選取。
- `b6713764b7342b9e2eb138a0f1840687a3d68d81` 將 iPad 批次刷新覆蓋移至行為測試。
- 最終文件提交收錄本報告與協作狀態。所有變更檔案見上方行數表。

### 驗證

完整命令及結果見上方兩張驗證表。

### 未提交檔案

交接提交完成後，追蹤檔工作樹乾淨，建置產物及本機日誌留在 Git 之外。

### 待複驗

- `NOT RUN`，Mac 20,000 張合成圖庫的實際介面操作。依任務安排由 Claude 接續複驗。
- `NOT RUN`，實體 iPad 安裝、啟動與互動。此次 iPad 證據為未簽章的通用裝置 Release 建置與隱私掃描。

### 下一步

Claude 使用保留的 20,000 張合成圖庫，複驗 Mac 捲動、搜尋、全選、Shift 範圍與返回時捲到最後開啟的照片，記錄結果後依原分工處理 PR。

## 審查修正

`codex/library-query-unify` 的驗證提交為 `8a9efa785712567c09d4586b43c845eeb2db11b8`，基準為 `origin/main` `a15b4fa701a26c5c57a352d17ec73981d3322f4b`。

- Mac 每輪查詢取得一次 `PhotoIndexStore`，同一輪的分頁共用該索引。重建索引後，新查詢會取得新的 store。`LibraryQueryEngine.init(fetchPage:)` 接受 `@Sendable` 的非隔離 async throws 閉包，SQLite 取頁在主執行緒外執行。
- `refreshSource(_:)` 切換來源時重置漸進發布、格線返回目標與待套用選取命令。工作結束時比對任務識別碼，保留同步訂閱者排入的下一頁工作供取消。
- 新增 5 個回歸案例，覆蓋索引重建跨查詢、主執行緒隔離、切來源首批發布、舊選取與捲動目標清除，以及同步觸發翻頁後的取消。修正前的定向測試出碼 1，5 個案例均重現預期問題。

| 命令 | 狀態 | 出碼 | 總計 | 通過 | 跳過 | 失敗 |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| `swift test --filter 'LibraryQueryWiringTests\|LibraryBrowserSessionTests\|LibraryBrowserGridFlowTests\|LibraryPerformanceBudgetTests'` | `PASS` | 0 | 91 | 91 | 0 | 0 |
| `swift test` | `PASS` | 0 | 2,924 | 2,901 | 23 | 0 |

23 個 `SKIPPED` 案例與上次完整測試相同。兩個 50,000 筆圖庫首批效能案例均通過。`git diff --check`、`git diff --check origin/main..HEAD` 與變更行隱私掃描均為 `PASS`，出碼 0。

Mac 與未簽章 iPad Release 依上方相同命令重建。Mac 簽章驗證及雙端發布隱私掃描也均為 `PASS`，各命令出碼 0。20,000 張 Mac 合成圖庫手動複驗及實體 iPad 安裝、啟動與互動均為 `NOT RUN`，交接下一步同上。

沙箱禁止建立預設 `index.lock`，本輪以工作樹內的替代 index 提交明確路徑。追蹤檔內容經 `git diff --exit-code HEAD --` 核對。預設 index 仍會列出本輪已提交的檔案差異。

## Mac 20,000 張合成圖庫介面複驗

- 受驗版本：Mac Release 0.1.1（build 5），由 `fc94767`（含 [PR #51](https://github.com/unizalin/LumaHarbor/pull/51) T2 與 [#52](https://github.com/unizalin/LumaHarbor/pull/52) T1）建置。複驗用副本改用獨立的 bundle ID，並以隔離 HOME 啟動。
- 圖庫：合成圖庫 20,000 張 ARW（同一張照片的 APFS 複製檔，各檔指紋不同）。隔離資料庫 `photo` 表讀回 20,000 筆。首次掃描約 53 分鐘（以 60 秒間隔取樣）。
- 隔離檢查：使用者真正圖庫資料庫的修改時間與大小在複驗前後相同。
- 操作方式：Claude 以背景 computer-use 操作。只有選擇來源資料夾的系統開啟面板使用全螢幕控制。

| 項目 | 結果 | 觀察 |
| --- | --- | --- |
| 捲動超過第一頁 | `PASS` | 捲到 75% 位置（遠超過首批 200 筆），格線與檔名正常顯示，縮圖陸續載入。 |
| 第一頁以外開啟照片、編輯曝光、返回格線 | `PASS` | 在 75% 位置開啟 SYN02870，曝光 +0.2 後返回。格線停在原位置，該照片顯示已編輯標記。第二次進出也維持原位置。 |
| 全選（穩定狀態） | `PASS` | 選取模式按「全部」立即顯示 20,000 已選取。 |
| 重新掃描期間全選 | `PASS` | 重新掃描進行中先清除再全選，選取數由 0 立即變為 20,000。 |
| 重新掃描期間搜尋 | `PASS` | 搜尋 `SYN1999` 只顯示 SYN19990–SYN19999。 |
| 快速切換搜尋，舊結果不覆寫新結果 | `PASS` | 依序送出 `SYN1`（約 11,111 筆）與 `SYN0000`。最後只顯示 SYN00000–SYN00009，捲到頂部再檢查仍相同。 |
| Shift 跨頁範圍選取 | `NOT RUN` | 背景操作無法送出含修飾鍵的點按。 |
| 排序、評分篩選中途切換 | `NOT RUN` | 本輪未執行。 |
| 實體 iPad 互動 | `NOT RUN` | — |

收尾：已關閉複驗副本，隔離 HOME 與副本移到垃圾桶。合成圖庫保留。
