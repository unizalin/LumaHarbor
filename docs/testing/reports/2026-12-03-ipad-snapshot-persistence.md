# iPad 快照持久化驗測與交接

日期 2026-12-03。候選版本 0.1.1（build 5）。狀態 `DONE`。兩端已部署 0.1.1（build 5），實體 iPad 冷啟驗收通過。

## 基準與提交

- 寫入者為 Codex，工作範圍在獨立的 `codex/ipad-snapshot-persistence` 工作樹。
- PR 基準 `origin/main` 為 `9b86f81cbac4237e565c4225ec67fe5446fcecae`。部署前兩端安裝 0.1.0（build 4）。
- 產品提交 `59269d6e90bc30745c3e5f722bff82595d649350`。回歸測試提交 `75722c05cc0898fe935410c9b614a9738140147e`。本報告和 `CURRENT.md` 隨後以文件提交加入，精確分支 HEAD 用 `git rev-parse codex/ipad-snapshot-persistence` 查詢。

## 修改範圍

| 檔案 | 變更 |
| --- | --- |
| `Sources/PhotoLibraryCore/Documents/PhotoDocumentStore.swift`、`Sources/PhotoLibraryCore/Sidecar/SidecarRepository.swift` | 用同一份 Sidecar v5 同步載入調整與快照，沿用原子寫入。清空快照保留目前調整、策展及已保留的欄位。iPad 的調整與快照寫入遇到損毀或未支援格式時保留原檔。 |
| `Sources/EditorCore/PhotoDocumentEditor.swift`、`Sources/EditorCore/EditorSession.swift`、`Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadRootView.swift` | 以文件 UUID 寫入快照，所有 iPad 開啟路徑載入快照；關閉或換圖前等待寫入，轉場中停用快照修改。Mac 保留原本的快照接線與執行路徑。 |
| `Resources/Info.plist`、`Apps/LumaHarborPad.xcodeproj/project.pbxproj`、`Apps/LumaHarborPad.swiftpm/Package.swift` | Mac bundle、iPad Xcode Debug／Release 與 App Playground 版本同步為 0.1.1（build 5）。 |
| `Tests/EditorCoreTests/PhotoDocumentEditorTests.swift` | 修正前八項，P2 修正後十項快照整合測試。使用新的 Store 實例讀回調整筆刷遮罩，覆蓋建立、改名、複製、刪除最後一筆、切圖、舊 sidecar、首次自動儲存、轉場與錯誤重試。 |
| `docs/coordination/CURRENT.md`、本報告 | 記錄候選、驗測證據與剩餘關卡。 |

## PASS（P2 修正前基準）

| 檢查 | 命令及結果 |
| --- | --- |
| SwiftPM 完整套件 | `swift test --scratch-path <QA>/swift --jobs 6`，exit 0。總計 2,764 項，2,742 通過、22 跳過、0 失敗。新增快照案例 8／8。 |
| 嚴格並行建置 | `swift build --scratch-path <QA>/strict --jobs 4 -Xswiftc -strict-concurrency=complete`，exit 0。輸出含現有 `LocalAdjustmentsPanel.swift` 與 `LumaHarborMainApp.swift` 的並行警告。 |
| iPad generic Release | `xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Release -destination 'generic/platform=iOS' -derivedDataPath <QA>/derived -jobs 4 CODE_SIGNING_ALLOWED=NO build`，exit 0。產物讀回 0.1.1（build 5）。 |
| 隱私與差異 | `Scripts/verify-release-privacy.sh <iPad app bundle>`、`git diff --check` 均 exit 0。核對新增的程式、測試與文件，未發現私人絕對路徑、開發 Team 或憑證模式。 |
| 版本設定 | `plutil -lint Resources/Info.plist Apps/LumaHarborPad.xcodeproj/project.pbxproj`，exit 0。SwiftPM 版本契約通過。 |

## FAIL（修正前的 RED）

- 基準加四項回歸測試，`swift test --scratch-path <QA>/swift --jobs 7 --filter 'PhotoDocumentEditorTests/testSnapshots'` exit 1。執行四項，11 次斷言失敗，確認重開讀不到快照、切圖後丟失快照，以及舊 sidecar 無法寫入新快照。
- 針對唯讀複核發現的轉場與損毀邊界，`swift test --scratch-path <QA>/swift --jobs 6 --filter 'PhotoDocumentEditorTests/testSnapshots(CannotChange|DoNotReplace)'` exit 1。執行兩項、五次斷言失敗；涵蓋關閉期間修改與損毀 sidecar 的重試。
- 將損毀案例加入調整自動寫入後，`swift test --scratch-path <QA>/swift --jobs 6 --filter 'PhotoDocumentEditorTests/testSnapshotsDoNotReplaceADamagedSidecarDuringSaveRetry'` exit 1。執行一項、六次斷言失敗。上述三組案例皆已納入最終 PASS。

