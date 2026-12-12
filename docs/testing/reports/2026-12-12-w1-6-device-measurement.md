# W1-6 實機量測與驗收補做

日期 2026-12-12。工作分支 `codex/w1-6-device-measurement`，基底 `0a590902a647a500ea44fa75838607ddcc7ba90d`。遠端 `main` 已重新抓取，與安裝紀錄的 `b46dee1` 之間只有 `CURRENT.md` 差異。Mac（Apple M4、32 GiB、macOS 26.7.4）及 M1 iPad Pro（iPadOS 27.3）讀回 0.3.0（build 6）。兩端沿用已安裝版。Mac 需寫入的操作使用安裝版可執行檔的隔離副本，另設 bundle ID、簽章與 Application Support。去除簽章後，兩份可執行檔逐位元比對相同。Git 只收本報告。實拍樣本、原始追蹤和工具皆留在 Git 外。

量測以最近名次法計算。表中的 p50、p95、最大值使用同一欄位的有效樣本。樣本少於 20 時，p95 等於最大值。App signpost 的 `displayed` 指編輯器發布預覽影像的時間，面板掃描輸出另屬顯示器階段。

## A. 效能量測

### 曝光拖曳

Mac 與 iPad 使用同一張 QA Sony ARW。iPad 連續拖曳五輪，每輪由 0.0 到 +2.6 或 +2.7，復原到 0.0 後再進行下一輪。以 `Drag Tick to Submit` 的識別碼對到 `Render Done to Display` 的 `displayed` 結束事件。幀間隔只計同一輪內相鄰兩幀。每輪出圖 27、28、27、28、27 幀。Mac 以約 60 Hz 的定時滑鼠事件拖曳五輪，曝光由 0.0 到 +3.1，每輪出圖 29、31、31、30、31 幀。

| 平台與指標 | 狀態 | n | p50 | p95 | 最大 |
| --- | --- | ---: | ---: | ---: | ---: |
| iPad 拖曳預覽幀間隔（ms） | `PASS` | 132 | 33.793 | 57.406 | 201.747 |
| iPad 曝光值變更至對應預覽發布（ms） | `PASS` | 137 | 3.373 | 4.736 | 9.481 |
| iPad 最後一次曝光值變更至高品質預覽（ms） | `PASS`，代理值 | 5 | 344.097 | 358.706 | 358.706 |
| iPad 手指放開至高品質預覽（ms） | `BLOCKED`，追蹤缺少獨立 touch-up 時戳 | 0 | — | — | — |
| iPad 各輪拖曳 physical footprint 取樣峰值（MiB） | `PASS`，有效 4／5 輪 | 4 | 128.204 | 134.829 | 134.829 |
| Mac 拖曳預覽幀間隔（ms） | `PASS` | 147 | 80.931 | 98.799 | 211.902 |
| Mac 滑鼠放開至高品質預覽（ms） | `PASS` | 5 | 151.458 | 157.043 | 157.043 |
| Mac 各輪拖曳 physical footprint 取樣峰值（MiB） | `PASS` | 5 | 228.345 | 229.408 | 229.408 |

iPad 高品質幀是拖曳結束後、曝光重設前的首個非拖曳關聯發布。XCUITest API 返回時間比該幀晚約一秒，不能當作放開時間。Activity Monitor 在四輪拖曳各有一筆落在有效區間，第三輪無取樣。134.829 MiB 是觀測最高值，取樣之間的瞬時峰值可能較高。

### RAW 開啟與解碼

| 平台與起點 | 狀態 | n | p50（ms） | p95（ms） | 最大（ms） |
| --- | --- | ---: | ---: | ---: | ---: |
| iPad 暖開，XCUITest 發出開圖操作至首幀 | `PASS` | 5 | 1084.472 | 1261.266 | 1261.266 |
| iPad 暖開，App 提交預覽至首幀 | `PASS` | 5 | 106.290 | 107.309 | 107.309 |
| Mac 暖開，雙擊發出至首幀 | `PASS` | 5 | 383.264 | 406.649 | 406.649 |
| Mac 暖開，App 提交預覽至首幀 | `PASS` | 5 | 63.000 | 64.736 | 64.736 |
| Mac 程序冷開，雙擊發出至首幀 | `PASS` | 5 | 845.955 | 884.165 | 884.165 |
| Mac 程序冷開，App 提交預覽至首幀 | `PASS` | 5 | 404.259 | 472.427 | 472.427 |
| iPad 程序冷開，XCUITest 發出開圖操作至首幀 | `PASS` | 5 | 1937.691 | 2117.051 | 2117.051 |
| iPad 程序冷開，App 提交預覽至首幀 | `PASS` | 5 | 605.869 | 656.323 | 656.323 |

