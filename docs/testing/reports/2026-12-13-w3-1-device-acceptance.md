# W3-1 挑片與 W2-2 RAW 冷開實機驗收

2026-12-13。工作分支 `codex/w3-1-device-acceptance`，基底 `75d4f69bd5b2e81be9a4540270a946c3b6148ca9`。與安裝來源 `b548e18` 之間只有協作文件差異。Mac 與 M1 iPad Pro 均從已安裝 App 讀回 0.3.0（build 6）。iPad App 啟動成功。裝置列出的產品描述檔與本機 Release 產物相符，有效至 2026-12-18 14:04（臺北時間），沿用現有安裝。

Mac 使用已安裝 Release App 的隔離副本及獨立圖庫。去除簽章後，副本的可執行檔與安裝版逐位元一致。實機操作使用可寫入的 QA 複本。報告收錄各項結果，原始追蹤與畫面留在本機。相對證據連結以本次工作樹為基準。

## W3-1 挑片

| 驗收項目 | 結果 |
| --- | --- |
| Mac 格線與編輯器數字快捷鍵 | ABC 輸入來源 `PASS`，注音輸入來源 `FAIL`。以實體鍵碼測試。格線全選三張，逐鍵核對 0–5 星與 6–9 紅／黃／綠／藍均套用三張。編輯器逐鍵核對同一組對應，並以隔離圖庫 SQLite 讀回。在三張照片維持選取時，用 ABC 按 3，讀回三張均為 3 星。切到注音按 5，三張仍為 3 星。切回 ABC 按同一鍵，三張都改為 5 星。測後恢復原本的注音輸入來源。 [格線](../../../../evidence/mac-grid-keys.png) · [編輯器](../../../../evidence/mac-editor-keys.png) |
| Mac 文字欄位 | `PASS`。在檔名搜尋、資訊面板關鍵字、色溫（K）、JPEG 匯出單張的最大寬、最大高及 DPI 各輸入 `0123456789`。在欄位仍有焦點時透過 AX 讀回完整數字。測試後核對星等與色標未被改寫。[搜尋](../../../../evidence/mac-search-input.png) · [關鍵字](../../../../evidence/mac-keyword-input.png) · [色溫](../../../../evidence/mac-kelvin-input.png) · [匯出](../../../../evidence/mac-export-input.png) |
| Mac 色標選單、標記與篩選 | `PASS`。照片選單可選紫色，格線可讀到有色標的 AX 標記。過濾選單的「色標」緊接「評分」，選紅後只顯示一張紅標照片。「無色標」項目在選單中可見。只有綠色標的格項，色點的 AX 名稱為「綠」，但 AXHelp 讀到 RAW 檔名。視覺浮動提示未擷取到，列為 `BLOCKED`。[色點與提示讀回](../../../../evidence/mac-tooltip-accessibility.txt)[篩選選單](../../../../evidence/mac-filter-raw.png) · [紅色結果](../../../../evidence/mac-filter-red.png) |
| Mac 比較兩張照片 | `PASS`。兩張 Sony RAW 同時載入，兩側各有對焦框。縮放至 225% 後拖左側，兩側的對焦框與影像內容一同位移。用一側評分選單改為 3 星，另一側保留 5 星。用另一側色標選單改為紅，第一側維持藍。另一次在右側改為 4 星，左側維持 5 星。接著只在左側改為綠，右側原有綠標維持不變。[補充逐側狀態](../../../../evidence/mac-compare-remaining.png)[對焦點](../../../../evidence/mac-compare-focus.png) · [縮放](../../../../evidence/mac-compare-zoom.png) · [平移](../../../../evidence/mac-compare-pan.png) · [逐側狀態](../../../../evidence/mac-compare-per-side.png) |
| Mac XMP sidecar | `PASS`。以照片選單把藍改成紫，`xmp:Label` 由 `Blue` 變成 `Purple`。比對展開命名空間後的 XML 樹，評分、關鍵字、版權、曝光與 ProcessVersion 均相同。[前後差異](../../../../evidence/xmp-label.diff) |
| Lightroom Classic 雙向互通 | `PASS`。建立隔離編目，匯入三張 QA RAW。繁中 Lightroom 預設標籤集使用中文名稱，讀到英文 `Purple` 時顯示白色標記。將測試編目的五個標籤名稱改為英文後，同一張顯示紫色。在 Lightroom 改成 `Green` 並儲存中繼資料，XMP 讀到 `Green`，LumaHarbor 重掃後也讀到 `Green`。測後復原 Lightroom 預設標籤集。其餘顏色與自訂色標的逐色往返為 `NOT RUN`。[Lightroom 讀入紫色](../../../../evidence/lightroom-read-purple.png) · [改成綠色](../../../../evidence/lightroom-write-green.png) |
| iPad 照片動作與編輯器 | `PASS`。格線長按設定紫色，AX 讀到紫色。由同一長按選單清除後開圖，工具列設綠，再由工具列清除。[格線紫色](../../../../evidence/ipad-context-purple.png) · [編輯器綠色](../../../../evidence/ipad-editor-green.png) · [清除](../../../../evidence/ipad-editor-removed.png) |
| iPad 跨 300 張批次選取 | `PASS`。透過 Files 授權隔離來源，裝置索引讀到 305 張合成 DNG 及 305 個不同指紋。先全選第一頁 100 張，再向下捲動載入後續頁，重新全選累計 305 張。在底部套用綠色標後往回捲，AX 仍讀到 305 張選取。起迄畫面的可見照片均讀到綠標，裝置索引核對 305 張全為 `Green`，來源也出現 305 份 XMP。[選取](../../../../evidence/ipad-expanded-selection.png) · [回捲](../../../../evidence/ipad-batch-back.png) · [選取讀回](../../../../evidence/ipad-selection-count.txt) · [索引與檔案計數](../../../../evidence/ipad-batch-index.json) |
| iPad 比較手勢 | 雙指捏合與獨立拖曳 `PASS`，分別操作時由 100% 放大至 458%，拖曳後維持 458%。**只放一指並續拖 `FAIL`。** 比較兩張 Sony ARW，雙指張開並停住。XCUITest 在雙指仍按住時讀到 260%。放開一指後只移動另一指，最後讀到 166%。兩指一起放開的控制組維持 260%。[單指續拖後](../../../../evidence/ipad-lift-one-touch.png) · [同一手勢前後讀回](../../../../evidence/ipad-pinch-zoom.txt) |
| iPad 直拍 App 複本對焦點 | `PASS`。比較直拍與橫拍 Sony App 複本。直拍畫面轉正，對焦框在畫面中央略右。XCUITest 在兩側各讀到一個對焦點疊加層。[疊加層](../../../../evidence/ipad-both-focus.png) |
| iPad 原位文件的 sidecar 寫入失敗 | `BLOCKED`。從 Files 授權單張 QA DNG，選「原地編輯」，來源資料夾未授權。開圖後顯示「無法從 XMP 檔案讀取色標。」色標選單未開啟，未出現 XMP 檔，寫入失敗分支無法執行。讀取路徑的錯誤提示有實機證據。[錯誤提示](../../../../evidence/ipad-in-place-alert.png) |
| iPad VoiceOver 色標名稱 | 無障礙名稱 `PASS`。格線讀到「紫」，編輯器讀到「綠」。VoiceOver 實際語音 `BLOCKED`，本輪未取得 iPad 音訊。 |

