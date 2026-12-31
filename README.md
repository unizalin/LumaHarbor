<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Resources/Brand/A-display/symbol-dark-transparent.svg">
    <img src="Resources/Brand/A-display/symbol-light-transparent.svg" width="200" alt="">
  </picture>
  <br>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Resources/Brand/A-display/wordmark-dark-transparent.svg">
    <img src="Resources/Brand/A-display/wordmark-light-transparent.svg" width="420" alt="RINASCURA">
  </picture>
</p>

<p align="center">讓影像在暗處重生<br>Bring images to light.</p>

# Rinascura

Rinascura 是一套開放原始碼、原生且非破壞式的 macOS／iPadOS RAW 相片編輯器。專案以 SwiftUI、Core Image、CryptoKit 與 SQLite 獨立實作，屬於參考 AwayPhotoRawEditor 功能方向的二次開發專案。

> **名稱：**這個 App 原本叫 LumaHarbor，2026 年底改名為 Rinascura。它是同一個 App：圖庫、修圖紀錄與設定都沿用，資料夾 `.lumaharbor`、程式識別碼與原始碼裡的內部名稱也維持不變（[D-082](docs/coordination/DECISIONS.md)）。

> **目前狀態：**發布前 Alpha，產品版本 0.3.0（build 6）。Rinascura 的目標是取代日常的 Lightroom Classic 修圖流程。0.3.0 已完成漸變濾鏡與遮罩組合、局部色票與參數擴充、局部雙色漸層與分離色調、選擇性批次同步，以及外接來源的可攜 sidecar，Mac 與實體 iPad 均已安裝。下一個版本 0.3.x 是 AI 天空遮罩，之後是 0.4.0 的 AI 降噪。實體鍵盤、Apple Pencil、VoiceOver、外接 SD 卡來源、Lightroom 對等與灰卡色彩仍待驗證。最新結果見 [`docs/coordination/CURRENT.md`](docs/coordination/CURRENT.md)。測試時請使用相片副本或已有完整備份的圖庫。

## 功能重點

- 直接瀏覽 RAW 資料夾與外接磁碟，不必先匯入，也不修改來源檔案。
- **全方位專業調光**：四通道獨立色調曲線（Composite／Red／Green／Blue）、Presence（紋理／清晰度／去朦朧）、三向色調分割（Color Grading）及相機風格渲染設定檔。
- **白平衡與調整筆刷**：白平衡支援精確數值輸入與滴管取樣；有順序的調整筆刷遮罩支援 paint／erase 與筆畫層級 Undo／Redo。既有局部調整筆刷與新調整筆刷獨立共存，不會自動互相轉換。
- **光學與幾何校正**：鏡頭變形、暗角、色差修正，水平／垂直透視校正與四角透視（Corner Pins）。
- **進階局部調整與離線 AI 遮罩**：線性與放射狀漸層、自由筆刷、亮度／色彩範圍遮罩、Apple Vision 離線前景／背景主體辨識，支援遮罩增加／減去／交集組合、反轉、不透明度調節與去紅眼修復。局部調整含自選色票、清晰度、去朦朧、銳利化、降噪、線性雙色漸層與局部分離色調。
- **選擇性批次同步**：同步、複製與貼上時可選擇要套用的設定群組，Mac 與 iPad 都能一次復原整批同步。
- **Lightroom XMP 預設匯入**：匯入前顯示逐欄互通摘要，標示可完整套用與有限制的欄位。
- **版本快照與專業預覽**：儲存多版本快照（支援單次 Compound Undo 還原與 A/B 比較）、高光／陰影溢出標記、目標色域超出警示，以及 sRGB／Display P3／Adobe RGB 軟體打樣。
- **可攜式 Sidecar v5**：保留中繼資料、curation（評分、旗標與關鍵字）、調光參數與 snapshots，並新增有順序的 adjustment brush masks。可讀取現有測試涵蓋的舊版格式；舊版 App 不保證能完整保存 v5 資料。
- 支援單張及批次匯出，可設定 JPEG／PNG／HEIC／TIFF、品質、位元深度、尺寸、DPI、EXIF、中繼資料、檔名與檔案衝突處理。
- iPad 可同時管理多個來源；來源離線時仍保留索引與已快取縮圖，重新接上後可驗證身分並連回原來源。
- iPad 採自適應工作區，與 Mac 共享完整的專業檢視器目錄（Inspector Catalog），支援搜尋、收藏、釘選與區域重設。
- 介面完整支援英文、繁體中文、簡體中文、日文、韓文、德文、法文與西班牙文。
- 所有編輯在本機進行；發行目標不含分析追蹤、帳號系統、雲端後端或 App 層級網路客戶端。

