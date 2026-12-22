# 方案 B v1.5 · Phase 1 隔離調查與修正順序

2026-12-19 · D-041 · `LH-OPT-B-1` · [任務表](OPTIMIZATION-STATUS.md) · [派工與審查](OPTIMIZATION-DISPATCH.md) · [驗收規格](../superpowers/specs/2026-12-15-core-architecture-optimization.md)

**D-042 · 2026-12-20 · 0.3.1 日常使用候選**　Claude Code 已完成 Phase 1 三項限定技術終驗，三樹均為 VERIFIED。兩份 Muse 回條已核對，無須再送。已唯讀盤點整合衝突，尚未完成產品整合。先看[本次交接](2026-12-20-lh-031-daily.md)核對新工作樹及派工範圍。D-041 以下為歷史，不沿用舊停止點。

使用者確認 QA 13 限定結案，正式啟動 Phase 1。三項已調查，技術結案 1/3。下方 D-040 只記錄修改前的調查。Phase 2 至 5 的 20 項尚未排程。原估 3–5 工作天指整個 Phase 1，實際工期受保護設計與複審影響。未核准進下一階段。

## D-041　本輪開發與審查

授權已更新。Codex 主持架構，Claude Code 以工作摘要下達派工並授權本機協調者登記及執行 dev-flow。下列任務由 Codex 各自獨立寫入。基準同本頁記錄的 c8caa3d。三樹均在同一本機 Git 儲存庫，以分支名在 git worktree list 定位。協調樹單獨保留文件。未整合。

| 任務 | 分支 | 已登記檔案與目標 |
| --- | --- | --- |
| LH-B1-01 | codex/lh-b1-01 | PhotoLibraryService.swift、PhotoIndexStore.swift、PhotoDocumentStoreListingTests.swift。保護重建，不改格式 |
| LH-B1-02 | codex/lh-b1-02 | docs/testing/reports/2026-12-19-b1-02-sky-output.md。唯讀比較後交報告 |
| LH-B1-03 | codex/lh-b1-03 | EditorSession.swift、EditorSession+SkyMask.swift、EditorSession+Preview.swift、EditorSession+Snapshots.swift、EditorSessionSkyMaskTests.swift。保護解碼警告、A/B 完整遮罩與回切 |

外送最多 12 個不同檔案及去識別數字，本批實際使用 9 個不同路徑。只送實際修改的必要差異或報告。Gemini 唯讀審查，GPT-6.2 Sol 驗證，01 與 03 另需使用者交給 Muse，Claude Code 技術終驗。無裝置或整合權限。

**執行進度**　2026-12-20 更新。B1-02 已限定結案。B1-01、B1-03 的隔離測試、兩端建置、隱私掃描及 Gemini 與 Sol 複核均通過，待 Muse 人工覆核及 Claude Code 終驗。

### 版本、測試與停止點

主線與三樹 HEAD 同為 `c8caa3d56e473494c67c27fac07c4c66a565eb97`。Claude Code 依使用者授權派工，開發由 Codex 分樹執行。Gemini 採執行環境列出的 Neon High，指定的舊 Flash 型號已不在可用清單。Sol 採本批指定的 GPT-6.2。原版與候選分開判讀，各分支數字不可合計作為整合後結果。

#### B1-01　重建前拒絕不安全操作

- 版本 `39480ca7f9aa22ef7b6fb9e7c4ce73528b8a127104060c95da8f53684f6deffb`。修改登記的三檔。索引在關閉之前查詢有無任何覆寫，包含 NULL。等待中、執行中和無法完成檢查時保留原連線及快取並拒絕重建。沿用原錯誤型別及 SQLite v8。只涵蓋同一服務管理的受控重建，不能防外部刪庫、其他服務同時寫入，也不能找回既已遺失的值。
- 先排除 XCTest 非同步斷言編譯問題。紅燈 red2 的四案中，三案有四次預期失敗，正常重建對照有效。green2 測試 55 通過，另跑其餘項目 3,239 通過，合計 3,294 通過、30 跳過、0 失敗。測試一處雙層 Optional 轉 Any? 警告仍在。第二次寫入中可拒絕重建，未直接觀察第一筆釋放前已入列的瞬間。
- 另用合成 DNG 核對重開及恢復。兩筆覆寫、只餘一筆清除紀錄時都拒絕重建，標記檔與色標不變。全部寫回後重建成功，結果依序為綠、無、藍，三份 RAW 未變。協調樹 `.build/LH-B1-01/probe-ynh93k2a/metrics.txt` 的 SHA-256 為 `3eb8ef4fe7ee2c0efe995743114b3885e3c8ada8bb36797d56b2fb8214c1a815`。
- Mac 與通用 iPad Release 編譯通過。原始 Mac 未去除符號的二進位含除錯路徑，直接掃描失敗。對獨立副本依專案腳本移除除錯符號後，Mac 及未簽章 iPad 包掃描均通過。未安裝。Gemini、Sol 同版 PASS。兩段 END 為 `717f481c719c4e92`、`afa794a29fc3d972`。人工審查包在任務樹 `.build/Muse-39480ca7f9aa/Muse-Review.md`。等待使用者交回 Muse，未完成 Claude 最後驗收。

