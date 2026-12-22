# LH-AI-2 本機隔離初修原型報告

> **歷史紀錄**　2026-12-22 由 Claude 從本機分支 `codex/lh-ai-2-prototype` 的工作樹收錄，原判定未改。文中的狀態、授權與下一步只適用於當時，現況見[任務表](../../coordination/OPTIMIZATION-STATUS.md)。文中的 `Tools/OneTapPrototype/` 只在原工作樹，沒有併入主線。

## 狀態

原型已建立，尚未接入產品、正式圖庫或任何持久化流程。本報告不宣稱產品通過，也不宣稱畫質或 iPad 實機驗收通過。

## 實作範圍

- `Tools/OneTapPrototype/` 是獨立 Mac CLI Swift 原型。
- 24 組記憶體內合成案例分為 A01–H03 八種情境，每類 3 例；自測對每一例獨立檢查來源、狀態、參數方向、鎖定、界限或明示放棄，不以有限值取代預期斷言。
- 基本自動與 AI 路徑分開；基本自動只有明示選擇才會執行。
- `VISION_REAL` 只接受實際 Vision 結果且尺寸相符；已知遮罩只經 `TEST_INJECTED` 測試入口，正式分析拒絕該來源。替代、空白、全白或錯位來源會拒絕。原型不輸出或保存遮罩。
- 參數使用逐像素亮度、滿強度建議差量與分離的儲存量化步幅（溫度 `1`、其餘 `0.1`）、強度 0–100、合法界限、手調／非預設鎖與有限差量。未提供量化風險時不自動提高曝光或陰影；風險輸入含噪點、光暈、背景截斷與白平衡能力，非法 baseline／像素／風險會失敗。取消／版本失效屬產品層尚未接線。
- 不讀寫圖檔，不呼叫天空模型，不連接產品、模型檔、圖庫、XMP 或 SQLite。

## 執行命令與結果

版本：Apple Swift 6.4.2，arm64-apple-macosx26.0；原型版本 `AI-2-prototype/1.0`。

```text
mkdir -p .build
swiftc -O -module-cache-path .build/AI2ModuleCache Tools/OneTapPrototype/OneTap.swift Tools/OneTapPrototype/Fixtures.swift Tools/OneTapPrototype/main.swift -o .build/one-tap-ai2
```

結果：`PASS`（exit 0）。

```text
.build/one-tap-ai2 --self-test
```

結果：`PASS`（24/24 合成案例；來源、尺寸、鎖定、0 強度、無效／非有限輸入、取消、版本失效與明示基本自動斷言通過）。

```text
.build/one-tap-ai2 --vision
```

結果：已實際執行 `VNGenerateForegroundInstanceMaskRequest`。主機補跑的 256x256 高對比人形正例取得有效遮罩；平灰負例無結果，沒有替代實作或靜默換路徑：

```text
VISION A01: source=VISION_REAL, maskPixels=14501, AI=[:], BASIC_AUTO=[exposure: 0.2]
VISION B01: source=VISION_REAL, maskPixels=14505, AI=[highlights: -35.0], BASIC_AUTO=[exposure: 0.2]
VISION G01: source=NONE, maskPixels=0, no Vision result
VISION: actual VNGenerateForegroundInstanceMaskRequest execution completed; outcomes are reported above without substitution
```

正例的遮罩像素以 `OneComponent8`／`OneComponent32Float` stride 與 0.5 閾值讀取，並以遮罩補集分析 AI。A01 未提出全域差異，B01 僅提出保守高光 `-35.0`；Basic Auto 均獨立提出 `exposure +0.2`。真 Vision 目前僅有可核對的高光保護路徑。

B01 舊版全黑主體／全白背景合成曾實際回傳 `NONE`，該結果保留為歷史未辨識證據，不計為通過。現版 B01 僅在 A01 紅色人形／藍底輸入上緣加入 `y < 24` 的近白天光帶，供主機重新執行；不得把未重跑結果預寫為通過。

## 未測與限制

- `NOT RUN`：真實照片、24 張隔離實拍盲測、Mac/iPad 30 次效能、實體 iPad、預覽／匯出／重開／復原／重做、取消與晚到請求的產品狀態、持久化與原圖畫質對照。這些仍不是 AI-1 完整驗收證據。
- Vision CLI 使用同一份 256x256 記憶體合成輸入；遮罩依 `kCVPixelFormatType_OneComponent8` 或 `kCVPixelFormatType_OneComponent32Float`、stride 與 0.5 閾值解析，並以驗證後遮罩補集分析 AI 建議，另列 `BASIC_AUTO`。正例為高對比非矩形人形輪廓，另有同圖上緣近白亮帶對照；黑白輪廓是未辨識的歷史輸入，負例為平灰無主體；若 Vision 無結果，必須保留 `NONE`，不得改用注入遮罩。CGImage 使用 `Data`／`CGDataProvider`，遮罩檢查 256x256 與 lock 狀態。
- 主機已對同一最新版完成 `swiftc -O`、24/24 合成斷言，以及 800 組主機獨立離線檢查：20 組非空主體 × 8 種強度（`0/1/12/33/50/67/99/100`）× 5 欄位，另驗上限、NaN、越界遮罩與注入隔離，均 `PASS`；800 組不是 24 案例自測本身。真 Vision 僅驗證 A01、B01 高光保護與 G01 `NONE`；目前沒有真 Vision 曝光或 Tint 建議，陰影及色溫方向使用明示假設風險輸入驗證規則，不等同真 Vision 或完整 AI-1 畫質驗收。取消目前僅由純函式驗證，未接產品非同步生命週期。主機以同一組遮罩拒收測試確認，修正前會遺失非預設鎖，修正後通過。
- 此版本未修改正式圖庫與產品程式，僅使用記憶體資料；`.build` 只作臨時編譯產物。