可開啟的 RAW 格式依 Apple 平台的 `CIRAWFilter` 支援範圍而定。專案以 Sony `.ARW` 作為必要的真實素材驗測格式。

## 系統需求

- macOS 14 以上
- Xcode 26 以上（App 圖示採用 `.icon` 格式）與版本相符的 Command Line Tools
- Xcode Metal Toolchain（`xcodebuild -downloadComponent MetalToolchain`）
- iPad 版需要 iOS／iPadOS 17 以上

## 在 macOS 執行

從專案根目錄執行：

```sh
swift run LumaHarbor
```

若要產生本機 `.app`：

```sh
Scripts/build-app-bundle.sh release
open build/Rinascura.app
```

這個指令會建立 ad-hoc 簽章的開發版本，適合本機測試，不是已受 Apple 信任的公開發行版本。分享前請先閱讀[小規模 Alpha 散布指南](docs/testing/beta/SMALL_GROUP_ALPHA.md)。

若要建立可重複產生的 Mac 發行壓縮檔：

```sh
Scripts/package-mac-release.sh release
```

產物會寫入 `dist/`，包含以產品版本 `MAJOR.MINOR.PATCH` 命名的 ZIP 與 SHA-256 checksum。內部 build 僅供部署與技術核對，不會出現在產品名稱或發行檔名。沒有設定簽章環境變數時，腳本會產生 ad-hoc 版本，只適合自己使用或提供給明確信任來源的小規模測試者。

封裝流程會強制帶入多語系與 RAW Metal kernel 資源，使用中性暫存目錄建置，並檢查 App、ZIP 解壓內容及 checksum 是否含有建置者的私人絕對路徑。任一檢查失敗時不應散布該產物。

若未來要公開下載並讓 macOS 正常辨識開發者，需要安裝 Developer ID Application 憑證與 `notarytool` Keychain profile，再執行：

```sh
LUMAHARBOR_SIGNING_IDENTITY='Developer ID Application: ...' \
LUMAHARBOR_NOTARY_PROFILE='LumaHarbor-notary' \
Scripts/package-mac-release.sh release
```

簽章身分及 notarization 認證資料只保留在本機，不得寫入 Git。

### 安裝別人提供的 Mac 壓縮檔

1. 從同一個發行位置下載 ZIP 與同名 `.sha256` 檔。
2. 開啟前驗證 ZIP：

   ```sh
   shasum -a 256 Rinascura-<version>.zip
   ```

3. 將終端機算出的結果與 `.sha256` 檔內容比對；相同才繼續。
4. 解壓縮 ZIP，將 `Rinascura.app` 移到「應用程式」後開啟。
5. ad-hoc Alpha 版本第一次啟動時，請在 Finder 對 App 按右鍵並選「打開」。若仍被阻擋，確認來源及 checksum 後，到「系統設定 > 隱私權與安全性」選「仍要打開」。

SHA-256 只用來核對檔案是否完整，使用者不需要把它輸入 Rinascura。請勿要求使用者停用整台 Mac 的 Gatekeeper；完成 Developer ID 簽章與 notarization 的版本不需要上述 Alpha 例外操作。

## 在 iPad 執行

1. 使用 Xcode 開啟 `Apps/LumaHarborPad.xcodeproj`。
2. 選擇 `LumaHarborPad` scheme。
3. 模擬器可直接建置；真實 iPad 請在 **Signing & Capabilities** 選擇自己的 Development Team。
4. 將 iPad 連接到 Mac、解鎖並信任這台電腦，再選擇該 iPad 後按 **Run**。