#### B1-02　輸出合約報告

- 唯一新增檔案為本頁登記的報告。版本 `455fd8677cb6cc62350dfde94614701a1aa0d69dcff4de54d12832e8598fa536`，END `119313c7407bd1d3`。內容和路徑檢查、五個引用連結、差異檢查通過，Gemini 複核 PASS。Claude Code 接受限定報告，呼叫受限本機命令完成 dev-flow finish。另查 status 已為 VERIFIED。保留實拍、模型比較與成本缺口。

#### B1-03　第一版對照與退回原因

- 第一版 `e1f7f509e7e09715981473664f8b7a6de1a225e3f513346ef3709e8464763dc2`。修正測試中的重複通知與像素取樣後，red3 三案共六次預期失敗。green2 的 45 項通過、5 項跳過。其餘 3,248 通過、25 跳過，合計 3,293 通過，30 跳過、0 失敗。兩端 Release 與成品掃描通過。前述均只適用該舊版。
- 同一隔離探針改連當版物件，A → B → A 偵測累計 1、2、2，三幀 RGB 均為 35 / 54 / 73，回 A 強度為 1 且沒有再次淡入。解碼中警告之後沒有額外來源呼叫。協調樹 `.build/LH-B1-03/post-czgcugsm/result.txt` 的 SHA-256 為 `c7e79771e42c62cb7ce2cee4b0c88e68f01ababc6d415117a79e58201b120522`。合成來源呼叫數無法代表實機停頓已解決。
- Sol 退回。需核對不同解碼無天空快照的閒置警告、原路徑換檔後誤套舊遮罩、刪除與切換快照時舊幀失效。Gemini 也退回第一版，指出 A → B → 同解碼 C → A、警告後退出比較的狀態缺口。收到結果時本機測試已修改，舊版 Gemini 回覆只作歷史記錄，未套用至新版本。舊版不送 Muse。

#### B1-03　複審後補測

- red4 的四案中，閒置時發警告、在同一路徑換檔、刪除或切換比較各自失敗，共六項失敗含一次逾時。切至無天空的快照時保留有效 A 運算的對照已通過。
- 計時採用單一實體合成來源，內容為 4,096 位元組的固定值。使用隔離 EditorSession、合成解碼器、替代偵測器及真實預覽管線，關閉遮罩的記憶體及磁碟快取。從切換開始量到新一代高品質畫面顯示且淡入完成。先開 A，再切 B 並回 A 三輪。主線原版三次回 A 耗時 265.976、262.873、261.680 ms，中位數 262.873 ms。七幀共偵測七次，回 A 都須淡入。協調樹 `.build/LH-B1-03/switch-ngcoz28k/base/result.txt` 的 SHA-256 為 `2e7bb6094d493a676cb2e3fb1cf610df665cbbdbbb67c8cec0b25661df93378f`。只判讀這段合成流程，不作為裝置延遲或 p95。

