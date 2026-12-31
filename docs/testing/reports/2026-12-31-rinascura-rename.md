# 改名 Rinascura 與新圖示的驗收結果（2026-12-31）

依 [D-082](../../coordination/DECISIONS.md) 開發。撰寫者 Claude，分支 `claude/rinascura-rebrand`，基底 `1dac3498`，產品程式碼 `0d3fad27`。版本仍是 0.3.2（8）。以 [PR #213](https://github.com/unizalin/LumaHarbor/pull/213) 合併。安裝結果記在 [CURRENT.md](../../coordination/CURRENT.md)。

測試只用複製出來的 6 張 RAW 與新建的測試圖庫。沒有開啟、修改或移動正式圖庫。環境是 macOS 26.7.5、Xcode 27.2、iPad Pro 11 吋模擬器（iPadOS 26.5）。

## 改了什麼

- 看得到的名稱全部改成 Rinascura：App、選單、視窗、權限說明、八種語言、README。
- Mac 的檔案是 `Rinascura.app`，裡面的執行檔仍是 `LumaHarbor`。
- App 圖示只有一份來源 `Resources/AppIcon.icon`，兩端共用。
- 首次使用畫面用 D 版，「關於 Rinascura」用 A 版。iPad 的「關於」在設定裡。
- 正式的圖樣在 [`Resources/Brand`](../../../Resources/Brand/README.md)，和候選稿分開。
- 安裝腳本會把識別碼相同的舊 `LumaHarbor.app` 換成 `Rinascura.app`，不會留下兩份。新版先複製並驗證完成，舊版才移到垃圾桶。

沒有改：Bundle Identifier、執行檔與 target 名稱、簽署與權限檔、`Application Support/LumaHarbor`、`library.sqlite`、`.lumaharbor`、偏好設定的 key、檔案格式。沒有任何資料搬移。

## 舊圖庫升級

做法：用改名前的版本建立圖庫並修圖，關閉後換成新版開啟，再修一次、匯出、重開。兩端都用相同的 Bundle Identifier 覆蓋。Mac 用隔離副本，它有自己的識別碼與家目錄。

| 項目 | Mac | iPad 模擬器 |
| --- | --- | --- |
| 換成新版後，資料檔與修圖檔 | `PASS`，全部相同 | `PASS`，全部相同 |
| 來源與照片數量、識別碼 | `PASS`，2 個來源、6 張 | `PASS`，2 個圖庫、3 張 |
| 修圖參數、裁切、旋轉 | `PASS` | `PASS` |
| 遮罩、快照 | `PASS` | `NOT RUN`，測試圖庫沒有放 |
| 評分、旗標、色標、關鍵字 | `PASS` | `PASS` |
| 自訂預設集 | `PASS`，兩個都在清單裡 | `PASS`，在清單裡，收藏也在 |
| 收藏與偏好設定 | `PASS`，14 項相同 | `PASS` |
| 來源資料夾的授權 | `PASS`，不必重新加入 | `PASS`，不必重新加入 |
| 繼續修圖 | `PASS`，只有新改的參數與修改時間不同 | `PASS`，只有新改的參數與修改時間不同 |
| 匯出 JPEG | `PASS`，6398 × 4083 | `PASS`，4672 × 5842 |
| 重開後 | `PASS`，新舊修圖都在 | `PASS`，新舊修圖都在 |
| RAW 的 SHA-256 | `PASS`，6 張不變 | `PASS`，不變 |
| 第二份空白圖庫 | `PASS`，沒有產生 | `PASS`，沒有產生 |
| 退回舊版 | `PASS`，改名前的版本讀得到新版做的修圖 | `PASS`，照片、評分、收藏都在，順序相同 |

資料庫的結構與版本前後相同，欄位只有「上次修圖時間」改變。

## 畫面

| 項目 | 結果 |
| --- | --- |
| Mac：首次使用、關於、圖庫、修圖，淺色與深色 | `PASS` |
| iPad 模擬器：首次使用、關於、圖庫、修圖、主畫面圖示，淺色與深色 | `PASS` |
| iPad 首次使用：最大字級，直向與橫向 | `PASS`，橫向可以捲動 |
| 圖示 1024、48、32、24 px | `PASS` |
| 圖示 16 px | 彩色 `PASS`，光芒與間隙看得出來，暗球輪廓很淡 |
| 系統單色圖示樣式的 16 px | 看不出暗球輪廓，見下方限制 |

首次使用畫面的說明文字和底色的對比，淺色 8.8、深色 9.8。

## 自動測試與建置

都在 `0d3fad27` 執行。

| 檢查 | 結果 |
| --- | --- |
| 完整測試（含天空模型），`python3 Scripts/test-parallel.py` | `PASS`，4,390 項全部執行、跳過 44 項、0 失敗 |
| 安裝與隔離腳本，`Scripts/tests/test-install-scripts.sh` | `PASS`，66 項 |
| 天空模型打包腳本，`Scripts/tests/test-sky-model-scripts.sh` | `PASS` |
| Python 腳本測試，`python3 -m unittest discover -s Scripts/tests` | `PASS`，41 項 |
| Mac Debug，`swift build` | `PASS`，完整測試前的建置 |
| Mac Release，`Scripts/build-app-bundle.sh release` | `PASS`，含天空模型 |
| 發行檔隱私檢查，`verify-release-privacy.sh` | `PASS` |
| iPad 正式 Xcode target，模擬器 Release 與 Debug | `PASS`，兩種都顯示 Rinascura，識別碼不變 |
| iPad 正式 Xcode target，裝置 Release（未簽署） | `PASS` |

跳過的 44 項需要私人素材或特定裝置，和主線相同。第一輪完整測試在改名的草稿上有 3 項失敗、13 項沒跑完。失敗的是兩項檢查原始碼位置的測試與一項翻譯允許清單，都已配合更新。沒跑完是因為同時編譯造成逾時。之後兩輪都全部通過。

## 交叉審查

Gemini（`gemini-4-neon-high`，high）唯讀審查三輪，只傳程式、文字檔與測試，不含照片、個人路徑或帳號。

1. `9d5a1593`：需要修改。差異太長被截斷，只看到一部分。提出安裝中斷會留空、產圖腳本沒檢查等問題。
2. `136e4419`，分三份：兩份文字檔 `PASS`；程式需要修改，指出安裝失敗會留下隱藏的半成品，以及旁白會唸出箭頭。
3. `0d3fad27`：`PASS`。

沒有採用的意見：

- 圖樣快取：畫面只在首次使用與「關於」出現，快取會讓八張圖一直佔記憶體。
- 缺圖時改顯示文字：打包時少了圖樣就會停止，測試也會載入全部八張。

## 限制

- 系統的圖示樣式設成單色或透明時，16 px 的暗球輪廓幾乎看不見。Xcode 27.2 不接受同時放入小尺寸專用圖，所以 16、24、32 px 的微調版是另外的資產。
- iPad App 內部的 `CFBundleName` 仍是 `LumaHarborPad`，它跟著 target 名稱。使用者看到的是 `CFBundleDisplayName`。
- 德、西、法、日、韓文的標語是新翻譯，沒有母語者檢查。
- 照片權限的說明和以前一樣只有英文。

## 還沒做

`NOT RUN`：正式安裝、實體 iPad、macOS 14 與 15、iOS 17、旁白實際操作、App Store 上傳。

## 正式升級、備份與回復

升級要等合併到 `origin/main`，而且使用者先關閉兩端的 App。

1. Mac 執行 `Scripts/install-release.sh mac`。它會先把資料與舊 App 備份到 `~/LumaHarbor-backups/mac-before-<版本>/`，再替換並比對。
2. iPad 執行 `Scripts/install-release.sh ipad`。它用同一個識別碼覆蓋安裝，先備份，安裝後與啟動後各比對一次。
3. 不要先刪除 iPad 上的 App。刪除會連同裡面的資料一起移除。

升級後可能要做的事：

- Dock 上的舊圖示會變成問號，要重新拖一次，因為檔名變了。
- 這個 Mac 版沒有開發者簽章，系統可能再問一次資料夾的權限。

回復 Mac：關閉 Rinascura，把 `Rinascura.app` 移到垃圾桶，再把備份裡的 `LumaHarbor.app` 複製回「應用程式」。資料沒有搬動，格式也沒變，舊版能直接開啟。資料本身有問題時，才用備份裡的 `data`。

回復 iPad：從改名前的 `1dac3498` 重新建置並覆蓋安裝，不要先刪除 App。這個步驟在模擬器測過，實體 iPad 還沒有。
