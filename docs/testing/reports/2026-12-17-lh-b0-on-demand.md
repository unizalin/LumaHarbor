# Phase 0｜按需載入與隔離驗收

> **歷史紀錄**　2026-12-22 由 Claude 從本機分支 `codex/lh-opt-b-0` 的工作樹收錄，原判定未改。文中的狀態、授權與下一步只適用於當時，現況見[任務表](../../coordination/OPTIMIZATION-STATUS.md)。

2026-12-17 · [D-028](../../coordination/DECISIONS.md) · [新規格](../../superpowers/specs/2026-12-15-core-architecture-optimization.md) · [交接](../../coordination/2026-12-17-lh-b0-on-demand-handoff.md)

## 2026-12-18｜驗收後的範圍調整

依 [D-029](../../coordination/DECISIONS.md)，本輪將 VoiceOver 人工操作驗收及 iPad 與 Mac 跨裝置 XMP 同步驗收列為 `SKIPPED`（使用者延後），不阻擋 Phase 0。保留無障礙功能、本機 XMP 新增、修改、拒寫回退與資料保護。以下各版原始證據及原判定保留，不將延後項目計為 PASS。

## 2026-12-18｜D-030 上限對照

依 [D-030](../../coordination/DECISIONS.md)，AI 天空首次使用與 App 更新後首次使用，從點擊到模型就緒的上限均為 iPad 15 秒、Mac 8 秒。兩端點擊回饋 ≤ 300 ms、就緒後至粗遮罩 ≤ 500 ms、主執行緒最大取樣間隔 ≤ 100 ms。記憶體壓力後首次按需重載仍為兩端各 ≤ 8 秒，另行列報。保留原模型、畫質與按需載入。

| iPad 實機情境 | 既有量測 | D-028 原判 | D-030 數值對照 |
| --- | ---: | --- | --- |
| QA（10）首次準備 | 13.485 秒 | FAIL（8 秒） | 低於 15 秒 |
| QA（11）更新後首次準備 | 13.297 秒 | FAIL（8 秒） | 低於 15 秒 |
| 主執行緒最大取樣間隔 | 153.913／136.472 ms | FAIL | 仍超過 100 ms |

每版一次。此表對照舊樣本，未重新計時或改寫原判。原始程式與量測工具未改，Phase 0 尚未通過。

## 判定範圍

Mac、iPad 與測試工具分列。先前使用程式啟動預熱的歷史結果 `docs/testing/reports/2026-12-16-lh-b0-sky-recovery.md`（只在本機分支 `codex/lh-opt-b-0`）保留原判定。新方案將首次準備和就緒後偵測分開量測，不再執行首次設定預編譯。正式圖庫、實拍、主線、發布均未動。

## 候選版

產品分支 `codex/lh-b0-sky-on-demand` 基於 `c8caa3d56e473494c67c27fac07c4c66a565eb97`。僅用套件所附原模型與合成資料。由產品樹執行下列指令，MODEL 為已核對的原模型資源目錄。報告中的案例數依每筆 XCTest 結果統計，同一測試內多個斷言失敗只算一例。

```sh
export LUMAHARBOR_SKY_MODEL_DIR="$MODEL"
dev-flow run LH-B0-04-ON-DEMAND unit -- swift test --disable-index-store -Xswiftc -gnone --filter 'DETRSkyMaskTests|EditorSessionSkyMaskTests|SkyMaskConfidenceTests|SkyMaskRenderTests|SkyMaskRefinementTests|SkyMaskModelTests|SkyMaskSourceTests|SkyMaskStatusPresentationTests|MacSkyModelLifecycleTests|EightLanguageLocalizationGateTests|LocalizationKeyParityContractTests'
```

| 版本或紀錄 | 結果 | 說明 |
| --- | --- | --- |
| odt1 | 147 通過、4 失敗，退出 2 | 匯出錯誤值、八語系與兩個自動預熱假設。過程中原作者仍有修訂，版本失效 |
| `883fb73cfeaf` | 150 通過、1 失敗，退出 1 | 剩一個等待自動預熱的舊測試 |
| `78eb2a2b2965` | 151 通過、2 失敗，退出 1 | 壓力中斷後仍等舊狀態，移除途中遺漏取消期望。上述三輪零跳過 |

## B0-03 與 B0-05

- 同一基準的 Mac Release 測試副本，執行檔 SHA-256 前綴 `f0750975664f`。第一次用相同 DNG 建庫只索引一張，退出 23。換三張不同合成 DNG 的本機複本，建庫退出 0。額外加掛程序限制使書籤建立失敗，獨立探針重現 NSCocoaErrorDomain 256。該副本退出 0。沿用隔離 HOME 與 CFFIXED_USER_HOME 後使用者重新連線成功。開檔核對只有 QA 庫，資料來源在線且可寫。每 220 ms 只讀取三張測試圖的狀態，沒有錄製鍵盤輸入。
- 使用者回報實體按 4 顯示四星。測試庫的 QA3 出現四星、歸零、挑選及拒絕。使用者在同一測試庫另按 U 後確認縮圖綠旗消失。14:38:01 取樣顯示 QA1 從 pick 轉成 none，保留綠色標與 0 星，QA3 為 reject。依實體鍵操作回報及測試庫狀態，P／X／U 與 4／0 功能有操作證據，其中 4、U 有逐鍵確認，P／X／0 依整組按鍵回報與狀態變化核對。取樣只記錄結果，不推定每次按鍵的時間。使用者沒有看到色點提示。已有測試只驗證說明文字，實際停留提示未通過。
- 使用者確認 iPad「檔案」Write 只有三份，沒有 01-New.xmp。Mac 唯讀核對六個原始測試檔的指紋，與前次記錄 `docs/coordination/2026-12-15-lh-b0-device.md`（只在本機分支 `codex/lh-opt-b-0`）相同，02-Existing.xmp 仍是原版。兩端均未看到預期新檔。建立與修改未通過，不能據此推定同步延遲或索引回退。沒有需覆蓋還原的檔案。拒寫、損壞檔清除後重開仍待驗。
- 本機隔離目錄新增兩個合成 DNG 測試副本，只補測試中繼資料。以原 SonyFocusLocationCache 與 CoreImageRawDecoder 核對兩張 1024 × 768、座標 (280,240) 與 (730,490)、框 62 × 52，退出 0。未同步到 iCloud。手勢沿用前次使用者驗證，對焦框同步仍需 iPad 實測。
- `883fb73cfeaf` 的共用回歸測試退出 0。113 項通過、0 跳過。明確排除私人素材，沒有執行該素材測試。

```sh
unset LUMAHARBOR_RAW_FIXTURE_DIR
swift test --skip-build --filter 'PhotoDigitShortcutTests|PhotoGridCellAccessibilityTests|CanvasViewportFocusZoomTests|FocusPointOverlayGeometryTests|FocusPointOverlayPolicyTests|SonyFocusLocationReaderTests|testLightroomLabelImportsAndRoundTripsWithOtherProperties|testUnknownXMPLabelRemainsAfterScanAndClear|testUnreadableXMPIsNotOverwrittenAndIndexDoesNotChange|testSetRatingWritesSidecarFirstThenProjectsIntoSQLite|testSetFlagPreservesRatingAndKeywordsAlreadySet' --skip 'testPrivateSonyCorpusYieldsLocationsMatchingPixelSize'
```

## 前一版範圍與未過項

- 版本 `a835ad8dc4ff9146f32a66c59ce40d26396f65c1a0f819a67d7f01a9e38389b0`。odt4 退出 0，153 項通過、0 跳過。修正兩個中斷案例的等待條件。候選樹 `.build/qa-LH-B0-04-ON-DEMAND` 保存各次日誌、測試程式與人工審查包。
- Mac 隔離程式編入候選版 MacSkyModelLifecycle、EditorSession、SwiftUI 提示與原始模型。使用合成預覽，每張連按兩次，單層，16 份遮罩與原版逐位元組相同。首次載入前為 0 次。首次準備 6065.082 ms，重開 109.002 ms，同路徑模擬更新 6142.656 ms，總等待各為 6193.242、241.920、6270.100 ms。離屏畫面變化最大 41.016 ms，就緒至收到遮罩最大 191.854 ms。主執行緒最大間隔 78.924 ms，峰值 204.157 MiB。壓力回復後下次點擊才載入，該次總等待 227.616 ms。首次與換包各一組，實際顯示及實機操作未驗。量測程式與核對退出 0，run4/results.jsonl SHA-256 為 `47ab1d0e7e0fb2613d21044bcd06828b15d5ba1fd02915ecc638963163eb7cb8`。
- iPad QA 未簽章通用 Release 建置退出 0。識別碼 org.lumaharbor.LumaHarborPad.Phase0QA。原模型目錄比對退出 0。未簽署、未安裝、未執行實機測試。當時尚未完成 U 的實機查核，補驗見上節。

- 交叉審查後以 `Race.swift` 在合成編輯器重現壓力中斷。新增天空後、預覽送達前發出記憶體警告再點擊，`a835ad8d` 五次都出現兩個圖層和一次非預期推論。第一次修正 `02a45af03fb0` 的 odt5 有 145 項通過、1 項失敗，退出 1。`testMemoryPressureBeforeSkyInputBlocksLateFrameUntilExplicitRetry` 預期偵測失敗卻已偵測完成。相同獨立測試仍失敗 5/5。兩版均不得安裝。