- green3 暴露等待背景核對身分時強度瞬間歸零。保留原斷言，候選保持全強度，核對通過才可用原遮罩。green4 版本 `7010d6c5e2a7cd13d8e8f1dd713b1de87e49583d200ffa650b852efb73167c08` 共改五檔。48 通過、5 跳過、0 失敗，包含 A、B 左右亮度位置檢查，以及 C 與 A 同解碼時的重用。核對檔案採背景讀取檔案屬性，沒有可靠身分的來源仍可一般偵測，停止跨解碼還原。檔案屬性不是內容逐位元組驗證。
- 主線與修訂版探針原始碼 SHA-256 同為 `5c1a17ae636cf378d6b67004f76d84bf70920ea90da6590889ae9447e9723c08`。修訂版三次回 A 分別為 128.181、126.092、128.010 ms，中位數 128.010 ms，較主線少約 51%。每次直接全強度，七幀僅偵測四次，兩組 RGB 取樣均為 35 / 54 / 73。B 仍須偵測。結果 `.build/LH-B1-03/switch-58xldpvx/revised/result.txt` 的 SHA-256 為 `ee2cada445b60fd38340e3b3068756ccefa02b16b5335ce04e0eb498a8a10dbc`。
- 額外合成測試在 A 解碼中發記憶體警告，確認可切到不同解碼的 B，再切回 A。偵測次數依序為 0、1、1，阻擋重試依序為是、否、是。結果 `.build/LH-B1-03/warncmp-zx3gd9x7/revised/result.txt` 的 SHA-256 為 `d88465c91577628edbc5a5566e28452ee49b4ea2b4991121aa639ca4ec0486fb`。
- 此版另跑其餘 3,248 項通過、25 跳過，合計 3,296 通過、30 跳過、0 失敗，iPad 未簽章 Release 編譯通過。Sol 複核再次找出兩條路徑。用雙重閘門讓 A 的解碼結束，切到無天空 B 尚未交出第一幀時發警告，回到 A 逾時。另在 C 穩定後原子替換同一路徑的檔案，回 A 只累計兩次偵測，應為三次，且新檔畫面明暗方向錯誤。red5 的兩案三項失敗含一次逾時，故 7010 退回。

- red5 之後，green5 版 `c1b14d586d20b23c17f1f19129cf73cfcbf1425a0adc86bf2b6b86138482256c` 在比較切換時使舊捕獲失效，並檢查相同解碼的來源。50 通過、5 跳過、0 失敗。收到 Gemini 對 7010 的四段 FAIL 回覆時程式版本已變更，不套用審查狀態。除 red5 已修兩項外，還要保住核對失敗時的高品質預覽、連結指向檔案的來源身分、B 警告後 A 狀態、重疊預覽的捕獲生命週期。

#### B1-03　來源驗證與警告隔離

- red6 第一次有三項通過，另有一項測試未等待預期事件。更正斷言及非同步讀值後，以相同測試檔連結 green5 的舊版物件，獨立跑三案。符號連結在原檔未換時先偵測三次，應為一次。換檔後累計六次，應為三次。B 警告後初回 A 仍被封鎖。高品質換檔對照已通過，未重現慢磁碟。兩案共三個斷言失敗，見任務樹 `.build/old-bind.vGRPMbkJ/run.log`。
- green6 版本 `f342cd31dd103cd7caaddd7fcbaeb875148fe90bea3ad47a63916147518e0743`。共五檔。來源檢查跟隨符號連結，核對失敗時依原品質排程，每次擷取以識別碼核對，切換快照時使舊捕獲失效，保留各自的警告狀態。測試檔 SHA-256 為 `b11c63bdab2d7243ed82d624270ed24bc8b334be1f3b1ce4f4bcc5206e6a3d0b`。54 項通過，5 項跳過，0 失敗。
- 同一合成探針回 A 耗時 126.844、128.601、129.668 ms，與原版相比中位數從 262.873 降至 128.601 ms，縮短約 51%。七幀的 RGB 取樣一致，累計偵測四次，回 A 均無淡入。協調樹 `.build/LH-B1-03/switch-za37ob0i/revised/result.txt` 的 SHA-256 為 `aa3b801a49f32ec21ad7e82f627317b57bc6aeeb8a7bf5001c29789dd85490c0`。這是正常重用時的三次合成觀測，不代表整體編輯速度、真模型、實拍畫質或 iPad 幀率。

- 其餘 3,248 通過、25 跳過。f342 合計 3,302 通過、30 跳過、0 失敗。Mac 與通用 iPad Release 及兩端隔離成品隱私掃描通過。Gemini 五段 PASS，收到時測試檔已修改，僅保留該版本紀錄。Sol 五段 FAIL。此版本不得交 Muse。快速連換相同及不同解碼可能退回重算，警告後換檔的重試行為、啟用快取、真實模型及裝置仍需獨立評估。
- 已重現 Sol 指出的入列後換檔風險。以新測試連結 f342 除錯物件。阻塞 B 解碼，回 A 等候來源身分核對完成，原子替換同一路徑來源再放行 B。偵測數與像素兩項失敗，證據在任務樹 `.build/old-bind.xVGozC2C/run.log`。測試檔 SHA-256 為 `43a44bba9b633e82906ffafc889b3505b6bbefd6fedc0964f7a1efaaa7e5b3b5`。已交原作者修正，防止預覽發布前來源改變。

