# W3 實機驗收三項修正

分支 `codex/w3-device-fixes`，基準 `a152e093eebebb00e5b762bf31525e5995ab0976`。受驗產品提交為 `0f57c1a9085c5d44d4eedf8b69be4a4b3bf89555`。Mac 與 iPad 實機複驗由 Claude 安排，本輪為 `NOT RUN`。[原實機驗收報告](2026-12-13-w3-1-device-acceptance.md)

## RAW 冷開

Mac 與 iPad 都經 `EditorSession.open` 發出兩個互動品質請求。排程器渲染的是帶入已儲存調整的互動預覽，另一個是直接交給渲染器、調整為 `.neutral` 的原始對照。兩個請求在載入白平衡基準前就已建立。舊的 `DecodedPreviewCache.Key` 納入完整鏡頭校正設定、請求的 RAW 相容性、相機描述檔及整份解析後的配方。只要這些欄位不同，即使兩個請求執行相同的原生 `CIRAWFilter` 解碼，在途共用也無法命中。

回歸測試透過 `EditorSession` 重現這兩個長邊皆為 1,600 像素的請求。編輯預覽帶有 Adobe Process 2012、`Adobe Color` 及手動鏡頭校正，原始對照使用原生設定且關閉鏡頭校正。兩者皆使用相機拍攝時的白平衡，配方也都解析為原生解碼。另一路測試以真正進入解碼器的白平衡差異重現相同次數。舊實機追蹤只記品質和次數，該次 Sony 樣本的個別鍵欄位無法從追蹤還原。

原生系統解碼的快取身分保留檔案狀態、品質、解碼器版本、白平衡與解碼器自動鏡頭校正開關。Adobe 意圖、未套用的描述檔及解碼後才執行的鏡頭校正設定由各自的渲染處理，各自重建配方與診斷。其他解碼器及實際啟用非原生政策的配方維持原有精確鍵。

首幀發布後才啟動靜定預覽的計時，靜定預覽仍以高品質解碼。原始對照先查找既有解碼。若原始對照需要不同的白平衡、自動鏡頭校正，或找不到可重用的解碼，等使用者開啟比較後才解碼該圖。在原始對照準備期間繼續顯示編輯圖。

| 情境 | 首幀發布前開始的解碼 | 完整開圖解碼 |
| --- | ---: | ---: |
| 先前 Mac／iPad 實機，每端五次冷開 | 2–3 | 3 |
| 本輪兩組自動測試，修正前 | 2 | 3 |
| 本輪兩組自動測試，修正後 | 1 | 2 |
| 本輪 Mac／iPad 實機 | `NOT RUN` | `NOT RUN` |

測試以合成解碼器輸出走正式快取、排程器與 Core Image 渲染。互動預覽、原始對照與靜定預覽的像素資料各自與獨立渲染逐位元相同。白平衡不同的案例在開圖完成後仍只有 2 次解碼，使用者開啟比較才開始第 3 次，並以相機拍攝時的白平衡產生原始對照。

## Mac 注音數字快捷鍵

舊版從 `NSEvent.characters` 解析 ASCII 數字，注音事件的字元會讓按鍵解析失敗。格線與編輯器的監聽器改用 `NSEvent.keyCode`，依 Carbon 的數字列與數字鍵盤常數對應 0–9。文字欄位、文字編輯器、持有標記文字的輸入客戶端，以及修飾鍵組合均略過。測試涵蓋兩組各十個鍵、注音字元與數字鍵碼，以及文字焦點、標記文字和修飾鍵排除。

## iPad 比較捏合後續拖

舊版從 SwiftUI 的合併手勢同時取捏合倍率與拖曳位移。模型會套用仍帶有倍率的更新，直到合併事件省略捏合值才清掉基準。重播實機觀測的結束樣本時，模型把 1.66× 套到仍在拖曳的畫面，也隨倍率重算位移。