## 複審未通過的候選版 `32770dcef490a0a20f7d999abac9089325204ba67842645a8ba724ae78e8934c`

- 同一產品樹的 23 檔差異，包含 2 個新檔。修正點在於先記住未完成的請求，再清除等待狀態。預覽失敗時用現有編輯內容保留重試入口。移除舊有 Mac 啟動預熱與已失效測試，故回歸數量有變化。
- `odt6.log` 146 項通過、0 跳過，退出 0。上方指定天空與語系測試包含預覽及 TIFF 匯出套用裁切、翻轉、旋轉。拖曳幀間隔各 178 筆，閒置 p95 為 19.983 ms，偵測時 p95 為 18.468 ms。尚待實際 UI 滑動、平移與縮放對照。
- `extra6.log` 134 項通過、0 跳過，退出 0。沿用上方回歸命令，filter 另加 `PhotoComparisonModelTests|testUnindexedInPlaceEditorWritesBesideItsWorkingRAW|testSlowInPlaceLabelReadDoesNotBlockTheLibraryActor|testCoordinatedLabelWriteMergesTheCurrentRatingKeywordsAndDevelopSettings|testInPlaceLabelFallsBackIfKnownPacketCannotBeReadUnderTheWriteClaim|testUnreadableInPlaceLabelRemainsEditableWithoutOverwritingXMP|testInPlaceLabelFallsBackWhenTheSourceDirectoryDeniesCreation`。僅屬 Mac 合成資料自動測試，不代表真機寫入。
- `after6/result.log` 與 `failure6/result.log` 均為 5/5 通過、退出 0。前者用真實 EditorSession，於新增和原層重試尚未收到預覽時各中斷一次並連點，再明確重試。後者模擬首次擷取輸入的預覽失敗，確認錯誤狀態、原圖層與重試條件，再解除錯誤。兩種情況的來源呼叫次數均依序為 0、0、1，維持單一圖層 ID。

### 隔離量測

測試目錄 `.build/qa-LH-B0-04-ON-DEMAND` 內的 `OnDemandProbe.swift`、`Preview.swift`、`check.py` 與 `run6/results.jsonl` 僅在原工作樹。以原模型與已解碼合成預覽執行三個獨立程序。各列為毫秒，準備包含 Core ML 載入，總計是按下到收到粗遮罩。更新以測試包在同一路徑換版模擬。

| 情境 | 離屏提示變化 | Core ML 載入 | 準備 | 就緒至遮罩 | 總計 |
| --- | ---: | ---: | ---: | ---: | ---: |
| 首次 | 42.849 | 5561.618 | 5623.010 | 127.620 | 5750.630 |
| 同程序再用，10 次最大值 | 6.094 | 0 | 0 | 167.865 | 167.865 |
| 壓力釋放後首次按需重載 | 9.644 | 52.343 | 68.959 | 132.552 | 201.511 |
| 重開 | 37.471 | 46.122 | 95.809 | 136.159 | 231.968 |
| 模擬更新後首次 | 38.167 | 5587.346 | 5640.024 | 131.624 | 5771.648 |

每個程序首次使用前載入 0 次。16 次均需偵測，每次連點只增一層。離屏變化最大 42.849 ms，就緒至遮罩最大 167.865 ms，主執行緒間隔最大 88.621 ms，峰值 199.892 MiB。16 份遮罩均與原始合成基準逐位元組相同，SHA-256 為 `79b4c213ea26d1b4d76450fe2743970bd74389a1f56c0520114d210c8ebf3d4f`。量測與檔案核對退出 0。結果檔 SHA-256 為 `824aea4c954b440c5eff60cea22578f2c3c09cd30732074a085e5018a1d79362`。

隔離數值達門檻。首次與更新後各僅一次。正式畫面提示及遮罩實際顯示時間、RAW 解碼、快取命中計時、VoiceOver、實拍品質與裝置操作另驗。未接觸正式圖庫。

### 本輪 iPad 獨立 QA

通用 Release 未簽章建置 `pad6`、`pad6files` 退出 0。第一個建置沒有產生檔案共享鍵。第二個只在 QA 暫存目錄使用獨立 Info.plist，核對 `LumaHarbor QA`、`org.lumaharbor.LumaHarborPad.Phase0QA`、UIFileSharingEnabled 和 LSSupportsOpeningDocumentsInPlace 成立。兩次原模型目錄比對一致。已辨識接線的 M1 測試 iPad，安裝前須重新確認當下連線和簽章。未安裝，未傳檔，未覆蓋原 App。

### 交叉審查與重現

Sol 判定限定差異通過，Gemini 判定失敗。Claude 核對八段尾碼並登錄，verify 退出 1。Claude 要求修正對照時的原層重試、暫時預覽改變解碼條件、已存天空首幀遇警告三項，不能沿用本版的審查。

- `cases6/result.log` 和 `lens6/result.log` 各跑兩輪。重開有天空編輯的合成照片，首幀來前警告仍觸發一次偵測。在無天空快照中重試，提示保持準備中但沒有推論。
- 單純曝光預設在合併與取代模式都保留目前的天空圖層，沒有解開失敗狀態。Claude 另指出解碼設定是觸發條件。換成自動鏡頭校正的預設，兩輪均在預覽與移出後觸發三次偵測。`CasesLens.swift` 的三種情境共六次未過。這兩組舊版程式退出 1。

## 最新版本 `81b63db77c1be72ab92957b97f8e48d5c11af609788776c676cf2436ec2d3d02`

`odt7` 執行期間工作樹有變動，退出 2，該次結果失效。以下只採用修訂完成後的資料。產品 23 檔，HEAD 和 base 相同，未提交產品。

- 對照期間停用重試，離開後由使用者再次點擊。暫時預覽不啟動天空偵測。警告中斷涵蓋已有天空編輯的首幀擷取。新增三項編輯器測試。
- `odt8` 149 通過、`extra8` 134 通過，均退出 0、0 跳過。同上兩組測試，排除私人素材。拖曳幀間隔各 178 筆，閒置 p95 19.249 ms，偵測時 19.639 ms。自動審查摘要將補驗日誌誤標為 extra6。兩輪案例名和結果一致。本輪證據為 `extra8.log`，SHA-256 為 `b645059705a36b440359f280aef2bb9cbab80350ac1b3bc7810aaf2fc4c39044`。人工審查包已更正這一行，九段程式差異及尾碼相同。
- `after8` 5/5、`failure8` 5/5、`cases8` 6/6、`lens8` 6/6，均退出 0。與前版相同重現方式。原先會自行觸發的三項在鏡頭校正測試中共 6 次，均保持封鎖、沒有卡住提示或未授權的推論。

### 同版 Mac 隔離測量

方法同上。單位為毫秒。總計只到編輯器收到粗遮罩。

| 情境 | 離屏提示變化 | Core ML 載入 | 準備 | 就緒至遮罩 | 總計 |
| --- | ---: | ---: | ---: | ---: | ---: |
| 首次 | 42.504 | 5670.663 | 5725.917 | 128.772 | 5854.689 |
| 同程序再用，10 次最大值 | 6.300 | 0.000 | 0.000 | 175.870 | 175.870 |
| 壓力釋放後首次按需重載 | 8.617 | 51.980 | 67.911 | 130.357 | 198.268 |
| 重開 | 39.447 | 46.034 | 95.003 | 130.939 | 225.942 |
| 模擬更新後首次 | 39.154 | 5658.572 | 5708.146 | 143.348 | 5851.494 |

`run8/results.jsonl` 退出 0，SHA-256 為 `708a620f51af4f5ed98f638434a0782ee4b622b08eb8fbca160aa31cd835f85b`。三個程序首次使用前皆未載入，16 次連點皆只有一層，遮罩均和原版逐位元組相同。主執行緒最大間隔 92.170 ms，峰值 201.204 MiB。離屏提示、準備、就緒至遮罩、主執行緒取樣符合隔離門檻。首次與模擬更新後各一組，仍須驗實際 UI 及裝置。

另以 `DiskProbe.swift` 和 `disk.py` 在同一程序使用同一張合成圖與獨立磁碟快取，記憶體快取預算為 0。首次建立快取準備 6249.875 ms、總計 6376.812 ms。釋放模型後兩次重開同圖，點擊後各 8.176、8.515 ms 收到遮罩，模型載入及推論次數各為 0。三份遮罩都和同一基準相同。`cache8/results.jsonl` 退出 0，SHA-256 為 `e7b2ce78dc78b12004973c20963b5f517b12aee82505a45ee10ebf2f1ebc6c0b`。

### 同版 iPad 與待驗項目

`pad8.log` 退出 0。沿用 QA 專用暫存 plist，核對獨立名稱、識別碼、檔案共享、原地開檔及原模型逐檔一致。Mac 隔離目錄 `Local-iPad-QA` 備好六份合成測試檔的副本與兩張對焦測試圖，來源指紋均符合。未寫回 iCloud。資料夾名稱 Denied 不代表已建立拒寫條件。該次未簽署、安裝、傳檔或驗證操作。

當時未通過或未驗的項目有 Mac 色點提示、實際 UI 與 VoiceOver、實拍品質、iPad 天空與實機壓力、對焦框同步、XMP 新增與既有欄位保留、拒寫、損壞後清除與復原。沒有使用正式圖庫或替換原 App。