- green7 編譯時發現方法可見性問題，已改正。green8 版本 `49f9893ca2bae371ea17a4cc444ea7704f270117d623ae5a27abbf13ab512980` 在發布前以背景工作比對來源，檢查回來先丟棄過期結果。五檔 diff、scope PASS，55 通過、5 跳過、0 失敗，包含排隊後換檔。中斷後沿用此版已通過的項目。其餘結果見下節。

#### 2026-12-20　49f9893c 驗收補件

- 中斷後唯讀核對三個分支、主線、指派和 14 份協調文件。保留 B1-01 的 3,294 項通過及 B1-02 的 VERIFIED。無新裝置操作。B1-03 只執行 `swift test --skip-build --skip "$FILTER"` 的剩餘 3,248 項通過、25 項跳過。比對兩份測試紀錄，案例名稱交集為空。連同 green8 共 3,303 通過、30 跳過、0 失敗。跳過包含 16 項私人 RAW、3 項 Lightroom XMP、5 項真模型及 6 項選配效能測試。本次沒有以舊版測試數代替新版本。
- 同一測量程式與基準檔雜湊相符。三次回 A 耗時 128.729、128.627、130.402 ms，中位數由 262.873 降至 128.729 ms，縮短 51.0%。正常來源七幀取樣皆為 RGB 35 / 54 / 73，偵測從 7 次減到 4 次，回 A 都無淡入。B 每輪仍需一次。這是小型合成畫面及替代偵測器，不可推論 iPad 或所有編輯操作也快 51%。協調樹 `.build/LH-B1-03/switch-ogcsbtzk/revised/result.txt` 的 SHA-256 為 `6f27f9157484e9b5faf6da37e7a62a15f1059e7400fad911504478cefb253497`。
- Mac Release 和 iPad 通用未簽章 Release 編譯成功。Mac 以組裝後去除除錯符號的獨立副本掃描。兩個成品均通過隱私掃描。未簽裝、未驗發布。建置有本次五檔以外的警告。以下是任務樹 `.build/` 中的驗收依據，測試及編譯各命令退出碼均為 0。

| 檔案或執行檔 | SHA-256 |
| --- | --- |
| green8.log | `ff00ffde5a083d104d4f1fbdae5d3183943a2c4d359aa8778916845a62e13677` |
| other-tests8.log | `864852ec88108b6e04660c6b637669c917ac1d95b8f331cbf9d57908a6298640` |
| mac-release8.log | `aaf2aeabfe43d12b42e5dda72f29c49c41ebd0f01f4729f2cdb84790c058faaa` |
| ios-release8.log | `3648854fd53c95fbf4a838cb0b15abb15dd969a6076bc56152792d182b995afc` |
| release-check.qSPzmfv1/LumaHarbor.app/Contents/MacOS/LumaHarbor | `5fd443869ac0b0c11c6e53f0fa7aff765123840bdec159013d588cd1d4d407f2` |
| b1-ios/Build/Products/Release-iphoneos/LumaHarborPad.app/LumaHarborPad | `d7ea4ed5e67a191b0c03de70e4e6c116b7e9d35cc1c1e093ffe54f238e2ff7bb` |

- Gemini 與 GPT-6.2 Sol 已核對本版六段，限定差異 PASS。上版入列後換檔的阻斷已解。保留非阻斷觀察，恢復 A 遮罩後，在高品質畫面通過前的互動幀可能增加背景讀取檔案屬性的成本。測試產生少量暫存檔，未清除。
- 補足 Gemini 指出的快取缺口。在本機測試副本將記憶體快取設為 8 MiB，並指定全新磁碟快取，連結同一版本的 EditorCore。只執行 `testSourceSwapWhileBlockedBDecodeWaitsForAThenRedetects` 一案。阻塞 B、回 A、在排隊時換檔，放行 B 後的偵測次數與新像素正確，落盤兩份不同遮罩。此案單獨通過，不重複計入總數。只驗合成檔替換，未證明所有快取及檔案系統行為。紀錄 `.build/cached-swap.4U3t11sC/run.log` SHA-256 為 `b7af1e3e4850262d5066d459c601ed227c007e44da604426ad2b7331c59879e9`。

### D-041 當時停止點，已由 D-042 更新

