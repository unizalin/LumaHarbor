# LumaHarbor 目前協作狀態

> **LH-OPT-B 接續點**　2026-12-22，Codex 已停止，方案 B 由 Claude Code 接手（[D-048](DECISIONS.md)）。0.3.1（7）與 0.3.2（8）已進入 `origin/main`。Phase 0、Phase 1 與首批量測的紀錄已整理進[任務表](OPTIMIZATION-STATUS.md)與[主計畫](../superpowers/plans/MASTER-PLAN.md)。目前依 [D-051](DECISIONS.md) 執行 Phase 2 至 4。

## 已驗證的產品基準

截至 2026-12-28，最新的產品程式碼是 `a20d8223`（Mac 先準備好下一張，D-074），自動測試、兩端建置與 Gemini 審查通過，未安裝。前三個基準是 `492eb4fb`（重新連結照片的提示）、`90cdf91e`（搬入 Lightroom 修圖的小修正）與 `ba1e97f9`（Mac 七個視窗，D-075）。再前一個是 `d4002e99`（iPad 視窗與圖庫側欄，D-073），已驗證，以合併後的 `54f44737` 安裝。版本仍是 0.3.2（build 8）。實體 iPad 安裝的是 `54f44737`（2026-12-27，紀錄已搬到歷史頁），Mac 是 `82199129`（2026-12-28 01:44）。已安裝的 Mac 正式版以下方最新的安裝紀錄為準。版本號沒有變，要分辨新舊須比對執行檔雜湊。實體 iPad 正式版同為 0.3.2（8），描述檔 2026-12-30 21:37 UTC 到期。

2026-12-22 晚間起依 [D-051](DECISIONS.md) 連續執行方案 B Phase 2 至 4。各項結果依完成順序由新到舊列在下面。

