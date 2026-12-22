# B0 iPad 互動控制 QA v2

> **歷史紀錄**　2026-12-22 由 Claude 從本機分支 `codex/lh-b0-diag-02` 的工作樹收錄，原判定未改。文中的狀態、授權與下一步只適用於當時，現況見[任務表](../../coordination/OPTIMIZATION-STATUS.md)。文中的 `Tools/PadInteractionQA/` 只在原工作樹，沒有併入主線。

日期：2026-12-18

本文件只描述隔離 QA harness。它不修改正式產品、正式圖庫、模型、畫質、曝光、推論或權限，也不宣稱已完成實機量測。

## 設計

Swift harness 只在 QA-only Bundle ID `org.lumaharbor.LumaHarborPad.Phase0QA` 啟用，並要求唯一參數 `LHQA-D030-v2-<mode>_<UUID>`。v2 只接受 `auto`、`idle`、`manual`；`replay`、`export`、代理 menu 或 gesture 模式一律拒絕。D028 舊入口保留原 mode tail 與行為；D028 舊 readout 沒有 protocol 標記，Python 不以 Bundle ID 判讀，v2 判讀器只接受明確 `LHQA-D030-v2`。

`auto` 與 `idle` 每次 launch 只處理一份相同已知合成 Sky；主機重啟三次形成三輪，避免同一程序快取混入基線。輸出 JSON 包含 protocol、nonce、requestID、輸入 SHA-256、skyExpected、取消狀態、原11事件、主執行緒最大間隔與各階段最大間隔。所有結果只寫匿名 nonce 與測量數字，不寫照片路徑、書籤、裝置識別或原始檔名。

v2 不提供 menu 或 gesture 代理模式；沒有可靠原生 menu-open／手勢事件時，判讀器保留缺口，不補寫代理事件。`manual` 只等候人手點擊並保留操作事件。

## 固定條件與判讀

- 輸入是同一份本機合成 Sky 與 SHA；遮罩基準要求相同 `2939adaf…` 指紋。不得清除快取或建立另一份合成副本。
- D-030 門檻：首次／更新後首次準備最多 15 秒、提示代理最多 300 ms、就緒至粗遮罩最多 500 ms、主執行緒最大取樣間隔最多 100 ms。
- 取樣器在主執行緒以 100 ms 內週期取樣，並記錄每輪基準、峰值與最大間隔。程序 footprint 峰值不等同系統瞬間記憶體峰值。
- 缺事件、逆序事件、過期或錯 nonce、錯版本／模式、輸入或遮罩指紋不符，均封閉為 `DATA_INVALID`。Bundle ID 由 Swift harness gate，不由 Python 判讀器檢查。
- v2 只收已知合成 Sky；空遮罩負例僅限 QA11 Focus 對照，不納入 v2 判讀。採樣不足與 `NOT RUN` 分開記錄。

判讀器為 `Tools/PadInteractionQA/grade-v2.py`，只讀去識別 JSON，不接觸裝置或圖庫。自測命令：

```sh
python3 -B Tools/PadInteractionQA/grade-v2.py --self-test
git apply --stat Tools/PadInteractionQA/tests-v2.diff
```

離線自測結果：`grade-v2 self-test: PASS (8 checks: 3 positive, 5 negative)`、schema controls `29/29`、robustness `60/60`；`git apply --stat` 顯示只含兩個 QA11 原有原始檔的 QA-only v2 差異。主機已完成未簽 QA12 本機建置，包內模型逐檔 SHA-256 與 QA11 相符，隱私檢查退出 0；QA12 未獲准安裝裝置。QA11 舊版真機自動資料不是本次離線樣本，無需重做手點。

## QA11 實機自動對照與過去手點

已知 QA11 舊版自動基線為三個程序各跑 Sky、Focus1、Focus2、Sky，共 12 筆；預期結果為 `sky`、`empty`、`empty`、`sky`。遮罩前綴 `2939adaf`／`ba0ee4b7` 各 6 筆；首三筆每筆 `loading/predict=1`，末項均為 0，沒有 `inactive`。三輪四筆 `maxGap`（ms）依序為 `[77.169,51.122,51.937,46.490]`、`[59.300,51.559,49.260,46.642]`、`[71.920,57.343,47.637,58.357]`；`idleMax` 最大 26.033 ms。首圖 `mask` 為 341.230、275.573、269.311 ms，`hintFrame` 為 95.753、69.026、82.198 ms。這些是既有去識別自動觸發資料，不能替代 QA12 的冷啟、真實手點或手勢證據。

歷史 QA10／QA11 手點對照也只作背景：tap 前 1.5 秒最大間隔為 109.044／100.934 ms，tap 後為 153.913／136.472 ms；tap→loading 為 173.696／148.502 ms，loading→ready 為 13311.633／13148.662 ms，mask→首個 image 為 41.173／36.880 ms。新 QA11 自動 Sky 三輪的中位數為前段 23.326、後段 71.920、auto→loading 86.498、loading→ready 95.494、ready→mask 95.492、mask→image 31.359 ms。手點與自動條件不同，舊報告把跨 tap 間隔歸在終點，不能由此推定選單、模型或手點因果；不要求重做，QA12 實機資料仍是未執行缺口。

目前只待新授權的 QA12 `auto` 與 `idle` 三輪測試；不得清 cache 或改動正式來源。報告不得加入原始路徑、書籤、UDID、Team ID 或私有 fixture 資訊。