個人的 Development Team 與 provisioning 設定不得提交到公開 Git。完整設定請參考 [iPad Xcode 操作手冊](docs/development/ipad-xcode-runbook.md)，Mac 與 iPad 的快速流程可參考[繁體中文快速入門](docs/testing/beta/QUICK_START_ZH-HANT.md)。

免費 Apple ID 可以將 App 安裝到自己的 iPad，但憑證通常需要定期由 Xcode 重新簽署。若要交給另一個人免費測試，對方需要取得原始碼，並在自己的 Mac／Xcode 使用自己的 Apple ID 簽章安裝；Mac 版 ZIP 不能直接安裝到 iPad。TestFlight 與正式 Ad Hoc 散布需要 Apple Developer Program。

## 使用方式

### macOS

1. 準備相片副本或已有完整備份的資料夾。Alpha 測試請勿使用唯一一份圖庫。
2. 啟動 Rinascura，選擇 **Add Photo Folder…**。
3. 等待索引完成，再從圖庫開啟 RAW 相片。
4. 調整曝光、四通道曲線、色彩分離、鏡頭校正、局部遮罩（含離線 AI 主體分割）或幾何透視，也可隨時切換原圖／編輯後比較模式。
5. 在右側檢視器切換至 **Snapshots** 分頁，隨時記錄不同調光版本的快照，並可進行單鍵還原（支援單筆 Compound Undo 撤銷還原）或與當前編輯狀態進行 A/B 比較；亦可開啟高光裁切（紅）、陰影死黑（藍）、色域警告（黃）與軟體打樣。
6. 使用 **Save Adjustments**（`⌘S`）儲存非破壞式編輯。原始 RAW 絕不會被改寫；來源資料夾將儲存可攜式 `.lumaharbor` sidecar v5。
7. 單張相片使用 **Export JPEG…**，多選相片使用 **Export Selected Photos…**。建議匯出到另一個資料夾，不要與來源 RAW 混放。
8. 圖庫可依評分、旗標、是否已編輯、關鍵字、相機、鏡頭、格式及拍攝日期篩選；需要批次處理時先進入選取模式。

預設集可從目前相片建立，也可匯入或匯出 `.xmp`／`.lhpreset`，並支援預設集備份及還原。

### iPadOS

1. 在圖庫點「來源」→「加入來源」，選擇 APFS、exFAT 或「檔案」提供者中的 RAW 資料夾（原位使用）；或點「開啟 RAW…」把單張檔案複製成 App 副本。目前不支援在「檔案」App 以「打開方式」直接交給 Rinascura。
2. 使用側邊欄切換來源、App 副本或最近編輯，並以搜尋、排序、評分、旗標及關鍵字縮小結果。
3. 點選相片進入編輯器。工具列可切換 Adjust、Geometry、Local、Preset 與 Info；視窗寬度改變時會自動調整為側邊 inspector 或底部面板。
4. Adjust 可輸入精確數值；需要套用到其他相片時，可複製／貼上調整或對多選相片執行批次同步，再使用複合復原撤銷整批操作。
5. Local 提供漸層、筆刷、範圍遮罩與裝置端離線 AI 前景辨識；幾何面板提供水平／垂直與四角透視校正。
6. Info 面板提供直方圖、相片中繼資料以及 **Snapshots 與專業預覽** 面板；頂部比較選單（Compare Menu）可直接選取任一快照進行 A/B 畫布對比，也可切換並排或分割滑動比較。
7. Export 可設定 JPEG／PNG／HEIC／TIFF、品質、位元深度、尺寸、DPI、EXIF 與同名檔案處理，再儲存到「檔案」或「照片」。多張相片可在圖庫點「選取」後，從「批次操作」→「匯出…」選擇資料夾一次輸出；同名檔案會自動加上序號，不會覆蓋。
8. 外接來源離線時保留索引與快取；重新接上後使用重新連接功能，App 會驗證來源身分，避免誤接到同名資料夾。