- B1-01、B1-03 等待使用者轉交 Muse 的人工覆核。限定審查包位於各自工作樹。B1-01 沿用上次審查包，已送或已回覆的版本不重送。兩份包已核對與 dev-flow 的完整版本、分段及尾碼一致。
- B1-01 用 `.build/Muse-39480ca7f9aa/Muse-Review.md`，完整版本與兩段 END 見本頁 B1-01。
- B1-03 用 `.build/Muse-49f9893ca2ba/Muse-Review.md`，完整版本見 green8。六段 END 依序為 `ee02f4f925ef940f`、`a8e8cc651fc1fcd1`、`92bf7dc7374df7d3`、`585b499156e4ab15`、`be71e607ce4d2677`、`841f6ff2c8672bcf`。
- 每收到一份回覆即核對版本和全部尾碼，按原判定登錄。通過後逐項交 Claude Code 技術終驗。必修退回原作者，僅補受影響的測試及新版審查。沒有回覆不能結案，未授權安裝、簽章、讀取正式圖庫、提交、合併或推送。三項終驗完成再請使用者確認。

### 指令與資料界線

測試在各任務樹，以該樹的絕對路徑設定 HOME 及 CFFIXED_USER_HOME 至 `.build/isolated`，TMPDIR 至 `.build/qa-tmp/`。各樹以 dev-flow run 登錄 scope 和 diff。資料安全篩選為 `PhotoDocumentStoreListingTests|PhotoIndexMigrationTests|CurationDurabilityTests|LibraryLifecycleTests`，編輯篩選為 `EditorSessionSkyMaskTests|DETRSkyMaskTests|SkyMaskConfidenceTests|SkyMaskRenderTests|SnapshotWorkflowTests`。排除已跑群組後補完整套件，分開保留跳過項。環境未配置真模型、私人 RAW 或專用效能樣本。Mac 與 iPad 都只核對本機建置，不簽發或安裝。以下列出測試實際命令的參數，LOG 在各任務樹 `.build/`。

```sh
git diff --check
swift test -j 4 --filter "$FILTER"
swift test --skip-build --skip "$FILTER"
swift build -c release -j 4 --product LumaHarbor -Xswiftc -DLUMAHARBOR_APP_BUNDLE
xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Release -destination 'generic/platform=iOS' -derivedDataPath .build/b1-ios -disableAutomaticPackageResolution -jobs 4 CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO COMPILER_INDEX_STORE_ENABLE=NO DEBUG_INFORMATION_FORMAT=dwarf build
/usr/bin/strip -S "$LOCAL_ASSEMBLY/Contents/MacOS/LumaHarbor"
Scripts/verify-release-privacy.sh "$LOCAL_ASSEMBLY"
Scripts/verify-release-privacy.sh .build/b1-ios/Build/Products/Release-iphoneos/LumaHarborPad.app
```

紅燈出碼 1。上述已通過命令出碼 0。主線、備份、安裝版本與正式資料未改。不得把任何一次自動通過視為裝置、發布或下一階段放行。

## D-040　調查時的權限及分工

Codex 主持架構、優先順序和驗收條件。Claude Code 依任務摘要派工，主持開發與技術終驗。這次僅指派 Codex 在本機隔離重現、查證差異及界定回歸範圍。先保資料，再保畫面正確，最後評估節省多少工作。以下均為修正前證據。

| 任務 | 本輪結果 | 停止點 |
| --- | --- | --- |
| B1-01 | 重建會丟失無法寫入 XMP 的色標及主動清除紀錄 | 停止涉及真實資料的寫入或重建。先審保護方案，不做遷移 |
| B1-02 | 已列輸出差異，兩版仍為二元分類 | 只做比較。保留 D-021，不改模型、快取格式或畫質 |
| B1-03 | 找到警告後多啟動一次偵測及跨解碼快照漏套的差別 | 先審測試範圍，保住 A 和 B 兩張畫面再減少重算 |

[QA 13 限定結案](../testing/reports/2026-12-19-d038-isolated-validation.md)維持有效。B0-03、04、05 其餘欠項延後追蹤。手點超標未翻案，iPad 初修效能、實拍畫質與發布仍未過。VoiceOver 人工驗證及跨裝置 XMP 維持延後。不可重派已驗色標選單、手勢、匯出、初修操作或 QA 12 六輪計時。

## B1-01　把原地色標與可重建索引分開

