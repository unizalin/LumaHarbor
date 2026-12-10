# Mac 大型圖庫查詢驗測

- 日期 2026-12-09。分支 `codex/mac-library-bounded-query`。Codex 為寫入者，Claude 負責唯讀介面複驗。
- 起點為任務指定的 `origin/main`，完整 SHA 為 `43301998fea72e5253dc632880481c7ab0c4c072`。工作樹起始乾淨。
- 第一輪分批發布的受驗產品提交為 `2b1a92cbab2c08241b5732d8c41f25db203546b9`。測試與建置採提交前的相同程式樹。
- 環境為 Mac mini（Apple M4、32 GB）、macOS 26.7.4、Xcode 27.2（27B52）、Apple Swift 6.4.2（arm64）。

## 量測結果

| SQLite 筆數 | 版本 | 首批發布筆數 | 首批發布中位數（ms） | 查詢完成中位數（ms） | 記憶體峰值（MiB，五輪最大） | 峰值較各輪起點增加（MiB，中位數） |
| ---: | --- | ---: | ---: | ---: | ---: | ---: |
| 10,000 | 修正前 | 10,000 | 225.626 | 225.626 | 41.782 | 8.500 |
| 10,000 | 修正後 | 200 | 8.606 | 252.686 | 42.048 | 8.469 |
| 50,000 | 修正前 | 50,000 | 5,121.924 | 5,121.924 | 139.954 | 11.562 |
| 50,000 | 修正後 | 200 | 42.237 | 5,502.165 | 140.657 | 11.688 |

50,000 筆的首批等待縮短約 121 倍，整批完成的中位數增加約 7%。修正後首批為 38.995–43.967 ms，整批為 5,364.448–6,142.361 ms。10,000 筆修正後首批為 8.344–27.339 ms，整批為 238.237–426.018 ms。

### 量測方法

每輪獨立啟動 XCTest 的 Debug 測試程序。用正式 `PhotoIndexStore` 建立單一來源，每 1,000 筆一批寫入合成 ARW 索引列。拍攝時間依列號每筆增加 60 秒，只有第一筆評為五顆星。先載入 Mac 的 `photos` 快照並等待五顆星篩選發布一筆，再清除評分篩選，由 `LibraryViewModel` 執行預設的拍攝時間降序查詢。

以單調時鐘記錄從清除篩選到 `$visiblePhotos` 第一次發布非空陣列與發布全數結果的時間。於查詢開始前、查詢期間每約 1 ms、全數發布時取樣測試程序的 `task_info(TASK_VM_INFO).phys_footprint`。區間峰值是取樣最大值，包含程序與已載入圖庫快照的基線。每個版本與筆數各取五輪，建置時的試跑未納入比較。量測涵蓋暖索引與 ViewModel 結果發布。冷啟、實際縮圖解碼與格線繪製列為 `NOT RUN`。

先執行 `LUMAHARBOR_QUERY_BENCH_ROWS=10000 swift test --filter MacVisibleQueryBenchmark` 建置並試跑，再對兩個筆數各執行五次下列命令。兩個版本共 20 個正式樣本，出碼各為 0。每輪 1 項通過、0 跳過、0 失敗。量測程式和原始輸出留在本機忽略目錄 `.build/mac-library-query-evidence/`。

```zsh
LUMAHARBOR_QUERY_BENCH_ROWS=10000 swift test --skip-build --filter MacVisibleQueryBenchmark
LUMAHARBOR_QUERY_BENCH_ROWS=50000 swift test --skip-build --filter MacVisibleQueryBenchmark
```

## 採用方案 A

50,000 筆在修正前要等待逾 5 秒才有結果，查詢區間增加的記憶體中位數為 11.562 MiB。本次優先縮短首批等待。Mac 先發布 200 筆，其餘頁面在背景查詢。後續發布採累積筆數倍增的節奏，結束時發布完整結果，減少重複複製大型陣列。完整結果和既有的 `photos` 快照仍會隨圖庫大小成長。

搜尋、排序、篩選及來源變更都會讓舊查詢失效。每頁讀取前後都檢查 generation 與取消狀態，舊查詢的晚到結果無法追加至新結果。需要完整結果的全選及跨頁 Shift 選取會依同一輪查詢的完整順序套用。已發出的選取命令會依操作順序套用或在失效時丟棄，選取錨點使用 `PhotoID`。

