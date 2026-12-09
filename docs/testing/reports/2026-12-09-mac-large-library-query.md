# Mac 大型圖庫查詢驗測

- 日期 2026-12-09。分支 `codex/mac-library-bounded-query`。Codex 為寫入者，Claude 負責唯讀介面複驗。
- 起點為任務指定的 `origin/main`，完整 SHA 為 `43301998fea72e5253dc632880481c7ab0c4c072`。工作樹起始乾淨。
- 受驗產品提交為 `2b1a92cbab2c08241b5732d8c41f25db203546b9`。測試與建置採提交前的相同程式樹。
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

## 交接

- 狀態 `DONE_WITH_CONCERNS`。產品提交包含 `LibraryViewModel.swift`、`LibraryQueryWiringTests.swift`、`EditorWorkflowUXContractTests.swift`、`LibraryPerformanceBudgetTests.swift`。本報告與 `CURRENT.md` 另存一個本機提交。
- `NOT RUN` Mac Release 安裝、啟動、實際縮圖顯示及互動驗收。
- 下一步由 Claude 在本機建置產物上複驗首批縮圖、分頁中切換搜尋／排序／篩選／來源、全選、Shift 跨頁、方向鍵、錨點和空圖庫。分支維持唯讀審查，工作樹無待交接的未提交變更。
