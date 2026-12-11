# AI 降噪模型調查（R2）

> 2026-12-11。Claude 撰寫，供 0.4.0 AI 降噪選型用（[下一波計畫](../superpowers/plans/2026-12-11-next-wave.md) W1-2）。格式沿用 [AI 天空調查](2026-12-10-ai-sky-model-survey.md)。授權依 GitHub API 回報的 `license.spdx_id` 與 README 原文核對，查核日期 2026-12-11。標「推測」的內容未經實測。agy 事實查核已完成（4 個 blocker 已修正，見第 6 節）。

## 1. Apple 內建能力與 LumaHarbor 現況

**結論：Apple 沒有可對單張靜態照片呼叫、獨立於 RAW 解碼的 AI 降噪 API。可用的是 `CIRAWFilter` 內建降噪，以及一個能在線性空間插入自訂濾鏡的掛點。**

| 介面 | 能力與限制（來源：iPhoneOS 27.2 SDK 標頭） |
| --- | --- |
| `CIRAWFilter.luminanceNoiseReductionAmount`、`colorNoiseReductionAmount` | 範圍 0…1，「預設值依影像而異」。可用 `isLuminanceNoiseReductionSupported` 等屬性確認支援。LumaHarbor 的 `CoreImageRawOptionVector.adobeProcess2012V1` 不覆寫這兩項，保留解碼器的逐張預設值（`Sources/RawProcessingCore/Decoding/CoreImageRawPolicy.swift`）。 |
| `CIRAWFilter` 隨選資源（`CIRAWDecoderVersion9` 與 `downloadResources` 為 macOS／iOS 27.0；`downloadAllResources` 為 27.2） | 標頭寫明 `downloadAllResources` 下載「所有可能用到的隨選 demosaic／denoise 模型」。推測：這些模型對應同版新增的 `CIRAWDecoderVersion9`，標頭沒有直接寫明。Apple 未公開模型細節，也沒有獨立的 AI 強度控制。哪些機型支援 Version 9，可在執行期用 `supportedCameraModels(version:)` 與逐張的 `supportedDecoderVersions` 查詢。專案部署目標為 macOS 14／iOS 17（`Package.swift`），需要以 `#available` 分流。 |
| `CIRAWFilter.linearSpaceFilter` | 標頭說明：「在 RAW 影像仍處於線性空間時套用的選用 CIFilter」。這是把自訂降噪（例如包裝 Core ML 的 `CIImageProcessorKernel`）放進線性 RGB 階段的公開掛點。LumaHarbor 目前未使用（`rg linearSpaceFilter Sources` 無結果）。 |
| `CIFilter.noiseReduction()`（`CINoiseReduction`） | 單一 `noiseLevel` 與 `sharpness`，以臨界值區分雜訊與邊緣。LumaHarbor 全域降噪第 9 步使用它，把明度／色彩兩組數值平均後套用（`Sources/RawProcessingCore/Pipeline/AdjustmentPipeline.swift`）。局部降噪走 `LocalAdjustmentRenderer`。 |
| `VTTemporalNoiseFilterConfiguration`（VideoToolbox） | macOS／iOS 26.0 起提供。標頭規定「至少提供一個參考影格（過去或未來）」，用於影片序列，不適用單張照片。 |
| MetalFX `MTLFXTemporalDenoisedScaler` | 標頭說明用於光線／路徑追蹤等即時渲染，需要深度、運動向量等 G-buffer 紋理，不適用相機雜訊。 |

## 2. 候選模型

大小欄是作者發布的檔案大小（位元組，GitHub API）。FP16 大小與 M1 iPad 記憶體一律為推測。權重沒有另列條款時，視為適用託管該檔案的儲存庫授權，並標「推定」。**權重授權寬鬆，不代表可以隨 App 發布**：訓練資料若限非商業用途，該預訓練權重只用於內部量測，產品需用乾淨資料重訓（見第 3 節）。

### 2.1 RAW 域（Bayer，demosaic 前）