## 回歸測試

| 命令與程式狀態 | 出碼 | 總數／通過／跳過／失敗 | 結果 |
| --- | ---: | --- | --- |
| `swift test --filter 'LibraryQueryWiringTests/testFirstPageIsPublishedBeforeTheFullResult\|LibraryPerformanceBudgetTests'`，原始產品程式 | 1 | 4／3／0／1 | `FAIL`。首批直接發布 401 筆，預期 200 筆。50,000 筆的 SQLite 首頁預算已通過。 |
| `swift test --filter 'LibraryQueryWiringTests\|LibraryPerformanceBudgetTests'`，保留舊版發布邏輯並加入可暫停頁面的讀取入口 | 1 | 13／9／0／4 | `FAIL`。首批、晚到頁面案例的部分結果前置條件、分頁期間全選、跨頁 Shift 情境均可重現。舊版提前全選得到 0 筆，預期 401 筆。 |
| `swift test --filter 'LibraryQueryWiringTests/testDoneDuringPagingKeepsThePendingSelectAll'`，初版分批發布 | 1 | 1／0／0／1 | `FAIL`。分頁期間按全選再按「完成」會遺失待套用的全選。 |
| 首次完整 `swift test` | 1 | 2,899／2,875／23／1 | `FAIL`。來源碼契約測試硬編碼原先含 `limit: 200` 的完整呼叫字串。 |
| `swift test --skip-build --filter EditorWorkflowUXContractTests/testMacLibraryQueriesTheSharedIndexRatherThanReimplementingSearchAndSort`，契約測試修正前 | 1 | 1／0／0／1 | `FAIL`。重現同一項字串斷言。 |
| 最終 `swift test` | 0 | 2,899／2,876／23／0 | `PASS`。7 個 XCTest 測試組合，新增回歸、50,000 筆預算及既有契約測試均通過。 |

最終案例暫停舊查詢的第二頁，等新篩選結果發布後再放行舊頁面，以監測是否有晚到更新。全選從空選取集開始，核對全部 401 個 ID 與首筆錨點。Shift 案例先在原排序選好錨點，再反向排序，驗證第一頁之外的錨點仍涵蓋正確區間。

50,000 筆的預算測試採 Mac 單一來源、預設排序及 200 筆頁面，連測十次並檢查 p95 小於 250 ms。10,000 筆的原有預算與複合篩選測試保留。來源碼契約測試更新為檢查 Mac 仍呼叫共用的 `PhotoIndexStore.page`，實際發布筆數由行為測試驗證。

完整測試的 23 項 `SKIPPED` 包含 14 項未設定的私人 RAW 素材測試、3 項未設定的 Lightroom XMP 素材測試及 6 項需手動啟用的效能驗收。上述新增測試均有執行。

## Mac Release

| 命令 | 出碼 | 結果 |
| --- | ---: | --- |
| `Scripts/build-app-bundle.sh release` | 0 | `PASS`。產物為 `build/LumaHarbor.app`，ad-hoc 簽章。 |
| `codesign --verify --deep --strict build/LumaHarbor.app` | 0 | `PASS`。 |
| `Scripts/verify-release-privacy.sh build/LumaHarbor.app` | 0 | `PASS`。 |
| `/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' -c 'Print :CFBundleVersion' build/LumaHarbor.app/Contents/Info.plist` | 0 | `PASS`。版本 0.1.1，build 5。 |
| `git diff --check`、`git diff --cached --check` | 各 0 | `PASS`。 |

Release 建置輸出包含 `AdjustmentNativeTextField.swift` 的 actor 隔離警告及 `LocalAdjustmentsPanel.swift` 的 capture 警告。

## Claude 審查與刷新修正

Claude 在 `06109a5` 審查發現阻擋問題，結果為 `FAIL`。`updateEditBadge` 與 `mergePhotos` 都會透過 `$photos` 重查。在 50,000 張圖庫中，編輯第 5,000 張照片或接收掃描批次都可能讓結果先縮成 200 筆。這會從底片列移除目前開啟的照片、使格線跳動，並讓全選與跨頁選取等待分頁結束。