**結果為 FAIL。** 用三份同內容、不同路徑的合成 DNG，提供獨立支援目錄、文件庫、HOME 和暫存區。沒有登錄圖庫，文件傳入空書籤。先製造損毀 XMP、唯讀檔案夾與正常對照，重建前還原測試目錄權限。重新建立服務和文件儲存物件，從同一路徑取得三個新文件 ID。只在本次全新測試目錄呼叫 `resetRebuildableLocalData()`。

| 每列一份合成檔 | 寫入前 | 設定後 | 新 ID 重開 | 重建後 |
| --- | --- | --- | --- | --- |
| 損毀 XMP，選綠 | 無 | 綠 | 綠 | 無，綠色遺失 |
| 原 XMP 紅，資料夾拒寫時清除 | 紅 | 無 | 無 | 紅，舊值重現 |
| 可寫 XMP，選藍作對照 | 無 | 藍 | 藍 | 藍 |

SQLite 的覆寫列由 2 筆降至 0，當中明示清除的 NULL 列由 1 降至 0。三份 RAW 均與起始樣本相同，損毀 XMP、原紅色 XMP 與成功寫藍後的 XMP 也逐位元組保持原樣。重開僅驗證同程序重建服務物件。搜尋產品 Swift 只找到重建 API 與實作，沒有找到一般 UI 呼叫。結果不能推及例行開圖、一般掃描或使用者資料。