iPad 的操作時間含 XCUITest 尋找目標、送出事件及等待。正式比較以 App 預覽提交基準為準。雙端冷／暖開共 20 次，均有兩次成功的預覽發布。既有 signpost 涵蓋排程與發布，沒有 RAW 解碼器逐次呼叫或快取命中的事件。在 `EditorSession.open` 裡，互動與靜定各發布一次預覽。原始對照也進入渲染管線，但由獨立任務產生。並行工作可能遇到相同的解碼快取未命中。Mac 隔離程序的 LLDB 斷點探針未取得可以核對解碼次數的紀錄。單次開圖的 RAW 解碼次數仍是 `NOT RUN`。

### Mac 冷啟與大型圖庫

從保留圖庫的 APFS 複本及既有 manifest 建立隔離索引。SQLite 證實 20,000 筆、20,000 個不同指紋。移交前原 manifest 與複本逐位元比對出碼 0。冷啟指每輪建立新的程序，保留 OS 檔案快取和既有索引。第一個合成照片格項能由無障礙介面讀取時即停止計時。

| 指標 | 狀態 | n | p50 | p95 | 最大 |
| --- | --- | ---: | ---: | ---: | ---: |
| 新程序啟動後至第一格（ms） | `PASS`，索引可用 | 8 | 1096.581 | 1117.079 | 1117.079 |
| 離線索引檔名 A–Z 切到 Z–A，至首個反序格項可讀（ms） | `PASS` | 8 | 407.598 | 505.925 | 505.925 |
| 線上圖庫檔名 A–Z 切到 Z–A，至首個反序格項可讀（ms） | `PASS` | 8 | 491.825 | 505.866 | 505.866 |
| 線上排序區間各輪取樣 physical footprint 峰值（MiB） | `PASS` | 8 | 224.204 | 225.345 | 225.345 |
| 排序區間中每輪取樣 physical footprint 峰值（MiB） | `PASS`，索引模式 | 8 | 125.173 | 125.782 | 125.782 |
| 線上圖庫切至五星，至空格線提示可讀（ms），每輪新程序 | `PASS` | 8 | 164.646 | 166.655 | 166.655 |
| 線上圖庫切至五星，至空格線提示可讀（ms），縮圖已載入 | `PASS` | 2 | 201.014 | 217.554 | 217.554 |
| 線上五星篩選區間取樣峰值（MiB），每輪新程序 | `PASS` | 8 | 113.095 | 114.079 | 114.079 |
| 線上五星篩選區間各次取樣峰值（MiB） | `PASS` | 2 | 897.674 | 934.345 | 934.345 |
| 線上圖庫捲動的新產生 JPEG 縮圖（張／秒） | `PASS` | 8 | 3.536 | 3.983 | 3.983 |
| 捲動開始至首張新 JPEG 落入快取（ms） | `PASS` | 8 | 95.155 | 222.355 | 222.355 |
| 捲動區間各輪取樣 physical footprint 峰值（MiB） | `PASS` | 8 | 852.689 | 854.423 | 854.423 |

冷啟從啟動命令後啟動 AX 計時程序。此結果以輔助工具開始輪詢為起點，程序啟動最初階段有少量未覆蓋時間。排序等候包含 AX 輪詢成本。初始量測的 20,000 張來源沒有可沿用的授權書籤，App 以索引呈現格線。表內記憶體數字涵蓋圖庫資料與 UI。重新連接 APFS 副本後，來源顯示就緒，同一索引仍有 20,000 筆。十次把任意評分切為五星，圖庫均顯示空結果。每輪的新程序等待格線索引就緒後立即操作。另兩輪先等畫面縮圖載入。隔離索引的五星計數為 0。捲動八輪共產生 73 張新 JPEG。吞吐量以新 JPEG 檔案落入快取為終點，包含渲染、編碼與存檔。

