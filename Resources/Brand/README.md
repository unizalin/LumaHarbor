# Rinascura 正式品牌資產

這裡是正式採用的檔案。候選稿、比較圖與討論留在分支 `claude/brand-candidates`（commit `a4a3cd6fc3fb94502a09a6f27b3ef1d80b431403`），不放進這裡。

| 項目 | 內容 |
| --- | --- |
| 名稱 | Rinascura，Mac 與 iPad 相同，不加後綴 |
| 字標 | RINASCURA |
| 圖示名稱 | 暗穹破曉 |
| 標語 | 讓影像在暗處重生／Bring images to light. |

## 兩個版本用在哪裡

| 版本 | 資料夾 | 用在 |
| --- | --- | --- |
| A 品牌展示版 | `A-display/` | 關於視窗（Mac、iPad）、GitHub README、未來官網 |
| D App 實用版 | `D-app/` | App 圖示、還沒有照片來源的首次畫面（Mac、iPad） |

修圖、圖庫與全螢幕畫面不放 Logo。搜尋無結果、離線與權限不足的畫面用原本的功能圖示。

## 檔案

- `symbol-*` 是圖示，`wordmark-*` 是字標。
- `dark` 用在深色背景，`light` 用在淺色背景。
- 有 `-transparent` 的沒有底色，App 與 README 用這種。
- `D-app/icon-small.svg` 是 16 到 32 px 專用的微調版：暗球輪廓較亮，暗球與光芒的間隙較寬。同名的 PNG 是成品。

## 和候選稿的差別

- A 版：形狀與顏色和 `symbol/original-*`、`wordmark/gemini/wordmark-*` 相同。
- D 版圖示：形狀與顏色和 `symbol/adjusted-1-*` 相同。
- D 版字標：只改 S。線寬 8.5 改為 10，端點半徑 4.25 改為 5，中央兩個端點沿原曲線往回縮約 0.75，兩段之間仍留約 7 單位。
- 每個檔案的漸層名稱都不同，放在同一頁時不會互相影響。

## 產生其他檔案

改了上面的 SVG 之後執行：

```bash
Scripts/generate-app-icons.sh
```

它會重畫下列檔案，不要手動修改：

- `Resources/AppIcon.icon/Assets/symbol.svg`：Mac 與 iPad 的 App 圖示。底色在 `icon.json`，圓角由系統加上。
- `Resources/AppIcon-1024.png`：App Store 用的 1024 px 方形圖，沒有圓角，也沒有透明背景。
- `D-app/icon-small-*.png`
- `Sources/AdjustmentUI/Resources/`：App 畫面裡的圖示與字標。

`Resources/AppIcon.icon` 只有一個來源，Xcode 會從它產生深色、著色與舊系統的圖示。系統不接受小尺寸另外換圖，所以 `icon-small-*` 不在 App 圖示裡，留給網站圖示這類固定小尺寸的地方使用。