- [PhotoLibraryService.swift](../../Sources/PhotoLibraryCore/Service/PhotoLibraryService.swift#L2497) 先取本機覆寫，再取 XMP。XMP 寫入失敗時只有索引保留本機值，成功才移除覆寫。
- [PhotoIndexStore.swift](../../Sources/PhotoLibraryCore/Index/PhotoIndexStore.swift#L696) 用標準化路徑、大小與邊緣摘要比對，不依賴會更換的文件 ID。無列、列值 NULL、列值為色標是三種狀態。
- [重建服務](../../Sources/PhotoLibraryCore/Service/PhotoLibraryService.swift#L1344) 只回填已登錄的來源。[清除範圍](../../Sources/PhotoLibraryCore/Access/ApplicationSupportLocations.swift#L93) 含整份索引及其 WAL。現有掃描保護未涵蓋等待 XMP 的非同步區間。交錯風險待測。

### 建議分兩步處理

1. **先防止遺失，不改格式。** 在服務層讓重建和原地寫入使用同一個互斥範圍。檢查必須涵蓋等待中、寫入中、已寫回但尚未核對的工作。只要存在覆寫列（含 NULL）、讀取失敗或工作未結束，先拒絕重建，保留連線、原索引與快取並說明原因。不可只檢查非空色標或是否持有 Task 參考。檢查和重建之間不可插入新寫入。這項保護只涵蓋受控重建，無法防止索引檔意外毀損。
2. **再評估獨立持久儲存，須另審。** 在本機不可重建的範圍保留覆寫及明示清除，維持原鍵與檔案身分檢查，不記錄私人路徑至報告。鎖住新寫入後，從舊 v8 一致性快照逐筆複製，在目標交易內保存版本與完成標記，核對鍵、值、NULL 及筆數才切換。重新執行不得蓋掉較新的已確認值。遇鎖定、空間不足、版本不明或中斷，保留原庫和待續狀態，拒絕重建。切換後 XMP 成功且核對才解除對應覆寫，版本過舊的完成事件不得移除新值。回退前先停止寫入，核對最新覆寫並回填相容儲存。核對失敗就保留兩份且禁止降版寫入。已完全遺失且無備份的值無法從原圖推回。

修正驗收應加上拒絕時原庫仍可用、無覆寫可正常重建、進行中寫入、中斷與重試、同檔新 ID、同名不同內容不串色、XMP 恢復可寫後只清已確認的覆寫。沿用既有重開與拒寫測試，只補重建及新交錯。未驗跨程序重啟、實體裝置、災難復原及真實資料遷移。

## B1-02　保留模型及畫質要求

| 層次 | 查到的行為 | 判定 |
| --- | --- | --- |
| 原始輸出 | [D-021](DECISIONS.md) 要求天空機率。[主線 DETR](../../Sources/RawProcessingCore/Vision/DETRSkyModel.swift#L278) 及 QA 13 都把類別 187 轉成 1，其餘轉成 0，標記為 `.classIDs` | 有 `.probabilities` 介面但此模型路徑未產生逐像素機率，差距保留 |
| 可信度及成本 | [連通區檢查](../../Sources/RawProcessingCore/Vision/SkyMaskConfidence.swift) 在主區塊占比低於 95%，或整圖天空低於 5% 且多區塊時，以加黑邊輸入再推論。對齊後 IoU 低於 0.90 回空 | 一般一次、可疑兩次。兩次一致度無法提供逐像素機率，實際額外延遲未另測 |
| 邊緣與輸出 | [W3-2](../testing/reports/2026-12-14-w3-2-ai-sky-b.md) 已驗合成邊緣細化與分區。S1 跨平台粗遮罩差 163 像素，Mac 重播預覽差 6,433、匯出差 6,419 像素，最大頻道差 23 | 邊緣平滑不能證明機率輸出。未證明差異成因。保留現行模型及原畫質 |
| 實拍與候選 | 樹枝、電線、霧、逆光、倒影、全景、藍牆、過曝窗戶、真實 ProRAW | 九類實拍與機率候選對照均為 NOT RUN。無核准實拍集或候選，不下載、不取私人照片 |

後續只有取得獨立授權才比較同解碼、同幾何的兩種原始輸出與細化結果，量測邊緣誤選、漏選、誤判無天空、預覽與匯出一致性、額外時間與記憶體。D-030 的就緒後 500 ms、主執行緒 100 ms、提示 300 ms、iPad 15 秒及 Mac 8 秒首次準備等限制照舊。

## B1-03　切換快照時同時保護畫面與效能

在 Mac 執行實際 EditorSession、預覽排程與 Core Image 渲染。假解碼器產出固定 192 × 128 色塊，假天空來源回全白遮罩，天空曝光 −1 EV。關閉磁碟及記憶體遮罩快取，隔離預設資料路徑。每一步等待高品質幀穩定。計數代表來源呼叫，並非實機 Core ML 次數或耗時。A 與 B 都有天空，B 只換一個合成相機描述檔名稱，解碼器輸出不變。

| 情境 | 主線同源建置 | QA 13 候選 | 結論 |
| --- | --- | --- | --- |
| 解碼器已進入但尚未回傳時模擬警告 | 警告前 0，放行晚幀後 1，顯示 detected，重播淡入 | 0 → 0，detectionFailed，無背景重啟 | 主線多啟動一次。候選可供設計參考 |
| 推論中警告 | W3-2 已驗取消及滑桿不重啟 | 既有測試通過，手動重試仍可用 | 沿用。這次未另計呼叫或實測硬體壓力 |
| 閒置時警告 | W3-2 已驗之後可新增天空 | 既有測試通過 | 沿用。勿全面封鎖 |
| A → B → A 來源累計次數 | 1 → 2 → 3，每次皆重播淡入 | 1 → 1 → 1，只有首次淡入 | 主線回 A 多算。候選仍有畫面問題 |
| 三張穩定預覽 | 均含遮罩，RGB 都為 35 / 54 / 73 | A 含遮罩，B 缺遮罩且變成 51 / 77 / 102，回 A 又正常 | B 的已提交狀態仍為 detected，不能拿它判定 B 已套用 |

根據[主線控制流程](../../Sources/EditorCore/EditorSession+SkyMask.swift#L55)，解碼選項變更會清掉已提交的遮罩。QA 13 的暫時預覽分支避免清除 A，但解碼選項不同時直接返回，未給 B 遮罩。上述為隔離重現，未證明這就是 iPad 手點停頓的主因，也不代表正式 App 已發生同樣的漏套。

### 先補兩個回歸，再做最小修改

1. 已存天空在解碼中收到警告。用可控制的解碼器確認進入點，釋放晚幀後不得發動偵測、提交過期遮罩或重播淡入。合法重試一次，維持同一圖層。另保護閒置、內嵌、已快取、真正無天空、缺模型與匯出等待者。
2. 兩張快照均有天空、解碼不同。先取得獨立的正確 B 參考畫面。A 的狀態、結果和強度保留，B 使用自己的解碼鍵及暫存結果，不跨鍵借用。只能用正確的 B 呈現完成狀態，避免畫面靜默少套圖層。不同鍵有必要時可各算一次，切回 A 不重算、不淡入。拒絕 B 晚到幀、取消及快取過期後的舊版本。另驗同鍵無重算和真正提交新解碼時的必要偵測。測試須比對畫面、輸入鍵、呼叫數、圖層與匯出，不能只比對次數。

保留 QA 13 已有的警告前後、暫時懸停、無天空快照及手動重試證據。只在修正涉及對應邊界時重跑受影響的自動測試。禁止將 QA 13 整包套到主線或以降低預覽品質達標。

## 本機證據與接續

- 協調樹 `codex/lh-opt-b-15` 與 origin/main 均為 `c8caa3d56e473494c67c27fac07c4c66a565eb97`。原版二進位取自 `lh-opt-b-0` 的 `cb2b9182e4b45d70e144608ffa48c2f063dcd6bb`。兩版 `git diff cb2b918 HEAD -- Sources Package.swift` 無差異。候選採 `lh-b15-qa13` 的既存物件檔，對照備份程式 `42057b70938267f3cce3b426577ee2b01efd57ee`。五個相依模組的 186 份 Swift 原始檔與備份相符。PhotoLibraryCore 與主線無程式差異。本輪未重新編譯整個 App。
- B1-01 在 `.build/LH-B1-01/probe-38nyl_bx/`。probe.swift 與 metrics.txt 的 SHA-256 分別為 `80bca011775f635e8000f4e819f967edf5665770e250bf0f23fc238ad15319dd`、`8231893e8477c699ea5d46b6560ce1c01afba1f9305de4322e151bd0fa38b3d8`。只用 SHA-256 為 `21e76cc819a6b9fb0fe4f895f20f29b95ebd38ec9dbd8fd88968100bad2b9ef8` 的合成檔副本。PhotoLibraryCore.o 為 `d9b57e9d432ac04cd1444798b6dd34991f6f5f5db1979571015fdd5b1dd095ec`。
- B1-03 在 `.build/LH-B1-03/probe-v4_bqmbm/`。probe.swift、base.txt、qa13.txt 的 SHA-256 依序為 `50a870e664373e76be8e0dcefb510038489bb19924e35ad0908e2c00f2744996`、`3f0a84d8b5eb6dfe1ff560f13a18093ddc480160d0dbb4381de21e2866a962f9`、`c71b343850383a5ad2a46943420c70521a65186d7e60b0cd9c0fd93627a21a2d`。原版和候選 EditorCore.o 依序為 `091da3afcde35ec8ff069c9516e7574b60c209de84ec34c72b8d3869b331946a`、`e51e5cfc7d5ba433d12b5d4c53b042c677f92e624b4cf54d9b834071a999495d`。沿用 QA 13 的 pub-regression-1.log 第 138–158 行，SHA-256 為 `14eb7cd739f84508db6cbcff0c18aeb29c1396922a3e0bcb405dcb0f83028176`。
- 執行紀錄以 P 代表各探針目錄、B 代表對應既存建置的 `.build/debug`、V 為 base 或 qa13。每次執行使用全新子目錄、獨立 HOME、CFFIXED_USER_HOME 和 TMPDIR。B1-01 先放入 synthetic.dng。B1-03 各輸出目錄先連結該版 RawProcessingCore 與 Localization 資源包。下列為參數紀錄，請勿直接在原證據目錄重跑。

```sh
xcrun swiftc -parse-as-library -target arm64-apple-macos26.0 -I "$B" "$P/probe.swift" "$B/PhotoLibraryCore.o" "$B/RawProcessingCore.o" "$B/PresetCore.o" "$B/Localization.o" -lsqlite3 -o "$P/probe"
./probe
xcrun swiftc -package-name LumaHarbor -parse-as-library -target arm64-apple-macos26.0 -I "$B" "$P/probe.swift" "$B/EditorCore.o" "$B/PhotoLibraryCore.o" "$B/RawProcessingCore.o" "$B/PresetCore.o" "$B/Localization.o" -lsqlite3 -o "$P/${V}out/$V"
./"$V"
```

以上三次建置與探針執行均為 0。前置工具第一次缺 PresetCore 連結，另一次缺資源包，修正測試環境後取得以上紀錄。0 只表示收集完成。無新增專案測試，無實機或完整回歸，沒有技術放行。

**D-040 當時的接續點，已由 D-041 更新**　先核對本輪獨立工作樹及外送審查授權。未核准的部分維持唯讀。上批授權不沿用。Claude 配置互不重疊的精確檔案範圍，優先 B1-01 保護，再處理 B1-03，B1-02 僅報告。必要交叉審查、Sol 及高風險 Muse 人工審查分開留證，Claude 終驗後交使用者。尚未改產品、移轉資料、對外傳送本批程式或測試數字、安裝、提交、推送、合併或使用正式圖庫。