完整的裝置設定與驗測順序請參考 [iPad Xcode 操作手冊](docs/development/ipad-xcode-runbook.md)，以及[測試者指南](docs/testing/beta/TESTER_GUIDE.md)。

## 分享給其他人

Mac 版可以分享壓縮檔；iPad 版不能直接把 Mac ZIP 拿去安裝。完成驗測後，在專案根目錄執行：

```sh
Scripts/package-mac-release.sh release
```

產物會放在 `dist/`：

- `Rinascura-<version>.zip`
- 同名的 `.zip.sha256`

將 ZIP、checksum、產品版本、內部 build 與對應的測試 commit 一起提供。對方只需要驗證 checksum、解壓縮並開啟 `Rinascura.app`；ad-hoc Alpha 第一次啟動可能要在 Finder 按右鍵選「打開」，或到「系統設定 > 隱私權與安全性」選「仍要打開」。不需要提供或匯出你的 Apple 開發憑證，也不要要求對方關閉 Gatekeeper。

每個 semantic version 只保留一份 ZIP 與同名 checksum；若要重新發布相同版本的產品，請先增加 patch version，再分享新的壓縮檔。不要沿用較舊的 Alpha 壓縮檔。

沒有付費 Apple Developer 帳號仍可分享 ad-hoc Mac 版本，但 macOS 會顯示未辨識開發者警告。要讓公開下載版本一般雙擊即可開啟，才需要 Developer ID 簽章與 Apple notarization。

## 開發者驗證

```sh
swift build
swift test
Scripts/test-parallel.py   # 同一套測試分組同時跑，漏跑或當掉也算失敗
swift run LumaHarborDiagnosticsCLI
swift run LumaHarborDiagnosticsCLI --json
Scripts/verify-release-privacy.sh build/Rinascura.app
Scripts/tests/test-install-scripts.sh   # 用假的 App 與圖庫測試下面兩個指令
```

要操作畫面時，開隔離的測試版，不要直接開 `build/Rinascura.app`。測試版有自己的圖庫，碰不到正式圖庫；沒有隔離好就不會啟動：

```sh
Scripts/run-isolated-mac.sh <測試資料夾>
```

需要真實 RAW、外接磁碟或實體 iPad 的驗收不包含在一般單元測試內。最新證據與尚未執行的人工 gate 記錄於 [`docs/coordination/CURRENT.md`](docs/coordination/CURRENT.md)。

### 產品版本推送後的本機同步

正式產品版本經授權推送到 `origin/main` 後，開發機上的 `/Applications/Rinascura.app` 應以同一個 `main` SHA 重新建置及更新，並核對產品版本、內部 build、簽章與啟動狀態。若已配對的實體 iPad 可透過 USB 或 Wi-Fi 連線，也應安裝同一個 SHA 的 signed Release、核對裝置產品版本與內部 build，並執行啟動 smoke test。

兩台裝置各用一個指令完成。它會先檢查、建置並備份，裝完再比對資料；Rinascura 開著時不會安裝，也不會替你關閉。加上 `--check` 只檢查，不安裝：

```sh
Scripts/install-release.sh mac
Scripts/install-release.sh ipad
```

執行前先設定 `LUMAHARBOR_SKY_MODEL_DIR`（天空模型的資料夾），iPad 另外需要 `DEVELOPMENT_TEAM`。兩個值都只留在本機。備份在 `~/LumaHarbor-backups/`，不會自動刪除。

無法連接或安裝時，必須在 [`docs/coordination/CURRENT.md`](docs/coordination/CURRENT.md) 標記為 `BLOCKED` 或 `NOT RUN`，不能以模擬器或 generic build 取代真機證據。純文件或 coordination-only push 不觸發 App 重建與安裝。簽章身分、Team、provisioning 與裝置識別資訊只能保留在本機。

## 目前限制