## W2-2 RAW 首幀

**冷開解碼次數 `FAIL`。** Mac、iPad 各五次程序冷開，每次完整開圖都記到 **3 個 `RAW Decode` 區間**。首幀發布前已開始 2 或 3 次解碼。兩個互動品質區間的長邊規格相同，各平台另有一個高品質區間。先前 W2-2 報告的合成樣本預期同鍵互動解碼一次、高品質獨立鍵一次。這次用實拍 RAW 重現三個區間，追蹤沒有快取鍵資料，無法證明兩個互動請求使用相同鍵。兩端暖開各五次均讀到 3 次命中與 0 個解碼區間。[W2-2 合成樣本基準](2026-12-12-w2-2-raw-cold-open.md) · [本輪逐次計數](../../../../evidence/open-samples.json)

| 平台與模式 | n | W1-6 p50／p95／最大（ms） | 本輪 p50／p95／最大（ms） | 本輪每次完整開圖的解碼／命中／未命中／加入在途 |
| --- | ---: | ---: | ---: | ---: |
| Mac 程序冷開 | 5 | 404.259／472.427／472.427 | 366.920／442.677／442.677 | 3／0／3／0 |
| Mac 暖開 | 5 | 63.000／64.736／64.736 | 58.703／60.252／60.252 | 0／3／0／0 |
| iPad 程序冷開 | 5 | 605.869／656.323／656.323 | 604.740／732.444／732.444 | 3／0／3／0 |
| iPad 暖開 | 5 | 106.290／107.309／107.309 | 116.215／119.262／119.262 | 0／3／0／0 |

