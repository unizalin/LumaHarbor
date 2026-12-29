# LumaHarbor 目前協作狀態

> **LH-OPT-B 接續點**　2026-12-22，Codex 已停止，方案 B 由 Claude Code 接手（[D-048](DECISIONS.md)）。0.3.1（7）與 0.3.2（8）已進入 `origin/main`。Phase 0、Phase 1 與首批量測的紀錄已整理進[任務表](OPTIMIZATION-STATUS.md)與[主計畫](../superpowers/plans/MASTER-PLAN.md)。目前依 [D-051](DECISIONS.md) 執行 Phase 2 至 4。

## 已驗證的產品基準

截至 2026-12-29，最新的產品程式碼是 `81739b3b`（乾淨星空的核心，還沒有畫面會用到），自動測試、兩端建置與 Gemini 審查都通過，還沒安裝。前一個 `3a3210d6`（Mac 星空疊圖）三項也都通過，還沒安裝。再前一個 `67b45c1b`（iPad 批次匯出列出損壞的照片、「已編輯」記號）三項也都通過，在 PR #201，還沒安裝。兩台安裝的是再前一個 `49deb59e`（iPad 批次匯出不再悄悄輸出沒有修圖的照片），三項都通過。再往前三個是 `f13da086`（修圖檔損壞時保留評分、Mac 與 iPad 多選不漏提示）、`a7bb9e91`（iPad 外接資料夾的修圖檔損壞提示）與 `087fbc30`（縮圖與 Mac 掃描的同一問題），三項都通過，已隨這一版安裝。再往前是 `d5e6acf9`（第一次掃描同時處理多張，D-074），三項都通過。再往前四個基準是 `a20d8223`（Mac 先準備好下一張，D-074）、`492eb4fb`（重新連結照片的提示）、`90cdf91e`（搬入 Lightroom 修圖的小修正）與 `ba1e97f9`（Mac 七個視窗，D-075）。再前一個是 `d4002e99`（iPad 視窗與圖庫側欄，D-073），已驗證，以合併後的 `54f44737` 安裝。版本仍是 0.3.2（build 8）。Mac 與實體 iPad 都安裝 `8da2849a`（2026-12-28，紀錄在下方）。版本號沒有變，要分辨新舊須比對執行檔雜湊。實體 iPad 正式版同為 0.3.2（8），描述檔 2027-01-04 08:08 UTC 到期。

2026-12-22 晚間起依 [D-051](DECISIONS.md) 連續執行方案 B Phase 2 至 4。各項結果依完成順序由新到舊列在下面。

