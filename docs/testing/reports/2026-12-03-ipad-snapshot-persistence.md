# iPad 快照持久化驗測與交接

日期 2026-12-03。候選版本 0.1.1（build 5）。狀態 `DONE_WITH_CONCERNS`。自動驗證通過，實體 iPad 冷啟與 Claude 審查仍待完成。

## 基準與提交

- 寫入者為 Codex，工作範圍在獨立的 `codex/ipad-snapshot-persistence` 工作樹。
- 基準 `origin/main` 為 `9b86f81cbac4237e565c4225ec67fe5446fcecae`。裝置維持已驗證的 0.1.0（build 4）。
- 產品提交 `59269d6e90bc30745c3e5f722bff82595d649350`。回歸測試提交 `75722c05cc0898fe935410c9b614a9738140147e`。本報告和 `CURRENT.md` 隨後以文件提交加入，精確分支 HEAD 用 `git rev-parse codex/ipad-snapshot-persistence` 查詢。

## 修改範圍

| 檔案 | 變更 |
| --- | --- |
| `Sources/PhotoLibraryCore/Documents/PhotoDocumentStore.swift`、`Sources/PhotoLibraryCore/Sidecar/SidecarRepository.swift` | 用同一份 Sidecar v5 同步載入調整與快照，沿用原子寫入。清空快照保留目前調整、策展及已保留的欄位。iPad 的調整與快照寫入遇到損毀或未支援格式時保留原檔。 |
| `Sources/EditorCore/PhotoDocumentEditor.swift`、`Sources/EditorCore/EditorSession.swift`、`Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadRootView.swift` | 以文件 UUID 寫入快照，所有 iPad 開啟路徑載入快照；關閉或換圖前等待寫入，轉場中停用快照修改。Mac 保留原本的快照接線與執行路徑。 |
| `Resources/Info.plist`、`Apps/LumaHarborPad.xcodeproj/project.pbxproj`、`Apps/LumaHarborPad.swiftpm/Package.swift` | Mac bundle、iPad Xcode Debug／Release 與 App Playground 版本同步為 0.1.1（build 5）。 |
| `Tests/EditorCoreTests/PhotoDocumentEditorTests.swift` | 八項整合測試。使用新的 Store 實例讀回調整筆刷遮罩，覆蓋建立、改名、複製、刪除最後一筆、切圖、舊 sidecar、首次自動儲存、轉場與錯誤重試。 |
| `docs/coordination/CURRENT.md`、本報告 | 記錄候選、驗測證據與剩餘關卡。 |

## PASS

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

## NOT RUN 與 BLOCKED

- **NOT RUN**　實體 iPad 安裝 0.1.1，建立快照 → 完全終止 App → 重開同一份 RAW → 核對快照。依本任務要求，兩端均未重新部署。新的 Store 實例測試已通過。
- **NOT RUN**　VoiceOver 手指畫布直通，以及實體鍵盤曝光欄 Return／Esc，沿用原先延後決定。
- **BLOCKED**　Claude 唯讀審查。兩次以無工具的唯讀輸入執行均返回 OAuth 工作階段已過期且無法更新。獨立 Codex 唯讀複查重現並確認兩項資料保護修正已到位。Claude 審查仍保留為待完成，PR 以草稿開啟。

## 接手

產品、測試及本報告分開提交。原工作樹與主線保留。未提交的建置和測試紀錄位於忽略目錄 `build/ui-qa/ipad-snapshot-0.1.1/`。下一步是在 Claude 登入恢復後完成候選唯讀審查，再由使用者決定何時驗收實體 iPad 冷啟及是否整合。此輪未合併或推送至主線。