圖庫、搜尋、排序及任何篩選變更仍先發布 200 筆，再逐步增長。同一查詢已有完整結果時，照片資料變動會保留目前清單，所有頁面讀完後一次換入新結果。選取命令在此期間直接作用於畫面上的照片與順序。這讓格線與底片列在查詢期間都有完整資料，編輯標記及掃描結果會在換入時一起更新。讀取失敗時保留原清單。新查詢尚在首次分頁時，照片變動會重啟該次載入，保留已發布的筆數與等待完整結果的選取命令。每次重查仍取消舊工作，並在每頁讀取前後比對 generation。

| 命令與程式狀態 | 出碼 | 總數／通過／跳過／失敗 | 結果 |
| --- | ---: | --- | --- |
| `swift test --filter 'LibraryQueryWiringTests/test(EditBadgeRefresh\|ScanBatchRefresh\|SearchChangeStill\|LateEditBadgeRefresh)'`，修正前 | 1 | 4／2／0／2 | `FAIL`。編輯標記更新依序發布 200、400、401 筆，跨頁 Shift 與全選沒有即時生效。掃描從 202 筆降至 200 筆。新搜尋與舊結果失效控制組通過。 |
| `swift test --filter 'LibraryQueryWiringTests\|LibraryPerformanceBudgetTests'`，修正後 | 0 | 18／18／0／0 | `PASS`。暫停第二頁時，編輯刷新保留全部 401 筆，跨頁 Shift 與全選立即生效，完成時只發布一次。真實掃描從 202 筆增為 203 筆，過程中沒有發布少於 202 筆的結果。新搜尋仍先發布 200 筆，舊刷新放行後無法覆寫新的篩選結果。 |
| `swift test` | 0 | 2,903／2,880／23／0 | `PASS`。七個 XCTest 測試組合，耗時 46.14 秒。23 項 `SKIPPED` 的素材與效能測試類別與第一輪相同。四項新測試均已執行。 |

本輪受驗產品提交為 `4531625d2aa63425c33c6ce27317bdb9a49676e2`。測試與建置採提交前的相同程式樹。原始輸出保存在 `.build/mac-library-query-evidence/refresh-red.log`、`refresh-green.log` 與 `refresh-swift-test.log`。

### 新查詢量測重跑

沿用前述合成索引、量測程式與命令，每種筆數取五輪，各輪出碼 0、1 項通過、0 跳過、0 失敗。結果涵蓋清除篩選後的新查詢。同查詢刷新的發布時序與選取行為由上表的回歸測試驗證。

| SQLite 筆數 | 首批發布筆數 | 首批發布中位數（ms） | 查詢完成中位數（ms） | 記憶體峰值（MiB，五輪最大） | 峰值較各輪起點增加（MiB，中位數） |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 10,000 | 200 | 8.330 | 235.804 | 41.891 | 8.562 |
| 50,000 | 200 | 39.789 | 5,295.753 | 140.423 | 11.609 |

50,000 筆的首批與完整結果中位數在第一輪分別為 42.237 ms 與 5,502.165 ms。此次首批為 38.806–42.374 ms，完整結果為 5,211.578–5,429.115 ms。原始輸出保存於 `.build/mac-library-query-evidence/refresh-bench-*.log`。

### Mac Release 重建與驗證

| 命令 | 出碼 | 結果 |
| --- | ---: | --- |
| `Scripts/build-app-bundle.sh release` | 0 | `PASS`。耗時 38.10 秒，產物為 `build/LumaHarbor.app`，ad-hoc 簽章。 |
| `codesign --verify --deep --strict build/LumaHarbor.app` | 0 | `PASS`。 |
| `Scripts/verify-release-privacy.sh build/LumaHarbor.app` | 0 | `PASS`。 |
| `/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' -c 'Print :CFBundleVersion' build/LumaHarbor.app/Contents/Info.plist` | 0 | `PASS`。版本 0.1.1，build 5。 |
| `git diff --check`、`git diff --cached --check` | 各 0 | `PASS`。變更 diff 的私人絕對路徑與憑證字串掃描未命中。 |

Release 建置仍回報 `AdjustmentNativeTextField.swift` 的 actor 隔離警告與 `LocalAdjustmentsPanel.swift` 的 capture 警告。

## 交接

