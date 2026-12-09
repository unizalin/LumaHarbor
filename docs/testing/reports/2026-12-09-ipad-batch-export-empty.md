# IPAD-F2 批次匯出空結果修正驗證

## 狀態

`DONE_WITH_CONCERNS`。完整 Swift 測試、Mac Release 與未簽章 iPad Release 均為 `PASS`。簽章安裝、啟動與 IPAD-F2 實機複驗為 `NOT RUN`。

- 分支為 `codex/ipad-batch-export-empty`。基底為 `origin/main` 的 `c7a358be64a5454132ca74bbb405dbca1f9516d1`，相對實機安裝所用的 `7741c1a` 只有協調文件差異。
- 受驗產品提交為 `6d8128938462f4d89209a7ed15a93d5d98e2c921`。本報告由另一筆提交承接。
- 建置環境為 Xcode 27.2（27B52）與 Swift 6.4.2。Mac 與未簽章 iPad 產物均讀回 0.1.1（build 5）。

## 重現與根因

Claude 回報在 11 吋 iPad Pro（第 3 代，iPadOS 27.3）上三次重現 `FAIL`。從圖庫選取兩張 App 複本照片，以 JPEG 90% 匯出到「我的 iPad」裡的空資料夾。Files 選擇器關閉後立即顯示成功 0、失敗 0，沒有已取消列。等待 15 秒後數字相同，重新打開資料夾仍為空。驗收依據為 iPad 4.9 與 iPad UI/UX 狀態契約。 [原 IPAD-F2 驗證](2026-12-08-ipad-batch-export.md) · [iPad UI/UX 狀態契約](../../superpowers/specs/2026-08-30-ipad-ui-ux-state-contract.md)

| 檢查項目 | 核對結果 |
| --- | --- |
| (a) 選取交接 | 舊版 `PadLibraryGrid` 用獨立布林值開啟 `.sheet(isPresented:)`，由內容閉包讀取另一份初始值為 `[]` 的 `@State`。開啟面板時缺少與該次呈現綁定的照片 ID。修正前的 iPad 原始碼測試抓到這個接線缺口。macOS 整合測試把空 ID 陣列送進實際 `PadBatchExporter`，得到 `totalCount == 0`、所有計數為 0，且資料夾仍為空。這個輸入完整重現回報的結果。實體 iPad 上舊閉包的實際取值仍是依程式路徑與重現結果推定。 |
| (b) 全部略過 | `BatchExportQueue` 會把 `.skipped` 記入 `skippedCount`，舊畫面省略該列。iPad 批次路徑會指定 `.increment`。既有混合來源測試即使選項帶入 `.skip`，遇到同名檔仍產生兩張有序號的輸出並保留既有檔案，略過 0 張。 |
| (c) 進度或結果畫面切換 | 舊版在同一次主執行緒回呼中先設進度再指派 `exportTask`，期間沒有 `await`。若輸入為空，佇列送出初始進度後立即回傳，畫面可直接進入結果。新原始碼測試確認執行中的畫面由明確階段驅動，等佇列回傳才切換到結果。 |
| (d) Files 與檔案協調 | `FolderPickerHandoffTests` 通過選取／關閉的兩種順序與取消測試。macOS 整合測試走實際 App 複本解析、`ScopedFolderAccess`、`FileCoordination` 與匯出器。同一個選擇器交接結果傳入兩個有效 ID 時產生兩張可讀取的 JPEG。把一般檔案當作目的地時，佇列回報總數 2、失敗 2，並帶出失敗訊息。實體 iPad 的 Files security scope 與 provider 權限仍待裝置複驗。 |

## 產品變更

- `PadLibraryGrid.swift` 將 `PadBatchExportSelection` 當作 `.sheet(item:)` 的呈現值。快照保留可見照片的圖庫順序，並納入已離開保留頁面的所選 ID。
- `PadBatchExporter.swift` 定義可由 macOS SwiftPM 測試的選取快照。測試確認圖庫清除選取後，原快照仍會把兩張照片交給匯出器。匯出佇列、檔案協調與命名策略沿用既有流程。
- `PadEditorExportViews.swift` 在批次匯出進行中顯示進度，完成時顯示照片總數，有略過項目時顯示「已略過」。收到空清單時顯示回到圖庫重新選取的提示。變更位於 `PadBatchExportSheet`。
- 八份 `Sources/Localization/Resources/*/Localizable.strings` 補齊照片總數、已略過和空清單提示。回歸測試在 `PadBatchExporterTests.swift` 和 `PadEditorExportContractTests.swift`。

## 驗證

| 指令 | 出碼 | 結果 |
| --- | ---: | --- |
| `swift test --filter 'PadBatchExporterTests\|PadEditorExportContractTests\|FolderPickerHandoffTests\|BatchExportQueueTests'` | 1 | 修正前預期 `FAIL`。33 項，30 通過、0 跳過、3 失敗。空結果重現與兩個目的地對照通過。選取接線、進度切換及結果顯示的三項原始碼測試失敗。 |
| `swift test --filter 'PadBatchExporterTests\|PadEditorExportContractTests\|FolderPickerHandoffTests\|BatchExportQueueTests\|LocalizationKeyParityContractTests'` | 0 | 修正後 `PASS`，42 項全數通過，0 跳過、0 失敗。 |
| `swift test` | 0 | `PASS`，2,886 項，2,863 通過、23 `SKIPPED`、0 失敗。 |
| `Scripts/build-app-bundle.sh release` | 0 | Mac Release `PASS`。只建置 App，無測試。 |
| `xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Release -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build` | 0 | 未簽章 iPad Release `PASS`，`BUILD SUCCEEDED`。只建置 App，無測試。 |
| `plutil -lint Sources/Localization/Resources/{de,en,es,fr,ja,ko,zh-Hans,zh-Hant}.lproj/Localizable.strings` | 0 | 八種語言的字串檔均可剖析。 |
| `codesign --verify --deep --strict build/LumaHarbor.app` | 0 | Mac Release 的臨時簽章驗證 `PASS`。 |
| `Scripts/verify-release-privacy.sh build/LumaHarbor.app`、`Scripts/verify-release-privacy.sh "$ipad_bundle"` | 0 | 兩端 Release 產物的隱私掃描 `PASS`。`ipad_bundle` 指向本次未簽章 App。 |
| `git diff --check`、`git diff --cached --check` | 0 | 變更及暫存內容的空白檢查 `PASS`。 |

23 項 `SKIPPED` 包含 14 項需私人 RAW 素材、3 項需私人 Lightroom XMP 素材、6 項需明確啟用的效能測試。指令輸出留在本機忽略目錄 `.build/ipad-batch-export-empty-evidence/`。

## Git 工作樹

預設 Git index 無法建立 `index.lock`，`git add` 出碼為 128，錯誤為 `Operation not permitted`。本次用 `.build/ipad-batch-export-empty-evidence/temporary-index` 按明確路徑暫存，提交寫入指定分支。預設 index 停在基底，因此一般 `git status` 會顯示基底與目前提交的差異。使用本次 index 檢查暫存狀態，使用 `git diff HEAD` 檢查工作樹相對提交的差異。`CURRENT.md` 內容與基底一致。所有提交操作均在本機執行。

## 實機複驗

`NOT RUN`。由 Claude 在實體 iPad 安裝受驗產品提交的簽章 Release，重跑同一組兩張 App 複本的 JPEG 90% 匯出。核對總數 2、成功 2、失敗 0，並在 Files 確認兩張 JPEG 可開啟。此輪裝置驗證也用來確認從 Files 選取資料夾後的存取權限。
