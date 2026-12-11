# Sony 對焦點讀取器（W1-4，F1，D-019）

- 日期：2026-12-11
- 分支：`claude/w1-focus-reader`，基準 `origin/main` `0b01ec0`
- 寫入者：Claude；審查：agy（`gemini-4-neon-high`）
- 計畫：`docs/superpowers/plans/2026-12-11-next-wave.md` W1-4；設計：[對焦點調查](../../reference/2026-12-11-focus-point-survey.md) 第 3 節、第 6 節 F1
- 範圍：只有讀取器與記憶體快取。不接 UI，不改索引 schema，不改 `CURRENT.md`。疊加顯示屬 W2-4（F2）。

## 變更

- 新增 `Sources/RawProcessingCore/Decoding/SonyFocusLocationReader.swift`：
  - `SonyFocusLocation`：影像寬高、對焦點 x／y（感光元件方向，未套用 EXIF 方向），以及可選的 `FrameSize`。另提供 `normalizedCenter`、`normalizedFrameHalfExtent`，與依 TIFF 方向 1–8 換算正規化點的 `orientedNormalizedPoint(_:orientation:)`，供 F2 使用。
  - `SonyFocusLocationReader.read(contentsOf:)`／`read(data:)`：唯讀。檔案路徑以 `FileHandle` 依位移 seek 讀小區塊，不整檔讀入。
  - `SonyFocusLocationCache`：以標準化路徑為鍵的記憶體快取（預設 256 筆，最久未用者先淘汰），讀取失敗的結果也快取。不寫入磁碟。
- `Sources/EditorCore/EditorSession.swift`：新增 `@Published focusLocation`。`open()` 時清空並在背景（`.utility`）經快取讀取（預設 `SonyFocusLocationCache.shared`，測試可替換 internal 的 `focusLocationCache`）；結果只在同一張照片仍開啟時發布。`close()` 清空，`cancelPendingWork()` 取消讀取工作，外層工作開始時已取消就不建立背景讀取；之後的取消會轉給背景讀取，尚未開始的讀取直接略過。
- 沒有改 UI、`Localization`、SQLite 索引、sidecar 或 XMP。

## 讀取規則

依調查第 3 節：

1. 檔頭必須是 `II`＋`0x002A` 或 `MM`＋`0x002A`。BigTIFF（`0x002B`）、其他 magic 或其他位元組順序標記回傳 `nil`。
2. IFD0 的 `Make`（`0x010F`，ASCII）前 4 字元必須是 `SONY`（不分大小寫）。其他廠牌的 MakerNote 可能把相同編號用於別的意義，所以不讀。
3. IFD0 → `0x8769`（type 4 或 13，count 1）→ Exif IFD → `0x927C`（type 7）→ MakerNote。MakerNote 長度至少 14 位元組（一筆項目的 IFD；也排除 TIFF 內嵌的 ≤ 4 位元組值），整體必須在檔案內，MakerNote 的 IFD 表也必須在 MakerNote 區塊內。開頭若是 12 位元組 `SONY DSC \0\0\0`，跳過後再讀 IFD。MakerNote 內的值位移相對於 TIFF 檔頭。
4. `0x2027` 必須是 type 3、count 4；`W > 0`、`H > 0`、`0 ≤ x ≤ W`、`0 ≤ y ≤ H`。全零值因 `W = 0` 回傳 `nil`。
5. `0x2037` 不存在時，回傳的位置沒有框（ILCE-6400）。存在時必須是 type 7、count ≥ 4，否則整筆回傳 `nil`。前 4 位元組依小端序讀成寬、高（`undef` 不受 TIFF 位元組順序影響，與本機樣本一致）。寬或高為 0 時視為沒有框。第 5–6 位元組（旗標）不讀。
6. 每個 IFD 項數上限 1,024；單一值長度上限 4,096 位元組；所有位移與長度先檢查在檔案範圍內（含 `UInt32` 溢位）。已讀過的 IFD 位移不再讀（防止 Exif 或 MakerNote 指回 IFD0 等迴圈）。只走 IFD0 → Exif → MakerNote 三層，不跟隨 next-IFD 鏈。
7. 任何失敗都回傳 `nil`，不拋出錯誤，不猜測。
8. `W×H` 與影像像素尺寸不同時，讀取器照樣回傳；比例換算留給 F2（調查第 3 節第 6 點）。

