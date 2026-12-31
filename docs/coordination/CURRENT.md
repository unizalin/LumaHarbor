# LumaHarbor 目前協作狀態

> **LH-OPT-B 接續點**　2026-12-22，Codex 已停止，方案 B 由 Claude Code 接手（[D-048](DECISIONS.md)）。0.3.1（7）與 0.3.2（8）已進入 `origin/main`。Phase 0、Phase 1 與首批量測的紀錄已整理進[任務表](OPTIMIZATION-STATUS.md)與[主計畫](../superpowers/plans/MASTER-PLAN.md)。目前依 [D-051](DECISIONS.md) 執行 Phase 2 至 4。

## 已驗證的產品基準

截至 2026-12-30，最新的產品程式碼是 `4ad0c70d`（iPad 的星空疊圖與星空顏色視窗），自動測試、兩端建置與 Gemini 審查都通過，以合併後的 `b8dbba25` 安裝在 Mac 與實體 iPad（紀錄在下方）。這一版也包含先前還沒安裝的 `d0ce5044`（星星亮度與兩個版本）、`e9d26cd4`（星空顏色與星圖）、`fd92d059`（有燈、屋頂和亮地面的星空）、`b2e052c7`（只疊 3 到 5 張）、`81739b3b`（乾淨星空的核心）、`3a3210d6`（Mac 星空疊圖）與 `67b45c1b`（iPad 批次匯出列出損壞的照片，PR #201），三項都通過。再前一個是 `49deb59e`（iPad 批次匯出不再悄悄輸出沒有修圖的照片），三項都通過。再往前三個是 `f13da086`（修圖檔損壞時保留評分、Mac 與 iPad 多選不漏提示）、`a7bb9e91`（iPad 外接資料夾的修圖檔損壞提示）與 `087fbc30`（縮圖與 Mac 掃描的同一問題），三項都通過，已隨這一版安裝。再往前是 `d5e6acf9`（第一次掃描同時處理多張，D-074），三項都通過。再往前四個基準是 `a20d8223`（Mac 先準備好下一張，D-074）、`492eb4fb`（重新連結照片的提示）、`90cdf91e`（搬入 Lightroom 修圖的小修正）與 `ba1e97f9`（Mac 七個視窗，D-075）。再前一個是 `d4002e99`（iPad 視窗與圖庫側欄，D-073），已驗證，以合併後的 `54f44737` 安裝。版本仍是 0.3.2（build 8），版本號沒有變，要分辨新舊須比對執行檔雜湊。iPad 描述檔 2027-01-04 08:08 UTC 到期。

2026-12-22 晚間起依 [D-051](DECISIONS.md) 連續執行方案 B Phase 2 至 4。各項結果依完成順序由新到舊列在下面。

<!-- night-2026-12-23 -->
- 2026-12-30 安裝 `b8dbba25`（星空疊圖第 7 步）。使用者確認兩台都已關閉後，各安裝一次，安裝前先備份。
  - `PASS`：Mac，執行檔 `b2aa75a0`，和建置結果相同，已啟動。備份 `mac-before-b8dbba25`。155 筆照片紀錄都在；連得上的來源，照片檔與修圖檔相同。另外三個來源離線，`NOT RUN`。
  - `PASS`：實體 iPad，執行檔 `a3464aa5`，已啟動。備份 `ipad-before-b8dbba25`。395 個資料檔與 319 個文件都在，文件全部相同，18 筆照片紀錄都在。
  - 兩台的安裝腳本最後都回報 `DIFFERENT`，因為索引第一次打開時從第 8 版升到第 9 版（多一欄 `stacked_photo_count`）。逐欄核對後，照片紀錄只有「上次看到的時間」變了。
  - `NOT RUN`：在兩台正式版上操作新視窗。