- 狀態 `DONE_WITH_CONCERNS`。寫入者為 Codex，Claude 負責唯讀介面複驗。續作起點為 `06109a5e84488a676b774b2201a8fc50f8468fa9`。`codex/mac-library-bounded-query` 追蹤 `origin/main`，本機追蹤基準為 `43301998fea72e5253dc632880481c7ab0c4c072`。含本次報告提交的分支領先該基準四筆，落後零筆。遠端即時核對 `git ls-remote origin refs/heads/main` 出碼 128，環境無法解析 GitHub 網域。
- 修正提交 `4531625d2aa63425c33c6ce27317bdb9a49676e2` 包含 `Sources/LumaHarborApp/ViewModels/LibraryViewModel.swift` 與 `Tests/LumaHarborAppTests/LibraryQueryWiringTests.swift`。本報告與 `docs/coordination/CURRENT.md` 另存本機文件提交。兩筆提交皆留在本機，未執行 push、merge 或 rebase。交接工作樹乾淨。
- `NOT RUN` Mac Release 安裝、啟動、實際縮圖顯示及互動驗收。
- 下一步由 Claude 在本機建置產物上複驗大型圖庫互動。先開啟第一頁以外的照片，首次編輯並觸發掃描刷新的情境，確認格線捲動位置、底片列、全選與 Shift 選取。再查驗首批縮圖、分頁中切換搜尋／排序／篩選／來源、方向鍵、錨點與空圖庫。分支維持唯讀審查。

## Mac 大型圖庫互動複驗（2026-12-09）

Codex 從複驗開始時的 `origin/main` `cbe7b612b5ebb038366a18e184058b148270e378` 建立獨立 worktree 與 `codex/mac-large-library-ui-recheck`。起始工作樹乾淨。提交文件前，分支快轉至 `origin/main` `f66a65f05ff8949dc2b0185e745ff860bd568dee`。兩個 main 基準之間只有路線圖與協作文件變更。安裝版為 Mac Release 0.1.1（build 5），執行於 macOS 26.7.4（arm64）。安裝紀錄指向產品提交 `6a1950cc286edd59cde457498c57ce4f283b4523`，與受驗 main 之間只有協作文件差異。`codesign --verify --deep --strict` 驗證安裝版與測試副本，兩次出碼均為 0。

### 隔離與掃描 `PASS`

- 以 `CFFIXED_USER_HOME` 指向隔離 HOME，直接啟動安裝版。`lsof` 確認該程序開啟隔離的 `library.sqlite`。為避免 Computer Use 選到已開著一般圖庫的同名程序，實際介面操作使用本機測試副本。副本採獨立的 bundle ID、顯示名稱及 ad-hoc 簽章。`diff -qr` 核對資源，`cmp -s` 比對移除簽章的兩份執行檔，均出碼 0。測試副本啟動及重開後均再次核對開啟的隔離索引。
- 由 App 加入合成圖庫，介面確認加入時間為 22:26:46.747，SQLite 的 `library.last_scan_at` 為 23:13:25.271，均為台灣時間。首次掃描耗時 **46 分 38.5 秒**。`sqlite3 -readonly` 查詢出碼 0。`SELECT status, COUNT(*), COUNT(DISTINCT edge_digest) FROM photo GROUP BY status` 回傳 `ready|20000|20000`。
- 首次掃描期間及完成後，Computer Use 曾回報 `timeoutReached`。掃描完成後重開同一個隔離索引，介面顯示「20000 張照片」與「就緒」，再執行以下操作。複驗結束時，原圖庫目錄和 SQLite、WAL、SHM 的修改時間、大小及 inode 與複驗前一致。

### A. 首頁以外首次編輯後回到圖庫 `FAIL`

1. 使用檔名 A–Z 排序，捲到格線末端。無障礙快照讀到 `SYN19984.ARW` 至 `SYN19999.ARW`，格線捲軸為 `1`。
2. 開啟 `SYN19989.ARW`，首次將曝光從 `0.0` 加到 `+0.1`。等待顯示「已儲存」。視窗標題在調整前後均為 `SYN19989.ARW`，底片列的水平捲動區仍存在。無障礙快照中的底片列縮圖未標示檔名，無法獨立確認縮圖順序或目前照片在列內的位置。以 `sqlite3 -readonly` 讀回 `has_edits = 1`，出碼 0。
3. 按「回到相片庫」。預期仍在 `SYN19989.ARW` 附近。實際捲軸由 `1` 變成 `0`，可見的檔名變為 `SYN00000.ARW` 至 `SYN00013.ARW`，剛編輯的照片離開可視範圍。

### B. 刷新期間全選與跨頁 Shift 選取 `PASS`