## 測試（TDD）

先寫測試並確認編譯失敗（型別不存在），再實作。

`Tests/RawProcessingCoreTests/SonyFocusLocationReaderTests.swift`（46 項，其中 1 項需私有樣本）以合成的位元組緩衝（`SyntheticSonyTIFF`）建構 TIFF：

| 類別 | 測試 |
| --- | --- |
| 位元組順序與檔頭 | 小端序、大端序；BigTIFF、未知 magic、未知標記、空與截斷資料回傳 `nil`；`SONY DSC` 標頭變體；非 Sony 與缺 `Make` 回傳 `nil` |
| type／count | `0x2027` type 錯、count 為 0／3／5／`0xFFFFFFFF`；`0x2037` type 錯、只有 3 位元組、4,097 位元組（超過上限，4,096 對照可讀）；4 位元組內嵌值；大端序檔中框仍以小端序讀；Exif 指標 type 13 可讀、type 3 拒絕 |
| 越界 | `0x2027`、`0x2037`、Exif IFD、MakerNote 位移越界；MakerNote 長度越界；MakerNote 長度 2／4／13；MakerNote IFD 表超出 MakerNote 區塊（有無 `SONY DSC` 標頭各一，含剛好放得下的對照）；IFD 項數 `0xFFFF`；檔案夠大時項數 1,025 仍被上限拒絕（同緩衝對照可讀） |
| 迴圈 | Exif IFD 指回 IFD0；MakerNote 指回 Exif IFD 或 IFD0 |
| 值 | 全零值；點超出影像；寬或高為 0；點在邊緣上可接受；缺 `0x2027`；缺 `0x2037`（ILCE-6400）；全零框與單邊為 0 的框視為沒有框 |
| 方向 | IFD0 方向 1–8 時都回傳相同的感光元件座標；`orientedNormalizedPoint` 以 (0.2, 0.3) 測 8 個方向（8 個期望值互不相同）、四角對應四角、方向 0 與 9 回傳 `nil`；正規化半框 |
| 檔案與快取 | 從暫存檔以 `FileHandle` 讀取；不存在的檔案回傳 `nil`；快取命中與失敗各只讀一次；命中會刷新順序，容量滿時淘汰最久未用者（LRU，非 FIFO）；2,000 次併發存取結果正確 |
| 私有樣本（選用） | `LUMAHARBOR_RAW_FIXTURE_DIR` 下每個讀到值的 ARW，`W×H` 必須等於 Image I/O 的像素尺寸；未設定時 `SKIPPED` |

`Tests/EditorCoreTests/EditorSessionFocusLocationTests.swift`（5 項；每個編輯器用自己的快取，不寫入共用快取）：

- 開啟合成的 Sony 檔後發布 `focusLocation`，`close()` 清空。
- 換開非 Sony 檔時舊值立即清除且維持 `nil`。
- 注入可控快取：前一張照片的讀取卡住時換開下一張，舊結果晚到不覆蓋。
- 同上，`close()` 後晚到的結果不發布。兩項各用獨立的閘門，`defer` 確保放行，等到舊讀取確實返回後再等 100 ms 讓結果回到主執行緒才斷言。
- 連續 `open()` 兩次再 `close()`：只讀第二個檔案。

Mutation 檢查（暫改後還原）：

- 拿掉 `open()` 中的讀取呼叫：前 2 項 `FAIL`（3 個斷言）。
- 拿掉發布前的「同一張照片」與取消檢查：兩項晚到結果測試 `FAIL`（第二輪拆開前為同一項，2 個斷言）。
- 拿掉外層工作開頭的取消檢查：「只讀第二個檔案」3 次都仍 `PASS`，因為背景讀取內的取消檢查通常也會擋下。這項測試記錄行為，不能單獨證明開頭檢查存在。