iPad 比較視圖改用並行的 UIKit 捏合與拖曳辨識器，各自處理結束事件。捏合結束保留最後一次雙指倍率，拖曳在觸點數改變時沿用原有平移量，再累加單指位移增量。回歸測試斷言捏合結束及後續拖曳均維持 2.6×，平移由 (40, 20) 變為 (52, 13)，下一次捏合以 2.6× 為基準。

## 驗證

| 命令 | 出碼 | 結果 |
| --- | ---: | --- |
| `swift test --filter PhotoDigitShortcutTests`，修正前／後 | 1／0 | 修正前 `FAIL`，3 項中 1 項失敗，注音事件回傳 `nil`。修正後 `PASS`，4 項通過。 |
| `swift test --filter PhotoComparisonModelTests`，修正前／後 | 1／0 | 修正前 `FAIL`，7 項中 1 項有 5 個失敗斷言。修正後 `PASS`，7 項通過。 |
| `swift test --filter RawColdOpenTests`，修正前 | 1 | `FAIL`。2 項均重現多餘解碼，共 8 個失敗斷言。 |
| `swift test --filter 'RawColdOpenTests\|CoreImagePreviewRendererTests\|EditorSessionCompareModeTests'`，修正後 | 0 | `PASS`。30 項通過，0 跳過、0 失敗。 |
| `swift test` | 0 | `PASS`。7 套 XCTest 共 3,237 項，3,212 通過、25 跳過、0 失敗。 |
| `LUMAHARBOR_SCRATCH_PATH="$PWD/.build/w3-device-fixes/mac-release" Scripts/build-app-bundle.sh release` | 0 | `PASS`。Mac Release App bundle。 |
| `Scripts/verify-release-privacy.sh build/LumaHarbor.app` | 0 | `PASS`。Mac 產物隱私掃描。 |
| `codesign --verify --deep --strict build/LumaHarbor.app` | 0 | `PASS`。Mac 本機簽章核對。 |
| `xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Release -destination 'generic/platform=iOS' -derivedDataPath "$PWD/.build/w3-device-fixes/ipad-release" -clonedSourcePackagesDirPath "$PWD/.build/w3-device-fixes/ipad-source-packages" -disablePackageRepositoryCache -jobs 4 CODE_SIGNING_ALLOWED=NO build` | 0 | `PASS`。未簽章通用 iOS Release。 |
| `Scripts/verify-release-privacy.sh .build/w3-device-fixes/ipad-release/Build/Products/Release-iphoneos/LumaHarborPad.app` | 0 | `PASS`。iOS 產物隱私掃描。 |
| `git diff --check`、`git diff --check a152e09..HEAD` | 0／0 | `PASS`。工作樹與分支差異。 |
| 三項 Mac／iPad 實機複驗 | — | `NOT RUN`。包含 RAW signpost 次數、注音實際按鍵及抬起一指後續拖。 |

`SKIPPED` 25 項，包含 16 項需私有 RAW、3 項需私有 Lightroom XMP、6 項需明確啟用的效能驗收。原始碼字串斷言無須修改。Release 建置仍出現既有 Swift 警告，包含未修改的 `PhotoDocumentStore.swift`、`AdjustmentNativeTextField.swift` 與 `LocalAdjustmentsPanel.swift`。

起始工作樹乾淨，`HEAD` 與本機 `origin/main` 均為本報告基準。唯讀查詢 `git ls-remote origin refs/heads/main` 因環境無法解析 GitHub 主機而出碼 128。測試及建置日誌保存在 Git 忽略的 `.build/w3-device-fixes/`。

## 審查修正（第 2 輪）

在 `codex/w3-device-fixes` 接續 `c54e133357c3e06d901e05447e6cf53cb229c84c`，分支基準為 `origin/main` 的 `a152e093eebebb00e5b762bf31525e5995ab0976`。接續時只有前次留下的 `EditorSessionOpeningPreviewTests.swift` 尚未追蹤。受驗的程式與測試已提交至 `327909bba27e51b7c97117dfc3bf5ca1981c1a50`，包含 RAW 冷開與比較（`9d1eb88`）、iPad 捏合（`cd0b201`）及 Mac 數字鍵（`327909b`）。