- **⌘A**。以 A–Z 排序啟動重新掃描。選取模式中，尚未點入格線時第一個 ⌘A 快照為 `0 已選取`。點選格線內的 `SYN00000.ARW` 作為起點，再按 ⌘A。下一份快照同時顯示「掃描中── 864 張照片」及 `20000 已選取`。
- **跨頁 Shift**。另一次重新掃描中，清除選取並單擊 `SYN00000.ARW`，確認 `1 已選取`。捲到格線末端後，用 macOS CGEvent 按住左 Shift 並點擊 `SYN19997.ARW`。事件送出前核對前景為隔離測試程序，且 macOS 的 session、HID 與 AppKit 均讀到 Shift。下一份快照同時顯示「掃描中── 3872 張照片」及 `19998 已選取`，符合首尾均計入的區間。畫面上 `SYN19995.ARW` 至 `SYN19997.ARW` 有選取標記。
- Computer Use 的帶修飾鍵點擊在同頁控制組只選到兩個端點，⌘ 點擊控制組則直接開啟照片。Shift 結論採用上述經驗證的 CGEvent 結果。兩個選取結果均在各自操作後的第一份可讀快照出現，當時掃描仍在進行。未量測毫秒級反應時間。

### C. 首批分頁期間切換搜尋、排序與評分 `PASS`

1. 搜尋欄輸入 `SYN`，以檔名 A–Z 排序並捲到底，確認可見 `SYN19999.ARW`，捲軸為 `1`。切到 Z–A。約 0.79 秒與 0.90 秒的畫面都顯示 `SYN19807.ARW` 至 `SYN19800.ARW` 附近，兩張截圖間捲軸滑塊上移，顯示格線仍在補頁。約 0.90 秒送出 `1`，搜尋欄成為 `SYN1`。補頁後捲到底，最後一張為 `SYN10000.ARW`。舊查詢中的 `SYN0` 檔名未出現在結果末端。
2. 保留 `SYN1`，切換成 A–Z 後約 0.64 秒套用五星篩選。第一份可讀快照顯示「找不到符合搜尋條件的照片」，後續快照仍為空清單。`sqlite3 -readonly` 出碼 0，確認 20,000 筆中有 0 筆五星。解除評分篩選後，頂端依序為 `SYN10000.ARW`、`SYN10001.ARW`、`SYN10002.ARW`，搜尋欄維持 `SYN1`。觀察期間未見舊排序或搜出來的舊列回填。時間為操作工具的事件時間，未讀取 App 內部查詢的完成時刻。

### 次要項目 `NOT RUN`

首批縮圖顯示、切換來源、方向鍵移動、獨立的選取錨點驗收與空圖庫。此輪只執行 Mac 實機互動驗收，未重跑 `swift test`。

測試 App 已關閉，隔離 HOME 的內容已移到垃圾桶，合成圖庫已保留。此次只更新本報告與 `docs/coordination/CURRENT.md`。狀態 `DONE_WITH_CONCERNS`，等待使用者指示後再處理 A 的格線位置問題。

## 格線返回位置修正