**Shift 跨頁 `PASS`。** A–Z 排序，從末頁選定單張錨點後跳到圖庫中段。輸入工具在點擊時確認 HID、Session、AppKit 均讀到 Shift。計入兩個端點後預期 10,002 筆，App 回報「10002 已選取」。[截圖](../../../../evidence/mac-shift-selection.png)。

### Sony ARW 內嵌 JPEG

`PASS`。Mac 對 6 張實拍 Sony ARW 各建立 Image I/O 來源，禁止用主影像生成替代縮圖，再要求立即解碼與方向轉換。六張均取到 1616 × 1080 或 1080 × 1616 的內嵌影像。讀取範圍含建立來源、讀取及解碼內嵌 JPEG。

| 讀取條件 | n | p50（ms） | p95（ms） | 最大（ms） |
| --- | ---: | ---: | ---: | ---: |
| 每張首讀 | 6 | 16.046 | 145.651 | 145.651 |
| 每張重讀 10 次 | 60 | 16.117 | 18.007 | 18.715 |

## B. 介面驗收

| 驗收項目 | Mac | iPad |
| --- | --- | --- |
| 實拍 RAW 的向量示波器 | `PASS`。直方圖標題列的按鈕切到向量圖，見[截圖](../../../../evidence/mac-vectorscope.png)。 | `PASS`。資訊頁的[直方圖](../../../../evidence/ipad-info.png)及[向量示波器](../../../../evidence/ipad-vector.png)可切換，畫面出現色彩分布。 |
| T4b 調整面板外觀 | 目前調整、搜尋、直方圖與曝光區可見。[截圖](../../../../evidence/mac-inspector-current.png)。重構前後視覺相同為 `NOT RUN`，缺同條件的基準截圖。 | 目前外殼可巡覽。重構前後比對為 `NOT RUN`，缺同條件的基準截圖。 |
| W2-1 天空區域及邊緣 | `NOT RUN`，無真實含天空遮罩的 ProRAW。 | `NOT RUN`，同左。 |
| W2-1 無天空資訊與 VoiceOver | `PASS`，實拍室內 RAW 顯示空遮罩提示。實際 VoiceOver 語音為 `NOT RUN`。[截圖](../../../../evidence/mac-sky-hint.png)。 | `PASS`，QA RAW 上顯示空遮罩提示。XCUITest 讀到單一完整無障礙標籤。VoiceOver 實際語音為 `BLOCKED`，本輪沒有裝置揚聲器語音取證。[截圖](../../../../evidence/ipad-sky-full.png)。 |
| W2-4 ILCE-7CM2 橫拍 | `PASS`，框位於畫面水平中央略右。[截圖](../../../../evidence/mac-focus-A-shown.png)。 | `PASS`，框出現在視覺中線略右。[截圖](../../../../evidence/ipad-focus-A-on.png)。 |
| W2-4 ILCE-7CM2 直拍（方向 6） | `PASS`，框位於直拍畫面中央略右，方向 6 的預期位置為 (0.5167, 0.5000)。[截圖](../../../../evidence/mac-focus-B-shown.png)。 | `PASS`，方向 6 的實拍樣本在轉正後顯示近中央偏右的框。[截圖](../../../../evidence/ipad-focus-B-on.png)。 |
| W2-4 ILCE-6400 沒有原生焦點框 | `PASS`，依 W2-4 規格顯示固定小框加中心點。此機身的樣本有焦點座標且缺相機框尺寸。[截圖](../../../../evidence/mac-focus-C-shown.png)。 | `PASS`，無原生框的另一張同機型實拍顯示固定小框，AX 讀到疊加層。[截圖](../../../../evidence/ipad-focus-C-on.png)。 |
| W1-3 舊遮罩低於 100% 保持外觀、同不透明度新遮罩較強 | `NOT RUN`，缺 W1-3 前同照片、同設定的視覺對照。 | `NOT RUN`，同左。 |
| G1 拉直後筆刷落於指標下 | `PASS`，拉直 +1.6° 後，水平筆畫中央與輸入路徑差 0.5 px。[截圖](../../../../evidence/mac-brush-after.png)。 | `PASS`，拉直 +5.3° 後，水平筆畫中心與輸入路徑差 0.5 px。[截圖](../../../../evidence/ipad-brush-after.png)。 |
| W2-3 鎖定比例裁切 | 本項驗收在 iPad。 | `PASS`。正方形框由 408 × 408 pt 改為 325 × 325 pt，角點確實移動，完成後復原。[拖曳前](../../../../evidence/ipad-crop-before.png)及[拖曳後](../../../../evidence/ipad-crop-after.png)。 |
| T4a 局部分離色調與雙色漸層、G1 透視後手繪 | `NOT RUN`。 | `NOT RUN`。 |
| 實體操作感受 | 滑桿手感評分 `BLOCKED`，需要使用者操作並評分。 | 裁切與滑桿手感、Pencil、實體鍵盤 `BLOCKED`，需要使用者在同一裝置以手指或指定配件操作。 |