<!-- night-2026-12-23 -->
- 2026-12-28 Mac 安裝 `82199129`（Mac 七個視窗，[D-075](DECISIONS.md)，[PR #189](https://github.com/unizalin/LumaHarbor/pull/189)），使用者核准合併後安裝。iPad **未安裝**。撰寫者 Claude。
  - 01:44 Mac `PASS`（`Scripts/install-release.sh mac`）：0.3.2 (8)，簽章有效，與建置結果相同，能啟動，沒有當機紀錄。168 個資料檔前後相同。5 個來源只有 1 個在線，核對相同；另外 4 個 `NOT RUN`。
  - iPad `NOT RUN`，仍是 `54f44737`。09:38 備份途中正式版又被打開（原因不明），指令在安裝前停下，394 個資料檔相同。使用者改為等 D-074 第 4 段合併後一次裝齊。
  - `NOT RUN`：在 Mac 正式版與 iPad 上實際操作七個視窗。
- 2026-12-28 Mac 看照片時先準備好下一張。撰寫者 Claude，分支 `claude/prepare-next-photo`，基底 `9587de33`，已併入 `459de717`，[PR #192](https://github.com/unizalin/LumaHarbor/pull/192)，依 [D-074](DECISIONS.md) 第 3 段。數字與限制見[方案](../superpowers/plans/2026-12-25-optimization-proposal.md)的 D。
  - 做法：第一張畫面出現後，用自己的低優先權通道先解碼下一張（往回看時是上一張），一動滑桿就停。快取上限、照片外觀、資料格式都沒變。iPad 沒有開啟。
  - 實測（24 MP 合成照片）：App 圖庫流程由 86–113 ms 變成 15–27 ms，3.9 到 5.6 倍。拖滑桿最慢一幀的中位數，和舊版相差 −2.1% 到 +2.0%。
  - 照片顯示區的長邊超過約 1,790 點（Retina 約 900 點）時，停留較久就和以前一樣快。
  - `PASS`：`a20d8223` 分組與依序測試都是 4,130 項、跳過 44 項、0 失敗（53 秒、353 秒，含天空模型）；兩端 Release 建置通過（iPad 未簽署）。
  - 依序測試第一輪 `FAIL` 一項（`testPhotosInAFolderThatWasEmptiedAreNew`）：那 5 秒內系統時鐘往回跳 2.09 秒（剛重開機後的對時），測試把檔案當成剛寫完。和這次的程式無關，停止後從頭重跑才通過。
  - Gemini 唯讀審查（只傳程式與測試的差異）：`79482066`、`15609b0c` 是 `FAIL`，都已修正；`19a0c0d1` 與最後的 `a20d8223` 是 `PASS`。
  - Mac 隔離測試版與 iPad 模擬器操作 `PASS`（Claude 自評）：切換、拖曝光後立刻切換再切回都正確，修圖只寫到被修的那張，照片檔逐位元組沒變。
  - 留給下一個 PR（低）：`testAnEditStopsThePreparationAndTheNextSharpPictureStartsItAgain` 沒有檢查先後順序。
  - 觀察（iPad，這次沒改到的部分）：模擬器裡一秒拖 61 點，滑桿沒有動；1.2 秒拖 79 點就正常。
  - 發現（舊行為，未改）：產生縮圖時若遇到損壞的修圖檔，會先把它移走，之後開啟那張照片就沒有提示。
  - `NOT RUN`：實體 iPad 的速度和記憶體。未安裝。
- 2026-12-28 重新連結照片後立刻開另一張又失敗時，關閉照片不再跳出「無法重新開啟」。撰寫者 Claude，分支 `claude/relink-prompt-state`，基底 `dee81553`，[PR #191](https://github.com/unizalin/LumaHarbor/pull/191) 已合併。畫面、資料格式不變。
  - `PASS`：`492eb4fb` 分組與依序測試都是 4,102 項、跳過 44 項、0 失敗；兩端 Release 建置通過。Gemini 第一次 `FAIL`（只改測試的舊版），改修產品後 `PASS`。
  - `NOT RUN`：在 iPad 上實際操作。
- 2026-12-28 搬入 Lightroom 修圖時，沒用到的 Point Color 不再列為「沒帶過來」。撰寫者 Claude，分支 `claude/unused-point-color`，基底 `9587de33`，[PR #190](https://github.com/unizalin/LumaHarbor/pull/190) 已合併。匯入的數值、照片外觀、資料格式都沒變。
  - `PASS`：`90cdf91e` 分組與依序測試都是 4,101 項、跳過 44 項、0 失敗；兩端 Release 建置通過（iPad 未簽署）。拿掉修正，新測試會失敗。
  - 分組測試第一次有 1 項失敗，原因是上一則修好的舊問題。
  - Gemini 唯讀審查：第一次 `FAIL`（兩項中），修正後對 `90cdf91e` 是 `PASS`。三項低不改，都是 Lightroom 不會寫出的格式。
  - `NOT RUN`：在 App 內用真實檔案操作。
- 2026-12-27 Mac 其他七個視窗改用匯出視窗的版面（[D-075](DECISIONS.md)），並修正「複製調整」的按鈕寫成「副本」。撰寫者 Claude，分支 `claude/mac-windows-layout`，基底 `9587de33`，[PR #189](https://github.com/unizalin/LumaHarbor/pull/189) 已合併。圖只在本機。
  - 視窗：設定、進階篩選、編輯關鍵字、同步設定（含複製與貼上調整）、搬入 Lightroom 修圖、匯入預設集、筆刷重新命名。共用元件是 `SheetWindow`；設定立刻生效，只用其中的列。
  - 操作上不同的地方：「複製調整」會顯示來源照片；「清除篩選」移到右上角；「搬入 Lightroom 修圖」的高度跟著內容，最高 680；選項太長的語言，一排按鈕改成選單。iPad 只有「複製」兩個字的變更。
  - 不變：每個按鈕做的事、存檔與匯出的內容、RAW 原檔、資料格式。
  - `PASS`：`ba1e97f9` 依序跑完整測試 4,100 項、跳過 44 項、0 失敗（407 秒，含天空模型）。Mac Release 與 iPad Release（未簽署）建置通過。
  - Gemini 唯讀審查（只傳這次的差異）：第一次對 `708d3cf7`，兩份都是 `FAIL`，兩項中、兩項低，都已修正。最重要的一項是「搬入 Lightroom 修圖」的高度跨過 680 時，預覽全部重算、縮圖列跳回開頭；先重現再修好，現在重算 0 張、位置不變。第二次對 `ba1e97f9` 是 `PASS`。之後只改文件。
  - 留給下一個 PR（低）：這一項的測試只檢查程式寫法，沒有真的把視窗推過上限。
  - 畫面 `PASS`（Claude 自評，測試程式擷取，不是安裝版）：七個視窗與草圖逐一對照，看過淺色與 8 種語言（「搬入 Lightroom 修圖」看了 5 種）。重新命名的 Return 與 Escape 鍵、找到照片後視窗變高，都執行過。
  - `NOT RUN`：在 Mac App 與 iPad 上實際操作、旁白、勾選「依拍攝日期篩選」時視窗當場變高。
  - 下一步：Mac 已安裝；iPad 等 D-074 第 4 段合併後一次裝齊。
- 2026-12-27 安裝與開測試版改用固定指令，不改產品程式碼。撰寫者 Claude，分支 `claude/fixed-install-commands`，基底 `4f05b235`，[PR #188](https://github.com/unizalin/LumaHarbor/pull/188) 已合併，依 [D-074](DECISIONS.md) 第 2 段。
  - `Scripts/install-release.sh mac|ipad`：檢查、建置、備份、安裝、比對資料。LumaHarbor 開著、commit 不在主線、空間不足或缺天空模型時會拒絕。
  - `Scripts/run-isolated-mac.sh <測試資料夾>`：開一份碰不到正式圖庫的測試版，沒有隔離好就不啟動。
  - `PASS`：`Scripts/tests/test-install-scripts.sh` 用假的 App、圖庫與 iPad 走完整個流程，共 50 項。故意弄壞六處，都會失敗。
  - Gemini 唯讀審查第一次對 `e1ba8cb8` 是 `FAIL`：iPad 沒檢查 App 是否開著、空資料夾會被當成相同、開啟後的資料變動被放過等。已全部修正。第二次對 `53172885` 仍是 `FAIL`：行程清單很長時會誤判失敗，也已修正。第三次對 `ed1672b9` 是 `PASS`，沒有新發現。
  - `PASS`：`ed1672b9` 分組測試（54 秒）與依序測試（373 秒）都是 4,095 項、跳過 44 項、0 失敗。產品程式碼和兩端 Release 建置都通過的 `42e23a99` 完全相同。
  - `PASS`：用 60 張合成照片實際開一次隔離版，在圖庫開啟一張照片。測試版沒有開啟任何正式圖庫的檔案；正式圖庫的檔案雜湊、大小、修改時間與照片來源，前後完全相同。使用者的 LumaHarbor 當時一直開著，沒有受影響。
  - `NOT RUN`：用新指令實際安裝到 Mac 與 iPad，等第 5 段。
- 後續驗收細節寫入 `docs/testing/reports/`，本頁只更新基準、分支、待完成 gate 與下一步。歷史原文：[2026-12-27 以前](archive/CURRENT-history-2026-12-27.md)、[2026-12-03 以前](archive/CURRENT-history-2026-12-03.md)
- 本頁上限 20 KB。超過時，把較舊的紀錄原文搬到 `archive/`，還沒驗證的項目留在下面的 gate 表。用 `Scripts/check-current.py` 檢查大小與產品基準。

## 進行中的分支

`codex/lh-opt-b-0a` 的文件已收錄在主線，見[核准交接](2026-12-15-lh-opt-b-0a-approval.md)。`codex/lh-031-rc` 已由 PR #103 合併，分支保留。

| 分支 | HEAD | Owner | 狀態 |
| --- | --- | --- | --- |
| `codex/lh-opt-b-15` | `d1d6dab1a63b6bcf399b04d3d384b075b32541a2` | Claude Code（接手 Codex） | 僅本機，未推送，保留為原件。內容已由 `claude/plan-b-docs` 整理送 PR。另有 12 個未提交檔案，是 LH-OPT-B-16 的受驗原件，不得覆寫或清理 |
| `claude/prepare-next-photo` | 以分支最新提交為準 | Claude Code | 基底 `9587de33`，[D-074](DECISIONS.md) 第 3 段。只在 Mac 開啟 |
| `codex/w3-device-recheck` | `e36585350b05a3a3705dd1cc0de426059509d1b9` | Codex App | [PR #97](https://github.com/unizalin/LumaHarbor/pull/97) 草稿，僅報告。第 4 輪修正已由 PR #100 合併，待實機複驗後一併處理 |

舊的 `codex/chatgpt-subscription-design` 依 [D-020](DECISIONS.md#d-020--chatgpt-照片分析候選結案移出路線) 結案，本機分支保留為歷史快照。`codex/preview-fluency-2` 與 `codex/local-color-grading` 已分別由 PR #55、#58 合併。

## 尚未通過的 gate

| 狀態 | 尚待驗收的情境 | 證據 |
| --- | --- | --- |
| `NOT RUN` | 在實體 iPad 上操作：一鍵初修（雲層、放平、主角強調、構圖）、連拍挑片與提示、新照片自動出現、縮圖顯示修圖後、搬入 Lightroom 修圖、反轉遮罩與直立橢圓遮罩、App 內照片的旗標與關鍵字、多選修圖、直式貼底面板（D-071）、新版面與視窗（D-072、D-073） | [歷史紀錄](archive/CURRENT-history-2026-12-27.md) |
| `NOT RUN` | Mac 正式版以滑鼠操作：新版面（D-072）、編輯預設與進階篩選視窗、裁切比例、角度與強度滑桿、按住看原圖、工具列「»」內的選單 | [歷史紀錄](archive/CURRENT-history-2026-12-27.md) |
| `NOT RUN` | 旁白實際操作、外接鍵盤（含 Escape 鍵）、iPad mini、分割畫面、iOS 17、macOS 14 | [歷史紀錄](archive/CURRENT-history-2026-12-27.md) |
| `NOT RUN` | 外接磁碟、網路磁碟或雲端資料夾：快速重掃、新照片、存檔中拔除、對照檔保護 | [歷史紀錄](archive/CURRENT-history-2026-12-27.md) |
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
- iPad 正式版描述檔 2026-12-30 21:37 UTC 到期前重新簽章安裝。
- 是否讓 App 支援開啟 HEIC（W2-1 只能以合成 HEIC 驗證內嵌天空遮罩）。
- SD 卡唯讀匯出與峰值量測等 USB-C Hub 到位後進行。AI-F1 可先手動在 iPad 加入再移除來源，再接回 Mac 查驗。
- 實機手部操作依上表補驗 B1 筆劃中斷、IPAD-F3 放大後遮罩操作、實體鍵盤、Pencil 與 VoiceOver。
- Mac 大型圖庫的次要項目：Shift 跨頁、排序與篩選切換、首批縮圖已在 W1-6 `PASS`；切換來源、方向鍵、選取錨點、空圖庫仍為 `NOT RUN`，可沿用保留的 20,000 張合成圖庫補驗。
- Lightroom Gate 2 等私人參考檔到位，四色滴管與 ROI 色差等合格 RAW 灰卡到位。
