# LumaHarbor 目前協作狀態

## 已驗證的產品基準

- 2026-12-03 將 [PR #3](https://github.com/unizalin/LumaHarbor/pull/3) squash 合併至 `origin/main`。0.1.1 的產品提交為 `3b2fe57fec077c4e4f8ebdc1c5f361296c1f0c3d`。
- Mac 與實體 iPad 均從該提交建置、驗證本機簽章、安裝並啟動 0.1.1（build 5）。實體 iPad 快照冷啟驗收為 `PASS`。[0.1.1 驗測報告](../testing/reports/2026-12-03-ipad-snapshot-persistence.md)
- 規格與計畫經 [PR #4](https://github.com/unizalin/LumaHarbor/pull/4) 合入 `origin/main`，文件提交 `8cb2798306294f75a401a36233dc9b8cdf9edd8e` 是 B1 測試的分支基準。
- 2026-12-05 將 [PR #5](https://github.com/unizalin/LumaHarbor/pull/5) squash 合併至 `origin/main`，B1 的整合提交為 `163e067aebe403ac79596f3177fc1ff0162548cc`。
- B1 的 NaN 座標放開回歸測試已 squash 合併至 `origin/main`，整合提交為 `fc78f8fd8601f7ee1f83a99ed05f8593aa98e65c`。[PR #6](https://github.com/unizalin/LumaHarbor/pull/6)
- 0.2.0 自用驗收範圍已更新為 Sony ARW，合入 `origin/main` 的提交 `fa36a8ac34f2590329aa69bfec7905fe80561b50` 為 PR #9 的基準。[PR #7](https://github.com/unizalin/LumaHarbor/pull/7)
- 2026-12-07 將 [PR #9](https://github.com/unizalin/LumaHarbor/pull/9) squash 合併至 `origin/main`，C1 修正（C1-01 至 C1-18）的整合提交為 `44ba843`，樹與受驗候選 `5693ba3` 相同。Claude 從 `44ba843` 建置 Mac Release 0.1.1（build 5），隱私掃描與簽章驗證 `PASS`。`/Applications/LumaHarbor.app` 已經過垃圾桶替換，與建置產物逐檔一致，啟動冒煙測試 `PASS`。Codex 從 `44ba843` 建置 iPad Release 0.1.1（build 5），嚴格簽章驗證、隱私掃描及原位覆蓋安裝均為 `PASS`。實體裝置回報相同版本與 build，啟動後進入圖庫並開啟 S1，預覽正常出圖，冒煙測試 `PASS`。[C1 修正驗證](../testing/reports/2026-12-05-0.2.0-c1-fixes.md)
- 2026-12-08 依序以 merge commit 合併 [PR #10](https://github.com/unizalin/LumaHarbor/pull/10)–[#16](https://github.com/unizalin/LumaHarbor/pull/16)：遮罩組合、局部色票與參數、批次同步稽核、選擇性同步、外接來源可攜 sidecar、遮罩預覽修正、F5 還原焦點修正。`origin/main` 為 `5797883dc7ec0e2c2a4658f5f5d9baece16dcf9c`，樹與 `codex/undo-focus-fix` `76373cd` 相同。各分支保留未刪除。Claude 在每個分支獨立重跑完整 `swift test`，均為 0 失敗。Mac Release 實機驗收 18 項 `PASS`、0 `FAIL`；F1、F2、F4（部分）、F5 修正複驗 `PASS`，F5 實體鍵盤 ⌘Z 由使用者確認 `PASS`。Claude 從 `5797883` 建置 Mac Release 0.1.1（build 5），隱私掃描與 `codesign --verify --deep --strict` 均為 `PASS`。舊版 `/Applications/LumaHarbor.app` 移到垃圾桶後替換，與建置產物逐檔一致，啟動後進入圖庫，冒煙測試 `PASS`。使用者從 `5797883`（`main` `0763105`）以 Xcode 27.2 建置簽章 iPad Release 0.1.1（build 5），覆蓋安裝到 11 吋 iPad Pro（第 3 代，iPadOS 27.3），讀回版本相符，建置、簽章驗證、安裝與冷啟出碼均為 `0`。實體 iPad 驗收 41 項：38 `PASS`、3 `FAIL`、2 `NOT RUN`。[iPad 實機驗收](../testing/reports/2026-12-08-ipad-device-acceptance.md)
- 2026-12-08 依序以 merge commit 合併 [PR #18](https://github.com/unizalin/LumaHarbor/pull/18)（iPad 驗收紀錄）、[#19](https://github.com/unizalin/LumaHarbor/pull/19)（IPAD-F1 繁中「預設集」、IPAD-F3 畫布放大後平移）、[#20](https://github.com/unizalin/LumaHarbor/pull/20)（IPAD-F2 iPad 批次匯出）。`origin/main` 為 `9b791db38b873a4ca13306ef3c42f412778cf826`。產品修正由 Codex 撰寫，Claude 審查並補上 zh-Hant 全面改用「預設集」。Claude 在合併後的 `9b791db` 重跑完整 `swift test`：2,873 項，2,850 通過、23 跳過、0 失敗。Claude 從 `9b791db` 以 `Scripts/build-app-bundle.sh release` 建置 Mac Release 0.1.1（build 5），隱私掃描與 `codesign --verify --deep --strict` 均為 `PASS`；舊版 `/Applications/LumaHarbor.app` 移到垃圾桶後替換，與建置產物逐檔一致，安裝後簽章 `PASS`，啟動後程序存續（冒煙測試 `PASS`，僅確認程序，未操作介面）。實體 iPad 未從 `9b791db` 重新安裝，為 `NOT RUN`。[F1/F3 驗證](../testing/reports/2026-12-08-ipad-f1-f3-fixes.md)、[F2 驗證](../testing/reports/2026-12-08-ipad-batch-export.md)
- 2026-12-09 使用者指示剩餘驗收全部交給 AI。Claude 在 Mac Release（`9b791db`）補驗 F3 同步提示、複製貼上群組（排除與包含）、B1 正常退出重開，三項 `PASS`。外接 SD 卡根目錄確認留下空管理檔（AI-F1，`FAIL`），Codex 修正於 [PR #23](https://github.com/unizalin/LumaHarbor/pull/23)。Lightroom Gate 2 下一輪隔離 `BLOCKED`（[PR #22](https://github.com/unizalin/LumaHarbor/pull/22)）。需要實體裝置、手部操作、私人素材或本人登入的項目改記 `BLOCKED`。iPad 模擬器存取未獲授權，模擬器項目維持 `NOT RUN`。[AI 補驗](../testing/reports/2026-12-08-ai-acceptance-sweep.md)
- 2026-12-09 依序以 merge commit 合併 [PR #22](https://github.com/unizalin/LumaHarbor/pull/22)（Gate 2 阻塞紀錄）、[#23](https://github.com/unizalin/LumaHarbor/pull/23)（AI-F1 空管理檔清理）、[#24](https://github.com/unizalin/LumaHarbor/pull/24)（AI 補驗紀錄）。`origin/main` 為 `7741c1af978ae291a74e7df7a503bfc5fcc203ce`。Claude 在 `7741c1a` 重跑完整 `swift test`：2,882 項，2,859 通過、23 跳過、0 失敗。Claude 從 `7741c1a` 以 `Scripts/build-app-bundle.sh release` 建置 Mac Release 0.1.1（build 5），隱私掃描與 `codesign --verify --deep --strict` 均為 `PASS`；舊版 `/Applications/LumaHarbor.app` 移到垃圾桶後替換，與建置產物逐檔一致，安裝後簽章 `PASS`，啟動後程序存續（冒煙測試 `PASS`，僅確認程序）。實體 iPad 未重新安裝，為 `NOT RUN`。
- 2026-12-09 實體 iPad（11 吋 iPad Pro 第 3 代，iPadOS 27.3）已連線。Claude 從 `7741c1a` 建置簽章 Release 0.1.1（build 5），覆蓋安裝後讀回版本相符，啟動冒煙 `PASS`。以 Git 外的 XCUITest 操作實機：IPAD-F1 `PASS`；IPAD-F3 手指平移、裁切框與比較分隔線 `PASS`；IPAD-F2 批次匯出 `FAIL`（輸出 0 張），Codex 修正於 [PR #26](https://github.com/unizalin/LumaHarbor/pull/26)，實機 2/2 `PASS`。新發現 IPAD-F4（分割比較原圖未填滿）。iPad 目前安裝的是 PR #26 分支 `3002b76` 的 Release。[iPad 實機複驗](../testing/reports/2026-12-09-ipad-device-recheck.md)
- 2026-12-09 依序以 merge commit 合併 [PR #26](https://github.com/unizalin/LumaHarbor/pull/26)（IPAD-F2b 批次匯出選取快照）與 [#27](https://github.com/unizalin/LumaHarbor/pull/27)（iPad 實機複驗報告），`origin/main` 為 `3dc694343595c576c4c65ab6dc67fc42eaa732cb`。Claude 在該提交執行完整 `swift test`：出碼 0，2,886 項，2,863 通過、23 跳過、0 失敗。Mac Release 與簽章 iPad Release 建置出碼 0，`codesign --verify --deep --strict` 與 `Scripts/verify-release-privacy.sh` 均 `PASS`。`/Applications/LumaHarbor.app` 舊版移到垃圾桶後換成 0.1.1（build 5），簽章驗證與啟動冒煙 `PASS`。實體 iPad 覆蓋安裝後讀回 0.1.1（build 5），啟動冒煙 `PASS`，截圖顯示圖庫。
- 2026-12-09 Claude 修正 IPAD-F4：iPad 分割滑動比較把原圖框成分隔線寬度後再裁切，導致原圖被縮小；改為兩張影像都填滿比較區，再以遮罩切出原圖，與 Mac 的做法一致。新增回歸契約測試，未修正時失敗、修正後通過。完整 `swift test` 出碼 0：2,887 項，2,864 通過、23 跳過、0 失敗。簽章 iPad Release 實機安裝後，幾何調整過的 `A7C03452.ARW` 原圖填滿左半邊，分隔線仍可拖曳，結果 `PASS`。
- 2026-12-09 以 merge commit 合併 [PR #29](https://github.com/unizalin/LumaHarbor/pull/29)（IPAD-F4），`origin/main` 為 `e8036d463c2def2b30b83ceba7f0e6584512a620`。Claude 在該提交執行完整 `swift test`：出碼 0，2,887 項，2,864 通過、23 跳過、0 失敗。Mac Release 與簽章 iPad Release 建置出碼 0，簽章驗證與 `Scripts/verify-release-privacy.sh` 均 `PASS`。`/Applications/LumaHarbor.app` 舊版移到垃圾桶後換成 0.1.1（build 5），啟動冒煙 `PASS`。實體 iPad 覆蓋安裝後讀回 0.1.1（build 5），啟動冒煙 `PASS`。Mac 與 iPad 均與 `e8036d4` 一致。
- 2026-12-09 依序合併 [PR #31](https://github.com/unizalin/LumaHarbor/pull/31)（Codex 獨立審查 #29 並實機重驗 IPAD-F4、4.9，均 `PASS`）、[#32](https://github.com/unizalin/LumaHarbor/pull/32)（iPad 裁切把手無障礙標籤改用 L10n，實機讀到繁中）、[#33](https://github.com/unizalin/LumaHarbor/pull/33)（Files 交件與精確縮放決策提案）、[#34](https://github.com/unizalin/LumaHarbor/pull/34)（Mac 與 iPad 分割滑動兩側各自遮罩，留白顯示背景）、[#35](https://github.com/unizalin/LumaHarbor/pull/35)（保留 PR #8 仍有價值的 C1 證據與 Mac RSS 取樣腳本），並關閉已被 #35 取代的 [PR #8](https://github.com/unizalin/LumaHarbor/pull/8)。`origin/main` 為 `a2d0b1f4fe1b1f0331b37a1477e27c0818b79183`。Claude 在該提交執行完整 `swift test`：出碼 0，2,890 項，2,867 通過、23 跳過、0 失敗。Mac Release 與簽章 iPad Release 建置出碼 0，簽章驗證與 `Scripts/verify-release-privacy.sh` 均 `PASS`。`/Applications/LumaHarbor.app` 舊版移到垃圾桶後換成 0.1.1（build 5），啟動冒煙 `PASS`。實體 iPad 覆蓋安裝後讀回 0.1.1（build 5），啟動冒煙 `PASS`。Mac 與 iPad 均與 `a2d0b1f` 一致。
- 2026-12-09 使用者就 #33 的決策 2 選擇選項 A（縮放矩陣改為 fit／2×／4×，以 DEBUG 專用啟動參數取得精確倍率）；Codex 在 `codex/canvas-zoom-test-hook` 實作中。決策 1（Files 直接交件）仍待使用者決定。SD 卡兩項仍無法執行：iPad 只有一個 USB-C 孔，插讀卡機就無法連 Mac；目前網路擋住裝置互相發現，無法改用 Wi-Fi 連線。
- 2026-12-09 依序合併 [PR #36](https://github.com/unizalin/LumaHarbor/pull/36)（協作狀態）與 [#37](https://github.com/unizalin/LumaHarbor/pull/37)（D-015 精確縮放：DEBUG 專用 `-LumaHarborCanvasScale`，模擬器 fit／2×／4× 筆刷落點均 `PASS`），`origin/main` 為 `5651a42cb1a8102186004d9972d86cd819fdf262`。Claude 在該提交執行完整 `swift test`：出碼 0，2,893 項，2,870 通過、23 跳過、0 失敗。Mac Release 與簽章 iPad Release 建置出碼 0，簽章驗證與 `Scripts/verify-release-privacy.sh` 均 `PASS`；兩個 Release 執行檔以 `strings` 掃描 `LumaHarborCanvasScale` 均為 0 筆。`/Applications/LumaHarbor.app` 舊版移到垃圾桶後換成 0.1.1（build 5），啟動冒煙 `PASS`。實體 iPad 覆蓋安裝後讀回 0.1.1（build 5），啟動冒煙 `PASS`。Mac 與 iPad 均與 `5651a42` 一致。
- 後續驗收細節寫入 `docs/testing/reports/`，本頁只更新基準、分支、待完成 gate 與下一步。[歷史原文](archive/CURRENT-history-2026-12-03.md)

## 進行中的分支

| 分支 | HEAD | Owner | 狀態 |
| --- | --- | --- | --- |
| `codex/chatgpt-subscription-design` | `236d12f51d94405e229d7213c3b9b21984e23f51`（產品提交 `712dcdf`） | Codex | 獨立候選，尚未合入 `origin/main`，待決定是否續驗 |

## 局部調整遮罩組合

以 `acac409e13194ffa3f120772eeb434a64c151f99` 為分支基準。完整 `swift test` 2,825 項，2,815 通過、10 跳過、0 失敗。Mac 與 iPad Release 建置及兩端隱私掃描為 `PASS`。Mac 24 MP 舊版三筆獨立調整中位數 36.53 ms，新版單筆三元件組合 27.28 ms。產品提交後工作樹乾淨。Mac 與實體 iPad 面板、Pencil、VoiceOver 與真實 RAW 的 Vision 遮罩對照維持 `NOT RUN`。下一步以 S1 複驗雙端的操作與重開後保存。[驗證報告](../testing/reports/2026-12-07-mask-combination.md)

## 局部色票與細節參數

使用既有 `codex/local-color-and-params` worktree，分支基底為 `codex/mask-combination` 的 `0816ba9b776c0cc8083fd6882262e521d3fa259a`，其上游整合基準為 `origin/main` 的 `acac409e13194ffa3f120772eeb434a64c151f99`。完整 `swift test` 共 2,833 項，2,823 通過、10 跳過、0 失敗。Mac 與未簽章 iPad Release 建置及兩端隱私掃描均為 `PASS`。產品提交後工作樹乾淨。雙端互動、實體 iPad、與 Lightroom 的實拍視覺對照均為 `NOT RUN`。下一步以 S1 在 Mac 與實體 iPad 複驗漸層色票、預設切換、復原與重開後的結果。[驗證報告](../testing/reports/2026-12-07-local-color-and-params.md)

## 批次同步稽核

直接基底為 `codex/local-color-and-params` 的 `ceb8d7c906e5e7817b189e7e8fdcdfdf74f84c5e`，疊在 `codex/mask-combination` 的 `0816ba9` 及本機 `origin/main` 的 `acac409` 上。完整 `swift test` 共 2,838 項，2,828 通過、10 跳過、0 失敗。兩端 Release 建置與隱私掃描為 `PASS`。Mac 明確同步的所有成功目標可一次復原，包含裁切、遮罩元件與局部新欄位。iPad App Copies 已接到文件儲存層。自動同步的一次復原仍只涵蓋目標，iPad 外接來源仍使用兩套 ID 與 sidecar，皆為 `FAIL`。雙端互動與實拍視覺對照為 `NOT RUN`。工作樹只含本機提交且乾淨。批次同步下一步以 S1、S2 釐清 iPad 外接來源的 sidecar 權威，驗證同步、重開與復原。[稽核報告](../testing/reports/2026-12-07-batch-sync-audit.md)

## 選擇性調整同步

使用既有 `codex/selective-sync` 工作樹，直接基底為 `codex/batch-sync-audit` 的 `d0bb6a74dd5dcca52e9da78b1d064b8da9d1ee8f`，整合基準為 `origin/main` 的 `acac409e13194ffa3f120772eeb434a64c151f99`。iPad 外接來源以本機 v5 sidecar 保存掃描 ID 的調整，兩份舊 sidecar 保留。Mac Cmd-Z 與 iPad 編輯器 Undo 可一次復原自動同步來源和成功目標。兩端同步、複製及貼上共用十組設定。完整 `swift test` 共 2,846 項，2,836 通過、10 跳過、0 失敗。Mac 和未簽章 iPad Release 建置及雙端隱私掃描均為 `PASS`。受驗產品與驗證文件提交後工作樹乾淨。雙端人工操作與實體 iPad 為 `NOT RUN`。下一步以 S1、S2 驗證自動同步復原、選擇群組後重開及匯出。[驗證報告](../testing/reports/2026-12-07-selective-sync.md)

## 外接來源的可攜編輯

可寫來源的編輯與快照保存於共用 v5 sidecar。iPad 寫入因權限被拒時暫存到 `IndexedEdits`；恢復可寫後，在載入時回寫較新的本機副本並保留備份。完整 `swift test` 共 2,854 項，2,844 通過、10 跳過、0 失敗。Mac 與未簽章 iPad Release 建置、兩端隱私掃描及八語字串檢查皆為 `PASS`。本機提交後工作樹乾淨。下一步以 S1、S2 在實體 iPad 和 Mac 換接同一顆 USB，核對照片 ID、編輯、快照與批次復原。[驗證報告](../testing/reports/2026-12-07-external-sidecar-authority.md)

## 局部遮罩預覽與調整操作

F1、F2 在 `acac409` 的合成測試與 S1 無介面量測均重現。修正後，F1 羽化 50 的相鄰像素最大權重跳幅由 0.029827 降到 0.001713，F2 預設水平漸層的同列最大權重差由 1.000000 降到 0.000000119。合成全解析度預覽與 PNG 匯出 15 個取樣點逐通道一致。完整 `swift test` 2,861 項，2,851 通過、10 跳過、0 失敗。Mac 與未簽章 iPad Release 建置及兩端隱私掃描均為 `PASS`。實體 iPad 安裝、啟動及複驗為 `NOT RUN`。使用者在 `556fdec` 的 Mac Release 以 S1 複驗，F1、F2、F4 為 `PASS`，F5 為 `FAIL`。[驗證報告](../testing/reports/2026-12-08-mask-preview-fixes.md)

`codex/undo-focus-fix` 的 F5 回歸測試以原生欄位編輯器重現搜尋清空後的歷史攔截，並涵蓋曝光 Return、選單和快捷鍵。完整 `swift test` 2,863 項，2,853 通過、10 跳過、0 失敗。Mac Release 建置、簽章與隱私掃描均為 `PASS`。本機提交後工作樹乾淨。修正後的 Mac Release 鍵盤、輸入法及預覽點擊為 `NOT RUN`。下一步以 S1 在 Mac Release 重演搜尋清空、預覽點擊和曝光 Return。[F5 follow-up](../testing/reports/2026-12-08-mask-preview-fixes.md#f5-follow-up)

2026-12-08 Claude 在 `76373cd` 的 Mac Release 以 S1 複驗：搜尋框清空後仍有焦點、數值欄 Esc 取消後，「編輯 › 還原／重做」都作用到照片編輯，點預覽會結束搜尋框編輯，皆為 `PASS`。自動化工具無法送出 ⌘ 組合鍵；使用者以實體鍵盤確認數值欄 Return 後與搜尋框清空後的 ⌘Z 均為 `PASS`。

## 尚未通過的 gate

| 狀態 | Gate | 證據 |
| --- | --- | --- |
| `NOT RUN` | IPAD-F2 唯讀 USB 來源與全解析度記憶體峰值。批次匯出本身已由 [PR #26](https://github.com/unizalin/LumaHarbor/pull/26) 修正並實機 2/2 `PASS`。需要外接卡和 Mac 連線同時接在 iPad 上（USB-C Hub） | [iPad 實機複驗](../testing/reports/2026-12-09-ipad-device-recheck.md) |
| `BLOCKED` | IPAD-F3 Pencil 平移，需要實體 Pencil（手指平移、裁切框與比較分隔線已實機 `PASS`；放大後的遮罩把手與筆刷操作 `NOT RUN`） | [iPad 實機複驗](../testing/reports/2026-12-09-ipad-device-recheck.md) |
| `BLOCKED` | iPad 實體鍵盤：局部數值輸入（2.5）、同步後 Return 與 ⌘Z（3.9）。需要實體鍵盤接實體 iPad | [iPad 實機驗收](../testing/reports/2026-12-08-ipad-device-acceptance.md) |
| `BLOCKED` | AI-F1 已修（PR #23）：實機移除外接來源後的根目錄清理，需要 SD 卡插在 iPad 上加入再移除來源（可手動），之後接回 Mac 檢查。卡上現有的孤兒檔待使用者決定 | [iPad 實機複驗](../testing/reports/2026-12-09-ipad-device-recheck.md) |
| `BLOCKED` | Mac F4 實體注音組字，需要切換系統輸入法並以實體鍵盤組字（複製貼上群組與 F3 同步提示已由 Claude 補驗 `PASS`，見 [AI 補驗](../testing/reports/2026-12-08-ai-acceptance-sweep.md)） | [遮罩預覽修正驗證](../testing/reports/2026-12-08-mask-preview-fixes.md) |
| `BLOCKED` | iPad 窄窗、最大字級時以 VoiceOver 手指直通繪製與擦除遮罩。需要實體 iPad 與手部操作 | [iPad 驗測報告](../testing/reports/2026-11-28-mac-ipad-input-legibility.md) |
| `BLOCKED` | iPad 實體鍵盤在曝光欄以 Return 提交、Esc 取消。需要實體鍵盤接實體 iPad | [iPad 驗測報告](../testing/reports/2026-11-28-mac-ipad-input-legibility.md) |
| `FAIL` | Lightroom Gate 2 正式 neutral 4/4，Adobe renderer 維持關閉。2026-12-09 的下一輪隔離為 `BLOCKED`：缺少 Git 外的私人 reference（[PR #22](https://github.com/unizalin/LumaHarbor/pull/22)） | [Lightroom 驗測報告](../testing/reports/2026-09-19-lightroom-neutral-raw-baseline-v1.md#layer-isolation-and-independent-hold-out2026-09-22) |
| `FAIL` | Lightroom Gate 2 獨立 hold-out，校正產物未接納 | [Lightroom 驗測報告](../testing/reports/2026-09-19-lightroom-neutral-raw-baseline-v1.md#layer-isolation-and-independent-hold-out2026-09-22) |
| `NOT RUN` | Lightroom XMP effect／final、Mac／iPad 像素對等及 renderer 開啟後的實機驗收 | [Lightroom 驗測報告](../testing/reports/2026-09-19-lightroom-neutral-raw-baseline-v1.md) |
| `BLOCKED` | PR #2 延後的受控四色滴管與晚到結果。缺合格 RAW 灰卡素材 | [筆刷效能驗收](../testing/reports/2026-10-07-brush-preview-performance-fix.md#gate-狀態) |
| `BLOCKED` | B1 Mac 筆劃中途中斷（computer-use 無法在拖曳途中插入操作）與實體 iPad 離開前景結束 App 後冷啟。Mac 正常退出重開已由 Claude 補驗 `PASS`，見 [AI 補驗](../testing/reports/2026-12-08-ai-acceptance-sweep.md) | [B1 驗測報告](../testing/reports/2026-12-04-0.2.0-brush-races.md) |
| `BLOCKED` | PR #2 Files 直接交給 App：App 沒有宣告文件類型，Files「打開方式」顯示「沒有 App」。待使用者就 [決策提案](../superpowers/specs/2026-12-09-files-handoff-and-exact-zoom-decisions.md) 決策 1 決定實作或修訂規格。精確縮放已依 D-015 完成（[PR #37](https://github.com/unizalin/LumaHarbor/pull/37)） | [決策提案](../superpowers/specs/2026-12-09-files-handoff-and-exact-zoom-decisions.md) |
| `BLOCKED` | PR #2 實體 Pencil 與真機前景效能量測。需要實體 iPad 與 Pencil | [筆刷效能驗收](../testing/reports/2026-10-07-brush-preview-performance-fix.md#gate-狀態) |
| `BLOCKED` | 合格灰卡與指定 ROI 的色差驗收。缺合格 RAW 灰卡素材 | [筆刷效能驗收](../testing/reports/2026-10-07-brush-preview-performance-fix.md#gate-狀態) |
| `BLOCKED` | ChatGPT 候選的真實登入與方案、圖片模型、Mac 完整流程及六張樣本品質。需要使用者本人登入，AI 不輸入憑證 | [候選驗測索引](../superpowers/specs/2026-12-03-product-gap-backlog.md#chatgpt-照片分析)，原報告可用 `git show 236d12f:docs/testing/reports/2026-10-25-chatgpt-photo-analysis.md` 讀取 |

PR #2 的延後項沿用 [D-014](DECISIONS.md#d-014--pr-2-may-enter-main-as-a-bounded-alpha-exception)。後續 iPad 窄窗、遮罩保存與部分 VoiceOver 控制已有個別驗測紀錄。

## B1 自動測試

2026-12-05 `PASS`。七個重現案例已納入預設執行。15 個具名案例各通過 20 輪，共 300 次。Focused tests 125 項全數通過。完整 `swift test` 共 2,781 項，2,759 通過、22 跳過、0 失敗。正常 paint／erase 每筆各新增一筆 Undo 和一次存檔。[B1 驗測報告](../testing/reports/2026-12-04-0.2.0-brush-races.md)

PR #6 已將 NaN 座標放開的回歸測試補入 `origin/main`（`fc78f8f`）。NaN 與 `-1` 兩例均確認回傳 `false`、清除筆劃且無 Undo。Focused tests 126 項全數通過。完整 `swift test` 共 2,782 項，2,760 通過、22 跳過、0 失敗。B1 的 Mac 與實體 iPad 人工驗收留待 0.2.0 自用候選驗收。[0.2.0 實作計畫](../superpowers/plans/2026-12-04-0.2.0-self-use-stability.md)

## C1 修正驗證

2026-12-06 第三輪。Focused tests `PASS`，138 項中 137 通過、1 跳過。完整 `swift test` `PASS`，2,799 項中 2,789 通過、10 跳過、0 失敗。S1–S4 實際 RAW 預覽的重取樣均達門檻。Mac Release、簽章及隱私掃描均為 `PASS`。Claude 在 `ee1163b` 的 Mac Release 候選以實際點擊複驗，C1-11 與 C1-12 均為 `PASS`。[C1 第三輪修正驗證](../testing/reports/2026-12-05-0.2.0-c1-fixes.md#第三輪-c1-修正2026-12-06)

2026-12-06 第四輪。完整 `swift test` `PASS`，2,799 項中 2,789 通過、10 跳過、0 失敗。Claude 在 `1778173` 獨立重建未簽章 iPad Release，Mac 與 iPad Release 隱私掃描均為 `PASS`。Mac 實際點擊複驗的 S1 近黑取樣、來源確認框與同路徑重建對照均為 `PASS`。選單「還原」可用，實體鍵盤 ⌘Z／⇧⌘Z 在第四輪仍為 `NOT RUN`，本輪實體鍵盤結果另見人工驗收。[Claude Mac 複驗](../testing/reports/2026-12-05-0.2.0-c1-fixes.md#claude-mac-複驗第三四輪)

2026-12-06 第五輪。C1-14 補齊八語 112 鍵並加入原始碼覆蓋測試。C1-13 加上 Mac 十字游標、iPad 懸停十字標記和兩端選取樣式。Focused tests 199 項中 197 通過、2 跳過。完整 `swift test` 2,804 項中 2,781 通過、23 跳過、0 失敗。Mac 與未簽章 iPad Release 隱私掃描為 `PASS`，兩端成品均讀回「儲存狀態」。[第五輪驗證](../testing/reports/2026-12-05-0.2.0-c1-fixes.md#第五輪-c1-修正2026-12-06)

2026-12-07。iPad JPEG 在 `44ba843` 重跑 `PASS`，10／10 成功，系統終止 0 次，有效 n=10，physical footprint 區間峰值最高 670.42 MiB。Mac TIFF、Mac JPEG、iPad TIFF 依使用者決定沿用既有結果。前次 iPad JPEG 組的 `FAIL` 保留。[C1 實機報告](../testing/reports/2026-12-05-0.2.0-c1-fixes.md)

## 下一步

AI 可獨立完成的項目已清空。需要使用者的項目：決定 Files 直接交件；取得 USB-C Hub 後驗 AI-F1 與 SD 卡匯出（或手動在 iPad 加入再移除 SD 卡根目錄來源）；實體鍵盤、Pencil、VoiceOver 項目；Lightroom Gate 2 與合格灰卡素材。
