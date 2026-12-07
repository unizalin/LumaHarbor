# 外接來源的可攜編輯驗證

## 狀態

`DONE_WITH_CONCERNS`。實體 iPad 與 Mac 的同一顆 USB 磁碟交接仍為 `NOT RUN`。

## Git 狀態

- Codex 使用既有的 `codex/external-sidecar-authority` 工作樹。直接基底為 `codex/selective-sync` 的 `8a4ee82e7796f90ad364657e1ef95183fa6e885f`，追蹤到的整合基準為 `origin/main` 的 `acac409e13194ffa3f120772eeb434a64c151f99`。
- 開始時只有 `Tests/EditorCoreTests/PhotoDocumentEditorLibraryOpenTests.swift` 有上一輪的未提交變更。本輪保留並補強這些測試。
- 受驗產品提交為 `7a6fc8f00ace67510a2d8219252f8b156bd5a8f2`（`fix: persist indexed external edits in portable sidecars`）。本報告與 `CURRENT.md` 另以 `docs: record external sidecar authority verification` 保存。
- 交付分支比直接基底超前 2 筆、落後 0 筆，比本機 `origin/main` 超前 13 筆、落後 0 筆。分支沒有 upstream，兩筆變更均只提交至本機。

## 變更

- 可寫來源使用 `.lumaharbor/edits/<photo-id>.json`。兩端沿用 `.lumaharbor/library.json` 的照片 UUID。初次掃描若只能把身分存於本機，恢復可寫後，iPad 會先發布該身分，再回寫編輯。Sidecar 維持 v5。舊文件缺少綁定資料時可從既有來源索引或本機 sidecar 恢復。
- iPad 每次載入都比較可攜 sidecar 與 `IndexedEdits`。先比 `modifiedAt`，同秒再比較檔案修改時間，完全相同時採可攜副本。本機副本較新時先備份舊可攜檔、原子寫回，再將本機副本改名為備份。只有權限或唯讀寫入錯誤會啟用本機 fallback。成功使用 fallback 時，iPad 在該次 App 執行中對每個來源顯示一次八語提示。
- 批次同步、單步復原、編輯器開啟與快照重用解析結果。掃描用解析結果更新徽章。匯出預檢會核對保存狀態，並保留正開啟照片的即時調整。如果 RAW 指紋不符，拒絕載入及覆寫 sidecar，並回報錯誤。Mac 批次匯出將讀取失敗的照片列入逐張結果，其餘照片照常匯出。

| 範圍 | 路徑 |
| --- | --- |
| 可攜儲存、身分與原子寫入 | `Sources/PhotoLibraryCore/Documents/PhotoDocumentStore.swift`、`Sources/PhotoLibraryCore/Service/PhotoLibraryService.swift`、`Sources/PhotoLibraryCore/Sidecar/{AtomicFileWriter,SidecarRepository}.swift` |
| 文件綁定與錯誤訊息 | `Sources/EditorCore/{PhotoDocumentEditor,SafeErrorPresentation}.swift` |
| iPad 提示、匯出與服務接線 | `Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/{PadAppServices,PadEditorView,PadRootView}.swift` |
| Mac 匯出預檢 | `Sources/LumaHarborApp/ViewModels/LibraryViewModel.swift`、`Sources/RawProcessingCore/Export/BatchExportQueue.swift` |
| 本地化 | `Sources/Localization/Resources/{de,en,es,fr,ja,ko,zh-Hans,zh-Hant}.lproj/Localizable.strings` |
| 回歸測試 | `Tests/EditorCoreTests/PhotoDocumentEditorLibraryOpenTests.swift`、`Tests/LumaHarborAppTests/ExportOptionsWiringTests.swift` |
| 協作與驗證 | `docs/coordination/CURRENT.md`、本報告 |

## 驗證

合成測試使用 S1–S6。iPad 路徑經由綁定文件的編輯器與含 `PhotoDocumentStore` 的圖庫服務執行。Mac 路徑使用新建圖庫服務，從同一個來源資料夾重新掃描。

