# LumaHarbor 目前協作狀態

> **LH-OPT-B 接續點**　2026-12-22，Codex 已停止，方案 B 由 Claude Code 接手（[D-048](DECISIONS.md)）。0.3.1（7）與 0.3.2（8）已進入 `origin/main`。Phase 0、Phase 1 與首批量測的紀錄已整理進[任務表](OPTIMIZATION-STATUS.md)與[主計畫](../superpowers/plans/MASTER-PLAN.md)。目前依 [D-051](DECISIONS.md) 執行 Phase 2 至 4。

## 已驗證的產品基準

截至 2026-12-31，最新的產品程式碼是 `6b9079e0`（縮小匯出的邊緣亮線、搬入 Lightroom 修圖的視窗），自動測試、兩端建置與 Codex 審查都通過，只在分支上，未合併、未安裝（紀錄在下方）。兩端目前安裝的是 `1ba5c0fa`（遮罩筆刷不再斷成點、遮罩欄位顯示兩位小數），三項都通過，由 [PR #216](https://github.com/unizalin/Rinascura/pull/216) 合併，以合併後的 `80958012` 安裝在 Mac 與實體 iPad（紀錄在下方）。再前一版是 `0d3fad27`（改名 Rinascura 與新圖示，由 PR #213 合併），三項都通過，以 `68091dca` 安裝過。更早一版是 `4ad0c70d`（iPad 的星空疊圖與星空顏色視窗），以 `b8dbba25` 安裝過，也包含先前還沒安裝的 `d0ce5044`（星星亮度與兩個版本）、`e9d26cd4`（星空顏色與星圖）、`fd92d059`（有燈、屋頂和亮地面的星空）、`b2e052c7`（只疊 3 到 5 張）、`81739b3b`（乾淨星空的核心）、`3a3210d6`（Mac 星空疊圖）與 `67b45c1b`（iPad 批次匯出列出損壞的照片，PR #201），三項都通過。再前一個是 `49deb59e`（iPad 批次匯出不再悄悄輸出沒有修圖的照片），三項都通過。再往前三個是 `f13da086`（修圖檔損壞時保留評分、Mac 與 iPad 多選不漏提示）、`a7bb9e91`（iPad 外接資料夾的修圖檔損壞提示）與 `087fbc30`（縮圖與 Mac 掃描的同一問題），三項都通過，已隨這一版安裝。再往前是 `d5e6acf9`（第一次掃描同時處理多張，D-074），三項都通過。再往前四個基準是 `a20d8223`（Mac 先準備好下一張，D-074）、`492eb4fb`（重新連結照片的提示）、`90cdf91e`（搬入 Lightroom 修圖的小修正）與 `ba1e97f9`（Mac 七個視窗，D-075）。再前一個是 `d4002e99`（iPad 視窗與圖庫側欄，D-073），已驗證，以合併後的 `54f44737` 安裝。版本仍是 0.3.2（build 8），版本號沒有變，要分辨新舊須比對執行檔雜湊。iPad 描述檔 2027-01-04 08:08 UTC 到期。

2026-12-22 晚間起依 [D-051](DECISIONS.md) 連續執行方案 B Phase 2 至 4。各項結果依完成順序由新到舊列在下面。

<!-- night-2026-12-23 -->
- 2026-12-31 修好縮小匯出的邊緣亮線，以及「搬入 Lightroom 修圖」視窗。撰寫者 Claude，分支 `claude/export-edge-lightroom-window`，基底 `0dbdb0cd`，[PR #218](https://github.com/unizalin/Rinascura/pull/218)，未合併。
  - 匯出：縮小後的每一邊剛好填滿整數像素。原本最外一排半透明，JPEG 是亮線，TIFF 是暗線。裁切後的照片不再超過尺寸上限。沒有設上限的匯出不變。Mac 與 iPad 共用。
  - 視窗（只有 Mac）：高度跟著內容，內容最高 540。原本停在第一步的高度 225，照片與選項被藏住，並重複重算版面。匯入中按 Escape 一定會停止匯入。
  - `PASS`：完整測試 4,412 項、跳過 44 項、0 失敗（含天空模型）；兩端 Release 建置通過（iPad 未簽署）。
  - `PASS`：真實 RAW（4000×6000）以最終版匯出，限高 2048 是 1365×2048，裁切後限高 1000 是 767×1000，JPEG 與 TIFF 四邊都和內側同色。
  - `PASS`：測試 App 開最終版視窗，重算警告由 168 次變成 0，內容全部看得到（635 點高）。較早的版本在 Mac 隔離測試版操作過：匯出一張、搬入 2 張，RAW 與 `.xmp` 不變。
  - Codex 唯讀審查（只傳這次的差異與程式）七輪，前六輪要求修改，都已處理；第七輪 `PASS`。
  - `NOT RUN`：開著旁白操作視窗（原本的卡住沒有重現，只重現了版面重算）、實體 iPad 匯出、合併與安裝。
- 2026-12-31 安裝 `80958012`（遮罩筆刷與兩位小數）。使用者同意後，兩端各安裝一次，安裝前先備份。
  - `PASS`：Mac，執行檔 `f6b576d5`，和建置結果相同，已啟動，沒有當機紀錄。備份 `mac-before-80958012`。185 個資料檔相同，6 個來源與 166 筆照片紀錄都在。連得上的 2 個來源，照片檔與修圖檔相同；另外 4 個離線，`NOT RUN`。
  - `PASS`：實體 iPad，執行檔 `ab4633a8`，已啟動。備份 `ipad-before-80958012`。389 個資料檔與 319 個文件安裝前後相同，啟動後只有 10 張照片的「上次看到的時間」改變。14 筆照片紀錄都在。
  - iPad 的 App 滑掉後又仍在執行，和上次相同。使用者同意後，從 Mac 正常結束那一個程式一次，才備份與安裝。描述檔到期日不變。
  - `NOT RUN`：在兩台正式版上實際操作。
  - 下一步：使用者在兩台試用遮罩筆刷，並把 `Rinascura.app` 重新放進 Dock。
- 2026-12-31 整合 PR #210、#211、#212（遮罩筆刷的斷點、欄位的兩位小數、介面規則文件）。撰寫者 Claude，分支 `claude/integrate-mask-fixes`，基底 `30ab1d87`，[PR #216](https://github.com/unizalin/Rinascura/pull/216)，已合併。產品程式和三個 PR 的逐字相同，依 [D-081](DECISIONS.md)。
  - `PASS`：`1ba5c0fa` 完整測試 4,402 項、跳過 44 項、0 失敗（含天空模型）；兩端 Release 建置通過（iPad 未簽署）。之後只補 2 項筆畫測試（`8ae367e9`），相關的 19 項通過。
  - `PASS`：Mac 隔離測試版。快速畫的一筆只記到 5 個點，預覽與匯出都是連續的；同一份修圖用修正前的版本（`68091dca`）打開，只有 5 個圓點。0.36、0.02、0.08 都照輸入顯示。RAW 與修圖檔前後相同。
  - `PASS`：iPad 模擬器，同樣 5 個點的一筆是連續的，四個欄位都顯示兩位小數。
  - Gemini 唯讀審查（只傳程式與測試）兩次：第一次要求修改；第二次（`8ae367e9`）`PASS`。
  - 已知限制：預覽與匯出的筆畫柔邊可能有很小的差異。模擬 180 筆，7 筆的遮罩差超過 0.02，最大 0.10，最多占筆畫的 1.7%。
  - 沒有改：遮罩的範圍、半徑、尺寸仍只顯示一位小數，0.02 會顯示成 0.0。
  - `NOT RUN`：在實體 iPad 上操作。
- 2026-12-31 GitHub 倉庫改名為 `unizalin/Rinascura`（[D-083](DECISIONS.md)）。舊網址會自動轉址，未合併的 PR 都還在。這台 Mac 的 `origin` 已指向新網址。只改文件，不需要重新安裝。
  - 專案資料夾不改名，因為正式圖庫的來源 `Sony-ARW`（82 張）在裡面。使用者選擇只加捷徑 `Rinascura`，指到原資料夾。`PASS`：照片數量與圖庫記錄的路徑都沒變。
- 2026-12-31 改名 Rinascura，換成「暗穹破曉」圖示。撰寫者 Claude，分支 `claude/rinascura-rebrand`，基底 `1dac3498`，依 [D-082](DECISIONS.md)，[PR #213](https://github.com/unizalin/Rinascura/pull/213)，已合併。全部結果、限制、升級與回復方式見[驗收報告](../testing/reports/2026-12-31-rinascura-rename.md)。
  - 只改看得到的名稱與圖樣。識別碼、執行檔名稱、資料路徑、偏好設定與檔案格式都沒改，沒有搬移資料。
  - `PASS`：舊版建立並修過的圖庫，換成新版後在隔離的 Mac 與 iPad 模擬器打開，照片、修圖、評分、預設集、授權都在，可以繼續修圖、匯出與重開。兩端也能退回舊版。
  - `PASS`：`0d3fad27` 完整測試 4,390 項、跳過 44 項、0 失敗（含天空模型）；安裝腳本測試 66 項；Mac 與 iPad 的 Debug、Release 建置都通過（iPad 未簽署）。
  - Gemini 唯讀審查（只傳程式、文字檔與測試）三輪，前兩輪要求修改，都已修正；第三輪（`0d3fad27`）`PASS`。
  - `NOT RUN`：macOS 14 與 15、旁白實際操作。
- 後續驗收細節寫入 `docs/testing/reports/`，本頁只更新基準、分支、待完成 gate 與下一步。歷史原文：[2026-12-28 到 12-31](archive/CURRENT-history-2026-12-29.md)、[2026-12-27 以前](archive/CURRENT-history-2026-12-27.md)、[2026-12-03 以前](archive/CURRENT-history-2026-12-03.md)
- 本頁上限 20 KB。超過時，把較舊的紀錄原文搬到 `archive/`，還沒驗證的項目留在下面的 gate 表。用 `Scripts/check-current.py` 檢查大小與產品基準。

## 進行中的分支

`codex/lh-opt-b-0a` 的文件已收錄在主線，見[核准交接](2026-12-15-lh-opt-b-0a-approval.md)。`codex/lh-031-rc` 已由 PR #103 合併，分支保留。

| 分支 | HEAD | Owner | 狀態 |
| --- | --- | --- | --- |
| `codex/lh-opt-b-15` | `d1d6dab1a63b6bcf399b04d3d384b075b32541a2` | Claude Code（接手 Codex） | 僅本機，未推送，保留為原件。內容已由 `claude/plan-b-docs` 整理送 PR。另有 12 個未提交檔案，是 LH-OPT-B-16 的受驗原件，不得覆寫或清理 |
| `codex/w3-device-recheck` | `e36585350b05a3a3705dd1cc0de426059509d1b9` | Codex App | [PR #97](https://github.com/unizalin/Rinascura/pull/97) 草稿，僅報告。第 4 輪修正已由 PR #100 合併，待實機複驗後一併處理 |

舊的 `codex/chatgpt-subscription-design` 依 [D-020](DECISIONS.md#d-020--chatgpt-照片分析候選結案移出路線) 結案，本機分支保留為歷史快照。`codex/preview-fluency-2` 與 `codex/local-color-grading` 已分別由 PR #55、#58 合併。

## 尚未通過的 gate

| 狀態 | 尚待驗收的情境 | 證據 |
| --- | --- | --- |
| `NOT RUN` | 星空疊圖、乾淨星空與星空顏色：薄雲、城市光害、樹、在實體 iPad 上操作兩個視窗、用 Lightroom 打開成品、其他語言的畫面、在疊圖視窗裡換資料夾、鍵盤操作、iPad 的旁白與切換控制、系統用完背景時間、多個 App 視窗、從「檔案」選不是來源的資料夾 | [規格](../superpowers/specs/2026-12-28-star-stacking.md) |
| `NOT RUN` | 在實體 iPad 上操作：一鍵初修（雲層、放平、主角強調、構圖）、連拍挑片與提示、新照片自動出現、縮圖顯示修圖後、搬入 Lightroom 修圖、反轉遮罩與直立橢圓遮罩、App 內照片的旗標與關鍵字、多選修圖、直式貼底面板（D-071）、新版面與視窗（D-072、D-073）、重新連結照片的提示、批次匯出遇到損壞修圖檔的提示與「已編輯」記號（PR #201） | [歷史紀錄](archive/CURRENT-history-2026-12-27.md) |
| `NOT RUN` | Mac 正式版以滑鼠操作：新版面（D-072）、編輯預設與進階篩選視窗、裁切比例、角度與強度滑桿、按住看原圖、工具列「»」內的選單、七個視窗（D-075） | [歷史紀錄](archive/CURRENT-history-2026-12-27.md) |
| `NOT RUN` | 旁白實際操作、外接鍵盤（含 Escape 鍵）、iPad mini、分割畫面、iOS 17、macOS 14 | [歷史紀錄](archive/CURRENT-history-2026-12-27.md) |
| `NOT RUN` | 實體 iPad 第一次掃描的速度與記憶體，以及先準備好下一張（量過才開啟） | [方案](../superpowers/plans/2026-12-25-optimization-proposal.md) |
| `NOT RUN` | 外接磁碟、網路磁碟或雲端資料夾：第一次掃描、快速重掃、新照片、存檔中拔除、對照檔保護 | [歷史紀錄](archive/CURRENT-history-2026-12-27.md) |
| `NOT RUN` | 和 Lightroom 實際畫面比較、備份還原，以及新增翻譯的母語者檢查 | [歷史紀錄](archive/CURRENT-history-2026-12-27.md) |
| `NOT RUN` | PR #111 在實體 iPad 的來源重新連接（選對與選錯資料夾）、預設集匯入、備份匯出與還原 | [PR #111](https://github.com/unizalin/Rinascura/pull/111) |
| `NOT RUN` | IPAD-F2 從唯讀外接 SD 卡批次匯出全解析度照片並量測記憶體峰值。需要 iPad 同時接外接卡與 Mac（USB-C Hub） | [iPad 實機複驗](../testing/reports/2026-12-09-ipad-device-recheck.md#結果) |
| `BLOCKED` | IPAD-F3 在實體 iPad 放大後用 Pencil 平移 | [iPad 實機複驗](../testing/reports/2026-12-09-ipad-device-recheck.md#結果) |
| `NOT RUN` | IPAD-F3 在實體 iPad 放大後拖曳遮罩把手與操作筆刷 | [iPad 實機複驗](../testing/reports/2026-12-09-ipad-device-recheck.md#結果) |
| `BLOCKED` | iPad 實體鍵盤輸入局部數值（2.5）、同步後 Return 與 ⌘Z（3.9）、曝光欄 Return 提交與 Esc 取消 | [iPad 實機驗收](../testing/reports/2026-12-08-ipad-device-acceptance.md#逐項結果) · [曝光欄鍵盤補測](../testing/reports/2026-11-28-mac-ipad-input-legibility.md#實體-ipad-鍵盤遠端補測) |
| `BLOCKED` | AI-F1 實機複驗從 iPad 加入再移除 SD 卡根目錄來源，接回 Mac 檢查空管理檔是否清理 | [iPad 實機複驗](../testing/reports/2026-12-09-ipad-device-recheck.md#結果) |
| `BLOCKED` | Mac F4 在數值欄用實體鍵盤進行注音組字 | [AI 補驗](../testing/reports/2026-12-08-ai-acceptance-sweep.md#結果) |
| `BLOCKED` | iPad 窄窗、最大字級時以 VoiceOver 手指直通繪製與擦除遮罩 | [iPad 驗測報告](../testing/reports/2026-11-28-mac-ipad-input-legibility.md) |
| `FAIL` | Lightroom Gate 2 正式 neutral 4/4，Adobe renderer 維持關閉。2026-12-09 的下一輪隔離為 `BLOCKED`：缺少 Git 外的私人 reference（[PR #22](https://github.com/unizalin/Rinascura/pull/22)） | [Lightroom 驗測報告](../testing/reports/2026-09-19-lightroom-neutral-raw-baseline-v1.md#layer-isolation-and-independent-hold-out2026-09-22) |
| `FAIL` | Lightroom Gate 2 獨立 hold-out，校正產物未接納 | [Lightroom 驗測報告](../testing/reports/2026-09-19-lightroom-neutral-raw-baseline-v1.md#layer-isolation-and-independent-hold-out2026-09-22) |
| `NOT RUN` | Lightroom XMP effect／final、Mac／iPad 像素對等及 renderer 開啟後的實機驗收 | [Lightroom 驗測報告](../testing/reports/2026-09-19-lightroom-neutral-raw-baseline-v1.md) |
| `BLOCKED` | PR #2 延後的受控四色滴管與晚到結果。缺合格 RAW 灰卡素材 | [筆刷效能驗收](../testing/reports/2026-10-07-brush-preview-performance-fix.md#gate-狀態) |
| `BLOCKED` | B1 在 Mac 與實體 iPad 畫到一半時中斷筆劃。涵蓋切圖、切工具、建立快照、取消與關閉編輯器或 App。重開後確認未完成的筆劃及晚到結果未寫入，先前已儲存的編輯與快照仍在 | [B1 規格](../superpowers/specs/2026-12-04-0.2.0-self-use-stability.md#b1-pr-2-進行中筆劃競態) · [B1 自動驗測報告](../testing/reports/2026-12-04-0.2.0-brush-races.md) |
| `BLOCKED` | PR #2 實體 Pencil 與真機前景效能量測。需要實體 iPad 與 Pencil | [筆刷效能驗收](../testing/reports/2026-10-07-brush-preview-performance-fix.md#gate-狀態) |
| `BLOCKED` | 合格灰卡與指定 ROI 的色差驗收。缺合格 RAW 灰卡素材 | [筆刷效能驗收](../testing/reports/2026-10-07-brush-preview-performance-fix.md#gate-狀態) |

PR #2 的延後項沿用 [D-014](DECISIONS.md#d-014--pr-2-may-enter-main-as-a-bounded-alpha-exception)。後續 iPad 窄窗、遮罩保存與部分 VoiceOver 控制已有個別驗測紀錄。

## 下一步

已知問題：

- 裁切後再加浮水印，匯出尺寸不對：6000×4000 裁成 1800×1200，實際是 2583×3564。浮水印文字太長時也會超出畫面。原因在 `WatermarkRenderer`，原有行為。
- 寬高相差奇數的照片轉 90 度後，匯出多一排像素，也有亮線：601×400 會變成 401×602。原因在 `GeometryRenderer.rotatedAndFlipped`，預覽和筆刷也用到，原有行為。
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