### 過期預覽與審查

Gemini 限定差異 PASS。Sol 初判 FAIL，質疑移除天空後舊預覽錯誤會鎖住後續新增。Claude 已依原判登錄。原始差異片段未附上游的 `relevantFrame`、`isRelevant`、`editRevision` 及排程器判斷。先前建置測試工具時有兩次編譯失敗，沒有執行產品測試。補齊上下文後以 `Gate.swift` 暫停要擷取天空的預覽，操作後放行並強制拋錯。

- 移除天空、變更鏡頭校正、換圖分別在 0、12、145 ms 後放行。九次都沒被舊錯誤鎖住，下一次偵測成功且只有一層。
- 三次未更改文件的正對照均顯示失敗，手動重試成功。`gate8b/result.log` 共 12/12，退出 0。
- Claude 獨立核對後判斷原疑慮不成立。Sol 同版複核上述資料和九段差異後撤回初判，限定程式 PASS。初判、複判保留在 `fin8Sol.md`、`fin8so2.md`。當時待 Muse，後續結果如下。附加防護可另評估失敗分支比對解碼選項及暫時預覽期間的操作時機，不在本次改動。

人工包為 `.build/qa-LH-B0-04-ON-DEMAND/Muse-81b63db77c1b/Muse-Review-Final.md`，SHA-256 為 `b4e8b85d2231d2a5987e42aa6f6349ca46f066f067036c7261760e1f13ed6821`。包含補充上下文及該次測試，產品差異不變。請勿轉交舊包。

### 三方複審結果

使用者已轉交 Muse，完整 revision 與九段尾碼相符。限定程式及 Mac 隔離數據 PASS，實機與發布 BLOCKED。Claude 已登錄三方 PASS，`dev-flow verify LH-B0-04-ON-DEMAND` 退出 0，狀態 READY_FOR_ACCEPTANCE，未結案。後續建議加測釋放模型期間重試又收到警告，以及觀察主執行緒 92.170 ms 距離上限的餘裕。使用者已授權此條件下由主機在配對的 M1 iPad 並存安裝獨立 QA 版。

### M1 iPad 獨立 QA 實機

第一次建置缺少開發團隊，退出 65。僅在本機沿用舊測試建置的團隊，未寫入專案。`sign8b` 建置退出 0。確認同識別碼尚未安裝、已配對接線、簽章有效、描述檔含裝置且效期至 2026-12-24 UTC、模型逐檔一致、隱私檢查退出 0。獨立 `LumaHarbor QA` 0.3.0（6）並存安裝，讀回 QA 識別碼與 build 6。原 App 未覆蓋。

八份合成檔複製到 QA 資料容器 `Documents/Phase0`，從裝置讀回到隔離目錄 `readback8`，相對路徑和 SHA-256 全數相同。啟動命令退出 0，尚待畫面與操作驗收。請只在「我的 iPad」下使用該 QA 目錄。先確認 Focus/Focus1.dng 單擊天空後提示與結果。合成圖無天空時需區分正常結果與偵測失敗。首次 UI 時間未量測，不採用 Mac 離屏結果補驗。

### iPad QA 版實機驗收進度（12 月 17 日）

M1 iPad，iPadOS 27.3，測試版 0.3.0（6）。恢復工作時 Claude 核對 `LH-B0-04-ON-DEMAND` 仍為 `81b63db77c1b`，原作者與範圍未變。已核對裝置只使用獨立 QA 識別碼。未重裝。以下實機觀察取代前述「尚待畫面」的狀態。

| 項目 | 結果 | 依據 |
| --- | --- | --- |
| 開啟、複製及編輯 Focus1 | PASS | 使用者操作「複製到這台 iPad」後點選天空，回報先有提示，再顯示沒有偵測到天空。QA 資料容器內的合成 RAW 與原檔 SHA-256 一致 |
| 無天空 | PASS | 一個天空圖層，初始曝光 −0.3。快取標頭 LHSKY002，448 × 448，200704 個像素全為 0。與 Mac 用同一模型、同一張 DNG、CoreImageRawDecoder 和 EditorSession 的輸出逐位元組一致，像素 SHA-256 為 `ba0ee4b797b99449ebc7396d09562a0f64ec8795eabf62376fe36e289fb0f3c8` |
| 單圖對焦框 | PASS | 使用者在 Focus1 看到對焦框並執行「放大至對焦點」，框移入中央附近。兩張比較、換指後同步獨立判定 |
| 精確反應、準備與運算耗時 | NOT RUN | 有提示的目測不能證明 300 ms，亦未取得 iPad 的 8 秒準備、就緒後 500 ms、主執行緒最大間隔或硬體壓力資料 |

四張既有合成 DNG（兩張 Focus、兩張 Write）在 Mac 基準皆無天空。另產生地平線合成圖樣，第一張整幅都判為天空，未使用該張驗收。選用 Mac 基準遮罩涵蓋約 50.8%、最下方 100 列均為 0 的測試圖。只在 QA 本機 `Documents/Phase0` 新增一張 `Sky.dng`，讀回檔案 SHA-256 為 `5906706d21840d378d0cca35a98debd6f6d2d874b5b8408098f63eb063440ecc`。原本八份合成檔與新增一張合計九份。未新增雲端資料。Mac 參考遮罩像素 SHA-256 為 `4301bad9af5f70028dc0a4a9816a0da57a970f64346d33f168e6ba03894e78f4`。

隔離證據只在產品工作樹 `.build/qa-LH-B0-04-ON-DEMAND/DeviceChecks-81b63db7`。包含 `Reference.swift`、`known`、`skyMaps`、`iPad-Focus1` 及 `xmp-initial`。後者在操作前核對本機 Write、Broken、Denied 六份合成檔原始雜湊均相同。不得將快取或 QA 編輯資料加入 Git。

### iPad 天空正向驗證與複核

首次使用者回報的正向效果未能對應指定測試複本。主機曾按紀錄順序比對，讀回一筆非預期來源紀錄、遮罩及核對摘要。未讀取該來源照片。確認不是合成檔後排除這組結果，依使用者指定將三份 Mac 核對檔移至垃圾桶，未永久刪除，不讀原路徑，不可重新採用或重做。後續只查已知測試檔名、大小，核對合成 RAW 完整 SHA-256 後再採用複本 ID。依測試檔內容、模型來源與解碼版本預先計算專屬快取鍵。先用 Focus1 快取鍵交叉確認，禁止按新增順序選取文件或遮罩。

- 使用者重新從 QA 的 Phase0 選取 Sky.dng，按「複製到這台 iPad」。點擊前，主機核對複本檔案 SHA-256 與上述樣本一致，該鍵未命中。使用者點擊一次天空，偵測成功。調低局部曝光後只有天空明顯變暗，關閉並從「App 複本」重開仍保留。主機核對同份編輯資料，只見一個啟用中天空層，曝光由 −0.3 變為約 −1。功能驗收 PASS。重開時有無重新推論未取樣。
- 由 `KnownKey.swift` 依測試檔及 iPadOS 版本推導預期鍵，依唯一相符的鍵讀回 448 × 448 粗遮罩。實機像素 SHA-256 為 `2939adaf4250b6695be3e82ab93cea0060ed408d7ff54bcde8204ac86646dd49`。iPad 選取 102095 像素，Mac 選取 101950 像素。兩端最上 140 列全選，最下 100 列全未選。不同像素 163／200704，兩集合交集除以聯集為 99.8404%。每個差異像素在另一張遮罩的 3 × 3 鄰域中都有天空。跨裝置逐位元組比對不相同，未放寬標準，不推論原因。
- Claude 要求分開核對平台與版本。Mac 使用基準 `c8caa3d` 的原始核心與受驗版既有編譯物，各用同一個隔離程式 `paired/Test.swift` 渲染兩張圖。核對協調樹 Sources 與基準一致。Sky、Focus1 的新舊版遮罩分別逐位元組相同，亦與新版本實際呼叫新增遮罩方法的輸出相同，四次 cmp 均退出 0。這是同 Mac 的限定證據。未在舊版 iPad 執行 Sky，沒有實拍或正式圖庫證據。實機完整品質與效能尚未通過。

### 對焦框、比較及色標

- 同一 QA 版 Focus2.dng 複本與原始合成檔逐位元組相同。使用者回報選取 Focus1、Focus2 進入「比較照片」後，左右各有框，約 2 倍換指拖曳時兩邊的框跟隨照片，倍率穩定。雙圖對焦框同步這一項 PASS。前輪 245%、286% 到 500% 是另一版本的手勢觀察，並未在這兩張圖重跑完整序列。
- 使用者在 QA 本機 `Phase0/Write` 直接開啟原地編輯，兩張均未見錯誤，第二張原為紅色。之前沒有 01-New.xmp。核對 `write-a` 已有新綠標、原檔仍紅，再檢查 `write-b` 紅改藍成功。Mac 透過限定 QA 容器檔案讀回，檢查 XML 屬性與關鍵字。兩份 DNG 均與最初檔案完全相同。

| 測試檔 | XMP 起始 SHA-256 前 12 碼 | 寫後 SHA-256 前 12 碼 | 本機結果 |
| --- | --- | --- | --- |
| 01-New | 原無 | `0d173f332274` | Green，新增 PASS |
| 02-Existing | `574e8efb0819` | `94f38536a32e` | Blue，Rating 4、Exposure2012 +0.35、SkyQA 和自訂 Keep 欄位均保留，更新 PASS |