| 審查項目 | 查證與修正 |
| --- | --- |
| BLOCKER 1 | 首幀前建立快照、懸停未改變調整的預設集，或離開預設集，都能讓開圖請求失效。現在若同一輪事件未送出取代請求，編輯器會用最新意圖補送互動預覽。首幀的預設集預覽若失敗，則保留提示並回到已提交的調整。首張互動預覽顯示後才排定高品質預覽。 |
| BLOCKER 2、NIT 3 | UIKit 的累積倍率在觸點數改變後可能跳動。恢復雙指時以該次倍率作為基準，保持畫面縮放，後續位移才改變倍率。結束分支移除無效的倍率賦值。模型重播涵蓋 `2 → 3 → 2`、`2 → 1 → 2` 和從三指開始的 `3 → 2`。 |
| SHOULD-FIX 1 | 審查所述「恢復幀完全沒有 `EditorSession` 通知」與程式不符。當時 `.produced` 仍會賦值給兩個 `@Published` 白平衡欄位，即使值相同也會通知。預覽圖本身確實只通知 `EditorRenderState`。這輪讓原圖仍待解碼時，預覽圖消失或恢復直接通知比較控制，連續替換仍存在的預覽幀不新增此通知。 |
| SHOULD-FIX 2 | 原圖隨選解碼失敗後，退出當次比較並保持 `originalNeedsDecode`，可由「顯示原圖」或比較模式再試。Mac 按鈕在按下時讀取編輯器的顯示狀態，固定狀態跟隨編輯器，失敗後放開滑鼠不會重新開啟原圖。 |
| SHOULD-FIX 3 | 開圖失敗顯示一次錯誤，停止渲染。測試確認失敗只送一次 `.interactive` 請求。 |
| SHOULD-FIX 4 | Mac 保留編輯預覽直到原圖就緒，`Original` 標章隨原圖出現。 |
| SHOULD-FIX 5 | 符合評分或色標快捷鍵的 `event.isARepeat` 直接吞掉，避免提示音與重複寫入。文字輸入、組字和非快捷鍵事件仍可傳遞。 |
| SHOULD-FIX 6 | `SKIPPED`。依本輪使用範圍維持 US／注音的實體數字鍵行為。AZERTY 等需要 Shift 輸入數字的配置仍有已知限制。 |
| NIT 1 | 原圖快取與隨選請求以第一張實際顯示的預覽所用 `targetPixelDimension` 為準。測試模擬首幀前改尺寸和調整，確認查詢使用 2,304 px。 |
| NIT 2 | 已查證。等待原圖時，iPad 畫布顯示單圖，但仍以比較模式的尺寸限制平移。此項未列入本輪指定修正。 |

既有的原始碼斷言均通過。新增三項原始碼斷言，核對 Mac 私有 SwiftUI 視圖的標章條件、比較按鈕接線，以及 UIKit 結束分支略過倍率。其餘新測試以預覽排程、比較模型或合成 AppKit 事件驗證行為。

### 修正前後驗證

