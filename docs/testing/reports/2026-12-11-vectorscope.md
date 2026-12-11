# 向量示波器（Cb/Cr）

- 日期：2026-12-11
- 分支：`claude/vectorscope`
- 基底：`origin/main` `9d4658f`
- 受驗提交：`247b4b7`（agy 修正後）；Muse 修正後見「Muse 修正後驗證」
- 撰寫：Claude；審查：Antigravity `agy`（唯讀，`--mode plan`）、Muse（使用者貼上）
- 來源：[下一步機會分析](../../superpowers/plans/2026-12-10-next-opportunities.md) 1.10

## 做了什麼

- `RawProcessingCore` 新增 `VectorscopeComputer` 與 `VectorscopeData`。輸入為編輯器已顯示的預覽 `CGImage`，先以最近鄰取樣縮到長邊 256 px 的 sRGB 緩衝，再用 BT.709 係數換算 Cb／Cr，放入 129 × 129 格（奇數格讓中性灰落在單一格中心）。色度範圍為 ±0.625，完整飽和的綠與洋紅（半徑約 0.6）仍在圖內。
- `EditorSession` 與直方圖共用同一個背景任務與過時防護（frame generation、編輯版本、預覽意圖）。兩者並行計算、各自完成即發布，向量示波器不會拖慢直方圖。關閉照片或解碼失敗時兩者一起清空。
- `AdjustmentUI` 新增 `VectorscopeView`：色相圓、BT.709 單軸上限參考環、十字線、123° 膚色線、75% 色條的六個目標框。密度圖在主執行緒外光柵化，並依資料值快取，其他預覽狀態變動不會重算。
- `HistogramPanel` 標題列加一顆圖示切換鈕（直方圖 ↔ 向量示波器），RGB／明度選擇器維持兩段，窄欄不會被擠壓。Mac 檢閱器（調整與資訊兩處）和 iPad 資訊面板用同一個元件，以參數傳入資料，沒有 `#if os`。
- VoiceOver 會唸出整體色偏（依樣本加權平均的色度，取最近的六色之一，接近中心時為「中性」），沿用既有在地化字串，沒有新增字串。
- 色域：向量示波器以 sRGB 量測。編輯器預覽固定輸出 RGBA8 sRGB（`RawColorSpaceCatalog.outputColorSpace`），所以畫進 sRGB 緩衝只是複製。若直接傳入較寬色域的影像（例如 Display P3），會先轉成 sRGB，超出 sRGB 的顏色會堆在 sRGB 邊界，色度偏低。
- 新字串「Vectorscope」「No vectorscope available yet」補齊 8 種語言。法文與英文同為 Vectorscope，已加入法文同形字允許清單。
- 未改任何渲染演算法，未加第三方套件。

## 效能

以 1,067 × 1,600 合成預覽量測（debug 建置、單執行緒、12 次）。向量示波器每次約 7.3–10.7 ms，同一張圖的直方圖約 185–195 ms。兩者並行且各自發布，所以預覽出圖時不需等它，也不必依顯示模式另外關閉計算。此量測只用來比較兩者，不能代表 Release 的絕對耗時。

## 測試

| 測試 | 內容 |
| --- | --- |
| `VectorscopeComputerTests`（12 項） | 中性灰（0–255）落在中心格；紅、洋紅、藍、青、綠、黃落在 BT.709 角度（±1.5°）；純紅到外圈；純綠不被夾到邊界；兩色分佈的格數與像素數；空緩衝；全透明與近透明略過；半透明預乘還原；未預乘輸入夾在範圍內；Display P3 影像先轉 sRGB；大圖先降採樣；膚色線介於紅與黃之間 |
| `VectorscopePresentationTests`（9 項） | Cb 向右、Cr 向上；膚色線落在左上圓周；空資料不畫；列翻轉使 +Cr 在上；六個 100% 飽和色都在圓內；密度圖尺寸；紅色與中性的顯示色；VoiceOver 色偏名稱（中性、紅、綠、藍、灰中帶少量黃） |
| `EditorSessionHistogramTests`（新增 4 項） | 以預設計算取得向量示波器，灰畫面落在中心、關閉照片後清空；過時結果不覆蓋目前結果（每次呼叫有不同標記）；下一次渲染失敗時兩個示波器都清空；關閉照片後才完成的計算不會發布 |
| 既有原始碼合約測試 | `InspectorHistogramContractTests`、`CurveHistogramContractTests` 改為比對新的呼叫參數 |

另以暫時測試把 `VectorscopeView` 畫成圖檔目視確認（未提交）：膚色色塊靠近膚色線，綠葉往綠方向，灰階在中心，純紅、綠、洋紅都在圓周內。

## 驗證（`247b4b7`）

| 指令 | 結果 | 出碼 |
| --- | --- | --- |
| `swift test` | `PASS`：2,998 項、24 跳過、0 失敗 | 0 |
| `Scripts/build-app-bundle.sh release` | `PASS` | 0 |
| `codesign --verify --deep --strict build/LumaHarbor.app` | `PASS` | 0 |
| `Scripts/verify-release-privacy.sh build/LumaHarbor.app` | `PASS` | 0 |
| `xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Release -destination 'generic/platform=iOS' -derivedDataPath .build/vectorscope-ipad-release -jobs 4 CODE_SIGNING_ALLOWED=NO build` | `PASS` | 0 |
| `Scripts/verify-release-privacy.sh`（iPad Release app） | `PASS` | 0 |
| Mac 與 iPad 實機開真實 RAW 目視檢查 | `NOT RUN` | — |
| 安裝到 `/Applications` 與實體 iPad | `NOT RUN`（未合併，不觸發部署） | — |

