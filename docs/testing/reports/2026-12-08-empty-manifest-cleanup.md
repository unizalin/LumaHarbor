# AI-F1 外接來源空管理檔清理驗證

- 驗證日期為 2026-12-09。環境為 Apple Silicon、macOS 26.7.4、Xcode 27.2（27B52）及 Swift 6.4.2。
- 分支為 `codex/empty-manifest-cleanup`，基準為本機 `origin/main` 的 `b61f755467f067a707cfbd13c9c8900b9b841c22`。`CURRENT.md` 的已驗證基準 `9b791db` 到此提交只有協作文件差異。遠端查詢因 DNS 解析失敗，出碼 128。
- 受驗產品提交為 `ee343418dbcae97aac891bcd95eebb847fba7fee`。下列最終驗證使用與該提交相同的產品檔案。

## 根因與修正

加入可寫來源時，`PhotoLibraryService` 會寫入初始的空 `library.json`。Mac 與 iPad 都呼叫 `removeLibrary(id:)` 移除註冊來源。原本此方法只清除本機書籤、索引與記憶體狀態，因此誤加外接卡根目錄後移除來源，卡上會留下 `.lumaharbor/library.json`。

本機書籤與索引移除成功後，服務在釋放來源存取授權前嘗試清理。清理以來源根目錄的 `.lumaharbor` 為限，須同時符合以下條件。

- 來源與管理目錄可寫。`.lumaharbor` 是實體目錄，`library.json` 是一般檔案。
- `library.json` 可依支援的版本解析，`libraryID` 與移除的來源相符，且 `photos` 為空陣列。
- 其他項目只允許檔名為 `._*` 且具有 AppleDouble 檔頭的一般檔案。其餘檔案及子目錄一律阻止清理，包含 edits、snapshots、備份、quarantine 和符號連結。

清理逐一刪除已核准的檔案，重新確認目錄為空後才移除目錄。唯讀、權限及離線錯誤只留下不含路徑的系統日誌，本機移除仍然成功。裝置若在清理途中中斷，可能留下未清完的管理檔。移除時會使該來源尚未完成的掃描失去寫回資格，避免重建剛刪除的 manifest。加入來源與一般掃描沿用原有流程。iPad 的移除確認保留 RAW 和 sidecar 的說明。

## 驗證結果

| 指令或項目 | 狀態 | 出碼 | 測試數 | 通過 | 跳過 | 失敗 |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| `swift test` | `PASS` | 0 | 2,882 | 2,859 | 23 | 0 |
| `Scripts/build-app-bundle.sh release` | `PASS` | 0 | — | — | — | — |
| `xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Release -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build` | `PASS` | 0 | — | — | — | — |
| `codesign --verify --deep --strict build/LumaHarbor.app` | `PASS` | 0 | — | — | — | — |
| `Scripts/verify-release-privacy.sh build/LumaHarbor.app` | `PASS` | 0 | — | — | — | — |
| `Scripts/verify-release-privacy.sh "$task_ipad_bundle"` | `PASS` | 0 | — | — | — | — |
| `git diff --check` | `PASS` | 0 | — | — | — | — |
| 在實體 iPad 用可寫及唯讀外接 SD 卡複驗移除來源 | `NOT RUN` | — | — | — | — | — |

Mac 建置以 `LUMAHARBOR_SCRATCH_PATH` 將 SwiftPM Release 暫存產物放在此工作樹下的忽略目錄。iPad 隱私掃描的 `task_ipad_bundle` 指向本輪未簽章 Release 建置產生的 App。

完整套件中，`LibraryRemovalSafetyTests` 的 14 項全數通過，涵蓋空管理檔、AppleDouble、既有照片與編輯、其他內容、ID 不符、損毀 JSON、唯讀來源及目錄、離線、符號連結、掃描寫回及其他來源。23 項 `SKIPPED` 包含未設定 RAW 素材的 14 項、未設定 Lightroom XMP 素材的 3 項，以及預設未啟用的效能與 ABBA 驗測 6 項。

修正前執行 `swift test --filter LibraryRemovalSafetyTests`，出碼 1，13 項中 11 通過、0 跳過、2 失敗。兩個失敗案例都確認空管理目錄仍然存在。第一次修正後執行 `swift test --filter 'LibraryRemovalSafetyTests|LibrarySourceRecoveryTests|PadLibraryAccessibilityContractTests'`，出碼 1，72 項中 70 通過、0 跳過、2 失敗。共 3 個斷言失敗，分別是同一案例的兩個檔案保留斷言及一個舊版確認文案斷言。確認 Foundation 在 macOS 略過 `._*` 後，改用底層列舉並修正 iPad 文案測試。表列完整測試涵蓋這兩個問題的修正。
