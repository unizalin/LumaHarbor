# LH-OPT-B 任務表

[主計畫](../superpowers/plans/MASTER-PLAN.md) · [正式產品狀態](CURRENT.md) · [派工](OPTIMIZATION-DISPATCH.md) · [接續](RESUME.md) · [驗收規格](../superpowers/specs/2026-12-15-core-architecture-optimization.md)

## 現在從哪裡接

**2026-12-22 · Claude Code 接手**　0.3.1（7）已由 [PR #103](https://github.com/unizalin/LumaHarbor/pull/103) 進入主線，Mac 與 iPad 正式版均已安裝。依 [D-048 至 D-050](DECISIONS.md)，方案 B 由 Claude Code 主持。使用者已完成 Mac 0.3.2（8）試用。2026-12-22 依 [D-051](DECISIONS.md) 核准 Phase 2 至 4，逐項狀態見下方[後續提案](#後續提案)表。

| 項目 | 現況與界線 | 狀態 |
| --- | --- | --- |
| 0.3.1（7） | 已合併並安裝到兩端正式版。測試、安裝與 `NOT RUN` 項目見 [CURRENT.md](CURRENT.md) | DONE |
| LH-OPT-B-16 | [隔離復原與量測](2026-12-21-lh-opt-b-16.md)已限定驗收，dev-flow 為 VERIFIED | DONE |
| 日期由新到舊的分頁 | 5 萬筆合成資料在 Mac 完整載入，Debug 中位數由 4,967.5 ms 降至 169.8 ms，Release 為 109.5 ms。達到 2,500 ms 提案目標。未量首格實際繪製與 iPad | DONE |
| LH-031-DAILY | 合成資料的復原演練與連續調整已通過。使用者在 Mac 正式版試用排序、離開前存檔與重開，均沒有問題 | DONE |
| LH-SAVE-DRILL-01 | 磁碟寫滿與存檔中斷的演練測試已進主線，預設不執行。複查由未參與撰寫的 Claude 代理完成。`dev-flow` 的 Codex 複查與 Sol 驗證因額度用完為 NOT RUN，正式結案待補 | DONE |
| LH-D0-B | 六個合成案例已備妥。使用者手動送 R1 一次，尚未收到結果。不得代傳或重送 | WAITING_USER |

## 歷史快照

以下保留 Codex 主持期間的進度。其中的「下一步」、授權與禁止事項只適用於當時，不是目前的指令。

**D-046 · 2026-12-21 · LH-OPT-B-16**　使用者已確認本機 0.3.1（7）候選 `299465146208ceede42f8d88452d569863c24db9`。以 [v1.6 交接與量測](2026-12-21-lh-opt-b-16.md) 為起點。只做 Mac 隔離日常驗證、B2-01、B2-02 與 D0-B 離線準備。iPad 凍結。禁止代理傳圖、存取正式圖庫、提交、推送、合併或發布。D-047 僅允許使用者手動傳 R1 一次，等待回覆，禁止重送。D-044 及以下的下一步已由本節取代。

**D-044 · 2026-12-20 · 0.3.1（7）本機保存**　使用者已確認限定技術結案。程式在 `codex/lh-031-rc` 的 `afb4f56f8468fcbcd94533c21cb1b6ebb26b34be`，39 檔與受驗內容逐一相符。交接文件獨立保存於 `codex/lh-opt-b-15`。提交後舊 dev-flow 顯示 STALE 的原因及證據見[交接及下一步](2026-12-20-lh-031-daily.md)。接著只安排 Mac、iPad 隔離日常驗收。正式 App 安裝與發布均 NOT RUN。不推送、不合併、不存取正式圖庫。D-043 以下為歷史。

**D-043 · 2026-12-20 · 0.3.1（7）**　LH-031-RC 的 39 檔候選 b1fe2614c701 已通過 Gemini、GPT-6.2 Sol 與人工 Muse 審查。Claude Code 限定技術終驗 ACCEPT，dev-flow 已登錄 VERIFIED。3,358 通過、25 跳過、0 失敗。等待使用者確認。未安裝或發布，正式圖庫保持隔離。見[整合交接](2026-12-20-lh-031-daily.md)。D-042 以下是歷史紀錄。

**D-042 · 2026-12-20 · 0.3.1 日常使用候選**　Claude Code 已完成 Phase 1 三項限定技術終驗，三樹均為 VERIFIED。兩份 Muse 回條已核對，無須再送。已唯讀盤點整合衝突，尚未完成產品整合。先看[本次交接](2026-12-20-lh-031-daily.md)核對新工作樹及派工範圍。D-041 以下為歷史，不沿用舊停止點。

**D-041 · 2026-12-20 · Phase 1 審查**　B1-02 報告已結案。B1-01 及 B1-03 均已通過隔離測試、兩端建置、成品隱私掃描、Gemini 及 Sol 複核。先核對兩份 Muse 人工回覆，再交 Claude Code 技術終驗。最新狀態見[本輪交接](2026-12-19-lh-opt-b-phase1.md)。保留歷史調查，不重驗裝置。

**D-040 · 2026-12-19 · Phase 1 已啟動**　使用者已確認 QA 13 限定結案，B0-03、04、05 的缺口保留追蹤。Claude Code 已派工，Codex 完成本機隔離調查。重建索引會丟失部分原地色標，切換不同解碼的天空快照有重算或漏套風險，模型仍為二元輸出。當時三項均未技術結案。見[調查、保護設計與接續點](2026-12-19-lh-opt-b-phase1.md)。不存取正式圖庫，不重派已驗項。

**D-039 · 2026-12-19 · QA 13 限定結案**　Gemini 與 GPT-6.2 Sol 已複核。Claude Code 完成 D-038 的 S5、A4a、A4b 三項終驗。保留[結案報告](../testing/reports/2026-12-19-d038-isolated-validation.md)與原有未過條件。無需再操作、重測或送審。未取得的證據仍未通過。以下首批狀態屬歷史紀錄。

| 本輪 | 證據與界線 | 狀態 |
| --- | --- | --- |
| D-045 | 七檔已保存在上述提交，不再套補丁。Mac 與 iPad 合成單張既有功能驗收沿用 | DONE |
| LH-031-DAILY | 復原演練與連續調整詳交接。正式圖庫、實拍及發布未驗 | IN_PROGRESS |
| LH-D0-B | 六個合成案例已備妥。使用者手動 R1 一次，未收到結果。勿代傳或重送 | WAITING_USER |

| QA 13 分項 | 分支 | 同版證據 | 等待事項 |
| --- | --- | --- | --- |
| LH-B15-ENGINE | `codex/lh-b15-engine` | 640b76ec · 29 項及合成 DNG | Claude 已驗收引擎 |
| LH-B15-PUBLISH | `codex/lh-b15-publish` | afb666b7 · 84 項，筆刷額外廣播 2 → 0 | Claude 已驗收通知修正，實機卡頓另判 |
| LH-B15-EDITOR | `codex/lh-b15-editor` | 9f712b4c · 15 項、3 組合成檢查、Muse 同版通過與 iPad QA 13 簽裝 | Claude 已終驗。A3a 至 A3d 實機操作通過，未取得效能數字 |

## 首批交接快照

**LH-OPT-B-15 · 2026-12-18 · 首批 DONE**　使用者已核准 v1.5 與三項首批工作。先查[首批交接](2026-12-18-lh-opt-b-15-batch1.md)及[原盤點](2026-12-18-lh-opt-b-15-handoff.md)。AI-2P 已通過隔離單張技術驗收，僅供本機比較。待使用者確認後續方向。 不啟動下一階段。保留全部舊證據。

## 本機成果索引

盤點日的主線是 `c8caa3d56e473494c67c27fac07c4c66a565eb97`。以下原十筆與本批初修一筆，均在各自工作樹執行 `dev-flow status` 核對。盤點時 HEAD 都是上述提交，差異只在本機。其後 KEYS、ON-DEMAND、PAD-SWATCHES、PAD-EXPORT 與 EXPORT-CONTRACT 的成果，經 39 檔整合候選由 PR #103 併入主線，來源見[整合對照](2026-12-20-lh-031-daily.md)。DIAG、AI-0、AI-1、AI-2 與 AI-2P 的文件已於 2026-12-22 收錄，**工具與原型程式仍未併入主線**。最後一欄是工作內容的 revision，不是 Git commit。先用 `git worktree list --porcelain` 找完整分支，進原樹核對。`VERIFIED` 只代表 Claude 已驗收列明的交付，`RELEASED` 不可沿用舊指派寫入。

| 原任務與交付 | 分支與差異 | dev-flow | revision |
| --- | --- | --- | --- |
| `LH-B0-03-KEYS` · Mac 搜尋欄 ⌘A | `gemini/lh-b0-shortcut` · 2 檔 | `VERIFIED` | `39720ae04effcd9efa1c6963aff98e1880c47a0c2fe4257f5640e1ae9605a24b` |
| `LH-B0-04-ON-DEMAND` · 按需天空，限定差異審查通過，已釋出登記 | `codex/lh-b0-sky-on-demand` · 23 檔 | `RELEASED` | `81b63db77c1be72ab92957b97f8e48d5c11af609788776c676cf2436ec2d3d02` |
| `LH-B0-03-PAD-SWATCHES` · iPad 色標 | `codex/lh-b0-pad-swatches` · 2 檔 | `VERIFIED` | `ef07c84d9a3646e88d773836a17d0d8ad9d0e1aac083b87194a34205caea4f5a` |
| `LH-B0-05-PAD-EXPORT` · 單張匯出介面 | `codex/lh-b0-pad-export` · 3 檔 | `VERIFIED` | `6c6ae332d5a3644f027cb409e66ee37cc614c98910252ec590078aab3643a094` |
| `LH-B0-05-EXPORT-CONTRACT` · 另存格式測試 | `codex/lh-b0-export-contract` · 1 檔 | `VERIFIED` | `28ed98750849bfda7297e437ad1213bb6ce807ee170d5ab8bc2afc97daa4e6d6` |
| `LH-B0-DIAG-01` · 既有天空紀錄分析 | `codex/lh-b0-diag-01` · 1 檔 | `VERIFIED` | `e0d6264fcaa640f595464695162f2ce4c6913f285bd00ddad54be5db93108a34` |
| `LH-AI-0-SPEC` · AI-0 單張規格 | `gemini/lh-ai-0-spec` · 1 檔 | `VERIFIED` | `ff2a3519687ba0cf48010e78bf8dfbc2cd4c41b0f4c7faa62eff5bbe7ec9f664` |
| `LH-AI-1-QUALITY` · AI-1 品質規格 | `codex/lh-ai-1-quality` · 1 檔 | `VERIFIED` | `42f0920fdf3746bff972f3bc52ae5de0e04535ea8f845b4e19bbf4c4be73a3da` |
| `LH-AI-2-PROTOTYPE` · AI-2 隔離原型 | `codex/lh-ai-2-prototype` · 4 檔 | `VERIFIED` | `a6e95a8fd2671a9421cb14a0fa04523b989d5b10acaa8219989b400db5fe460f` |
| `LH-B0-DIAG-02` · QA11 自動對照與 QA12 工具 | `codex/lh-b0-diag-02` · 3 檔 | `VERIFIED` | `7d0fbe60f36e40e8debc2b0ff573ac369a5777db3b48f7b4e13d374427e7ac56` |
| `LH-AI-2P` · 一鍵初修合成預覽 | `codex/lh-ai-2p` · 6 檔 | `VERIFIED` | `fd7c1b33ba6d8e1f302bef1a8c67a50642f9e676301ebcad5fb46c724ae5cf3c` |

下列文件已收錄到主線，只加了歷史註記並修正失效連結。文中引用的 `.build` 證據與 `Tools/` 仍只在表中原分支的工作樹。缺少原工作樹時先找證據，不能直接重測或將任務重新派出。

- `LH-B0-DIAG-01`　[lh-b0-ipad-interaction-diagnosis.md](../testing/reports/lh-b0-ipad-interaction-diagnosis.md)
- `LH-AI-0-SPEC`　[lh-ai-one-tap-edit.md](../superpowers/specs/lh-ai-one-tap-edit.md)
- `LH-AI-1-QUALITY`　[lh-ai-one-tap-acceptance.md](../testing/lh-ai-one-tap-acceptance.md)
- `LH-AI-2-PROTOTYPE`　[lh-ai-2-prototype.md](../testing/reports/lh-ai-2-prototype.md)
- `LH-B0-DIAG-02`　[lh-b0-ipad-interaction-control.md](../testing/reports/lh-b0-ipad-interaction-control.md)
- `LH-AI-2P`　[lh-ai-2p-preview.md](../testing/reports/lh-ai-2p-preview.md)。同版補充證據見[首批交接](2026-12-18-lh-opt-b-15-batch1.md)
- PLAN-14 與 B0-03 至 05 詳細交接在 `codex/lh-opt-b-0`。以 `cb2b9182e4b45d70e144608ffa48c2f063dcd6bb` 加六份既有文件修改、[按需載入交接](2026-12-17-lh-b0-on-demand-handoff.md)和[按需載入報告](../testing/reports/2026-12-17-lh-b0-on-demand.md)為一組，後兩份已收錄到主線。前述八檔仍在原樹。搜尋修正另見該樹 `docs/coordination/2026-12-15-lh-opt-b-0-followup.md`。

## 可沿用的驗收紀錄

依[派工的判定流程](OPTIMIZATION-DISPATCH.md)先找行為與證據。QA 版次僅指獨立測試 App。以下各列優先於舊版待辦，只沿用同一條件的結論。

| 證據 ID 與來源 | 已有結論 | 仍缺什麼，何時才補 |
| --- | --- | --- |
| K1 · B0-03，Mac 隔離 QA、KEYS | 搜尋欄 ⌘A 候選已驗收。實體 4 設星、U 清旗已確認 | P、X、0 有回報與狀態，未逐鍵對時。綠點提示未證實。只在需要結案時補這些缺口，不重做整串 |
| P1 · B0-03，iPad QA 6 | 合成雙圖對焦框、移動跟隨與倍率穩定 PASS。原地 XMP 新增、修改、唯讀回退、損壞時保留與清除 PASS | 不代表索引重建安全。後者另走 B1-01，不要求再次操作色標 |
| P2 · B0-03，QA 7、PAD-SWATCHES | 五色、勾選、清除、深淺外觀 PASS | 操作元件或顏色呈現改變才補對應外觀 |
| E1 · B0-05，QA 6–9 | Sky 偵測、只暗天空及重開保留。QA 7 匯出提示 FAIL。QA 8 PNG 另存逐位元組一致，改格式取消保留檔名。QA 9 中央彈窗、四鍵、完成關閉 PASS | 各版本各自留證。整合候選只補受影響行為，不把第 8 版實際另存寫成第 11 版另存 |
| E2 · B0-05，QA 9、11 | 第 9 版按分享未見選單。第 11 版分享開啟與取消一次、Photos 新增完成回呼、檔案選擇器取消保留 PNG 名稱 PASS | 第 9 版原因不明。未傳送、未讀相簿。兩個任務已依 E3 技術結案，不能為結案再存一張 |
| S1 · B0-04，81b63db7 | Mac 隔離對照 16 份遮罩一致，舊編輯在 Mac 的同遮罩預覽與匯出一致。iPad 正負例可用 | 跨平台粗遮罩差 163 像素，Mac 重播兩份時預覽差 6,433、匯出差 6,419 像素，最大頻道差 23。保留差異，實拍品質尚未通過 |
| S2 · B0-DIAG-01，QA 10／11 手點 | 首次／更新後首次準備 13.485／13.297 秒，當時 FAIL。就緒後 145.957／111.432 ms。點前最大間隔 109.044／100.934 ms，點後 153.913／136.472 ms | 兩筆低於後訂的 15 秒，上限不回溯。主執行緒仍超過 100 ms，手點成因未定。不重造首次條件 |
| S3 · B0-DIAG-02，QA 11 自動 | 三個程序各四筆，天空、兩個負例、同圖快取均符合預期。首張 Sky 觸發後最大間隔各 77.169、59.300、71.920 ms | 已使用過的裝置，自動組不能抵銷 S2。快取與推論分開。當時 QA 12 僅有未簽建置，後續實機另見 S4 |
| A1 · AI-2 原型 | 24/24 合成規則與 800 個分量檢查 PASS。真 Vision A01 14,501 像素無調整，亮帶 B01 14,505 像素只降高光 35，基本自動兩例皆曝光 +0.2 EV。灰底 G01 與舊黑白輪廓 NONE | 陰影和色溫用了模擬風險，真實 AI 曝光與 Tint 尚無建議，取消僅驗獨立函式。未接 UI，無實拍、產品效能或畫質放行 |
| D1 · D-029 | VoiceOver 人工操作、跨裝置 XMP 同步 SKIPPED | 不阻擋 Phase 0，不自動恢復。保留能力與本機資料保護 |
| E3 · B0-RECON | QA 9 四檔配對 496 項、產品 74 項與批次 5 項均零失敗。兩件匯出任務由 Claude 終驗 | 保留 E1、E2 的實機版次差異，不重測儲存與分享 |
| S4 · B0-DIAG-03 | QA 12 實機自動與靜置各三次均通過。觸發到就緒首次 13,537.993 ms，其他兩次 181.469、178.913 ms。就緒至遮罩最高 117.965 ms，主執行緒最大間隔 73.485 ms | 只涵蓋自動與閒置。S2 不改判，不重跑六輪。見[各段數字](2026-12-18-lh-opt-b-15-batch1.md) |
| A2 · AI-2P | Mac 真 Vision，B01 同源三路，手調同值逐像素相符。另驗未選基本自動、手調鎖定和渲染後取消與過期拒寫 | 限合成單張，未接正式編輯器，實拍與跨平台品質未驗 |

## QA 13 單張實機紀錄

2026-12-19，使用者依 [QA 13 試用指引](2026-12-18-lh-opt-b-15-qa13.md) 回報。限獨立 QA 13 單張操作，EDITOR 9f712b4c、ENGINE 640b76ec。A3a 至 A3d 為本次實機證據編號，產品開發任務 AI-3 仍待授權。

| 證據 | 實機觀察 | 判定與限制 |
| --- | --- | --- |
| A3a | 顯示兩張比較圖 | PASS，未驗實拍畫質 |
| A3b | 強度調整時看得到變化 | PASS，未量延遲 |
| A3c | 套用正常 | PASS，未查裝置存檔次數 |
| A3d | 套用後復原正常 | PASS，未另驗重做或重開 |
| A3t | 這次未收到面板四項毫秒數 | 無數據，p95 未驗。不為補數字重做操作 |

## D-038 限定驗證 · 三項已結案

本機備份保留在 `codex/lh-qa13-local-backup`，程式 `42057b7`、文件 `4540da2`。[QA 13 交接](2026-12-18-lh-opt-b-15-qa13.md)保留版本、驗收及後續停點。

| 證據 | 觀察與判定 | 限制 |
| --- | --- | --- |
| S5 · 舊手點與自動組 | 舊手點 2 筆都有局部狀態的畫面回呼，自動 5 筆皆無。手點前已各有一次間隔超過 100 ms | 不更動 S2 原判。須區分面板、選單與編輯更新，無新觀測點不重測 |
| A4a · Mac Debug | 新程序首輪 319.071 ms。同程序合成單例 30/30 有建議，雙圖就緒 p95 為 178.343 ms | 各自分列。沒有 UI 首幀、iPad、一般使用或實拍 p95 |
| A4b · 同值畫質 | 預覽資料相符。AI 與手調同值 PNG 解碼差 0 像素，原圖差 712,704 像素 | 僅此合成圖及參數組合，無實拍放行 |

## v1.5 首批與後續界線

B0-RECON 和 B0-DIAG-03 限定交付 DONE。AI-2P（`LH-AI-2P`）為 DONE。B0-FIX、AI-3、AI-4 與 Phase 2 至 5 維持 PENDING_APPROVAL。Phase 1 依 D-040 另列。分支及精確版本詳[首批交接](2026-12-18-lh-opt-b-15-batch1.md)。

| ID | 依賴及可寫邊界 | 通過條件與停止點 |
| --- | --- | --- |
| B0-RECON | 只讀既有差異及證據，不開 App | 沿用交接的檔案盤點，補兩件匯出待驗項、行為衝突與保留順序，交 Codex 評估，不合併 |
| AI-2P | A1，僅隔離工具與合成測試 | 同輸入三路比較、原值鎖定、零寫入、取消與過期結果丟棄、人工同值像素對照。任何不一致停下，不接正式編輯器 |
| B0-DIAG-03 | S2、S3，獨立 QA 12 簽裝與六輪均已完成 | 同條件 auto、idle 各三輪，保留樣本與上限判定。缺事件或版本不符則停止。不能宣稱已定位手勢、選單或首次手點 |
| B0-FIX | 有同條件重現與獨立授權 | 一次只修一個已定位問題，原行為與畫質回歸通過才送審 |
| AI-3、AI-4 | B3 行為保護、AI-2P 結果、另准整合及素材 | 依[規格](../superpowers/specs/2026-12-15-core-architecture-optimization.md)檢查可逆性、盲評與跨平台成本 |

## 原階段任務

D-040 將 B0-03、04、05 的 BLOCKED 項延後追蹤。這些缺口不阻擋 Phase 1 啟動，也不能當作通過。D-041 已核准三項獨立派工。主線保留原產品狀態。

| ID | 工作和交付 | 建議執行／交叉審查 | 前置或限制 | 狀態 |
| --- | --- | --- | --- | --- |
| B0-01 | 主線與候選基準 | Codex／Gemini | 原基準已確認，本次另查遠端 | DONE |
| B0-02 | 原計劃與未過條件 | Codex／Gemini | 原輪盤點已交付 | DONE |
| B0-03 | 挑片、比較、色標 | Codex／Gemini | K1、P1、P2，Mac 部分待證 | BLOCKED |
| B0-04 | 天空品質及互動 | Codex／Gemini、Sol、Muse | S1 至 S5，手點超標及畫質差異保留 | BLOCKED |
| B0-05 | 裝置及匯出 | Codex／Gemini | E1 至 E3，程式已驗收，實機與發布仍有缺口 | BLOCKED |
| B0-06 | 原工作樹清冊 | Gemini／Codex | 保留原盤點，不授權清理或重做全量清查 | DONE |
| B1-01 | 原地色標隔離重現、保存與復原設計、核准後修正 | Codex／Gemini＋Muse | B0-02，先拒絕有覆寫、未完成寫入或無法查證時的重建，不遷移，39480ca7 已由 Claude 限定終驗，隨 PR #103 併入主線 | DONE |
| B1-02 | D-021 與 DETR 輸出及實拍品質差異報告 | Codex／Gemini | B0-02，只做輸出比較報告，九類實拍未驗。見[報告](../testing/reports/2026-12-19-b1-02-sky-output.md) | DONE |
| B1-03 | 記憶體警告與快照重複偵測的回歸測試、修正 | Codex／Gemini＋Muse | B0-02，保護解碼中警告與跨解碼快照，49f9893c 已由 Claude 限定終驗，隨 PR #103 併入主線 | DONE |
| B2-01 | 合成索引及隔離線上來源量測 | Codex／Gemini | 5 萬筆首批達標。完整結果原為 4,792.45 ms，超過提案目標，日期分頁修正後已達標。大型線上來源未驗。2026-12-23 補完實體檔案、排序、掃描中查詢與切換來源。見[報告](../testing/reports/2026-12-23-b2-01.md) | DONE |
| B2-02 | 解碼、縮圖、UI、Core Image 與 GPU 分項成本 | Codex／Gemini | 10 輪持續調整與縮圖已量。完整 UI、GPU 成本與回落未驗。2026-12-23 補完縮圖並行、快取、GPU 分項與拖曳對照。見[報告](../testing/reports/2026-12-23-b2-02.md) | DONE |

## 後續提案

以下執行者是原計畫的建議。依 D-048，開工前由 Claude Code 依實際可用角色重新指派，並維持獨立審查。

B0-04 後續研究可再調查如何縮短冷載。不得以啟動背景預熱、降低畫質或換模型換取時間。依 D-030，首次與更新後首次準備採 iPad 15 秒、Mac 8 秒。壓力後按需重載兩端各 8 秒。其餘條件不變。

B2-03 至 B4-05 已依 D-051 核准。每項大型重構和高風險變更另交 Muse，獨立驗證與最終驗收依派工規則執行。

| ID | 工作與驗收重點 | 建議開發／交叉審查 | 狀態 |
| --- | --- | --- | --- |
| B2-03 | 縮圖並行上限，保留同鍵合併及取消。上限 2 張，Mac 另用獨立繪圖環境。見[報告](../testing/reports/2026-12-23-b2-03.md) | Gemini／Codex | DONE |
| B2-04 | 增量掃描及排序，維持虛擬副本順序。日期由新到舊的分頁已隨 PR #103 完成，其餘未開工。掃描比對與三種排序加速，結果不變。見[報告](../testing/reports/2026-12-23-b2-04.md) | Codex／Gemini | DONE |
| B2-05 | 合併圖庫刷新，過期結果不得覆寫新查詢。掃描更新合併，舊結果不覆蓋新查詢。見[報告](../testing/reports/2026-12-23-b2-05.md) | Codex／Gemini | DONE |
| B2-06 | 全選、跨頁範圍、錨點、底片列及前後張。保留現況：5 萬筆全選 7.8 ms、範圍 8.2 ms、返回 0.3 ms，無瓶頸。依據見 [B2-01](../testing/reports/2026-12-23-b2-01.md) | Codex／Gemini | DONE |
| B2-07 | 長時間壓測、記憶體回落、十萬筆合成圖庫。十萬筆可用；修正掃描逾時計時器的記憶體占用。見[報告](../testing/reports/2026-12-23-b2-07.md) | Gemini／Codex | DONE |
| B3-01 | EditorSession 狀態責任與可測試的拆分順序。保留現況：`EditorSession` 已分檔，換照片後的狀態重設有測試保護，搬移狀態沒有可量化收益。發現的缺陷由 B3-02、B3-04、B3-05 個別修正 | Codex／Gemini | DONE |
| B3-02 | 預覽排程、取消、切圖後晚到結果。裁切工具、比較模式與預設滑過後都會回到高畫質畫面 | Codex／Gemini | DONE |
| B3-03 | AI 與影像資源優先順序，避免拖曳卡頓。保留現況：B2-03 後拖曳最慢一格 245 → 16 ms，天空偵測時仍可拖曳並可取消，已有測試。沒有量到其他成本 | Codex／Gemini | DONE |
| B3-04 | 筆刷、連續手勢及中斷復原。8 種畫布拖曳改為一次一步復原。暫停後續拖的批次同步見 B3-05 | Codex／Gemini | DONE |
| B3-05 | 儲存、快照、批次復原與重做。第一部分（批次同步、快照提示）已合併。第二部分存檔一致性另開 PR，等使用者決定是否送 Muse。第一部分（批次同步、快照提示）已合併。第二部分存檔一致性見 PR #132，等使用者決定 | Codex／Gemini | REVIEW |
| B3-06 | 共用調整面板，維持各平台操作與無障礙。保留現況：面板已由 Mac 與 iPad 共用，盤點沒有發現無障礙缺陷（不是完整無障礙檢查）。拆分大檔沒有可量化收益 | Gemini／Codex | DONE |
| B3-07 | 以行為測試保護每次重構與跨平台契約。行為測試隨各項修正加入：預覽、拖曳復原、批次同步、快照失敗。存檔競爭測試在 PR #132 | Gemini／Codex | DONE |
| B4-01 | 來源授權、離線與重新連線。保留現況：權限開始與停止已成對並有測試。App 開啟後接上磁碟不會自動恢復，涉及權限，等使用者決定 | Codex／Gemini | REVIEW |
| B4-02 | 掃描與索引責任分離。掃描不再蓋回使用者剛改的內容，讀取失敗的照片不再消失。不拆分掃描流程：沒有可量化收益。見[報告](../testing/reports/2026-12-23-b4-02.md) | Codex／Gemini | DONE |
| B4-03 | Sidecar、XMP 與不可重建資料保護。較新或讀不到的對照檔不再被覆蓋。損壞後重建的編號問題屬 B4-04，等使用者決定 | Codex／Gemini | DONE |
| B4-04 | 異常終止後復原及重試。PR #131 等使用者決定，涉及照片身分 | Codex／Gemini | REVIEW |
| B4-05 | 虛擬副本與資料完整性回歸。掃描期間的副本紀錄見 PR #135，等使用者決定。改名後的副本與刪除中間副本見決定清單 | Gemini／Codex | REVIEW |
| B5-01 | AI 降噪六項決策與原型提案 | Claude 主持，Gemini 調查，Codex 評估整合 | PENDING_APPROVAL |

## 更新規則

- `PENDING_APPROVAL` → `READY` → `IN_PROGRESS` → `REVIEW` → `VERIFY` → `DONE`。只有明確核准且前置就緒才轉 `READY`。修正退回原寫入者。Claude 確認必要證據後才轉 `DONE`，整合另記。
- 中斷時改 `PAUSED` 並記原因與原階段，缺必要條件改 `BLOCKED`。狀態不取代測試結果或 `dev-flow` 的狀態。復原核對失敗時保持唯讀。
- 每次核准、換手或階段變更時，Claude 指定一名協調文件寫入者更新本表，連結該任務交接。記錄日期、核准範圍、實際任務 ID、分支、基準、寫入者、審查者、revision、指令與證據、阻礙及下一步。舊紀錄保留，並行任務各有一個接續點。
- 產品基準、擁有者或下一步變更時同步 [CURRENT.md](CURRENT.md)。實作分支未包含協調檔案授權時，傳回證據供協調者另行更新，避免多個代理同改本表。

## 待辦清單

| 來源 | 保留項目 | 重新排程條件 |
| --- | --- | --- |
| [舊計畫](../superpowers/plans/2026-12-11-next-wave.md) | 預設集資料共用、匯出表單整併、智慧收藏集、圖庫備份、真正 1:1 放大 | 先說明用途及影響，使用者決定優先順序 |
| [產品路線](../superpowers/specs/2026-12-07-lightroom-replacement-roadmap.md) | AI 人物遮罩、自動水平與構圖等後續需求 | 保留在日常 Lightroom 流程之後 |
| [現有驗收缺口](CURRENT.md) | HEIC 開檔的產品決定、灰卡與 Lightroom 參考、實體鍵盤、Pencil、SD 卡 | 既有 gate 仍有效，依素材、設備及原授權補驗 |
| [D-029](DECISIONS.md) · SKIPPED | VoiceOver 人工操作，含天空提示、焦點與匯出按鈕 | 使用者另行排程後在獨立 QA 驗收，保留原無障礙實作 |
| [D-029](DECISIONS.md) · SKIPPED | iPad 與 Mac 跨裝置 XMP 同步，保留先前未見新檔的紀錄 | 使用者另行核准隔離同步測試後再派工，不阻擋本機 XMP 驗證 |
| 維運 | 清理歷史工作樹 | B0-06 盤點後逐項另核准，保留未提交與未整合成果 |

新增項目要記錄實際問題、證據、影響、建議優先度與確認條件。緊急資料風險先停受影響的寫入。一般建議不插隊。