本機寫入結果和前次 Mac 隔離寫入雜湊一致。此輪使用 QA 自有可寫資料夾。iCloud Drive 寫回未重跑，不能推定跨裝置問題已解決。原六份雲端測試檔未更動。

- Denied 與 Write 原先在裝置為 0700。另建立唯讀合成測試資料夾，直接複製到新目標 `ReadOnly` 時，根目錄由裝置設為 0755，不能當拒寫測試。再將唯讀資料夾置於新封裝 `PermissionTest/Locked` 內，確認裝置上 Locked 為 0500，檔案 0600。此資料夾僅含 03-Denied.dng 的合成副本，與基準內容一致。僅設定 Mac 端全新測試副本的模式，未更改原測試來源或裝置設定。測試後不重建、覆蓋或刪除。此時 QA 本機檔數與原先八份清單不同。

使用者確認 Locked 原地改黃色時有無法寫入提示，重開保留黃色。再次核對 0500、未新增 XMP，DNG 位元組未變。Broken 改綠色出現提示、重開綠色保留、清除重開為無色標，原始 DNG 和損壞 XMP 雜湊相同。兩項回退操作 PASS，未直接讀索引或判斷 errno。Claude 已確認限定功能通過，整體未放行。獨立核對工具初版只查 XML 屬性而失敗，VerifyQA.py 同時辨認元素及屬性後通過。使用者另發現選單各色圓圈全白，顯示缺陷另派工，見交接。

## iPad 色標選單與 QA 第 7 版

使用者發現展開選單時，五個選項都顯示白色圓圈。Claude 另派 `LH-B0-03-PAD-SWATCHES`，Codex 負責兩檔。分支 `codex/lh-b0-pad-swatches` 的 HEAD 及基準均為 `c8caa3d56e473494c67c27fac07c4c66a565eb97`。未提交差異的 revision 為 `ef07c84d9a3646e88d773836a17d0d8ad9d0e1aac083b87194a34205caea4f5a`。iOS 改用保留原色的圖示，選中色標時用帶勾的圓圈。Mac 選項樣式、色標設定回呼和 XMP 寫入邏輯未改。

| 紀錄 | 實際結果 | 涵蓋範圍 |
| --- | --- | --- |
| `unit1.log` | PASS，退出 0，2 項通過 | Mac 五色對應及選取狀態 |
| `mac-ui.log` | PASS，退出 0，492 項通過，無跳過 | 色標分支以獨立 HOME 執行 Mac 的整個 AdjustmentUITests 測試組，包含前述 2 項。未執行全專案測試 |
| `sim.log` | 退出 66，測試 NOT RUN | AdjustmentUI 沒有 test action |
| `sim2.log` | 建置 FAIL，退出 65，指定測試 NOT RUN | LumaHarbor-Package 的其他測試使用 iOS 無法編譯的 `Process`。未改全套件 |
| `sim3.log` | PASS，退出 0，3 項通過 | 隔離套件使用與原檔逐位元組相同的 XCTest，含 iOS 圖示原色模式 |
| `sim4.log` | PASS，退出 0，4 項通過 | 重跑上述 3 項與 1 項額外成像測試，未跳過。未測原生選單展開 |
| `sign.log` | 建置 PASS，退出 0 | iPad Release 配置、既有開發簽章、獨立 QA 識別碼。只在指令列覆寫 build 7 |

隔離證據在色標樹的 `.build/swatches`。模擬器為 iPad Pro 11 吋 M4、iOS 18.6。`harness/Tests/SwatchTests/RenderedSwatchTests.swift` 將五色圖示分別在淺色與深色、選取與未選取狀態畫到 64 × 64 sRGB 緩衝區。20 組中每組所有 alpha 大於 250 的像素都落在預期 RGB 各色頻道 ±8 內。未選取各 2267 像素，勾選各 2005 像素。此探針僅存在隔離測試目錄，未加入產品原始碼或 QA App。

Gemini 初審限定程式 PASS 並要求補 iOS 證據，Sol 初審 FAIL。補件後 Gemini 4 Hydrogen High 與 Sol 同版複審均判限定程式 PASS，均回覆完整 revision 和 `END 1/1 afed5514a27b40ba`。Claude Code 已登錄並驗證 `READY_FOR_ACCEPTANCE`，同意只更新獨立 QA。裝置功能結果另列。

### 隔離測試與更新紀錄

以下為已執行命令的去識別紀錄，省略本機路徑、裝置與簽章識別資料。前兩個模擬器命令保留失敗紀錄。後兩個從 `harness` 目錄執行。簽章建置從 `combined` 目錄執行，使用先前 QA 專用的檔案分享設定與已核對的原模型。請勿重複安裝。

```sh
dev-flow run LH-B0-03-PAD-SWATCHES unit -- swift test --disable-index-store -Xswiftc -gnone --filter PhotoColorLabelMenuTests
HOME="$QA_HOME" CFFIXED_USER_HOME="$QA_HOME" TMPDIR="$QA_HOME/tmp" xcrun xctest .build/debug/AdjustmentUITests.xctest
xcodebuild -scheme AdjustmentUI -destination "$SIM" -derivedDataPath "$SIM_OUT" -disableAutomaticPackageResolution -only-testing:AdjustmentUITests/PhotoColorLabelMenuTests test
xcodebuild -scheme LumaHarbor-Package -destination "$SIM" -derivedDataPath "$SIM_OUT" -disableAutomaticPackageResolution -only-testing:AdjustmentUITests/PhotoColorLabelMenuTests test
xcodebuild -scheme Swatch -destination "$SIM" -derivedDataPath "$SIM_OUT" -disableAutomaticPackageResolution -only-testing:SwatchTests/PhotoColorLabelMenuTests test
xcodebuild -scheme Swatch -destination "$SIM" -derivedDataPath "$SIM_OUT" -disableAutomaticPackageResolution -only-testing:SwatchTests test
dev-flow verify LH-B0-03-PAD-SWATCHES
xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Release -destination "$IPAD" -derivedDataPath "$QA_OUT" -disableAutomaticPackageResolution "INFOPLIST_KEY_CFBundleDisplayName=LumaHarbor QA" "INFOPLIST_FILE=$QA_INFO" "PRODUCT_BUNDLE_IDENTIFIER=$QA_ID" "LUMAHARBOR_SKY_MODEL_DIR=$MODEL" "DEVELOPMENT_TEAM=$TEAM" CURRENT_PROJECT_VERSION=7 build
codesign --verify --deep --strict "$QA_APP"
bash Scripts/verify-release-privacy.sh "$QA_APP"
xcrun devicectl device install app --device "$TEST_DEVICE" "$QA_APP" --timeout 90 --json-output -
xcrun devicectl device info apps --device "$TEST_DEVICE" --bundle-id "$QA_ID" --timeout 90 --json-output -
```

- 建置前及安裝前均核對原始碼。隔離目錄中的 667 份檔案與基準、天空 `81b63db7` 的 23 檔、色標 `ef07c84d` 的 2 檔逐一相符。QA 執行檔 SHA-256 為 `dcc56c2758b3c45aab9c774aa8d03f6ce9404cf2cd2d339761fc51882754bad9`。
- 嚴格驗簽與隱私掃描退出 0。兩版 QA 的簽章團隊、權限、App ID 和檔案分享設定一致，開發描述檔涵蓋這台測試 iPad。編譯模型與原模型、第 6 版逐檔比對均相同。
- 只原地更新 M1 iPad 上獨立的 LumaHarbor QA 0.3.0（6）至（7），安裝與版本回讀退出 0。未卸載或清除資料。原 App 版本資料未變。QA 的 Phase0 下 10 份已知測試檔及 Locked 目錄的大小與權限在更新前後一致，Locked 維持 0500。這次沒有重讀影像內容。未開啟原 App 或正式圖庫，未操作 iCloud。第 6 版的 XMP、對焦與天空結果仍歸於原受測版本。

### 第 7 版實機目視驗收

使用者確認 QA 0.3.0（7）的五個顏色都已顯示，選綠色可見勾，選「無色標」可正常清除。Claude 核對同版兩檔後親自執行 `dev-flow finish LH-B0-03-PAD-SWATCHES`，再查 `status` 為 `VERIFIED`。後續使用者回報淺色及深色兩種外觀都正常，Claude 同意記為外觀實機 PASS。未另取得每次切換時勾選位置的逐步紀錄。色標限定派工已結案，B0-03、04、05 仍有未驗項目。

## 第 7 版天空保留與新舊版對照

Claude 派工 B0-04、B0-05，限定使用已核對的合成 Sky.dng 與先前同一複本的單層天空調整。核對第 7 版已安裝套件所對應的執行檔 SHA-256 及內嵌開發描述檔，效期至 2026-12-24 07:03:59 UTC。舊安裝版本的到期日不適用。

### Mac 隔離對照

