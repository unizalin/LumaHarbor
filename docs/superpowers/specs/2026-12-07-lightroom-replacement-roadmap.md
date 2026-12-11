# LumaHarbor 取代 Lightroom 的定位與路線

- 建立：2026-12-07。本文件整合使用者與 Claude 在 0.2.0 C1 結案後的產品討論，記錄定位、非目標、功能缺口與版本路線。
- 更新：2026-12-09，依 `origin/main` `cbe7b61` 補上進度。
- 具約束力的決定見 [D-017](../../coordination/DECISIONS.md#d-017--lumaharbor-targets-a-personal-lightroom-replacement)。
- 本文件只記錄版本層級的方向與進度。各項驗收 gate 的狀態以 [CURRENT.md](../../coordination/CURRENT.md) 為準。

## 何時參考本文件

- 規劃新功能、排序待辦、選擇技術或模型之前，先讀本文件。
- 修 bug、補驗收、更新協作狀態時，以 `CURRENT.md` 為準，不需要以本文件決定範圍。
- 每完成一個版本，或使用者改變方向時，更新本文件的進度與待決事項。

## 定位

LumaHarbor 的目標是取代使用者日常的 Lightroom Classic 修圖流程，讓使用者不必依賴訂閱制軟體。

- **不用訂閱、完全本機。** 照片和編輯留在使用者的資料夾與 sidecar，不上雲端。
- **Mac 與 iPad 同一個 App。** 兩端共用 Sidecar v5 與同一套調整管線。外接來源的編輯存在照片旁的可攜式 sidecar，同一顆硬碟可在 Mac 與 iPad 之間換接。
- **AI 要好用，也要快。** 使用者認為 Luminar 的 AI 好用但太慢。LumaHarbor 只做 Apple 平台，優先使用 Apple Vision、Core ML、Core Image 與 Metal，以裝置上的神經網路引擎和 GPU 達成即時或接近即時的回饋。
- **圖庫要好用。** 使用者認為 Photomator 的圖庫難用。LumaHarbor 直接管理資料夾與外接來源，不綁 Apple 照片圖庫。
- **AI 產生的是可再調整的遮罩或參數。** 不做一鍵定案、無法微調的黑盒效果。

## 使用者最常用的五項功能

使用者在 Lightroom Classic 最常用：基本調整、漸變濾鏡、AI 天空、降噪、批次同步。

| 功能 | 狀態（2026-12-09） | 已完成 | 剩餘缺口 | 剩餘粗估 |
| --- | --- | --- | --- | --- |
| 基本調整 | 可用 | 曝光、白平衡、色調、HSL、曲線、色彩分級、清晰度、紋理、去朦朧、銳利化、暈影、顆粒、鏡頭校正 | 顏色未與 Lightroom 對等（Lightroom Gate 2 `FAIL`），自用不阻擋 | — |
| 批次同步 | 完成 | 多選拖滑桿自動同步、10 個群組的「同步設定」與複製貼上、幾何與局部調整可選擇同步、一次復原來源與所有目標（[PR #12](https://github.com/unizalin/LumaHarbor/pull/12)、[#13](https://github.com/unizalin/LumaHarbor/pull/13)） | — | — |
| 漸變濾鏡 | 大部分完成 | 線性、放射漸層；遮罩增加、減去、交集；色票；ND 減光與天空預設；局部清晰度、去朦朧、銳利化、降噪；亮度範圍羽化與漸層方向修正（[PR #10](https://github.com/unizalin/LumaHarbor/pull/10)、[#11](https://github.com/unizalin/LumaHarbor/pull/11)、[#15](https://github.com/unizalin/LumaHarbor/pull/15)） | 局部雙色漸層、局部分離色調（全域色彩分級已有） | 1–2 週 |
| AI 天空 | 未開始 | 過渡方案可用：線性漸層 ∩ 亮度範圍 | 選定授權合適的開源天空分割模型，轉為 Core ML，接成可再調整的遮罩元件 | 2–4 週 |
| 降噪 | 傳統降噪可用 | 全域與局部傳統降噪 | AI 降噪：選定授權合適的開源模型轉為 Core ML，驗證 Sony 高 ISO 效果與 iPad 速度、記憶體 | 4–6 週，風險最高 |

五項中，批次同步已完成，漸變濾鏡大部分完成，基本調整可用；AI 天空與 AI 降噪尚未開始。

## 版本路線

| 版本 | 內容 | 狀態 |
| --- | --- | --- |
| 0.2.0 收尾 | B1 精簡實機驗收、日常巡檢（裁切、局部遮罩、搜尋排序、批次匯出、XMP 預設、重開保留） | 大致完成。實體 iPad 驗收與修正已合併（[PR #18](https://github.com/unizalin/LumaHarbor/pull/18)–[#20](https://github.com/unizalin/LumaHarbor/pull/20)、[#23](https://github.com/unizalin/LumaHarbor/pull/23)、[#26](https://github.com/unizalin/LumaHarbor/pull/26)、[#29](https://github.com/unizalin/LumaHarbor/pull/29)、[#32](https://github.com/unizalin/LumaHarbor/pull/32)、[#34](https://github.com/unizalin/LumaHarbor/pull/34)）。B1 筆劃中斷、實體鍵盤、Pencil、VoiceOver 等需實機操作的 gate 見 `CURRENT.md` |
| 0.3.0 | 漸變濾鏡與遮罩組合、自選顏色與預設、局部參數擴充、選擇性批次同步、外接來源可攜 sidecar | 完成。[PR #10](https://github.com/unizalin/LumaHarbor/pull/10)–[#16](https://github.com/unizalin/LumaHarbor/pull/16) 已合併，Mac 與實體 iPad 驗收完成。App 版本號仍為 0.1.1（build 5），依 D-018 改為 0.3.0 |
| 0.3.x | AI 天空：先做模型調查（授權、Core ML 轉換、速度），再接入天空分割模型；局部雙色漸層、分離色調 | 下一步 |
| 0.4.0 | AI 降噪 | 未開始 |
| 之後 | 圖庫與挑片（色標、全螢幕篩選、智慧相簿）、AI 人物遮罩、一鍵增強、Structure、自動構圖與水平、風格濾鏡、景深類效果 | 待排序。已先完成 Mac 大型圖庫查詢分頁（[PR #43](https://github.com/unizalin/LumaHarbor/pull/43)）與 XMP 預設欄位互通報告（[PR #44](https://github.com/unizalin/LumaHarbor/pull/44)） |

剩餘時程粗估：0.3.x 約 3–6 週（AI 天空 2–4 週，加上局部雙色漸層與分離色調）；含 AI 降噪再加 4–6 週。

## 非目標

- **Mac 與 iPad 編輯自動同步。** 維持 P1，工作量大且有覆蓋編輯的風險。跨裝置以外接來源的可攜 sidecar、預設或 XMP 手動交接。
- **生成式功能。** 生成式移除、替換、擴圖與完整換天空，需大型生成模型，本機難以達到商業軟體品質。
- **Lightroom 的 AI 助手。** 輔助 Lightroom 會讓使用者繼續依賴訂閱制軟體，與定位相反。
- **逆向第三方軟體。** 不反編譯、不抽取 Lightroom、Luminar 或其他閉源軟體的程式碼與模型，也不使用非官方散布的版本。

ChatGPT 照片分析候選已結案，移出路線（[D-020](../../coordination/DECISIONS.md#d-020--chatgpt-照片分析候選結案移出路線)、[漂移評估](../../testing/reports/2026-12-09-chatgpt-candidate-drift.md)）。

## 開發方式

- **公開技術優先。** 遮罩合成、局部對比、引導濾波、語意分割、景深估計、色彩轉移都有公開論文與實作可參考。
- **授權。** LumaHarbor 為 MIT 授權。可採用 MIT、Apache-2.0、BSD 類程式與模型。GPL 程式（例如 darktable、RawTherapee）只參考概念，不複製程式碼。採用任何模型前，核對程式碼與權重各自的授權。
- **黑箱比對。** 只使用合法取得的軟體輸出作為效果參考，且只比對輸入與輸出，不拆解程式。
- **速度要能量測。** 每個 AI 功能訂定速度上限，並像 C1 記憶體試次一樣以實機量測驗收。暫定值：AI 遮罩 Mac 0.5 秒、iPad 1 秒內完成；滑桿拖動時預覽即時更新。數值待使用者確認。
- **預覽與匯出一致。** 新的局部或 AI 效果必須有預覽與匯出一致的自動測試，並以 S1–S6 樣本代號記錄。

## 遷移

使用者可在 Lightroom Classic 執行「中繼資料 → 將中繼資料儲存至檔案」，在每張照片旁寫出 `.xmp`。LumaHarbor 已能讀取 Lightroom XMP 預設，匯入時會顯示套用、近似與未支援的欄位（[XMP 互通報告](../../testing/reports/2026-12-09-xmp-interop-matrix.md)）。下一步評估從 XMP 匯入遮罩組合與局部顏色設定。

## 待決事項

- AI 速度上限的最終數值：以 AI 天空 spike 的 M1 iPad 與 Mac 實測定案。
- 是否自訓 U²-NetP 天空模型：DETR 對照結果出來後決定。
- 降噪模型的選型與授權核對。

已決：

- 批次同步需要選擇性同步對話框（[PR #13](https://github.com/unizalin/LumaHarbor/pull/13)）。
- 0.3.x 順序：AI 天空調查已完成（PR #54），局部線性雙色漸層與分離色調已併入（PR #58）。
- 2026-12-10 決策批次見 [D-018](../../coordination/DECISIONS.md#d-018--2026-12-10-決策批次版本號ai-天空遮罩不透明度與色標)：版本號改 0.3.0、天空先用 Apple DETR 對照、天空遮罩存快取、無天空時空遮罩加提示、預覽與匯出都做邊緣細化、修正單一遮罩不透明度平方並保留舊編輯外觀、色標寫入 XMP、放射狀雙色延後。