穩定性：5 項連續重跑 20 次，0 次失敗。

限制：讀取器只走三層固定路徑，所以迴圈測試在沒有「已讀位移」檢查時也會因找不到標籤而回傳 `nil`。這組測試記錄的是行為，不能單獨證明檢查存在；檢查本身由程式碼審查確認。

## 本機實拍樣本

樣本路徑屬私有資料，不記錄。以 `swiftc -O` 編譯讀取器原始檔（`aa1d538`）加一次性腳本（Git 外暫存資料夾，未提交）掃描。讀取時間為單次掃描、含檔案系統快取影響，只供量級參考：

| 樣本組 | ARW | 讀到值 | 有框 | `W×H` = 像素尺寸 | 單檔讀取時間（中位數／p95／最大） |
| --- | --- | --- | --- | --- | --- |
| 使用者實拍（全部 ILCE-7CM2） | 707 | 706（1 張全零，回傳 `nil`） | 563 | 706／706 | 0.045／0.053／0.347 ms |
| 驗收樣本（ILCE-7CM2 18、ILCE-6400 18） | 36 | 36 | 12（ILCE-6400 全部沒有框） | 36／36 | 0.097／0.217／0.218 ms |

與調查結果一致：全零值只有 1 張，ILCE-6400 沒有 `FocusFrameSize`。`LUMAHARBOR_RAW_FIXTURE_DIR` 指向使用者實拍資料夾時，私有樣本測試 `PASS`。

## Clean-room 自我檢查（D-019）

| 規則 | 結果 |
| --- | --- |
| 只用公開文件中的標籤編號與格式（`0x2027` `int16u[4]`、`0x2037` `undef`） | 符合。另用的 `0x010F`、`0x0112`、`0x8769`、`0x927C` 是 TIFF／Exif 標準標籤 |
| 不反組譯任何軟體 | 符合 |
| 實作期間不讀、不複製 ExifTool 原始碼（`Sony.pm` 等）、對照表與文件說明文字 | 符合。只依本專案調查報告第 2–3 節實作，未開啟 ExifTool 原始碼或文件頁 |
| 不複製數值對照表或機型清單 | 符合。只檢查 `Make` 是否為 `SONY`，沒有機型清單 |
| 不解密加密子表（`0x9050`、`0x94xx`、`0x2010`） | 符合。程式碼不讀這些標籤 |
| 欄位意義以本機樣本驗證 | 符合。見上一節 |
| `FocusFrameSize` 旗標位元組不解讀 | 符合 |

## 驗證結果

| 項目 | 命令 | 結果 |
| --- | --- | --- |
| 讀取器測試（最終） | `swift test --filter SonyFocusLocationReaderTests` | `PASS`：46 項，45 通過、1 跳過（私有樣本）、0 失敗 |
| 私有樣本（`aa1d538`） | `LUMAHARBOR_RAW_FIXTURE_DIR=<私有> swift test --filter SonyFocusLocationReaderTests/testPrivateSonyCorpus` | `PASS` |
| 編輯器測試（最終） | `swift test --filter EditorSessionFocusLocationTests` | `PASS`：5 項；重跑 20 次 0 失敗 |
| 完整測試（第一版） | `swift test` | `PASS`：出碼 0 |
| 完整測試（`aa1d538`） | `swift test` | `PASS`：出碼 0，3,074 項，3,049 通過、25 跳過、0 失敗（新增的跳過為私有樣本測試） |
| 完整測試（`abe99e6`，最終產品程式） | `swift test` | `PASS`：出碼 0，3,076 項，3,051 通過、25 跳過、0 失敗 |
| Mac Release（`aa1d538`、`abe99e6` 各一次） | `Scripts/build-app-bundle.sh release` | `PASS`：出碼 0，0.3.0（build 6），`codesign --verify --deep --strict` `PASS` |
| Mac 隱私 | `Scripts/verify-release-privacy.sh build/LumaHarbor.app` | `PASS`（兩次） |
| iPad Release（`aa1d538`、`abe99e6` 各一次） | `xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Release -destination 'generic/platform=iOS' build`（簽章團隊只在命令列傳入） | `PASS`：`BUILD SUCCEEDED`，0.3.0（build 6），codesign `PASS` |
| iPad 隱私 | `Scripts/verify-release-privacy.sh <LumaHarborPad.app>` | `PASS`（兩次） |
| agy 審查第一輪（`03f1701`） | `agy --model gemini-4-neon-high --mode plan`（只讀差異檔） | No blocker；4 項 SHOULD-FIX、5 項 NIT，處理見下節 |
| agy 審查第二輪（`aa1d538`） | 同上 | No blocker；3 項 SHOULD-FIX、3 項 NIT，處理見下節 |
| UI 目視 | — | 不適用（本項沒有 UI）；F2 疊加顯示與 F3 驗收屬 W2-4 |