延遲量測 `PASS`，四組各取得五次有效開圖。使用 W1-6 同一張 Sony ARW 與同一張 iPad App 複本。每次從首個成功發布幀對應的 `Submit to Render Done` 開始，到 `Render Done to Display` 的 `displayed` 結束。每次開圖均有兩次成功發布。冷開每輪重啟 App，保留 OS 檔案快取與圖庫索引。暖開在最後一次冷開的同一程序，關閉編輯器後重開相同照片。p50、p95 用最近名次法，n = 5 時 p95 等於最大。Mac 冷開 p95 比 W1-6 少 29.750 ms，iPad 多 76.121 ms。[W1-6 方法及基準](2026-12-12-w1-6-device-measurement.md)

### iPad 快速切換 10 張 RAW

`BLOCKED`。從已開啟的 RAW 經縮圖列換圖。runner 確認 5 次切到不同的 Sony ARW，包含起始照片共 6 張。嘗試左右捲動後，runner 找不到下一張可點的未測 App 複本。五次點擊的間隔 p50 為 4.751 秒，最長 6.126 秒，未達連續快速切換的操作條件。部分追蹤取得 31 筆 physical footprint 取樣，最高 412.954 MiB。共 15 個解碼區間，開始和結束均配對。最後一次點擊時無先前已開始的解碼跨越該時點。最後一張觸發的 3 個區間於點擊後 2.147 秒內結束。此觀測只涵蓋這批較慢的操作，十張快速切換的峰值和殘留解碼仍待確認。[部分追蹤統計](../../../../evidence/ipad-partial-flip.json)

## 命令與證據

命令中的變數代表本機裝置、工作樹、測試工具或暫存位置。出碼 65 是 Xcode 測試框架回報的失敗狀態，介面項目以各自的觀測結果判定。