- 以 `git archive` 擷取 `c8caa3d56e473494c67c27fac07c4c66a565eb97` 的套件來源，第二份再套用同版 `81b63db7` 的 23 檔，包括兩個新增檔。各自重新建置 EditorCore，再以相同測試程式連結。建置後複查基準 664 份、候選 666 份來源與對應內容完全一致。兩份都未套用僅關乎介面的色標修正。第 7 版實際 QA 建置含色標新增測試檔，共 667 份。
- 兩版皆用原 Sky.dng 的 SHA-256 `5906706d21840d378d0cca35a98debd6f6d2d874b5b8408098f63eb063440ecc`、從已驗證複本擷取的同份調整設定 `f10c19c1bbabee4a97c9ed01ee923d07ae5a656bde636a2ed889d01c857d0bd8`，以及 QA（7）實際打包的編譯模型。每次都新建隔離 HOME、暫存及遮罩快取。未讀取正式資料。
- 先寫定 `criteria.txt`，SHA-256 `d1191453df0a222866ed25e65566d9ee41c8b00542193f2453257e3273790ece`。同機同輸入須逐像素相同。另以移除唯一局部調整的同圖為對照，在 8 位元 sRGB 以 RGB 加權計算，上方四分之一平均亮度至少降低 10%，下方四分之一各色頻道最大差不得超過 1。全圖另比較，包含中間的天空邊界。
- 測試只比對 `EditorSession` 的穩定預覽幀，沒有量測螢幕顯示。全解析度匯出走 `PhotoExporter`。每組各執行一次基準及候選，六個程序都退出 0，無跳過。每張預覽和 PNG 均為 1024 × 768，遮罩 448 × 448。

| 兩版使用的輸入 | 遮罩差異像素 | 預覽差異像素 | 匯出差異像素 | 結果 |
| --- | ---: | ---: | ---: | --- |
| 無快取，兩版各自偵測 | 0 | 0 | 0 | PASS |
| 重播 Mac 基準版已存遮罩 | 0 | 0 | 0 | PASS，兩版遮罩來源呼叫皆為 0 |
| 重播已核對的 iPad 遮罩 | 0 | 0 | 0 | PASS，兩版遮罩來源呼叫皆為 0 |

最後一列只在 Mac 新測試目錄依 Mac 快取鍵放入已核對的 iPad 遮罩。它只驗證套用相同輸入的行為，不代表 iPad 實際匯出或跨裝置快取共用。各組兩版 PNG 檔案位元組相同。Mac 新舊版均測得上方平均亮度由 78.2046 降到 55.0827，降低 29.57%。下方最大差為 1。Claude 核對報告、測試原始碼及結果後，判定 Mac 限定對照 PASS。

**跨裝置遮罩仍有差異。** 改變輸入遮罩，固定候選版與同一台 Mac，可隔離兩種遮罩對邊界的影響。Mac 到 iPad 的粗遮罩有 154 點由 0 變 255，9 點由 255 變 0。渲染後預覽相差 6,433 像素，匯出相差 6,419／786,432 像素（約 0.82%），RGB 單一頻道最大絕對差為 23，匯出差異範圍 x = 77–1023，y = 256–444，左上為零點。2,772 像素差大於 1，120 像素差大於 16。未套用局部調整時差異為 0。只看上下四分之一會漏掉中間邊界。這些差異來自不同的輸入遮罩，跨裝置品質仍待驗。

### 隔離驗證命令與證據

證據保存在天空候選工作樹的 `.build/qa-LH-B0-04-ON-DEMAND/ExportQA7`。下列為去識別化的命令紀錄。每次分別在對應目錄執行，變數代入該次隔離目錄和已核對的合成輸入。測試程式 `Probe.swift` 的 SHA-256 為 `19f8b95d48581b616f3f84a61c76afa75fecc1212ec557af82000cecbc0bd8b7`，`Compare.py` 為 `c7ef23561cb386c66054f1e89b2dc200aa2c589e45df9412b173c20e4bdfd984`。測試記錄與暫存輸出留在本機。

```sh
git archive "$BASE" -- Package.swift Sources Apps Resources Plugins Scripts Tests
swift build --target EditorCore -c debug --disable-index-store -Xswiftc -gnone
xcrun swiftc -parse-as-library -target arm64-apple-macosx14.0 -package-name LumaHarbor -I "$bindir" Probe.swift "$bindir"/{EditorCore,RawProcessingCore,PhotoLibraryCore,PresetCore,Localization}.o -lsqlite3 -o "$bindir/QAProbe"
HOME="$RUN/home" CFFIXED_USER_HOME="$RUN/home" TMPDIR="$RUN/tmp" "$bindir/QAProbe" "$mode" "$photo" "$model" "$mask"
python3 -B Compare.py
```

- 上列命令退出 0。兩版各自依序用 `fresh`、`saved`、`ipad` 三種條件。第一種遮罩路徑為空，第二種使用基準版第一輪輸出，第三種使用 `verified.skymask`，其檔案 SHA-256 為 `d0f4b75ded4704bc27b41f61f68658928f190f529eeec8d9ef1104daf5abd02a`。
- `digests.json` 列出六組完整 SHA-256，清單本身為 `c07812240d68bdc90ff5fb23a2465cc343ae7657578e77887b521cc9e256de2e`。Mac 原生遮罩調整後 PNG 為 `7487e248b1c5713bc28ff1ff01572543ec62db3e16fc2d6fc10a696d9718e365`，重播 iPad 遮罩所得 PNG 為 `1a135834379f9c7100101aed69275cb71482f65274fec92560723394e11ef27a`，未套用局部調整的 PNG 為 `6ff66d67d52651b9e60e1cba19a88a588a799f42eafd921414a8458d039d87e6`。

### 第 7 版計時可行性

`xcrun xctrace list templates`、`xcrun xctrace list instruments` 與 `xcrun xctrace help record` 顯示有 Core ML、os_signpost 與限定程序能力。未啟動追蹤。現有 RAWDecode 和 PreviewLatency 記錄的是解碼與預覽事件。模型錯誤紀錄只有失敗階段和類型。無法從這些事件準確還原點擊、提示上屏、模型就緒、編輯器收到粗遮罩的完整時序或主執行緒取樣間隔。第 7 版 300 ms、8 秒、500 ms、100 ms 均為 NOT RUN。現有 Sky 複本已使用過遮罩，不適合首次使用量測。沒有以碼表、Mac 數據或開啟已存影像替代。未改 App 或加裝量測版本。

### 第 7 版 iPad 實際匯出

使用者在 QA（7）按下「匯出」後未見反應，完成回饋 FAIL。「儲存至檔案」與另存結果 NOT RUN。第 7 版 Sky.png 只核對過檔名、時間與大小，來源未確認，未取回或採計。後續只使用第 8 版指定的合成輸出。

### QA（7）匯出回饋調查

