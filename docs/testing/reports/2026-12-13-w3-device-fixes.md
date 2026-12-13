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