## SKIPPED

- SwiftPM 跳過 22 項既有選用案例。原因包含缺少外部 RAW／Lightroom／外接媒體驗測素材，以及需要另行啟用的效能量測。

## NOT RUN（候選階段）

- **NOT RUN**　實體 iPad 安裝 0.1.1，建立快照 → 完全終止 App → 重開同一份 RAW → 核對快照。依本任務要求，兩端均未重新部署。新的 Store 實例測試已通過。
- **NOT RUN**　VoiceOver 手指畫布直通，以及實體鍵盤曝光欄 Return／Esc，沿用原先延後決定。

## Claude 唯讀審查

2026-12-03，Codex 在上一輪 PR #3 審查工作中，於 Claude 桌面版開啟無痕對話，以 Opus 5.5（中）唯讀檢視 `9b86f81cbac4237e565c4225ec67fe5446fcecae` 到 `83167f376234f193f2dc283edbde57ed8a72c68d` 的固定產品與測試差異。範圍涵蓋 Sidecar v5 讀寫、快照排程、切圖與關閉流程、Mac 接線及測試覆蓋。Codex 核對回覆後，把摘要寫入 GitHub PR 說明和報告。當時 Claude Code CLI 的登入驗證失敗，GitHub 上的摘要來自該桌面無痕對話。

使用者另外回報，Claude 已唯讀審查 `e53b59cf8602873f330a84e12667e8f37066529c`，確認完整測試結果含四個指定情境、Mac 行為未變，並要求合併前修正 P2。這是使用者回報的後續審查，涵蓋的提交與 Codex 操作的桌面工作階段不同。