使用者回報單張匯出後未見反應。Claude 核對原始碼後判定完成回饋 FAIL。依[單張匯出規格 §5.5](../../superpowers/specs/2026-09-08-editor-workflow-ux-optimization.md#55-ipad-完整解析度匯出與分享)，匯出進行中應有文字，準備與選擇目的地也須分開表示。

- `PadEditorView.swift:489–517` 在 App 的暫存資料夾建立檔案，成功只指定 `exportedURL`，失敗才設定警示。`PadEditorToolbar.swift:43–81` 處理中顯示小轉圈，成功後提供分享、儲存至照片及儲存至檔案三個工具列動作。沒有成功提示或自動選擇目的地的流程。尚未確認特定寬度下按鈕是否被系統收合。
- 只有按資料夾按鈕才會顯示系統檔案選擇器。`PadEditorExportViews.swift:255–274` 直接包裝已產生的檔案。使用者不需要為核對同一份暫存輸出再次匯出。
- 靜態檢查發現換圖、重試與失敗時沒有清除舊結果，完成時也未核對目前文件是否仍一致。另存類型取自目前選項，取消變更格式後可能與舊輸出不符。這些是待重現的風險，未發現實際誤存或誤分享的證據。
- 以 `git show` 取基準的 `PadEditorView.swift`、`PadEditorToolbar.swift`、`PadEditorExportViews.swift`、`PadRootView.swift`、`PadExportOptions.swift` 和 `PadEditorExportContractTests.swift`，與天空工作樹及 QA（7）建置副本逐檔比對，6 份相同，退出 0。主機另查 `dev-flow verify LH-B0-04-ON-DEMAND` 退出 0，當時為 READY_FOR_ACCEPTANCE，後已解除派工。
- 前述 492 項中有 12 項匯出接線測試和 5 項匯出選項測試。接線測試只檢查字串，例如 `PadEditorView.swift` 中的 `ShareLink` 只出現在註解。這些測試不能證明能看到完成提示。未更動產品程式或更新裝置。

### 單張匯出修正派工

使用者核准修正後只更新獨立 QA。Claude 確認原作者停手與交接後，授權主機解除天空派工登記，`81b63db7` 三方 PASS 證據與 23 檔原樣保留，狀態 RELEASED，未驗項不結案。唯一重疊的 PadEditorView.swift 當時未改。Claude 核准在 `codex/lh-b0-pad-export` 登記 `LH-B0-05-PAD-EXPORT`，基準及 HEAD 同為 `c8caa3d56e473494c67c27fac07c4c66a565eb97`。Luna 單一作者修改 PadEditorView.swift、PadEditorExportViews.swift 及 PadEditorExportContractTests.swift，未提交。使用現有八語系文字、固定匯出選項、換圖時清除結果、完成後提供檔名與儲存或分享選項。第一輪 73 項有一項仍檢查舊寫法，退出 1。更新測試後 `dev-flow run LH-B0-05-PAD-EXPORT unit -- swift test --disable-index-store -Xswiftc -gnone --filter 'PadEditorExportContractTests|PadExportOptionsTests|PadEditorCompositionContractTests|PadEditorLayoutPolicyTests'` 退出 0，73 項通過。revision `15c70741864445c69b6ff7ef56aac57f1648244479cf30db0395a5195272ff40`。證據在匯出樹 `.build/qa-export`，含 unit12.log、r12.md、r12sign.log。這版建置通過，Gemini PASS，Sol FAIL。相簿授權返回時可能已換圖或取消，該版未安裝。

## QA 第 8 版與實機另存

- Luna 在上述三檔加上等待相簿授權前後與寫入後的狀態檢查。完成、重匯或換圖時讓舊結果失效。已送交系統的寫入無法撤銷。未改編碼、權限或預設目的地。
- 受審 revision `b8c7be02520a81df8981402bcbc412019fcec564da81a50eeca9718a6416e9c6`。重跑相同單元測試 74/74，退出 0。Gemini 與 Sol 同版 PASS，END 依序為 `72d8578deca3bdd3`、`bff7d1ea7c2351dc`。Claude 核對並授權主機代登錄，verify 為 READY_FOR_ACCEPTANCE。僅准更新 QA。
- 隔離建置核對 667 檔，含天空 23、色標 2 與本次匯出 3 檔。識別碼、權限、簽章、模型與隱私掃描通過。獨立 QA 0.3.0（7）原地更新為（8），裝置回讀相符。原 App 版號及 11 項既有 QA 測試檔案的大小與權限未變。未卸載、未改正式圖庫或雲端。
- 使用者回報卡片檔名，完成「儲存至檔案」。指定的合成暫存輸出 `Sky-2.png` 與 QA 本機 Phase0 中的 `Sky-QA8-check.png` 各 174,701 位元組，比對完全相同。PNG 另存 PASS。以 Mac 未調整的同張合成圖為對照，上方四分之一平均亮度降低 29.5158%，下方四分之一各頻道最大差 1 階。未取得 iPad 未調整的對照檔。
- 另一次使用者回報按錯。只查檔案資訊，21:49（台灣時間）出現新的 `Sky-1.jpg`，與 `Sky-QA8-cancel.jpeg` 的 128,739 位元組及修改時間一致。這組無法證明曾取消，未讀取 JPEG 內容或刪檔。使用者確認進入匯出選單前已無底部卡片，按「取消」後也未見新彈窗。這符合空白狀態的預期。使用者後續在原 PNG 卡片仍在時改選 JPEG，再按「取消」，確認仍顯示相同 PNG 檔名。
- 進度文字、所有按鈕的目視、照片權限等待中切換、分享及寫入相簿都未完整實測。未進行任何照片或分享動作。

### 單張匯出格式測試

Claude 另派 `LH-B0-05-EXPORT-CONTRACT`。原作者 Luna 在 `codex/lh-b0-export-contract` 只改 `Tests/AdjustmentUITests/PadBatchContractTests.swift`，基準及 HEAD 同為 `c8caa3d56e473494c67c27fac07c4c66a565eb97`。這是測試修正，未改已安裝的 QA。此測試須搭配受審的三檔匯出差異。第 8 版為 `b8c7be02`，後續版本及配對驗證見下節。

最初版本 `fdbbbbb3` 在新產品 493/493 通過，舊產品 1 項有兩個斷言失敗。Gemini PASS，Sol 兩次 FAIL，指出改選後取消的驗證及成對版本證據不足。另抽取兩版的實際副檔名判斷式，連結各自的模組，模擬改選後取消。12 種切換中，新版 12 次保留原格式，舊版 0 次。重新明確匯出後均 12 次跟隨新格式。另跑批次 5 項通過。這些補件未當作實機驗收。Claude 續派加強長期測試，第一個草稿有重複配對，未採計。

最終測試 revision `28ed98750849bfda7297e437ad1213bb6ce807ee170d5ab8bc2afc97daa4e6d6`。四格式逐一對其他三格式，共 12 組。使用實際 PadExportOptions、Binding、request、UniqueFilenameResolver 和 UTType。取消按鈕和另存參數為原始碼檢查，選項由程式改動，不包含實機觸控。重跑 AdjustmentUITests 493/493，重跑其中批次 5/5，兩組退出 0，無跳過。舊程式對照 1 項失敗，4 個斷言符合預期，退出 1。Gemini 和 Sol 針對完整配對複審 PASS，END `01eb9cdab391e217`。Claude 親自登錄並執行 verify，主機再次核對兩項派工均為 READY_FOR_ACCEPTANCE。此處僅採用測試與實機 PNG 另存證據，沒有執行 finish。完整四格式實機流程與發布均未驗。

### 第 8 版留證

`codex/lh-b0-pad-export` 的 `.build/qa-export` 保留 unit13.log、r13.md、r13/layout.log、r13/r13sign.log、r13/sky8。下列命令的裝置與簽署參數以本機變數表示。

```sh
xcodebuild -scheme CardCheck -destination "$SIM" -derivedDataPath "$OUT" -disableAutomaticPackageResolution -only-testing:ExportCardTests test
xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Release -destination "$IPAD" -derivedDataPath "$QA_OUT" -disableAutomaticPackageResolution "INFOPLIST_KEY_CFBundleDisplayName=LumaHarbor QA" "INFOPLIST_FILE=$QA_INFO" "PRODUCT_BUNDLE_IDENTIFIER=$QA_ID" "LUMAHARBOR_SKY_MODEL_DIR=$MODEL" "DEVELOPMENT_TEAM=$TEAM" CURRENT_PROJECT_VERSION=8 build
xcrun devicectl device install app --device "$TEST_DEVICE" "$QA_APP" --timeout 90 --json-output -
xcrun devicectl device info apps --device "$TEST_DEVICE" --bundle-id "$QA_ID" --timeout 20 --json-output -
xcrun devicectl device copy from --device "$TEST_DEVICE" --domain-type appDataContainer --domain-identifier "$QA_ID" --source "$SOURCE" --destination "$LOCAL" --timeout 20 --json-output -
```

- 上列均退出 0。卡片取自受審原始碼，搭配六則繁中資源。模擬器 1 項測試，320、507、744、1024、1180 點，兩種外觀與兩個狀態共 20 組，量得寬度均未超限。這是元件尺寸檢查。簽署的 QA 8 執行檔 SHA-256 `d3150be9833a3549ac445dd55af2357e34d139c84474aaab7412060d7182e238`，描述檔有效至 12 月 24 日 UTC。
- 讀回前限定已配對的 M1 iPad、獨立 QA 第 8 版及兩個指定檔案，核對時間與大小。兩份 PNG 的 SHA-256 均為 `5fbaaaeecb09ac5ae501323aca48f8d9c18f4b8d13ef7365fc8806f9eccc216d`。以 Read8.swift 解碼為 1024 × 768、每頻道 8 位元的 sRGB，RGBA SHA-256 `5df622c71672f2a0189001c98e43caba297bd6543f91de3da12d93f7a8d09acb`。沿用 Compare.py 和前述區域門檻，兩區均通過。
- 全圖另計。實際 iPad PNG 與 Mac 重播同一份 iPad 遮罩的輸出相比，786,432 像素中 133,571 個不同，僅 3 個最大頻道差超過 1，最大差 2。若 Mac 用自己的遮罩，則 138,007 個不同，2,691 個超過 1，最大差 23。不能據此宣稱跨平台逐像素相同。前節 6,419 是在同一台 Mac 比較兩種遮罩得到的差異。

### 格式回歸指令與限制

測試樹 `.build/qa-contract` 留存探針與前後清單。取兩份相同基準，每份各 664 檔。正對照另含三個審過的產品差異檔，逐檔與第 8 版建置來源核對。負對照保留舊產品。兩份皆套用相同測試變更。

```sh
python3 -B .build/qa-contract/CancelProbe.py
dev-flow run LH-B0-05-EXPORT-CONTRACT combined -- swift test --package-path .build/qa-combined --disable-index-store -Xswiftc -gnone --filter AdjustmentUITests
swift test --package-path .build/qa-negative --disable-index-store -Xswiftc -gnone --filter PadBatchContractTests.testEditorFileExporterUsesSelectedExportFormat
swift test --package-path .build/qa-combined --skip-build --filter 'PadBatchExporterTests|PadEditorExportContractTests.testBatch'
git diff --check HEAD
```

探針驅動程式退出 0，新舊子程序依序 0、1。新版本組合、舊版對照、批次重跑、差異檢查依序退出 0、1、0、0。批次 5 項為同一組測試中的 2 項實際合成匯出與 3 項接線。舊版失敗位置為第 63、69、72、73 行。補測前後清單 `r15-before.json` 與 `r15-after.json` SHA-256 均為 `abec3943d9f3174786cf7d690afc5dff5d5b80122cb0759bd93ac9e368b85a4f`。兩樹每份檔案比對皆通過。審查附件為 `t15.md`。這一檔測試獨立於已安裝的 QA 8 產品。

## 2026-12-18 單張匯出中央彈窗

使用者已確認 QA（8）保留原 PNG 卡片時改選 JPEG 再取消，仍顯示原 PNG 檔名。該次只驗檔名，沒有以這項目測推定再次另存的內容。依使用者要求，進度與完成訊息改在編輯區中央顯示，移除下方卡片。取消設定不會觸發新匯出。

- Claude 主持原任務 `LH-B0-05-PAD-EXPORT`，原作者 Luna 在 `codex/lh-b0-pad-export` 續作。基準及 HEAD `c8caa3d56e473494c67c27fac07c4c66a565eb97`，revision `6c6ae332d5a3644f027cb409e66ee37cc614c98910252ec590078aab3643a094`。實際差異只含 PadEditorView.swift、PadEditorExportViews.swift、PadEditorExportContractTests.swift。保留原工具列、儲存至檔案、分享、儲存至照片與完成四個操作、相簿權限與編碼流程，未改批次。
- 既有 QA（8）三檔與建置快照吻合。第一個置中版本 `f4d37d83` 的一般完成狀態高 452 點，方向正確但留白太多。原作者在 `ab3a85bb` 額度中斷。續辦時先保存差異，重跑 74 項通過，發現單張「完成」測試會誤比對批次按鈕。原作者已限定元件範圍並加強實際按鈕及版面檢查。
- 測試和 iPad 建置分開使用兩份隔離副本。兩份均逐一比對 667 檔，組合天空 `81b63db7`、色標 `ef07c84d`、新匯出及獨立格式測試 `28ed9875`。保留個別工作樹與未提交差異，後續整合需配對重驗。
- 新版指定測試 74/74，組合 AdjustmentUITests 496/496，重跑其中的批次 5/5，均無跳過，退出 0。模擬器測試 1 項，使用相同彈窗程式與等效顯示條件，搭配合成單色背景、繁中與測試檔名，不含完整 App。六種尺寸、淺深兩色、進度及完成兩狀態共 24 組。途中預覽有 4 組特大字級顯示貼邊。上下各留 12 點後，24 組中心偏差均在 2 點內，4 組可捲到最底，截圖另存。一般完成窗 520 × 154 點、窄版 296 × 220 點。模擬器結果不代替實機觸控、VoiceOver 或完整工作流程。
- 同版 Gemini、Sol 唯讀複審 PASS，兩段 END 為 `d5d6021ec6bdbc6a` 和 `51f21c1c515d081e`。Claude 原生 Bash 未能登錄，明確授權主機代登，Claude 核對完整輸出後批准僅原地更新獨立 QA。狀態 READY_FOR_ACCEPTANCE，未 finish。
- iPad Release 0.3.0（9）執行檔 SHA-256 `75017ed6397216becc9106c20cfd473c08c724710e11ae97ed2170c90b7624ce`。本機安裝包在安裝前後雜湊相同。簽章、QA 身分與權限、模型逐檔核對、隱私掃描通過。描述檔有效至 12 月 24 日 UTC。原地更新後裝置回讀為 LumaHarbor QA 0.3.0（9），啟動成功，3 秒後同一程序仍在執行。原 App 版號未變，12 個已知合成測試項目的大小與權限保持不變。未碰正式圖庫或雲端。
- 未變更的 PhotoDocumentStore.swift:1094 有 Swift 6 隔離警告，已受審的天空組合 LocalAdjustmentsPanel.swift:1372 有捕捉警告。此次匯出三檔未出現這兩項警告。保留既有風險，不延伸修改。
- 使用者在獨立 QA（9）以合成 Sky.dng 匯出 PNG，確認完成彈窗在中央、四個按鈕完整，按「完成」能關閉。此三項實機 PASS。Claude 已核對裝置回讀與使用者回報，接受這三項，兩個派工均維持 READY_FOR_ACCEPTANCE。第 8 版證據僅供對照。

| 驗收項目 | QA（9）判定 | 證據與限制 |
| --- | --- | --- |
| 單張 PNG 完成彈窗置中 | PASS | 使用者在合成 Sky.dng 上確認 |
| 四個操作完整顯示 | PASS | 實機目視，不推定每個動作已執行 |
| 按「完成」關閉 | PASS | 使用者實際點按 |
| 進度顯示位置與大字捲動 | NOT RUN | 本版已有模擬器證據，實機未逐項回報 |
| 儲存至檔案、取消後保留原檔名 | NOT RUN | 第 8 版通過，本版未重測 |
| 系統分享 | FAIL | 補驗按分享未見選單。第 11 版另列 |
| 相簿寫入、VoiceOver | NOT RUN | 第 9 版未執行 |

發布未驗。維持 Phase 0，未合併。

### 指令與證據

匯出樹的 `.build/qa-export` 保留 r18-interrupted.patch、r18-unit.log、r20-unit.log、r20.md，另在 r20 子目錄保存 paired.log、batch.log、layout.log、layoutBounds.log、layout-images 及 sign.log。個人路徑、裝置、團隊與簽署值僅保留在本機。組合測試從 r20 執行，模擬器從 layout-test 執行，裝置建置在 combined 執行。

```sh
git diff --check HEAD
dev-flow run LH-B0-05-PAD-EXPORT unit -- swift test --disable-index-store -Xswiftc -gnone --filter 'PadEditorExportContractTests|PadExportOptionsTests|PadEditorCompositionContractTests|PadEditorLayoutPolicyTests'
swift test --package-path paired --disable-index-store -Xswiftc -gnone --filter AdjustmentUITests
swift test --package-path paired --skip-build --filter 'PadBatchExporterTests|PadEditorExportContractTests.testBatch'
xcodebuild -scheme CardCheck -destination "$SIM" -derivedDataPath "$OUT" -disableAutomaticPackageResolution -only-testing:ExportCardTests -resultBundlePath "$RESULT" test
xcrun xcresulttool export attachments --path "$RESULT" --output-path "$IMAGES"
xcrun swift -O layoutBounds.swift layout-images
xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Release -destination "$IPAD" -derivedDataPath "$QA_OUT" -disableAutomaticPackageResolution "INFOPLIST_KEY_CFBundleDisplayName=LumaHarbor QA" "INFOPLIST_FILE=$QA_INFO" "PRODUCT_BUNDLE_IDENTIFIER=$QA_ID" "LUMAHARBOR_SKY_MODEL_DIR=$MODEL" "DEVELOPMENT_TEAM=$TEAM" CURRENT_PROJECT_VERSION=9 build
```

上列命令均退出 0。另以 `dev-flow status LH-B0-05-PAD-EXPORT`、兩次 `dev-flow review` 與 `dev-flow verify LH-B0-05-PAD-EXPORT` 依序核對，皆退出 0。完整命令、revision、收據、輸出及出碼見 r20/registration.txt。使用下列裝置命令，均退出 0。

```sh
codesign --verify --deep --strict "$QA_APP"
bash Scripts/verify-release-privacy.sh "$QA_APP"
xcrun devicectl device install app --device "$TEST_DEVICE" "$QA_APP" --timeout 45 --json-output -
xcrun devicectl device info apps --device "$TEST_DEVICE" --bundle-id "$QA_ID" --timeout 45 --json-output -
xcrun devicectl device process launch --device "$TEST_DEVICE" "$QA_ID" --timeout 45 --json-output -
xcrun devicectl device info processes --device "$TEST_DEVICE" --filter "processIdentifier == $QA_PID" --timeout 45 --json-output -
```

### 2026-12-18｜獨立 iPad 的效能與匯出操作

使用者在 QA（9）看到中央彈窗，按分享沒有出現系統選單。此操作 FAIL，與彈窗置中、操作完整和完成可關閉的 PASS 分列。使用者同意由 Claude 主持獨立 QA（10）及（11）原地覆裝與量測，並同意親自按一次新增合成 PNG 至系統「照片」。已告知 iCloud 照片可能同步。禁止代發、預先允許相簿權限、讀取相簿或使用正式資料。

#### 量測範圍與審查

T4 於匯出樹的 `.build/qa-export/D028/p01` 留存測試。原產品及分支不變。主機逐檔核對 QA（9）所用的 667 檔。測試副本更動 10 個檔案，包含時間點、主執行緒約 10 ms 抽樣、兩次畫面更新的代理值、隔離開圖與只記錄匯出動作結果。只有 QA 專用識別及測試參數才啟用。啟動時另建暫存根目錄，僅接受三個名稱、大小及 SHA256 相符的合成檔。重開試次沿用同一暫存遮罩快取。未清全機快取，不假設 Core ML 從未在此裝置執行。

| 證據 | SHA256 |
| --- | --- |
| tests.diff | `e86e08b55183859fd04b820fd8678eae2a555264d71af4064189b82bec61ca01` |
| grade.py | `8eb2a2fe3970df85c5fe585b5b7d0ec681916e0b44f9725c594c9848b1e86a92` |
| QA（10）執行檔 | `1e0cf5f4c1227c4ea8c7841befd774ced1564a0e39c10476545b50e18adb45db` |
| QA（11）執行檔 | `1e2e2e10351c53bbdb17903049161fc0f6a6907c4b8c5af805b2d6849f61065c` |

Gemini 初審 PASS，Sol 初審 FAIL。原始的 sky 或 empty 只能說明結果，缺事件或缺檔的情況不得計為合格。主機新增 grade.py 並通過 16 項檢查。兩方於同一測試版複審 PASS，回傳兩個尾碼 `4189b82bec61ca01` 與 `594c9848b1e86a92`。Claude 核對同版 SHA，僅同意實測。第 10、11 版 Release 建置、簽章、權限、隱私掃描、模型逐檔比對皆通過。建置保留 Swift 警告，包括測試副本 return 換行、既有儲存 actor 隔離及弱引用擷取。第 10 版第一次安裝前檢查錯把來源版號當目標，退出 1，當次沒有安裝。修正主機檢查後，核對來源為第 9 版再執行。

#### M1 iPad 分段量測

每列一筆。除記憶體為 MiB，時間均為 ms。各版的第一列是使用者在已解碼預覽按下天空，從 SwiftUI 動作進入時計時。其他列為測試程式呼叫同一 EditorSession。提示欄取提示視圖在前景視窗出現後第二個 CADisplayLink 回呼。預覽欄為第一個帶遮罩的編輯器預覽發布。兩項都是代理值，未直接量螢幕發光或實體觸控事件。最後一欄核對同一 iPad 前版的遮罩指紋。快取列額外確認沒有載入或預測。

| 試次 | 提示 | 到就緒 | Core ML | 就緒到遮罩 | 總等待 | 最大間隔 | 取樣峰值 | 預覽 | 基準核對 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| 10 手點 Sky | 160.1 | 13485.329 | 13311.633 | 145.957 | 13631.286 | 153.913 | 275.09 | 13672.46 | PASS |
| 10 重啟並連續呼叫兩次 | 66.62 | 167.239 | 95.574 | 85.002 | 252.241 | 48.462 | 274.67 | 283.31 | PASS |
| 10 同程序 Focus1 | 71.06 | 138.628 | 72.115 | 73.539 | 212.167 | 46.247 | 278.8 | 228.2 | PASS |
| 10 模擬警告後 Focus2 | 63.52 | 139.16 | 72.013 | 72.926 | 212.086 | 45.527 | 274.17 | 230.12 | NOT RUN |
| 10 記憶體命中 | 71.27 | — | — | — | 78.156 | 53.405 | 112.77 | 100.5 | 快取 |
| 10 重開磁碟命中 | 82.23 | — | — | — | 88.395 | 69.875 | 106.88 | 116.7 | 快取 |
| 11 更新後手點 Sky | 143.56 | 13297.164 | 13148.662 | 111.432 | 13408.597 | 136.472 | 276.44 | 13445.48 | PASS |
| 11 重啟並連續呼叫兩次 | 67.99 | 169.031 | 95.468 | 86.148 | 255.179 | 52.616 | 275.08 | 284.98 | PASS |
| 11 同程序 Focus1 | 57.98 | 131.234 | 70.015 | 77.553 | 208.787 | 41.44 | 280.77 | 227.58 | PASS |
| 11 模擬警告後 Focus2 | 71.36 | 147.074 | 74.237 | 67.811 | 214.884 | 52.327 | 275.99 | 232.25 | NOT RUN |
| 11 記憶體命中 | 64.89 | — | — | — | 71.132 | 47.254 | 107 | 93.67 | 快取 |
| 11 重開磁碟命中 | 82.07 | — | — | — | 87.445 | 62.273 | 106.45 | 114.69 | 快取 |

- 兩次手點都確認有提示及結果。QA（10）首次與 QA（11）更新後首次的就緒到遮罩均在 500 ms 內，判定 PASS。依 [D-028](../../coordination/DECISIONS.md)，首次與更新後首次的準備時間都超過 8 秒，主執行緒最大取樣間隔都超過 100 ms，兩項各自 FAIL。提示代理在 300 ms 內，目視可見，準確的螢幕延遲仍未直接量測。模型建構約占準備的 99%，不能用更新前重開、快取或 Mac 的時間取代。
- 點擊前兩次 RAW 解碼各約 78、86 ms 及 74、67 ms。手點前 1.5 秒的最大取樣間隔為 109.044、100.934 ms。沒有同手勢的獨立對照，無法將停頓全歸因於模型。取樣峰值為程序 footprint，未量系統瞬間最高值。
- 自動重啟測試連續呼叫兩次，兩版都只建立一層及一次預測。Focus1 與 Focus2 均回傳空遮罩。Focus2 沒有先前同樣本基準。兩版模擬呼叫釋放後都等到下一次觸發才載入。實體記憶體壓力、同動作的平移縮放比較及失敗重試仍缺實機證據。自動連呼和手指連點分列。
- 所有有效量測均在開圖、預覽至動作前未記錄模型載入或推論。取樣由開圖前開始，冷啟動更早階段沒有計時。兩版手點、程序再開、兩種快取的 Sky 遮罩 SHA256 均為 `2939adaf4250b6695be3e82ab93cea0060ed408d7ff54bcde8204ac86646dd49`，與先前同一台 iPad 證據相符。先前跨平台遮罩差異仍保留。

#### 匯出與目的地

- QA（11）以新的合成圖複本和預設天空圖層建立 PNG。額外的匯出準備試次總等待 297.69 ms，不列入上述 12 筆效能樣本。沒有調整第 8 版已存檔。程式只產生本機測試輸出，不自行選擇目的地。
- 分享開啟與關閉 PASS 一次。使用者看到分享選單，主機確認 `sharePresented`、`shareGone`。未測真實傳送。第 9 版按分享沒反應仍保留 FAIL。第 11 版未變動 ShareLink，不能據此宣稱已修正。
- 儲存至照片 PASS。使用者確認已操作，從本次 QA 的定向讀回確認 `pngReady`、`photosTapped`、`creationRequested`、`changesCompleted`，沒有 `photosDenied` 或 `photosFailed`。確認的是新增請求完成，未查閱系統相簿、其他資產或雲端同步狀態。旗標只記有無，不推算資產總數。不得重複新增。
- QA（11）儲存至檔案能開啟選擇器，取消後保留原 PNG 檔名。使用者實機回報，沒有另存或覆寫。同一份 PNG 實際另存與內容比對見第 8 版。
- 使用 iPadOS 18.6 模擬器、與 QA 同一份彈窗及獨立合成圖，XCUITest 點「分享」，偵測到 popover，點視窗外取消。建置及 1 項 UI 測試退出 0。Xcode 在測試結束後關閉模擬器，第一次取回觀測值時 simctl 退出 149，外層腳本退出 1。只重啟同一模擬器後，確認該隔離 App 的 opened、closed 兩項均為真，還原關機，退出 0。沒有選目的地。證據在 D028/share-sim，模擬器不能取代實機。
- 兩次手點提示可見，代理時間符合 300 ms。Claude 依實際門檻複核，首次與更新後的模型準備、最大取樣間隔未過，整體 Phase 0 BLOCKED。未執行實體硬體壓力、畫面同手勢對照、故障復原實機流程、VoiceOver 及正式版驗收。未擴充到正式圖庫或實拍樣本，未授權第 12 版。

```sh
xcodebuild -project PopupCheck.xcodeproj -scheme PopupCheck -destination "$SIM" -derivedDataPath "$SIM_OUT" -disableAutomaticPackageResolution -parallel-testing-enabled NO -resultBundlePath "$SIM_RESULT" test
xcrun simctl boot "$SIM_ID"
xcrun simctl bootstatus "$SIM_ID"
xcrun simctl get_app_container "$SIM_ID" org.lumaharbor.Isolated.PopupCheck data
xcrun simctl shutdown "$SIM_ID"
```

#### 驗證命令及限制

建置與部署沿用上節獨立 QA 的命令，來源切換至 p01/combined，兩次 CURRENT_PROJECT_VERSION 分別為 10、11，兩次實際安裝、讀回版號及啟動均退出 0。安裝前後另核對原 App 版本資訊與 12 個已知 QA 項目的大小及權限，唯讀位置仍為 0500。主機檢查來源版本確為 9→10 及 10→11。安裝程式的 QA9 訊息指本機簽署對照包。測試識別只存在本機。讀取結果時只允許本輪識別對應的 JSON 和固定回呼字樣。各次啟動、定向讀回與主機判讀均退出 0。尚未寫出的檔案初次輪詢為空，待該次結束後才判定。

```sh
python3 -B grade.py
shasum -a 256 tests.diff grade.py
xcrun devicectl device process launch --device "$TEST_DEVICE" "$QA_ID" "LHQA-D028-manual_$RUN" --timeout 45 --json-output -
xcrun devicectl device process launch --device "$TEST_DEVICE" --terminate-existing "$QA_ID" "LHQA-D028-auto_$RUN" --timeout 45 --json-output -
xcrun devicectl device process launch --device "$TEST_DEVICE" --terminate-existing "$QA_ID" "LHQA-D028-replay_$RUN" --timeout 45 --json-output -
xcrun devicectl device process launch --device "$TEST_DEVICE" --terminate-existing "$QA_ID" "LHQA-D028-export_$RUN" --timeout 45 --json-output -
xcrun devicectl device info files --device "$TEST_DEVICE" --domain-type appDataContainer --domain-identifier "$QA_ID" --subdirectory tmp --no-recurse --filter "$ALLOWLIST" --timeout 45 --json-output -
xcrun devicectl device copy from --device "$TEST_DEVICE" --domain-type appDataContainer --domain-identifier "$QA_ID" --source "tmp/$RESULT_FILE" --destination "$OUTPUT" --timeout 45 --json-output -
```

RUN 每次使用新識別，僅 replay 沿用對應 auto 的識別以驗磁碟快取。裝置檔案、原始輸出、金鑰和裝置資訊不得交接或送審。兩份簽署輸出、測試差異、主機判讀、執行命令與去識別摘要保留在 p01。未修改產品 Git 差異、主線或正式圖庫。
