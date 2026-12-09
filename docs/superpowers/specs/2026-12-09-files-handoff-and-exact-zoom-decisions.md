# Files 直接交件與精確縮放：待決策提案

- 日期：2026-12-09。起草者：Claude。狀態：**待使用者決定**。決定後再寫入 `docs/coordination/DECISIONS.md`，並更新對應的驗收矩陣。
- 來源 gate：[筆刷效能與驗收修正規格 §6.1](2026-10-06-brush-performance-and-acceptance-repair-spec.md) 的 `UI-SIM-01`，以及 [主線白平衡與筆刷整合規格](2026-10-05-mainline-white-balance-brush-integration.md) 的 0.75×／1×／2× view zoom。
- 目前狀態：[iPad 實機複驗](../../testing/reports/2026-12-09-ipad-device-recheck.md) 中，Files 直接交件為 `FAIL`（產品缺口），精確縮放為 `BLOCKED`。

## 決策 1：Files 直接交給 App

### 現況

- `UI-SIM-01` 要求「Files 開啟」，並確認 inspector、畫布、落點與保存正確。
- 在 Files 長按 RAW →「打開方式」，畫面顯示「沒有 App」。App 的 Info.plist 沒有 `CFBundleDocumentTypes`，程式也沒有 `onOpenURL`。
- App 內已有兩條從 Files 取檔的路徑，實機都可用：
  - 「開啟 RAW…」：複製成 App 複本。
  - 「加入來源」：原位使用資料夾。
- 儲存模式在圖庫標籤上可辨識，模擬器驗證 `PASS`。

### 選項

| 選項 | 內容 | 成本與風險 |
| --- | --- | --- |
| A. 實作直接交件 | 宣告 RAW／DNG 文件類型，`LSHandlerRank` 設為 `Alternate`，加上 `onOpenURL`。從 Files 交件進來的檔案一律走現有的 App 複本匯入，不支援原位編輯。 | 中等。需要處理 security-scoped URL、重複匯入、App 冷啟動時交件，以及失敗提示，並新增模擬器與實機驗收。 |
| B. 修訂規格，不做直接交件 | 把 `UI-SIM-01` 的「Files 開啟」改成「經『開啟 RAW…』或『加入來源』從 Files 取檔」，直接交件移到功能待辦。 | 低。只改文件。缺點是使用者在 Files 或其他 App 裡無法用「打開方式」選 LumaHarbor。 |

### 建議

**選 B。** 0.2.0 是自用穩定版。實際工作流程是從圖庫的來源與「開啟 RAW…」進入，現有兩條路徑都已在實機驗證過。直接交件是新功能，不是驗收缺陷；做了會帶出新的匯入邊界情況。等到正式發行規劃時，再以選項 A 另案處理。

## 決策 2：精確縮放座標對照

### 現況

- 規格要求在 0.75×、1×、2× view zoom 下驗證筆刷落點與保存。
- iPad 畫布倍率由 `PadCanvasViewport` 限制在 fit（1×）到 5×，因此 0.75× 不是 App 能到達的狀態。
- 雙指縮放只會在手勢進行中顯示倍率，沒有精確設定 2× 的方法。
- 筆刷、遮罩與裁切的疊圖都畫在套用 `scaleEffect`／`offset` 的同一層內容裡，觸控座標由 SwiftUI 換算回未縮放座標。因此落點換算在結構上不受畫布倍率影響。
- 現有測試以 `PadCanvasViewport(scale: 2…)` 驗證版面政策；實機也驗過放大後平移、裁切框與比較分隔線（IPAD-F3、IPAD-F4）。

### 選項

| 選項 | 內容 | 成本與風險 |
| --- | --- | --- |
| A. 修訂矩陣為 fit／2×／4×，並加入測試掛鉤 | 刪除 0.75×。只在 DEBUG 建置加入啟動參數（例如 `-LumaHarborCanvasScale 2`），讓 UI 測試能把畫布設成精確倍率，再以 landmark 影像驗證落點。 | 小到中等。掛鉤只存在 DEBUG 建置，Release 行為不變。 |
| B. 加入使用者可見的倍率控制 | 例如雙擊切換 fit／2×，或加上倍率選單。 | 中等。這是 UI 設計變更，需要另做體驗審查。 |
| C. 只修訂規格 | 刪除 0.75×，改為「fit 與任意放大倍率」，並以現有的結構論證和單元測試取代精確倍率的實機對照。 | 最低。但 2× 的像素落點仍沒有端到端證據。 |

### 建議

**選 A。** 0.75× 本來就不是產品能到達的狀態，應從規格刪除。保留 fit、2×、4× 三個倍率，並用 DEBUG 專用的啟動參數取得精確倍率。這樣可以補上端到端的落點證據，又不改變使用者介面。實作可交給 Codex：掛鉤、模擬器 UI 測試、landmark 落點量測，Release 建置要另外確認沒有這個參數。

## 決定後要更新的文件

- `docs/coordination/DECISIONS.md`：新增 D-015（Files 交件）與 D-016（縮放矩陣）。
- 筆刷驗收修正規格 §6.1 的 `UI-SIM-01`，以及主線整合規格中的縮放矩陣。
- `docs/coordination/CURRENT.md`：把對應的 gate 改為新範圍，或移到待辦。