- 2026-12-30 星空疊圖第 6 步：iPad 的「星空疊圖」與「星空顏色與星圖」視窗，修圖畫面的星圖。撰寫者 Codex（Sol），Claude 驗收並修正，分支 `codex/pad-star-windows`，基底 `b529944e`，依 [D-080](DECISIONS.md)，[PR #208](https://github.com/unizalin/LumaHarbor/pull/208)，已合併。做法與限制見[規格第 7 節](../superpowers/specs/2026-12-28-star-stacking.md)。
  - `PASS`：`4ad0c70d` 分組與依序測試都是 4,383 項、跳過 44 項、0 失敗（含天空模型）；兩端 Release 建置通過（iPad 未簽署）。
  - `PASS`：iPad 模擬器操作兩個視窗：疊圖、停止、退到背景再回來、100% 預覽、兩個版本、滑桿與重設、極光、按住看調整前、存檔並自動打開、App 複本、存檔失敗的提示、重開後再調、直向、橫向、最大字級、鍵盤。RAW 與舊疊圖前後相同，沒有閃退。最後一行修正（關閉修圖畫面的時機）只有自動測試與審查，沒有再操作。
  - `PASS`：Mac 測試版（`4ad0c70d`）兩個視窗都能存檔，存出的星空照片和 `d0ce5044` 的逐位元相同，舊檔前後相同。
  - `PASS`：實體 iPad（8 GB）用量測 App 跑同一份核心：25 張 55 秒、31 張 113 秒、7 張 46 秒，記憶體最高 1,955 MB（上限 5,369 MB），沒有閃退，也沒有記憶體警告。
  - Gemini 唯讀審查（只傳程式與測試）五次：前三次要求修改，問題都已修正；第四次 `PASS`，留下 2 個低項沒有改；第五次（`4ad0c70d`）`PASS`。
  - `NOT RUN`：在實體 iPad 上操作這兩個視窗、旁白與切換控制、系統真的用完背景時間、多個 App 視窗、從「檔案」選不是來源的資料夾。
- 2026-12-30 「星空顏色與星圖」視窗加「星星亮度」滑桿與「終極版」「自然版」（Mac）。撰寫者 Claude，分支 `claude/star-looks`，基底 `82f28979`，依 [D-080](DECISIONS.md)，[PR #207](https://github.com/unizalin/LumaHarbor/pull/207)，已合併。全部數字與限制見[規格](../superpowers/specs/2026-12-28-star-stacking.md)。
  - `PASS`：星星亮度 100% 時，三組實拍的成品和改之前逐位元相同；只調星星亮度，銀河與天空不變，星星旁沒有黑圈。
  - `PASS`：全黑像素最多 0.58%（上限 0.8%）；終極版顆粒是自然版的 1.00 到 1.19 倍（上限 1.5）；兩版的極光色相差 1 到 2 度（上限 3）；三組實拍的極光都判斷正確。
  - 舊門檻用原預設值量，三組每一項 `PASS`。兩個版本的預設值低於舊門檻的地方，使用者已同意，用滑桿就能調回（D-080）。
  - `PASS`：`d0ce5044` 分組與依序測試都是 4,365 項、跳過 44 項、0 失敗（含天空模型）；兩端 Release 建置通過（iPad 未簽署）。
  - `PASS`：Mac 測試版（`d0ce5044`）用滑鼠拖動滑桿、重設、換版本、還原全部真星、存檔，成品和量過的那張逐位元相同，舊照片前後相同。iPad 模擬器打開兩張成品、調曝光、換照片，設定有留著，照片前後相同。沒有閃退。
  - Gemini 唯讀審查（只傳程式與測試）兩次：第一次要求修改，已修正並補測試；第二次（`d0ce5044`）`PASS`，留下 2 個不影響使用的低項沒有改。
  - 已知限制：沒有天空模型、暗地面又占一半以上時，極光可能判斷錯。App 一定附有模型。
  - `NOT RUN`：薄雲、城市光害、樹、Lightroom。
- 2026-12-30 星空疊圖第 5 步：星表、認星、依星星校準顏色與星圖（Mac）。撰寫者 Claude，分支 `claude/star-colors-map`，基底 `83dc8571`，依 [D-078](DECISIONS.md)，[PR #206](https://github.com/unizalin/LumaHarbor/pull/206)，已合併。全部數字與限制見[規格](../superpowers/specs/2026-12-28-star-stacking.md)。
  - 星表由使用者同意後從 Wikidata（CC0）下載，8,469 顆星，280 KB，放在 App 裡。App 不連網。
  - `PASS`：認星。14 到 85 mm 各 100 個方向全部認出，認錯 0；三組實拍都認出，誤差 1.0 到 1.1 像素。
  - `PASS`：三組實拍與 3、4、5 張共 9 份成品，每項清理門檻都通過，沒有放寬。
  - `PASS`：顏色，門檻依 [D-079](DECISIONS.md) 把星星合起來算。兩組照片裡相同的星最多差 5.7%（門檻 10%），沒參與校準的星和星表最多差 2.6%（門檻 4%）。逐顆只記錄：藍色中間那一顆差 14.3% 和 15.5%。
  - `PASS`：`e9d26cd4` 分組與依序測試都是 4,357 項、跳過 44 項、0 失敗（含天空模型）；兩端 Release 建置通過（iPad 未簽署）。
  - `PASS`：Mac 測試版（`e9d26cd4`）開星圖、打開視窗、存檔、新照片自動打開、取消，舊檔前後相同。iPad 模擬器（`e9d26cd4`）調整、復原、換照片，照片前後相同。沒有閃退。
  - Gemini 唯讀審查（只傳程式與測試）：演算法兩次，最後 `PASS`；視窗與圖庫八次，前七次裡六次要求修改，問題都先用測試重現再修正，最後一次（`e9d26cd4`）`PASS`，留下 4 個低項沒有改。
  - `NOT RUN`：薄雲、城市光害、樹、實體 iPad、iPad 的視窗（第 6 步）、Lightroom、鍵盤操作「調整前」、搜尋城市時按 Return。
- 後續驗收細節寫入 `docs/testing/reports/`，本頁只更新基準、分支、待完成 gate 與下一步。歷史原文：[2026-12-28 起](archive/CURRENT-history-2026-12-29.md)、[2026-12-27 以前](archive/CURRENT-history-2026-12-27.md)、[2026-12-03 以前](archive/CURRENT-history-2026-12-03.md)
- 本頁上限 20 KB。超過時，把較舊的紀錄原文搬到 `archive/`，還沒驗證的項目留在下面的 gate 表。用 `Scripts/check-current.py` 檢查大小與產品基準。

## 進行中的分支

`codex/lh-opt-b-0a` 的文件已收錄在主線，見[核准交接](2026-12-15-lh-opt-b-0a-approval.md)。`codex/lh-031-rc` 已由 PR #103 合併，分支保留。

| 分支 | HEAD | Owner | 狀態 |
| --- | --- | --- | --- |
| `codex/lh-opt-b-15` | `d1d6dab1a63b6bcf399b04d3d384b075b32541a2` | Claude Code（接手 Codex） | 僅本機，未推送，保留為原件。內容已由 `claude/plan-b-docs` 整理送 PR。另有 12 個未提交檔案，是 LH-OPT-B-16 的受驗原件，不得覆寫或清理 |
| `codex/w3-device-recheck` | `e36585350b05a3a3705dd1cc0de426059509d1b9` | Codex App | [PR #97](https://github.com/unizalin/LumaHarbor/pull/97) 草稿，僅報告。第 4 輪修正已由 PR #100 合併，待實機複驗後一併處理 |
| `claude/brightness-range-decimals` | `e3008e71` | Claude | [PR #212](https://github.com/unizalin/LumaHarbor/pull/212)，未合併。遮罩的亮度範圍（最小值、最大值）與水平、垂直位置顯示兩位小數，基底 `1dac3498`。`PASS`：4,384 項測試（跳過 44；最後 3 項因每組 8 分鐘上限另外補跑）、兩端建置、Mac 測試版操作。`NOT RUN`：iPad 畫面、交叉審查。合併時才更新產品基準 |

舊的 `codex/chatgpt-subscription-design` 依 [D-020](DECISIONS.md#d-020--chatgpt-照片分析候選結案移出路線) 結案，本機分支保留為歷史快照。`codex/preview-fluency-2` 與 `codex/local-color-grading` 已分別由 PR #55、#58 合併。

## 尚未通過的 gate

| 狀態 | 尚待驗收的情境 | 證據 |
| --- | --- | --- |
| `NOT RUN` | 星空疊圖、乾淨星空與星空顏色：薄雲、城市光害、樹、在實體 iPad 上操作兩個視窗、用 Lightroom 打開成品、其他語言的畫面、在疊圖視窗裡換資料夾、鍵盤操作 | [規格](../superpowers/specs/2026-12-28-star-stacking.md) |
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
