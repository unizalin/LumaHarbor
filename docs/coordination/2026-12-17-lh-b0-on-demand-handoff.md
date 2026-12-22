# Phase 0｜按需載入交接

> **歷史紀錄**　2026-12-22 由 Claude 從本機分支 `codex/lh-opt-b-0` 的工作樹收錄，原判定未改。文中的狀態、授權與下一步只適用於當時，現況見[任務表](OPTIMIZATION-STATUS.md)。

[任務表](OPTIMIZATION-STATUS.md) · [報告](../testing/reports/2026-12-17-lh-b0-on-demand.md) · 上一輪 `2026-12-16-lh-b0-sky-handoff.md`（只在本機分支 `codex/lh-opt-b-0`）

## Status

BLOCKED

## 接續紀錄

2026-12-17，依 [D-028](DECISIONS.md) 續辦 Phase 0。Claude Code 主持與驗收。Luna 是產品唯一作者，主機負責量測、隔離驗收與協調文件。Gemini、Sol 唯讀，Muse 由使用者人工交審。只允許同版審查通過後並存安裝獨立 iPad QA 版。不得覆蓋舊 App、使用正式圖庫、擴充雲端檔案、整合或進入 Phase 1。

## Git state

- 本輪核對遠端、主線與新產品樹 `codex/lh-b0-sky-on-demand` 的基準均為 `c8caa3d56e473494c67c27fac07c4c66a565eb97`。協調樹 `codex/lh-opt-b-0` 修改文件前為 `778f4436282c53bf2a6ac3e325d05a02270509ec`。工作樹須分開核對。
- `LH-B0-04-MAC-READY` 原作者停手後由 Claude 核對並解除派工，未發布。R8 原八檔保留。歷史 FIRST、SKY、RECOVERY、SHORTCUT 仍循前輪交接 `2026-12-16-lh-b0-sky-handoff.md`，禁止另套一次。僅因磁碟空間不足，使用者明確同意移除舊樹 `.build/out`、`.build/ipadunsigned` 兩個可重建目錄。自動核准審查拒絕直接永久刪除，代理僅移至垃圾桶。移至垃圾桶的操作已完成，禁止重做。此授權不延伸至其他項目。原始碼與 QA 證據未變，重編時需重新建立建置產物。

## Changes

變更啟動與記憶體壓力流程。點擊時顯示等待提示，非同步完成原模型預測，擋重複新增、失敗原層重試。覆蓋共用編輯器、八語系及回歸測試。

## Verification

先比對 `git status -sb`、`git rev-parse HEAD` 和 `dev-flow status LH-B0-04-ON-DEMAND`，含兩個新檔。測試、版本與未過項見[分項報告](../testing/reports/2026-12-17-lh-b0-on-demand.md)。舊 revision 的審查不可沿用。

## Dirty files

產品修改僅原樹可恢復，未提交。版本 `81b63db77c1be72ab92957b97f8e48d5c11af609788776c676cf2436ec2d3d02`，odt8 149 項與 extra8 134 項通過，隔離 16 份遮罩一致。方案四份文件已在協調分支本機提交 `cb2b9182e4b45d70e144608ffa48c2f063dcd6bb`。交接、報告、CURRENT 和任務表只保留在協調分支工作區，未提交。請勿使用 a835ad8d、02a45af0 或 32770dce 的差異證據放行。受驗檔案如下。

- `Sources/AdjustmentUI/LocalAdjustmentsPanel.swift`
- `Sources/AdjustmentUI/SkyMaskPrewarm.swift`
- `Sources/AdjustmentUI/SkyMaskStatusView.swift`
- `Sources/EditorCore/EditorSession+Opening.swift`
- `Sources/EditorCore/EditorSession+Preview.swift`
- `Sources/EditorCore/EditorSession+SkyMask.swift`
- `Sources/EditorCore/EditorSession.swift`
- `Sources/Localization/Resources/de.lproj/Localizable.strings`
- `Sources/Localization/Resources/en.lproj/Localizable.strings`
- `Sources/Localization/Resources/es.lproj/Localizable.strings`
- `Sources/Localization/Resources/fr.lproj/Localizable.strings`
- `Sources/Localization/Resources/ja.lproj/Localizable.strings`
- `Sources/Localization/Resources/ko.lproj/Localizable.strings`
- `Sources/Localization/Resources/zh-Hans.lproj/Localizable.strings`
- `Sources/Localization/Resources/zh-Hant.lproj/Localizable.strings`
- `Sources/LumaHarborApp/LumaHarborMainApp.swift`
- `Sources/LumaHarborApp/MacSkyModelLifecycle.swift`
- `Sources/RawProcessingCore/Vision/DETRSkyModel.swift`
- `Sources/RawProcessingCore/Vision/SkyMask.swift`
- `Tests/AdjustmentUITests/SkyMaskStatusPresentationTests.swift`
- `Tests/EditorCoreTests/EditorSessionSkyMaskTests.swift`
- `Tests/LumaHarborAppTests/MacSkyModelLifecycleTests.swift`
- `Tests/RawProcessingCoreTests/DETRSkyMaskTests.swift`

