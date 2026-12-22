# LH-AI-2P B01 合成預覽報告

> **歷史紀錄**　2026-12-22 由 Claude 從本機分支 `codex/lh-ai-2p` 的工作樹收錄，原判定未改。文中的狀態、授權與下一步只適用於當時，現況見[任務表](../../coordination/OPTIMIZATION-STATUS.md)。文中的 `Tools/OneTapPrototype/` 只在原工作樹，沒有併入主線。

## 範圍與基線

- 版本：AI-2P v1.5 首批（隔離原型）
- branch：`codex/lh-ai-2p`
- base/HEAD：`c8caa3d56e473494c67c27fac07c4c66a565eb97`
- 寫入範圍：`Tools/OneTapPrototype/Fixtures.swift`、`OneTap.swift`、`Preview.swift`、`PreviewChecks.swift`、`main.swift`、本報告。
- 素材：僅使用 `Fixtures.make(scenario: .backlit, number: 1)` 的本機合成 B01；未讀取正式圖庫、相簿、網路、原始照片或外部代理。

## 實作摘要

- 保留 A1 的 3 個 Swift 原型檔，新增隔離 `Preview.swift` 與 `PreviewChecks.swift`。
- `VisionProbe` 執行真實 `VNGenerateForegroundInstanceMaskRequest`；只接受非空、非全畫面、像素格式可讀且尺寸對齊的遮罩。
- B01 預覽建立三路：原編輯、使用者明選的 `BASIC_AUTO`、AI 並列建議。兩條建議路徑都透過 `RawProcessingCore.AdjustmentPipeline` 產生 CI 圖像。
- AI 建議保留參數、狀態、來源與理由；合成 HTML 將顯示三張實際輸出 PNG。輸出預定只在 `.build/AI2PPreview/`。
- `PreviewChecks` 覆蓋同值手調對照、手調／非預設保護、零強度、取消與過期、無持久寫入的自測說明。
- 預覽 AI 路由由 `Recommendation.values` 逐欄映射至 `PhotoAdjustments`；B01 實測 `VISION_REAL`、`READY`、`highlights=-35.0`。Basic 只有 `--include-basic` 明選時才呼叫 `basicAuto`，B01 實測 `exposure=+0.2`；未明選時不建立 Basic 路由或顯示其數值。
- 所有 CI render、PNG data 與 HTML 內容先在記憶體完成，逐像素／交付檢查通過後才由 `publishIfCurrent` 建立 `.build/AI2PPreview` 並寫檔；取消與版本過期各自拒絕 write closure。
- `VisionProbe` 舊有 `--vision` 路徑已移除內部 `basicAuto` 計算；其輸出只報告真 Vision 與 AI 建議。Basic 證據只在預覽明選 `--include-basic` 時產生，避免未選基本時有副作用。
- 本報告的 Basic `+0.2` 證據來自本機單樣本 B01 的 `--preview --include-basic`，不是 `--vision` 路徑；`--vision` 本身未執行 Basic。此原型沒有產品 UI，也不保證長任務或正式產品接線行為。

## 驗證矩陣

| Gate | 命令 | 結果 | 證據／原因 |
|---|---|---|---|
| core | `swift build --target RawProcessingCore --jobs 3` | PASS | 於具備 Metal Toolchain 的 Mac 環境完成（`.build/check-on-host.log`：Build complete）。 |
| build | `swiftc -O -module-cache-path .build/AI2PModuleCache -I .build/out/Products/Debug Tools/OneTapPrototype/*.swift .build/out/Intermediates.noindex/LumaHarbor.build/Debug/RawProcessingCore-t.build/Objects-normal/arm64/*.o .build/out/Intermediates.noindex/LumaHarbor.build/Debug/Localization-t.build/Objects-normal/arm64/*.o -o .build/one-tap-preview` | PASS | 實際型別編譯成功。主機 SwiftPM 產物位於 `.build/out`，故使用對應模組與 object 路徑。 |
| unit | `.build/one-tap-preview --self-test` | PASS | 24/24 fixture、28 assertion groups；0 failure。 |
| preview | `.build/one-tap-preview --preview --include-basic` | PASS | 真 Vision B01、三路 PNG、逐像素對照與失效交付拒絕均實際執行；HTML 為 PNG data URI 自含輸出。 |
| syntax | `swiftc -parse Tools/OneTapPrototype/*.swift` | PASS | exit 0。 |
| diff | `git diff --check` | PASS | exit 0。 |

### 實際輸出數字

- Vision B01：`256x256`，mask format `1278226534`，非空且非全畫面。
- AI：`VISION_REAL`、`READY`、`highlights=-35.0`。
- Basic（僅明選）：`READY`、`exposure=0.2`。
- 三路 PNG：各 `256x256`；HTML 使用 PNG data URI，自含且可離線開啟。
- Basic 路由與獨立 `PhotoAdjustments(exposure: 0.2)` 逐像素一致；AI 路由與獨立 `PhotoAdjustments(highlights: -35)` 逐像素一致；兩者均與原圖不同。

## 風險與待辦

先前受限環境曾缺少 Metal Toolchain；未下載或修改 Xcode 工具鏈。已由具備 Metal Toolchain 的 Mac 完成 core、實際型別編譯、self-test 與 preview。仍待 Gemini、Sol 與 Claude 審查；正式產品整合、圖庫接線與裝置驗收不在本任務範圍。