| 命令 | 出碼 | 結果 |
| --- | ---: | --- |
| `swift test --filter 'PhotoDocumentEditorLibraryOpenTests/test(IndexedExternal\|LegacyIndexedExternal)'` | 1 | 修正前 `FAIL`。7 項測試出現 20 個失敗斷言。包括 Mac 讀不到 iPad 存檔，iPad 讀到舊值，以及 RAW 變更後仍寫入本機副本。 |
| `swift test --filter 'PhotoDocumentEditorLibraryOpenTests/testFirstReadOnlyScan'` | 1 | 修正前 `FAIL`。初次掃描唯讀時未發布身分，Mac 重掃配發不同 UUID。1 項測試，2 個失敗斷言。 |
| `swift test --filter testIndexedBatchExportReportsChangedRAWAndContinuesWithOtherPhotos` | 1 | 修正前 `FAIL`。批次匯出忽略指紋不符，以中性值匯出。1 項測試，1 個失敗斷言。 |
| `swift test` | 0 | `PASS`。2,854 項，2,844 通過、10 跳過、0 失敗。 |
| `LUMAHARBOR_SCRATCH_PATH=.build/external-sidecar-mac Scripts/build-app-bundle.sh release` | 0 | `PASS`。Mac Release。 |
| `xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Release -destination 'generic/platform=iOS' -derivedDataPath .build/external-sidecar-ipad -jobs 4 CODE_SIGNING_ALLOWED=NO build` | 0 | `PASS`。未簽章 iPad Release。 |
| `Scripts/verify-release-privacy.sh build/LumaHarbor.app` | 0 | `PASS`。Mac Release。 |
| `Scripts/verify-release-privacy.sh .build/external-sidecar-ipad/Build/Products/Release-iphoneos/LumaHarborPad.app` | 0 | `PASS`。iPad Release。 |
| `Scripts/verify-release-privacy.sh .build/external-sidecar-evidence/added-lines.patch` | 0 | `PASS`。從直接基底起的新增內容。 |
| `codesign --verify --deep --strict build/LumaHarbor.app` | 0 | `PASS`。Mac ad-hoc 簽章。 |
| `plutil -lint -- Sources/Localization/Resources/*.lproj/Localizable.strings` | 0 | `PASS`。八個字串表。 |
| `git diff --check` | 0 | `PASS`。 |
| `git ls-remote origin refs/heads/main` | 128 | `FAIL`。環境無法解析遠端主機，依使用者指定的基底與本機追蹤參照核對。 |

| 驗收 | 狀態 |
| --- | --- |
| iPad 編輯和快照寫入後，Mac 讀回相同照片 ID、sidecar URL 與內容。Mac 修改並刪除快照後，iPad 重掃與重開採可攜版本。 | `PASS` |
| 模擬唯讀的 fallback、同來源提示去重、恢復可寫時的回寫與雙份備份、初次唯讀掃描的 ID 發布。 | `PASS` |
| 舊 `IndexedEdits` 的時間戳優先順序、mtime 同秒判定、遷移後以新文件儲存實例重讀。 | `PASS` |
| 外接來源批次同步與單步復原後，編輯器讀回同樣的曝光值。 | `PASS` |
| RAW 變更後，兩端拒絕讀寫舊編輯，兩份原始 sidecar 內容保留。Mac 批次匯出回報失配並完成其他照片。 | `PASS` |
| 實體 iPad 寫入 USB，卸載並換接同一顆 USB 到 Mac，讀回後修改，再接回 iPad 重開。 | `NOT RUN` |
| 實體 SD、USB 與網路來源的唯讀權限切換、沙盒存取及提示顯示。 | `NOT RUN` |

預設測試有 10 項 `SKIPPED`。包括 6 項需手動開啟的效能測試、3 項未配置的 Lightroom XMP 素材測試，以及 1 項未配置輸出的參考 TIFF 測試。

## 未提交檔案

無。

## 顧慮與待驗

- 未初始化且唯讀的來源無法發布身分。恢復寫入後，若有另一份 manifest 已先為同一路徑配發身分，會拒絕覆寫並保留本機副本。
- 八語字串表已通過語法檢查。實體 iPad 的提示外觀、實際掛載權限與跨裝置 I/O 尚待驗收。

## 下一步

以 S1、S2 做實體 iPad → 同一顆 USB → Mac → iPad 往返。核對曝光、快照、同步復原結果與照片 ID，將結果補到本報告。保留現有分支與工作樹。

## 建議技能

- `verification-before-completion`
