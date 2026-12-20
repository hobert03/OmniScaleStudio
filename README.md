# OmniScale Studio (macOS ARM64 原生 AI 影音超分、補幀、HDR10 與環繞聲工作站)

[![Build & Test macOS ARM64](https://github.com/hobert03/OmniScaleStudio/actions/workflows/build-macos.yml/badge.svg)](.github/workflows/build-macos.yml)
[![License: AGPL v3](https://img.shields.io/badge/License-AGPL_v3-blue.svg)](LICENSE)
[![Platform: macOS 14+ ARM64](https://img.shields.io/badge/Platform-macOS%2014%2B%20Apple%20Silicon-purple.svg)](#系統需求)
[![AI-Assisted: Antigravity](https://img.shields.io/badge/AI--Assisted-Antigravity-teal.svg)](#開發聲明與授權條款)

> **溫馨提示**：本軟件於 GitHub 永久免費開源（AGPL-3.0），若閣下付費購得請即刻退貨並舉報賣家。  
> **AI 輔助聲明**：本專案部分程式碼、架構整合與文件包含由 **Google Antigravity** 輔助生成之內容。

專為 **Apple Silicon (M1 / M2 / M3 / M4 及後續 M 系列)** 打造的純原生 SwiftUI + SwiftPM 應用程式與 CLI 工具，將 **14 大 AI 超分／人臉修復／補幀／音訊引擎 + 通用 LoRA / IC-LoRA 適配器系統** 與 **原生 Swift 分場景自適應 SDR→HDR10 / 杜比視界轉換引擎** 深度整合至 App Core，並內建開箱即用的 **480p 賽璐珞動漫抗發虛分步管線** 與 **全自動跨系列多模調度系統**。

---

## 核心功能與整合生態

### 1. 14 大 AI 引擎 + LoRA / IC-LoRA 生態並入 App Core
- **2D 動漫 / 賽璐珞超分**：
  - **Real-CUGAN**（B站開源：`models-pro` 2x→2x 雙階級聯、`models-se`、`models-nose`）
  - **Real-ESRGAN**（`x4plus-anime` 480p 老番黑線強重建、`x4plus`、`AnimeVideo v3`）
  - **Waifu2x**（CUnet 1x 預去塊與插畫精細降噪）
  - **SLV 雪豹視覺**（`NomosUni SPAN` / `AnimeJaNai V3 SPAN` / `RealPLKSR`，Apple CoreML ONNX / MPS 加速）
- **一步／稀疏接力擴散與生成式空間超分（Apple Silicon MPS / SDPA）**：
  - **RelayVSR (USTC · ICLR 2027 · `kopperx/RelayVSR`)**：**稀疏關鍵幀接力擴散 (`Sparse Generative Relay`)**，以蒸餾 Wan (`wan.safetensors`) 每 8–30 幀生成高精錨點，交由輕量雙記憶 Video Transformer (`flash.safetensors`) 高速重建全幀細節。
  - **LTX (Lightricks · `Lightricks/LTX-2` & LTX-Video)**：支援 **LTX-2/2.5 IC-LoRA Pixel Spatial Upscaler**、**DFR 兩階段擴散保真渲染**、**潛空間 2x 空間放大器** 與舊版 `LTX-Video 0.9.x`，內建 Apple Silicon 空間分塊 (`--tile`) 與 2B/13B/19B/22B 蒸餾規格。
  - **ReCaVSR (USTC)**：基於 Wan2.2 TI2V-5B 之一歩流式擴散，支援 **循環潛變量 (`Recycled Latents`)**、**層級 KV 緩存路由 (`Learned Cache Routing`)** 與 **FlashDecoder**（自動以 PyTorch SDPA 替代 CUDA-only SageAttention）。
  - **FlashVSR+ (OpenImagingLab)**：Turbo / Base / v1 一步流式擴散與小波色彩校正。
  - **SeedVR2 (ByteDance)**：3B / 7B GGUF Q4_K_M / FP8 / FP16 + LAB 色彩對齊與 VAE Tiling。
- **通用 LoRA / IC-LoRA 多權重掛載管理器**：
  - 內建獨立 **LoRA 適配器卡片（卡片 1.6）** 與共享模組 `lora_adapter_helper.py`，支援同時掛載多組本機 `.safetensors`/`.pt` 或 HuggingFace IC-LoRA ID、每組獨立調整強度 (`0.00–2.00`)、角色分類（空間超分 IC-LoRA / 細節強化 Detailer / 動漫線稿 / 膠片膚質 / 步數蒸餾加速）、自動合併觸發詞與 MPS 權重預融合，跨接至 **LTX、RelayVSR、ReCaVSR、FlashVSR+、SeedVR2、SVFR**。
- **人臉專屬修復引擎（SVFR CVPR 2025 + CodeFormer NeurIPS 2022 · Apple Silicon MPS）**：
  - **SVFR (`wangzhiyaoo/SVFR`)**：基於 Stable Video Diffusion 的**統一時序視訊人臉修復框架**，支援盲人臉修復 (`0`)、黑白老片人臉上色 (`0,1`)、破損遮罩補全 (`0,1,2`)、滑動視窗時序重疊 (`overlap 4–12`) 與全畫面人臉自動裁切無縫貼回 (`--crop_face_region`)，徹底消除逐幀人臉閃爍；橋接腳本內建 **macOS ARM OpenCV `decord` 相容層**、啟動前依賴預檢與一鍵複製安裝指令。
  - **CodeFormer (`sczhou/CodeFormer`)**：Codebook Lookup Transformer 高保真盲人臉修復，提供保真權重 `w` (`0.00–1.00`)、`RetinaFace ResNet50 / YOLOv5l / YOLOv5n / Dlib` 偵測器、`--face_upsample`、`--bg_upsampler realesrgan`、`--only_center_face` 與 `--has_aligned`。
  - 支援**獨立人臉修復**（可關閉超分單獨執行）、**超分後自動接續人臉精修**（影片／靜態圖／動圖全支援），以及 2 組開箱即用跨系列疊加鏈：**`Real-ESRGAN 2x/4x → CodeFormer`** 與 **`SeedVR2 / ReCaVSR → SVFR 時序人臉擴散`**。
- **前置偽影消除與 FFmpeg DSP 濾鏡**：
  - 內建 **OmniDSP 去偽影與降噪引擎**（純淨室 FFmpeg DSP 濾鏡鏈：`deblock` 強去塊、`deband` 去色帶、`hqdn3d` 時空降噪與 `Lanczos + CAS` 實時銳化），可獨立執行或前置於任意超分模型前消除 H.264/MPEG 蚊噪與塊效應。
- **SVFI / RIFE 補幀引擎**：
  - 場景批次化 + 多核並行提速，內建轉場切鏡保護、動漫一拍二／一拍三抽幀去重與 `rifeUHDMode`。
- **內嵌免下載 2TO5.1 / 2TO7.1 AI 環繞聲升混 + AudioSR 48 kHz + FxSound DSP + MKVToolNix**：
  - 直接封裝於 `OmniScaleStudio.app/Contents/Resources/engines/surround_upmixer/`（開箱免另行下載），支援影視三軌（`Bandit v2` / `SFC-LoCoformer` / `DBS-TIGER`）與音樂六軌（`BS-RoFormer SW Fixed` / `Logic BS-RoFormer`）48kHz 無損去相關 5.1/7.1 混音。
  - **AudioSR (`haoheliu/versatile_audio_super_resolution`)**：48 kHz AI 音訊超分辨率（`basic` / `speech`、L/R 獨立保留立體聲、長片自動滑窗無縫交叉淡入拼接，Apple Silicon MPS 加速），可前置於 2TO5.1/7.1 或獨立執行。
  - **FxSound (`fxsound2/fxsound-app` `DfxDsp` macOS ARM 原生移植)**：免下載直接內建 App Core，完整提供 **5 大核心滑桿**（`Clarity` / `Ambience` / `Surround` / `Dynamic Boost` / `Bass Boost`）、**9 段圖形均衡器 (`60Hz–16kHz`)**、9 種原廠預設與 `-1.0 dBTP` 防削波限幅器。
  - **MKVToolNix (`mkvmerge` / `mkvpropedit`) 專業封裝核心**：自動偵測 Homebrew 或 `/Applications/MKVToolNix-*.app`，輸出 `.mkv` 時優先以 `mkvmerge` 無損封裝（原生保留 Dolby Vision `BlockAdditionMapping`、章節、ASS 字體附件與多聲軌語言/預設旗標；未安裝時無縫回退 FFmpeg）。
  - 支援與畫面超分**同步並行或列隊執行**；分離後的分軌（`speech.wav` / `music.wav` / `sfx.wav` 等）自動轉移至 `<檔名>_Stems/` 並即時刪除 `temp`。
  - 內建跨機自癒 Python 啟動器與零寫入 `.app` 快取機制（所有快取導向 `~/Library/Caches/OmniScaleStudio/`，完全相容 `/Applications` 唯讀與 macOS App Translocation）。

### 2. 原生 Swift SDR → HDR10 & 杜比視界轉換（整合 SDR2HDR Desktop）
完整移植 [helo060228/sdr2hdr-desktop](https://github.com/helo060228/sdr2hdr-desktop)（MIT 授權）核心演算法為原生編譯 Swift（[SDR2HDREngine.swift](Sources/OmniScaleCore/HDR/SDR2HDREngine.swift)），支援 **一體化直出（超分 + 補幀 + HDR10 + 5.1/7.1 零二次壓縮）** 與 **獨立單遍高速直轉**：
- **4 種內建 HDR10 風格（10-bit HEVC Main10 · PQ ST.2084 · BT.2020）**：
  - **影院均衡高光 (`balanced`)**：Gamma 2.2 線性 BT.709→BT.2020 等色度 49³ 四面體 3D LUT（235→1000 nit，推薦電影）。
  - **自適應高光 (`adaptive`)**：雙 49³ 3D LUT（`diffuse` + `specular`）結合區域高斯擴張與幀平均亮度 `maskedmerge` 實時混合，保護暖色膚色並突出夜景點光源。
  - **柔和暗室保護 (`natural`)**：BT.1886 (Gamma 2.4)、190→450 nit，全黑暗室護眼觀影。
  - **高對比動漫風格 (`vivid`)**：真 **49³ BT.709→BT.2020 3D LUT**（深黑腳部保黑 +16% 護膚色感知彩度增益 + `knee=0.52` 高光爆發，搭配 `accurate_rnd+full_chroma_int`，徹底消除暗部發灰）。
- **分場景自適應 SDR→HDR10 調校**：預設開啟 4 類場景自動切換（暗場夜景保護 / 暗底高光爆發 / 明亮白晝防過曝 / 標準均衡），直轉模式採高速 `scdet+signalstats` 切分合併、AI 分段模式直接讀取已解碼 PNG 做 `<10ms` 亮度探測（零額外解碼開銷）。
- **曲線微調與濾鏡**：支援自訂 Gamma (`2.00–2.50`)、漫反射基準 (`140–300 nit`)、目標峰值 (`400–1500 nit`)、前置 `deband` 與 `hqdn3d`，並自動寫入標準 HDR10 靜態元資料（`hevc_metadata` / `x265-params` Mastering Display & MaxCLL）。
- **杜比視界無損直剝 (Profile 7 / 8.1 → HDR10)**：自動偵測含 HDR10 相容層的杜比視界片源，以 `dovi_rpu=strip=1` 秒級零重編碼直剝 RPU、保留原生 10-bit HDR10 基礎層。
- **HDR10 / HDR10+ → Dolby Vision Profile 8.1 升級**（[DolbyVisionEncoder.swift](Sources/OmniScaleCore/HDR/DolbyVisionEncoder.swift)）：
  - 支援 **動態逐場景 L1 亮度分析**（以 320×180 10-bit PQ 高速掃描每場景實際 `min_pq` / `avg_pq` / `max_pq` 與 `MaxCLL`/`MaxFALL`）、**HDR10+ 1:1 動態直轉** 與 **極速靜態 Profile 8.1**，可切換 **CMv2.9 / CMv4.0** 與 Level 5 黑邊偏移。
  - 內建純 Swift 流式 32-byte **ISO-BMFF `dvcC` 原子注入器**（支援 64-bit `co64` 超大檔），MP4 直寫 `dvh1 + dvcC`、MKV 寫入標準 Matroska `BlockAdditionMapping` (`dv_profile=8`)，封裝後自動以 `ffprobe` 驗證點燈標頭；支援 **SDR → HDR10 → DV 8.1 同任務無損雙階串聯** 與已完成 HDR10 成品**一鍵接續轉 DV 8.1**。

### 3. 480p 賽璐珞抗發虛：分步管線 + 跨系列分段多模調度 + 嚴格 QC
- **兩階段分步管線（先畫質 QC OK，再補 FPS）**：
  - **Step 1（純畫質 QC 關卡）**：自動從全片挑選最具細節的 **15–60 秒** 代表片段，試跑時暫停 RIFE 補幀與 2TO5.1（提速 **2.5–3×**），專門量度 **賽璐珞黑線銳利度 (`celLineCrispness`)**、細節增益比、塊效應與色差；未達標則**免授權、只顯示頂部提示**自動升級模型與參數重跑，直到畫質達 QC OK。
  - **Step 2（補幀驗證關卡）**：畫質鎖定後直接重用已超分樣本跑 RIFE 流暢度檢測（免重跑超分），若有鬼影則自動收緊轉場閾值並開啟去重；480p 賽璐珞自動採用「先超分後補幀」+ `rifeUHDMode` 防止補幀糊線。
  - **Step 3（全片執行與自動清理）**：全片渲染前自動刪除 15–60 秒質檢暫存片段；輸出後再執行 EBU R128 音訊質檢評分（LUFS / True Peak / 動態範圍 / 環繞聲道活躍度）。
- **跨項目／跨系列多模混搭與分段智能調度**：
  - 支援 **跨系列全自動混搭 (`crossSeriesAutoMix`)**、**分段智能多模混合 (`celAnimeAdaptiveHybrid`)**、**賽璐珞三階重塑 (`OmniDSP → Real-CUGAN Pro 2x → Real-ESRGAN x4plus-anime 4x 超採樣`)**、**跨系列擴散鏈 (`OmniDSP → ReCaVSR 2x → ESRGAN 4x` / `RelayVSR → ESRGAN` / `ReCaVSR 2x → SLV SPAN 2x` / `Real-CUGAN Pro 2x → ReCaVSR 2x`)** 與 **跨系列人臉修復鏈 (`Real-ESRGAN → CodeFormer` / `SeedVR2 → SVFR` / `LTX IC-LoRA → CodeFormer`)** 等 16 種疊加鏈。
  - 每分段解碼後以 `<15 ms` CPU 採樣動態路由：**乾淨賽璐珞特寫段**直走極速單模（提速 2–3× 且保留原生黑線），**模糊／重壓縮／複雜水彩背景段**自動介入雙／三階跨系列重塑，並配合 3×3 窄核抗白邊 `celLineRestore` 與無壓縮 PNG 中間檔提速。

### 4. Topaz Video AI 接手模式（預設關閉 · Input / Output 接手 + 21 款模型識別 + 智能二次超分）
專為與 **Topaz Video AI 5.x / 6.x** 雙軟協作打造（[TopazAdvisorEngine.swift](Sources/OmniScaleCore/Analyzer/TopazAdvisorEngine.swift)），**預設保持關閉**（僅在手動切換時啟用）：
- **Input 接手（已過 Topaz 處理 → 交由 OmniScale 智能決定二次超分與後製）**：支援**從檔名自動識別**或**手動輸入簡稱／全稱**（涵蓋 `prob4`、`gcg5`、`rhea1`、`iris2`、`amq13`、`nyx3`、`slm`、`apo8`、`chf3`、`aion1`、`hyp1` 等 21 款 Topaz 模型）；依已用模型與實際畫質素質自動決定是否啟用二次超分（僅降噪/反交錯、低於 1080p、輸出偏軟或殘留塊噪時自動啟用；已達高質 4K 則預設不重複超分且仍允許手動開啟），並自動避開重複補幀與重複 HDR。
- **Output 接手（OmniScale 預淨化 → 輸出母帶交 Topaz 精修）**：由 OmniScale 先行執行 `bwdif` 反交錯、OmniDSP 去塊或選配 2x Real-CUGAN Pro 預放大，直出 **Apple ProRes 422 HQ 10-bit (`.mov`)** 或 **高碼率 10-bit HEVC (`.mkv`)** 母帶，並於輸出檔旁自動生成 `_Topaz調校建議.txt`。
- **完整 Topaz 調校參數建議引擎**：精準輸出主模型、Second Enhancement 疊加、**6 大滑桿數值**、`Recover Original Detail %`、`Add Grain` 與補幀建議，支援 UI 一鍵複製。

### 5. MKV 多聲軌全支援 + 統一八階評級 (`S / A+ / A / A- / B+ / B / B- / C`) + 5 區嚴格 QC
- **MKV 多聲軌管理與逐軌 EBU R128 DSP 診斷**：自動探測全部音訊軌（語言標籤、音軌名稱、聲道與碼率），並行逐軌計算 EBU R128 LUFS / True Peak / 動態範圍與八階評級；支援 4 種多聲軌封裝策略（保留全部多軌、僅升混選定軌＋保留其餘軌、全部 2.0 軌逐一升混 5.1/7.1、單一選定軌），多音軌片源自動選用 `.mkv` 無損封裝。
- **統一八階品質評級與格式封頂**：影片片源、Output QC 與音訊全面採用 `S ≥ 92 / A+ / A / A- / B+ / B / B- / C`；音訊 `S 級` 嚴格保留給真無損（`FLAC/TrueHD/PCM/DTS-HD MA`），有損格式（如 `DD 2.0`、`DD 5.1`、`E-AC-3`）與影片解析度（480p / 720p / 1080p / 4K）皆設合理封頂；片源評分同步計入 HEVC/AV1 編碼效率與 2D 動漫線稿銳度。
- **5 區多宮格 + 細節噪點一票否決 QC**：HD/4K 畫面採中央＋四象限 5 區原生裁切，偵測細節區 Immerkaer 蚊噪與 4 鄰域孤立噪點脈衝，搭配 Worst-2 尾部加權、來源基準快取並行提速與遞減收益早停。

### 6. 原生視覺對比、碼流除錯與離線質檢工作台（多視窗 A/B 對比 / video-compare / StreamEye / VMAF / MediaInfo / MPS）
內建 6 大互動分析分頁（[VisualCompareStreamEyeEngine.swift](Sources/OmniScaleCore/Analyzer/VisualCompareStreamEyeEngine.swift)、[CompareAndLogsView.swift](Sources/OmniScaleApp/Views/CompareAndLogsView.swift)）：
- **四槽同步 A/B 分割對比**：最多 4 槽（Slot A/B/C/D）並行時間軸對齊、Slot B 獨立時間偏移（±0.1s）、水平／垂直分割滑桿、A/B 閃爍切換（Flicker）、2×2 四格同步檢視、1x–8x 局部縮放與 4 格連動平移 (Pan)。
- **pixop/video-compare 風格**：4x 放大像素差異熱力圖（`blend=all_mode=difference`）＋一鍵啟動外部 `brew install video-compare` SDL2 60fps 視窗。
- **Elecard StreamEye 風格**：I（紅）/ P（藍）/ B（綠）逐幀位元分配長條圖（點擊任一幀即時跳轉）＋GOP 統計＋FFmpeg `codecview` 運動向量與可選 QP/宏塊覆蓋。
- **FFmpeg `libvmaf` / `SSIM` / `PSNR` + MediaInfo**：單次並行計算 VMAF（4K 自動切換 `vmaf_4k_v0.6.1`）、SSIM、PSNR 並評級；呼叫 `mediainfo --Output=JSON`（未安裝時無縫回退 `ffprobe`）呈現 HDR10/Dolby Vision/編碼參數與商業音訊格式。
- **騰訊雲 MPS 風格 100% 離線異常質檢**：單次掃描黑屏 (`blackdetect`)、靜幀卡頓 (`freezedetect`)、上下黑邊 (`cropdetect`，支援一鍵套用至 Dolby Vision Level 5 裁切) 與無聲段 (`silencedetect`)，點擊 `mm:ss` 事件即可跳轉 ICAT 檢視。

### 7. 原生 SwiftUI 6 大分類工作台 + Apple Silicon 極致效能與瘦身封裝
- **6 大分類滑動分頁與 Swift 原生控制中樞**：
  - 參數設定區重構為 **6 大分頁**（畫質 / 人臉 / LoRA、補幀 / HDR / DV、音訊 / 環繞 / EQ、質檢 / 封裝 / Topaz、**Swift 原生控制中樞**、全部展開），支援 SwiftUI `matchedGeometryEffect` 滑動膠囊分頁欄、觸控板橫向滑動手勢切換、`⌘1`–`⌘6` 快速鍵、實時作用中管線摘要條與引擎中心 5 向分類篩選。
  - 內建「關於 OmniScale Studio」與首次啟動歡迎頁開源防倒賣溫馨提示。
- **編碼效能與封裝瘦身**：
  - 預設 **Constrained VBR 可變碼率** + Apple VideoToolbox 10-bit HEVC 硬體編碼 + 完整保留多音軌、字幕與章節，進度條實時顯示 FPS 與預估剩餘時間 (ETA)。
  - 內建自動瘦身管線（移除 `librosa`/`matplotlib`/`scipy` 改用 `soundfile` + `soxr` + `torchaudio` 位元級精確 biquad/FFT、重複 667 MB 權重軟連結去重、2D+ 權重混合 FP16 無損感官封裝與 Mach-O 動態庫 `strip -x` / `lipo` ARM64 單架構瘦身），完整內嵌 6 組 AI 音訊模型的獨立 `.app` 僅 **1.15 GB (`1,148 MB`)**（AirDrop ZIP 僅 **889 MB**），而 GitHub 原始碼倉庫僅 **~2 MB**（0 個大檔）。

---

## CLI 快速使用範例（`omniscale-cli`）
```bash
# 智能分析片源畫質與多音軌評級
./OmniScaleStudio.app/Contents/MacOS/omniscale-cli analyze input.mkv

# 全自動分析並執行超分 + 補幀 + 5.1 環繞聲升混
./OmniScaleStudio.app/Contents/MacOS/omniscale-cli auto input.mp4

# 指定 LTX / RelayVSR + 多組 LoRA 權重 + CodeFormer 人臉修復 + AudioSR + FxSound
./OmniScaleStudio.app/Contents/MacOS/omniscale-cli auto input.mp4 \
  --engine ltx \
  --lora /path/to/ic_lora.safetensors:0.85 \
  --face-restore codeformer --codeformer-w 0.65 \
  --audiosr basic --fxsound movies
```

---

## 從原始碼建置（適合 GitHub 開發與發布）

### 系統需求
- macOS 14.0+ (Apple Silicon ARM64: M1 / M2 / M3 / M4 及後續 M 系列)
- Xcode 15+ / Swift 5.9+
- FFmpeg (`brew install ffmpeg`)
- （選用）MKVToolNix（`brew install mkvtoolnix` 或 `/Applications/MKVToolNix-*.app`）
- Python 3.9+（供內嵌 2TO5.1 / 2TO7.1 與 MPS 橋接腳本使用）

### 建置與封裝指令
```bash
# 1. （從 GitHub clone 後）一鍵下載 2TO5.1/2TO7.1 權重並建立 .venv
chmod +x Scripts/download_surround_models.sh Scripts/build_app_bundle.sh
./Scripts/download_surround_models.sh

# 2. 編譯並封裝完整自包含 OmniScaleStudio.app（1,148 MB，ZIP 889 MB，免下載內嵌 2TO5.1/7.1）
./Scripts/build_app_bundle.sh

# （選用）僅產出 ~2.8 MB 程式碼熱更新包（目標 Mac 已有 .app 時可秒傳覆蓋主程式與腳本，保留內嵌模型）
./Scripts/build_app_bundle.sh --patch

# （選用）僅打包輕量版（GitHub Actions CI 專用，不含 .venv 與大型音訊權重）
./Scripts/build_app_bundle.sh --lite

# 3. 執行單元測試（25 項核心測試）
swift test
```

### 跨 Mac 傳輸（AirDrop）後首次啟動
```bash
mv ~/Downloads/OmniScaleStudio.app /Applications/
xattr -dr com.apple.quarantine /Applications/OmniScaleStudio.app
```
若透過 `OmniScaleStudio-CodePatch.zip`（~2.8 MB）熱更新既有 `.app`：
```bash
sh ~/Downloads/OmniScaleStudio-CodePatch/apply_patch.command
```

---

## 開發聲明與授權條款
- **AI 輔助生成聲明**：本專案包含由 **Google Antigravity** 輔助生成與整合之程式碼、腳本及說明文件。
- **開源授權**：本專案採用 **GNU Affero General Public License v3.0 (AGPL-3.0)** 授權（見 [LICENSE](LICENSE)），於 GitHub 永久免費開源；若閣下付費購得請即刻退貨並舉報賣家。各整合開源專案與模型權重之原始授權與出處詳見 [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md)。