合併後依 `AGENTS.md` 從 `main` 重建並安裝 Mac 與 iPad，安裝結果記在 PR 留言與協調工作階段。

## 審查紀錄

agy 第一輪（`03f1701`）：No blocker。

| 項目 | 核對 | 處理（`aa1d538`） |
| --- | --- | --- |
| SF1 MakerNote count 2–4 會把內嵌位元組當位移；IFD 表未限制在 MakerNote 區塊內 | 屬實 | MakerNote 至少 14 位元組；IFD 表須在區塊內；補 3 項測試 |
| SF2 方向測試點 (0.75, 0.25) 讓 4 組方向結果相同 | 屬實 | 改用 (0.2, 0.3)，並斷言 8 個期望值互異 |
| SF3 取消沒有轉給 `Task.detached`；缺少讀取中換照片／關閉的測試 | 屬實 | 以 `withTaskCancellationHandler` 轉發取消，背景讀取開始前檢查取消；`focusLocationCache` 可注入；補競態測試並做 mutation 檢查 |
| SF4 淘汰測試分不出 LRU 與 FIFO；缺併發測試 | 屬實 | 改為先命中再插入的 LRU 測試；補 2,000 次併發測試 |
| NIT1 項數上限測試先被檔案長度擋下 | 屬實 | 補 20,000 位元組緩衝的 1,025 項測試與對照 |
| NIT2 `FileHandle.read(upToCount: 0)` 回傳 `nil` | 採納 | `length == 0` 直接回傳空 `Data` |
| NIT3 雙層 Optional 鍵判斷 | 採納 | 改用 `index(forKey:)` |
| NIT4 Exif 指標 type 13、框長度上限、單邊為 0 的框、既有損壞 ARW | 前三項採納 | 補 3 項測試（值長度上限測試用 10,000 位元組緩衝，確認是上限而非越界擋下）。專案沒有可直接用於此讀取器的損壞 ARW 檔，以合成截斷資料代替 |
| NIT5 報告待填欄位 | 屬實 | 已補 |

agy 第二輪（`aa1d538`）：No blocker；第一輪 SF1、SF2、SF4 與 NIT1–5 確認已修正。

| 項目 | 核對 | 處理 |
| --- | --- | --- |
| SF1 外層工作在開始前已取消時，仍會建立背景讀取，可能讀檔（結果仍會丟棄） | 屬實 | 建立背景讀取前檢查 `self` 與取消。補「連續開啟只讀第二個檔案」測試；mutation 限制見上 |
| SF2 競態測試共用 semaphore、在協作執行緒池等待、只靠固定 sleep | 屬實 | 拆成兩項，各用獨立閘門與 `defer` 放行；開始與結束改以輪詢旗標等待，不在協作執行緒池上等 semaphore；先確認舊讀取已返回再等 100 ms |
| SF3 前兩項測試寫入 `SonyFocusLocationCache.shared` | 屬實 | `makeEditor()` 改用私有快取（仍是真實讀取器） |
| NIT1 SF1 補測數多算 1 項 | 屬實 | 已改為 3 項 |
| NIT2 `limit` 比較改用減法 | 採納 | 已改 |
| NIT3 測試命名 | 採納 | 改為 `testMakerNoteShorterThanMinimumIFDReturnsNil` |