| 模型 | 程式碼授權 | 權重授權與位置 | 訓練資料與條款 | 輸入與大小 | Core ML 可行性（推測） |
| --- | --- | --- | --- | --- | --- |
| **PMRID**（Megvii，ECCV 2020，[MegEngine/PMRID](https://github.com/MegEngine/PMRID)） | Apache-2.0 | 權重放在同一儲存庫 `models/torch_pretrained.ckp`（4,183,200 B），推定 Apache-2.0。訓練影像條款未驗證，**只作架構與自訓基線，預訓練權重不直接發布**。 | 雜訊參數由 OPPO Reno 10x 校正；基準資料集放在 OneDrive／Kaggle，條款未驗證。 | RGGB 打包 4 通道。前處理為依 ISO 的 k-sigma 轉換，係數 `K_coeff`、`B_coeff`、`anchor=1600` 寫死在 `run_benchmark.py`，屬手機感光元件。 | 只有卷積、可分離卷積、轉置卷積與 ReLU（`models/net_torch.py`），預期 ANE 相容性高。輸出仍是 Bayer，可走路線 B。換到 Sony 必須重新校正 k-sigma，推測需要重新訓練。FP16 約 2 MB。 |
| **RawNIND UtNet2**（[trougnouf/rawnind_jddc](https://github.com/trougnouf/rawnind_jddc)，[論文](https://arxiv.org/abs/2501.08924)） | GPL-3.0（依 D-017 只參考概念） | README 寫明權重採「GPL3 + CC-BY-4.0」雙授權；放在 Google Drive。 | [RawNIND 資料集](https://dataverse.uclouvain.be/dataset.xhtml?persistentId=doi:10.14428/DVN/DEQCIM) 採 CC BY-SA 4.0：2,845 檔、約 120 GB，其中 1,784 個 ARW，ISO 序列最高 16000（Dataverse API）。agy 查核指出論文 Table I 列這些 ARW 來自 Sony ILCE-7C（ILCE-7CM2 的前代），Claude 未自行核對該表。 | 論文標題為「聯合降噪、去馬賽克與壓縮」。Bayer 模型輸入 4 通道打包資料，直接輸出全解析度相機 RGB，**會取代 `CIRAWFilter` 的 demosaic**，不能寫回 CFA DNG。線性 RGB 模型處理 3 通道線性資料，可走路線 A。 | 權重可依 CC-BY-4.0 使用，但必須另寫不衍生自 GPL 原始碼的網路定義。逐層名稱與形狀對應是否算衍生，**待使用者決定**。[alcedo-denoise-lab](https://github.com/zidage/alcedo-denoise-lab) 的程式碼是 MIT，只有 Python 微調腳本，其 README 寫明發布的微調權重為 GPL-3.0。Metal 推論整合在 Apache-2.0 的 [AlcedoStudio](https://github.com/zidage/AlcedoStudio)。這只能證明可行，不能沿用其權重。 |
| **SID**（[cchen156/Learning-to-See-in-the-Dark](https://github.com/cchen156/Learning-to-See-in-the-Dark)） | MIT | `download_models.py` 從 Google Drive 下載，推定 MIT。 | Sony a7S II 與 Fuji；README 未另列資料集授權。 | Bayer 輸入，輸出 sRGB（同時做 demosaic 與 ISP） | 輸出會取代 `CIRAWFilter` 的色彩渲染，且以極低光放大為目標。資料集沒有另列授權。不作為產品模型，只作 Sony 雜訊概念參考。README 自 2025-09 起要求手動下載資料集。 |

### 2.2 RGB 域

| 模型 | 程式碼授權 | 權重授權與位置 | 訓練資料與條款 | 輸入與大小 | Core ML 可行性（推測） |
| --- | --- | --- | --- | --- | --- |
| **DRUNet**（[cszn/KAIR](https://github.com/cszn/KAIR)、[DPIR](https://github.com/cszn/DPIR)） | MIT | [KAIR v1.0 release](https://github.com/cszn/KAIR/releases/tag/v1.0) `drunet_color.pth` 130,579,305 B，推定 MIT。 | 合成高斯雜訊（AWGN），在 sRGB 上訓練。agy 查核指出 DPIR 訓練集含 DIV2K 與 WED，兩者都限非商業用途（見下）。**預訓練權重只作內部量測。** | RGB 加雜訊強度圖。推測：可由 Poisson-Gaussian 模型在線性 RGB 估出強度圖並對應 ISO，但模型以 sRGB／AWGN 訓練，映射方式與效果未實測。 | 純卷積 U-Net，ANE 友善。FP16 約 65 MB，參數多，速度是主要風險。 |
| **FFDNet／DnCNN color**（KAIR） | MIT | 同一 release：`ffdnet_color.pth` 3,411,551 B、`dncnn_color_blind.pth` 2,678,121 B | 合成高斯雜訊；訓練影像條款同 DRUNet，**只作內部量測** | FFDNet 多一個雜訊強度通道（`in_nc = 3 + 1`）；DnCNN color blind 只吃 3 通道，沒有強度輸入 | 很小、很快，可作速度基準；真實相機雜訊的品質預期最低。 |
| **SCUNet**（[cszn/SCUNet](https://github.com/cszn/SCUNet)） | Apache-2.0 | 託管在 MIT 的 KAIR v1.0 release：`scunet_color_real_psnr.pth` 71,982,841 B，推定 MIT（程式碼庫為 Apache-2.0；下載路徑見 `main_download_pretrained_models.py`）。 | README：只用合成資料訓練，未用 SIDD／DND 配對資料。乾淨影像來源未核對，推測與 KAIR 相同，**只作內部量測**。 | sRGB 盲降噪 | Swin 視窗注意力加卷積；位移視窗的 reshape／roll 是轉換與 ANE 分派的風險點。 |
| **NAFNet-SIDD**（[megvii-research/NAFNet](https://github.com/megvii-research/NAFNet)） | MIT，內含 BasicSR Apache-2.0 | Google Drive／百度（width32、width64），推定 MIT；檔案大小未驗證。 | SIDD；[SIDD 網站](https://abdokamel.github.io/sidd/) 列 MIT。 | sRGB 手機雜訊 | 卷積、LayerNorm、SimpleGate、全域池化，可轉換。訓練資料是手機 sRGB，與 Sony 線性資料不符。 |
| **Restormer**（[swz30/Restormer](https://github.com/swz30/Restormer)） | MIT | [release v1.0](https://github.com/swz30/Restormer/releases/tag/v1.0)：`real_denoising.pth` 104,611,957 B，推定 MIT | `real_denoising.pth` 以 SIDD 訓練（SIDD 網站列 MIT）；`gaussian_*` 權重用含 DIV2K／WED 的合成資料，只作內部量測 | sRGB | 轉置注意力，計算量大；推測達不到 M1 iPad 的時間預算。 |
| **SwinIR color DN**（[JingyunLiang/SwinIR](https://github.com/JingyunLiang/SwinIR)） | Apache-2.0 | [release v0.0](https://github.com/JingyunLiang/SwinIR/releases/tag/v0.0) `005_colorDN_..._noise{15,25,50}.pth` 各 122,905,743 B | 合成高斯，固定強度；訓練集 DFWB 含 DIV2K／WED，只作內部量測 | sRGB | 視窗注意力，每種強度一個模型，不建議。 |
| **Uformer**（[ZhendongWang6/Uformer](https://github.com/ZhendongWang6/Uformer)） | MIT | OneDrive，未另列條款 | SIDD | sRGB | Transformer 計算量大，僅供參考。 |

訓練資料條款：[DIV2K](https://data.vision.ee.ethz.ch/cvl/DIV2K/) 只限學術研究，影像版權屬原作者。[Waterloo Exploration Database（WED）](https://kedema.org/) 依 agy 查核限非商業研究或教育用途。SIDD 網站列 MIT。RawNIND 採 CC BY-SA 4.0。可直接發布的 RGB 預訓練權重因此只剩 SIDD 訓練的 NAFNet-SIDD 與 Restormer `real_denoising.pth`，兩者都以手機 sRGB 雜訊訓練。權重授權與資料條款各自適用；發行前記錄確切檔案、雜湊、授權通知與訓練資料依據。

## 3. 排除項目與理由

- **非商業授權**：[LED](https://github.com/Srameo/LED)（CC BY-NC 4.0）；[MPRNet](https://github.com/swz30/MPRNet)、[MIRNetv2](https://github.com/swz30/MIRNetv2)、[CycleISP](https://github.com/swz30/CycleISP)（`LICENSE.md` 為 Academic Public License，禁止商業使用）。
- **GPL 且權重沒有寬鬆授權**：[nind-denoise](https://github.com/trougnouf/nind-denoise)（GPL-3.0，模型未另列條款），只參考概念。
- **權重來源鏈不完整**：[ELD](https://github.com/Vandermode/ELD) 程式碼為 MIT，但 README 說明因「business license」未公開雜訊模型與校正方法，ELD 資料集僅供評估，權重未另列條款。只參考物理雜訊模型的概念。
- **非商業訓練資料**：DRUNet、FFDNet、DnCNN、SCUNet、SwinIR 與 Restormer `gaussian_*` 的預訓練權重，訓練資料含 DIV2K／WED。保留在第 2 節作內部量測，不隨 App 發布。
- **來源不便驗證**：[IDR](https://github.com/zhangyi-3/IDR) 程式碼為 MIT，但權重只放在百度網盤，且沒有權重條款。
- **閉源產品**（Lightroom Denoise、DxO、Topaz 等）：D-017 禁止逆向。

## 4. 接入方式、輸入格式與記憶體

### 兩條接入路線

| 路線 | 做法 | 優點 | 風險 |
| --- | --- | --- | --- |
| **A. 線性 RGB**（建議先做） | `CIRAWFilter.linearSpaceFilter` 掛上自訂 CIFilter，內部以 `CIImageProcessorKernel` 分塊執行 Core ML。AI 開啟時把 `luminanceNoiseReductionAmount` 與 `colorNoiseReductionAmount` 設為 0，避免模型處理已降噪過的影像。 | 不需自己解析 ARW，色彩與現有渲染一致。 | demosaic 後雜訊有空間相關性，品質可能不如 RAW 域（推測）。sRGB 訓練的模型套到線性資料需要轉換，品質未驗證。標頭沒有說明 `linearSpaceFilter` 在內建降噪之前或之後執行，也沒有說明把兩個數值設為 0 是否會關閉 Version 9 的隨選模型（待實測）。 |
| **B. Bayer RAW** | 自己讀出 ARW 的 CFA 資料，以模型降噪後寫成 CFA DNG，再交給 `CIRAWFilter` 解碼。 | 雜訊模型最乾淨；PMRID 的輸入與輸出都是 Bayer，適合此路線。RawNIND 的 Bayer 模型會同時 demosaic，不適用。 | 需要自寫 ARW 壓縮格式解碼（D-019 只涵蓋 MakerNote 標籤）。DNG 與原生 ARW 的渲染可能不同（推測）。工作量 L。 |

### 尺寸與記憶體（推測）

- ILCE-7CM2 為 7008×4672（約 32.7 MP）。線性 RGB FP16 全圖一份約 196 MB；Bayer 打包為 3504×2336×4，FP16 約 65 MB。
- 全圖一次推論時中間特徵圖達數 GB，必須分塊。建議 512×512 輸入、重疊 32 px、固定尺寸（`EnumeratedShapes` 或單一形狀；coremltools 文件建議 EnumeratedShapes 以取得最佳效能，[Flexible Input Shapes](https://apple.github.io/coremltools/docs-guides/source/flexible-inputs.html)）。全圖約 150 塊（RGB）或 40 塊（Bayer）。
- M1 iPad 共有 8 GB 或 16 GB 記憶體（[Apple 規格](https://support.apple.com/en-us/111897)），但單一 App 的實際可用上限較低。峰值記憶體以分塊排程控制，目標 < 1.5 GB（推測值，待實測）。

### 預覽與匯出一致

降噪結果依解析度而變，不能在縮小的預覽圖上執行。建議：一律在來源解析度分塊推論。預覽只跑可見區域的塊，再縮放顯示。結果存入 App 快取，sidecar 只存模型識別碼、版本與強度（比照 D-018 第 3 點的天空遮罩）。匯出使用同一模型、同一分塊與同一快取，理論上逐像素一致；ANE／GPU 浮點排程可能有微小差異，實務以容差 ≤ 1/255 驗證。

## 5. 建議與驗證計畫

### 建議路線

1. **先量 Apple 內建**：在 macOS／iPadOS 27 用 `CIRAWDecoderVersion9` 解碼 Sony 高 ISO ARW，與 `CIRAWDecoderVersion8` 比較。若品質已足夠，0.4.0 可能只需要接上新解碼器與強度控制，成本最低。
2. **模型 spike 走路線 A**：DRUNet（可吃雜訊強度圖）與 FFDNet（速度基準）各轉一個固定尺寸 FP16 `mlprogram`，掛在 `linearSpaceFilter` 上，只量速度與品質上限。這些權重的訓練資料限非商業，若要發布，需用 RawNIND 等可用資料重訓同一架構，或改用 SIDD 訓練的 NAFNet-SIDD。
3. **品質不足時再走路線 B**：以 PMRID 架構（Apache-2.0）在 RawNIND 的 ARW（CC BY-SA 4.0）上，用使用者機身的 k-sigma 校正重新訓練。自訓權重的授權由專案決定；CC BY-SA 對訓練後權重的效力**待使用者決定**。

### 驗證計畫

- **樣本**：ILCE-6400 與 ILCE-7CM2，ISO 3200／6400／12800／25600，每組含暗部、細紋理與膚色。同一場景同時拍 ISO 100 作參考。
- **品質**：對 ISO 100 參考計算 PSNR／SSIM，並與 Lightroom Classic Denoise 輸出做目視盲比（Lightroom 輸出只作比較，不作為訓練資料）。
- **速度上限**（沿用 D-018 暫定值，待實測定案）：可見區域 1024×1024 預覽，Mac ≤ 0.5 s、M1 iPad ≤ 1 s；全圖匯出的上限草案為 Mac ≤ 10 s、M1 iPad ≤ 30 s（推測值）。首次模型載入另計。
- **記憶體**：用 Instruments 量測 M1 iPad 峰值，記錄 Core ML 的 ANE／GPU／CPU 分派。
- **一致性**：自動測試比對預覽塊與匯出同區域的像素，容差 ≤ 1/255。

### 待使用者決定

1. 若 Apple `CIRAWDecoderVersion9` 品質足夠，是否放棄自帶模型，接受只支援 macOS／iPadOS 27 以上？
2. 是否允許依論文自寫 UtNet2 網路定義，以 CC-BY-4.0 載入 RawNIND 權重？還是視為 GPL 衍生而排除？
3. 可直接發布的 RGB 權重只剩 SIDD 訓練的兩個。是否接受以 RawNIND 等寬鬆資料重訓 DRUNet／PMRID，作為發布版本？
4. 能否接受自訓 PMRID（需要校正拍攝與數天訓練工作）？以 CC BY-SA 資料訓練的權重如何標示授權？
5. 全圖匯出的速度上限：Mac 10 s／iPad 30 s 是否可接受？是否允許背景處理？
6. 降噪強度是否需要明度與色彩兩個滑桿，還是單一強度即可？

## 6. 查證紀錄

### 已核對

- GitHub 授權：`gh api repos/<repo>` 的 `license.spdx_id`；回報 NOASSERTION 的儲存庫（LED、NAFNet、MPRNet、MIRNetv2、CycleISP）已讀 LICENSE 全文開頭確認。
- 權重檔大小：GitHub release 資產 API（KAIR、SwinIR）與 git tree API（PMRID）。
- RawNIND：Dataverse 資料集 API（授權欄位、檔案數、副檔名統計）。
- Apple API：iPhoneOS 27.2 SDK 的 `CIRAWFilter.h`、`CIFilterBuiltins.h`、`VTFrameProcessor_TemporalNoiseFilter.h`、MetalFX 標頭。

### agy 事實查核（2026-12-11，`gemini-4-neon-high`，唯讀）

- **Blocker 1**：RawNIND 的 Bayer 模型會同時 demosaic，原本誤列為路線 B → 改寫第 2.1 節與路線表。
- **Blocker 2**：DnCNN color blind 沒有雜訊強度輸入 → 拆開描述。
- **Blocker 3**：ELD 權重來源鏈不完整 → 移到第 3 節。
- **Blocker 4**：KAIR 系列與 SwinIR、Restormer 高斯權重的訓練資料含非商業的 DIV2K／WED → 加註只作內部量測，修改建議路線，新增待決問題 3。
- **Should-fix 已處理**：Version 9 機型可在執行期查詢；DRUNet 強度對應與 `linearSpaceFilter` 執行順序改標推測；Alcedo 兩個儲存庫與 GPL 微調權重分開寫；SCUNet 權重託管在 MIT 的 KAIR；PMRID 預訓練權重不直接發布；SID 改為只作參考。
- **未採納**：agy 說 SID 已移除 `download_models.py`，但儲存庫根目錄仍有此檔，README 改的是資料集下載方式。agy 說 Uformer 主要提供 Google Drive，但 README 目前的連結是 OneDrive，維持原文。
- **Nit 已處理**：Restormer release 大小、MetalFX G-buffer、一致性容差措辭。RawNIND 機型依 agy 引述論文補上，並標明 Claude 未自行核對。

### 未驗證

- `CIRAWDecoderVersion9` 隨選模型的實際內容、支援的 Sony 機型與品質。
- RawNIND 論文 Table I 的機型（依 agy 引述）、WED 條款原文、DPIR 訓練集清單、PMRID 原始訓練影像、NIND 各圖的 Commons 授權、NAFNet 權重檔大小。
- 所有 Core ML 轉換、M1 iPad 速度與記憶體數字皆為推測。