- **P2，已修正。** 舊候選在 sidecar 損毀時保留原檔，但調整及快照皆寫入失敗，關閉與切圖會一直留在原照片。修正後，具備完整記憶體狀態的 iPad 寫入將損毀檔移到隔離區，再以原子寫入重建 Sidecar v5。提示告知損毀檔已保留，請再次操作。若重建寫入失敗，下次保存仍要取得完整狀態。有較新格式的 sidecar 繼續原樣保留。 [寫入與重建](../../../Sources/PhotoLibraryCore/Documents/PhotoDocumentStore.swift#L733-L812) · [提示與重試](../../../Sources/EditorCore/EditorSession.swift#L1515-L1583) · [回歸測試](../../../Tests/EditorCoreTests/PhotoDocumentEditorTests.swift#L599-L706)
- **P3，非阻擋。** 若清除目前文件指標的寫入與重選同一份文件交錯，重選的捷徑可能保留目前畫面並留下空指標，影響下次啟動自動還原照片。已保存的調整與快照仍在。一般介面在轉場時停用操作，這個時序尚無實機重現。 [同文件捷徑](../../../Sources/EditorCore/PhotoDocumentEditor.swift#L1029-L1040) · [目前文件指標](../../../Sources/EditorCore/PhotoDocumentEditor.swift#L1494-L1513) · [轉場介面](../../../Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadRootView.swift#L162-L175)
- **載入覆寫疑慮已釐清。** Claude 提出的 P1 條件是 iPad 開圖後的非同步讀取覆寫新快照。實作先等指定文件的寫入、一次讀取調整與快照，再同步交給 `EditorSession.open`。該方法直接設定快照，沒有再次讀取。無 sidecar 時，兩條寫入都用同一個初始化器，快照先寫時使用文件的基準調整。Mac 使用獨立的圖庫儲存接線。 [載入流程](../../../Sources/EditorCore/PhotoDocumentEditor.swift#L1373-L1397) · [同步開圖](../../../Sources/EditorCore/EditorSession.swift#L619-L635)
- 自動測試已涵蓋快照生命週期與跨文件隔離。尚缺重疊切換與外部文件開啟的完整快照回歸覆蓋。從「檔案」重新匯入同一個 RAW 會建立新的文件 UUID，重開驗收需選回原文件。實體 iPad 冷啟依原安排待補測。Claude 另建議在實機驗證切到背景時的寫入行為。

## P2 修正驗測

驗測範圍為產品提交 `01e5fe03be6c12e72c3073931c22d460ad526d87` 及回歸測試提交 `1b0682020f20d256ee362949ba4fcf767f4cebc6`。P3 維持既有記錄。

### PASS

- `swift test --scratch-path <QA>/swift --jobs 6` 完整重跑 exit 0，總計 2,766 項，2,744 通過、22 跳過、0 失敗。快照案例 10／10。新案例核對第二次關閉成功、隔離區原檔的位元組、重建及新 Store 讀回的調整與快照，以及快照寫入復原後執行 Undo。
- `swift build --scratch-path <QA>/strict --jobs 3 -Xswiftc -strict-concurrency=complete` exit 0，仍有 `LocalAdjustmentsPanel.swift` 與 `LumaHarborMainApp.swift` 的既有警告。
- 從相同原始碼的隔離副本執行 `xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Release -destination 'generic/platform=iOS' -derivedDataPath <QA>/derived -jobs 4 CODE_SIGNING_ALLOWED=NO build`，exit 0。產物的 `Scripts/verify-release-privacy.sh <iPad app bundle>` exit 0，讀回 0.1.1（build 5）。
- `plutil -lint Sources/Localization/Resources/*.lproj/Localizable.strings`、`git diff --check` 與變更文字隱私檢查皆通過。

### FAIL（驗測過程）

- 在修正前執行 `swift test --scratch-path <QA>/swift --jobs 6 --filter 'PhotoDocumentEditorTests/testSnapshot.*Recover.*DamagedSidecar'`，exit 1。兩個案例都重現第二次關閉仍失敗。修正後兩個案例皆通過。
- 首次完整套件 exit 1，既有的 `MultiSourceBoundedScanTests.testSelectedSourcePriorityIsHonoredThroughScanLibraries` 在併行建置期間發生啟動順序斷言失敗。同一版本完整重跑 exit 0，包含這個案例。測試及掃描排程程式碼均沿用原本實作。
- 直接在工作樹做 iPad generic Release 建置成功，但產物隱私掃描發現編譯產物內含本機路徑，該產物未作為交付。從隔離的來源目錄重新建置後的結果另列於 PASS。

### SKIPPED 與 NOT RUN（候選階段）

- **SKIPPED**　22 項既有選用測試，原因沿用上列紀錄。
- **NOT RUN**　iPad 實機冷啟、VoiceOver 畫布直通及實體鍵盤。兩端裝置維持既有安裝版。

## 0.1.1 合併與部署

2026-12-03 核對 PR #3 的 head 為 `58a5448c73513c3ad14e00760aff8dc55f3c167f`，`origin/main` 為原基準。使用者回報 Claude 已複審該 head 的 P2 修法及測試。把 PR 轉為 Ready 後 squash 合併，核對合併提交 `3b2fe57fec077c4e4f8ebdc1c5f361296c1f0c3d` 的唯一父提交為 `9b86f81cbac4237e565c4225ec67fe5446fcecae`，Git tree 與複審的 head 相同。[PR #3](https://github.com/unizalin/LumaHarbor/pull/3)

| 驗收 | 結果 |
| --- | --- |
| Mac Release | **INSTALLED / LAUNCHED**。從合併提交執行 `Scripts/build-app-bundle.sh release`，exit 0。舊版移至垃圾桶，安裝後讀回 0.1.1（build 5）。本機 ad-hoc 簽章通過 `codesign --verify --deep --strict`，安裝的執行檔與建置產物相同，隱私掃描通過。啟動後確認程序持續執行、圖庫主視窗與工具列正常顯示。 |
| 實體 iPad Release | **INSTALLED / LAUNCHED**。從同一提交以 `xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Release -destination 'generic/platform=iOS' build` 搭配本機開發簽章建置，exit 0。核對 `codesign --verify --deep --strict`、佈建設定有效且涵蓋這台 iPad、隱私掃描通過。USB 覆蓋安裝後，裝置讀回 0.1.1（build 5）。啟動後確認正式 App 程序存在。 |
| 實體 iPad 快照冷啟 | **PASS**。以獨立 XCTest runner 對已安裝的正式版執行 `testInstalledSnapshotSurvivesColdLaunch`。在合成 DNG 的 App 複本建立 `Snapshot 1`，用 XCTest 終止正式 App 並確認 `notRunning`，再啟動並在同一份文件讀回同名、同數量的快照。 `xcodebuild test-without-building` exit 0，1 通過、0 失敗、0 跳過。測後裝置仍回報 0.1.1（build 5）。 |

簽署產品與去識別化摘要保存在本機的 `build/releases/0.1.1-3b2fe57-origin-main/`。此筆交接提交只更新本報告與 `CURRENT.md`。

## 接手

產品、測試及本報告分開提交。原工作樹與主線保留。未提交的建置和測試紀錄位於忽略目錄 `build/ui-qa/ipad-snapshot-0.1.1/`。P2 後續改動與驗測證據集中在本分支。工作樹另有既存未追蹤檔 `0`，保留原地。0.1.1 已合併並部署。實體 iPad 快照冷啟驗收已完成。0.2.0 的範圍待使用者決定。