ILCE-6400 兩張照片都讀到焦點座標，缺少 `FocusFrameSize`。W2-4 規格要求這種情況畫固定小框加中心點，實機行為與規格相符，判為 `PASS`。審查更正：本輪交接提示誤寫為「不顯示疊加」，Codex 依該錯誤預期原判 `FAIL`，Claude 審查時依規格改判。座標及尺寸均缺失的情境，本輪未取得實拍對照。[W2-4 驗證報告](2026-12-11-sony-focus-overlay.md)。

W1-3 既有像素回歸共 12 項通過，涵蓋空白版本欄位沿用舊算法、舊版 50% 約混合四分之一、新版 50% 混合一半、預覽與 TIFF 一致。G1 另有 10 項座標回歸通過。兩份自動化結果均在目前基準執行。

向量示波器依 [PR #69 驗證報告](2026-12-11-vectorscope.md) 的互動契約驗收。同一個直方圖區域切換兩種顯示。`SKIPPED` 保留給測試框架主動略過，本輪無此情形。

## 決策

- **W2-2 RAW 冷開。** 值得做。Mac 冷開首幀管線 p95 為 472.427 ms，iPad 為 656.323 ms。建議先在兩個入口記錄 decoder 呼叫與 cache hit／miss，確認重複次數再決定修法。Image I/O 暖讀 p95 為 18.007 ms，可作為加速過渡畫面的比較基準。
- **W3-4 大型圖庫記憶體。** 建議排入。20,000 張來源上線後，切換篩選曾取樣到 934.345 MiB，遠高於只有索引資料時的 125.782 MiB。先量縮圖與 Core Image 緩衝的分項成本，再定優化範圍。
- **T1／T3。** M1 iPad 實拍曝光拖曳達到 T1 的延遲 p95 ≤ 166.67 ms 及持續出圖目標，也達到 T3 曝光互動約 80 ms 的目標。iPad 實測 tick 至發布 p95 4.736 ms、幀間隔 p95 57.406 ms。此結論涵蓋已開啟的這一張 RAW 和曝光滑桿。高品質放開延遲、白平衡、手感與螢幕實際呈現仍需要各自的證據。

## 命令與證據

下列變數代表本機隔離測試的相應路徑、測試別名或裝置。共用報告中的截圖已裁去照片及私人路徑標籤。相對連結在本機 worktree 環境解析。

| 操作 | 實際命令（本機路徑、私人樣本與識別碼以變數呈現） | 出碼 |
| --- | --- | --- |
| 同步基準及建工作樹 | `git fetch origin main`、`git diff --name-only b46dee1..origin/main`、`git worktree add -b codex/w1-6-device-measurement "$WORKTREE" origin/main` | 0／0／0 |
| 已安裝版本 | `/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$MAC_APP/Contents/Info.plist"`、`/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$MAC_APP/Contents/Info.plist"`、`xcrun devicectl device info apps --device "$IPAD" --bundle-id org.lumaharbor.LumaHarborPad --timeout 20 --json-output "$APP_JSON"`、`xcrun devicectl device process launch --device "$IPAD" --timeout 20 --json-output "$LAUNCH_JSON" org.lumaharbor.LumaHarborPad` | 皆 0 |
| Mac 隔離與執行檔比對 | `open -a "$ISOLATED_APP" --env "CFFIXED_USER_HOME=$ISOLATED_HOME"`、`lsof -p "$PID" -Fn`、`codesign --remove-signature "$BINARY_COPY_1" "$BINARY_COPY_2"`、`cmp -s "$BINARY_COPY_1" "$BINARY_COPY_2"` | 皆 0 |
| Mac 連續曝光與暖開 | `xcrun xctrace record --template Logging --all-processes --time-limit 65s --output "$TRACE" --no-prompt`、`"$MAC_TIMING_3" "$PID" drag dynamic dynamic 65 dynamic 5`、`"$MAC_TIMING_3" "$PID" open "$RAW_ALIAS" 5 closed` | 0／0／0 |
| Mac 冷開 RAW | `xcrun xctrace record --template Logging --all-processes --time-limit 47s --output "$TRACE" --no-prompt`、`zsh "$TOOLS/mac-cold-raw.zsh"`，五次均為新程序 | 0／0 |
| Mac 啟動至格線 | `zsh "$TOOLS/cold.zsh"`，每輪執行 `CFFIXED_USER_HOME="$ISOLATED_HOME" "$MAC_BINARY"` 及 `"$MAC_TIMING" "$PID" wait '~SYN' 8` | 八輪皆 0 |
| Mac 排序與評分 | `"$MAC_TIMING" "$PID" query 排序 '檔名 Z-A' "$LAST_CELL" '檔名 A-Z' 8`、`"$MAC_TIMING_4" "$PID" query 過濾 5 '~這個資料夾裡沒有找到 RAW' '任意評分' 8` | 排序兩組各 0。篩選十次到達預期空結果，後續選單復位出碼 9。用 `zsh "$TOOLS/filter-cold.zsh"` 逐輪重啟的批次出碼 0 |
| Mac 捲動縮圖、跨頁選取 | `python3 "$TOOLS/thumbs.py" "$PID"`、`"$MAC_TIMING_4" "$PID" edge 0`、`"$MAC_TIMING_4" "$PID" edge 1`、`"$MAC_TIMING_4" "$PID" shiftRange "$LAST_CELL"` | 皆 0 |
| iPad Instruments | `xcrun xctrace record --template Logging --device "$IPAD_HW" --all-processes --time-limit "$DURATION" --output "$TRACE" --no-prompt`。暖開 70s、冷開 83s。曝光拖曳 60s 並加上 `--instrument 'Activity Monitor'` | 成功批次皆 0。早期未連線嘗試出碼 1／2 |
| iPad XCUITest | `TEST_RUNNER_STEPS="$STEPS" xcodebuild test -project LayoutQA.xcodeproj -scheme LayoutQA -destination "id=$IPAD_HW" -derivedDataPath dd -resultBundlePath "$RUN.xcresult" DEVELOPMENT_TEAM="$TEAM"`。使用已安裝 App 的 bundle ID。有效批次包括 `valid-drag`、`live`、`close-paced`、`info`、`focus-final`、`crop-check`、`brush-final` | 最終有效批次皆 0。早期裁切視窗、讀取未完成與測試 runner 斷線批次出碼 65 |
| Instruments 資料匯出 | `xcrun xctrace export --input "$TRACE" --xpath '/trace-toc/run/data/table[@schema="os-signpost"]' --output "$XML"`，對 iPad 另匯出 `activity-monitor-process-live`。以 `python3 "$TOOLS/analyze.py" "$XML"` 統計 | 0 |
| Image I/O | `xcrun swiftc -O "$TOOLS/raw.swift" -o "$TOOLS/embedded-jpeg"`、`"$TOOLS/embedded-jpeg" "$ARW_FIXTURES"` | 0／0 |
| RAW 解碼入口取證 | `xcrun lldb --batch -s "$LLDB_SCRIPT" -- "$MAC_BINARY"` | 143，終止等待後結束 |
| 既有演算法回歸 | `swift test --scratch-path "$SWIFT_TEST_DIR" --filter 'LocalAdjustmentOpacityVersionTests|BrushCoordinateMappingRealExtentTests'` | 0，22 項通過、0 失敗、0 跳過 |

量測摘要與可分享截圖留在 [本機證據目錄](../../../../evidence/)。開圖、拖曳與大型圖庫的樣本已移除裝置與照片識別資料。[預覽統計](../../../../evidence/preview-statistics.txt) · [排序](../../../../evidence/sort-samples.txt) · [五星篩選](../../../../evidence/filter-samples.txt) · [捲動縮圖](../../../../evidence/thumbnail-samples.txt)。原始 Instruments 追蹤與 XCUITest 結果含裝置或檔案中繼資料，留在本機暫存目錄。
