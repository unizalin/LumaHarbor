# iPad 圖庫批次匯出驗證

## 狀態

`DONE_WITH_CONCERNS`。完整測試與未簽章 iPad Release 建置均為 `PASS`。實體 iPad 的 IPAD-F2 複驗為 `NOT RUN`。

## Git 狀態

- 寫入代理為 Codex。驗證基底為本機 `origin/main` 的 `0763105340550d880d7f6c6350d12a0453188c4c`。與 `CURRENT.md` 記載的 `5797883` 相比，基底只包含 `CURRENT.md` 的差異。
- 指定工作樹使用 `codex/ipad-batch-export`，沒有 upstream。Git 建立 `index.lock` 時回傳 `Operation not permitted`，原工作樹 HEAD 仍為基底，相對本機 `origin/main` ahead 0、behind 0。
- 在工作樹的忽略目錄內建立獨立 Git 儲存庫，逐一暫存精確路徑。產品提交 `111c0322f274bec642836efdc8278e339ad8f004` 以基底為 parent。驗證報告提交直接接在產品提交後，兩筆提交一起交付於 `.build/ipad-batch-export-evidence/ipad-batch-export.bundle`。所有 Git 操作都在本機執行。

## 變更

原實體 iPad 的 IPAD-F2 為 `FAIL`。在外接來源選取 S1、S2 後，「批次操作」缺少「匯出…」。Mac `LibraryViewModel` 已用 `BatchExportQueue` 驅動 `PhotoExporter`。iPad 的 `PadEditorView` 已用 `PadExportOptionsSheet` 和 `PadExportOptions` 建立單張匯出請求，再由 `PhotoExporter` 以全解析度重解碼並匯出。

- `PadLibraryGrid.swift` 對一張以上的選取提供「匯出…」。開啟時保存完整選取，包括已離開保留頁面的照片。可見照片按圖庫順序匯出，其餘以照片 ID 排定順序。
- `PadEditorExportViews.swift` 共用格式、品質、尺寸、位元深度、DPI 與 EXIF 控制項。批次選一次目的資料夾，呈現已處理張數，並顯示成功、失敗及已取消的張數。取消保留已完成的輸出。
- `PadBatchExporter.swift` 逐張解析選取的照片，並在來源及目的地的存取權限範圍內使用共用 `BatchExportQueue` 和 `PhotoExporter`。`ScopedFolderAccess.swift` 在非同步匯出期間維持 `NSFileCoordinator` 的來源讀取與資料夾寫入協調。[Apple 目錄存取文件](https://developer.apple.com/documentation/uikit/providing-access-to-directories)
- `PhotoDocumentStore.swift` 和 `SidecarRepository.swift` 提供外接照片的唯讀編輯查詢，依既有優先順序讀取可攜 sidecar、本機備援與舊文件編輯。App Copies 由文件儲存層取得工作檔與儲存的編輯。
- `BatchExportQueue.swift` 提供逐張執行、取消和結果計數。`PhotoExporter.swift` 用既有命名規則加序號。若渲染期間有其他寫入者占用原先選好的名稱，會以已渲染的暫存檔改用下一個可用名稱。
- 八份 `Sources/Localization/Resources/*/Localizable.strings` 新增相同的六個鍵。`PadBatchExporterTests.swift`、`BatchExportQueueTests.swift`、`PhotoDocumentEditorLibraryOpenTests.swift` 涵蓋混合來源、取消、同名檔與唯讀編輯查詢。

## 驗證

| 指令 | 出碼 | 結果 |
| --- | ---: | --- |
| `swift test --filter BatchExportQueueTests` | 1 | 修正前 `FAIL`，14 項，13 通過、0 跳過、1 失敗。渲染期間出現同名檔時，原實作沒有改用序號。 |
| `swift test --filter 'BatchExportQueueTests\|PadBatchExporterTests\|PhotoDocumentEditorLibraryOpenTests\|LocalizationKeyParityContractTests'` | 0 | 階段驗證 `PASS`，46 項，46 通過、0 跳過、0 失敗。 |
| `swift test` | 0 | 最終產品樹 `PASS`，2,867 項，2,844 通過、23 `SKIPPED`、0 失敗。 |
| `xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Release -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build` | 0 | 最終產品樹 `PASS`，`BUILD SUCCEEDED`。此指令只建置。 |
| `plutil -lint Sources/Localization/Resources/{de,en,es,fr,ja,ko,zh-Hans,zh-Hant}.lproj/Localizable.strings` | 0 | `PASS`，八語字串檔均可剖析。完整 Swift 測試也通過八語鍵值與原始碼引用覆蓋檢查。 |
| `Scripts/verify-release-privacy.sh "$ipad_bundle"` | 0 | `PASS`，掃描本次未簽章 iPad Release 產物。變數指向 Release 建置的 App bundle。 |
| `Scripts/verify-release-privacy.sh .build/ipad-batch-export-evidence/added-lines.txt` | 0 | `PASS`，掃描產品提交的新增行。 |
| `git diff --check` 及交付庫的 `git diff --cached --check` | 0 | `PASS`。 |

完整測試的 23 項 `SKIPPED` 包含 14 項私人 RAW 素材、3 項私人 Lightroom XMP 素材及 6 項需明確啟用的效能測試。本次新增的混合來源、同名競爭、序號和取消測試皆通過。混合來源測試以 POSIX 唯讀資料夾和合成 RAW 模擬外接原檔，核對兩張輸出尺寸、現有檔案與原檔的位元組，以及單張失敗後的批次結果。

## Dirty files

原工作樹有本次 19 個產品與測試檔及此報告的未暫存變更。交付庫的兩筆提交包含這些變更。`CURRENT.md` 內容與基底一致。

## 待驗收與風險

實體 iPad 安裝、啟動與 IPAD-F2 複驗皆為 `NOT RUN`。真機仍需驗證 Files 選擇器、USB 唯讀來源、第三方 Files provider 權限及連續全解析度匯出的記憶體峰值。取消採合作式處理，全解析度解碼或編碼期間可能需要等待目前階段返回。

## 下一步

在有 Git 工作樹寫入權限的環境取得交付的兩筆提交，使用該產品提交的簽章 iPad Release 重跑 IPAD-F2。選取 S1、S2，匯出至已有同名檔的可寫資料夾，核對兩張成品、序號、來源雜湊與完成計數，再以同一選取重跑取消流程。