<!-- night-2026-12-23 -->
- 2026-12-29 星空疊圖第 3 步：乾淨星空的核心。輸入一張銀河疊圖，另存一張扣掉底光、去掉色斑、降噪並壓淡暗星的 DNG，附上建議的調整值。原檔不變，不連網。撰寫者 Claude，分支 `claude/clean-sky-core`，基底 `37b73d6c`，依 [D-078](DECISIONS.md)，[PR #203](https://github.com/unizalin/LumaHarbor/pull/203)，已合併，還沒安裝。做法、全部數字與限制見[規格](../superpowers/specs/2026-12-28-star-stacking.md)。
  - App 目前沒有畫面會用到它，視窗在第 5 步。圖庫索引、修圖檔格式與既有照片的樣子都沒變。
  - 一併修正第 1 步留下的兩個低項：疊圖視窗關閉後會放掉照片的記憶體；分析讀不到最後一張時，進度文字會走到最後。
  - `PASS`：`81739b3b` 分組與依序測試都是 4,275 項、跳過 44 項、0 失敗（含天空模型）；兩端 Release 建置通過（iPad 未簽署）。
  - `PASS`：兩組實拍、兩種白平衡，每一項門檻都通過。天空色差最多 2.0%（門檻 5%），銀河色噪少 98% 以上（門檻 70%），較亮的星保留 100%、大小最多 +7%，16 像素暗雲反差 106% 以上（門檻 90%）。
  - `PASS`：實體 iPad 用獨立的測量 App（含 `81739b3b`），34 次沒有閃退，每組的第一份結果和 Mac 逐位元相同。每張 3.4 到 6.7 秒，記憶體最高 634 MB；安裝後第一次 18 秒。測量 App 已移除，正式版沒有動。Mac 每張 3.3 到 6.3 秒，最高 1.2 GB。
  - `PASS`：`311b5e1e` 的 Mac 測試版與 iPad 模擬器都操作過（之後只改了還沒有畫面用到的核心）：乾淨星空的檔案打得開、調得動、有存檔，原檔前後相同。Mac 另外疊了 9 張、取消一次，成品和修正前逐位元相同。
  - Gemini 唯讀審查（只傳程式、測試與規格）四次：`FAIL`、`PASS`、`FAIL`、`PASS`（`81739b3b`）。前三次的 15 項全部修正，錯誤都先用測試重現；最重的是很窄的照片會當掉、山脊附近有接縫，以及天空模型看錯時把星空當成地面。最後一次剩兩個低項，留到下一個 PR：找地面時暫時多用約 30 到 60 MB；兩顆亮度和橫向位置完全相同的星，處理順序不固定。
  - 等使用者決定：全黑像素的上限。成品裡看起來全黑的天空像素是 0.33% 到 0.57%，另一組 0.021%。
  - `NOT RUN`：第三組實拍、和天空一樣亮的地面（只用合成照片測過）、Lightroom、安裝。
- 2026-12-29 Mac 新增「疊圖」：把同一片星空的 3 張以上 RAW 疊成一個 DNG，有銀河（星星對齊、雜訊變少）和星軌兩種。撰寫者 Claude，分支 `claude/star-stacking`，基底 `9a860086`，依 [D-078](DECISIONS.md) 的 goal 第 1 步，[PR #202](https://github.com/unizalin/LumaHarbor/pull/202)，已合併（`37b73d6c`），還沒安裝。方法、數字與限制見[規格](../superpowers/specs/2026-12-28-star-stacking.md)。
  - 圖庫索引從第 8 版升到第 9 版，只多一個「疊了幾張」的欄位。修圖檔格式不變，RAW 不會被改。
  - 操作時找到並修好：視窗把選項擠掉、旁白開著時停止回應、疊圖中按 Escape 會關掉整個視窗、只有 3、4 張時亮星旁的黑點、中間那張拍壞時選錯基準、改回選項後按「疊圖」沒有反應。
  - `PASS`：`3a3210d6` 分組與依序測試都是 4,249 項、跳過 44 項、0 失敗（含天空模型）；兩端 Release 建置通過（iPad 未簽署）。
  - `PASS`：合成星空 3、4、5、6、12 張與 16 張全尺寸的門檻全部通過。實拍兩組用了 23／25 與 30／31 張，被略過的三張都是移動過相機；分析 16 與 30 秒，疊銀河 20 與 22 秒，星軌 50 與 55 秒（兩組同時跑），記憶體最高約 2.8 GB，RAW 前後相同。數字都在 `3a3210d6` 量。
  - `PASS`：Mac 測試版（`57e89894`）用實拍照片操作，從選照片到打開成品，含取消、背景繼續、改名、不能寫入的資料夾、少於三張、結束 App。最後版本 `3a3210d6` 也操作過：分析、100 %、算到一半改選項再改回、換成星軌、疊圖、同名自動加 `-1`、完成後選取新檔，以及剛開始與疊到第 5 張時取消，都是 `PASS`；取消後沒有留下檔案，照片前後相同。
  - `PASS`：iPad 模擬器（`6cb5ba75`）：第 8 版索引升級後照片與「已編輯」記號都在；疊圖 DNG 與 RAW 都能打開，調整後有存檔。iPad 還沒有疊圖視窗。
  - Gemini 唯讀審查（只傳程式、測試與規格）七次：前三次 `FAIL`，之後四次 `PASS`。最後一次剩三個低項：一個是測試寫法，已修正；另兩個留到下一個 PR：疊完才回來的資料夾檢查沒有取消、最後一張讀不到時分析的進度文字停在「尋找星星」。
  - `NOT RUN`：實體 iPad、Lightroom、其他語言的畫面、在視窗裡換資料夾、第三組星空。
- 2026-12-28 安裝 `8da2849a`，包含 PR #196 到 #199。使用者核准，撰寫者 Claude，用 `Scripts/install-release.sh`。程式碼與測過的 `49deb59e` 相同，沒有重跑測試。
  - 16:04 Mac `PASS`：0.3.2 (8)，和建置結果相同（執行檔 SHA-256 開頭 `5c593e6a`），簽章有效，能啟動，沒有當機紀錄。168 個資料檔前後相同。5 個來源只有 1 個在線，84 張照片核對相同；另外 4 個離線，`NOT RUN`。
  - 16:11 iPad `PASS`：0.3.2 (8)，簽章有效，能啟動，沒有當機紀錄。394 個資料檔安裝前後相同，啟動後只有 10 張照片的「最後看到時間」改變；319 張照片檔相同。裝置上的執行檔讀不回來，無法比對雜湊；建置的開頭是 `aa14edac`。
  - iPad 換了新的 7 天描述檔。直接重裝不會延長：要先移開本機的舊描述檔，而且 Xcode 必須登入 Apple 帳號，才會發新的。舊檔有備份。
  - 使用者核准一次，從 Mac 結束 iPad 正式版那一個程式後才安裝。
  - `NOT RUN`：在兩台正式版上實際操作。安裝與啟動檢查不能取代功能驗收。
  - 下一步：由使用者試用。
- 後續驗收細節寫入 `docs/testing/reports/`，本頁只更新基準、分支、待完成 gate 與下一步。歷史原文：[2026-12-27 以前](archive/CURRENT-history-2026-12-27.md)、[2026-12-03 以前](archive/CURRENT-history-2026-12-03.md)
- 本頁上限 20 KB。超過時，把較舊的紀錄原文搬到 `archive/`，還沒驗證的項目留在下面的 gate 表。用 `Scripts/check-current.py` 檢查大小與產品基準。

## 進行中的分支

`codex/lh-opt-b-0a` 的文件已收錄在主線，見[核准交接](2026-12-15-lh-opt-b-0a-approval.md)。`codex/lh-031-rc` 已由 PR #103 合併，分支保留。

| 分支 | HEAD | Owner | 狀態 |
| --- | --- | --- | --- |
| `codex/lh-opt-b-15` | `d1d6dab1a63b6bcf399b04d3d384b075b32541a2` | Claude Code（接手 Codex） | 僅本機，未推送，保留為原件。內容已由 `claude/plan-b-docs` 整理送 PR。另有 12 個未提交檔案，是 LH-OPT-B-16 的受驗原件，不得覆寫或清理 |
| `codex/w3-device-recheck` | `e36585350b05a3a3705dd1cc0de426059509d1b9` | Codex App | [PR #97](https://github.com/unizalin/LumaHarbor/pull/97) 草稿，僅報告。第 4 輪修正已由 PR #100 合併，待實機複驗後一併處理 |
| `claude/clean-sky-core` | 看分支本身 | Claude Code | [星空疊圖](../superpowers/specs/2026-12-28-star-stacking.md)第 3 步已由 [PR #203](https://github.com/unizalin/LumaHarbor/pull/203) 合併，等使用者決定何時開始下一步。第 1 步已由 PR #202 合併，第 2 步的小原型只有文件，一起放在這個分支。疊圖本身在實體 iPad 上 `NOT RUN`。之後等使用者開始：第三組照片補測、星空顏色與星圖、iPad 視窗、安裝（[D-078](DECISIONS.md)） |

舊的 `codex/chatgpt-subscription-design` 依 [D-020](DECISIONS.md#d-020--chatgpt-照片分析候選結案移出路線) 結案，本機分支保留為歷史快照。`codex/preview-fluency-2` 與 `codex/local-color-grading` 已分別由 PR #55、#58 合併。

## 尚未通過的 gate

| 狀態 | 尚待驗收的情境 | 證據 |
| --- | --- | --- |
| `NOT RUN` | 在實體 iPad 上操作：一鍵初修（雲層、放平、主角強調、構圖）、連拍挑片與提示、新照片自動出現、縮圖顯示修圖後、搬入 Lightroom 修圖、反轉遮罩與直立橢圓遮罩、App 內照片的旗標與關鍵字、多選修圖、直式貼底面板（D-071）、新版面與視窗（D-072、D-073）、重新連結照片的提示、批次匯出遇到損壞修圖檔的提示與「已編輯」記號（PR #201） | [歷史紀錄](archive/CURRENT-history-2026-12-27.md) |
| `NOT RUN` | Mac 正式版以滑鼠操作：新版面（D-072）、編輯預設與進階篩選視窗、裁切比例、角度與強度滑桿、按住看原圖、工具列「»」內的選單、七個視窗（D-075） | [歷史紀錄](archive/CURRENT-history-2026-12-27.md) |
| `NOT RUN` | 旁白實際操作、外接鍵盤（含 Escape 鍵）、iPad mini、分割畫面、iOS 17、macOS 14 | [歷史紀錄](archive/CURRENT-history-2026-12-27.md) |
| `NOT RUN` | 實體 iPad 第一次掃描的速度與記憶體，以及先準備好下一張（量過才開啟） | [方案](../superpowers/plans/2026-12-25-optimization-proposal.md) |
| `NOT RUN` | 外接磁碟、網路磁碟或雲端資料夾：第一次掃描、快速重掃、新照片、存檔中拔除、對照檔保護 | [歷史紀錄](archive/CURRENT-history-2026-12-27.md) |
| `NOT RUN` | 和 Lightroom 實際畫面比較、備份還原，以及新增翻譯的母語者檢查 | [歷史紀錄](archive/CURRENT-history-2026-12-27.md) |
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

## 下一步

已知問題：

- Mac 檢視面板在窄寬度下，較長的滑桿名稱（例如德文）仍會換成兩行。較長的分頁名稱會縮小，標題列的頁名可能被截短。
- Mac 檢視面板的拖曳若被系統取消，下次拖曳可能沿用舊的起始寬度。僅由程式碼判斷，屬原有行為。
- 存檔中斷留下的 `.tmp` 暫存檔只在掃描圖庫時清理，啟動 App 本身不會清理。預設集、書籤、iPad App 內文件、色彩標籤與匯出留下的暫存檔不在清理範圍。
- 磁碟持續寫滿時，每次修改存檔失敗都會再跳一次說明。在結束警告按「取消」後，說明也會再出現一次。
- 同時有三個以上預設集錯誤時，等待中的錯誤可能被後到的取代。建立與編輯預設集的視窗仍直接顯示錯誤，後到的也可能取代前一個。僅由程式碼判斷。
- 12 月 26、27 日看到、還沒改的舊行為，細節見[歷史紀錄](archive/CURRENT-history-2026-12-27.md)：
  - 評分改到不符合篩選時，照片會留到下次重新整理；換篩選後看不到的照片仍算在「已選取」裡，批次操作也會改到它們。
  - 「拷貝／貼上設定」的色溫是相同變化量，不是相同 K 值。
  - 裁切框貼齊照片邊緣時，四角的圓點只看得到一半。最大字級時，部分 iPad 圖示會重疊，按鈕文字會一字一行。

Mac 介面測試一律用 `Scripts/run-isolated-mac.sh <測試資料夾>` 開啟。它使用獨立 bundle ID，並把 `CFFIXED_USER_HOME` 寫進測試版 `Info.plist` 的 `LSEnvironment` 後重新簽章。只在 `open --env` 指定並不足夠。2026-12-22 系統曾另外啟動一份未隔離的測試版，開啟了正式圖庫索引，3 個圖庫被標為需要重新授權。照片紀錄與書籤未變，仍可存取的圖庫沒有修圖檔寫入。其中仍存在的圖庫在更新到 0.3.2 前已恢復，另外兩個是資料夾已刪除的舊測試圖庫。

產品方向見 [Lightroom 替代路線圖](../superpowers/specs/2026-12-07-lightroom-replacement-roadmap.md)（[D-017](DECISIONS.md#d-017--lumaharbor-targets-a-personal-lightroom-replacement)）。本輪任務見 [下一輪計畫](../superpowers/plans/2026-12-11-next-wave.md)，第 1 波已核准。

待使用者決定：

- 是否核准 W3-4 大型圖庫記憶體。
- 降噪調查第 5 節的 6 項決定（0.4.0 開工前）。
- 日文與韓文的「重新命名」譯成「命名規則」，因為和匯出視窗共用同一個字，要不要分開。

待使用者操作或硬體：

- 目視（W1-6 後剩餘）：W2-1 天空遮罩（真實 ProRAW）、W1-3 舊編輯照片外觀前後對照、T4b 調整面板前後對照、T4a 局部分離色調與雙色漸層、G1 透視後手繪、W2-3 iPad 裁切與 T1／T3 拖動手感。W1-6 已 `PASS`：向量示波器、對焦點橫直拍與 ILCE-6400、拉直後筆刷、iPad 鎖定比例裁切行為、無天空提示。
- W3 第 4 輪修正（PR #100）實機複驗：Mac 從多張選取進入編輯器的數字鍵、iPad 比較三種觸點變化、iPad 原地編輯色標與 XMP 寫入、Mac 色點提示，以及不捲動的 iPad 快速切換。VoiceOver 實際語音 `NOT RUN`。
- W3-2 AI 天空 B 實機驗收：iPad 偵測速度（D-021 上限 1 s）與記憶體、M1 Mac 速度、實拍照片邊緣品質與難例集、ProRAW 自動鏡頭校正後的遮罩對齊、VoiceOver。
- iPad 正式版描述檔 2027-01-04 08:08 UTC 到期，之後要重新簽章安裝。
- 是否讓 App 支援開啟 HEIC（W2-1 只能以合成 HEIC 驗證內嵌天空遮罩）。
- SD 卡唯讀匯出與峰值量測等 USB-C Hub 到位後進行。AI-F1 可先手動在 iPad 加入再移除來源，再接回 Mac 查驗。
- 實機手部操作依上表補驗 B1 筆劃中斷、IPAD-F3 放大後遮罩操作、實體鍵盤、Pencil 與 VoiceOver。
- Mac 大型圖庫的次要項目：Shift 跨頁、排序與篩選切換、首批縮圖已在 W1-6 `PASS`；切換來源、方向鍵、選取錨點、空圖庫仍為 `NOT RUN`，可沿用保留的 20,000 張合成圖庫補驗。
- Lightroom Gate 2 等私人參考檔到位，四色滴管與 ROI 色差等合格 RAW 灰卡到位。