| 命令 | 出碼 | 結果 |
| --- | ---: | --- |
| `swift test --filter EditorSessionOpeningPreviewTests`，修正前 | 1 | `FAIL`，6 項均重現問題，共 13 個失敗斷言。 |
| `swift test --filter 'EditorSessionOpeningPreviewTests\|RawColdOpenTests\|EditorViewModelPreviewTests'`，修正後 | 0 | `PASS`，29 項通過，0 跳過、0 失敗。一般冷開的兩組合成測試仍維持首幀前 1 次解碼、比較前合計 2 次解碼及像素一致。 |
| `swift test --filter PhotoComparisonModelTests`，修正前／後 | 1／0 | 修正前 `FAIL`，9 項中 2 項手勢重播失敗，共 6 個失敗斷言。修正後 `PASS`，9 項通過。 |
| `swift test --filter testUIKitPinchHandlerReadsScaleOnlyForLiveSamples`，以 `c54e133` 的 UIKit 接線驗證 | 1 | `FAIL`，1 項失敗，結束分支讀取了無效的倍率。修正後納入下方完整測試。 |
| `swift test --filter 'testDeferredOriginalControls\|testTransientOriginalFailure\|testOriginalCanvasBadge\|testCompareButtonUsesEditorState'`，修正前 | 1 | `FAIL`，4 項均失敗，共 11 個失敗斷言。 |
| `swift test --filter 'EditorRenderStateIsolationTests\|EditorSessionOpeningPreviewTests\|EditorSessionCompareModeTests\|EditorWorkflowUXContractTests'`，修正後 | 0 | `PASS`，59 項通過，0 跳過、0 失敗。 |
| `swift test --filter PhotoDigitShortcutTests`，修正前／後 | 1／0 | 修正前 `FAIL`，6 項中 1 項失敗，評分與色標各被呼叫兩次。修正後 `PASS`，6 項通過。 |
| `swift test`，最終完整重跑 | 0 | `PASS`。7 套 XCTest 共 3,252 項，3,227 通過、25 跳過、0 失敗，包含 UIKit 結束分支測試。 |
| `LUMAHARBOR_SCRATCH_PATH="$PWD/.build/w3-device-fixes/mac-release" Scripts/build-app-bundle.sh release` | 0 | `PASS`。Mac Release App bundle。 |
| `Scripts/verify-release-privacy.sh build/LumaHarbor.app`、`codesign --verify --deep --strict build/LumaHarbor.app` | 0／0 | `PASS`。Mac 產物隱私與本機簽章。 |
| `xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Release -destination 'generic/platform=iOS' -derivedDataPath "$PWD/.build/w3-device-fixes/ipad-release" -clonedSourcePackagesDirPath "$PWD/.build/w3-device-fixes/ipad-source-packages" -disablePackageRepositoryCache -jobs 4 CODE_SIGNING_ALLOWED=NO build` | 0 | `PASS`。未簽章通用 iPad Release，涵蓋 UIKit 接線編譯。 |
| `Scripts/verify-release-privacy.sh .build/w3-device-fixes/ipad-release/Build/Products/Release-iphoneos/LumaHarborPad.app` | 0 | `PASS`。iPad 產物隱私。 |
| `git diff --check`、`git diff --check a152e09` | 0／0 | `PASS`。工作樹差異與分支基準至工作樹的差異。新增文字的私人絕對路徑掃描 0 命中。 |
| Mac／iPad 實機複驗 | — | `NOT RUN`。未操作實體裝置，未驗實拍 RAW 冷開、實際捏合、Mac 原圖介面或快捷鍵。 |

25 項 `SKIPPED` 包含 16 項私有 RAW、3 項私有 Lightroom XMP 與 6 項選擇性效能驗收。Mac Release 仍有未修改的調整控制項產生的 Swift 並行警告。本輪日誌保存在 Git 忽略的 `.build/w3-round2-evidence/`。

初次執行 `git add` 時，沙箱拒絕建立索引鎖，出碼 128。上層的 `progress.md` 當時也無法寫入。兩處寫入均已恢復，本輪修正依路徑分批提交，交接已寫入指定的 `progress.md`。`docs/coordination/CURRENT.md` 與分支基準相同。

## 審查修正（第 3 輪）

分支 `codex/w3-device-fixes` 從 `f705f4b14b844caa526080f4df841b86509f1455` 接續，基準為 `origin/main` 的 `a152e093eebebb00e5b762bf31525e5995ab0976`。受驗提交為 `0848454e17bace6105c54f68087fd45566033187`，包含 RAW 首幀恢復（`c1c4322`）與 Mac 數字鍵重複事件（`0848454`）。