## 審查

### Antigravity `agy`（唯讀，`--mode plan`，只讀本分支 diff）

第一次呼叫因參數順序錯誤（`-p` 吃到 `--mode`）出碼 2，未產生審查；修正參數後重跑，出碼 0。

| 項目 | 處理 |
| --- | --- |
| BLOCKER：100% 飽和的紅、青、綠、洋紅超出 ±0.5 的圓形裁切而消失 | 採納。色度範圍改為 ±0.625，加測試確認六色都在圓內、純綠不被夾到邊界 |
| BLOCKER：密度圖在 `body` 內、主執行緒上光柵化 | 採納。改在 `.task(id:)` 內以背景工作產生並快取；`hueColor` 改為無陣列配置 |
| SHOULD-FIX：無條件計算向量示波器，且等兩者都完成才發布 | 部分採納。改為各自完成即發布。未依顯示模式關閉計算：量測顯示它只佔直方圖成本的一小部分，見「效能」 |
| SHOULD-FIX：三段選擇器在窄欄與長語系會被截斷 | 採納。改為獨立的圖示切換鈕，選擇器維持兩段 |
| SHOULD-FIX：過時結果測試在移除防護時也會通過 | 採納。每次呼叫在等待前取得不同標記，明確斷言顯示的是第 2 次結果 |
| SHOULD-FIX：未夾住還原後的數值、近透明像素、縮圖插值混色 | 採納。夾到 0…1、略過 alpha < 16、改用最近鄰取樣 |
| SHOULD-FIX：缺少測試 | 採納。補六色角度、半透明、P3、多色分佈、解碼失敗清空、圓內檢查 |
| NIT：字串未依字母排序 | 不採納。`Localizable.strings` 依功能分組，並非全檔排序，新字串放在直方圖字串旁 |
| NIT：窄欄左右無內距 | 採納，改為四周 6 pt |
| NIT：目標框標籤未使用 | 保留為識別字並加註，不畫在圖上，避免另需在地化 |
| NIT：偶數格中心偏移、角度可能等於 360 | 採納。改 129 格，角度回繞到 0 |
| NIT：預乘捨入、位元組順序 | 採納 |
| NIT：測試中的固定 50 ms 等待 | 不採納。沿用同檔既有直方圖測試的寫法 |

### Muse（使用者貼上，結論：無 BLOCKER）

每項都先對照程式碼確認。

| 項目 | 處理 |
| --- | --- |
| SHOULD-FIX 1：選向量示波器並收合時，剪裁摘要消失 | 成立，採納。收合時兩種模式都顯示剪裁摘要，恢復原直方圖行為 |
| SHOULD-FIX 2：關閉後才完成的慢計算可能重新發布 | 不成立，但補測試。`open()`／`close()` 都先呼叫 `cancelPendingWork()` 取消 `histogramTask`，發布前逐筆檢查 `Task.isCancelled`；`close()` 也遞增版本計數，形成第二層防護。新增「關閉後才完成的計算不會發布」測試。突變驗證：拿掉取消檢查後仍通過（第二層防護擋下）；三道防護全拿掉時失敗，確認測試有效 |
| SHOULD-FIX 3：Display P3 先轉 sRGB 被裁切 | 預覽固定為 sRGB，實際不會發生。於 `VectorscopeComputer` 註解與本報告寫明以 sRGB 量測及寬色域輸入的限制 |
| NIT 1：切換狀態未持久化 | 不採納。與既有 `mode`、`isCollapsed` 一致，皆為面板本地 `@State` |
| NIT 2：`PadHistogramBlock` 接線只有原始碼字串測試 | 不採納。iPad App 原始碼不在根套件的測試目標內，`swift test` 無法建立行為測試；接線只是一行轉傳，保留字串合約 |
| NIT 3：VoiceOver 只聽到「向量示波器」 | 採納。加 `accessibilityValue`，唸出整體色偏，沿用既有字串並有測試 |
| NIT 4：效能只量 Mac debug，未量 iPad 拖曳 | 記錄。iPad 實機拖曳成本列入實機驗收，目前 `NOT RUN` |
| NIT 5：只有圖示的切換鈕 | 維持。已有 `.help` 與 `accessibilityLabel` |
| NIT 6：新密度圖完成前仍顯示舊圖 | 維持。不到一個 frame，先清空反而會閃爍 |

## Muse 修正後驗證

受驗提交 `cc9bdb0`。

| 指令 | 結果 | 出碼 |
| --- | --- | --- |
| `swift test` | `PASS`：3,000 項、24 跳過、0 失敗 | 0 |
| `Scripts/build-app-bundle.sh release` | `PASS` | 0 |
| `codesign --verify --deep --strict build/LumaHarbor.app` | `PASS` | 0 |
| `Scripts/verify-release-privacy.sh build/LumaHarbor.app` | `PASS` | 0 |
| iPad Release 未簽章建置（同上 `xcodebuild` 指令） | `PASS` | 0 |
| `Scripts/verify-release-privacy.sh`（iPad Release app） | `PASS` | 0 |

## 未完成

- Mac 與 iPad 以真實 RAW 目視檢查向量示波器：`NOT RUN`。
- iPad 實機拖曳時的計算成本：`NOT RUN`。
- 合併、安裝與實機部署由使用者決定，本分支未合併。