協調文件單獨保存。主計畫、驗收規格、派工、決策、CURRENT、任務表、本交接和報告共八份。

## 審查交接

本輪 `LH-B0-04-ON-DEMAND` 由 Claude 主持。先前 `32770dce` 未過，已修正三項。最新 Gemini 限定 PASS，Sol 初判 FAIL，經同版本過期錯誤測試 12/12 與完整上游程式補件後複判 PASS，細節見報告。使用者已人工轉交 Muse 並回傳限定 PASS，Claude 核對全碼與九段 END 登錄完成，當時 verify 成功，後已解除派工，狀態 RELEASED。審查包位於產品工作樹 `.build/qa-LH-B0-04-ON-DEMAND/Muse-81b63db77c1b/Muse-Review-Final.md`。九段 END 順序為 `8cbcba04a38c2cab`、`41356637f5e88546`、`ce03ead911cc0115`、`83b179fde2df053b`、`8d97a4574ec47b4e`、`00ae476324596195`、`ba094ceeda7de95b`、`856429e15b1a05a5`、`0fcceba6aae94bf6`。不得代送或代判。若產品版本不同，不沿用審查。

## Concerns and blockers

M1 iPad 上獨立 QA 版已簽章、並存安裝，啟動命令成功。QA 本機 Documents/Phase0 起始八份合成檔讀回一致。本輪新增 Sky.dng、兩個拒寫測試副本及本機測試產物，不重複傳檔。限定 Phase0 下已知合成檔。QA 容器內曾有非測試項目，禁止按順序讀取未知紀錄、快取、照片或整庫。雲端和原 App 未改。天空正反樣本與重開、單圖對焦與雙圖換指、Write 新增和修改均已驗。僅採計正向天空指紋與快取鍵均核對相符的複本，Mac 新舊版相同，iPad 與 Mac 的 448 × 448 粗遮罩相差 163 像素。裝置計時、完整品質、Mac 色點提示及跨裝置 XMP 仍未完成。不得以舊測試或編譯結果替代。

## iPad 色標補修

使用者同意另開兩檔修正及審查後只更新獨立 QA。Claude 主持派主機 Codex 單一作者。分支 `codex/lh-b0-pad-swatches`，工作樹 lh-b0-pad-swatches，基準同上 c8caa3d，未提交，revision `ef07c84d9a3646e88d773836a17d0d8ad9d0e1aac083b87194a34205caea4f5a`。只改 Sources/AdjustmentUI/PhotoColorLabelControls.swift 與 Tests/AdjustmentUITests/PhotoColorLabelMenuTests.swift。Mac 指定 2 項通過，另跑包含該 2 項的 AdjustmentUITests 共 492 項通過。iOS 全套件建置因其他測試使用 Process 失敗。隔離模擬器套件 3 項通過，加成像探針後 4 項通過。Gemini 初審要求補件，Sol 初審 FAIL。補件後同版複審均 PASS，END `afed5514a27b40ba`，Claude 已登錄，初次 verify 為 READY_FOR_ACCEPTANCE。

Claude 核准主機只更新獨立 QA。隔離建置目錄 `.build/swatches/combined` 由主線基準加受審天空 23 檔與色標 2 檔組成。已核對 667 份檔案、簽章、權限、模型和隱私掃描。QA 0.3.0（6）已原地更新至（7），裝置回讀成功，原 App 版號與 11 個已知 QA 測試項目的大小及權限保持不變。未卸載或清除資料。

使用者確認 QA 0.3.0（7）的五個顏色都已顯示，選綠色可見勾，選「無色標」可正常清除。Claude 核對同版兩檔後親自執行 `dev-flow finish LH-B0-03-PAD-SWATCHES`，再查 `status` 為 `VERIFIED`。後續使用者回報淺色及深色兩種外觀都正常，Claude 同意記為外觀實機 PASS。未另取得每次切換時勾選位置的逐步紀錄。色標限定派工已結案，B0-03、04、05 仍有未驗項目。