- 目前仍是發布前 Alpha，請使用相片副本或已有完整備份的圖庫。
- 預設 Mac App 與 ZIP 使用 ad-hoc 簽章；公開下載版本應改用 Developer ID 簽章與 notarization。
- 目前預先打包的 Mac 版本為 Apple Silicon（`arm64`），需要 macOS 14 以上；從原始碼建置時會依建置主機架構產生。
- iPad 真機需要使用者自己的 Development Team 簽章；外部測試者需使用自己的 Xcode 簽章，或由付費開發者透過 TestFlight／Ad Hoc 散布。
- 日文、韓文、簡體中文、德文、法文與西班牙文含機器輔助翻譯，正式發布前仍需母語使用者複核。
- 實體鍵盤、Apple Pencil、VoiceOver、Stage Manager 與外接 SD 卡來源的 iPad 實機驗收仍待執行。
- iPad 不支援從「檔案」App 以「打開方式」直接交給 Rinascura；請在 App 內使用「加入來源」或「開啟 RAW…」（[D-016](docs/coordination/DECISIONS.md)）。
- Lightroom 色彩對等（Gate 2）尚未通過，Adobe 相容 renderer 預設關閉。

## 路線圖

- 產品方向與版本規劃：[Lightroom 替代路線圖](docs/superpowers/specs/2026-12-07-lightroom-replacement-roadmap.md)（[D-017](docs/coordination/DECISIONS.md)）。
- 下一批任務的排序與功能差距分析：[下一步機會分析](docs/superpowers/plans/2026-12-10-next-opportunities.md)。
- 2026-12-10 的決策批次（版本號、AI 天空、遮罩不透明度、色標）：[D-018](docs/coordination/DECISIONS.md)。

## 資料與隱私

Rinascura 只讀取使用者明確選擇的資料夾。依使用流程不同，App 可能在來源相片旁儲存 `.lumaharbor` sidecar，並在使用者的 Application Support 容器保存索引、bookmark、縮圖、預設集與 App 副本。這些本機資料可能包含檔名與中繼資料，Rinascura 不會再額外加密。

來源 RAW 應保持不變。若發現涉及安全或隱私的問題，請依 [`SECURITY.md`](SECURITY.md) 的方式回報，不要直接公開在 Issue。

## 設計與開發文件

Mac MVP 設計位於 [`docs/superpowers/specs/2026-08-13-mac-first-mvp-design.md`](docs/superpowers/specs/2026-08-13-mac-first-mvp-design.md)。iPad 多來源設計與實作計畫位於 [`docs/superpowers/specs/2026-08-26-ipad-multi-source-photo-library-design.md`](docs/superpowers/specs/2026-08-26-ipad-multi-source-photo-library-design.md)及 [`docs/superpowers/plans/2026-08-26-ipad-multi-source-photo-library.md`](docs/superpowers/plans/2026-08-26-ipad-multi-source-photo-library.md)。專業修圖後續規劃位於 [`docs/superpowers/specs/2026-09-09-professional-editing-roadmap-design.md`](docs/superpowers/specs/2026-09-09-professional-editing-roadmap-design.md)。

貢獻程式碼時必須維持 RAW 不可變性、發行目標不依賴第三方套件、使用者畫面不顯示私人路徑，並明確區分自動化 `PASS`、素材不足的 `SKIPPED` 與硬體尚未驗證的 `NOT RUN`。

## 授權

Rinascura 以 [MIT License](LICENSE) 授權。

## 原始專案標示與二次開發

Rinascura 是參考 [AwayPhotoRawEditor](https://github.com/awaysu/AwayPhotoRawEditor) 功能方向，為 macOS／iPadOS 重新獨立實作的二次開發專案。

- **原始專案：**[AwayPhotoRawEditor](https://github.com/awaysu/AwayPhotoRawEditor)
- **原作者：**[Awaysu](https://github.com/awaysu)
- **原始專案授權：**原始儲存庫標示為 BSD 3-Clause

重新散布 Rinascura 時請保留上述標示。Rinascura 與 AwayPhotoRawEditor 或其作者沒有隸屬或背書關係；本儲存庫不重新散布 AwayPhotoRawEditor 的原始碼、圖稿、圖示或介面素材。Rinascura 自行實作的程式碼仍依 [MIT License](LICENSE) 提供。
