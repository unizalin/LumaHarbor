# 快速重掃：實作計畫

狀態：使用者於 2026-12-25 核准並完成。撰寫者 Claude，基準 `9856f2c`。結果見文末。

## 要解決的問題

每次重新掃描圖庫，App 都會把每一張 RAW 重新打開，即使檔案完全沒變。位置在 `Sources/PhotoLibraryCore/Service/PhotoLibraryService.swift` 的 `inspectSynchronously`：每個檔案都讀開頭與結尾各 1 MiB 算指紋，再用系統的 RAW 解碼器讀拍攝資訊並確認能開。

1,000 張 24 MP 合成 DNG，release 版，Mac（Apple M4）：

| | 目前 | 改後 |
|---|---|---|
| 沒有變動時重掃 | 9.4–11.9 秒 | 0.17 秒 |
| 從硬碟讀取（清掉系統快取後） | 2,114 MB | 低於 1 MB |
| 第一次掃描 | 11.2–15.0 秒 | 9.9 秒（沒有改善，差距是量測波動） |

## 做法

掃描後記下每個檔案的大小、修改時間、變更時間，以及當時讀到的指紋和拍攝資訊。下次掃描時，三項都相同就沿用，不打開檔案。

- 紀錄放在 App 快取資料夾的 `scan-stamps/<圖庫編號>.plist`。1,000 張約 168 KB。
- 紀錄遺失、損壞、系統版本或解碼器改變時，自動做一次完整檢查。
- 只記錄成功打開的檔案。打不開的檔案每次都會重試。
- 修改時間距離現在不到 2 秒的檔案不記錄，因為某些磁碟的時間不夠精細。
- 不改圖庫檔、修圖紀錄、SQLite 結構或任何對外介面。

## 已知風險

**exFAT 磁碟上，「大小相同而且修改時間也相同」的檔案被換掉時，App 不會發現。** exFAT 的變更時間會跟著修改時間走，已用 exFAT 映像檔確認。Mac 內建磁碟（APFS）沒有這個問題，有測試保護。這種情況需要工具刻意保留日期，而且內容不同但大小一樣。後果是顯示舊的拍攝資訊，RAW 和修圖紀錄不受影響。系統更新後的第一次掃描會自動修正。

## 不在範圍內

- 不改「何時掃描」。自動發現新照片是另一個決定。
- 不改第一次掃描的速度。
- 不改 SQLite 寫入方式。
- 不順手整理 `PhotoLibraryService.swift`。
- 不推送、不開 PR、不合併、不安裝。這些要另外問使用者。

## 測試保護了什麼

新測試先在故意改壞的版本上跑過，確認抓得到錯：

| 故意改壞的地方 | 失敗的測試 |
|---|---|
| 完全不沿用紀錄（等於現在的行為） | `testARescanReadsOnlyFilesThatChanged` 等 3 個 |
| 不比對檔案是否變動 | `testARescanReadsOnlyFilesThatChanged`、`testNewContentWithTheOldSizeAndDateIsNoticedOnAPFS` |
| 拿掉 2 秒規則 | `testAFileWrittenJustNowIsReadAgain` |
| 不看變更時間 | `testNewContentWithTheOldSizeAndDateIsNoticedOnAPFS` |
| 不管系統版本 | `testAnotherSystemVersionMeansAFullCheck` |

## 回退

還原步驟 2 的提交即可。留在快取資料夾的 `scan-stamps` 舊版 App 不會讀取，可以直接丟掉，沒有資料要轉換。

## 驗收結果（2026-12-25，Claude 自評）

| 項目 | 結果 |
|---|---|
| 240 張 24 MP 合成 DNG，debug 版 | 重掃每張 8.06–8.34 ms，改後 0.19–0.25 ms。`PASS` |
| 124 張真實 Sony ARW，Mac 內建磁碟，debug 版 | 第一次每張 32.9 ms，重掃每張 0.17–0.29 ms，照片資料相同。`PASS` |
| 真實 ARW，exFAT 映像檔 | 10 張 52 ms、30 張 56 ms。每張約 0.2 ms，另有約 50 ms 的固定存檔時間。`PASS` |
| Mac 隔離複本 | 重掃兩次，其中一次先改一張照片的日期。28 張都正常，RAW 雜湊不變。`PASS` |
| iPad 模擬器 | 重掃後移除已不在資料夾的照片，剩 31 張。旗標與已編輯標示都在。`PASS` |
| 實體 iPad、真正的外接磁碟 | `NOT RUN` |
