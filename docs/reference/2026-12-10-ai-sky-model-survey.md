# AI 天空遮罩模型調查（R1）

> 2026-12-10。Codex 網路調查撰寫並自行查證（第 6 節）；Claude 更正目標裝置為 M1 iPad。供 W4 模型選擇用，結論需使用者決定。


## 1. Apple 公開框架能做什麼

**Apple 可以讀取照片內嵌的天空遮罩。對沒有內嵌遮罩的 RAW，未找到符合 LumaHarbor 部署範圍、能自動輸出天空類別的 Apple 系統 API。** 建議先讀取有效的內嵌遮罩，其餘照片由 App 隨附的 Core ML 模型處理。

| 公開介面 | 能力與限制 |
| --- | --- |
| Image I/O、Core Image | 用 `CGImageSourceCopyAuxiliaryDataInfoAtIndex` 和 `kCGImageAuxiliaryDataTypeSemanticSegmentationSkyMatte` 查詢檔案的主要影像。也可用 `CIImageOption.auxiliarySemanticSegmentationSkyMatte`，或對 RAW 讀取 `CIRAWFilter.semanticSegmentationSkyMatte`。Apple 確認 ProRAW DNG 在場景適用時可存入天空遮罩。HEIC 也可查詢輔助影像，是否存在取決於拍攝和匯出方式，需用樣本驗證。一般相機 RAW 或轉存的 DNG 可正常解碼但缺少該資料，此時讀取結果為空，改由模型推論。[Image I/O 查詢](https://developer.apple.com/documentation/imageio/cgimagesourcecopyauxiliarydatainfoatindex(_:_:_:))、[天空輔助資料類型](https://developer.apple.com/documentation/imageio/kcgimageauxiliarydatatypesemanticsegmentationskymatte)、[Core Image 讀取選項](https://developer.apple.com/documentation/coreimage/ciimageoption/auxiliarysemanticsegmentationskymatte)、[CIRAWFilter 天空屬性](https://developer.apple.com/documentation/coreimage/cirawfilter/semanticsegmentationskymatte)、[Apple ProRAW 說明](https://developer.apple.com/videos/play/wwdc2021/10160/) |
| AVFoundation、Apple 相機 | `AVSemanticSegmentationMatte` 包裝拍攝或已存在的遮罩。公開拍攝類型列出 hair、skin、teeth、glasses。Apple 發表的相機分割模型確實包含 sky，文件描述的是拍攝管線的能力。匯入照片可透過上列公開介面取用已寫入檔案的結果。[AVFoundation 遮罩類型](https://developer.apple.com/documentation/avfoundation/avsemanticsegmentationmatte/mattetype-swift.struct)、[Apple 相機分割研究](https://machinelearning.apple.com/research/panoptic-segmentation) |
| Vision 人物與主體分割 | `VNGeneratePersonSegmentationRequest` 產生人物遮罩，`VNGenerateForegroundInstanceMaskRequest` 產生前景實例。LumaHarbor 的 `VisionSegmentationService` 使用後者，失敗時回傳中心橢圓。反轉前景會同時選到地面、水面及其他背景，無法當作天空遮罩。[人物分割](https://developer.apple.com/documentation/vision/vngeneratepersonsegmentationrequest)、[Vision 主體分割](https://developer.apple.com/videos/play/wwdc2023/10176/) |
| Vision 互動分割 | `GenerateIterativeSegmentationRequest` 接受點擊、筆劃或矩形，讓使用者指定區域。SDK 標示 iOS 27、iPadOS 27、macOS 27，第一次使用前需下載模型。目標 M1 iPad 支援 iPadOS 27，A12X 機型未列入相容清單。[互動分割文件](https://developer.apple.com/documentation/vision/segmenting-objects-using-taps-scribbles-or-rectangles)、[模型下載說明](https://developer.apple.com/videos/play/wwdc2026/237/)、[iPadOS 27 相容機型](https://support.apple.com/guide/ipad/ipad-models-compatible-with-ipados-27-ipad213a25b2/ipados) |
| Apple Core ML 範例 | Apple 已示範用 DETR 語意分割模型離線選取天空。App 可載入這個公開模型，對解碼後的 RGB 影像推論。[Apple 語意分割範例](https://developer.apple.com/documentation/coreml/using-core-ml-for-semantic-image-segmentation) |

**效能基準機。** 最低效能目標 iPad 為 11 吋 iPad Pro 第 3 代（`iPad13,4`，Apple M1），實機效能尚待量測。表格中標為「A12X」的推估保留為較保守的效能下限參考。[Apple M1 iPad 規格](https://support.apple.com/en-us/111897)

## 2. 候選模型與方法

表中容量屬於所列的權重檔或套件。A12X 和邊緣品質欄為依模型結構、輸出和作者已知問題做的推估。針對 LumaHarbor 與 A12X 的結果均未驗證。

| 模型／方法 | 程式碼授權 | 權重授權 | 訓練資料與條款 | 大小與輸入 | Core ML 路徑與轉換問題 | A12X ANE／GPU 與邊緣品質 |
| --- | --- | --- | --- | --- | --- | --- |
| **U²-NetP Sky**（xiongzhu666 小型示範） | 專用實作 MIT。上游 U²-Net 架構程式 Apache-2.0。 | 原作者把 ncnn 權重與 MIT 授權放在同一儲存庫，未見另列條款。Fotometis 的 Core ML 權重亦標 MIT，並指向同一份示範權重。 | 原作者說明自行訓練。影像來源與條款未驗證。 | 原始 ncnn 權重 2.15 MB。原始程式與 Fotometis 都採 384×384 RGB，Fotometis 模型卡列 2.5 MB。 | 原始 ncnn graph 重建成 PyTorch → `torch.jit.trace` → `coremltools` FP16 ML Program。已發布的套件採固定尺寸，須比對 RGB、ImageNet 正規化、上採樣座標及最終單通道輸出。 | 小型卷積優先試 ANE，量測巢狀上採樣是否移到 GPU／CPU。作者示範精修可保留部分樹枝，也記錄了建物細節誤選與高紋理雲層失誤。粗遮罩可能吃掉細枝間隙。[原作者專案](https://github.com/xiongzhu666/Sky-Segmentation-and-Post-processing)、[MIT](https://github.com/xiongzhu666/Sky-Segmentation-and-Post-processing/blob/main/LICENSE)、[原始權重](https://github.com/xiongzhu666/Sky-Segmentation-and-Post-processing/blob/main/skysegsmall_sim-opt-fp16.bin)、[前處理](https://github.com/xiongzhu666/Sky-Segmentation-and-Post-processing/blob/main/ncnn_interence.cpp)、[U²-Net 程式授權](https://github.com/xuebinqin/U-2-Net/blob/master/LICENSE)、[Fotometis 轉換](https://huggingface.co/twistlabs/fotometis-sky) |
| **DETR-ResNet50**（Meta COCO panoptic／Apple 語意分割版） | Meta DETR Apache-2.0。 | Meta PyTorch 權重與 Apple Core ML 發布版均標 Apache-2.0。 | COCO 2017 影像權利屬個別權利人，標註適用不同條款。上游 ResNet 使用 ImageNet 預訓練。 | 43M 參數。Apple F16 85.5 MB、F16P8 43.1 MB。Apple 範例固定 448×448 且輸出 Int32 類別圖。 | 先用 Apple 官方 `.mlpackage`。若需取出連續天空分數，用 Meta PyTorch 權重匯出固定尺寸的 mask／class logits。把動態篩選與類別合成放在模型外，或改為固定張量運算。直接用官方套件時，依 metadata 對應天空標籤。 | Apple 有其他裝置的官方效能資料。A12X 的 Transformer 與壓縮權重分派需實測，注意 GPU／CPU 回退與記憶體。硬分類可作粗遮罩，細枝與髮絲狀邊緣需重估 alpha。[Meta 程式授權](https://github.com/facebookresearch/detr/blob/main/LICENSE)、[Meta 權重](https://huggingface.co/facebook/detr-resnet-50-panoptic)、[Apple 權重](https://huggingface.co/apple/coreml-detr-semantic-segmentation)、[F16 套件](https://huggingface.co/apple/coreml-detr-semantic-segmentation/tree/main/DETRResnet50SemanticSegmentationF16.mlpackage)、[F16P8 套件](https://huggingface.co/apple/coreml-detr-semantic-segmentation/tree/main/DETRResnet50SemanticSegmentationF16P8.mlpackage)、[Apple 範例](https://developer.apple.com/documentation/coreml/using-core-ml-for-semantic-image-segmentation)、[DETR 論文](https://arxiv.org/abs/2005.12872) |
| **EoMT-S**（DINOv2，COCO panoptic） | TU/e EoMT MIT。DINOv2 Apache-2.0。 | TU/e 指定 checkpoint MIT。DINOv2 上游權重 Apache-2.0。 | COCO panoptic 有 `sky-other-merged`。照片適用 Flickr／個別圖片條款。DINOv2 的 LVD-142M 逐圖權利未驗證。 | 原作者 `model.safetensors` 95.9 MB，模型表列 640×640。 | PyTorch Transformers 固定輸入 → `torch.jit.trace` → `coremltools`。已有同權重的固定尺寸 ONNX 匯出可供比對。Core ML 轉換未驗證，優先檢查位置嵌入插值、attention 與動態 query 後處理。 | 較高的解析度與注意力張量增加 A12X 記憶體和分派風險。可保留連續天空分數供精修，細枝仍可能受 patch 粒度限制。[作者程式](https://github.com/tue-mps/eomt)、[模型表](https://github.com/tue-mps/eomt/blob/master/model_zoo/dinov2.md)、[作者權重](https://huggingface.co/tue-mps/coco_panoptic_eomt_small_640_2x/tree/main)、[ONNX 匯出](https://huggingface.co/jessolmstead/greycard-sky)、[DINOv2](https://github.com/facebookresearch/dinov2)、[COCO 類別](https://github.com/cocodataset/panopticapi/blob/master/panoptic_coco_categories.json) |
| **MobileNetV2-dilated + C1_deepsup**（CSAILVision，ADE20K） | BSD-3-Clause。 | 作者提供 encoder／decoder checkpoint。權重的明確授權未驗證。 | ADE20K 含天空類別，MIT CSAIL 提供的原圖限非商業研究／教育用途。 | 權重容量未驗證。官方多尺度設定的短邊為 300、375、450、525、600 px。 | 將 PyTorch encoder 與 `C1_deepsup` decoder 包成固定尺寸張量圖，再轉 `mlprogram`。確認 dilated depthwise conv、雙線性上採樣與 eval 路徑。Core ML 轉換未驗證。 | 輕量卷積可作速度對照，dilation 的 ANE 分派與 GPU 代價需測。低解析度類別分數易漏掉細枝、葉隙或電線。[作者程式與 checkpoint](https://github.com/CSAILVision/semantic-segmentation-pytorch)、[官方設定](https://github.com/CSAILVision/semantic-segmentation-pytorch/blob/master/config/ade20k-mobilenetv2dilated-c1_deepsup.yaml)、[程式授權](https://github.com/CSAILVision/semantic-segmentation-pytorch/blob/master/LICENSE) |
| **SegFormer-B0 ADE20K** | NVlabs 原始程式採 NVIDIA Source Code License for SegFormer，限非商業用途。Transformers 有 Apache-2.0 實作。 | NVIDIA 的指定 checkpoint 模型卡連回同一份非商業授權。 | ImageNet-1k 預訓練，ADE20K 微調。兩者原始影像都有使用限制。 | `model.safetensors` 15 MB，512×512。 | 用 PyTorch 固定輸入轉 `mlprogram`，先算全類別 softmax，再取 sky 頻道。attention、reshape、上採樣是轉換與分派檢查點。A12X 相容模型未驗證。 | 小型 backbone 可作語意品質對照。attention 與特徵重排可能增加 GPU／CPU 回退，低解析度 logits 易使枝葉間隙黏合。[原始授權](https://github.com/NVlabs/SegFormer/blob/master/LICENSE)、[指定 checkpoint](https://huggingface.co/nvidia/segformer-b0-finetuned-ade-512-512)、[權重檔](https://huggingface.co/nvidia/segformer-b0-finetuned-ade-512-512/tree/main)、[Transformers 授權](https://github.com/huggingface/transformers/blob/main/LICENSE) |
| **SkyAR sky matting**（G_coord_resnet50） | CC BY-NC-SA 4.0。 | 專案聲明採 CC BY-NC-SA 4.0。作者提供 checkpoint，未見另行給予的寬鬆權重授權。 | 重訓指南指定 CVPRW20-SkyOpt。該資料集以 ADE20K 為基礎，MIT CSAIL 提供的原圖受 ADE20K 條款限制，Google 衍生遮罩的個別授權未驗證。作者指出模型用白天影像訓練。 | 權重容量未驗證。官方示例與訓練設定使用 384×384。 | 只轉 PyTorch sky matting 子網路，將座標張量固定或作為輸入。檢查 resize 和外部精修步驟。Core ML 轉換未驗證。 | ResNet50 的運算負擔預期高於小型專用網路。軟遮罩與邊緣精修方向適合樹枝和髮絲狀輪廓，夜景與低對比邊界需特別驗證。[SkyAR 作者說明](https://github.com/jiupinjia/SkyAR)、[SkyOpt 資料說明](https://github.com/google/sky-optimization/tree/master/sky-mask-datasets) |
| **自訓 U²-NetP 二元天空模型** | U²-Net 架構程式 Apache-2.0。 | 隨機初始化並由專案自行訓練。訓練完成後由專案明確授權新權重。 | 使用自有或明文允許訓練及成品再散布的照片與標註，保留來源紀錄。 | 新權重與最終輸入尺寸未驗證。可先以 384×384 對照原作者示範。 | PyTorch 固定輸入轉 `mlprogram`。推論圖只保留融合後的天空輸出，檢查巢狀上採樣與 FP16 誤差。 | 可按 A12X 預算調整輸入及通道數，並納入逆光細枝、電線、多孔樹冠及無天空照片。品質取決於訓練資料與邊界標註。[U²-Net 原作者程式與架構](https://github.com/xuebinqin/U-2-Net) |

ADE20K 將網站、標註及軟體列在 BSD 類條款下，原始照片另限非商業研究／教育。COCO 標註為 CC BY 4.0，照片依 Flickr 與個別權利處理。ImageNet 影像下載亦有用途限制。這些資料條款各自適用，權重授權也需獨立記錄。發行前固定確切檔案的來源、版本、雜湊及授權通知，核對訓練資料來源與使用依據。[ADE20K 條款](https://ade20k.csail.mit.edu/terms/)、[COCO 條款](https://cocodataset.org/dataset/termsofuse.htm)、[ImageNet 下載條款](https://www.image-net.org/download.php)

轉換優先從原生 PyTorch 匯出。現行 `coremltools` Unified Conversion API 支援 PyTorch／TensorFlow。ONNX 檔可作輸出對照，若只取得 ONNX，需回到可查證的 PyTorch 權重或重建等效圖。ML Program、壓縮格式和算子支援會受部署目標影響，套件可載入後再查實際 ANE／GPU／CPU 分派。[PyTorch 轉換](https://apple.github.io/coremltools/docs-guides/source/convert-pytorch.html)、[Core ML Tools FAQ](https://apple.github.io/coremltools/docs-guides/source/faqs.html)、[Apple 效能分析](https://developer.apple.com/documentation/coreml/analyzing-a-core-ml-model-s-performance-in-xcode)

## 3. 排除項目與理由

- **NVlabs SegFormer-B0 ADE20K、SkyAR checkpoint**。SegFormer 權重受 NVIDIA 非商業限制。SkyAR 專案標示 CC BY-NC-SA 4.0，checkpoint 的個別授權未驗證。更換推論實作或模型格式時，沿用權重原有條款。[SegFormer 授權](https://github.com/NVlabs/SegFormer/blob/master/LICENSE)、[SkyAR 授權](https://github.com/jiupinjia/SkyAR#license)
- **CSAILVision MobileNetV2-dilated + C1_deepsup checkpoint**。程式採 BSD-3-Clause，權重授權未驗證，ADE20K 原圖另受條款限制。[作者專案](https://github.com/CSAILVision/semantic-segmentation-pytorch)、[ADE20K 條款](https://ade20k.csail.mit.edu/terms/)
- **xiongzhu666 的外部大型 ONNX 及來源未驗證的轉檔**。作者連到外部大型 ONNX，該檔的個別授權與來源鏈未驗證。U²-NetP 試驗以原作者放在 MIT 儲存庫的 `skysegsmall_sim-opt-fp16` 示範權重為準。[原作者釋出說明](https://github.com/xiongzhu666/Sky-Segmentation-and-Post-processing)
- **greycard App 的程式及整套工具鏈**。App 程式採 GPL-3.0-or-later。上表的 EoMT-S 權重可直接向 TU/e 取得，保留其獨立的 MIT 授權與來源紀錄。同一原則適用 GPL／AGPL 程式及權重。[greycard 授權](https://github.com/jessolmstead/greycard/blob/master/README.md)、[TU/e 權重](https://huggingface.co/tue-mps/coco_panoptic_eomt_small_640_2x)

## 4. 從粗分割到可編輯遮罩

### 用全解析度影像細化邊界

1. **保留粗分割資訊。** 優先讀取有效的內嵌天空 matte。需要推論時，從固定的 RAW 解碼與色彩轉換產生模型所需的 RGB，保留天空分數供後續細化。Apple DETR 套件輸出類別索引，先依 metadata 取出天空二元圖，再建立邊界帶。記錄縮放與補邊方式，將輸出映回已校正原圖方向的來源座標，避免直式照片或全景圖的遮罩偏移。最後的 alpha 介於 `0` 和 `1`，代表局部調整的覆蓋權重。[Apple Core ML 語意分割範例](https://developer.apple.com/documentation/coreml/using-core-ml-for-semantic-image-segmentation)
2. **先用 guided filter 做邊緣感知上採樣。** 用原尺寸、套用使用者色調調整前的 RGB 影像作引導，讓遮罩跟著山稜、建物和枝葉輪廓。可先在低解析度估計局部回歸係數，再用全解析度 RGB 重建 alpha，並將更新限制在邊界和低信心區。保留高信心天空與非天空的覆蓋值，避免雲紋或前景紋理被刻進遮罩。可用 Apple 的 `MPSImageGuidedFilter` 試作。視記憶體量測結果評估分塊，區塊須保留濾波半徑所需的重疊範圍。LumaHarbor 的速度、峰值記憶體與細節保留效果均未驗證。[Guided Image Filtering](https://people.csail.mit.edu/kaiming/eccv10/index.html)、[Fast Guided Filter](https://arxiv.org/abs/1505.00996)、[Google Sky Optimization](https://google.github.io/sky-optimization/)、[Apple MPSImageGuidedFilter](https://developer.apple.com/documentation/metalperformanceshaders/mpsimageguidedfilter)
3. **困難邊界再做局部 matting。** 用粗遮罩的侵蝕與膨脹建立 trimap，標出確定天空、確定非天空與待估區。若有連續分數，將低信心區一併納入待估區。以全解析度 RGB 與確定區作約束，只在含周邊樣本的局部範圍重估 alpha。針對逆光樹冠、電線和髮絲狀輪廓，檢查細線是否被誤選、枝葉間的天空孔洞是否保留，以及低對比地平線是否出現光暈。粗分割若把整片樹冠判成天空，局部 matting 仍可能缺乏足夠的非天空樣本。可用加減筆刷修正漏選與誤選。啟用 matting 的條件、邊界改善與額外耗時均未驗證。[A Closed Form Solution to Natural Image Matting](https://people.csail.mit.edu/alevin/papers/Matting-Levin-Lischinski-Weiss-CVPR06.pdf)
4. **羽化保留為可調參數。** 建議把羽化施加在天空元件的 alpha 邊界帶，再交給遮罩合成。羽化為 `0` 時保留細化後的自然過渡。提高羽化時，只擴大邊界過渡，避免全圖模糊填掉枝葉間隙。預覽與匯出用同一個以來源影像尺寸為基準的羽化寬度。預設值與可接受的邊界寬度未驗證。[Guided Image Filtering 的羽化實驗](https://people.csail.mit.edu/kaiming/eccv10/index.html)

### 接入 LumaHarbor 的遮罩合成

在 `LocalAdjustmentKind` 和 `LocalMaskKind` 新增 `.sky`，讓天空可當 `LocalMaskComponent` 的底層或後續元件。現有 `LocalAdjustment.components` 以第一項為底層並忽略它的 `operation`，後續元件依陣列順序合成。建議天空分支取得與目前影像 `extent` 對齊的 `CIImage`，把 `0...1` 覆蓋值放進不透明灰階的 RGB，交由 `localMaskWeight` 讀取紅色通道並處理元件反相。疊完後沿用 `applyMaskedAdjustment` 的整組不透明度與 `CIBlendWithMask`，套用共用的 `LocalAdjustmentPatch`。現行實作見 `Sources/RawProcessingCore/Model/LocalAdjustment.swift:41`、`Sources/RawProcessingCore/Pipeline/LocalAdjustmentRenderer.swift:43` 和 `Sources/RawProcessingCore/Kernels/AdjustmentKernels.metal:299`。

| 現有操作 | 每像素公式，`a` 為累積權重，`b` 為下一元件權重 | 編輯範例 |
| --- | --- | --- |
| `.add` | `max(a, b)` | 用放射漸層或筆刷補進漏選的天空。 |
| `.subtract` | `a * (1 - b)` | 用線性漸層淡出靠近地平線的效果，或用放射漸層扣掉誤選的水面倒影。 |
| `.intersect` | `a * b` | 與線性或放射漸層交集，將效果限制在指定區域。再加亮度範圍交集，只選取符合亮度條件的天空，例如高亮雲層。 |

預覽和匯出都在 `GeometryRenderer` 後套用局部調整。建議將天空遮罩固定在來源座標，預覽與全解析度匯出都以同一份粗遮罩和細化參數重建各自解析度的 coverage，再跟照片走相同的旋轉、翻轉、透視與裁切映射。以照片、解碼設定和模型版本識別本機快取。拖動滑桿或調整遮罩組合時重用天空結果，讓既有亮度範圍繼續從局部渲染器收到的影像取樣。另行區分尚未生成或生成失敗，以及成功生成但沒有天空的全零遮罩。組合在天空資料就緒後才開始套用，以免反相或交集改變失敗時的畫面。預覽與匯出一致性、快取策略和失敗處理均未驗證。現行呼叫順序見 `Sources/RawProcessingCore/Preview/CoreImagePreviewRenderer.swift:160`、`Sources/RawProcessingCore/Export/PhotoExporter.swift:376` 和 `Sources/RawProcessingCore/Pipeline/LocalAdjustmentRenderer.swift:88`。

## 5. 建議與驗證計畫

**產品首選是自訓 U²-NetP 二元天空模型。** 採用 Apache-2.0 架構程式，從隨機初始化訓練，輸出單通道天空分數，再交給第 4 節的全解析度細化。如果現成模型的訓練資料權利或權重來源無法完整核對，來源可追溯的發行路徑可能需要自訓小模型。訓練需要自有或有書面許可的 RAW 及代表性 RGB 照片，確認原圖與標註可用於商業訓練及散布產出的權重。逐張記錄來源與授權，標註天空／非天空像素，並在樹枝、髮絲狀輪廓、電線和霧霾交界準備精細邊界 alpha 或 trimap。納入白天、陰天、日落、夜景、逆光、有倒影及無天空的照片。將同場景連拍分在同一組，保留獨立驗證集與測試集。所需資料量、最終模型大小、品質及 A12X 速度均未驗證。新權重由專案明確授權後再發布。[U²-Net 作者程式與授權](https://github.com/xuebinqin/U-2-Net)、[天空分割與標註研究](https://google.github.io/sky-optimization/)

**備案是 Apple 的 DETR-ResNet50。** 先用官方 `F16P8` 與 `F16` `.mlpackage` 跑通離線流程，作為品質和效能對照。Apple 將套件標為 Apache-2.0，採用前仍需確認 COCO、ImageNet 訓練來源符合專案的發行要求。Apple 公開測試列出 `F16P8` 在 `iPad Pro 4th Generation`、`18.0`、`All` 設定下的推論時間為 `1224 ms`。該表未列測試機的尺寸或晶片。A12X 與目標 M1 iPad 的推論時間，以及 LumaHarbor 端到端延遲均未驗證。只有實機速度、邊界品質與權利審查皆通過，才將 DETR 納入發行。[Apple 官方模型與效能表](https://developer.apple.com/machine-learning/models/)、[Apple 權重授權](https://huggingface.co/apple/coreml-detr-semantic-segmentation)、[COCO 條款](https://cocodataset.org/dataset/termsofuse.htm)、[ImageNet 下載條款](https://www.image-net.org/download.php)

### 三步驗證

1. **Core ML 轉換試作。** 用官方 DETR 套件先確認離線載入、輸入尺寸、天空標籤及座標映射。用隨機權重的 U²-NetP 驗證固定尺寸 PyTorch 圖可經 `torch.jit.trace` 和 `coremltools` 轉成 FP16 `mlprogram`，再以訓練後的權重重跑。最低部署目標依快照採 macOS 14、iOS 17。用同一批輸入對照 PyTorch 與 Core ML 的單通道分數、像素對齊及 FP16 誤差，並記錄工具版本、權重雜湊、套件大小、模型載入及不支援的算子。LumaHarbor 的轉換與載入結果未驗證。[Apple Core ML 範例](https://developer.apple.com/documentation/coreml/using-core-ml-for-semantic-image-segmentation)、[coremltools 的 PyTorch 轉換指南](https://apple.github.io/coremltools/docs-guides/source/convert-pytorch.html)
2. **用風景樣本檢查品質。** 固定樣本與人工參考遮罩，涵蓋開闊天空、山稜、城市天際線、多孔樹冠、日落、夜景、倒影、無天空、直式 RAW 及有／無內嵌 matte 的照片。對照粗遮罩、guided filter 和局部 matting。記錄天空 IoU、邊界 F-score、無天空誤選及細線保留情形。有參考 alpha 的邊界可加測 alpha 平均絕對誤差。放大檢查遮罩疊圖及大幅降低天空曝光後的光暈、漏選和溢色。用相同裁切和透視參數，比對預覽與匯出的邊界及加、減、交集結果。樣本表現與通過門檻均未驗證。
3. **在 M1 iPad 實機與 Apple silicon Mac 計時。** 用 Release build 在 11 吋 iPad Pro 第 3 代（M1）及指定的 Apple silicon Mac 離線量測。從點選天空到可編輯遮罩完成顯示，分段記錄所需的 RAW 解碼、RGB 前處理、模型載入與推論、細化、合成和畫面繪製。分開記錄首次載入、模型已載入且照片尚無遮罩快取，以及既有遮罩快取命中，並另測全解析度遮罩何時可供匯出。回報 p50、p95、最慢案例、峰值記憶體和照片尺寸，記下 OS、機型與運算設定。用 Xcode 效能報告和 Instruments 確認 ANE／GPU／CPU 分派，並比較 `F16`、`F16P8` 和自訓模型。草案目標為 Mac ≤ 0.5 s、目標 M1 iPad ≤ 1 s。兩者的達標情形均未驗證。[Apple M1 iPad 規格](https://support.apple.com/en-us/111897)、[Xcode Core ML 效能報告](https://developer.apple.com/documentation/coreml/analyzing-a-core-ml-model-s-performance-in-xcode)、[Core ML Instruments](https://developer.apple.com/videos/play/wwdc2022/10027/)

### 待使用者決定

- **授權與投入。** 是否要求發行模型的訓練影像與標註皆有可追溯的書面權利？若採自訓，可使用哪些照片、由誰負責標註、訓練與驗收？
- **效能驗收。** 指定哪一台 Apple silicon Mac 為最低基準？草案秒數是否納入首次模型載入？以可編輯預覽或全解析度遮罩為終點？以 p95 或最慢案例判定？
- **選取語意與品質。** 是否納入薄霧、窗戶後可見的天空或模糊的枝葉間隙？水面倒影是否一律排除？可接受多少漏選、誤選與邊界光暈？
- **失敗與降級。** 無天空或低信心時，要顯示空遮罩、提示使用者修正，還是直接提供路線圖現有的線性漸層 ∩ 亮度範圍？若兩個模型都超出目標 M1 iPad 的效能預算，是否允許先完成預覽細化、匯出時再做全解析度 matting？
- **重開與重算。** 要把可重現的天空遮罩存入本機 sidecar，或保存模型版本和參數並按需重建？模型更新或重新選取天空時，如何保留使用者加減的元件？

## 6. 查證紀錄

### 更正

- 第 1 節 Image I/O 天空常數連結。路徑末段 `kcgimageauxiliarydatatypeSemanticSegmentationSkyMatte` → `kcgimageauxiliarydatatypesemanticsegmentationskymatte`，可開啟對應的常數文件。[Apple Image I/O](https://developer.apple.com/documentation/imageio/kcgimageauxiliarydatatypesemanticsegmentationskymatte)
- 第 1 節 Vision 互動分割。「iOS 27、macOS 27，A12X 目標 iPad 無法升級」→ 補列 iPadOS 27，並寫明最低目標 M1 iPad 在 iPadOS 27 相容清單內，A12X 機型未列入。互動分割仍需較新的系統及首用模型下載，原部署範圍的建議維持。[Vision API 可用版本](https://developer.apple.com/documentation/vision/generateiterativesegmentationrequest.md)、[iPadOS 27 相容清單](https://support.apple.com/guide/ipad/ipad-models-compatible-with-ipados-27-ipad213a25b2/ipados)、[A12X 機型規格](https://support.apple.com/en-us/111974)、[Apple 模型下載說明](https://developer.apple.com/videos/play/wwdc2026/237/)
- 第 1 節及第 5 節效能基準。「實際受測機為 M1」→「最低效能目標機為 M1，實機效能尚待量測」。「A12X iPad ≤ 1 s」與「A12X 預算」→「目標 M1 iPad ≤ 1 s」與「目標 M1 iPad 的效能預算」，計時段落的規格連結也改為 M1 機型。依本次指定的目標機修正驗收裝置，Mac ≤ 0.5 s、iPad ≤ 1 s 的草案數值和 A12X 保守推估均保留。[Apple M1 iPad 規格](https://support.apple.com/en-us/111897)、[Apple A12X iPad 規格](https://support.apple.com/en-us/111974)
- 第 2 節 Apple DETR 套件大小。F16 86 MB → F16 `.mlpackage` 85.5 MB。Apple 的模型精度表列 86 MB，下載表和發布目錄的套件容量均列 85.5 MB。F16P8 套件仍為 43.1 MB。Apple 的模型精度表列 43M 參數。[Apple 官方下載與精度表](https://developer.apple.com/machine-learning/models/)、[F16 套件目錄](https://huggingface.co/apple/coreml-detr-semantic-segmentation/tree/main/DETRResnet50SemanticSegmentationF16.mlpackage)
- 第 2 節 EoMT 模型表。網址 `blob/main/model_zoo/dinov2.md` → `blob/master/model_zoo/dinov2.md`。[TU/e DINOv2 模型表](https://github.com/tue-mps/eomt/blob/master/model_zoo/dinov2.md)
- 第 2、3 節 CSAILVision 模型。MobileNetV2-dilated + C1 → MobileNetV2-dilated + C1_deepsup，對應官方設定的 `arch_decoder`。第 2 節的原圖條款「研究／教育用途限制」→「MIT CSAIL 提供的原圖限非商業研究／教育用途」。[作者模型表](https://github.com/CSAILVision/semantic-segmentation-pytorch#supported-models)、[官方設定](https://github.com/CSAILVision/semantic-segmentation-pytorch/blob/master/config/ade20k-mobilenetv2dilated-c1_deepsup.yaml)、[ADE20K 條款](https://ade20k.csail.mit.edu/terms/)
- 第 2 節 SkyOpt 訓練資料。「需核對原圖與衍生標註條款」→ 確認資料集以 ADE20K 為基礎，MIT CSAIL 提供的原圖適用 ADE20K 條款，衍生遮罩的個別授權未驗證。來源連結也從儲存庫首頁改為資料集說明。[Google SkyOpt 資料集說明](https://github.com/google/sky-optimization/tree/master/sky-mask-datasets)、[ADE20K 條款](https://ade20k.csail.mit.edu/terms/)
- 第 3 節 SkyAR。「SkyAR checkpoint 採 CC BY-NC-SA 4.0」→「SkyAR 專案標示 CC BY-NC-SA 4.0，checkpoint 的個別授權未驗證」。作者在 README 標示專案授權，checkpoint 由外部連結提供，仍維持排除該 checkpoint。[SkyAR 專案授權](https://github.com/jiupinjia/SkyAR#license)、[作者提供的 checkpoint](https://drive.google.com/file/d/1COMROzwR4R_7mym6DL9LXhHQlJmJaV0J/view?usp=sharing)
- 第 3 節 greycard。「App 程式及整套工具鏈均為 GPL-3.0-or-later」→ 將授權敘述限於可查證的 App 程式。引用的 `#license` 錨點 → 直接連至含授權聲明的 README。作者另將獨立 ONNX 匯出標為 MIT，原排除項目維持。[greycard README](https://github.com/jessolmstead/greycard/blob/master/README.md)、[ONNX 發布者授權聲明](https://huggingface.co/jessolmstead/greycard-sky#license)
- 第 5 節 Apple DETR 效能。「單次推論」→「推論時間」。Apple 表列 F16P8、`iPad Pro 4th Generation`、OS `18.0`、`All`、`1224 ms`，未說明取樣方式，也未列該裝置的尺寸、晶片或識別碼。本案 M1 iPad 與 A12X 的推論效能仍待實測。[Apple 官方效能表](https://developer.apple.com/machine-learning/models/)

### 未驗證

- **未驗證｜權重與來源鏈。** xiongzhu666 的原始 ncnn 權重與 MIT 文件同庫，原始權重頁面未列單獨條款。Fotometis 發布者標示 MIT 並說明沿用示範權重，未核對兩版權重的數值對應、原始訓練影像及權利。作者連出的外部大型 ONNX 的個別授權及來源鏈也未驗證。[原始專案與發布說明](https://github.com/xiongzhu666/Sky-Segmentation-and-Post-processing)、[原始授權文件](https://github.com/xiongzhu666/Sky-Segmentation-and-Post-processing/blob/main/LICENSE)、[Fotometis 模型卡](https://huggingface.co/twistlabs/fotometis-sky)
- **未驗證｜個別權重檔與工具。** CSAILVision 的 encoder／decoder 權重容量及明示授權、SkyAR checkpoint 的容量及個別授權、greycard 各項工具及第三方依賴的授權，仍缺逐項證據。[CSAILVision 作者專案](https://github.com/CSAILVision/semantic-segmentation-pytorch)、[SkyAR 作者專案](https://github.com/jiupinjia/SkyAR)、[greycard 作者專案](https://github.com/jessolmstead/greycard)
- **未驗證｜逐圖權利。** COCO、ADE20K、ImageNet 的公開條款可核對，但本案未核對每張訓練影像的權利、DINOv2 LVD-142M 的逐圖權利，或 SkyOpt 衍生遮罩的個別授權。ImageNet 官網的索引內容與下載條款相符，本次未能直接開啟該下載頁確認即時連線。[COCO 條款](https://cocodataset.org/dataset/termsofuse.htm)、[ADE20K 條款](https://ade20k.csail.mit.edu/terms/)、[ImageNet 下載條款](https://www.image-net.org/download.php)、[DINOv2 作者論文](https://arxiv.org/abs/2304.07193)、[SkyOpt 資料集說明](https://github.com/google/sky-optimization/tree/master/sky-mask-datasets)
- **未驗證｜效能與裝置。** Apple 的 `1224 ms` 測試機尺寸、晶片、硬體識別碼及取樣方式未公開於該表。目標 M1 iPad、A12X 對照與 Apple silicon Mac 上的候選模型延遲、運算單元分派、峰值記憶體和端到端達標情形均待實測。表中 A12X 欄為保守推估，Mac ≤ 0.5 s、iPad ≤ 1 s 為草案驗收目標。[Apple 官方效能表](https://developer.apple.com/machine-learning/models/)、[Apple 效能分析文件](https://developer.apple.com/documentation/coreml/analyzing-a-core-ml-model-s-performance-in-xcode)
- **未驗證｜專案實作與樣本。** 目前目錄沒有 LumaHarbor 原始碼快照，未複核報告引用的部署設定、遮罩合成與渲染路徑。不同 RAW／HEIC 檔案是否帶有效天空遮罩、候選模型的 Core ML 轉換、邊界品質與實機流程也待樣本驗證。[Apple ProRAW 文件](https://developer.apple.com/videos/play/wwdc2021/10160/)、[Apple Core ML 語意分割範例](https://developer.apple.com/documentation/coreml/using-core-ml-for-semantic-image-segmentation)
