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
