# LumaHarbor 目前協作狀態

> **LH-OPT-B 接續點**　2026-12-22，Codex 已停止，方案 B 由 Claude Code 接手（[D-048](DECISIONS.md)）。0.3.1（7）與 0.3.2（8）已進入 `origin/main`。Phase 0、Phase 1 與首批量測的紀錄已整理進[任務表](OPTIMIZATION-STATUS.md)與[主計畫](../superpowers/plans/MASTER-PLAN.md)。目前依 [D-051](DECISIONS.md) 執行 Phase 2 至 4。

## 已驗證的產品基準

截至 2026-12-24，已驗證的產品基準為 `24b4ce8`（[PR #158](https://github.com/unizalin/LumaHarbor/pull/158)），版本仍是 0.3.2（build 8）。已安裝的 Mac 正式版以下方最新的安裝紀錄為準。版本號沒有變，要分辨新舊須比對執行檔雜湊。實體 iPad 正式版同為 0.3.2（8），描述檔 2026-12-30 21:37 UTC 到期。

2026-12-22 晚間起依 [D-051](DECISIONS.md) 連續執行方案 B Phase 2 至 4。各項結果依完成順序由新到舊列在下面。

<!-- night-2026-12-23 -->
- 2026-12-24 依 [D-060](DECISIONS.md) 在一鍵初修加入自動放平，Mac 與 iPad 共用。撰寫者 Claude，分支 `claude/one-tap-level`，基底 `0d1e75d`。[PR #158](https://github.com/unizalin/LumaHarbor/pull/158) 已依使用者指示合併為 `24b4ce8`，內容與測試過的分支完全相同。規則見[規格第 12 節](../superpowers/specs/2026-12-23-one-tap-clouds-and-crop.md)。
  - 不轉的照片：以隨機合成的 1,500 組主角各跑 3 次，新舊裁切程式的結果完全相同。比對程式沒有留在專案內。
  - 新增 36 項測試，包含用正式的轉圖程式確認轉正後是平的、四個角不是空的。
  - 開發中發現並修正：照片已有自動雲層、再放平時，保留的雲層沒有跟著裁切換算。
  - 補測時發現並修正：放平後的裁切框貼著斜邊時，拖照片會卡住，只能移動約 40 點。原因是程式先算左右、再算上下。改為取最靠近目標的合法位置，會沿著斜邊滑動。加了 2 項測試，其中一項在修正前確認會失敗。
  - Gemini 唯讀審查 `a2b5afb`：`FAIL`，共 7 項。審查資料過長被截斷，測試檔與部分翻譯沒有審查到。逐項核對後處理如下，修正在 `431c2be`。
    - 成立並已修正：大角度的扁長裁切拖到底會露出空角（先以測試重現）、切到背景後輔助細線留在畫面上、沒有建議角度時仍顯示「回到建議」、大角度時少推薦 16:9、保留舊雲層並放平後立刻提示重新拉雲、找水平線時超出上緣的票算到第一列。
    - 最後一項修正前後，104 張試做照片的結果完全相同。
    - 不成立：翻轉過的照片會轉反。產生畫面的程式先翻轉、最後才拉直。
    - 已知取捨：轉動後被裁掉的邊緣，不算在主角或人物的範圍內。
  - Gemini 唯讀複審 `088dd75`（分兩批，沒有截斷，含測試與八種語言的翻譯）：仍為 `FAIL`。前一輪的修正都已確認，翻譯沒有問題。新意見逐項核對後處理如下，修正在 `6e6960d`。
    - 成立並已修正：最大尺寸的裁切完全拖不動（先以測試重現）、裁切最外圈像素可能混到空角、在緊的裁切裡改角度後雲層只依那一小塊計算、角度沒變時重設會丟掉拖好的裁切、沒有雲可拉的照片在重測時開關會跳動、主角幾乎佔滿畫面時漏掉可用的尺寸、沒找到水平線時按住看原圖會少了水平線，以及測試檢查不足。
    - 自行發現並已修正：新角度的雲層還在算時，換裁切或拖曳會讓它重頭算。
    - 安全邊界由 0.1% 改為 0.3%，放平後的畫面各邊因此再少約 0.2%。
    - 不成立：翻轉方向（理由同前）；建議角度超出 ±10 度，偵測範圍本來就小於 10 度。
  - Gemini 唯讀第三輪，只審 `6e6960d`（分兩批，沒有截斷）：仍為 `FAIL`。逐項核對後處理如下，修正在 `c035484`。這批修正沒有經過其他代理審查，由使用者決定直接合併。
    - 成立並已修正：偏一邊的高大人物少了可用裁切、極窄的誤差範圍內裁切仍可能拖不動、雲層分析失敗後重試時開關會跳動、初次分析失敗後先選緊的裁切再重試，雲層只依那一小塊計算。
    - 人物裁切改為直接計算「沒有空角且主角完整」的最近位置。以 4,000 組隨機人物比對：沒有減少任何裁切，多出 2,202 個；沒有放平的照片結果完全相同。
    - 不成立：拖曳目標超出畫布，建立裁切時已限制在畫布內。
    - 不處理：短邊小於約 360 像素時，最外圈像素可能混到空角。iPad 編輯預覽固定以長邊 1,600 像素產生，匯出以原始尺寸轉正，縮圖不含編輯結果；只有把 Mac 照片區或多張比較的格子縮到長邊約 540 像素以下時才可能出現，而且只影響螢幕顯示。
  - 完整測試執行 3,827 項、跳過 43 項、0 失敗（`c035484`）。先前螢幕鎖定時失敗的 `testAPresetErrorThatArrivesDuringAnotherOneAppearsNext`，解鎖後通過。
  - Mac Release 建置與簽章 `PASS`。iPad 模擬器 Debug 建置 `PASS`。
  - Mac 隔離複本操作 `PASS`（自評）：歪向兩邊的照片各一張、本來就平的照片一張、用加號調角度、回到建議、關掉再打開放平、點主角、推薦構圖、套用、重新調整、取消、復原、重做、重開 App 後結果保留。RAW 沒有改變。以上除「本來就平」那張外，是在拖曳修正前的版本操作。
  - Mac 正式版第二次起的分析約 1 到 2 秒（畫面觀察，不是精確量測）。第一次約 10 秒，系統要先準備天空模型，這是原有的行為。
  - iPad 模擬器操作 `PASS`（自評）：橫放為歪向兩邊的照片各一張、本來就平的照片一張、拉角度、回到建議、點主角、推薦構圖、按住看原圖、套用、復原、取消。直放為分析、點主角、選構圖，以及修正後把照片拖到兩個相反的角落，沒有空角。審查修正後再以 −10 度、16:9 拖到兩個相反的角落，同樣沒有空角。複審修正後，以 7.7 度確認最大尺寸的裁切可以拖動、改角度途中拖曳不會讓雲層重算、切回「只放平」不用再等。第三輪修正後，再以同一角度拖動 1:1 裁切，沒有卡住或空角。RAW 沒有改變。
  - `NOT RUN`：Mac 上拖曳角度滑桿、拖曳照片與按住看原圖（背景工具無法操作，iPad 模擬器已測同一段共用程式）、實體 iPad、找水平線門檻的新照片驗證、新增翻譯的母語者檢查、Codex 審查、任何代理對 `c035484` 的審查。
  - 2026-12-24 14:52 從 `24b4ce8` 建置並安裝 Mac 正式版 0.3.2（8），取代 `b82762e` 版。執行檔 SHA-256 開頭為 `a281837d04516340`。使用者先關閉 App，安裝前已備份資料與舊版。啟動正常，圖庫筆數與連線中的一個圖庫的編輯檔都沒有改變；其餘四個圖庫離線，沒有核對。
  - 2026-12-24 14:53 從 `24b4ce8` 建置、簽署並安裝實體 iPad 正式版 0.3.2（8），取代 `b82762e` 版。執行檔 SHA-256 開頭為 `1ef41b74ec94563f`。描述檔 2026-12-30 21:37 UTC 到期。安裝前已備份，安裝後資料完全相同。啟動正常，啟動後只有 10 張照片的最後看到時間更新。
  - 以上只確認安裝與啟動。在實體 iPad 與 Mac 正式版上操作放平仍是 `NOT RUN`。
  - 下一步：使用者用真實照片試用。
- 2026-12-24 依 [D-059](DECISIONS.md) 修正單獨的反轉遮罩與背景遮罩沒有作用。撰寫者 Claude，分支 `claude/lone-inverted-mask`，基底 `b603c23`，產品程式碼 `43f7129` 與 `f8ab710`。使用者授權完成驗測與後續操作，[PR #155](https://github.com/unizalin/LumaHarbor/pull/155) 已合併，主線為 `b82762e`，內容與測試過的版本相同。
  - 原因：放射漸層、線性漸層、筆刷，以及偵測不到主體時的主體遮罩，邊緣是透明的。反轉時透明度沒有跟著改變，外面仍是空的。背景遮罩是反轉的主體遮罩，所以沒有勾選反轉也一樣。
  - 新遮罩的 `blendVersion` 為 4，反轉與背景都有作用。舊紀錄（版本 1、2、3）外觀不變。偵測得到主體的照片，新舊背景遮罩逐像素相同（以合成圖片實測一次）。遮罩外框與筆刷的藍色塗抹區不受反轉影響，沒有修改。
  - 新增 15 項測試，有關效果的項目在修正前確認會失敗。預覽與匯出的 PNG 在取樣點最多差 1 階。原本的 `testMaskInversionInvertsEffect` 只檢查遮罩中央，已補上外側的檢查。直立橢圓的版本測試改為檢查「3 以上」。
  - `f8ab710` 完整測試執行 3,791 項、跳過 43 項、0 失敗。Mac Release 建置、簽章、隱私掃描與 iPad 模擬器 Release 建置 `PASS`。
  - Mac 隔離複本操作 `PASS`：新的放射、線性、筆刷遮罩勾選反轉後作用在外面，舊的反轉放射遮罩維持沒有作用，重開 App 後結果保留，RAW 沒有改變。測試遮罩由修圖檔放入。
  - iPad 模擬器操作 `PASS`：從「新增遮罩」選單建立放射遮罩並反轉、建立背景遮罩，重開後背景遮罩的結果保留，RAW 沒有改變。
  - 2026-12-24 11:00 從 `b82762e` 建置、簽署並安裝實體 iPad 正式版 0.3.2（8），取代 `d9ab022` 版。執行檔 SHA-256 開頭為 `a4dc0b204fe45fbd`。描述檔 2026-12-30 21:37 UTC 到期。
  - 安裝前已備份 iPad 資料。啟動冒煙測試 `PASS`，9 個圖庫、323 張照片與其他紀錄都在，只有 10 張照片的 `last_seen_at` 在啟動後更新。
  - 2026-12-24 11:06 從 `b82762e` 建置並安裝 Mac 正式版 0.3.2（8），取代 `d9ab022` 版。執行檔 SHA-256 開頭為 `a6331d68c25fbe52`。第一次要安裝時 App 正開著，使用者關閉後才安裝。
  - 安裝前已備份 Mac 的 App 資料與舊版 App。簽章與啟動冒煙測試 `PASS`，5 個圖庫、154 張照片都在，連線中的 1 個圖庫修圖紀錄沒有改變。另外 4 個圖庫離線，沒有比對。
  - `NOT RUN`：在 App 內按匯出、真實 RAW、實體 iPad 操作、Codex 與 Gemini 審查。
  - 下一步：使用者在 Mac 或 iPad 用真實照片試反轉與背景遮罩，並匯出一張比對。
- 2026-12-24 依 [D-058](DECISIONS.md) 把一鍵初修改成自己的分頁，並替工具列圖示加上文字。撰寫者 Claude，分支 `claude/one-tap-tab`，基底 `d3dcdd6`，產品程式碼 `33d775a` 與 `0448974`。使用者核准後，[PR #153](https://github.com/unizalin/LumaHarbor/pull/153) 已合併，主線為 `d9ab022`，內容與審查和測試過的版本相同。
  - Mac 的分頁在右側面板最左邊，iPad 在左側工具列第一個，窄版在工具清單最上面。預設顯示，可在設定關閉。開啟照片時仍先顯示「調整」。
  - 完整測試執行 3,774 項、跳過 43 項、0 失敗。改了 6 個既有測試檔，配合分頁數量、預設顯示與按鈕寫法。原本「預設關閉」的測試改為檢查兩端共用同一個設定。
  - Mac 與 iPad 模擬器 Release 建置 `PASS`。
  - Mac 隔離複本操作 `PASS`：分析、點主角、選裁切、套用、復原、在設定關閉再打開分頁、圖庫選取模式。視窗縮到最窄時，繁體中文的按鈕全部看得到。RAW 沒有改變。
  - iPad 模擬器操作 `PASS`：同一套流程、取消、直放與橫放、比較選單。
  - 已知限制：德文在 Mac 最窄的視窗中，對焦與匯出按鈕會收進「»」，部分長字會縮短。新增的其他語言文字為機器翻譯，沒有母語者看過。
  - `NOT RUN`：在 Mac 用滑鼠打開工具列選單、滑鼠移上去的說明、「»」裡的按鈕、旁白、實體 iPad。
  - Gemini 唯讀審查 `30b4a31` 為 `FAIL`。逐項核對後，已修正確認成立的問題：iPad 在設定關閉分頁後仍留在該頁、Mac 重新打開分頁時會自動跳回、五則翻譯、比較選單沒有讀出目前選項、iPad 工具列缺少大字提示。
  - 天空模型不會在開啟照片時載入，該項不成立。以小程式量測，收進「»」的按鈕名稱、圖示、停用狀態與動作都正常。
  - 已知限制：選單如果在視窗一打開時就放不下，收進「»」後不能按，視窗拉寬一次即恢復。能避開的寫法會讓文字跑到圖示旁邊，因此不採用。英文與德文的「調整動作」按鈕名稱會縮短。
  - 修正後完整測試執行 3,776 項、跳過 43 項、0 失敗。Mac 與 iPad 模擬器 Release 建置 `PASS`。Mac 與 iPad 直放、橫放關閉分頁的操作 `PASS`。
  - Gemini 複審 `0448974` 為 `PASS`，沒有必修項目。兩項小問題屬實，沒有修改：iPad 直放正在看建議時，從另一個視窗關掉設定，結束後再打開設定，會從工具清單跳到「調整」；新測試沒有涵蓋「重新打開分頁不跳回」，這項只有 Mac 操作確認過。
  - 2026-12-24 10:02 從 `d9ab022` 建置、簽署並安裝實體 iPad 正式版 0.3.2（8），取代 `f9ae2a1` 版。執行檔 SHA-256 開頭為 `a49b0a1455d38895`。描述檔 2026-12-30 21:37 UTC 到期。
  - iPad 安裝檢查 `PASS`：簽章、隱私掃描、模型比對、覆蓋安裝、版本讀回、啟動。安裝前已備份 App 資料，`integrity_check` 為 `ok`，安裝後 515 個檔案完全相同。啟動後仍是 9 個圖庫、323 筆照片、3 筆色標，只有 10 筆照片的最後看到時間因掃描而更新。
  - 2026-12-24 10:10 從 `d9ab022` 建置並安裝 Mac 正式版 0.3.2（8），取代 `f9ae2a1` 版。執行檔 SHA-256 開頭為 `8c11ea34dd2f794f`。第一次要安裝時 App 正開著，使用者關閉後才安裝。
  - Mac 安裝檢查 `PASS`：簽章、隱私掃描、模型與檔案清單比對、逐檔比對、版本讀回、啟動。更新前後同為 5 個圖庫、154 筆照片，App 資料與在線圖庫的修圖檔沒有改變，另外 4 個圖庫當時離線。安裝前已備份 App 資料與舊版 App。
  - 下一步：使用者試用新分頁，並在 Mac 用滑鼠打開工具列選單。
- 2026-12-24 依 [D-057](DECISIONS.md) 修正直立橢圓遮罩偏大。撰寫者 Claude，分支 `claude/tall-oval-mask`，基底 `6beff91`，產品程式碼 `d964e55`。使用者核准後，[PR #151](https://github.com/unizalin/LumaHarbor/pull/151) 已合併，主線為 `f9ae2a1`，內容與測試過的版本相同。
  - 修正前，寬高比 1:2 的遮罩實際作用範圍的寬和高都是框線的 2 倍。修正後與框線一致，量測誤差在 1 像素內。
  - 舊紀錄（版本 1、2）與修正前的畫法逐像素相同。組合遮罩也涵蓋在測試內。
  - 完整測試執行 3,773 項、跳過 43 項、0 失敗。新增的 9 項測試中，與直立橢圓尺寸有關的項目在修正前確認會失敗。
  - Mac Release 建置、簽章、隱私掃描與 iPad 模擬器 Release 建置 `PASS`。Gemini 審查 `d964e55` 為 `PASS`，沒有必修項目。
  - 2026-12-24 08:52 從 `f9ae2a1` 建置並安裝 Mac 正式版 0.3.2（8），取代 `aa72d80` 版。執行檔 SHA-256 開頭為 `ec47975a610861e9`。簽章、隱私掃描、模型與檔案清單比對、逐檔比對、版本讀回、啟動 `PASS`。更新前後同為 5 個圖庫、154 筆照片，在線圖庫的修圖檔沒有改變。
  - Mac 隔離複本操作 `PASS`：同樣設定的新舊遮罩並排，舊的維持偏大，新的與框線一致。拖曳新遮罩的垂直控點後，作用範圍仍貼合框線，存檔的版本為 3，RAW 沒有改變。測試遮罩由修圖檔放入，不是用「新增遮罩」選單建立。
  - 2026-12-24 09:01 從 `f9ae2a1` 建置、簽署並安裝實體 iPad 正式版 0.3.2（8），取代 `9683adf` 版。執行檔 SHA-256 開頭為 `128dbb9efbcb8fc6`。描述檔 2026-12-30 21:37 UTC 到期。第一次嘗試時 iPad 離線，連上後才備份與安裝。
  - iPad 安裝檢查 `PASS`：簽章、隱私掃描、模型比對、覆蓋安裝、版本讀回、啟動。安裝前已備份 App 資料，`integrity_check` 為 `ok`，安裝後 515 個檔案完全相同。啟動後仍是 9 個圖庫、323 筆照片、3 筆色標，只有 10 筆照片的最後看到時間因掃描而更新。
  - `NOT RUN`：用「新增遮罩」選單建立直立橢圓、iPad 操作、Codex 審查。
- 2026-12-24 依 [D-056](DECISIONS.md) 用新照片驗測一鍵初修。撰寫者 Claude，分支 `claude/friendly-murdock-ddc5bd`，產品程式碼 `2115fbe`。[結果見規格 9.4 至 9.7](../superpowers/specs/2026-12-23-one-tap-clouds-and-crop.md)。
  - 使用者核准後，[PR #148](https://github.com/unizalin/LumaHarbor/pull/148) 於 2026-12-24 05:31 合併，主線為 `aa72d80`，程式碼與測試過的 `2115fbe` 相同。功能仍預設關閉。
  - 2026-12-24 05:31 從 `aa72d80` 建置並安裝 Mac 正式版 0.3.2（8），取代 `42c261f` 版。安裝前 App 沒有執行。執行檔 SHA-256 開頭為 `7e394960f4e4636d`。
  - 安裝檢查 `PASS`：簽章、隱私掃描、模型與檔案清單比對、逐檔比對、版本讀回、啟動。更新前後同為 5 個圖庫、154 筆照片，App 資料與在線圖庫的修圖檔沒有改變，另外 4 個圖庫當時離線。舊版 App 與 App 資料已備份。
  - 使用者核准後，2026-12-24 05:39 從 `9683adf`（產品程式碼與 `aa72d80` 相同）建置、簽署並安裝實體 iPad 正式版 0.3.2（8），取代 `3cf1993` 版。執行檔 SHA-256 開頭為 `5bc52ee2b1bf0d99`。描述檔 2026-12-30 21:37 UTC 到期。
  - iPad 安裝檢查 `PASS`：Release 建置、簽章、隱私掃描、模型比對、覆蓋安裝、版本讀回、啟動。安裝前已備份 App 資料，`integrity_check` 為 `ok`，安裝後 515 個檔案完全相同。啟動後仍是 9 個圖庫、323 筆照片、3 筆色標，只有 10 筆照片的最後看到時間因掃描而更新。
  - `NOT RUN`：在實體 iPad 上操作一鍵初修。外部來源資料夾內的修圖檔沒有比對。
  - 使用者核准後，移除最後 4 個已合併的舊工作樹，分支都保留，測試與審查紀錄已另存在本機。測試用的天空模型改用另一份相同的本機複本，`DETRSkyMaskTests` 27 項 0 失敗。
  - Claude 自評，B 批 19 張新照片：雲 1/2 `FAIL`，裁切可用 18/19 `PASS`，第一個最好 14/19 `PASS`。
  - Claude 自評，C 批 25 張新照片，版本 `2115fbe`，驗證後沒有改規則：雲 10/11 `PASS`（剛好過門檻），裁切可用 25/25 `PASS`，第一個最好 20/25 `PASS`。場景和調整規則用的照片相近。
  - 看過 B 批後加入「直向紋理不是雲」的規則。新照片只有一張確認過這條規則。
  - Gemini 第三次至第五次審查為 `FAIL`，擋住合併的發現都已修正。第六次審查最後版本 `2115fbe` 為 `PASS`，三項小問題沒有修改，見規格 9.6。
  - `2115fbe` 完整測試 3,721 項通過、43 項略過、0 項失敗。Mac 與 iPad 模擬器 Release 建置 `PASS`。
  - Mac 隔離測試版：完整操作與速度 `PASS`（`d3a2506`），主要操作與裁切後的雲層處理在 `2115fbe` 重測 `PASS`。
  - 第二段試做（色溫、明暗、主角）：舊的 30 張有 20 張變好看，67%，`FAIL`，也沒有新照片可驗證。只交報告，沒有寫進 App。
  - `NOT RUN`：使用者判斷、旁白、iPad 實機、用滑鼠拖曳強度滑桿。Codex 未參與審查。
  - 下一步：使用者在正式版打開「一鍵初修（試用）」，用自己的照片判斷。
- 2026-12-23 依 [D-055](DECISIONS.md) 完成一鍵初修第一版（拉出雲層、點主角後的裁切建議）的開發與自我驗收，Mac 與 iPad 都有。撰寫者 Claude，分支 `claude/friendly-murdock-ddc5bd`，基準 `19b0bd8`。使用者已核准提交並開 PR，合併與安裝尚未核准。[規格與驗收結果](../superpowers/specs/2026-12-23-one-tap-clouds-and-crop.md)。
  - 入口預設關閉，要在設定打開「一鍵初修（試用）」。先預覽，按「套用」才寫入，一次復原即可回到原狀。
  - 完整測試 3,678 通過、43 跳過、0 失敗。最後修正強度的加減按鈕後，重跑 `AdjustmentUI`、`EditorCore`、`LumaHarborApp`、`LumaHarborIntegration` 四組：1,686 通過、30 跳過、0 失敗。Mac 與 iPad 模擬器 Release 建置 `PASS`。
  - Mac 隔離測試版與 iPad 模擬器操作 `PASS`，RAW 檔沒有改變。30 張照片的「修或不修」與試做相同。
  - 修改一個既有測試 `testPadEditorUsesSaveFailedCopyAndRawSafetyHint` 的程式碼定位字串，斷言不變。
  - 已知限制：改用 App 自己的預覽後，10 次點選有 7 次的裁切建議和試做不同，推薦是否合用要由使用者重新判斷。
  - [PR #148](https://github.com/unizalin/LumaHarbor/pull/148) 已開，尚未合併。Gemini 唯讀審查 `e74fc1f` 為 `FAIL`。確認的問題已逐項重現並修正，包含 iPad 拖曳裁切框會停住。清單見規格 9.0。
  - 修正後完整測試 3,690 通過、43 跳過、0 失敗。Mac 與 iPad 模擬器 Release 建置 `PASS`，iPad 模擬器操作 `PASS`。
  - Gemini 複審 `0975a65` 為 `PASS`，另列六項小問題。已修正兩項：重新分析期間調整滑桿會讓雲層一直關閉，以及一則不正確的說明。修正後完整測試 3,693 項通過、43 項略過、0 項失敗，這兩項沒有再送審。
  - `NOT RUN`：修正後的 Mac 操作、旁白、iPad 實機、至少 20 張新照片的使用者判斷、速度量測、Mac 的「按住看原圖」與拖曳強度滑桿。Codex 沒有額度，未參與審查。
- 2026-12-23 11:28 從 `3cf1993`（產品程式碼與 `42c261f` 相同）建置、簽署並安裝實體 iPad 正式版 0.3.2（8），取代 `a28e513` 建置的 0.3.1（7）。使用者已核准。描述檔 2026-12-30 03:24 UTC 到期。
  - 簽署的 Release 建置、簽章、隱私掃描、模型比對、覆蓋安裝、版本讀回與啟動均 `PASS`。
  - 安裝前已備份 App 資料，資料庫 `integrity_check` 為 `ok`。安裝後 515 個檔案完全相同。啟動後仍是 9 個圖庫、323 筆照片、3 筆色標，只有 10 筆照片的最後看到時間因掃描而更新。
  - 使用者實機操作：調整曝光後立刻評分，重新開啟照片與 App 後兩者都保留，`PASS`。手動操作很難碰到毫秒內的衝突，那部分由自動測試驗證。
  - `SKIPPED`：來源重新連接（PR #111）、預設集匯入（沒有預設集）、備份匯出。
  - `NOT RUN`：備份還原。外部來源資料夾內的修圖檔沒有比對。
- 2026-12-23 11:15 從 `42c261f` 建置並安裝 Mac 正式版 0.3.2（8），取代 `eadfa7a` 版。使用者已核准，並在安裝前自行關閉 App。
  - 建置、簽章、隱私掃描、模型與檔案清單比對、安裝後逐檔比對、版本讀回與啟動均 `PASS`。執行檔 SHA-256 開頭為 `138b66bd08957eff`。
  - 安裝前已備份 App 內的資料並核對雜湊。更新前後同為 5 個圖庫、154 筆照片，資料庫 `quick_check` 為 `ok`。在線的 1 個圖庫修圖檔雜湊不變，其餘 4 個圖庫離線，未檢查。
  - `NOT RUN`：新修正在正式 App 的實際操作、iPad 更新。
- 2026-12-23 依 [D-053](DECISIONS.md) 完成 iPad 共用寫入鎖（[報告](../testing/reports/2026-12-23-ipad-sidecar-write-lock.md)）。使用者核准後以 merge commit 合併 [PR #145](https://github.com/unizalin/LumaHarbor/pull/145)。撰寫者 Claude。
  - Muse 審查 `7efedca` 為 `FAIL`：遲到的評分會寫回已刪除的虛擬副本。已重現並修正，Mac 上的修圖與快照也有相同問題，一併修正。修正後全部測試 3,628 通過、43 跳過、0 失敗，iPad 模擬器 Debug 建置 `PASS`，Gemini 與 Muse 複審 `PASS`。
  - `NOT RUN`：Codex 審查、實體 iPad、外接磁碟、真實 RAW。
- 2026-12-23 10:12 從 `eadfa7a` 建置並安裝 Mac 正式版 0.3.2（8），取代 `3d7839e` 版。使用者已核准，安裝前 App 沒有執行。
  - 建置、簽章、隱私掃描、模型與檔案清單比對、安裝後逐檔比對、版本讀回與啟動均 `PASS`。執行檔 SHA-256 開頭為 `0f8e71049cd20558`。
  - 安裝前已備份 App 內的資料並核對雜湊。更新前後同為 5 個圖庫、154 筆照片，資料庫 `quick_check` 為 `ok`。在線的 1 個圖庫修圖檔雜湊不變，其餘 4 個圖庫離線，未檢查。
  - `NOT RUN`：新功能在正式 App 的實際操作、iPad 更新。
- 2026-12-23 使用者核准，以 merge commit 依序合併 PR #139 至 #143。合併後的程式碼與測過的 `4bcd36a` 完全相同。
- 2026-12-23 依 [D-052](DECISIONS.md) 完成七項規則的開發（[報告](../testing/reports/2026-12-23-user-rules.md)）。撰寫者 Claude。
  - 三個產品分支與一個重現測試分支。合在一起測試 3,621 通過、44 跳過、0 失敗，iPad 模擬器 Debug 建置 `PASS`。Gemini 審查四個分支皆 `PASS`。
  - iPad 評分與存檔互相覆蓋已重現，修正見上方 D-053。
  - `NOT RUN`：Codex 與 Muse 審查、實體 iPad、實際插拔外接磁碟、真實 RAW。
- 2026-12-23 06:15 從 `3d7839e` 建置並安裝 Mac 正式版 0.3.2（8），取代 `39179e3` 版。使用者已自行關閉 App 並核准安裝。
  - 建置、簽章、隱私掃描、模型與檔案清單比對、安裝後逐檔比對、版本讀回與啟動均 `PASS`。執行檔 SHA-256 開頭為 `e1f9eb541efb624e`。
  - 安裝前已備份 App 內的資料並核對雜湊。更新前後同為 5 個圖庫、154 筆照片，資料庫 `quick_check` 為 `ok`。在線的 1 個圖庫修圖檔雜湊不變，其餘 4 個圖庫離線，未檢查。
  - `NOT RUN`：新功能在正式 App 的實際操作、iPad 更新。
- 2026-12-23 使用者核准，以 merge commit 依序合併 [PR #131](https://github.com/unizalin/LumaHarbor/pull/131)（B4-04）、[PR #132](https://github.com/unizalin/LumaHarbor/pull/132)（B3-05 第二部分）與 [PR #135](https://github.com/unizalin/LumaHarbor/pull/135)（B4-05）。
  - 合併前先在本機組出相同內容並測試：3,597 通過、43 跳過、0 失敗，iPad 模擬器 Debug 建置 `PASS`。合併後的 main 與測過的內容完全相同。
  - `NOT RUN`：Codex 複查、Muse 審查、外接磁碟於存檔中拔除、實體 iPad、真實 RAW。
- 2026-12-23 04:39 夜間執行收尾（[D-051](DECISIONS.md)）。以下是當時的狀態，後續合併與安裝見上方兩項。
  - B4-05 虛擬副本已完成，[PR #135](https://github.com/unizalin/LumaHarbor/pull/135) 等使用者決定，不合併。完整測試 3,553 通過、42 跳過、0 失敗。Gemini 第一、二輪 `FAIL`，第三輪 `PASS`。
  - PR #131、#132、#135 合在一起測試：3,597 通過、43 跳過、0 失敗，iPad 模擬器 Debug 建置 `PASS`，沒有衝突。
  - 強制結束測試（5,000 張合成照片，首次掃描中 `kill -9`，再重掃）：main 三輪都遺失 3 張照片的編號、評分與修圖，加上 PR #131 後三輪都完整保留。
  - `c113446` 的 Mac 正式版已建好，簽章、隱私掃描、模型與檔案清單比對 `PASS`。前一版 `364b46d` 在隔離環境啟動正常，載入 5,000 張合成照片，沒有開啟正式圖庫。兩版的產品行為相同。
  - Mac 安裝 `BLOCKED`：使用者的 LumaHarbor 仍在執行，不強制結束。已安裝的仍是 `39179e3`，0.3.2（8）。iPad 未更新。
- 2026-12-23 修正不穩定的測試 `testSelectedSourcePriorityIsHonoredThroughScanLibraries`。撰寫者 Claude。
  - 它在 main 約 200 次失敗 1 次，原因是測試沒有等選取的來源進入排隊，又同時放行兩個位置。B3-04 當時的那次失敗就是這個原因，不是電腦過載。
  - 改為等排隊內容正確、只放行一個位置，再檢查先後。連續 200 次 0 失敗。把優先順序弄壞時測試會失敗。完整測試 3,537 通過、42 跳過、0 失敗。Gemini 第一輪 `PASS`，第二輪 `FAIL`（其他來源較晚記錄時會誤報），第三輪 `PASS`。
  - 產品行為不變，只把 `scanCoordinator` 從 `private` 改為模組內可見。`NOT RUN`：Codex 複查。
- 2026-12-23 完成 B4-02 掃描期間的索引內容（[報告](../testing/reports/2026-12-23-b4-02.md)）。撰寫者 Claude 子代理。
  - 掃描讀過照片後、寫入索引前，使用者改的評分、旗標、關鍵字與編輯標記不再被舊資料蓋回。讀不到的修圖檔保留上次已知的標記。讀取失敗或逾時的照片不再從圖庫消失，真正刪除的檔案仍會移除。只改索引與記憶體內容，不寫入修圖檔、對照檔或 XMP。
  - 10 個新測試中 8 個在舊程式失敗。完整測試 3,537 通過、42 跳過、0 失敗。iPad 模擬器 Debug 建置 `PASS`。2 萬張重掃沒有變慢（7.8 → 7.3 秒，差異應為系統負載）。Gemini 第一輪 `PASS`。
  - 已知限制：檔案同時被搬移又讀不到時，舊紀錄仍會移除。`NOT RUN`：真實雲端資料夾逾時、外接磁碟、實體 iPad、Codex 複查。
- 2026-12-23 等使用者決定：[PR #131](https://github.com/unizalin/LumaHarbor/pull/131)（掃描中斷後保留照片編號）與 [PR #132](https://github.com/unizalin/LumaHarbor/pull/132)（存檔中的修改）。兩者都已通過測試與 Gemini 審查，因涉及照片身分與寫入時機而不合併。其他需要決定規則的項目見[決定清單](../testing/reports/2026-12-23-user-decisions.md)。
- 2026-12-23 完成 B3-05 第一部分：批次同步與快照提示。撰寫者 Claude（子代理與主對話）。
  - 選多張照片時，拖住滑桿停 2 秒再繼續拖，放開後其他照片會得到最後的數值；修改前停在暫停時的數值。這樣的拖曳算兩步批次，每次復原同時還原所有照片。暫停期間選取有變動時，後續拖曳不再同步。
  - Mac 快照寫入失敗時顯示既有的存檔失敗提示；修改前沒有任何提示。寫入順序與離開行為不變。
  - 併入 main 後完整測試 3,527 通過、42 跳過、0 失敗。iPad 模擬器 Debug 建置 `PASS`。Gemini 兩輪 `PASS`。
  - 已知限制：建立快照後立刻返回圖庫，提示可能到下次開啟照片才出現。`NOT RUN`：實際滑桿拖曳、提示的實際畫面、iPad 協調器單元測試、實體 iPad、Codex 複查。
  - 第二部分（存檔寫入中復原、載入下一張時的修改）屬資料一致性，另開 PR 等使用者決定。
- 2026-12-23 完成 B2-07 十萬筆壓力測試（[報告](../testing/reports/2026-12-23-b2-07.md)）。撰寫者 Claude 主對話。
  - 十萬筆合成照片：四種排序完整載入 0.25 至 0.32 秒，全選 17 ms，切換來源後記憶體由 231 回到 47 MiB。首次掃描約 46 秒，重掃約 32 秒。
  - 找到並修正一個記憶體問題：照片檢查完後，30 秒逾時計時器沒有取消。修正後重掃的記憶體峰值 900 → 557 MiB，掃描結束後 781 → 542 MiB（各 1 輪）。首次掃描峰值約 850 MiB，沒有下降。
  - 已知限制：掃描十萬張時主執行緒每次合併約占 0.5 秒，格狀畫面最長 5.7 秒沒有更新。
  - 併入 main 後完整測試 3516 通過、42 跳過、0 失敗。iPad 模擬器 Debug 建置 `PASS`。Gemini 第一輪 `FAIL`（記憶體說明錯誤，因此找到上述問題），第二輪 `PASS`。`NOT RUN`：數小時長時間使用、十萬筆縮圖、真實 RAW、外接磁碟、實體 iPad、Codex 複查。
- 2026-12-23 完成 B3-02 預覽畫質與裁切工具。撰寫者 Claude（子代理與主對話）。
  - 進入或離開裁切工具時會重畫，裁切框不再疊在已裁切的畫面上。切換比較模式後會補上高畫質畫面。高畫質畫面因無變化的操作、建立快照或滑過預設而作廢時，會重新要求，不再停在草稿畫質。拖曳 30 次更新仍是 30 個互動畫面加 1 個高畫質畫面。
  - 併入 main 後完整測試 3,515 通過、42 跳過、0 失敗。iPad 模擬器 Debug 建置 `PASS`。Gemini 前三輪 `FAIL`（滑過預設時的其他路徑仍會停在草稿），改正根因後第四輪 `PASS`。
  - 已知限制：天空遮罩偵測剛完成的極短時間內滑過無變化的預設，可能不會更新遮罩畫面（既有行為）。`NOT RUN`：Mac 與 iPad 的實際畫面、真實 RAW 時序、Codex 複查。
- 2026-12-23 完成 B3-04 畫布拖曳復原。撰寫者 Claude 子代理。
  - 裁切、線性與放射漸層、汙點修復、舊版筆刷與 iPad 進階遮罩共 8 種畫布拖曳，一次拖曳只留一步復原。修改前每次指標移動都留一步，拖曳 120 次更新就會把先前的復原紀錄擠出 100 步上限。拖曳中的數值照舊立即進入自動儲存。
  - 行為差異：按下控制點但沒有移動，只選取，不再產生修改。
  - 併入 main 後完整測試 3,496 通過、42 跳過、0 失敗。iPad 模擬器 Debug 建置 `PASS`。Gemini 第一輪 `PASS`。同一版程式先前一次執行有 1 個掃描排程測試失敗，當時同時執行多項重工作；重跑通過。
  - `NOT RUN`：iPad 裁切的互動測試（只有原始碼檢查與建置）、實體 iPad 觸控、雙指同時拖曳、實際拖曳影格率、Codex 複查。
- 2026-12-23 完成 B4-03 照片對照檔保護。撰寫者 Claude 子代理。
  - 掃描遇到較新版本或讀不到的 `library.json` 時，在寫入任何資料前停止，檔案逐位元組不變，原有照片、修圖與評分保留；原因排除後重掃沿用原本的照片編號。寫入對照檔時也拒絕覆蓋較新或讀不到的檔案。只增加拒絕條件，不改格式與寫入順序。Mac 掃描失敗後，進度圈會停止。
  - 修改前測試重現：來源短暫消失後重掃，評分由 4 變 0、曝光由 1.5 變 0。11 個新測試中 7 個在舊程式失敗。
  - 完整測試 3,478 通過、42 跳過、0 失敗。iPad 模擬器 Debug 建置 `PASS`。Gemini 第一輪 `PASS`。
  - 仍未解決：對照檔損壞時仍會隔離並重建，照片取得新編號，修圖紀錄會失去連結（另列為需使用者決定的項目）。訊息沿用既有文字，權限錯誤會顯示磁碟無法使用。`NOT RUN`：真實外接磁碟、實體 iPad、提示視窗的實際畫面、Codex 複查。
- 2026-12-23 完成 B2-05 合併圖庫更新（[報告](../testing/reports/2026-12-23-b2-05.md)），B2-06 依量測保留現況。撰寫者 Claude 子代理。
  - 掃描更新不再取消同一個查詢，而是等它完成後補查一次；篩選、排序、搜尋、來源切換與使用者修改仍立即重新查詢。掃描結果分批合併，較舊的批次不會蓋掉使用者剛改的評分與標籤。
  - 前後對照（Mac M4 Release，2 萬張合成資料，中位數）：重掃時清除篩選到第一頁 30.3 秒 → 0.7 ms，主執行緒運算 43.5 → 3.5 秒，首次掃描格狀畫面最長停頓 25.2 → 0.8 秒，重建次數 626 → 43。這些數字在 B2-04 合併前量得。
  - B2-06 保留現況：5 萬筆全選 7.8 ms、整段範圍選取 8.2 ms、返回位置 0.3 ms，沒有值得修改的瓶頸。
  - 併入 main 後完整測試 3,467 通過、42 跳過、0 失敗。iPad 模擬器 Debug 建置 `PASS`。Gemini 第一輪 `FAIL`（比較畫面改評分會被舊批次蓋回），修正後第二輪 `PASS`。
  - 已知限制：2 萬張時單次合併仍佔主執行緒約 80 ms；尚未合併的照片，編輯標記會晚一點顯示。`NOT RUN`：切換來源後舊的重新載入才返回、真實 RAW、外接磁碟、實際捲動、實體 iPad、Codex 複查。
- 2026-12-23 完成 B2-04 掃描比對與排序加速（[報告](../testing/reports/2026-12-23-b2-04.md)）。撰寫者 Claude 子代理。不改資料庫結構、索引、對照檔格式、寫入順序與掃描階段。
  - 前後對照（Mac M4 Release，合成資料，中位數）：2 萬張重掃 33.7 → 6.9 秒，首次掃描 24.8 → 7.1 秒。5 萬筆完整載入：日期遞增 1,345 → 123 ms，名稱遞增 1,462 → 115 ms，名稱遞減 5,657 → 139 ms，日期遞減維持 110 ms。
  - 結果與舊演算法相同：掃描比對用 600 組固定亂數、每組 60 步對照；查詢用 6 種範圍、14 種篩選、4 種排序對照。
  - 併入 main 後完整測試 3,443 通過、42 跳過、0 失敗。iPad 模擬器 Debug 建置 `PASS`。Gemini 第一輪 `PASS`。
  - 已知限制：名稱排序加上篩選或資料夾範圍仍是舊速度；切換門檻附近的來源最多慢約 1.5 ms；首次掃描的對照表插入仍需搬移陣列。`NOT RUN`：5 萬個實際檔案、真實 RAW、外接或網路磁碟、實體 iPad、Codex 複查。
- 2026-12-23 完成 B2-02 影像量測與 B2-03 縮圖並行上限（[量測](../testing/reports/2026-12-23-b2-02.md)、[修改](../testing/reports/2026-12-23-b2-03.md)）。撰寫者 Claude 子代理。
  - 縮圖同時最多產生 2 張，先到先做。已有快取的縮圖不排隊，取消的要求立刻離開。Mac 的縮圖改用獨立的繪圖環境，編輯與匯出不必等縮圖。縮圖內容逐位元組不變。
  - 前後對照（Mac M4 Release，2,400 萬像素合成 DNG，5 輪中位數）：縮圖載入時開照片 501 → 94 ms，拖曳最慢一格 245 → 16 ms，捲動停下後整頁完成 818 → 671 ms，只載縮圖的記憶體峰值 1,278 → 863 MB。代價是一次要求 240 張時總時間多 6%。
  - 完整測試 3,436 通過、42 跳過、0 失敗。iPad 模擬器 Debug 建置 `PASS`。Gemini 第一輪 `FAIL`（取消的時間差、舊測試失去效力），修正後第二輪 `PASS`。
  - iPad 共用同一上限，但仍與編輯畫面共用繪圖環境。`NOT RUN`：實體 iPad、真實壓縮 RAW、實際視窗捲動、低記憶體 Mac、Codex 複查。
- 2026-12-23 完成 B2-01 圖庫量測（[報告](../testing/reports/2026-12-23-b2-01.md)），只加測試與報告，不改產品。Mac Release，1,000 至 50,000 筆合成資料。
  - 掃描時清除篩選，2 萬張要等 30.5 秒才看到第一批，因為每批掃描結果都會取消進行中的查詢。2 萬張重掃共 36.7 秒，其中 25.8 秒花在逐張比對身分。三種排序每頁都重新排序，5 萬筆完整載入 1.3 至 5.6 秒。這些由 B2-04、B2-05 處理。
  - 全選、範圍選取、返回位置與切換來源沒有值得修正的瓶頸。
  - 完整測試 3,424 通過、34 跳過、0 失敗。Gemini 前兩輪 `FAIL`（量測可能提早結束），修正後第三輪 `PASS`。公布的數字取自修正前的版本，重建次數與發布次數證實當時沒有提早結束。
  - `NOT RUN`：5 萬個實際檔案、真實 RAW 解碼、外接磁碟、畫面繪製與捲動、iPad。
- 2026-12-23 將存檔演練測試併入主線（`LH-SAVE-DRILL-01`）。測試由 Gemini 撰寫，Claude 修正安全問題後執行：測試映像檔沒掛載成功時不再寫入真正的磁碟、填充上限 32 MB、卸載失敗會回報、只中斷自己的子程序。以 `LUMAHARBOR_SAVE_DRILL=1` 才會執行。
  - 開啟後執行兩次，每次 3 通過、1 跳過（子程序入口）、0 失敗。確認磁碟真的寫滿（errno 28），舊修圖檔與 RAW 逐位元組不變，騰出空間後可再存檔。每次中斷 40 輪都留下完整的舊版或新版。
  - 沒有觀察到寫到一半的暫存檔，因此不宣稱涵蓋。斷電、測試程序本身當掉、iPad 的存檔路徑未驗。映像檔若已連接但掛載失敗，可能不會自動卸載。
  - 完整測試 3,424 通過、29 跳過（原 25 項加這 4 項）、0 失敗。iPad 模擬器 Debug 建置 `PASS`。未參與撰寫的 Claude 代理唯讀審查 `PASS`。Codex 複查與 `dev-flow` 正式結案 `NOT RUN`（Codex 額度用完）。

- 2026-12-22 降噪的明度與色彩改為各自作用（[PR #120](https://github.com/unizalin/LumaHarbor/pull/120)，`f203d17`，方案經使用者同意）。撰寫者 Claude。
  - 原本兩個滑桿會平均成同一個強度，低值反而讓雜訊變多，約 40 以上不再變化。現在 0 到 100 越拉越平滑。兩個都是 50 時，三張高 ISO 實拍（ISO 3200、12800、20000，中央 2,048 像素方塊）的新舊結果完全相同。
  - 已存的修圖維持原本效果，改動任一降噪數值後才換成新算法。同步、貼上、批次復原與預設集只有在四個降噪值都與舊修圖相同時才沿用舊算法。局部遮罩的降噪與介面不變。
  - 先前存好的預設集沒有版本標記，套用時使用新算法。舊版 iPad App 不認得這個標記，同一張照片在兩端的降噪效果可能不同，存檔後標記也會消失。
  - Gemini 第一輪 `FAIL`（批次復原會把後來的調整退回舊算法、透明邊緣數值錯誤、測試不足），修正後第二輪 `PASS`，之後只改一處註解。 Codex 複查 `NOT RUN`。
  - 完整測試 3,449 項，3,424 通過、25 跳過、0 失敗。iPad 模擬器 Debug 建置 `PASS`。
  - `NOT RUN`：實體 iPad 的速度與效果、預覽與匯出的降噪像素比對。實拍比對在修正透明邊緣之前執行，之後以合成影像測試。
- 2026-12-22 使用者在 Mac 正式 App（`39179e3`）試用由新到舊排序、調整後立刻離開、重開後保存，三項均回報沒有問題。
- 2026-12-22 從 `39179e3` 建置並安裝 Mac 正式版，取代同日稍早的 `10c74ce` 版。建置、簽章、隱私掃描、模型比對、安裝後逐檔比對、版本讀回與啟動均 `PASS`。安裝前已備份 App 內的資料，更新前後同為 5 個圖庫、154 筆照片，App 內的資料檔與在線圖庫的修圖檔雜湊不變。使用者在正式 App 確認檢視面板的新版面沒有問題。
- 2026-12-22 以 merge commit 合併 [PR #118](https://github.com/unizalin/LumaHarbor/pull/118)（`39179e3`）：Mac 檢視面板拖窄後維持同一種版面。使用者先確認草圖才開發。撰寫者 Claude。
  - 五個分頁平分面板寬度，280 至 420 點都看得到。原本可用寬度不足時會換成最小 112 點的按鈕，後面的分頁被切掉。
  - 滑桿名稱放得下就維持一行，拖窄時內容縮排由 44 點收到 0。直方圖標題不再重複。
  - 預設集從頂端開始，搜尋與套用模式固定，只有清單捲動。幾何調整與局部調整拿掉重複標題與群組選單，標題列的「調整動作」在這兩頁可以使用。加入最愛改到「調整」分頁操作。
  - Gemini 前兩輪 `FAIL`（標題列按鈕被擠出、局部調整失去重設入口、測試過弱、一項舊測試未同步），修正後第三輪 `PASS`。Codex 複查 `NOT RUN`。
  - 完整測試 3,430 項，3,405 通過、25 跳過、0 失敗。跳過為 16 項私人 RAW、3 項私人 XMP、6 項選配效能。測試在提交前執行，檔案雜湊與 `0363ce4` 相同。版面測試另以繁體中文、英文、德文執行，德文因名稱較長略過滑桿單行一項。iPad 模擬器 Debug 建置 `PASS`，iPad 版面未改。
- 2026-12-22 合併僅文件的 [PR #117](https://github.com/unizalin/LumaHarbor/pull/117)（`c50fde0`，更新本頁）。
- 2026-12-22 從 `10c74ce` 建置並安裝 Mac 正式版，取代同日稍早的 `4ed6a70` 版。建置、簽章、隱私掃描、模型比對、安裝後逐檔比對、版本讀回與啟動均 `PASS`。安裝前已備份 App 內的資料，更新前後同為 5 個圖庫、154 筆照片，App 內的資料檔雜湊不變。安裝時 4 個圖庫離線，唯一在線的圖庫沒有殘留暫存檔。正式 App 內的功能操作 `NOT RUN`。
- 2026-12-22 以 merge commit 合併 [PR #116](https://github.com/unizalin/LumaHarbor/pull/116)（`10c74ce`）：掃描圖庫時清除存檔中斷留下的暫存檔，並讓預設集錯誤依序顯示。撰寫者 Claude。
  - 只刪除檔名完全符合 LumaHarbor 圖庫索引或修圖檔暫存格式、屬於一般檔案、超過 24 小時的檔案。`.lumaharbor` 與 `edits` 若是符號連結則略過。清理在背景執行，掃描取消後停止，圖庫已移除則不執行。刪除不經過垃圾桶。
  - 預設集錯誤原本會被後到的錯誤直接取代。現在會留到使用者關閉，再顯示下一個。
  - Gemini 第一輪 `FAIL`，提出五項阻斷問題：四項已修正，一項以獨立的 SwiftUI 小程式實測未重現。第二輪 `PASS`。Codex 複查 `NOT RUN`。
  - 完整測試 3,426 項，3,401 通過、25 跳過、0 失敗。跳過為 16 項私人 RAW、3 項私人 XMP、6 項選配效能。測試在提交前執行，檔案雜湊與 `471928f` 相同。iPad 模擬器 Debug 建置 `PASS`。
  - Mac 隔離測試版（Release，合成照片）`PASS`：掃描後三個舊暫存檔已清除，剛產生的與檔名格式不符的各一個保留，RAW 雜湊不變。
  - `NOT RUN`：在 App 內操作連續兩個預設集錯誤、實體 iPad、大型外接或網路磁碟的清理時間。
- 2026-12-22 合併僅文件的 [PR #115](https://github.com/unizalin/LumaHarbor/pull/115)（`bd8c419`，更新本頁）。
- 2026-12-22 從 `4ed6a70` 建置並安裝 Mac 正式版。建置、簽章、隱私掃描、模型比對、安裝後逐檔比對、版本讀回與啟動均 `PASS`。安裝前已備份 App 內的資料，更新前後同為 5 個圖庫、154 筆照片。正式 App 內的功能操作 `NOT RUN`。
- 2026-12-22 以 merge commit 合併 [PR #114](https://github.com/unizalin/LumaHarbor/pull/114)（`4ed6a70`）：Mac 存檔失敗時會跳出說明，不再只有狀態圖示。撰寫者 Claude。
  - 原因是外層的「加入為新來源」確認框擋住了編輯畫面內的提示。預設集匯出錯誤也因疊了兩個提示而被擋住，一併修正。
  - Gemini 第一輪 `FAIL`（測試沒有掛載真正的主畫面、預設集提示衝突），修正後第二輪 `PASS`。Codex 複查 `NOT RUN`。
  - 完整測試 3,417 項，3,373 通過、44 跳過、0 失敗。跳過為 19 項需要天空模型、16 項私人 RAW、3 項私人 XMP、6 項選配效能。測試在提交前執行，檔案雜湊與 `785beb9` 相同。
  - Mac 隔離測試版（Debug，合成資料，寫滿的測試磁碟）`PASS`：自動存檔失敗的說明、說明關閉與開啟時結束 App 都只出現一個警告。手動存檔、切換照片、騰出空間後再存檔只在第一版修正測過。
  - `NOT RUN`：在 App 內操作預設集匯出錯誤與「加入為新來源」確認框、實體 iPad（畫面另外實作，本次未改）。
- 2026-12-22 完成磁碟寫滿與存檔中斷演練（`LH-SAVE-DRILL-01`，基準 `f788565`，只用合成資料）。測試由 Gemini 撰寫、Claude 執行，4 項全數 `PASS`。Codex 複查與驗證待補，任務尚未結案。
  - 磁碟寫滿：舊的修圖檔與 RAW 逐位元組不變，新的調整留在記憶體，騰出空間後可以存檔。
  - 強制中斷 40 次：每次重開都讀到完整的舊版或新版。29 次留下暫存檔，已由 PR #116 處理。
  - 測試檔未提交、未合併，保留在本機工作樹 `gemini/save-durability-drill`。
- 2026-12-22 合併僅文件的 [PR #112](https://github.com/unizalin/LumaHarbor/pull/112)（`fe89c39`，更新本頁）與 [PR #113](https://github.com/unizalin/LumaHarbor/pull/113)（`f788565`，收錄九份方案 B 文件）。
- 2026-12-22 以 merge commit 合併 [PR #111](https://github.com/unizalin/LumaHarbor/pull/111)（`c4d4aa2`）：修正 iPad 多個按下沒有作用的檔案操作。撰寫者 Claude。
  - 預設集匯入、備份還原與備份匯出沒有反應，原因是同一畫面與上層畫面掛了多個檔案選擇器。改為各自獨立。備份還原上限由 10 MB 改為 64 MB，讀檔移出主執行緒，Mac 的備份讀取共用同一上限檢查。
  - 來源「重新連接…」會忽略選好的資料夾，選錯時也沒有提示。現在會先關閉來源視窗再連接並顯示結果，連接期間持有資料夾存取權。
  - Gemini 第一輪 `FAIL`（主執行緒讀取大型備份），修正後第二至四輪 `PASS`。第四輪之後只加嚴兩項測試，未複審，App 程式碼與受審版本相同。
  - 受驗提交 `94bdc9a`：完整測試 3,413 項，3,388 通過、25 跳過、0 失敗。跳過為 16 項私人 RAW、3 項私人 XMP、6 項選配效能。iPad 模擬器 Debug 建置 `PASS`。
  - iPad 模擬器（iPad Pro 11 吋 M5，直向，合成資料）`PASS`：XMP 預設集匯入、選錯檔案的提示、還原 12 MB 備份、重新連接選錯與選對資料夾。備份匯出、匯出照片存到「檔案」、取消匯入後再還原，只在第一個提交 `476e4b2` 測過。
  - `NOT RUN`：實體 iPad（模擬器不限制資料夾存取，重新連接必須實機確認）、雲端檔案來源、照片重新連結、寬畫面固定側欄的重新連接、Mac 介面操作、Release 建置與安裝。
- 2026-12-22 以 merge commit 合併 [PR #110](https://github.com/unizalin/LumaHarbor/pull/110)（`f27c16a`），升版為 0.3.2（8），只改版本號。撰寫者 Claude，未送獨立審查。
  - 受驗提交 `0094c42`：完整測試 3,407 項，3,382 通過、25 跳過、0 失敗。跳過為 16 項私人 RAW、3 項私人 XMP、6 項選配效能。iPad 模擬器 Debug 建置 `PASS`。
  - Mac 正式版打包、簽章、隱私掃描、模型比對、安裝、版本讀回與啟動均 `PASS`。安裝前已備份 App 內的資料，更新前後同為 5 個圖庫、154 筆照片。
  - `NOT RUN`：0.3.2（8）的實體滑鼠或觸控板拖曳、iPad Release 建置與安裝、公證。
- 2026-12-22 從 `a28e513` 建置並安裝實體 iPad 簽章 Release（由另一個 Claude 工作階段執行）。安裝、版本讀回與啟動 `PASS`，安裝前後同為 9 個圖庫、323 張照片、3 個色標。實機功能操作 `NOT RUN`。
- 2026-12-22 以 merge commit 合併 [PR #109](https://github.com/unizalin/LumaHarbor/pull/109)（`a28e513`）：Mac 拖寬右側檢視面板不再當機。原因是把手用自己的座標計算距離，寬度因此來回跳，最後被 AppKit 中止。改用固定的全域座標。撰寫者 Claude，Gemini 審查 `a12263c` 為 `PASS`，之後的 `f910a31` 只改測試，未複審。
  - 工具送出的拖曳在五個分頁均 `PASS`。使用者另在隔離的 0.3.1（7）測試版拖曳，回報正常，但沒有記錄次數、速度與是否在「幾何調整」分頁。其他視窗大小 `NOT RUN`。
- 2026-12-22 以 merge commit 合併 [PR #106](https://github.com/unizalin/LumaHarbor/pull/106)（`30510d3`）：結束 Mac App 或離開 iPad App 前，先存好未寫入的調整與快照。原本在 700 ms 自動存檔前離開，會遺失最後一次修改，Mac 0.3.1（7）已重現。
  - 重疊的存檔要求改為共用一次寫入。Mac 存檔失敗時會先詢問，iPad 不會在進入背景時重試已失敗的存檔。檔案格式與自動存檔時間不變。
  - 撰寫者 Claude。Gemini 第一輪 `FAIL`（漏掉快照、重疊存檔誤報失敗等），修正並補測試後第二輪 `PASS`，審查範圍為 `7b0436f..f4b8073`。併入 PR #107 後的合併版未再送獨立審查。
  - 受驗提交 `d42cfd6`：完整測試 3,405 項，3,380 通過、25 跳過、0 失敗。跳過為 16 項私人 RAW、3 項私人 XMP、6 項選配效能。Mac Release 與 iPad 模擬器 Debug 建置 `PASS`。
  - iPad 模擬器（iPad Pro 11 吋 M5，iOS 26.5）`PASS`：開啟 RAW 並複製到 iPad、調整曝光後立刻回主畫面仍有存檔。Mac 隔離測試版 `PASS`：建立快照後立刻結束仍有存檔。
  - `NOT RUN`：實體 iPad、iPad Release 建置、Mac 存檔失敗提醒是否移到最前面、最終版在 Mac 介面操作「調整後立刻結束」（第一版已通過，自動測試涵蓋最終版）、結束時正在進行的批次同步與評分寫入。
- 2026-12-22 以 merge commit 合併 [PR #107](https://github.com/unizalin/LumaHarbor/pull/107)（`d2c5843`）：iPad「開啟 RAW…」按下沒有反應，原因是同一畫面掛了兩個檔案選擇器。改為共用一個，並補回歸測試。撰寫者 Claude。模擬器上原地編輯、複製、重新連結與加入來源均 `PASS`。實體 iPad 與獨立審查 `NOT RUN`。
- 2026-12-22 從 `ea4a0df` 建置並安裝 Mac 與實體 iPad 0.3.1（7）。建置、簽章、隱私掃描、模型比對、安裝、版本讀回與啟動均 `PASS`。安裝前已備份兩端 App 內的資料。更新後兩端的圖庫、照片與色標筆數均不變。iPad 另有獨立的 031 QA 測試版，更新為 0.3.1（9），描述檔 2026-12-27 12:58 UTC 到期。
- 2026-12-22 以 merge commit 合併 [PR #103](https://github.com/unizalin/LumaHarbor/pull/103)（0.3.1（7），`1e11c59`），共三個提交。資料庫格式不變。完整測試 3,392 項，3,367 通過、25 跳過、0 失敗。跳過為 16 項私人 RAW、3 項私人 XMP、6 項選配效能。
  - `afb4f56`：重建索引時保護原地色標、天空遮罩按需準備、比較畫面重用已驗證遮罩、iPad 匯出保留狀態。撰寫者 Codex，Gemini、GPT-6.2 Sol 與 Muse 審查通過，Claude 限定終驗。
  - `2994651`：減少天空遮罩誤選前景，減少偵測期間的工具列與面板更新。撰寫者 Codex，Gemini 與 GPT-6.2 Sol 審查通過，Claude 限定終驗，`LH-031-SKY-FIX` 與 `LH-031-MAC-INTEGRATE` 均為 VERIFIED。測試版 5 次量測，點選天空至遮罩完成的主執行緒最長間隔 88.5 ms，正式 build 7 未直接計時。
  - `ea4a0df`：由新到舊的日期分頁改用現有索引。5 萬筆合成資料在 Mac 完整載入，Debug 中位數由 4,967.5 ms 降至 169.8 ms，Release 為 109.5 ms。撰寫者 Claude，Gemini 第一輪 `FAIL`（兩次查詢未共用快照），修正並補測試後第二輪 `PASS`。
  - `NOT RUN`：iPad 實機操作與計時、天空遮罩實拍品質、Mac 連續拖曳與畫面繪製計時、VoiceOver、跨裝置 XMP、公證。

- 2026-12-15 從 `df9800b` 建置並安裝 Mac 與實體 iPad 0.3.0（6），建置時以 `LUMAHARBOR_SKY_MODEL_DIR` 帶入已驗證的 DETR 模型。建置、簽章、隱私掃描、模型與來源逐檔比對一致、安裝、版本讀回與啟動均 `PASS`。
- 2026-12-15 以 merge commit 合併 [PR #101](https://github.com/unizalin/LumaHarbor/pull/101)（W3-2 AI 天空 B，`df9800b`，[報告](../testing/reports/2026-12-14-w3-2-ai-sky-b.md)）。撰寫者 Codex，Claude 完成第二輪驗證與第三輪修正。非同步天空遮罩來源、DETR 模型來源（不進 Git，建置時以 `LUMAHARBOR_SKY_MODEL_DIR` 或 `Vendor/Models/` 帶入）、粗遮罩快取、低信心第二次推論、導向濾波邊緣細化，預覽與匯出一致。agy 三輪審查，最後一輪無 blocker。完整 `swift test` 出碼 0，3,319 項，30 跳過、0 失敗；真模型合約測試 `PASS`。Mac M4 粗遮罩冷啟 p95 單次 217 ms、兩次推論 274 ms，皆低於 D-021 的 0.5 s；偵測中拖曳幀間隔 p95 23.8 ms（閒置 22.6 ms）。延後 2 項 should-fix：解碼中收到記憶體警告後仍會啟動偵測；與解碼選項不同的有遮罩快照比較時會重新偵測。`NOT RUN`：iPad 速度與記憶體、M1 Mac、實拍邊緣品質與難例集、ProRAW 自動鏡頭校正對齊、VoiceOver、模型網路下載。
- 2026-12-14 以 merge commit 合併 [PR #100](https://github.com/unizalin/LumaHarbor/pull/100)（W3 第 4 輪實機修正，`95169fb`，[報告](../testing/reports/2026-12-14-w3-device-fixes-2.md)），並從 `95169fb` 建置安裝 Mac 與實體 iPad 0.3.0（6），各步驟 `PASS`。Mac 從多張選取進入編輯器時數字鍵恢復套用整個選取範圍；iPad 比較改用原始觸點追蹤，手指數改變時重設基準不跳倍率；iPad 原地編輯在 XMP 無法讀寫時改存資料庫（SQLite v8 `in_place_color_label`）；Mac 色點 `AXHelp` 改為「色標：…」。完整 `swift test` 出碼 0，3,287 項，25 跳過、0 失敗；agy 第二輪無 blocker。延後 1 項 should-fix：原地色標 I/O 佇列為全域且不可取消。
- 2026-12-14 [PR #98](https://github.com/unizalin/LumaHarbor/pull/98)、[PR #99](https://github.com/unizalin/LumaHarbor/pull/99) 更新本頁並新增 [D-021](DECISIONS.md#d-021--w3-2-ai-天空-b背景偵測速度上限與模型來源)，記錄使用者接受 DETR 訓練資料權利。

- 2026-12-13 [PR #96](https://github.com/unizalin/LumaHarbor/pull/96) 複驗（[PR #97](https://github.com/unizalin/LumaHarbor/pull/97) 草稿，[報告](https://github.com/unizalin/LumaHarbor/blob/codex/w3-device-recheck/docs/testing/reports/2026-12-13-w3-device-recheck.md)），執行者 Codex App。`PASS`：兩端 RAW 冷開首幀前 1 次解碼、完整開圖 2 次，冷開 p95 Mac 334 ms、iPad 454 ms；Mac 原圖像素一致；Mac 注音格線數字鍵、欄位數字輸入與注音組字、按住數字鍵只寫一次；無障礙色標名稱。`FAIL`：Mac 從多張選取進入編輯器時數字鍵只改目前照片（相對第一輪驗收為回歸）；iPad 雙照比較在手指數改變時倍率跳動（抬一指 245%→242%、2→3→2 指、三指開始後抬一指）；Mac 純色標縮圖色點 `AXHelp` 讀到檔名。`BLOCKED`：iPad 原地編輯顯示「無法從 XMP 檔案讀取色標。」並停用色標控制。iPad 快速切換的跨組間隔超過 1 秒，Claude 判定為測試工具捲動造成的量測限制，不改產品程式。第 4 輪修正已派給 Codex（`codex/w3-device-fixes-2`）。
- 2026-12-13 從 `a54299b` 建置並安裝 Mac 與實體 iPad 0.3.0（6）。建置、簽章、隱私掃描、安裝與啟動均 `PASS`。
- 2026-12-13 以 merge commit 合併 [PR #96](https://github.com/unizalin/LumaHarbor/pull/96)（W3 實機驗收三項修正，`a54299b`，[報告](../testing/reports/2026-12-13-w3-device-fixes.md)）。撰寫者 Codex，三輪修正與三輪 agy 審查，最後一輪無 blocker。RAW 冷開將解碼快取身分正規化，首幀前 1 次、完整開圖 2 次，原始對照延後到開啟比較時才解碼；Mac 數字鍵改以實體鍵碼對應，文字輸入與組字時不攔截，按住只觸發一次；iPad 比較捏合結束後續拖沿用當下倍率。完整 `swift test` 出碼 0，3,264 項，3,239 通過、25 跳過、0 失敗。
- 2026-12-13 以 merge commit 合併 [PR #95](https://github.com/unizalin/LumaHarbor/pull/95)（W3-3 第一步：`EditorSession` 依 10 個 `MARK` 拆成擴充檔，主檔 2,409 → 619 行，不改行為，[報告](../testing/reports/2026-12-13-w3-3-editor-split.md)）與 [PR #94](https://github.com/unizalin/LumaHarbor/pull/94)（W3-1 與 W2-2 實機驗收報告，[報告](../testing/reports/2026-12-13-w3-1-device-acceptance.md)）。#94 的 3 項 `FAIL` 由 PR #96 處理；Lightroom Classic 色標雙向互通 `PASS`。
- 2026-12-13 [PR #93](https://github.com/unizalin/LumaHarbor/pull/93) 更新本頁至 `b548e18`。

- 2026-12-13 從 `b548e18` 建置並安裝。Mac：`Scripts/build-app-bundle.sh release` 出碼 0、`codesign --verify --deep --strict` `PASS`、隱私掃描 `PASS`、複製後 `diff -rq` 相同、啟動 `PASS`。iPad：簽章 Release 建置出碼 0、codesign `PASS`、隱私掃描 `PASS`、`devicectl` 安裝出碼 0、讀回 0.3.0（6）、啟動出碼 0。
- 2026-12-13 以 merge commit 合併 [PR #92](https://github.com/unizalin/LumaHarbor/pull/92)（W3-1 挑片流程，`b548e18`，[報告](../testing/reports/2026-12-12-w3-1-culling.md)）。撰寫者 Codex（`codex exec`）。色標（紅黃綠藍紫）存入圖庫索引（SQLite v6 欄位、v7 索引）與 XMP `xmp:Label`（Lightroom 名稱），未知標籤文字保留；Mac／iPad 設定、清除與篩選；雙照比較同步縮放平移。agy（`gemini-4-neon-high`，唯讀）審查找到 2 個 blocker（Mac 無修飾鍵數字快捷鍵吞掉文字框輸入，連帶修正既有 0–5 評分鍵；iPad 比較捏合結束後縮放跳回），Codex 修正並補測試；評分鍵改為套用整個選取。`NOT RUN`：Lightroom Classic 互通、Mac 實際按鍵、iPad 觸控、VoiceOver。
- 2026-12-13 以 merge commit 合併 [PR #91](https://github.com/unizalin/LumaHarbor/pull/91)（W2-2 後續，`c9d858d`，[報告](../testing/reports/2026-12-13-w2-2-followup.md)）。最後一位等待者取消時取消共用解碼並釋出材質化名額；取消的等待者立即返回；補錯誤重試、`removeAll()` 世代隔離與部分取消測試。
- 2026-12-13 以 merge commit 合併 [PR #90](https://github.com/unizalin/LumaHarbor/pull/90)（W2-2 RAW 冷開首幀，`c8479b3`，[報告](../testing/reports/2026-12-12-w2-2-raw-cold-open.md)）。測試先重現單次開圖重複解碼，改為同鍵共用進行中的解碼，像素不變。agy 審查無 blocker。實機首幀重測 `NOT RUN`。
- PR #90–#92 合併前，`origin/main` 加三個分支的合併結果跑完整 `swift test`，出碼 0、0 失敗；`git diff --check` 通過。
- 2026-12-12 以 merge commit 合併 [PR #89](https://github.com/unizalin/LumaHarbor/pull/89)（W1-6 實機量測與驗收補做，僅報告，`caebb80`，[報告](../testing/reports/2026-12-12-w1-6-device-measurement.md)）。執行者 Codex App。冷開至首幀 p95：Mac 472 ms、iPad 656 ms；iPad 曝光拖曳幀間隔 p95 57 ms；20,000 張圖庫篩選取樣峰值 934 MiB。ILCE-6400 固定小框由 Claude 依 W2-4 規格改判 `PASS`（交接提示預期寫錯）。
- 2026-12-12 以 merge commit 合併 [PR #87](https://github.com/unizalin/LumaHarbor/pull/87)（W2-4：Sony 對焦點疊加顯示，`b46dee1`，[報告](../testing/reports/2026-12-11-sony-focus-overlay.md)）。撰寫者 agy（`gemini-4-neon-high`，`--mode accept-edits`，僅放行唯讀工具與 `swift build`／`swift test`），Claude 驗證。`AdjustmentUI` 新增對焦點幾何、策略與疊加視圖：方向 1–8、裁切／旋轉／拉直投影與多邊形裁切、無框機身固定小框、顯示開關、放大至對焦點（放大時自動開啟顯示）、8 語系、VoiceOver。Muse 無 blocker，SF1、SF2、SF4、SF5、SF6 與兩項 NIT 已修；SF3 查證不需修。合入 `ad40bcf` 後完整 `swift test` 出碼 0，3,210 項，3,185 通過、25 跳過、0 失敗。新增的「對焦點在目前裁切範圍外」提示，中英文以外 6 語系為機器輔助翻譯。實拍比對與 Mac／iPad 目視 `NOT RUN`。
- 2026-12-12 以 merge commit 合併 [PR #86](https://github.com/unizalin/LumaHarbor/pull/86)（W2-3：裁切拖動數學 Mac／iPad 共用，`ad40bcf`，[報告](../testing/reports/2026-12-11-crop-math-shared.md)）。撰寫者 agy，Claude 驗證。`CropDragMath` 移到 `AdjustmentUI`，iPad 刪除 `PadCropDragMath` 改用共用版，鎖定比例以 Mac 主導軸規則為準；拖過固定角落改用有號距離，落到最小尺寸而非鏡射。Muse 無 blocker；Claude 新增單軸越過固定角落的釘住測試。合入 `afaeb8f` 後完整 `swift test` 出碼 0，3,167 項，3,142 通過、25 跳過、0 失敗。iPad 鎖定比例裁切手感目視 `NOT RUN`。
- 2026-12-12 以 merge commit 合併 [PR #85](https://github.com/unizalin/LumaHarbor/pull/85)（W2-1：AI 天空 A，`afaeb8f`，[報告](../testing/reports/2026-12-11-ai-sky-a.md)）。新增 `.sky` 遮罩種類（單獨或組合元件）、未知遮罩種類原樣保留、ProRAW／HEIC 內嵌天空遮罩讀取與 App 快取（記憶體 64 MiB、磁碟 256 MiB、單張 16 MP 上限，讀檔前驗證大小）、開照片時預熱、無天空時空遮罩與提示、天空遮罩隱藏羽化滑桿、8 語系與 VoiceOver。行為變更：套用「取代」預設集改為保留局部遮罩。agy 兩輪、Codex 一輪、Muse 一輪審查，均無 blocker。`4b90b07` 完整 `swift test` 出碼 0，3,155 項，3,130 通過、25 跳過、0 失敗。W3-2 前置：遮罩來源改非同步、空內嵌遮罩是否讓位給模型、128 門檻是否用於算圖。目視（真實 ProRAW 對齊、無天空提示、VoiceOver）`NOT RUN`；App 目前只收 RAW，HEIC 開檔待使用者決定。
- 2026-12-11 以 merge commit 合併 [PR #84](https://github.com/unizalin/LumaHarbor/pull/84)（Sony 對焦點讀取器補強，`14c1cdf`）：`Make` 必須完全等於 `SONY`、整數讀取不再因壞輸入中止、`FocusFrameSize` 異常只丟棄框尺寸、補邊界測試，`EditorSession` 新增 `focusLocationLoadsSettled` 取代固定 100 ms 等待。agy 無 blocker。完整 `swift test` 出碼 0，3,059 通過、25 跳過、0 失敗；本機 ILCE-7CM2 168 張私有樣本 `PASS`。

- 2026-12-11 以 merge commit 合併 [PR #82](https://github.com/unizalin/LumaHarbor/pull/82)（W1-4：Sony 對焦點 F1 讀取器，D-019，`d2261cd`，[報告](../testing/reports/2026-12-11-sony-focus-reader.md)）。新增 `RawProcessingCore/Decoding/SonyFocusLocationReader.swift`，唯讀讀取 `0x2027` 與 `0x2037`，任何檢查失敗回傳 `nil`，結果只存記憶體快取。`EditorSession` 新增 `focusLocation`，開照片時背景讀取。不接 UI、不改索引 schema。受驗提交 `e48ac01` 完整 `swift test` 出碼 0，3,077 項，3,052 通過、25 跳過（新增 1 項為需環境變數的私有樣本測試）、0 失敗。本機實拍 ILCE-7CM2 707 張中 706 張讀到值（1 張全零回傳 `nil`），驗收樣本 36 張全部讀到，ILCE-6400 18 張無對焦框。agy 兩輪無 blocker，clean-room 自我檢查寫在報告。從 `d2261cd` 建置並安裝 Mac 與 iPad13,4：讀回 0.3.0（build 6），codesign、隱私掃描與啟動冒煙均 `PASS`。限制：「連續開兩張只讀第二張」的測試無法單獨證明開頭的取消檢查。對焦點目視屬 W2-4。
- 2026-12-11 以 merge commit 合併 [PR #81](https://github.com/unizalin/LumaHarbor/pull/81)（W1-5：字串測試轉換第一批，僅測試與報告，`8a3feff`，[報告](../testing/reports/2026-12-11-string-test-conversion-1.md)）。範圍內 60 個方法：完整轉換 3、部分轉換 1、保留 56（iPad 套件 24、Mac private 視圖接線 32）。`Tests/` 不再讀 `EditorSession.swift`，也不再以路徑讀 `CropDragMath.swift`。Muse 無 blocker，6 項 NIT 已處理。受驗提交 `7a3becc` 完整 `swift test` 出碼 0，3,026 項，3,002 通過、24 跳過、0 失敗。不需重建安裝。

- 2026-12-11 以 merge commit 合併 [PR #80](https://github.com/unizalin/LumaHarbor/pull/80)（W1-1 AI 天空 spike，僅文件，`71b5d00`，[報告](../testing/reports/2026-12-11-ai-sky-spike.md)）。Apple DETR `F16P8`：照片解碼後到首次推論完成的 p95，Mac（M4）85／154 ms、M1 iPad 181／302 ms（`.cpuAndNeuralEngine`／`.all`，只量 S2 一張）；從 RAW 檔起算 Mac p95 561–670 ms、iPad 977–1,078 ms，因此 AI 天空應使用開照片時已解碼的預覽。首次使用的模型編譯 Mac 約 6.2 s、iPad 10.3–13.2 s，需在背景完成。iPad 用 Neural Engine 或 GPU 後常駐記憶體多約 200 MB。遮罩僅 448×448，邊緣有 13–16 px 階梯，樹葉縫隙的天空（S3）幾乎全錯，模型沒有信心分數。邊緣細化為 `NOT RUN`。agy 兩輪審查，第二輪無 blocker。待使用者決定：速度上限定案值、是否自訓 U²-NetP、DETR 訓練資料權利。
- 2026-12-11 以 merge commit 合併 [PR #78](https://github.com/unizalin/LumaHarbor/pull/78)（W1-3：單一遮罩不透明度改線性，D-018 第 6 點，`be0379c`，[報告](../testing/reports/2026-12-11-mask-opacity-linear.md)）。新增 `LocalAdjustment.blendVersion`：舊 sidecar 解碼為 1（舊算法，外觀不變），新建為 2（線性，50% 混一半）。最終受驗提交 `7523ede` 完整 `swift test` 出碼 0，3,025 項，3,001 通過、24 跳過、0 失敗。agy 與 Muse 均無 blocker。從 `be0379c` 建置並安裝 Mac 與 iPad13,4：讀回 0.3.0（build 6），codesign、`Scripts/verify-release-privacy.sh` 與啟動冒煙均 `PASS`。版本與 build 與前一版相同，只能由安裝來源確認是新建置。舊編輯照片在 Mac 與 iPad 的目視為 `NOT RUN`。
- 2026-12-11 以 merge commit 合併 [PR #79](https://github.com/unizalin/LumaHarbor/pull/79)（W1-2 AI 降噪模型與授權調查，僅文件，`85a15c5`，[報告](../reference/2026-12-11-ai-denoise-model-survey.md)）。agy 事實查核 4 個 blocker 均已修正。結論：先測 `CIRAWFilter` 新版解碼器內建降噪；可直接隨 App 發行的 RGB 預訓練權重只有 SIDD 訓練的 NAFNet 與 Restormer；長期路線為以 RawNIND ARW 重訓 PMRID 架構。速度與 Core ML 轉換仍為推測。報告第 5 節列 6 項待使用者決定。
- 2026-12-11 W1-0：實體 iPad 從 `607c87c`（產品程式與 `cbbf080` 相同）全新建置簽章 Release 並安裝，App 描述檔更新到 2026-12-18 到期（舊檔移到垃圾桶）。codesign、隱私掃描 `PASS`，讀回 0.3.0（build 6），啟動冒煙 `PASS`。免費團隊描述檔每 7 天到期，需在 2026-12-18 前再簽章。
- 2026-12-11 以 merge commit 合併 [PR #77](https://github.com/unizalin/LumaHarbor/pull/77)（G1 測試補強，僅測試，`607c87c`）：`BrushCoordinateMappingRealExtentTests` 補非對稱裁切（含突變驗證）、兩條對角線角點、透視 180°、預覽比例與 `invalidExtent`／−90° 行為。完整 `swift test` 出碼 0，2,986 通過、24 跳過、0 失敗。不需重建安裝。
- 2026-12-11 使用者決定結案 ChatGPT 照片分析候選，記為 [D-020](DECISIONS.md#d-020--chatgpt-照片分析候選結案移出路線)。`origin/main` 沒有它的程式碼；本機分支 `codex/chatgpt-subscription-design` 保留為歷史快照。對應的 `BLOCKED` gate 已從下表移除。下一輪計畫見 [next-wave](../superpowers/plans/2026-12-11-next-wave.md)（PR #76），第 1 波已核准。

- 2026-12-11 從 `cbbf080` 建置並安裝 G1 修正。`Scripts/build-app-bundle.sh release` 出碼 0；簽章 iPad Release（`xcodebuild ... -configuration Release -destination 'generic/platform=iOS'`，簽章團隊僅在命令列傳入，未提交）出碼 0。兩端產物讀回 0.3.0（build 6），`codesign --verify --deep --strict` 與 `Scripts/verify-release-privacy.sh` 均 `PASS`。Mac：正常結束執行中的 App，舊版移到垃圾桶後以 `ditto` 替換，與建置產物逐檔一致，安裝後簽章 `PASS`，啟動後程序存續（冒煙 `PASS`）。實體 iPad（11 吋 iPad Pro 第 3 代）：`devicectl device install app` 出碼 0，讀回 0.3.0（build 6），`process launch --terminate-existing` 出碼 0 且程序存續（冒煙 `PASS`）。版本與 build 與前一版相同，只能由安裝來源確認是新建置。Mac 與 iPad 的拉直／透視手繪目視為 `NOT RUN`。iPad 開發描述檔 2026-12-12 到期，到期後需在 Xcode 重新簽章安裝。

- 2026-12-11 以 merge commit 合併 [PR #72](https://github.com/unizalin/LumaHarbor/pull/72)（G1：筆刷座標換算與渲染一致）。`origin/main` 為 `0362b11`，產品提交 `4199f51`。只改 `GeometryRenderer.makeBrushGeometryTransform`：拉直改在像素比例空間旋轉，透視改用 90°／270° 旋轉後的畫布寬高。新增 `BrushCoordinateMappingRealExtentTests`，在 6000×4000 與 4000×6000 上比對實際 `GeometryRenderer.apply` 的標記質心，容差 1 px。修正前 6 項中 5 項 `FAIL`（偏差約 19–155 px）。G1 session 在 `4199f51` 執行完整 `swift test`：出碼 0，3,006 項，2,982 通過、24 跳過、0 失敗。Claude 在 `4199f51` 重跑 `swift test --filter BrushCoordinateMapping`：13 項 `PASS`。影響：筆刷效果位置不變（先在來源空間點陣化）；改變的是畫面上的筆劃輪廓與手指輸入換算，拉直或旋轉後透視的照片上，舊筆劃輪廓會移到效果實際所在處。Mac 與 iPad Release 建置、安裝與手繪目視為 `NOT RUN`。

- 2026-12-03 將 [PR #3](https://github.com/unizalin/LumaHarbor/pull/3) squash 合併至 `origin/main`。0.1.1 的產品提交為 `3b2fe57fec077c4e4f8ebdc1c5f361296c1f0c3d`。
- Mac 與實體 iPad 均從該提交建置、驗證本機簽章、安裝並啟動 0.1.1（build 5）。實體 iPad 快照冷啟驗收為 `PASS`。[0.1.1 驗測報告](../testing/reports/2026-12-03-ipad-snapshot-persistence.md)
- 規格與計畫經 [PR #4](https://github.com/unizalin/LumaHarbor/pull/4) 合入 `origin/main`，文件提交 `8cb2798306294f75a401a36233dc9b8cdf9edd8e` 是 B1 測試的分支基準。
- 2026-12-05 將 [PR #5](https://github.com/unizalin/LumaHarbor/pull/5) squash 合併至 `origin/main`，B1 的整合提交為 `163e067aebe403ac79596f3177fc1ff0162548cc`。
- B1 的 NaN 座標放開回歸測試已 squash 合併至 `origin/main`，整合提交為 `fc78f8fd8601f7ee1f83a99ed05f8593aa98e65c`。[PR #6](https://github.com/unizalin/LumaHarbor/pull/6)
- 0.2.0 自用驗收範圍已更新為 Sony ARW，合入 `origin/main` 的提交 `fa36a8ac34f2590329aa69bfec7905fe80561b50` 為 PR #9 的基準。[PR #7](https://github.com/unizalin/LumaHarbor/pull/7)
- 2026-12-07 將 [PR #9](https://github.com/unizalin/LumaHarbor/pull/9) squash 合併至 `origin/main`，C1 修正（C1-01 至 C1-18）的整合提交為 `44ba843`，樹與受驗候選 `5693ba3` 相同。Claude 從 `44ba843` 建置 Mac Release 0.1.1（build 5），隱私掃描與簽章驗證 `PASS`。`/Applications/LumaHarbor.app` 已經過垃圾桶替換，與建置產物逐檔一致，啟動冒煙測試 `PASS`。Codex 從 `44ba843` 建置 iPad Release 0.1.1（build 5），嚴格簽章驗證、隱私掃描及原位覆蓋安裝均為 `PASS`。實體裝置回報相同版本與 build，啟動後進入圖庫並開啟 S1，預覽正常出圖，冒煙測試 `PASS`。[C1 修正驗證](../testing/reports/2026-12-05-0.2.0-c1-fixes.md)
- 2026-12-08 依序以 merge commit 合併 [PR #10](https://github.com/unizalin/LumaHarbor/pull/10)–[#16](https://github.com/unizalin/LumaHarbor/pull/16)：遮罩組合、局部色票與參數、批次同步稽核、選擇性同步、外接來源可攜 sidecar、遮罩預覽修正、F5 還原焦點修正。`origin/main` 為 `5797883dc7ec0e2c2a4658f5f5d9baece16dcf9c`，樹與 `codex/undo-focus-fix` `76373cd` 相同。各分支保留未刪除。Claude 在每個分支獨立重跑完整 `swift test`，均為 0 失敗。Mac Release 實機驗收 18 項 `PASS`、0 `FAIL`；F1、F2、F4（部分）、F5 修正複驗 `PASS`，F5 實體鍵盤 ⌘Z 由使用者確認 `PASS`。Claude 從 `5797883` 建置 Mac Release 0.1.1（build 5），隱私掃描與 `codesign --verify --deep --strict` 均為 `PASS`。舊版 `/Applications/LumaHarbor.app` 移到垃圾桶後替換，與建置產物逐檔一致，啟動後進入圖庫，冒煙測試 `PASS`。使用者從 `5797883`（`main` `0763105`）以 Xcode 27.2 建置簽章 iPad Release 0.1.1（build 5），覆蓋安裝到 11 吋 iPad Pro（第 3 代，iPadOS 27.3），讀回版本相符，建置、簽章驗證、安裝與冷啟出碼均為 `0`。該輪實體 iPad 逐項紀錄為 38 `PASS`、3 `FAIL`、2 `NOT RUN`。[iPad 實機驗收](../testing/reports/2026-12-08-ipad-device-acceptance.md)
- 2026-12-08 依序以 merge commit 合併 [PR #18](https://github.com/unizalin/LumaHarbor/pull/18)（iPad 驗收紀錄）、[#19](https://github.com/unizalin/LumaHarbor/pull/19)（IPAD-F1 繁中「預設集」、IPAD-F3 畫布放大後平移）、[#20](https://github.com/unizalin/LumaHarbor/pull/20)（IPAD-F2 iPad 批次匯出）。`origin/main` 為 `9b791db38b873a4ca13306ef3c42f412778cf826`。產品修正由 Codex 撰寫，Claude 審查並補上 zh-Hant 全面改用「預設集」。Claude 在合併後的 `9b791db` 重跑完整 `swift test`：2,873 項，2,850 通過、23 跳過、0 失敗。Claude 從 `9b791db` 以 `Scripts/build-app-bundle.sh release` 建置 Mac Release 0.1.1（build 5），隱私掃描與 `codesign --verify --deep --strict` 均為 `PASS`；舊版 `/Applications/LumaHarbor.app` 移到垃圾桶後替換，與建置產物逐檔一致，安裝後簽章 `PASS`，啟動後程序存續（冒煙測試 `PASS`，僅確認程序，未操作介面）。實體 iPad 未從 `9b791db` 重新安裝，為 `NOT RUN`。[F1/F3 驗證](../testing/reports/2026-12-08-ipad-f1-f3-fixes.md)、[F2 驗證](../testing/reports/2026-12-08-ipad-batch-export.md)
- 2026-12-09 使用者指示剩餘驗收全部交給 AI。Claude 在 Mac Release（`9b791db`）補驗 F3 同步提示、複製貼上群組（排除與包含）、B1 正常退出重開，三項 `PASS`。外接 SD 卡根目錄確認留下空管理檔（AI-F1，`FAIL`），Codex 修正於 [PR #23](https://github.com/unizalin/LumaHarbor/pull/23)。Lightroom Gate 2 下一輪隔離 `BLOCKED`（[PR #22](https://github.com/unizalin/LumaHarbor/pull/22)）。需要實體裝置、手部操作、私人素材或本人登入的項目改記 `BLOCKED`。iPad 模擬器存取未獲授權，模擬器項目維持 `NOT RUN`。[AI 補驗](../testing/reports/2026-12-08-ai-acceptance-sweep.md)
- 2026-12-09 依序以 merge commit 合併 [PR #22](https://github.com/unizalin/LumaHarbor/pull/22)（Gate 2 阻塞紀錄）、[#23](https://github.com/unizalin/LumaHarbor/pull/23)（AI-F1 空管理檔清理）、[#24](https://github.com/unizalin/LumaHarbor/pull/24)（AI 補驗紀錄）。`origin/main` 為 `7741c1af978ae291a74e7df7a503bfc5fcc203ce`。Claude 在 `7741c1a` 重跑完整 `swift test`：2,882 項，2,859 通過、23 跳過、0 失敗。Claude 從 `7741c1a` 以 `Scripts/build-app-bundle.sh release` 建置 Mac Release 0.1.1（build 5），隱私掃描與 `codesign --verify --deep --strict` 均為 `PASS`；舊版 `/Applications/LumaHarbor.app` 移到垃圾桶後替換，與建置產物逐檔一致，安裝後簽章 `PASS`，啟動後程序存續（冒煙測試 `PASS`，僅確認程序）。實體 iPad 未重新安裝，為 `NOT RUN`。
- 2026-12-09 實體 iPad（11 吋 iPad Pro 第 3 代，iPadOS 27.3）已連線。Claude 從 `7741c1a` 建置簽章 Release 0.1.1（build 5），覆蓋安裝後讀回版本相符，啟動冒煙 `PASS`。以 Git 外的 XCUITest 操作實機：IPAD-F1 `PASS`；IPAD-F3 手指平移、裁切框與比較分隔線 `PASS`；IPAD-F2 批次匯出 `FAIL`（輸出 0 張），Codex 修正於 [PR #26](https://github.com/unizalin/LumaHarbor/pull/26)，實機 2/2 `PASS`。新發現 IPAD-F4（分割比較原圖未填滿）。iPad 目前安裝的是 PR #26 分支 `3002b76` 的 Release。[iPad 實機複驗](../testing/reports/2026-12-09-ipad-device-recheck.md)
- 2026-12-09 依序以 merge commit 合併 [PR #26](https://github.com/unizalin/LumaHarbor/pull/26)（IPAD-F2b 批次匯出選取快照）與 [#27](https://github.com/unizalin/LumaHarbor/pull/27)（iPad 實機複驗報告），`origin/main` 為 `3dc694343595c576c4c65ab6dc67fc42eaa732cb`。Claude 在該提交執行完整 `swift test`：出碼 0，2,886 項，2,863 通過、23 跳過、0 失敗。Mac Release 與簽章 iPad Release 建置出碼 0，`codesign --verify --deep --strict` 與 `Scripts/verify-release-privacy.sh` 均 `PASS`。`/Applications/LumaHarbor.app` 舊版移到垃圾桶後換成 0.1.1（build 5），簽章驗證與啟動冒煙 `PASS`。實體 iPad 覆蓋安裝後讀回 0.1.1（build 5），啟動冒煙 `PASS`，截圖顯示圖庫。
- 2026-12-09 Claude 修正 IPAD-F4：iPad 分割滑動比較把原圖框成分隔線寬度後再裁切，導致原圖被縮小；改為兩張影像都填滿比較區，再以遮罩切出原圖，與 Mac 的做法一致。新增回歸契約測試，未修正時失敗、修正後通過。完整 `swift test` 出碼 0：2,887 項，2,864 通過、23 跳過、0 失敗。簽章 iPad Release 實機安裝後，幾何調整過的 `A7C03452.ARW` 原圖填滿左半邊，分隔線仍可拖曳，結果 `PASS`。
- 2026-12-09 以 merge commit 合併 [PR #29](https://github.com/unizalin/LumaHarbor/pull/29)（IPAD-F4），`origin/main` 為 `e8036d463c2def2b30b83ceba7f0e6584512a620`。Claude 在該提交執行完整 `swift test`：出碼 0，2,887 項，2,864 通過、23 跳過、0 失敗。Mac Release 與簽章 iPad Release 建置出碼 0，簽章驗證與 `Scripts/verify-release-privacy.sh` 均 `PASS`。`/Applications/LumaHarbor.app` 舊版移到垃圾桶後換成 0.1.1（build 5），啟動冒煙 `PASS`。實體 iPad 覆蓋安裝後讀回 0.1.1（build 5），啟動冒煙 `PASS`。Mac 與 iPad 均與 `e8036d4` 一致。
- 2026-12-09 依序合併 [PR #31](https://github.com/unizalin/LumaHarbor/pull/31)（Codex 獨立審查 #29 並實機重驗 IPAD-F4、4.9，均 `PASS`）、[#32](https://github.com/unizalin/LumaHarbor/pull/32)（iPad 裁切把手無障礙標籤改用 L10n，實機讀到繁中）、[#33](https://github.com/unizalin/LumaHarbor/pull/33)（Files 交件與精確縮放決策提案）、[#34](https://github.com/unizalin/LumaHarbor/pull/34)（Mac 與 iPad 分割滑動兩側各自遮罩，留白顯示背景）、[#35](https://github.com/unizalin/LumaHarbor/pull/35)（保留 PR #8 仍有價值的 C1 證據與 Mac RSS 取樣腳本），並關閉已被 #35 取代的 [PR #8](https://github.com/unizalin/LumaHarbor/pull/8)。`origin/main` 為 `a2d0b1f4fe1b1f0331b37a1477e27c0818b79183`。Claude 在該提交執行完整 `swift test`：出碼 0，2,890 項，2,867 通過、23 跳過、0 失敗。Mac Release 與簽章 iPad Release 建置出碼 0，簽章驗證與 `Scripts/verify-release-privacy.sh` 均 `PASS`。`/Applications/LumaHarbor.app` 舊版移到垃圾桶後換成 0.1.1（build 5），啟動冒煙 `PASS`。實體 iPad 覆蓋安裝後讀回 0.1.1（build 5），啟動冒煙 `PASS`。Mac 與 iPad 均與 `a2d0b1f` 一致。
- 2026-12-09 依序合併 [PR #36](https://github.com/unizalin/LumaHarbor/pull/36)（協作狀態）與 [#37](https://github.com/unizalin/LumaHarbor/pull/37)（D-015 精確縮放：DEBUG 專用 `-LumaHarborCanvasScale`，模擬器 fit／2×／4× 筆刷落點均 `PASS`），`origin/main` 為 `5651a42cb1a8102186004d9972d86cd819fdf262`。Claude 在該提交執行完整 `swift test`：出碼 0，2,893 項，2,870 通過、23 跳過、0 失敗。Mac Release 與簽章 iPad Release 建置出碼 0，簽章驗證與 `Scripts/verify-release-privacy.sh` 均 `PASS`；兩個 Release 執行檔以 `strings` 掃描 `LumaHarborCanvasScale` 均為 0 筆。`/Applications/LumaHarbor.app` 舊版移到垃圾桶後換成 0.1.1（build 5），啟動冒煙 `PASS`。實體 iPad 覆蓋安裝後讀回 0.1.1（build 5），啟動冒煙 `PASS`。Mac 與 iPad 均與 `5651a42` 一致。
- 2026-12-09 使用者就 [決策提案](../superpowers/specs/2026-12-09-files-handoff-and-exact-zoom-decisions.md) 決策 1 選擇選項 B，登錄為 D-016：0.2.0 不實作 Files 直接交件，`UI-SIM-01` 改以「開啟 RAW…」或「加入來源」從 Files 取檔驗收（兩條路徑已實機驗證）。Files「打開方式」直接交件列為正式發行前的功能待辦。PR #2 Files 交件 gate 因此關閉。
- 2026-12-09 依序以 merge commit 合併 [PR #42](https://github.com/unizalin/LumaHarbor/pull/42)（Codex 任務計畫與 [ChatGPT 候選漂移評估](../testing/reports/2026-12-09-chatgpt-candidate-drift.md)，建議凍結）、[#43](https://github.com/unizalin/LumaHarbor/pull/43)（Mac 圖庫可見查詢先發布首批 200 筆，同查詢刷新一次換入；50,000 筆首批由 5.12 s 降至約 40 ms，[驗測報告](../testing/reports/2026-12-09-mac-large-library-query.md)）、[#44](https://github.com/unizalin/LumaHarbor/pull/44)（XMP 113 欄互通矩陣與匯入摘要，[驗測報告](../testing/reports/2026-12-09-xmp-interop-matrix.md)）。`origin/main` 為 `6a1950c`。Claude 審查兩個 Codex 分支各發現一項 `FAIL`（XMP 匯入預覽 AttributeGraph 循環卡死、圖庫刷新截短清單），均由 Codex 修正後複驗。Claude 在 `6a1950c` 執行完整 `swift test`：出碼 0，2,912 項，2,889 通過、23 跳過、0 失敗。Mac Release 與簽章 iPad Release 建置出碼 0，`codesign --verify --deep --strict` 與 `Scripts/verify-release-privacy.sh` 均 `PASS`。`/Applications/LumaHarbor.app` 舊版移到垃圾桶後換成 0.1.1（build 5），與建置產物逐檔一致，啟動冒煙 `PASS`。實體 iPad 覆蓋安裝後讀回 0.1.1（build 5），啟動後程序存續，冒煙 `PASS`。Mac 與 iPad 均與 `6a1950c` 一致。Mac 介面複驗：XMP 匯入預覽與欄位明細 `PASS`（取消匯入，未寫入預設集）；圖庫格狀檢視、全選、搜尋於 81 張圖庫 `PASS`。數萬張圖庫的實際捲動、XMP 確認匯入後結果畫面、iPad 模擬器為 `NOT RUN`。
- 2026-12-10 依序以 merge commit 合併 [PR #47](https://github.com/unizalin/LumaHarbor/pull/47)（Mac 20,000 張合成圖庫互動複驗，2 項 `PASS`、格線返回 `FAIL`）、[#48](https://github.com/unizalin/LumaHarbor/pull/48)（Codex 修正：回到圖庫時捲到編輯器最後開啟的照片）、[#49](https://github.com/unizalin/LumaHarbor/pull/49)（#48 介面複驗 A–F 共 6 項 `PASS`）。`origin/main` 為 `c8da6d0`。Claude 在該提交執行完整 `swift test`：出碼 0，2,917 項，2,894 通過、23 跳過、0 失敗。Mac Release 與簽章 iPad Release 建置出碼 0，`codesign --verify --deep --strict` 與 `Scripts/verify-release-privacy.sh` 均 `PASS`。`/Applications/LumaHarbor.app` 舊版移到垃圾桶後換成 0.1.1（build 5），與建置產物逐檔一致，安裝後簽章 `PASS`，啟動冒煙 `PASS`。實體 iPad 覆蓋安裝後讀回 0.1.1（build 5），啟動後程序存續，冒煙 `PASS`。Mac 與 iPad 均與 `c8da6d0` 一致。[Mac 大型圖庫報告](../testing/reports/2026-12-09-mac-large-library-query.md#pr-48-介面複驗)
- 2026-12-11 以 merge commit 合併 [PR #69](https://github.com/unizalin/LumaHarbor/pull/69)（向量示波器：Mac 與 iPad 共用，可與直方圖切換，BT.709 Cb/Cr、膚色線、75% 色條目標框，VoiceOver 念出整體色偏）。`origin/main` 為 `63b32e4`，樹與受審提交 `03d1092` 相同。由 Claude 子 session 撰寫；Antigravity `agy` 唯讀審查的 2 個 blocker 已修，Muse 審查無 blocker，3 項 should-fix 已處理（收合時裁切摘要恢復；關閉後慢速結果不發布已有測試；P3 轉 sRGB 限制已註明）。Claude 在 `63b32e4` 執行完整 `swift test`：出碼 0，3,000 項，2,976 通過、24 跳過、0 失敗。Mac Release 與簽章 iPad Release 建置出碼 0，驗簽與雙端隱私掃描 `PASS`。`/Applications/LumaHarbor.app` 舊版移到垃圾桶後替換，逐檔一致，讀回 0.3.0（build 6），簽章與啟動冒煙 `PASS`。實體 iPad 第一次安裝因裝置未解鎖失敗（CoreDevice 4016），使用者解鎖後重試：安裝出碼 0，讀回 0.3.0（build 6），啟動冒煙 `PASS`。產品版本未改。用真實 RAW 在 Mac 與 iPad 目視檢查向量示波器、實體 iPad 拖動時的額外成本為 `NOT RUN`。[向量示波器報告](../testing/reports/2026-12-11-vectorscope.md)
- 2026-12-10 以 merge commit 合併 [PR #64](https://github.com/unizalin/LumaHarbor/pull/64)（CURRENT.md）、[#65](https://github.com/unizalin/LumaHarbor/pull/65)（[D-018](DECISIONS.md#d-018--2026-12-10-決策批次版本號ai-天空遮罩不透明度與色標) 決策批次，僅文件）與 [#66](https://github.com/unizalin/LumaHarbor/pull/66)（產品版本 0.1.1（build 5）改為 0.3.0（build 6），只改版本欄位）。`origin/main` 為 `138d275`，樹與受驗提交 `e8439cb` 相同。Claude 在 `e8439cb` 執行完整 `swift test`：出碼 0，2,975 項，2,951 通過、24 跳過、0 失敗。從 `138d275` 建置 Mac Release 與簽章 iPad Release，出碼 0，`codesign --verify --deep --strict` 與 `Scripts/verify-release-privacy.sh` 均 `PASS`，兩端產物讀回 0.3.0（build 6）。`/Applications/LumaHarbor.app` 舊版移到垃圾桶後替換，與建置產物逐檔一致，安裝後簽章 `PASS`，啟動後程序存續（冒煙 `PASS`，僅確認程序）。實體 iPad（11 吋 iPad Pro 第 3 代）覆蓋安裝出碼 0，讀回 0.3.0（build 6），啟動出碼 0 且程序存續（冒煙 `PASS`）。
- 2026-12-10 以 merge commit 合併 [PR #63](https://github.com/unizalin/LumaHarbor/pull/63)（下一步機會分析，僅文件）。`origin/main` 為 `84fbe44`，產品程式與 `f92246e` 相同，不需重建安裝。報告比對 Lightroom Classic 功能差距（含 LrC 16 新功能）、效能量測與推測、Mac／iPad 重複與待決事項，列出前 10 項任務。Claude 撰寫，Antigravity `agy` 唯讀審查（6 個 blocker）與 Muse 審查（無 blocker）的意見均已處理並記在報告。[下一步機會分析](../superpowers/plans/2026-12-10-next-opportunities.md)
- 2026-12-10 以 merge commit 合併 [PR #61](https://github.com/unizalin/LumaHarbor/pull/61)（T4b：Mac `InspectorView` 與 iPad `PadInspectorHost` 的重複外殼抽成 `AdjustmentUI` 共用元件，產品碼淨減 54 行，不改行為、外觀與演算法）。`origin/main` 為 `f92246e`。T4b 由 Claude 撰寫；Antigravity `agy` 唯讀審查與 Muse 審查均無 blocker，合理的 should-fix 已修，其餘附證據說明。Claude 在 `c73e27e`（樹與 `f92246e` 相同）執行完整 `swift test`：出碼 0，2,975 項，2,951 通過、24 跳過、0 失敗。從 `f92246e` 建置 Mac Release 與簽章 iPad Release，出碼 0，驗簽與隱私掃描 `PASS`。`/Applications/LumaHarbor.app` 舊版移到垃圾桶後替換，逐檔一致，簽章與啟動冒煙 `PASS`。實體 iPad 覆蓋安裝後讀回 0.1.1（build 5），啟動冒煙 `PASS`。Mac 與 iPad inspector 人工目視比對為 `NOT RUN`。[T4b 報告](../testing/reports/2026-12-10-inspector-shell.md)
- 2026-12-10 以 merge commit 合併 [PR #57](https://github.com/unizalin/LumaHarbor/pull/57)（T2 的 Mac 20,000 張合成圖庫介面複驗：6 項 `PASS`，Shift 跨頁範圍、排序與評分篩選切換、實體 iPad 為 `NOT RUN`，僅文件）與 [#58](https://github.com/unizalin/LumaHarbor/pull/58)（T4a：局部分離色調與線性雙色漸層，Mac 與 iPad 共用面板）。T4a 由 Codex 撰寫，Claude 接手審查修正。獨立唯讀 Codex 審查的 blocker（色彩分級模糊半徑未隨解析度縮放）已修；全域色彩分級的預覽外觀因此改變，匯出不變。修正部分由 Muse 審查，無 blocker。Claude 完整 `swift test`：出碼 0，2,957 項，2,933 通過、24 跳過、0 失敗。Mac Release 與簽章 iPad Release 建置出碼 0，驗簽與隱私掃描 `PASS`。`/Applications/LumaHarbor.app` 舊版移到垃圾桶後替換，逐檔一致，簽章與啟動冒煙 `PASS`。實體 iPad 讀回 0.1.1（build 5），啟動冒煙 `PASS`。T4a 的人工目視與實體 iPad 操作為 `NOT RUN`。[T4a 報告](../testing/reports/2026-12-10-local-color-grading.md)
- 2026-12-10 以 merge commit 合併 [PR #54](https://github.com/unizalin/LumaHarbor/pull/54)（AI 天空模型調查，僅文件，[報告](../reference/2026-12-10-ai-sky-model-survey.md)）與 [#55](https://github.com/unizalin/LumaHarbor/pull/55)（T3：預覽流暢度第二階段：實體化解碼快取、拖動半解析度、settle 120 ms、白平衡拖動近似）。Mac 實拍 RAW 後續幀中位數曝光 47.564 → 1.003 ms、白平衡 290.761 → 1.016 ms；150 ms 合成組 p95 156.96–160.75 ms，T1 的 p95 `FAIL` 轉為 `PASS`。Codex 唯讀獨立審查無 blocker，5 項 should-fix 已修。Antigravity `agy` 無頭模式因缺指令權限未產出審查，記為 `NOT RUN`。Claude 在 `1279af5`（樹與 `3f2f4a1` 的產品程式相同）執行完整 `swift test`：出碼 0，2,947 項，2,923 通過、24 跳過、0 失敗。Mac Release 與簽章 iPad Release 建置出碼 0，驗簽與隱私掃描 `PASS`。`/Applications/LumaHarbor.app` 舊版移到垃圾桶後替換，與建置產物逐檔一致，簽章與啟動冒煙 `PASS`。實體 iPad 覆蓋安裝後讀回 0.1.1（build 5），啟動冒煙 `PASS`。實體 iPad 拖動手感與記憶體峰值、Mac 前景拖動為 `NOT RUN`。[T3 報告](../testing/reports/2026-12-10-preview-fluency-2.md)
- 2026-12-10 依序以 merge commit 合併 [PR #51](https://github.com/unizalin/LumaHarbor/pull/51)（T2：Mac 與 iPad 共用 `LibraryQueryEngine`，順帶修正 iPad 返回圖庫後下一頁篩選與搜尋 debounce）與 [#52](https://github.com/unizalin/LumaHarbor/pull/52)（T1：拖動滑桿時預覽持續更新；合成渲染器 150／400 ms 由拖動中 0 幀增至每秒 6.5／2 幀）。兩者均經 Antigravity `agy` 唯讀獨立審查，should-fix 已由 Codex 修正。`origin/main` 為 `fc94767`。Claude 在合併 #51 後的 T1 分支（樹與 `fc94767` 相同）執行完整 `swift test`：出碼 0，2,910 通過、23 跳過、0 失敗。Mac Release 與簽章 iPad Release 建置出碼 0，`codesign --verify --deep --strict` 與 `Scripts/verify-release-privacy.sh` 均 `PASS`。`/Applications/LumaHarbor.app` 舊版移到垃圾桶後換成 0.1.1（build 5），與建置產物逐檔一致，安裝後簽章 `PASS`，啟動冒煙 `PASS`。實體 iPad 覆蓋安裝後讀回 0.1.1（build 5），啟動冒煙 `PASS`。Mac 與 iPad 均與 `fc94767` 一致。T1 150 ms 組 tick→顯示 p95 約 168–172 ms，略高於 166.67 ms 目標，記為 `FAIL`，由 T3 處理。Mac 前景拖動、Instruments 擷取、實體 iPad 拖動手感與 Mac 20,000 張圖庫介面複驗為 `NOT RUN`。[T1 報告](../testing/reports/2026-12-10-preview-fluency.md) · [T2 報告](../testing/reports/2026-12-10-library-query-unify.md)
- 後續驗收細節寫入 `docs/testing/reports/`，本頁只更新基準、分支、待完成 gate 與下一步。[歷史原文](archive/CURRENT-history-2026-12-03.md)

## 進行中的分支

`codex/lh-opt-b-0a` 的文件已收錄在主線，見[核准交接](2026-12-15-lh-opt-b-0a-approval.md)。`codex/lh-031-rc` 已由 PR #103 合併，分支保留。

| 分支 | HEAD | Owner | 狀態 |
| --- | --- | --- | --- |
| `codex/lh-opt-b-15` | `d1d6dab1a63b6bcf399b04d3d384b075b32541a2` | Claude Code（接手 Codex） | 僅本機，未推送，保留為原件。內容已由 `claude/plan-b-docs` 整理送 PR。另有 12 個未提交檔案，是 LH-OPT-B-16 的受驗原件，不得覆寫或清理 |
| `codex/w3-device-recheck` | `e36585350b05a3a3705dd1cc0de426059509d1b9` | Codex App | [PR #97](https://github.com/unizalin/LumaHarbor/pull/97) 草稿，僅報告。第 4 輪修正已由 PR #100 合併，待實機複驗後一併處理 |

舊的 `codex/chatgpt-subscription-design` 依 [D-020](DECISIONS.md#d-020--chatgpt-照片分析候選結案移出路線) 結案，本機分支保留為歷史快照。`codex/preview-fluency-2` 與 `codex/local-color-grading` 已分別由 PR #55、#58 合併。

## 12 月 8 日與 9 日已通過的驗收

### 2026-12-08

- **Mac**。遮罩預覽 F1、F2、F4 的已驗部分通過。F5 複驗確認實體鍵盤在數值欄 Return 後和搜尋欄清空後都能用 ⌘Z 還原照片編輯。[遮罩預覽與 F5 驗測](../testing/reports/2026-12-08-mask-preview-fixes.md#f5-follow-up)
- **iPad 遮罩、輸入與同步**。遮罩組合、手指與 Pencil 拖動時的即時預覽、遮罩冷啟保存（1.1–1.9）、局部色票與參數（2.1–2.3、2.6）、同步與一次還原（3.1–3.8）均通過。2.5 已確認可用螢幕注音鍵盤輸入 `0.5`。[iPad 實機驗收](../testing/reports/2026-12-08-ipad-device-acceptance.md#逐項結果)
- **iPad SD 卡與冷啟**。外接 sidecar 保存、Mac／iPad 換接、唯讀提示及解鎖後回寫（4.1–4.8）均通過。裁切與拉直冷啟保存、圖庫搜尋與排序、Lightroom XMP 預設匯入與套用也通過。**5.2 實機 `PASS`**，切到背景、終止 App 再冷啟後，已完成的筆刷筆劃仍保留。[iPad 實機驗收](../testing/reports/2026-12-08-ipad-device-acceptance.md#4-外接-sd-卡-sidecar)

### 2026-12-09

- **Mac**。F3 同步提示與複製貼上群組的排除、包含流程均通過。已完成的筆刷筆劃在 App 正常退出並重開後保留，B1 的正常退出保存情境為 `PASS`。[Mac 補驗](../testing/reports/2026-12-08-ai-acceptance-sweep.md#結果)
- **iPad 預設集、平移與裁切**。局部預設按鈕顯示繁中「預設集」（2.4），放大後以手指平移（5.5）、拖曳裁切框和比較分隔線均通過。裁切把手的無障礙標籤已在實機讀到繁中。[iPad 實機複驗](../testing/reports/2026-12-09-ipad-device-recheck.md#結果) · [PR #32](https://github.com/unizalin/LumaHarbor/pull/32)
- **iPad 批次匯出與分割比較**。App 複本批次匯出（4.9）實機成功 2／2，分割比較原圖填滿（IPAD-F4）通過，Codex 獨立複驗結果一致。PR #34 的實機拖曳通過，編輯圖旋轉後的留白顯示背景。原圖側有留白的情境已有 Mac 像素回歸測試證據。[Codex 獨立複驗](../testing/reports/2026-12-09-codex-review-pr29-device-recheck.md) · [PR #34](https://github.com/unizalin/LumaHarbor/pull/34)
- **Files 與精確縮放**。依 D-016，已在實體 iPad 驗證「開啟 RAW…」與「加入來源」兩條取檔路徑。依 D-015，模擬器 fit／2×／4× 三組筆刷落點與保存均通過。[D-016](DECISIONS.md#d-016--ipad-不實作-files-直接交件改以-app-內取檔驗收) · [D-015 驗測報告](../testing/reports/2026-12-09-canvas-zoom-test-hook.md#結果)

## 分支歷史驗證

以下保留各分支當時的驗收範圍與證據。

### 局部調整遮罩組合

以 `acac409e13194ffa3f120772eeb434a64c151f99` 為分支基準。完整 `swift test` 2,825 項，2,815 通過、10 跳過、0 失敗。Mac 與 iPad Release 建置及兩端隱私掃描為 `PASS`。Mac 24 MP 舊版三筆獨立調整中位數 36.53 ms，新版單筆三元件組合 27.28 ms。產品提交後工作樹乾淨。Mac 與實體 iPad 面板、Pencil、VoiceOver 與真實 RAW 的 Vision 遮罩對照維持 `NOT RUN`。[驗證報告](../testing/reports/2026-12-07-mask-combination.md)

### 局部色票與細節參數

使用既有 `codex/local-color-and-params` worktree，分支基底為 `codex/mask-combination` 的 `0816ba9b776c0cc8083fd6882262e521d3fa259a`，其上游整合基準為 `origin/main` 的 `acac409e13194ffa3f120772eeb434a64c151f99`。完整 `swift test` 共 2,833 項，2,823 通過、10 跳過、0 失敗。Mac 與未簽章 iPad Release 建置及兩端隱私掃描均為 `PASS`。產品提交後工作樹乾淨。雙端互動、實體 iPad、與 Lightroom 的實拍視覺對照均為 `NOT RUN`。[驗證報告](../testing/reports/2026-12-07-local-color-and-params.md)

### 批次同步稽核

直接基底為 `codex/local-color-and-params` 的 `ceb8d7c906e5e7817b189e7e8fdcdfdf74f84c5e`，疊在 `codex/mask-combination` 的 `0816ba9` 及本機 `origin/main` 的 `acac409` 上。完整 `swift test` 共 2,838 項，2,828 通過、10 跳過、0 失敗。兩端 Release 建置與隱私掃描為 `PASS`。Mac 明確同步的所有成功目標可一次復原，包含裁切、遮罩元件與局部新欄位。iPad App Copies 已接到文件儲存層。自動同步的一次復原仍只涵蓋目標，iPad 外接來源仍使用兩套 ID 與 sidecar，皆為 `FAIL`。雙端互動與實拍視覺對照為 `NOT RUN`。工作樹只含本機提交且乾淨。[稽核報告](../testing/reports/2026-12-07-batch-sync-audit.md)

### 選擇性調整同步

使用既有 `codex/selective-sync` 工作樹，直接基底為 `codex/batch-sync-audit` 的 `d0bb6a74dd5dcca52e9da78b1d064b8da9d1ee8f`，整合基準為 `origin/main` 的 `acac409e13194ffa3f120772eeb434a64c151f99`。iPad 外接來源以本機 v5 sidecar 保存掃描 ID 的調整，兩份舊 sidecar 保留。Mac Cmd-Z 與 iPad 編輯器 Undo 可一次復原自動同步來源和成功目標。兩端同步、複製及貼上共用十組設定。完整 `swift test` 共 2,846 項，2,836 通過、10 跳過、0 失敗。Mac 和未簽章 iPad Release 建置及雙端隱私掃描均為 `PASS`。受驗產品與驗證文件提交後工作樹乾淨。雙端人工操作與實體 iPad 為 `NOT RUN`。[驗證報告](../testing/reports/2026-12-07-selective-sync.md)

### 外接來源的可攜編輯

可寫來源的編輯與快照保存於共用 v5 sidecar。iPad 寫入因權限被拒時暫存到 `IndexedEdits`；恢復可寫後，在載入時回寫較新的本機副本並保留備份。完整 `swift test` 共 2,854 項，2,844 通過、10 跳過、0 失敗。Mac 與未簽章 iPad Release 建置、兩端隱私掃描及八語字串檢查皆為 `PASS`。本機提交後工作樹乾淨。[驗證報告](../testing/reports/2026-12-07-external-sidecar-authority.md)

### 局部遮罩預覽與調整操作

F1、F2 在 `acac409` 的合成測試與 S1 無介面量測均重現。修正後，F1 羽化 50 的相鄰像素最大權重跳幅由 0.029827 降到 0.001713，F2 預設水平漸層的同列最大權重差由 1.000000 降到 0.000000119。合成全解析度預覽與 PNG 匯出 15 個取樣點逐通道一致。完整 `swift test` 2,861 項，2,851 通過、10 跳過、0 失敗。Mac 與未簽章 iPad Release 建置及兩端隱私掃描均為 `PASS`。實體 iPad 安裝、啟動及複驗為 `NOT RUN`。使用者在 `556fdec` 的 Mac Release 以 S1 複驗，F1、F2、F4 為 `PASS`，F5 為 `FAIL`。[驗證報告](../testing/reports/2026-12-08-mask-preview-fixes.md)

`codex/undo-focus-fix` 的 F5 回歸測試以原生欄位編輯器重現搜尋清空後的歷史攔截，並涵蓋曝光 Return、選單和快捷鍵。完整 `swift test` 2,863 項，2,853 通過、10 跳過、0 失敗。Mac Release 建置、簽章與隱私掃描均為 `PASS`。本機提交後工作樹乾淨。修正後的 Mac Release 鍵盤、輸入法及預覽點擊為 `NOT RUN`。[F5 follow-up](../testing/reports/2026-12-08-mask-preview-fixes.md#f5-follow-up)

2026-12-08 Claude 在 `76373cd` 的 Mac Release 以 S1 複驗：搜尋框清空後仍有焦點、數值欄 Esc 取消後，「編輯 › 還原／重做」都作用到照片編輯，點預覽會結束搜尋框編輯，皆為 `PASS`。自動化工具無法送出 ⌘ 組合鍵；使用者以實體鍵盤確認數值欄 Return 後與搜尋框清空後的 ⌘Z 均為 `PASS`。

## 尚未通過的 gate

| 狀態 | 尚待驗收的情境 | 證據 |
| --- | --- | --- |
| `NOT RUN` | PR #111 在實體 iPad 的來源重新連接（選對與選錯資料夾）、預設集匯入、備份匯出與還原 | [PR #111](https://github.com/unizalin/LumaHarbor/pull/111) |
| `NOT RUN` | IPAD-F2 從唯讀外接 SD 卡批次匯出全解析度照片並量測記憶體峰值。需要 iPad 同時接外接卡與 Mac（USB-C Hub） | [iPad 實機複驗](../testing/reports/2026-12-09-ipad-device-recheck.md#結果) |
| `BLOCKED` | IPAD-F3 在實體 iPad 放大後用 Pencil 平移 | [iPad 實機複驗](../testing/reports/2026-12-09-ipad-device-recheck.md#結果) |
| `NOT RUN` | IPAD-F3 在實體 iPad 放大後拖曳遮罩把手與操作筆刷 | [iPad 實機複驗](../testing/reports/2026-12-09-ipad-device-recheck.md#結果) |
| `BLOCKED` | iPad 實體鍵盤輸入局部數值（2.5）、同步後 Return 與 ⌘Z（3.9）、曝光欄 Return 提交與 Esc 取消 | [iPad 實機驗收](../testing/reports/2026-12-08-ipad-device-acceptance.md#逐項結果) · [曝光欄鍵盤補測](../testing/reports/2026-11-28-mac-ipad-input-legibility.md#實體-ipad-鍵盤遠端補測) |
| `BLOCKED` | AI-F1 實機複驗從 iPad 加入再移除 SD 卡根目錄來源，接回 Mac 檢查空管理檔是否清理 | [iPad 實機複驗](../testing/reports/2026-12-09-ipad-device-recheck.md#結果) |
| `BLOCKED` | Mac F4 在數值欄用實體鍵盤進行注音組字 | [AI 補驗](../testing/reports/2026-12-08-ai-acceptance-sweep.md#結果) |
| `BLOCKED` | iPad 窄窗、最大字級時以 VoiceOver 手指直通繪製與擦除遮罩 | [iPad 驗測報告](../testing/reports/2026-11-28-mac-ipad-input-legibility.md) |
| `FAIL` | Lightroom Gate 2 正式 neutral 4/4，Adobe renderer 維持關閉。2026-12-09 的下一輪隔離為 `BLOCKED`：缺少 Git 外的私人 reference（[PR #22](https://github.com/unizalin/LumaHarbor/pull/22)） | [Lightroom 驗測報告](../testing/reports/2026-09-19-lightroom-neutral-raw-baseline-v1.md#layer-isolation-and-independent-hold-out2026-09-22) |
| `FAIL` | Lightroom Gate 2 獨立 hold-out，校正產物未接納 | [Lightroom 驗測報告](../testing/reports/2026-09-19-lightroom-neutral-raw-baseline-v1.md#layer-isolation-and-independent-hold-out2026-09-22) |
| `NOT RUN` | Lightroom XMP effect／final、Mac／iPad 像素對等及 renderer 開啟後的實機驗收 | [Lightroom 驗測報告](../testing/reports/2026-09-19-lightroom-neutral-raw-baseline-v1.md) |
| `BLOCKED` | PR #2 延後的受控四色滴管與晚到結果。缺合格 RAW 灰卡素材 | [筆刷效能驗收](../testing/reports/2026-10-07-brush-preview-performance-fix.md#gate-狀態) |
| `BLOCKED` | B1 在 Mac 與實體 iPad 畫到一半時中斷筆劃。涵蓋切圖、切工具、建立快照、取消與關閉編輯器或 App。重開後確認未完成的筆劃及晚到結果未寫入，先前已儲存的編輯與快照仍在 | [B1 規格](../superpowers/specs/2026-12-04-0.2.0-self-use-stability.md#b1-pr-2-進行中筆劃競態) · [B1 自動驗測報告](../testing/reports/2026-12-04-0.2.0-brush-races.md) |
| `BLOCKED` | PR #2 實體 Pencil 與真機前景效能量測。需要實體 iPad 與 Pencil | [筆刷效能驗收](../testing/reports/2026-10-07-brush-preview-performance-fix.md#gate-狀態) |
| `BLOCKED` | 合格灰卡與指定 ROI 的色差驗收。缺合格 RAW 灰卡素材 | [筆刷效能驗收](../testing/reports/2026-10-07-brush-preview-performance-fix.md#gate-狀態) |

PR #2 的延後項沿用 [D-014](DECISIONS.md#d-014--pr-2-may-enter-main-as-a-bounded-alpha-exception)。後續 iPad 窄窗、遮罩保存與部分 VoiceOver 控制已有個別驗測紀錄。

## B1 自動測試

2026-12-05 `PASS`。七個重現案例已納入預設執行。15 個具名案例各通過 20 輪，共 300 次。Focused tests 125 項全數通過。完整 `swift test` 共 2,781 項，2,759 通過、22 跳過、0 失敗。正常 paint／erase 每筆各新增一筆 Undo 和一次存檔。[B1 驗測報告](../testing/reports/2026-12-04-0.2.0-brush-races.md)

PR #6 已將 NaN 座標放開的回歸測試補入 `origin/main`（`fc78f8f`）。NaN 與 `-1` 兩例均確認回傳 `false`、清除筆劃且無 Undo。Focused tests 126 項全數通過。完整 `swift test` 共 2,782 項，2,760 通過、22 跳過、0 失敗。Mac 正常退出與 iPad 背景終止後的冷啟保存已有實機證據。仍待補驗的 B1 實機情境是筆劃進行中遭到中斷。[0.2.0 實作計畫](../superpowers/plans/2026-12-04-0.2.0-self-use-stability.md)

## C1 修正驗證

2026-12-06 第三輪。Focused tests `PASS`，138 項中 137 通過、1 跳過。完整 `swift test` `PASS`，2,799 項中 2,789 通過、10 跳過、0 失敗。S1–S4 實際 RAW 預覽的重取樣均達門檻。Mac Release、簽章及隱私掃描均為 `PASS`。Claude 在 `ee1163b` 的 Mac Release 候選以實際點擊複驗，C1-11 與 C1-12 均為 `PASS`。[C1 第三輪修正驗證](../testing/reports/2026-12-05-0.2.0-c1-fixes.md#第三輪-c1-修正2026-12-06)

2026-12-06 第四輪。完整 `swift test` `PASS`，2,799 項中 2,789 通過、10 跳過、0 失敗。Claude 在 `1778173` 獨立重建未簽章 iPad Release，Mac 與 iPad Release 隱私掃描均為 `PASS`。Mac 實際點擊複驗的 S1 近黑取樣、來源確認框與同路徑重建對照均為 `PASS`。選單「還原」可用，實體鍵盤 ⌘Z／⇧⌘Z 在第四輪仍為 `NOT RUN`，本輪實體鍵盤結果另見人工驗收。[Claude Mac 複驗](../testing/reports/2026-12-05-0.2.0-c1-fixes.md#claude-mac-複驗第三四輪)

2026-12-06 第五輪。C1-14 補齊八語 112 鍵並加入原始碼覆蓋測試。C1-13 加上 Mac 十字游標、iPad 懸停十字標記和兩端選取樣式。Focused tests 199 項中 197 通過、2 跳過。完整 `swift test` 2,804 項中 2,781 通過、23 跳過、0 失敗。Mac 與未簽章 iPad Release 隱私掃描為 `PASS`，兩端成品均讀回「儲存狀態」。[第五輪驗證](../testing/reports/2026-12-05-0.2.0-c1-fixes.md#第五輪-c1-修正2026-12-06)

2026-12-07。iPad JPEG 在 `44ba843` 重跑 `PASS`，10／10 成功，系統終止 0 次，有效 n=10，physical footprint 區間峰值最高 670.42 MiB。Mac TIFF、Mac JPEG、iPad TIFF 依使用者決定沿用既有結果。前次 iPad JPEG 組的 `FAIL` 保留。[C1 實機報告](../testing/reports/2026-12-05-0.2.0-c1-fixes.md)

## 下一步

**方案 B 的下一步**：Phase 2 至 4 的 PR 都已合併，Mac 正式版已更新。七項規則已依 [D-052](DECISIONS.md) 開發、合併並裝進 Mac 正式版。iPad 共用寫入鎖已依 [D-053](DECISIONS.md) 開發，Muse 複審已通過，並已合併、裝進 Mac 正式版。iPad 正式版也已更新，使用者在實機確認評分與修圖都保留。建議另用外接磁碟與合成照片測一次存檔中拔除。

iPad 已於 2026-12-23 提前重新簽章並升到 0.3.2（8），取代原訂 2026-12-28 的安排。來源「重新連接…」的實機測試為 `SKIPPED`，待有離線來源時再測。D-051 以外的新開發須使用者核准。下列各波是保留的產品進度與待辦，後續派工須核對實際授權。

已知問題：

- Mac 檢視面板在窄寬度下，較長的滑桿名稱（例如德文）仍會換成兩行。較長的分頁名稱會縮小，標題列的頁名可能被截短。
- Mac 檢視面板的拖曳若被系統取消，下次拖曳可能沿用舊的起始寬度。僅由程式碼判斷，屬原有行為。
- 存檔中斷留下的 `.tmp` 暫存檔只在掃描圖庫時清理，啟動 App 本身不會清理。預設集、書籤、iPad App 內文件、色彩標籤與匯出留下的暫存檔不在清理範圍。
- 磁碟持續寫滿時，每次修改存檔失敗都會再跳一次說明。在結束警告按「取消」後，說明也會再出現一次。
- 同時有三個以上預設集錯誤時，等待中的錯誤可能被後到的取代。建立與編輯預設集的視窗仍直接顯示錯誤，後到的也可能取代前一個。僅由程式碼判斷。

Mac 介面測試須使用獨立 bundle ID，並把 `CFFIXED_USER_HOME` 寫進測試版 `Info.plist` 的 `LSEnvironment` 後重新簽章。只在 `open --env` 指定並不足夠。2026-12-22 系統曾另外啟動一份未隔離的測試版，開啟了正式圖庫索引，3 個圖庫被標為需要重新授權。照片紀錄與書籤未變，仍可存取的圖庫沒有修圖檔寫入。其中仍存在的圖庫在更新到 0.3.2 前已恢復，另外兩個是資料夾已刪除的舊測試圖庫。

產品方向見 [Lightroom 替代路線圖](../superpowers/specs/2026-12-07-lightroom-replacement-roadmap.md)（[D-017](DECISIONS.md#d-017--lumaharbor-targets-a-personal-lightroom-replacement)）。本輪任務見 [下一輪計畫](../superpowers/plans/2026-12-11-next-wave.md)，第 1 波已核准。

第 1 波狀態：

- 完成：W1-0 iPad 重新簽章、W1-1 AI 天空 spike（PR #80）、W1-2 降噪調查（PR #79）、W1-3 遮罩不透明度線性（PR #78）、W1-4 Sony 對焦點讀取器（PR #82）、W1-5 字串測試轉換第一批（PR #81）。
- 完成：W1-6 實機量測與驗收補做（PR #89）。手感、Pencil、實體鍵盤、VoiceOver 實際語音仍為 `BLOCKED`；ProRAW 天空、W1-3 與 T4b 前後對照為 `NOT RUN`。

第 2 波（已核准）：全部完成並安裝（W2-1 PR #85、W2-2 PR #90 與 #91、W2-3 PR #86、W2-4 PR #87）。

第 3 波：W3-1 挑片流程（PR #92、#96、#100）已安裝，第 4 輪修正（PR #100）待實機複驗。W3-3 `EditorSession` 拆檔第一步已合併（PR #95）。W3-2 AI 天空 B 依 [D-021](DECISIONS.md#d-021--w3-2-ai-天空-b背景偵測速度上限與模型來源) 已合併（PR #101）並安裝，待實機驗收。W3-4 大型圖庫記憶體（W1-6 建議排入）待核准。

待使用者決定：

- 是否核准 W3-4 大型圖庫記憶體。
- 降噪調查第 5 節的 6 項決定（0.4.0 開工前）。

待使用者操作或硬體：

- 目視（W1-6 後剩餘）：W2-1 天空遮罩（真實 ProRAW）、W1-3 舊編輯照片外觀前後對照、T4b 調整面板前後對照、T4a 局部分離色調與雙色漸層、G1 透視後手繪、W2-3 iPad 裁切與 T1／T3 拖動手感。W1-6 已 `PASS`：向量示波器、對焦點橫直拍與 ILCE-6400、拉直後筆刷、iPad 鎖定比例裁切行為、無天空提示。
- W3 第 4 輪修正（PR #100）實機複驗：Mac 從多張選取進入編輯器的數字鍵、iPad 比較三種觸點變化、iPad 原地編輯色標與 XMP 寫入、Mac 色點提示，以及不捲動的 iPad 快速切換。VoiceOver 實際語音 `NOT RUN`。
- W3-2 AI 天空 B 實機驗收：iPad 偵測速度（D-021 上限 1 s）與記憶體、M1 Mac 速度、實拍照片邊緣品質與難例集、ProRAW 自動鏡頭校正後的遮罩對齊、VoiceOver。
- iPad 正式版描述檔 2026-12-30 21:37 UTC 到期前重新簽章安裝。
- 是否讓 App 支援開啟 HEIC（W2-1 只能以合成 HEIC 驗證內嵌天空遮罩）。
- SD 卡唯讀匯出與峰值量測等 USB-C Hub 到位後進行。AI-F1 可先手動在 iPad 加入再移除來源，再接回 Mac 查驗。
- 實機手部操作依上表補驗 B1 筆劃中斷、IPAD-F3 放大後遮罩操作、實體鍵盤、Pencil 與 VoiceOver。
- Mac 大型圖庫的次要項目：Shift 跨頁、排序與篩選切換、首批縮圖已在 W1-6 `PASS`；切換來源、方向鍵、選取錨點、空圖庫仍為 `NOT RUN`，可沿用保留的 20,000 張合成圖庫補驗。
- Lightroom Gate 2 等私人參考檔到位，四色滴管與 ROI 色差等合格 RAW 灰卡到位。