大型圖庫互動複驗的 A 項為 `FAIL`。以檔名 A–Z 排序時，在 20,000 張照片的末端開啟 `SYN19989.ARW`、首次編輯後返回圖庫，格線跳到 `SYN00000.ARW`。`RootView.centerPane` 進入編輯器時會卸載 `LibraryGridView`，返回時會重建 `ScrollView`，原本沒有還原位置所需的錨點。未編輯就返回也會走同一條路徑。[PR #47](https://github.com/unizalin/LumaHarbor/pull/47)

Mac 現在會在關閉編輯器時記住最後實際開啟的 `PhotoID`，包含經底片列或方向鍵切換後的照片。查詢進行中會等下一次發布，以免捲到即將被篩掉或刪除的舊結果。目標出現在 `visiblePhotos` 後，`ScrollViewReader` 以中央為錨點捲動一次，隨即確認並清除。查詢結束仍找不到目標，或使用者切換查詢時，便清除待處理的錨點。首批 200 筆、同查詢刷新保留清單後一次換入、全選、跨頁 Shift 選取及 generation 檢查均由既有測試複驗。

### 自動驗證

| 命令 | 出碼 | 總數／通過／跳過／失敗 | 結果 |
| --- | ---: | --- | --- |
| `swift test --filter EditorWorkflowUXContractTests/testMacLibraryGridScrollsToTheReturnAnchorOnce`，修正前 | 1 | 1／0／0／1 | `FAIL`。四個斷言重現缺少 `ScrollViewReader`、錨點監聽、置中捲動與確認。 |
| `swift test --filter 'LibraryQueryWiringTests\|EditorWorkflowUXContractTests/testMacLibraryGridScrollsToTheReturnAnchorOnce\|LibraryPerformanceBudgetTests'`，修正後 | 0 | 23／23／0／0 | `PASS`。涵蓋未編輯切圖後返回、首批 200 筆以外的錨點、後續分頁不重捲、同查詢刷新，以及被篩掉的照片在後續刷新重現時不重捲。 |
| `swift test` | 0 | 2,917／2,894／23／0 | `PASS`。七個 XCTest 測試組合。五項新增測試均已執行。 |

23 項 `SKIPPED` 包含 14 項未設定的私人 RAW 素材測試、3 項未設定的 Lightroom XMP 素材測試及 6 項需手動啟用的效能測試。原始輸出保存在 `.build/mac-grid-return-evidence/` 的 `red.log`、`green.log`、`swift-test.log` 與 `release.log`。

### Mac Release

| 命令 | 出碼 | 結果 |
| --- | ---: | --- |
| `Scripts/build-app-bundle.sh release` | 0 | `PASS`。產物為 `build/LumaHarbor.app`，版本 0.1.1（build 5），ad-hoc 簽章。 |
| `codesign --verify --deep --strict build/LumaHarbor.app` | 0 | `PASS`。 |
| `Scripts/verify-release-privacy.sh build/LumaHarbor.app` | 0 | `PASS`。 |
| `git diff --check`、`git diff --cached --check` | 各 0 | `PASS`。 |

Release 仍有 `AdjustmentNativeTextField.swift` 的 actor 隔離警告及 `LocalAdjustmentsPanel.swift` 的 capture 警告。Mac 安裝與啟動為 `NOT RUN`。

### 修正交接

- 狀態 `DONE_WITH_CONCERNS`。Codex 寫入 `codex/mac-grid-return-position`，起點為本機 `origin/main` `f66a65f05ff8949dc2b0185e745ff860bd568dee`。遠端即時核對出碼 128，GitHub 網域無法解析。
- 受驗產品提交為 `d94d5a101a744250e3a68f18ee33022dadf11fde`。測試與建置使用提交前的相同程式樹。變更為 `Sources/LumaHarborApp/ViewModels/LibraryViewModel.swift`、`Sources/LumaHarborApp/Views/LibraryGridView.swift`、`Tests/LumaHarborAppTests/LibraryQueryWiringTests.swift`、`Tests/LumaHarborAppTests/EditorWorkflowUXContractTests.swift`。本報告與 `docs/coordination/CURRENT.md` 另存一筆文件提交。兩筆提交均在本機，交接工作樹乾淨。
- Mac 20,000 張合成圖庫的修正後介面複驗為 `NOT RUN`。下一步由 Claude 審查並用該圖庫複驗首次編輯後、未編輯及切圖後返回時的格線位置。

## PR #48 介面複驗

2026-12-10，Codex 以 `origin/codex/mac-grid-return-position` 的 `6907223aa7bc11704a4eaf5f8fcdabe47e43af2c` 為受驗版本，建立獨立 worktree 與 `codex/mac-grid-return-recheck` 分支。整合基準為 `origin/main` `1c42b53f538bbe34c5f8ab99b1730d5f35999ff1`。Mac Release 版本為 0.1.1（build 5），測試環境為 macOS 26.7.4（arm64）。

### 建置、隔離與掃描 `PASS`

- `Scripts/build-app-bundle.sh release` 出碼 0，耗時 56.39 秒。`codesign --verify --deep --strict build/LumaHarbor.app` 與 `Scripts/verify-release-privacy.sh build/LumaHarbor.app` 均出碼 0。建置仍有 `AdjustmentNativeTextField.swift` 的 actor 隔離警告與 `LocalAdjustmentsPanel.swift` 的 capture 警告。
- 測試副本採用獨立 bundle ID、顯示名稱與 ad-hoc 簽章，簽章和隱私檢查均通過。`diff -qr` 與 `cmp -s` 確認資源及去除簽章後的可執行檔與建置產物一致，出碼均為 0。以 `CFFIXED_USER_HOME` 使用新建的隔離 HOME，啟動與掃描完成後重開時，`lsof` 均確認程序開啟的是隔離的 `library.sqlite`。
- 從 App 加入合成圖庫，從台灣時間 11:33:15.403 到 `library.last_scan_at` 記錄的 12:22:39.803，耗時 **49 分 24.4 秒**。以 `sqlite3 -readonly` 執行 `SELECT status, COUNT(*), COUNT(DISTINCT edge_digest) FROM photo GROUP BY status`，出碼 0，結果為 `ready|20000|20000`。掃描完重開後，介面操作曾因 macOS 鎖定暫停。使用者解鎖後沿用同一個隔離索引，開始以下操作。原圖庫目錄及 SQLite 檔案的修改時間、大小與 inode 於複驗前後一致。

### A. 首次編輯後返回 `PASS`

依檔名 A–Z 排序，從格線末端（捲軸 `1`）開啟 `SYN19989.ARW`。這張合成照片有前次複驗留下的 `+0.1` 曝光，先重設為 `0.0` 並等「已儲存」，再加到 `+0.1`。看到「已儲存」後按「回到相片庫」。約 **2.30 秒**取得第一份無障礙快照，捲軸約 `0.99963`，可讀範圍為 `SYN19978.ARW` 至 `SYN19993.ARW`。畫面也確認 `SYN19989.ARW` 位於可視範圍，沒有觀察到回到開頭。時間從送出返回操作量到第一份可讀快照，包含工具等待與擷取時間。複驗後的唯讀索引查詢回傳 `has_edits = 1`。

### B. 未編輯直接返回 `PASS`

捲到格線約 75% 處，開啟 `SYN15000.ARW`。不調整任何數值，直接按「回到相片庫」。返回後的捲軸約 `0.75016`，目標出現在 `SYN14990.ARW` 至 `SYN15011.ARW` 的讀值範圍內。

### C. 編輯器換圖後返回 `PASS`

在完整圖庫開啟 `SYN19000.ARW`。以相片選單的「下一張照片」快捷鍵 `⌘]` 換圖，核對視窗標題為 `SYN19010.ARW` 再點「回到相片庫」。返回後的捲軸約 `0.95073`，可讀範圍為 `SYN19000.ARW` 至 `SYN19021.ARW`，目標在這個範圍中間。

### D. 返回錨點只使用一次 `PASS`

接續 C，將格線捲軸從約 `0.95073` 捲到 `0.93`，再捲到 `0.92`。第一份快照移到 `SYN18586.ARW` 至 `SYN18607.ARW`，第二份移到 `SYN18386.ARW` 至 `SYN18407.ARW`。兩次捲動後都保持在新位置，沒有回到 `SYN19010.ARW`。

### E. 被篩掉的照片不觸發返回捲動 `PASS`

編輯器的搜尋欄用於搜尋調整工具。採用評分案例，在格線先套用「未評分」，從末端開啟 `SYN19996.ARW`，在編輯器用相片選單評為五星，使它落出作用中的篩選。返回後第一份快照的捲軸為 `0`，讀到 `SYN00000.ARW` 至 `SYN00013.ARW`。再手動捲到底，仍可見 `SYN19999.ARW`，未出現 `SYN19996.ARW`。另一輪以 `SYN19997` 精確搜尋和「未評分」測試，改評五星後返回顯示「找不到符合搜尋條件的照片」。解除篩選後，兩張測試照重現五星標記。測試後將兩張照片還原為未評分，唯讀索引確認評分均為 0。

### F. 複掃期間全選回歸 `PASS`

清空搜尋與評分篩選，開始重新掃描。進入選取模式後點 `SYN00000.ARW`，格線顯示 `1 已選取`，同時掃描中有 416 張。按 `⌘A`，下一份快照在「掃描中── 480 張照片」時已顯示 `20000 已選取`。記錄結果後停止複掃。

本輪介面 A 至 F 共 6 項 `PASS`，`FAIL` 與 `NOT RUN` 均為 0。本輪重新建置並執行 Mac 介面複驗，`swift test` 為 `NOT RUN`，前一節保留 PR #48 的完整自動測試結果。測試 App 已關閉，測試副本與隔離 HOME 已移到垃圾桶，20,000 張合成 RAW 皆保留。此次提交僅更新本報告與 `docs/coordination/CURRENT.md`。