## 已存天空的顯示與匯出

Claude 已核對 Mac 隔離比對。基準與候選各測三組，使用相同合成圖、設定及同一輸入遮罩時，預覽與全解析度 PNG（原圖與輸出皆為 1024 × 768）逐像素相同。重播已存遮罩時來源呼叫為 0。換用不同裝置產生的遮罩時，中間邊界不同，1024 × 768 預覽影響 6,433 像素，1024 × 768 匯出影響 6,419 像素，最大頻道差 23，見報告。這是 Mac 測試結果。第 7 版實際簽章效期至 12 月 24 日 UTC。現有記錄無法直接驗證 D-028 的四個裝置時間門檻。未進行全機追蹤，未授權新增量測程式。

使用者在 QA（7）按下「匯出」後未見反應，完成回饋 FAIL。「儲存至檔案」與另存結果 NOT RUN。第 7 版 Sky.png 只核對過檔名、時間與大小，來源未確認，未取回或採計。後續只使用第 8 版指定的合成輸出。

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

## 2026-12-18 實機補驗與停止點

QA（9）按分享未見選單。獨立 QA（10）及（11）已更新並完成分段計時。QA（11）分享開啟與關閉通過一次，未外送，第 9 版原因未確定。使用者按一次儲存至照片後，Photos 新增請求與完成回呼通過，未讀取相簿。QA（11）儲存至檔案能開啟選擇器，取消後保留原 PNG 檔名。

- Claude 主持，T4 只在既有匯出樹的 `.build/qa-export/D028/p01` 建置計時副本。使用者批准審查後只更新兩次獨立 QA。兩方複審通過，測試差異 `e86e08b5`，主機判讀 `8eb2a2fe`。裝置為第 11 版。輸出、完整雜湊與實測見[報告](../testing/reports/2026-12-17-lh-b0-on-demand.md)。原四組產品差異及審查狀態不變。
- 12 筆效能試次另加 1 筆匯出準備。手點兩版各一次，QA（10）首次與 QA（11）更新後首次就緒為 13.485／13.297 秒，主執行緒最大間隔為 153.913／136.472 ms。兩項 FAIL。就緒到遮罩 145.957／111.432 ms，500 ms 門檻 PASS。遮罩與同一台 iPad 基準相同。提示可見且雙拍代理在 300 ms 內。未直接量測硬體觸控及面板。
- 先前實機已測功能，這次增加分段時間。不要用快取或重啟成績取代失敗樣本。不授權自動重試寫入照片。測試旗標僅用於隔離副本，沒有新增正式版功能。
- 依當時 D-028，Claude 結論為 Phase 0 不通過。分享曾經失敗的原因、實際記憶體壓力、同動作對照與 Mac 色點提示仍待查。

## 2026-12-18｜D-029 接續範圍

本輪將 VoiceOver 人工操作驗收及 iPad 與 Mac 跨裝置 XMP 同步驗收列為 `SKIPPED`（使用者延後），不阻擋 Phase 0。保留無障礙功能、本機 XMP 新增、修改、拒寫回退與資料保護。請依[任務表](OPTIMIZATION-STATUS.md#待辦清單)保留這兩項，不自動重派。歷史 FAIL 與 NOT RUN 不追認通過。

## 2026-12-18｜D-030 接續範圍

AI 天空首次使用與 App 更新後首次使用，從點擊到模型就緒的上限均為 iPad 15 秒、Mac 8 秒。兩端點擊回饋 ≤ 300 ms、就緒後至粗遮罩 ≤ 500 ms、主執行緒最大取樣間隔 ≤ 100 ms。記憶體壓力後首次按需重載仍為兩端各 ≤ 8 秒，另行列報。保留原模型、畫質與按需載入。

iPad QA（10）首次 13.485 秒、QA（11）更新後首次 13.297 秒，兩筆數值低於新上限。保留 D-028 原判 FAIL，本次未重測，不回溯放行。主執行緒最大間隔 153.913／136.472 ms 仍超標。先前的 grade.py 固定使用 8 秒，僅作當時測試證據。下次驗收須核對平台與載入情境，不得直接重用舊門檻。

## Next action

留在 Phase 0。待使用者確認是否另派 iPad 主執行緒停頓診斷。優先比對選單互動、編輯面板更新與模型載入的時間，保留 QA（11）與既有結果。未授權修改產品、覆裝、存取正式圖庫、合併或進入 Phase 1。
