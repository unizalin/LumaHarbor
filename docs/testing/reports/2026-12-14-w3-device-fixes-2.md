# W3 裝置複驗修正（第 4 輪）

分支為 `codex/w3-device-fixes-2`，派工基底為 PR #96 合併後的 `a54299be9bc36e6c83d6614abdebf925b2f1b83d`。本輪自動驗證使用產品提交 `5256c3c35a81c5f0c5dc96f7966fc3f03f5eab2c`。工作期間本機 `origin/main` 更新至 `79cafd0`，與派工基底的差異只有協作文件。以下驗證均以派工分支執行。

Mac 與實體 iPad 複驗均為 `NOT RUN`，由 Claude 安排。實機依據為 [PR #97 複驗](https://github.com/unizalin/LumaHarbor/blob/codex/w3-device-recheck/docs/testing/reports/2026-12-13-w3-device-recheck.md)、[PR #96 修正](2026-12-13-w3-device-fixes.md)與[首次 W3-1 驗收](2026-12-13-w3-1-device-acceptance.md)。

## 1. Mac 編輯器數字鍵選取範圍

- `Edit Selected` 會在開圖後保留多選 ID。數字鍵原本使用 `curationTargets`，該屬性在編輯器先回傳目前照片，因此評分和色標都只寫一張。這個分支在 PR #96 之前已存在於原始碼。
- 格線與編輯器的數字鍵現在共用 `LibraryViewModel.applyPhotoDigitShortcut`。多選時使用查詢保留的選取，單張時以目前照片為目標。選單與檢查器保有各自的逐張操作語意。實體鍵碼、文字輸入焦點、組字與 autorepeat 判斷沿用現有的事件路由。
- `PhotoDigitShortcutTests` 透過格線多選或單張開圖，對 `0–9` 各送出一次按下和 14 次 autorepeat。測試使用臨時 SQLite 觸發器核對每張照片的實際寫入，再讀回各張星等及色標。獨立事件測試亦驗證重複鍵會被消耗、動作只收到一次。

### Mac 實機步驟（NOT RUN）

1. 使用隔離圖庫的三張可寫 RAW 複本，先設為 5 星及藍標。切到注音輸入來源，在格線選取三張。逐鍵按數字列 `0–5` 和 `6–9`，每次以 SQLite 唯讀查詢確認三張都符合預期。色標順序為紅、黃、綠、藍。
2. 保留三張選取，點「編輯已選取項目」。把焦點放在畫布，依相同步驟逐鍵核對三張。切回格線清除多選，單開一張，再核對其餘兩張維持當時的值。抽查 ABC 輸入來源與數字鍵盤。
3. 在編輯器多選情境，分別從 0 星和藍標開始，送出一次 `4` 或 `8` 按下、14 次 autorepeat 和一次放開。以隔離資料庫的更新觸發器核對各有三筆寫入，且每張各一次。格線也重做一次。
4. 在搜尋、關鍵字、色溫（K）、匯出最大寬、最大高及 DPI 取得焦點後輸入 `0123456789`。以 AX 核對數字或注音組字照常進入欄位，SQLite 評分與色標維持輸入前的值。

## 2. iPad 雙照比較觸點切換

- 前輪已使用 UIKit pinch 和 pan。兩個辨識器分開回報生命週期及累計值。手指改變時，終止前的 pinch 更新可能仍回報兩個觸點，重啟也可能直接帶上非 1 的倍率。只看回呼當下的觸點數，會把手指加入或離開造成的基準變動當成實際捏合。pan 重啟亦可能把第一筆累計位移算成拖曳。
- iPad 改由兩側畫布共同追蹤同一組 UIKit 觸點。加入、離開、取消或替換觸點時，從畫面目前倍率、兩指距離及目前中心重新取基準。僅在同一對觸點移動時按距離比例縮放。拖曳使用同一組觸點前後的中心差，純縮放維持操作側的平移點數，仍受影像邊界限制。兩側共用同一 viewport。
- 修正前模型重播前輪可能收到的累計值、結束和重啟事件。三種序列分別重現 245% 變 242%、回到兩指時降到 100%，以及三指起手後躍升至 366%。這些是合成事件，PR #97 提供的是畫面倍率，未記錄 UIKit 回呼。修正後重播實際觸點加入、移動、退出及重新開始的座標，逐筆核對倍率和位移，並驗證相同觸點數換指仍會重設基準。舊的 `testUIKitPinchHandlerReadsScaleOnlyForLiveSamples` 讀原始碼檢查終止分支，已由觸點退出後畫面保持最後實際更新的行為測試取代。iPad 系統事件分派及畫面同步仍待實機確認。[Apple 的 UIKit 觸點事件文件](https://developer.apple.com/documentation/uikit/handling-touches-in-your-view)

### iPad 實機步驟（NOT RUN）

1. 在格線選一橫一豎兩張 RAW，進入「比較照片」。記錄「重設縮放」的 AX 值與兩側可辨認的畫面定位點。以兩指放大至約 245% 並停住。抬一指後單指拖曳約 20 pt，立即、停住及放手後都讀 AX 值。倍率須等於抬指前讀值，兩側的內容與對焦框依拖曳同步位移。
2. 重設。雙指放大至約 245% 後停住，保持原兩指位置，加入第三指並讀值，再抬第三指並讀值。三個停住的讀值須相同。最後以原兩指做已知距離比例的張開，再一起放手。放手前後倍率須相同。從另一側畫布重做一次，另測第三指落在另一側畫布。
3. 設倍率至約 286%，三指同時按下，保持位置並讀值。抬除一指後先停住，讀值須維持 286%。移動剩下兩指後再讀值，核對只按該階段的距離比例變化並遵循 500% 上限。放手後須等於最後一次實際捏合的倍率。
4. 各步核對手指加入與離開當下，兩側畫面沒有平移跳動。另以單指拖曳和正常雙指捏合抽查兩側同步，以及各側的星等、色標、對焦點操作。

## 3. iPad 原地編輯色標與 XMP

- 已確認的缺檔原本就由 `PhotoLabelSidecar` 回傳無色標。裝置回報的提示代表讀取路徑實際拋出錯誤。工具列只有讀取成功才會解鎖，單張 RAW 的安全範圍也無法保證相鄰 XMP 可讀寫。原報告沒有底層錯誤碼，仍待實機確認哪些 Files 提供者拒絕相鄰檔案。
- 原地文件以 `NSFileCoordinator` 存取相鄰的 `.xmp`／`.XMP`。在可寫來源建立或更新 `xmp:Label`，寫入協調期間重新讀取內容，以既有 XMP codec 保留其餘欄位。Apple 的 `NSFilePresenter.primaryPresentedItemURL` 在 iOS SDK 標為不可用。iPad 可沿用「加入來源」的資料夾選擇器授權，再存取該資料夾內的檔案。[Apple 的 iOS 資料夾授權文件](https://developer.apple.com/documentation/uikit/providing-access-to-directories)
- 缺檔或無法讀取時，選單完成載入後仍可操作。單張原地文件的 XMP 寫入失敗時，索引 v8 以 RAW 路徑及指紋留存此次選擇，包括清除。使用者可以關閉一次非模態提示，或繼續操作。由 Files 再選同一張可讀回本機色標。之後一次成功寫入 XMP 會移除本機覆寫。損壞或讀不到的 XMP 原樣保留。
- 暫存 DNG 測試涵蓋缺檔、建立含 `xmp:Label` 的 XMP、損壞封包無錯誤開啟、封包位元組保留、同檔重開與清除、目錄禁止建立檔案時的索引回退、恢復寫權後成功存檔與撤銷覆寫。iPad 工具列另有接線測試，確認讀取完成後解鎖，且讀取路徑沒有模態提示。它以原始碼驗證接線，實際選單可用性待真機測試。

### iPad 實機步驟（NOT RUN）

1. 在 Files 準備一張旁邊沒有 XMP 的 DNG 複本。從 App 的「開啟 RAW…」選該單檔，再點「原地編輯」。開圖後應可打開「色標」並讀到「無色標」。設定綠色，選單應立即顯示綠。
2. 在已透過「加入來源」授權、且已確認允許寫入的資料夾重做單檔流程。回到 Files 檢查同名 XMP 已建立且 `xmp:Label` 為 `Green`。對旁邊已有包含 `xmp:Rating`、`dc:subject`、開發參數與未知欄位的 XMP 另做一次，改成藍色後只核對色標屬性改為 `Blue`，其餘欄位與 RAW 雜湊維持一致。
3. 用未授權父資料夾、且確實拒絕相鄰檔案寫入的 Files 提供者重做單檔流程。若該提供者允許寫入，換用可讀 RAW 的唯讀來源。選色後畫面應出現一則「色標已儲存在 LumaHarbor。無法寫入 XMP 檔案。」提示。保留提示並改色或清除，驗證色標仍可操作且提示沒有疊加。關閉編輯器、重新選取同一 DNG，確認本機值保留且來源未新增 XMP。另用損壞 XMP 重做，核對原封包位元組。
4. 抽查一張 App 複本與一張已索引的外接圖庫照片，確認仍可讀寫各自的色標。

## 4. Mac 純色標縮圖提示

- 縮圖整個格項的檔名 help 覆蓋了色點的 help。檔名或狀態說明現在掛在縮圖影像本身，色點直接使用 `Color Label: %@` 的八語格式，AX 名稱仍是顏色名稱。星等和旗標共用另一個提示。
- 回歸測試建立 0 星、無旗標、綠色標的格項，讀取該格項實際建立的色標提示，並核對八語格式。自動測試的離屏 SwiftUI 宿主沒有公開色點 AX 節點，外部 AX 客戶端及視覺 tooltip 必須在正式 App 上驗證。[Apple 的 SwiftUI help 文件](https://developer.apple.com/documentation/SwiftUI/View/help%28_%3A%29-6oiyb)

### Mac 實機步驟（NOT RUN）

1. 使用繁體中文，將一張隔離圖庫照片設為 0 星、無旗標、綠色標並回到格線。
2. 用 Accessibility Inspector 指到色點，讀取該元素的 AX 名稱和 `AXHelp`。預期分別為「綠」與「色標：綠」。將滑鼠停在色點確認浮動提示，再移到縮圖影像確認檔名提示。另替照片加 3 星或旗標，確認這些標記旁的綠點仍回傳色標提示。

## 其他實機複驗（NOT RUN）

- **RAW 冷開及原圖。** 兩端各五次結束程序後重開同一張 QA RAW，從格線進編輯器。以 Instruments Logging 對齊第一個 `displayed` 及後續高品質幀。預期首幀前開始一次 `RAW Decode`、整次開圖兩次。其後五次暖開應為零次。開圖後改曝光，Mac 用「顯示原圖」、iPad 用「按住查看原圖」，再開原圖與編輯圖並排。核對原圖曝光和構圖與原始參考一致，原圖顯示不另開始 RAW 解碼。
- **iPad 快速切換。** PR #97 的次數已通過。兩次超過 1 秒都落在測試工具跨組捲動和重定位的間隔。本輪將該結果記為測試工具限制。重跑時先在橫向全螢幕把片列定位好，量測前記下各張可見縮圖的可點座標。用同一批觸控排程逐次點擊，讓相鄰點擊間隔不超過 1 秒，量測期間保持片列位置且使用預先記下的座標。若單屏不足以容納 10 次不同照片的切換，連續速度測試可循環點擊已可見的不同照片。另分批驗證不同 RAW 的張數，並把每批開始前的捲動列為準備時間。記錄實際點擊間隔、峰值記憶體、最後一筆解碼結束及其後五秒有無殘留。

## 命令與驗證結果

| 命令 | 出碼 | 結果 |
| --- | --- | --- |
| `swift test --filter PhotoDigitShortcutTests` | 1 | 修正前 `FAIL`。多選時只有目前照片寫入。最初的測試也在 0 星讀到初始化前的畫面快取，驗證版改為先寫起始星等，再載入格線。 |
| `swift test --filter 'PhotoDigitShortcutTests\|testLibraryViewModelCurationMutationsGoThroughLibraryServiceNotIndexStoreDirectly'` | 0 | `PASS`。10 項通過，0 跳過，0 失敗。 |
| `swift test --filter PhotoComparisonModelTests` | 1／0 | 修正前 13 項，其中 3 個複驗序列失敗，共 10 個失敗斷言。修正後 `PASS`，11 項通過，0 跳過，0 失敗。 |
| `swift test --filter 'testUnindexedInPlaceEditorWritesBesideItsWorkingRAW\|testUnreadableInPlaceLabelRemainsEditableWithoutOverwritingXMP'` | 1 | 修正前 2 項測試，缺檔與建立 XMP 通過，損壞 XMP 的讀取拋錯，1 項失敗。 |
| `swift test --filter 'PhotoDocumentStoreListingTests\|PhotoIndexMigrationTests\|testDocumentColorLabelReadFinishesLoadingEvenWhenXMPIsUnavailable'` | 0 | `PASS`。服務和索引遷移 26 項，加上 iPad 工具列接線 1 項，合計 27 項通過。 |
| `swift test --filter PhotoGridCellAccessibilityTests` | 1／0 | 修正前兩項測試失敗，色點僅回傳顏色名稱且缺少八語提示格式。修正後 `PASS`，2 項通過。 |
| `swift test` | 0 | `PASS`。7 套共 3,273 項，3,248 項通過、25 項 `SKIPPED`、0 項失敗。 |
| `LUMAHARBOR_SCRATCH_PATH="$PWD/.build/w3-round4-mac-release" Scripts/build-app-bundle.sh release` | 0 | `PASS`。Mac Release App bundle。 |
| `Scripts/verify-release-privacy.sh build/LumaHarbor.app`、`codesign --verify --deep --strict build/LumaHarbor.app` | 0／0 | `PASS`。Mac Release 隱私掃描及本機 ad hoc 驗簽。 |
| `xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Release -destination 'generic/platform=iOS' -derivedDataPath "$PWD/.build/w3-round4-ipad" -clonedSourcePackagesDirPath "$PWD/.build/w3-round4-packages" -disablePackageRepositoryCache -jobs 4 CODE_SIGNING_ALLOWED=NO build` | 65／0 | 第一次建置在觸點字典缺少顯式型別時出碼 65。補型別後出碼 0，最終產品提交重跑亦出碼 0。未簽章通用 iPad Release `PASS`。 |
| `Scripts/verify-release-privacy.sh .build/w3-round4-ipad/Build/Products/Release-iphoneos/LumaHarborPad.app` | 0 | `PASS`。iPad Release 隱私掃描。 |
| `git diff --check`、`git diff --cached --check`、`git diff --check a54299b..HEAD`、`git diff --exit-code a54299b -- docs/coordination/CURRENT.md` | 0／0／0／0 | `PASS`。工作樹、暫存、提交差異以及協作狀態比對。 |
| `git diff --no-color --unified=0 a54299b --` 新增行的私密路徑與憑證樣式掃描 | 0 | `PASS`。 |
| 安裝、啟動及實機複驗 | — | `NOT RUN`。包含實體 iPad 的觸點連續性與 Files 提供者授權，以及 Mac 正式 App 的 AXHelp、滑鼠停留及按鍵複驗。 |

25 項 `SKIPPED` 為 16 項私有 RAW、3 項私有 Lightroom XMP 與 6 項選擇性效能測試。Release 仍有既有 Swift 並行警告。XMP 索引遷移測試的最新 schema 預期值由 v7 改為 v8，原有 v6→v7 色標索引覆蓋保留。驗證日誌位於 Git 忽略的 `.build/w3-round4-evidence/`。

| 產品提交 | 改動 |
| --- | --- |
| `502deae` | Mac 數字鍵的多選範圍及逐張寫入測試。 |
| `b7c2ebc` | iPad 比較以 UIKit 觸點更新共用 viewport，重播三組實機情境。 |
| `1d737e0` | iPad 原地色標、協調式 XMP 存取、暫存索引及非模態提示。 |
| `5256c3c` | Mac 色點提示、八語格式及格項測試。 |

## 審查修正

Round 4b 從獨立審查的 `9206801feb52689d3a6aeb303acb24a124773b26` 繼續，受驗產品提交為 `890119d5c110ad893013afad222258fa6ee4dfde`。分支為 `codex/w3-device-fixes-2`，基底為 `a54299be9bc36e6c83d6614abdebf925b2f1b83d`。派工基底到本機 `origin/main` 的差異只涉及協作文件。

| 審查項目 | 判定與修正 | 驗證 |
| --- | --- | --- |
| 1. 圖庫 actor 同步等待檔案協調 | 成立。未綁定索引的原地文件將協調讀寫與存檔前的 RAW 指紋檢查移至專用序列 `DispatchQueue`，由 continuation 回傳。圖庫 actor 依序完成 XMP 與索引覆寫的整個操作，同一 RAW 以不同文件 ID 重開也沿用此順序。XMP 讀不到仍回傳無色標，寫入失敗仍回退索引，RAW 指紋不符及索引失敗仍向呼叫端回報。 | `testSlowInPlaceLabelReadDoesNotBlockTheLibraryActor` 模擬提供者阻塞，要求 `knownLibraries()` 能在讀取解除之前回傳。修正前等待逾時，修正後通過。 |
| 2. XMP 在必須讀取舊內容時使用取代協調 | 成立。改用 `.forMerging` 並讀取協調器交付的新版本。探測到的封包若在寫入協調中讀不到就回退索引。建立封包只使用拒絕取代既有目的檔的移動方式。已確認存在的項目若在開檔或讀取時失敗，該錯誤會中止寫入。[Apple 的 iCloud 文件合併](https://developer.apple.com/documentation/UIKit/synchronizing-documents-in-the-icloud-environment) · [Apple 的檔案移動行為](https://developer.apple.com/documentation/Foundation/FileManager/moveItem%28at%3Ato%3A%29) | `testCoordinatedLabelWriteMergesTheCurrentRatingKeywordsAndDevelopSettings` 模擬供應者在取得合併協調時提供新版 `.XMP`，驗證 4 星、關鍵字與曝光設定隨新色標保留。另以 `testInPlaceLabelFallsBackIfKnownPacketCannotBeReadUnderTheWriteClaim` 模擬寫入協調期間讀不到原封包，確認原位元組與索引回退。兩項修正前失敗，修正後通過。原有缺檔、損壞、唯讀目錄和恢復寫入測試亦通過。 |
| 3. 橫圖重設直圖的垂直平移 | 成立。該側影像在某軸無法平移時，保留該軸共用的正規化位移。 | `testLandscapeDragKeepsVerticalPanInPortraitPane` 使用 580×387 橫圖、467×700 直圖與 580×700 雙窗格，放大至 1.5× 後由直圖垂直平移 120 pt，再由橫圖水平拖曳。修正前直圖回到 0 pt，修正後維持 120 pt。 |
| 4. 跨畫布抬指後沿用失效錨點 | 成立。錨點失效、畫布拆除或原畫布已無觸點時，改由仍持有觸點的畫布提供平移幾何。觸點加入或退出仍會重設中心與捏合基準。 | `testComparisonUsesAnActiveCanvasAndDisablesInteractiveDismissal` 檢查 iPad 專用接線，修正前未通過，修正後通過。UIKit 在真機分派跨畫布觸點為 `NOT RUN`。 |
| 5. 捏合達倍率上、下限後反向無反應 | 成立。倍率超出範圍時，以該次觸點距離和實際套用的倍率重設基準。 | `testPinchReversesImmediatelyAfterClampingToFit` 和 `testPinchReversesImmediatelyAfterClampingToMaximum` 修正前分別卡在 1× 和 5×，修正後反向首筆即到約 1.47× 和 4.5×。 |
| 6. 上層手勢可能取消比較拖曳 | 核對兩個所列來源。iPad 唯一的比較入口是格線的 `.fullScreenCover`。比較畫面本身是 `VStack` 與雙窗格，沒有在導覽堆疊中推入比較頁。保留全螢幕入口並加上 `.interactiveDismissDisabled()`，由「完成」或取消快捷鍵關閉。[Apple 的呈現修飾符](https://developer.apple.com/documentation/swiftui/view-presentation) · [Apple 的互動關閉說明](https://developer.apple.com/documentation/swiftui/view/interactivedismissdisabled%28_%3A%29) | 同一接線測試確認比較畫面由全螢幕入口呈現，並停用互動關閉。以靠近左緣及向下的拖曳確認系統不會取消觸點為 `NOT RUN`。 |
| 7. Mac 多選數字鍵的篩選與導覽範圍 | 篩選造成 `photos` 清空的情境不適用目前查詢路徑。`reloadPhotos()` 讀取全圖庫的編輯器清單，篩選只作用於 `visiblePhotos`。數字鍵沿用完整清單解析多選。若完整清單無目前項目，使用已開啟且 ID 相符的編輯器資產。若目前照片在多選之外，評分與色標都只套用目前照片。一般導覽在 `LibraryQueryEngine.setOpenedPhoto` 已把選取縮為目前照片，修正另外涵蓋編輯器仍保留其他選取的情境。 | `testEditorDigitsStillReachSelectedPhotosThatFallOutOfTheRatingFilter` 修正前後均通過，三張照片按 0 離開格線，按 5 後全數返回。`testEditorDigitsApplyOnlyToCurrentPhotoOutsideThePreviousSelection` 先導航到選取外的照片，再重建不包含目前照片的多選。修正前改到先前所選的兩張，修正後只改目前照片。 |
| 8. 原地色標索引的符號連結別名 | 成立。先解析符號連結再標準化 URL，讀取、更新與移除都以相同路徑和 RAW 指紋組成索引鍵。基底 schema v7 沒有該表，v8 為本分支新增。 | `testInPlaceLabelUsesOneRowForSymlinkedAndCanonicalPaths` 以兩個路徑寫入及清除，核對單一列與交叉移除。修正前形成兩列，修正後通過。另在 Mac 確認 `/var` 與 `/private/var` 解析為同一路徑。 |
| N1. 數字鍵寫入測試只等一張 | 成立。每一鍵都等所有目標列在模型中更新，再核對 SQLite 觸發器和儲存值。 | `testEditorDigitShortcutsWriteAllThreeSelectedPhotosOncePerPress` 及單張版本通過。原測試在本機未重現時序失敗。 |
| N2. 縮圖下方檔名與狀態缺少提示 | 成立。兩個截斷文字各有完整路徑或狀態的 `.help`，色點沿用自己的提示。 | 檔名、狀態和縮圖的接線測試，以及色點提示與八語測試通過。正式 App 的滑鼠停留與 AXHelp 為 `NOT RUN`。 |
| N3. iPad 通知按鈕寬度不足 | 成立。把 `44×44 pt` 的最小尺寸與矩形觸控範圍套在 OK 按鈕標籤。 | `testColorLabelNoticeSizesTheButtonLabelForTouch` 修正前失敗，修正後通過。實機觸控範圍為 `NOT RUN`。 |
| N4. 相同 viewport 重複發布 | 成立。計算下一個 viewport，值有變動才賦值。重設已是 1× 的畫面也不發布。 | `testAnUnchangedViewportDoesNotPublish` 修正前收到重複發布，修正後只收到實際放大的一次。 |
| N5. 四個舊本地化鍵 | 成立。搜尋全庫後，使用端只剩舊翻譯閘門與字串表。刪除八語中的四個舊鍵，改測現行通知、色標提示及星等旗標提示，另逐語驗證舊鍵已移除。 | `testCullingStringsArePresentInAllEightLanguages` 和 `testRetiredCullingStringsAreAbsentFromAllEightLanguages` 通過。舊鍵移除測試在刪除字串前失敗。 |

新增的 iPad 呈現、觸點、通知及 Mac 文字提示接線測試讀取原始碼。觸點數學、資料庫與按鍵範圍另外由行為測試覆蓋。原有接線測試保留。八語測試從四個已退役的鍵改驗現行鍵，並保留原有其他挑片字串檢查。

### Round 4b 驗證結果

| 命令 | 出碼 | 結果 |
| --- | --- | --- |
| `swift test --filter PhotoComparisonModelTests` | 1／0 | 修正前 15 項中 4 項 `FAIL`，共 5 個失敗斷言。修正後 15 項 `PASS`。 |
| `swift test --filter testComparisonUsesAnActiveCanvasAndDisablesInteractiveDismissal` | 1／0 | 修正前 1 項 `FAIL`。修正後 1 項 `PASS`。 |
| `swift test --filter 'testSlowInPlaceLabelRead\|testCoordinatedLabelWrite\|testInPlaceLabelFallsBackIfKnownPacket'` | 1 | 修正前 3 項 `FAIL`，涉及 actor 等待逾時、未合併新封包及未使用索引回退。加入模擬協調器的接線後，以原有同步與取代行為重現。 |
| `swift test --filter 'PhotoDocumentStoreListingTests\|PhotoLibraryServiceCurationTests'` | 0 | 32 項 `PASS`。 |
| `swift test --filter 'PhotoDigitShortcutTests\|testInPlaceLabelUsesOneRow'` | 1 | 修正前 12 項中 2 項 `FAIL`，涉及選取外的目前照片與符號連結路徑。篩選回歸案例已通過。 |
| `swift test --filter 'PhotoDigitShortcutTests\|PhotoIndexMigrationTests'` | 0 | 25 項 `PASS`。 |
| `swift test --filter 'testColorLabelNoticeSizesTheButtonLabelForTouch\|PhotoGridCellAccessibilityTests\|testRetiredCullingStrings\|testCullingStringsArePresent'` | 1／0 | 修正前 6 項中 3 項 `FAIL`。修正後 6 項 `PASS`。 |
| `swift test` | 0 | 7 套共 3,287 項，3,262 項 `PASS`、25 項 `SKIPPED`、0 項 `FAIL`。 |
| `LUMAHARBOR_SCRATCH_PATH="$PWD/.build/w3-round4-mac-release" Scripts/build-app-bundle.sh release` | 0 | Mac Release 建置 `PASS`。 |
| `Scripts/verify-release-privacy.sh build/LumaHarbor.app`、`codesign --verify --deep --strict build/LumaHarbor.app` | 0／0 | Mac bundle 隱私掃描與 ad hoc 驗簽 `PASS`。 |
| `xcodebuild -project Apps/LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Release -destination 'generic/platform=iOS' -derivedDataPath "$PWD/.build/w3-round4-ipad" -clonedSourcePackagesDirPath "$PWD/.build/w3-round4-packages" -disablePackageRepositoryCache -jobs 4 CODE_SIGNING_ALLOWED=NO build` | 0 | 未簽章通用 iPad Release 建置 `PASS`，包含 UIKit 觸點及通知程式碼。 |
| `Scripts/verify-release-privacy.sh .build/w3-round4-ipad/Build/Products/Release-iphoneos/LumaHarborPad.app` | 0 | iPad bundle 隱私掃描 `PASS`。 |
| `git diff --check`、`git diff --cached --check`、`git diff --check 9206801..HEAD`、`git diff --exit-code 9206801 -- docs/coordination/CURRENT.md` | 0／0／0／0 | `PASS`。已掃描本輪差異的新增行，私人路徑與憑證樣式 0 筆。 |
| Mac 實際操作、實體 iPad 安裝、啟動與驗收 | — | `NOT RUN`。由 Claude 安排兩端實機複驗。 |

25 項 `SKIPPED` 涉及私有 RAW、私有 Lightroom XMP、選擇性效能測試等既有條件。Release 日誌仍有既有的 Swift 並行警告。命令輸出與出碼保存在 Git 忽略的 `.build/w3-round4b-evidence/`。

iPad 待實機重播橫圖與直圖的交叉拖曳、抬掉起始側手指後接續拖曳、兩端倍率反向移動、向下及靠左緣拖曳、實際 Files 提供者的 XMP 合併與拒絕存取，以及 OK 的觸控範圍。Mac 待複驗真實數字鍵、長檔名與狀態文字的提示及色點 AXHelp。

沙箱禁止建立 worktree 預設索引的 `index.lock`。提交使用暫存替代索引，僅 stage 明確路徑。該索引與工作檔皆和最後提交一致。預設索引仍在本輪起點，預設 `git status` 因此會顯示這些已提交檔案的差異。

| 產品提交 | 改動 |
| --- | --- |
| `edcc8cb` | 保留混合長寬比的平移、修正倍率反向死區並抑制重複發布。 |
| `ef5db2c` | 轉移比較觸點錨點並停用互動關閉。 |
| `91a7ce5` | 將 XMP 協調移出圖庫 actor，安全合併最新內容並保留索引回退。 |
| `8035054` | Mac 快捷鍵的選取範圍及回歸測試、原地色標索引路徑正規化。 |
| `890119d` | Mac 格線提示、iPad 通知觸控範圍與八語清理。 |