| 操作 | 實際命令 | 出碼 |
| --- | --- | --- |
| 基準 | `git fetch origin main`、`git rev-parse origin/main FETCH_HEAD`、`git diff --name-only b548e18..origin/main` | 0／0／0。初次沙箱內 fetch 因 DNS 失敗出碼 128。 |
| 工作樹 | `git worktree add -b codex/w3-1-device-acceptance "$WORKTREE" origin/main`、`git worktree add "$WORKTREE" codex/w3-1-device-acceptance` | 128／0。首次已建分支，建立連結時沙箱拒絕寫入。 |
| Mac 安裝版與隔離副本 | `/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$MAC_APP/Contents/Info.plist"`、`/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$MAC_APP/Contents/Info.plist"`、`codesign --verify --deep --strict "$MAC_APP"`、`codesign --remove-signature "$BIN_COPY"`（兩份）、`cmp -s "$BIN_ORIGINAL" "$BIN_ISOLATED"` | 皆 0 |
| iPad 版本、啟動、描述檔 | `xcrun devicectl device info apps --device "$IPAD" --bundle-id org.lumaharbor.LumaHarborPad --timeout 15 --json-output "$APP_JSON"`、`xcrun devicectl device process launch --device "$IPAD" --timeout 10 --json-output "$LAUNCH_JSON" org.lumaharbor.LumaHarborPad`、`xcrun devicectl device profile list --device "$IPAD" --type provisioning --timeout 12 --json-output "$PROFILE_JSON"`、`security cms -D -i "$RELEASE_PROFILE"` | 皆 0 |
| Mac 快捷鍵與資料庫 | `xcrun swiftc -O "$TOOLS/mac.swift" -o "$TOOLS/mac"`、`xcrun swift "$TOOLS/input-source.swift" com.apple.keylayout.ABC`、`zsh "$TOOLS/mac-keys.zsh"` | ABC 的工具與有效批次皆 0。第一次注音數字鍵批次出碼 1，切換輸入來源的對照重現出碼 0，讀回值呈現上述不符。 |
| Mac 文字、選單、對照 | `"$TOOLS/mac" "$PID" digits 0123456789`、`"$TOOLS/mac" "$PID" focus`、`"$TOOLS/mac" "$PID" press 紫 AXMenuItem`、`"$TOOLS/mac" "$PID" pan 744 570 817 617`、`cmp "$CURATION_BEFORE" "$CURATION_AFTER"` | 列出各有效取證命令，皆 0。 |
| Lightroom Classic | `open -a "$LIGHTROOM_APP"`、`"$TOOLS/mac" "$LIGHTROOM_PID" press 從檔案讀取中繼資料 AXMenuItem`、`"$TOOLS/mac" "$LIGHTROOM_PID" menuLeaf 設定顏色標籤 Green`、`"$TOOLS/mac" "$LIGHTROOM_PID" press 將中繼資料儲存至檔案 AXMenuItem`、`"$TOOLS/mac" "$LIGHTROOM_PID" press 繼續 AXButton` | 皆 0，重掃後索引讀到 `Green`。 |
| Mac 計時 | `zsh "$TOOLS/mac-measure.zsh"`，內含 `xcrun xctrace record --template Logging --all-processes --time-limit 52s --output opens.trace --no-prompt` | 0／0 |
| iPad 計時 | `zsh "$TOOLS/ipad-measure.zsh"`，內含 `xcrun xctrace record --template Logging --device "$IPAD_HW" --all-processes --time-limit 110s --output opens.trace --no-prompt` | 0／0 |
| iPad XCUITest | `TEST_RUNNER_STEPS="$STEPS" xcodebuild test -project LayoutQA.xcodeproj -scheme LayoutQA -destination "id=$IPAD_HW" -derivedDataPath dd -resultBundlePath "$RUN.xcresult" DEVELOPMENT_TEAM="$TEAM"` | `opens`、`color-clear`、`editor-color`、`compare`、`batchcount`、`batchgreen`、`inplacealert`、`finalpinch` 出碼 0。`heldpinch` 出碼 65，因倍率由 260% 變為 166% 的產品驗收斷言失敗。`color-actions` 出碼 65，設定紫色並讀回後，第二輪選單由「色標」改以「紫」定位才可繼續。精確手勢控制組、快速換圖驗證及部分 Files 定位嘗試出碼 65。 |
| iPad 批次索引讀回 | `zsh "$TOOLS/ipad-index.zsh"`，以 `xcrun devicectl device copy from` 複製圖庫 SQLite 及 WAL 後，只讀查詢。 | 最終快照 0，讀回 305／305／305／305（總數／不同指紋／就緒／綠標）。 |
| iPad 合成樣本傳輸 | `xcrun devicectl device copy to --device "$IPAD" --domain-type appDataContainer --domain-identifier org.lumaharbor.LumaHarborPad --source "$DNG_FOLDER" --destination "$DESTINATION" --timeout 45 --json-output "$TRANSFER_JSON"`、`xcrun devicectl device info files --device "$IPAD" --domain-type appDataContainer --domain-identifier org.lumaharbor.LumaHarborPad --subdirectory "$DESTINATION" --timeout 15 --json-output "$FILES_JSON"` | 0／0 |
| iPad 部分換圖追蹤 | `xcrun xctrace record --template Logging --instrument 'Activity Monitor' --device "$IPAD_HW" --all-processes --time-limit 90s --output flipfinal.trace --no-prompt`、`python3 "$TOOLS/flip-stats.py"` | 追蹤正常儲存，統計出碼 0。runner 完成五次換圖後因找不到下一張出碼 65。首次匯出未完成的追蹤出碼 10，儲存完畢後重試出碼 0。 |
| 匯出與統計 | `xcrun xctrace export --input "$TRACE" --xpath '/trace-toc/run/data/table[@schema="os-signpost"]' --output "$XML"`、`xcrun xctrace export --input "$TRACE" --xpath '/trace-toc/run/data/table[@schema="activity-monitor-process-live"]' --output "$MEMORY_XML"`、`python3 "$TOOLS/measure.py"`、`xcrun xcresulttool export attachments --path "$RUN.xcresult" --output-path "$ATTACHMENTS"` | 有效匯出與統計皆 0。 |

`PASS` 表示觀測符合驗收條件，`FAIL` 表示有效觀測違反條件。`NOT RUN` 表示場景未執行，`BLOCKED` 表示嘗試後受外部條件阻礙，`SKIPPED` 保留給框架明確略過的測試，本輪未使用。