- **BLOCKER 1**。首幀顯示前，每個預覽請求都有自己的識別碼。最新請求若在提交前或回傳時無法通過有效性檢查，編輯器會依當前狀態重送互動預覽。已有更新的請求時，由它接手產生首幀。第一個有效幀顯示後即結束恢復流程。當前狀態的正式解碼失敗仍只顯示一次錯誤。
- **SHOULD-FIX 1**。Mac 只在有挑片目標、且未開啟雙照比較時攔截數字鍵重複事件。啟用時只在首次按下執行評分或色標動作。停用後連續按鍵事件照常傳遞。

開圖測試涵蓋同值或無白平衡基準的 `setAdjustment`、`resetAdjustment`、`resetAll`、`updateAdjustments`、無項目可復原的 `undo`，以及在提交前或渲染期間直接增加 `editRevision`。另驗證手勢失效、提交前取消預設預覽、過期的失敗回傳及較新的請求接手。快捷鍵測試用合成 AppKit 事件驗證數字列與數字鍵盤，包含按住期間停用快捷鍵。既有的原始碼文字斷言無需調整。

### 修正前後驗證

| 命令 | 出碼 | 結果 |
| --- | ---: | --- |
| `swift test --filter EditorSessionOpeningPreviewTests`，修正前 | 1 | `FAIL`。18 項中 8 項通過、0 項跳過、10 項失敗，共 30 個失敗斷言。 |
| `swift test --filter 'EditorSessionOpeningPreviewTests\|RawColdOpenTests\|EditorViewModelPreviewTests'`，修正後 | 0 | `PASS`。41 項通過、0 項跳過、0 項失敗，包含 2 項合成 RAW 冷開測試。 |
| `swift test --filter PhotoDigitShortcutTests`，修正前／後 | 1／0 | 修正前 `FAIL`，7 項中 6 項通過、0 項跳過、1 項失敗，共 4 個失敗斷言。修正後 `PASS`，7 項通過、0 項跳過、0 項失敗。 |
| `swift test` | 0 | `PASS`。7 套 XCTest 共 3,264 項，3,239 項通過、25 項跳過、0 項失敗。 |
| `LUMAHARBOR_SCRATCH_PATH="$PWD/.build/w3-device-fixes/mac-release" Scripts/build-app-bundle.sh release` | 0 | `PASS`。Mac Release App bundle。 |
| `Scripts/verify-release-privacy.sh build/LumaHarbor.app`、`codesign --verify --deep --strict build/LumaHarbor.app` | 0／0 | `PASS`。Mac 發行產物隱私與本機簽章。 |
| `xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Release -destination 'generic/platform=iOS' -derivedDataPath "$PWD/.build/w3-device-fixes/ipad-release" -clonedSourcePackagesDirPath "$PWD/.build/w3-device-fixes/ipad-source-packages" -disablePackageRepositoryCache -jobs 4 CODE_SIGNING_ALLOWED=NO build` | 0 | `PASS`。未簽章通用 iPad Release。 |
| `Scripts/verify-release-privacy.sh .build/w3-device-fixes/ipad-release/Build/Products/Release-iphoneos/LumaHarborPad.app` | 0 | `PASS`。iPad 發行產物隱私。 |
| `git diff --check`、`git diff --check a152e09..HEAD`、`git diff --exit-code f705f4b -- docs/coordination/CURRENT.md` | 0／0／0 | `PASS`。工作樹、分支差異與協作狀態檔比對。 |
| Mac／iPad 實機複驗 | — | `NOT RUN`。本輪使用合成渲染與鍵盤事件測試，未部署到裝置驗證實拍 RAW 冷開、Mac 實際按鍵或 iPad 觸控。 |

25 項 `SKIPPED` 為 16 項私有 RAW、3 項私有 Lightroom XMP 與 6 項選擇性效能驗收。Mac Release 仍有既有的 Swift 並行警告，來源為 `AdjustmentNativeTextField.swift` 與 `LocalAdjustmentsPanel.swift`。驗證日誌位於 Git 忽略的 `.build/w3-round3-evidence/`。
