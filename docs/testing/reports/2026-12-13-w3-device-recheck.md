# PR #96 之後的 W3 實機複驗

2026-12-13。複驗分支為 `codex/w3-device-recheck`，從當時最新的 `origin/main` 建立，產品提交為 `a54299be9bc36e6c83d6614abdebf925b2f1b83d`。[PR #96](https://github.com/unizalin/LumaHarbor/pull/96) · [前輪實機驗收](2026-12-13-w3-1-device-acceptance.md) · [修正內容](2026-12-13-w3-device-fixes.md)

Mac 與實體 M1 iPad Pro 安裝的 App 均讀回 0.3.0（build 6）。Mac 簽章驗證通過，安裝包與 `a54299b` 的留存 Release 產物逐檔一致。iPad 啟動成功，版本讀回與同一提交的部署紀錄相符。iPad 回報的版本資料沒有提交 SHA，建置來源依部署紀錄判定。兩端沿用原安裝。Mac 操作用安裝版的隔離副本，去簽後可執行檔逐位元一致，操作只寫入隔離圖庫和 QA 複本。

相對證據連結指向工作樹外的本機資料，Git 只收本報告。

## A1. RAW 冷開與原圖比較

**兩端冷開解碼次數 `PASS`。** 各五次程序冷開，每次首幀發布前開始 1 個 `RAW Decode` 區間，完整開圖合計 2 個。每端五次暖開各為 0 個。所有納入樣本皆發布兩幀，冷開第二次解碼的品質標記為 `highQuality`。高品質幀在首幀後，Mac 約 331–351 ms、iPad 約 847–935 ms 發布。[Mac 逐次資料](../../../../evidence/mac-open-samples.json) · [iPad 逐次資料](../../../../evidence/ipad-open-samples.json)

| 平台與模式 | 有效樣本 | W1-6 p50／p95／最大（ms） | 前輪 p50／p95／最大（ms） | 本輪 p50／p95／最大（ms） |
| --- | ---: | ---: | ---: | ---: |
| Mac 程序冷開 | 5 | 404.259／472.427／472.427 | 366.920／442.677／442.677 | 283.350／334.132／334.132 |
| Mac 暖開 | 5 | 63.000／64.736／64.736 | 58.703／60.252／60.252 | 60.611／62.648／62.648 |
| iPad 程序冷開 | 5 | 605.869／656.323／656.323 | 604.740／732.444／732.444 | 389.680／454.418／454.418 |
| iPad 暖開 | 5 | 106.290／107.309／107.309 | 116.215／119.262／119.262 | 108.574／109.634／109.634 |

兩端使用前輪的同一張 Sony RAW，從圖庫格線開啟。iPad 以檔名搜尋定位前輪 App 複本，搜尋發生在計時事件之前。延遲以成功首幀的 `Submit to Render Done` 開始到 `Render Done to Display` 標為 `displayed` 的結束為準。p50 和 p95 採最近名次法。冷開每次重啟程序，保留 OS 檔案快取及圖庫索引。Mac 初次追蹤有兩次在首幀前就關閉編輯器，第二批延長停留後取得完整樣本。iPad 第一批的兩次冷開缺少產品 signpost，暖開五次完整，冷開以第二批補足五次。[W1-6 基準](2026-12-12-w1-6-device-measurement.md#raw-開啟與解碼)

- **Mac 原圖 `PASS`。** 在同一張 QA RAW 將曝光從 0 調到 +3.3，再用「顯示原圖」回到原始畫面。中心 200×200 像素的 RGB 與未調整參考畫面逐位元相同，編輯畫面相同區域的平均通道差為 83.316（8 位元）。新程序首次按選單到讀到原圖標籤為 79.410 ms，期間沒有新的 RAW 解碼開始。並排比較顯示兩欄，左側原圖和右側編輯畫面有可見曝光差異。[延遲](../../../../evidence/mac-original-latency.txt) · [原圖](../../../../evidence/mac-original.png) · [並排比較](../../../../evidence/mac-side-by-side.png)
- **iPad 原圖 `PASS`（目視）。** QA Sony RAW 原本已有裁切。本輪將曝光從 0 調到 +2.9，「按住查看原圖」顯示完整構圖與未調亮的內容，並排比較左側也顯示完整構圖，右側保留原有裁切及曝光調整。第一次操作到截到原圖為 1,973 ms，包含 XCUITest 點擊等待和畫面擷取。並排比較的「原圖」文字無障礙查詢逾時，補拍畫面確認兩欄均已顯示。測後曝光復原為 0。[原圖](../../../../evidence/ipad-original.png) · [編輯畫面](../../../../evidence/ipad-edited.png) · [並排比較](../../../../evidence/ipad-panes.png) · [復原曝光](../../../../evidence/ipad-restored.png)

## A2. Mac 注音數字鍵

- **格線 `PASS`。** 注音輸入來源下選取三張 QA 照片。數字列 0–5 各次都套用到三張，6–9 各次分別把三張設為紅、黃、綠、藍。每次按鍵後唯讀查詢 SQLite。[逐鍵讀回](../../../../evidence/mac-key-scope.txt)
- **編輯器三張套用 `FAIL`。** 格線選取三張後點「編輯已選取項目」，再按同一組鍵。只有目前照片改變。從三張皆為 5 星與藍標起測，0–4 及紅、黃、綠的各次讀回均只有一張符合。按 5 或藍鍵後三張數值相同，另外兩張原先即為該值。[逐鍵讀回](../../../../evidence/mac-key-scope.txt)
- **欄位數字輸入 `PASS`。** 搜尋、關鍵字、Kelvin、匯出最大寬、最大高與 DPI 皆以 ABC 與注音驗證。ABC 數字列讀回 `0123456789`。注音數字鍵盤在不同欄位讀回半形或全形的十個數字。部分欄位在取得焦點時已保有上輪草稿，讀回可辨認新增數字。各輪前後 SQLite 的評分與色標相同。[關鍵字](../../../../evidence/mac-keywords-input.txt) · [Kelvin](../../../../evidence/mac-kelvin-input.txt) · [匯出](../../../../evidence/mac-export-input.txt)
- **注音組字。** 搜尋、關鍵字、Kelvin 與匯出最大寬實際讀到「ㄅㄚ」接「把」，`PASS`。匯出最大高與 DPI 將同一組數字列按鍵保留為 `18` 接 `183`，SQLite 無改動。數值欄也有獨立的 ABC／注音數字讀回。[搜尋組字](../../../../evidence/mac-zhuyin-composition.txt) · [其他欄位](../../../../evidence/mac-zhuyin-fields.txt) · [Kelvin 組字](../../../../evidence/mac-kelvin-composition.txt)
- **格線按住數字鍵 `PASS`。** 選三張，等評分歸零後送出 1 個按下、14 個帶 autorepeat 的重複按下與 1 個放開。隔離 SQLite 的暫時更新觸發器記到 3 筆評分寫入，3 張各寫一次 4 星。[寫入計數](../../../../evidence/mac-key-repeat.txt)

## A3. iPad 雙照比較觸點變化

以兩張 Sony RAW App 複本開啟「比較照片」。手勢在實體 iPad 由 XCUITest runner 注入，縮放倍率由無障礙介面讀取。[逐段倍率](../../../../evidence/ipad-compare-zoom.txt)

| 手勢 | 結果 | 實機讀回 |
| --- | --- | --- |
| 雙指放大、停住，抬一指續拖 | `FAIL` | 雙指仍按住時 245%，單指繼續拖曳後 242%。前輪為 260%→166%。 |
| 2→3→2 | `FAIL` | 加入第三指前 245%，三指時 176%，回到雙指時 100%，手勢結束為 286%。[結束畫面](../../../../evidence/ipad-compare-add-third.png) |
| 三指開始後抬一指 | `FAIL` | 從 286% 開始，三指按住時仍為 286%。剩兩指時 366%，結束為 500%。[結束畫面](../../../../evidence/ipad-compare-start-three.png) |

## B. 前輪待驗項目

- **iPad 快速切換 `PASS`（張數）／`FAIL`（連續速度目標）。** 使用前輪圖庫內的不同合成 DNG，先計算完整可見的縮圖座標，再分三組送出 12 次點擊，組內不重新搜尋目標。追蹤在 11 次點擊後各配對到一次互動解碼與一次高品質解碼。11 個點擊間隔 p50 為 785.118 ms，p95／最大 8,713.258 ms。兩次跨組捲動與重新取得可見座標超過 1 秒。33 筆 physical footprint 取樣最高為 86.360 MiB。最後一個解碼在最後一次點擊後 490.141 ms 結束。後續保留五秒追蹤，所有解碼區間均配對，沒有後續解碼啟動。[逐次追蹤統計](../../../../evidence/ipad-rapid-final.json) · [最終畫面](../../../../evidence/ipad-rapid-final.png)
- **iPad 原地編輯 XMP `BLOCKED`。** 從 Files 選取前輪的單張合成 DNG，點「原地編輯」。App 顯示「無法從 XMP 檔案讀取色標。」關閉提示後，色標控制可讀到但停用，無法送出寫入。來源旁沒有新 XMP。另從已授權的 QA 資料夾進行檔案搜尋，選擇器未取得可選的 DNG，未能觸發寫入失敗分支。[繁中提示](../../../../evidence/ipad-in-place-alert.png)
- **Mac 純色標縮圖提示 `FAIL`（AXHelp），視覺浮動提示 `BLOCKED`。** SQLite 證實測試照片為 0 星、無旗標、綠色標。在縮圖綠點位置，AX 名稱為「綠」，`AXHelp` 該層讀到 RAW 檔名。停留三個時間點均未擷取到視覺浮動提示，未能確認提示內是否另顯示顏色。[AXHelp](../../../../evidence/mac-tooltip-ax.txt) · [懸停畫面](../../../../evidence/mac-tooltip-hover-3.png)
- **無障礙色標名稱 `PASS`。** Mac 綠色點與 iPad QA 縮圖皆可讀到「綠」。VoiceOver 實際語音是本輪明確排除的情境，列 `NOT RUN`。

## 執行命令與出碼

`$WORKTREE`、`$IPAD`、`$TEAM`、`$TOOLS`、`$TRACE` 和其他大寫變數代表環境中的對應值。證據中的私人路徑、RAW 檔名、裝置識別碼與簽章細節均遮蔽。

| 項目 | 命令與出碼 |
| --- | --- |
| 遠端和工作樹 | `git fetch origin main`，沙箱首次 DNS 失敗為 128，重試為 0。 `git rev-parse origin/main FETCH_HEAD`、`git merge-base --is-ancestor a54299b origin/main`、`git worktree add -b codex/w3-device-recheck "$WORKTREE" origin/main` 均為 0。 |
| Mac 安裝核對 | `/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$MAC_APP/Contents/Info.plist"` 和 `-c 'Print CFBundleVersion'`、`codesign --verify --deep --strict "$MAC_APP"`、`diff -qr "$MAC_APP" "$RELEASE_APP"`、`codesign --remove-signature "$BIN_COPY"`（兩份）、`cmp -s "$BIN_ORIGINAL" "$BIN_QA"` 均為 0。 |
| iPad 安裝核對 | `xcrun devicectl device info apps --device "$IPAD" --bundle-id org.lumaharbor.LumaHarborPad --timeout 15 --json-output "$APP_JSON"`、`xcrun devicectl device process launch --device "$IPAD" --timeout 15 --json-output "$LAUNCH_JSON" org.lumaharbor.LumaHarborPad` 均為 0。 |
| Mac 開圖 | `xcrun xctrace record --template Logging --all-processes --time-limit 76s --output opens-final.trace --no-prompt`、`"$MAC_QA" "$PID" open "$RAW_ALIAS" 1 closed`（五次重啟後各一次）、`"$MAC_QA" "$PID" open "$RAW_ALIAS" 5 closed` 均為 0。初次 55 秒擷取出碼 0，因有兩次在首幀前關閉，逐次統計出碼 1。 |
| Mac 鍵盤和原圖 | `xcrun swiftc -O "$TOOLS/mac.swift" -o "$MAC_QA"`、`"$MAC_QA" "$PID" keyRepeatRating`、`"$MAC_QA" "$PID" timedOriginalMenu`、欄位測試的 `"$MAC_QA" "$PID" digits 0123456789` 及 `"$MAC_QA" "$PID" keypad 0123456789` 各有效執行為 0。逐鍵批次 `zsh "$TOOLS/mac-keys.zsh"` 為 1，因編輯器有八項未套用三張。直接點工具列原圖的探針出碼 6，選單入口的原圖與像素驗證另有成功證據。 |
| iPad runner | `TEST_RUNNER_STEPS="$STEPS" xcodebuild test -project LayoutQA.xcodeproj -scheme LayoutQA -destination "id=$IPAD_HW" -derivedDataPath dd -resultBundlePath "$RUN.xcresult" DEVELOPMENT_TEAM="$TEAM"`。初次與 `test-without-building` 探針均為 65，錯誤 `Timed out while enabling automation mode`。現場確認 iPad 解鎖和 UI 自動化後恢復。定位舊測試素材的兩次早期嘗試為 65，有效開圖批次及補樣本批次為 0。三種觸點驗收由兩個出碼 65 的批次取得，斷言有實機倍率讀回。並排比較的無障礙文字斷言出碼 65，下一批有目視畫面。快速切換三個擷取批次的 UI runner 為 0。原地 DNG 開圖批次為 0，已授權資料夾的 DNG 定位及搜尋嘗試為 65。 |
| iPad 追蹤 | `xcrun xctrace record --template Logging --device "$IPAD_HW" --all-processes --time-limit 165s --output opens-validated.trace --no-prompt`、106 秒補量測的同命令（輸出 `cold-fill.trace`）、`xcrun xctrace record --template Logging --instrument 'Activity Monitor' --device "$IPAD_HW" --all-processes --time-limit 62s --output rapid-ten.trace --no-prompt` 均為 0。最後一批同一快速切換命令用 `--time-limit 108s --output rapid-full-cells.trace`，出碼 0。 |
| 匯出與統計 | `xcrun xctrace export --input "$TRACE" --xpath '/trace-toc/run/data/table[@schema="os-signpost"]' --output "$XML"`、同命令匯出 `activity-monitor-process-live`、`xcrun xcresulttool export attachments --path "$RUN.xcresult" --output-path "$ATTACHMENTS"`、`python3 "$TOOLS/measure.py" mac`、`python3 "$TOOLS/ipad-measure-summary.py"`、`python3 "$TOOLS/rapid-summary.py"`、`python3 "$TOOLS/full-cells-summary.py"` 的有效匯出和統計皆為 0。第一批 iPad 擷取套用單批分析時因前兩次缺 signpost 出碼 1，補樣本後採跨批次統計。 |
| 報告差異 | `git diff --check`、`git diff --cached --check`、`git diff --exit-code origin/main -- docs/coordination/CURRENT.md` 均為 0。 |

`PASS` 表示有觀測證據符合條件，`FAIL` 表示有觀測證據違反條件，`BLOCKED` 表示已嘗試且受前置條件或工具限制，`NOT RUN` 表示該情境未執行。本輪沒有測試框架主動略過的 `SKIPPED` 項目。
