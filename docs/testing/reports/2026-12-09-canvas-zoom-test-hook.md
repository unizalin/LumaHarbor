# iPad 畫布精確縮放與筆刷落點驗證

- 日期 2026-12-09。分支 `codex/canvas-zoom-test-hook`。
- 基準 `78f749e3b2777fbcca888d5fd0010c0d188d2a90`（任務開始時的 `origin/main`）。
- 決策提交 `092b4bda4123d056ce92c6bdb54c92a010aae717`。受驗程式提交 `0d364fd60cd923405a44e7bf882e771b3efb6a58`。
- 環境為 Apple Silicon、macOS 26.7.4、Xcode 27.2（27B52）、iPad Pro 11 吋（M4）模擬器 `LumaHarbor Layout QA`（iPadOS 18.6，直向）。

## 結果

fit（1×）、2×、4× 三組筆刷落點皆為 `PASS`。三組都使用在 App 內向右旋轉 90° 的照片。連續座標誤差上限為來源短邊的 `1e-6`，匯出落點誤差上限為 1 像素。此結果對應 [D-015](../../coordination/DECISIONS.md#d-015--ipad-筆刷以-fit24-驗證畫布落點) 與 `UI-SIM-01` 的縮放落點及保存子項。

| 倍率 | 幾何 | 畫面點（pt） | 預期來源 `(x, y)` | sidecar 來源 `(x, y)` | 連續誤差／來源短邊 | PNG 落點誤差（px） | 結果 |
| --- | --- | --- | --- | --- | ---: | ---: | --- |
| fit（1×） | 右轉 90° | (260, 560) | (0.43744374437443745, 0.711971197119712) | (0.4374437443744374, 0.711971197119712) | `8.33e-17` | 0.0522 | `PASS` |
| 2× | 右轉 90° | (590, 760) | (0.5587308730873087, 0.38321332133213315) | (0.5587308730873086, 0.38321332133213326) | `2.00e-16` | 0.2307 | `PASS` |
| 4× | 右轉 90° | (400, 690) | (0.5136138613861386, 0.5057380738073807) | (0.5136138613861385, 0.5057380738073808) | `2.00e-16` | 0.0764 | `PASS` |

| 倍率 | 預期 PNG 落點（px） | 實測變更範圍中心（px） | 變更範圍（含端點，像素索引） | 通道差大於 1 的像素數 |
| --- | --- | --- | --- | ---: |
| fit（1×） | (147.47075, 335.95680) | (147.5, 336.0) | x 135–159，y 323–348 | 514 |
| 2× | (315.79478, 429.10531) | (316.0, 429.0) | x 303–328，y 416–441 | 516 |
| 4× | (253.06211, 394.45545) | (253.0, 394.5) | x 240–265，y 382–406 | 516 |

三次匯出的尺寸均為 512 × 768。4× 冷啟後，v5 sidecar 與重啟前逐位元組一致，仍有三筆筆畫。原始合成 DNG、驗測副本與 App 複本的 SHA-256 均為 `1ed66c55c40f71591655416dd78114b9498dca503eb2d7f4860214d9fa8c1f88`。

## 操作與量測

採用 Git 外的 XCUITest 專案，沿用 `ipad-touch-harness` 依 bundle ID 操作已安裝 App 的方式，省去為一次驗收新增正式 App target。以 `XCUIApplication.launchArguments` 帶入 `-LumaHarborCanvasScale` 與每組倍率，使用 `XCUIApplication(bundleIdentifier: "org.lumaharbor.LumaHarborPad")` 在同一台模擬器依序冷啟。Debug 入口以 fit 為預設值，將有限數值限制在 1× 至 5×，每次開啟文件的初始 offset 都是 `(0, 0)`。

正式素材是先前模擬器 QA 的 `QA-Gradient.dng`（768 × 512、LumaHarbor QA Synthetic Bayer）。模擬器冷啟還原了前一份文件，初次探索曾觸發該文件的暫存匯出，已將該輸出移到垃圾桶。正式案例在確認畫面為 `QA-Gradient` 後開始。此模擬器上「Open RAW…」探索時未顯示選檔器，因此用獨立準備程式呼叫 `PhotoDocumentStore.importCopy`、`finalizeCreation` 與 `saveActiveDocumentID` 建立合成素材的 App 複本，之後由安裝的 App 冷啟還原。

1. 在 Geometry 的 Rotate & Flip 按下 Rotate Right，等待保存，匯出一張無筆畫的全解析度 PNG 作為基準。
2. 每個倍率冷啟後進入 Local Adjustments，新增執行曝光補償的 Adjustment Brush。將曝光從 0 增加兩格到 +0.2，保留尺寸 0.05、羽化 0、流量與濃度 1，再隱藏 Inspector。
3. 以 XCUITest 在表列點按一下，保存一筆單點 paint stroke。等待 autosave 後由 App 匯出全解析度 PNG，讀回 sidecar 的 `adjustments.brushMasks[].strokes[].path.points[0]`。以 stroke ID 比對前後，確認各組剛好新增一筆且既有筆畫內容一致。
4. 由 XCUITest 的 AX 幾何取得畫布矩形 `(0, 74, 834, 1111)` pt。用旋轉後的 512 × 768 影像尺寸獨立計算 fit 矩形 `(46.666666667, 74, 740.666666667, 1111)` pt。對中心 `(417, 629.5)` 和倍率 `s`，顯示正規化座標是 `u = 0.5 + (X − 417)/(s × 740.666666667)`、`v = 0.5 + (Y − 629.5)/(s × 1111)`，計算保留浮點精度。向右旋轉 90° 的逆轉換是來源 `(v, 1 − u)`。用來源像素尺寸換算預期點與保存點的歐氏距離，再除以來源短邊 512。
5. 將 PNG 解碼為 RGB8，與前一份 PNG 做逐像素差分。以任一 RGB 通道差大於 1 取出新筆畫範圍，計算範圍中心到預期輸出點 `(u × 512, v × 768)` 的歐氏距離。像素中心採半整數座標。fit、2×、4× 另外分別有 0、35,500、34 個像素的最大通道差恰為 1，符合規格的 `1/255` 門檻。

模擬器的合成素材 sidecar、PNG、XCUITest 結果與量測程式保存在本機忽略目錄 `build/canvas-zoom-qa/`。

## 建置與命令

以下以 `$QA_DIR` 表示本機暫存產物目錄，以 `$SIM_ID` 表示指定模擬器 ID。

| 命令或步驟 | 出碼 | 結果 |
| --- | ---: | --- |
| `swift test --filter PadCanvasViewportTests`（加入測試後、實作前） | 1 | 預期的編譯失敗。測試引用的解析方法尚未加入，執行 0 項。 |
| `swift test --filter PadCanvasViewportTests`（實作後） | 0 | `PASS`，8 項通過、0 跳過、0 失敗，其中 3 項是新增的參數測試。 |
| `swift test` | 0 | `PASS`，七個 XCTest 測試組合共 2,891 項，2,868 通過、23 跳過、0 失敗。 |
| `Scripts/build-app-bundle.sh release` | 0 | Mac Release `PASS`。 |
| iPad Release `xcodebuild`（如下） | 0 | 未簽章 Release `PASS`。 |
| iPad 模擬器 Debug `xcodebuild`（如下） | 0 | Debug `PASS`。 |
| `xcrun simctl boot "$SIM_ID"` 和 `xcrun simctl install "$SIM_ID" "$DEBUG_APP"` | 各 0 | 模擬器開機、安裝 `PASS`。第一次列舉 CoreSimulator 遇到連線錯誤，指定模擬器開機後重新列舉成功。 |
| 獨立 XCUITest 專案 `build-for-testing` | 0 | `PASS`。 |
| XCUITest `test-without-building`（基準、fit、2×、4×、4× 冷啟讀回） | 各 0 | 共 5 次，每次 1 項。5 通過、0 跳過、0 失敗。 |
| `Scripts/verify-release-privacy.sh`（Mac 及未簽章 iPad Release） | 各 0 | 兩個 Release app bundle 都是 `PASS`。 |
| `codesign --verify --deep --strict build/LumaHarbor.app` | 0 | Mac 建置產物簽章 `PASS`。 |

```zsh
export CLANG_MODULE_CACHE_PATH="$QA_DIR/clang-module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$QA_DIR/swiftpm-module-cache"
swift test --filter PadCanvasViewportTests
swift test
LUMAHARBOR_SCRATCH_PATH="$QA_DIR/mac" Scripts/build-app-bundle.sh release

xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad \
  -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' \
  -derivedDataPath "$QA_DIR/ipad-release" -jobs 5 CODE_SIGNING_ALLOWED=NO build
xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad \
  -configuration Debug -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath "$QA_DIR/ipad-debug" -jobs 5 CODE_SIGNING_ALLOWED=NO build

xcodebuild build-for-testing -project "$QA_DIR/harness/LayoutQA.xcodeproj" -scheme LayoutQA \
  -destination "platform=iOS Simulator,id=$SIM_ID" -derivedDataPath "$QA_DIR/harness-build"
TEST_RUNNER_STEPS="$STEPS" xcodebuild test-without-building -xctestrun "$XCTESTRUN" \
  -destination "platform=iOS Simulator,id=$SIM_ID" -parallel-testing-enabled NO \
  -resultBundlePath "$QA_DIR/$CASE.xcresult"
```

### Release 二進位檢查

```zsh
RELEASE_APP="$QA_DIR/ipad-release/Build/Products/Release-iphoneos/LumaHarborPad.app"
DEBUG_APP="$QA_DIR/ipad-debug/Build/Products/Debug-iphonesimulator/LumaHarborPad.app"
/usr/bin/strings -a "$RELEASE_APP/LumaHarborPad" | rg -n -F -- '-LumaHarborCanvasScale'
/usr/bin/strings -a "$DEBUG_APP/LumaHarborPad.debug.dylib" | rg -n -F -- '-LumaHarborCanvasScale'
/usr/bin/strings -a build/LumaHarbor.app/Contents/MacOS/LumaHarbor | rg -n -F -- '-LumaHarborCanvasScale'
```

- iPad Release 和 Mac Release 都是 `strings` 出碼 0、`rg` 出碼 1，各有 0 筆命中。
- Debug 模擬器 dylib 是 `strings` 出碼 0、`rg` 出碼 0，有 2 筆命中。該組態將 App 程式碼放在 Debug dylib。

## 未執行項目

- `NOT RUN` 實體 iPad、Pencil、簽章 iPad Release 安裝與啟動。
- `NOT RUN` 本輪以外的 `UI-SIM-01` 項目，包含 Files 直接交件、橫向與窄視窗。Files 交件決策待定。
