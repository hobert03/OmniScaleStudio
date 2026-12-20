import Foundation

public enum UpscaleEngine: String, Codable, CaseIterable, Identifiable, Sendable {
    case realCUGAN = "Real-CUGAN (B站)"
    case snowLeopardVision = "SLV 雪豹視覺 (SPAN)"
    case recaVSR = "ReCaVSR (Wan2.2 循環流式擴散)"
    case relayVSR = "RelayVSR (稀疏關鍵幀接力擴散)"
    case ltx = "LTX (Lightricks 空間超分 / IC-LoRA)"
    case flashVSR = "FlashVSR+ (實時擴散)"
    case seedVR2 = "SeedVR2 (擴散修復)"
    case realESRGAN = "Real-ESRGAN"
    case waifu2x = "Waifu2x"
    case omniDSP = "OmniDSP 去偽影 (FFmpeg)"
    case pytorchMPS = "PyTorch MPS (.pth)"
    case none = "停用超分"

    public var id: String { rawValue }

    public var shortDescription: String {
        switch self {
        case .realCUGAN: return "B站開源二次元超分，保留線條銳利且極省記憶體"
        case .snowLeopardVision: return "SLV 雪豹視覺核心架構 (NomosUni SPAN / AnimeJaNai SPAN / RealPLKSR · CoreML/MPS 極速不發虛)"
        case .recaVSR: return "USTC ReCaVSR 一步流式擴散 (Wan2.2 TI2V-5B · 循環潛變量 Recycled Latents + 層級緩存路由 + FlashDecoder)"
        case .relayVSR: return "USTC RelayVSR (ICLR 2027 · 稀疏關鍵幀接力擴散：蒸餾 Wan 生成稀疏錨點 + 輕量雙記憶 Transformer 全幀重建)"
        case .ltx: return "Lightricks LTX-2/2.5 & LTX-Video 空間超分與 IC-LoRA 細節再生 (支援 Pixel Spatial Upscaler / DFR / 多組 LoRA 掛載)"
        case .flashVSR: return "OpenImagingLab FlashVSR+ 一步流式擴散影片超分 (Turbo/Base/v1 · 小波色彩還原)"
        case .seedVR2: return "字節跳動一步擴散 Transformer (3B/7B · GGUF/FP8)，極致修復嚴重模糊/老舊實拍與影片細節"
        case .waifu2x: return "經典動漫/插畫降噪超分，CUnet 修復嚴重壓縮噪點極佳"
        case .realESRGAN: return "通用實拍/3D/影片紋理重建，x4plus-anime 480p 老番黑線強重建"
        case .omniDSP: return "內建純淨室 FFmpeg DSP 濾鏡鏈（去壓縮塊 deblock / 去色帶 deband / 時空降噪 hqdn3d / Lanczos + CAS 銳化，Apple Silicon 零依賴高速執行）"
        case .pytorchMPS: return "Apple Metal MPS 原生載入 B站網盤 .pth 權重檔"
        case .none: return "僅進行補幀、人臉修復、DSP 降噪或轉碼，不放大解析度"
        }
    }
}

// MARK: - SLV (SnowLeopard-Vision) Settings

public enum SLVModelPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case nomosUniSPAN4x = "4x_NomosUni_span_multijpg"
    case nomosUniSPAN2x = "2x_NomosUni_span_multijpg"
    case animeJaNaiSPAN4x = "4x_AnimeJaNai_V3_SPAN"
    case realPLKSR4x = "4x_RealPLKSR_Dysample"
    case customWeight = "custom_slv_weight"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .nomosUniSPAN4x: return "SLV 4x NomosUni SPAN (極速抗壓縮 · 480p→1920p 不發虛首選)"
        case .nomosUniSPAN2x: return "SLV 2x NomosUni SPAN (輕量高保真 2x)"
        case .animeJaNaiSPAN4x: return "SLV 4x AnimeJaNai V3 SPAN (老番動漫銳利線稿專用)"
        case .realPLKSR4x: return "SLV 4x RealPLKSR (高階材質與自然細節重建)"
        case .customWeight: return "自訂匯入 SLV 模型 (.onnx / .pth / .safetensors)"
        }
    }

    public var nativeScale: Int {
        self == .nomosUniSPAN2x ? 2 : 4
    }
}

public struct SLVSettings: Codable, Sendable, Equatable {
    public var model: SLVModelPreset
    public var useCoreMLONNX: Bool             // Prefer CoreML Execution Provider for .onnx on Apple Silicon
    public var halfPrecisionFP16: Bool
    public var customWeightPath: String?

    public init(
        model: SLVModelPreset = .nomosUniSPAN4x,
        useCoreMLONNX: Bool = true,
        halfPrecisionFP16: Bool = true,
        customWeightPath: String? = nil
    ) {
        self.model = model
        self.useCoreMLONNX = useCoreMLONNX
        self.halfPrecisionFP16 = halfPrecisionFP16
        self.customWeightPath = customWeightPath
    }
}

// MARK: - ReCaVSR (USTC Wan2.2 One-Step Streaming Diffusion with Recycled Latents & FlashDecoder)

public enum ReCaVSRDecoderMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case flashDecoder = "flash_decoder"
    case stockVAE = "stock_vae"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .flashDecoder: return "FlashDecoder (LR 條件極速流式解碼 · 省 60% 記憶體推薦)"
        case .stockVAE: return "原版 Wan2.2 VAE (最高靜態紋理細節 · 較吃記憶體)"
        }
    }
}

public enum ReCaVSRCacheBudget: String, Codable, CaseIterable, Identifiable, Sendable {
    case lowMemory = "low_memory"
    case balanced = "balanced"
    case highConsistency = "high_consistency"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .lowMemory: return "極省記憶體緩存路由 (8GB M1/M2 專用)"
        case .balanced: return "均衡層級緩存路由 (16GB M4 推薦)"
        case .highConsistency: return "長時序錨點緩存路由 (24GB+ 最佳連貫性)"
        }
    }
}

public struct ReCaVSRSettings: Codable, Sendable, Equatable {
    public var decoderMode: ReCaVSRDecoderMode
    public var cacheBudget: ReCaVSRCacheBudget
    public var blockFrames: Int                // Streaming rolling block size (4, 8, 12, 16)
    public var recycledLatents: Bool           // Recycled SR latents recurrent temporal conditioning
    public var useFP16: Bool                   // Apple Silicon MPS FP16 + generic SDPA attention
    public var colorFix: Bool                  // Wavelet / LAB color alignment
    public var customWeightsDir: String?

    public init(
        decoderMode: ReCaVSRDecoderMode = .flashDecoder,
        cacheBudget: ReCaVSRCacheBudget = .balanced,
        blockFrames: Int = 8,
        recycledLatents: Bool = true,
        useFP16: Bool = true,
        colorFix: Bool = true,
        customWeightsDir: String? = nil
    ) {
        self.decoderMode = decoderMode
        self.cacheBudget = cacheBudget
        self.blockFrames = max(4, min(21, blockFrames))
        self.recycledLatents = recycledLatents
        self.useFP16 = useFP16
        self.colorFix = colorFix
        self.customWeightsDir = customWeightsDir
    }
}

// MARK: - FlashVSR / FlashVSR+ (OpenImagingLab) Settings

public enum FlashVSRPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case turbo = "turbo"
    case base = "base"
    case v1 = "v1"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .turbo: return "FlashVSR+ Turbo (實時一步流式擴散 · 最快)"
        case .base: return "FlashVSR+ Base (最高結構與紋理還原品質)"
        case .v1: return "FlashVSR v1.1 (經典穩定權重)"
        }
    }
}

public struct FlashVSRSettings: Codable, Sendable, Equatable {
    public var preset: FlashVSRPreset
    public var temporalCompression: Int        // 4 (fast) | 2 (high motion) | 1 (max motion precision)
    public var colorFix: Bool                  // Low-frequency wavelet color fix
    public var decodeEvery: Int                // Streaming chunk frames to prevent OOM (e.g. 24/32)
    public var customWeightsDir: String?

    public init(
        preset: FlashVSRPreset = .turbo,
        temporalCompression: Int = 4,
        colorFix: Bool = true,
        decodeEvery: Int = 24,
        customWeightsDir: String? = nil
    ) {
        self.preset = preset
        self.temporalCompression = [1, 2, 4].contains(temporalCompression) ? temporalCompression : 4
        self.colorFix = colorFix
        self.decodeEvery = max(8, decodeEvery)
        self.customWeightsDir = customWeightsDir
    }
}

// MARK: - OmniDSP Artifact Reduction & Temporal Denoise (Clean-Room FFmpeg DSP Engine)

public enum OmniDSPEffectMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case artifactReductionAndSuperRes = "ar_and_sr"
    case artifactReductionOnly = "artifact_reduction"
    case denoiseHigh = "denoise_high"
    case superResolutionOnly = "super_resolution"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .artifactReductionAndSuperRes: return "OmniDSP 去塊 + 銳化放大複合 (Deblock → Lanczos/CAS)"
        case .artifactReductionOnly: return "OmniDSP 壓縮偽影消除 (Deblock/Deband · 1x 去塊去蚊噪)"
        case .denoiseHigh: return "OmniDSP 高階時空降噪 (hqdn3d · 1x)"
        case .superResolutionOnly: return "OmniDSP 實時銳化放大 (Lanczos + CAS · 2x/4x)"
        }
    }
}

public struct OmniDSPSettings: Codable, Sendable, Equatable {
    public var preFilterEnabled: Bool          // Run FFmpeg DSP Deblock / Denoise as a pre-stage before ANY upscaler!
    public var effectMode: OmniDSPEffectMode
    public var artifactReductionLevel: Int     // 0 = Conservative (weak deblock), 1 = Aggressive (strong deblock + deband)
    public var strength: Double                // 0.0 ... 1.0 (CAS + unsharp sharpening strength)
    public var denoiseStrength: Double         // 0.0 ... 1.0 (hqdn3d temporal-spatial denoise strength)

    public init(
        preFilterEnabled: Bool = false,
        effectMode: OmniDSPEffectMode = .artifactReductionAndSuperRes,
        artifactReductionLevel: Int = 1,
        strength: Double = 0.65,
        denoiseStrength: Double = 0.35
    ) {
        self.preFilterEnabled = preFilterEnabled
        self.effectMode = effectMode
        self.artifactReductionLevel = min(1, max(0, artifactReductionLevel))
        self.strength = min(1.0, max(0.0, strength))
        self.denoiseStrength = min(1.0, max(0.0, denoiseStrength))
    }

    /// Pure FFmpeg DSP filter graph (deblock + deband + hqdn3d) for Artifact Reduction + Temporal Denoise pre-pass.
    public var macOSPreFilterGraph: String? {
        guard preFilterEnabled else { return nil }
        var parts: [String] = []
        if artifactReductionLevel >= 1 {
            parts.append("deblock=filter=strong:block=8:alpha=0.12:beta=0.06")
            parts.append("deband=1thr=0.02:2thr=0.02:3thr=0.02:blur=1")
        } else {
            parts.append("deblock=filter=weak:block=8")
        }
        if denoiseStrength > 0.05 {
            let luma = String(format: "%.2f", denoiseStrength * 4.5)
            let chroma = String(format: "%.2f", denoiseStrength * 3.2)
            let temp = String(format: "%.2f", denoiseStrength * 5.0)
            parts.append("hqdn3d=\(luma):\(chroma):\(temp):\(temp)")
        }
        return parts.isEmpty ? nil : parts.joined(separator: ",")
    }
}

public enum SeedVR2Model: String, Codable, CaseIterable, Identifiable, Sendable {
    case dit3BQ4 = "seedvr2_ema_3b-Q4_K_M.gguf"
    case dit3BFP8 = "seedvr2_ema_3b_fp8_e4m3fn.safetensors"
    case dit3BFP16 = "seedvr2_ema_3b_fp16.safetensors"
    case dit7BQ4 = "seedvr2_ema_7b-Q4_K_M.gguf"
    case dit7BFP8 = "seedvr2_ema_7b_fp8_e4m3fn.safetensors"
    case dit7BSharpFP16 = "seedvr2_ema_7b_sharp_fp16.safetensors"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .dit3BQ4: return "SeedVR2 3B GGUF Q4_K_M (最省記憶體 · Apple Silicon 8–16GB 首選)"
        case .dit3BFP8: return "SeedVR2 3B FP8 (高速均衡 · 建議 16GB+)"
        case .dit3BFP16: return "SeedVR2 3B FP16 (高保真無損權重 · 建議 16–24GB+)"
        case .dit7BQ4: return "SeedVR2 7B GGUF Q4_K_M (電影級細節重建 · 建議 16–24GB+)"
        case .dit7BFP8: return "SeedVR2 7B FP8 (高階修復 · 建議 24GB+)"
        case .dit7BSharpFP16: return "SeedVR2 7B Sharp FP16 (極致銳化母帶 · 建議 32GB+)"
        }
    }

    public var recommendedMinMemoryGB: Int {
        switch self {
        case .dit3BQ4: return 8
        case .dit3BFP8: return 16
        case .dit3BFP16, .dit7BQ4: return 16
        case .dit7BFP8: return 24
        case .dit7BSharpFP16: return 32
        }
    }
}

public enum SeedVR2ColorCorrection: String, Codable, CaseIterable, Identifiable, Sendable {
    case lab = "lab"
    case wavelet = "wavelet"
    case hsv = "hsv"
    case adain = "adain"
    case none = "none"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .lab: return "LAB 感知色彩對齊 (推薦 · 最忠實還原膚色)"
        case .wavelet: return "Wavelet 小波色彩校正 (保留高頻細節)"
        case .hsv: return "HSV 飽和度匹配"
        case .adain: return "AdaIN 風格統計對齊"
        case .none: return "關閉色彩校正"
        }
    }
}

public struct SeedVR2Settings: Codable, Sendable, Equatable {
    public var model: SeedVR2Model
    public var targetResolution: Int                 // Shortest edge: 720 / 1080 / 1440 / 2160
    public var batchSize: Int                        // Causal 3D VAE rule: 4n + 1 (1, 5, 9, 13, 21)
    public var colorCorrection: SeedVR2ColorCorrection
    public var vaeTiling: Bool                       // Essential for Apple Silicon low unified memory
    public var blockSwapCount: Int                   // 0 for Apple unified memory; >0 for offloading
    public var seed: Int
    public var customWeightsDir: String?

    public init(
        model: SeedVR2Model = .dit3BQ4,
        targetResolution: Int = 1080,
        batchSize: Int = 1,
        colorCorrection: SeedVR2ColorCorrection = .lab,
        vaeTiling: Bool = true,
        blockSwapCount: Int = 0,
        seed: Int = 42,
        customWeightsDir: String? = nil
    ) {
        self.model = model
        self.targetResolution = targetResolution
        self.batchSize = Self.normalizeBatchSize(batchSize)
        self.colorCorrection = colorCorrection
        self.vaeTiling = vaeTiling
        self.blockSwapCount = blockSwapCount
        self.seed = seed
        self.customWeightsDir = customWeightsDir
    }

    /// SeedVR2 causal temporal VAE requires batch_size = 4n + 1 (e.g. 1, 5, 9, 13, 21).
    public static func normalizeBatchSize(_ value: Int) -> Int {
        guard value > 1 else { return 1 }
        let n = max(1, Int((Double(value - 1) / 4.0).rounded()))
        return min(33, 4 * n + 1)
    }
}

public enum ModelStackPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case none = "單模型直出 (無疊加)"
    case crossSeriesAutoMix = "跨系列全自動混搭：依片段自動跨 Real-CUGAN / ESRGAN / SLV / OmniDSP / ReCaVSR / FlashVSR+ / SeedVR2 調度"
    case celAnimeAdaptiveHybrid = "分段智能多模混合：乾淨特寫段→極速單模 / 糊噪複雜段→跨系列多模疊加 (480p 賽璐珞推薦)"
    case celAnimeTripleRestore = "賽璐珞三階重塑：OmniDSP 去塊 → Real-CUGAN Pro 2x → Real-ESRGAN x4plus-anime 4x 超採樣 (終極抗發虛)"
    case recaVSRThenESRGANAnime = "跨系列賽璐珞擴散鏈：OmniDSP 去塊 → ReCaVSR 流式擴散 2x → Real-ESRGAN x4plus-anime 4x 超採樣收邊"
    case recaVSRThenSLVSpan = "跨系列雙劍合璧：ReCaVSR (FlashDecoder 2x 擴散再生) → SLV SPAN 2x 銳利線稿/材質收邊"
    case cuganProThenReCaVSR = "跨系列老番再生：B站 Real-CUGAN Pro 2x 淨化 → USTC ReCaVSR 流式擴散 2x 細節重建"
    case waifuDenoiseThenESRGANAnime = "雙模型疊加：Waifu2x CUnet 1x 去塊 → Real-ESRGAN x4plus-anime 4x (480p 老番強抗發虛)"
    case cuganProThenESRGANSuperSample = "雙模型超採樣疊加：Real-CUGAN Pro 2x 淨化 → Real-ESRGAN x4plus-anime 4x → 4x 超採樣銳化"
    case cuganProCascade = "雙階級聯：Real-CUGAN Pro 2x 降噪 → Real-CUGAN Pro 2x 無降噪 (高保真動漫)"
    case waifuDenoiseThenSeedVR2 = "雙模型擴散疊加：Waifu2x CUnet 1x 預降噪 → SeedVR2 擴散紋理重建 (老片/實拍)"
    case omniDSPThenSLV = "雙模型疊加：OmniDSP 去塊降噪 → SLV NomosUni SPAN 4x (極速抗發虛)"
    case omniDSPThenFlashVSR = "雙模型流式擴散：OmniDSP 去塊 → FlashVSR+ Turbo 4x (實時電影修復)"
    case realesrganThenCodeFormer = "跨系列實拍人臉鏈：Real-ESRGAN 2x/4x → CodeFormer 碼本臉部精修 (電視劇/人像推薦)"
    case seedvr2ThenSVFR = "電影級時序人臉鏈：SeedVR2 / ReCaVSR → SVFR 統一時序人臉擴散 (老電影零閃爍人臉)"
    case relayVSRThenESRGANAnime = "跨系列接力超分鏈：RelayVSR 稀疏關鍵幀擴散 → Real-ESRGAN 黑線收邊 (高速高質)"
    case ltxICLoRAThenCodeFormer = "電影質感人像鏈：LTX IC-LoRA 空間超分精修 → CodeFormer / SVFR 人臉精修"

    public var id: String { rawValue }

    public var shortLabel: String {
        switch self {
        case .none: return "單模型"
        case .crossSeriesAutoMix: return "跨系列全自動混搭 (Cross-Series)"
        case .celAnimeAdaptiveHybrid: return "分段智能多模混合 (Cel-Adaptive)"
        case .celAnimeTripleRestore: return "OmniDSP + CUGAN Pro 2x + ESRGAN 賽璐珞三階"
        case .recaVSRThenESRGANAnime: return "OmniDSP + ReCaVSR 擴散 + ESRGAN 黑線重塑"
        case .recaVSRThenSLVSpan: return "ReCaVSR 擴散 + SLV SPAN 銳利收邊"
        case .cuganProThenReCaVSR: return "Real-CUGAN Pro 2x + ReCaVSR 流式擴散"
        case .waifuDenoiseThenESRGANAnime: return "Waifu2x 1x + ESRGAN x4plus-anime"
        case .cuganProThenESRGANSuperSample: return "Real-CUGAN Pro 2x + ESRGAN 超採樣"
        case .cuganProCascade: return "Real-CUGAN Pro 2x→2x 級聯"
        case .waifuDenoiseThenSeedVR2: return "Waifu2x 1x + SeedVR2 擴散"
        case .omniDSPThenSLV: return "OmniDSP 去塊 + SLV SPAN 4x"
        case .omniDSPThenFlashVSR: return "OmniDSP 去塊 + FlashVSR+ Turbo"
        case .realesrganThenCodeFormer: return "Real-ESRGAN + CodeFormer 人臉碼本精修"
        case .seedvr2ThenSVFR: return "SeedVR2/ReCaVSR + SVFR 時序人臉擴散"
        case .relayVSRThenESRGANAnime: return "RelayVSR 接力擴散 + ESRGAN 黑線收邊"
        case .ltxICLoRAThenCodeFormer: return "LTX IC-LoRA 空間精修 + CodeFormer 人臉"
        }
    }
}

public enum UpscaleSharpnessMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case natural = "自然保真 (關閉額外銳化)"
    case animeLineCrisp = "動漫線條銳化 (CAS 抗發虛 · 480p 老番推薦)"
    case celLineRestore = "賽璐珞黑線重塑 (抗白邊窄核 CAS + 線稿收緊 + 輕量去色帶)"
    case strongRestore = "強力去模糊修復 (高強度 CAS + 輪廓收緊)"

    public var id: String { rawValue }

    /// FFmpeg halo-free Contrast Adaptive Sharpening + subtle luma edge tightening filter string.
    public var ffmpegFilter: String? {
        switch self {
        case .natural:
            return nil
        case .animeLineCrisp:
            return "cas=strength=0.45,unsharp=5:5:0.35:5:5:0.0"
        case .celLineRestore:
            // 3x3 narrow kernel tightens 480p cel ink lines without creating white halo ringing, plus light deband for flat cel paint
            return "deband=1thr=0.015:2thr=0.015:3thr=0.015:blur=1,cas=strength=0.58,unsharp=3:3:0.48:3:3:0.0"
        case .strongRestore:
            return "cas=strength=0.72,unsharp=5:5:0.65:5:5:0.0"
        }
    }
}

public enum RealCUGANModel: String, Codable, CaseIterable, Identifiable, Sendable {
    case modelsSE = "models-se"
    case modelsPro = "models-pro"
    case modelsNose = "models-nose"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .modelsSE: return "Real-CUGAN SE (標準均衡版 · 支援 2x/3x/4x)"
        case .modelsPro: return "Real-CUGAN Pro (專業銳化版 · 支援 2x/3x)"
        case .modelsNose: return "Real-CUGAN No-SE (輕量極速版 · 2x)"
        }
    }
}

public enum RealCUGANDenoise: Int, Codable, CaseIterable, Identifiable, Sendable {
    case noDenoise = -1
    case conservative = 0
    case denoise1x = 1
    case denoise2x = 2
    case denoise3x = 3

    public var id: Int { rawValue }

    public var displayName: String {
        switch self {
        case .noDenoise: return "不降噪 (-1 · 保留原生紋理)"
        case .conservative: return "保守版 (0 · 防止過度塗抹)"
        case .denoise1x: return "輕度降噪 (1x)"
        case .denoise2x: return "中度降噪 (2x)"
        case .denoise3x: return "強力降噪 (3x · 去壓縮塊效應)"
        }
    }
}

public enum Waifu2xModel: String, Codable, CaseIterable, Identifiable, Sendable {
    case cunet = "models-cunet"
    case upconv7Anime = "models-upconv_7_anime_style_art_rgb"
    case upconv7Photo = "models-upconv_7_photo"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .cunet: return "CUnet (最高品質 · 動漫/插畫)"
        case .upconv7Anime: return "UpConv7 Anime (高速動漫)"
        case .upconv7Photo: return "UpConv7 Photo (實拍照片)"
        }
    }
}

public enum RealESRGANModel: String, Codable, CaseIterable, Identifiable, Sendable {
    case animeVideoV3 = "realesr-animevideov3"
    case x4plusAnime = "realesrgan-x4plus-anime"
    case x4plus = "realesrgan-x4plus"
    case netX4plus = "realesrnet-x4plus"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .animeVideoV3: return "AnimeVideo v3 (極速動漫影片 2x/3x/4x)"
        case .x4plusAnime: return "x4plus-anime (高品質動漫 4x)"
        case .x4plus: return "x4plus (實拍與 3D 紋理重建 4x)"
        case .netX4plus: return "RealESRNet x4plus (溫和保真 4x)"
        }
    }
}

public enum InterpolationEngine: String, Codable, CaseIterable, Identifiable, Sendable {
    case rife = "RIFE (SVFI 補幀)"
    case none = "停用補幀"

    public var id: String { rawValue }
}

public enum RIFEModel: String, Codable, CaseIterable, Identifiable, Sendable {
    case rifeV46 = "rife-v4.6"
    case rifeV4 = "rife-v4"
    case rifeAnime = "rife-anime"
    case rifeHD = "rife-HD"
    case rifeUHD = "rife-UHD"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .rifeV46: return "RIFE v4.6 (推薦 · 動漫與實拍全能)"
        case .rifeV4: return "RIFE v4 (經典流暢)"
        case .rifeAnime: return "RIFE Anime (二次元專用)"
        case .rifeHD: return "RIFE HD (高清大動態)"
        case .rifeUHD: return "RIFE UHD (4K 專用低顯存)"
        }
    }
}

public enum PipelineOrder: String, Codable, CaseIterable, Identifiable, Sendable {
    case interpolateThenUpscale = "先補幀後超分 (省記憶體 / 更快)"
    case upscaleThenInterpolate = "先超分後補幀 (低清源畫質更佳)"

    public var id: String { rawValue }
}

public enum VideoEncoder: String, Codable, CaseIterable, Identifiable, Sendable {
    case hevcVideoToolbox = "hevc_videotoolbox"
    case h264VideoToolbox = "h264_videotoolbox"
    case libx265 = "libx265"
    case libx264 = "libx264"
    case prores = "prores_ks"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .hevcVideoToolbox: return "Apple HEVC 硬體編碼 (H.265 · 最快)"
        case .h264VideoToolbox: return "Apple H.264 硬體編碼 (相容性最佳)"
        case .libx265: return "x265 軟體編碼 (高壓縮比)"
        case .libx264: return "x264 軟體編碼 (通用標準)"
        case .prores: return "Apple ProRes 422 HQ (剪輯母帶)"
        }
    }
}

public enum OutputContainer: String, Codable, CaseIterable, Identifiable, Sendable {
    case mp4 = "mp4"
    case mkv = "mkv"
    case mov = "mov"
    case gif = "gif"
    case webp = "webp"
    case png = "png"
    case flac = "flac"

    public var id: String { rawValue }

    public var displayName: String {
        rawValue.uppercased()
    }
}

// MARK: - 2TO5.1 / 2TO7.1 Surround Audio Upmix Settings

public enum SurroundChannelLayout: Int, Codable, CaseIterable, Identifiable, Sendable {
    case surround51 = 5
    case surround71 = 7

    public var id: Int { rawValue }

    public var displayName: String {
        switch self {
        case .surround51: return "5.1 環繞聲 (FL/FR/FC/LFE/BL/BR)"
        case .surround71: return "7.1 環繞聲 (FL/FR/FC/LFE/BL/BR/SL/SR)"
        }
    }

    public var shortLabel: String {
        self == .surround51 ? "5.1" : "7.1"
    }
}

public enum SurroundSourceMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case cinematic = "cinematic"
    case music = "music"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .cinematic: return "影視劇三軌分離 (對白 / 音樂 / 音效)"
        case .music: return "音樂六軌分離 (人聲 / 低音 / 鼓 / 吉他 / 鋼琴 / 其他)"
        }
    }
}

public enum SurroundSeparationModel: String, Codable, CaseIterable, Identifiable, Sendable {
    case banditV2DnR = "bandit_v2_multi.ckpt"
    case dbsTigerDnR = "dbs_tiger_dnr.safetensors"
    case sfcLocoformerDnR = "sfc_locoformer_medium_dnr.pth"
    case bsRoformerSW = "BS-Rofo-SW-Fixed.ckpt"
    case logicBSRoformer = "logic_bs_roformer.ckpt"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .banditV2DnR: return "Bandit v2 DnR (影視多語言 · 中文對白分離最強)"
        case .dbsTigerDnR: return "DBS-TIGER DnR (影視超輕量 4MB · 同步執行極速)"
        case .sfcLocoformerDnR: return "SFC-LoCoformer Medium DnR (影視品質最強 · 非商用)"
        case .bsRoformerSW: return "BS-RoFormer SW Fixed (音樂六軌品質最強)"
        case .logicBSRoformer: return "Logic BS-RoFormer (音樂六軌備選)"
        }
    }

    public var sourceMode: SurroundSourceMode {
        switch self {
        case .banditV2DnR, .dbsTigerDnR, .sfcLocoformerDnR: return .cinematic
        case .bsRoformerSW, .logicBSRoformer: return .music
        }
    }

    public var separatorType: String {
        switch self {
        case .banditV2DnR: return "bandit_v2"
        case .dbsTigerDnR: return "dbs_tiger"
        case .sfcLocoformerDnR: return "sfc_locoformer"
        case .bsRoformerSW, .logicBSRoformer: return "bs_roformer"
        }
    }

    public var configFile: String {
        switch self {
        case .banditV2DnR: return "bandit_v2_multi_config.yaml"
        case .dbsTigerDnR: return "dbs_tiger_dnr_config.yaml"
        case .sfcLocoformerDnR: return "sfc_locoformer_dnr_config.yaml"
        case .bsRoformerSW: return "BS-Rofo-SW-Fixed.yaml"
        case .logicBSRoformer: return "logic_pro_config_v1.yaml"
        }
    }

    public var extractInstrumental: Bool {
        sourceMode == .music
    }
}

public enum SurroundExecutionMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case concurrentWithVideo = "與超分同步並行執行 (最快)"
    case sequentialInPipeline = "列隊依序執行 (先超分後升混 · 最省記憶體)"

    public var id: String { rawValue }
}

public enum SurroundHardwareDevice: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto = "auto"
    case mps = "mps"
    case cpu = "cpu"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto: return "智能調度 (同步時 CPU 防搶 GPU / 獨立時 MPS)"
        case .mps: return "Apple Silicon MPS GPU 加速"
        case .cpu: return "CPU 推論 (與 Metal/Vulkan 超分零衝突)"
        }
    }
}

public enum SurroundAudioCodec: String, Codable, CaseIterable, Identifiable, Sendable {
    case flac = "flac"
    case eac3 = "eac3"
    case ac3 = "ac3"
    case aac = "aac"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .flac: return "FLAC 48kHz 無損 (原版參考級 · 推薦用於純音訊/MKV)"
        case .eac3: return "Dolby Digital Plus E-AC-3 (640kbps · MP4/電視相容)"
        case .ac3: return "Dolby Digital AC-3 (640kbps · 5.1 功放相容)"
        case .aac: return "AAC 多聲道 (512kbps · 通用相容)"
        }
    }
}

public enum MultiAudioTrackMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case keepAllTracks = "保留全部多聲軌 (MKV 推薦 · 粵/國/日/評論軌無損直拷)"
    case upmixSelectedKeepOthers = "僅升混選定聲軌 + 其餘聲軌無損保留"
    case upmixAllStereoTracks = "全部 2.0 聲軌逐一 AI 升混 5.1/7.1 (MKV 多語全環繞)"
    case selectedTrackOnly = "僅輸出單一選定聲軌"

    public var id: String { rawValue }
}

public struct SurroundAudioSettings: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var targetChannels: SurroundChannelLayout
    public var sourceMode: SurroundSourceMode
    public var model: SurroundSeparationModel
    public var executionMode: SurroundExecutionMode
    public var hardwareDevice: SurroundHardwareDevice
    public var outputCodec: SurroundAudioCodec
    public var keepOriginalAudioTrack: Bool
    public var memorySafeFFmpegMix: Bool
    public var exportSeparatedStems: Bool
    public var multiAudioMode: MultiAudioTrackMode
    public var selectedAudioTrackIndex: Int       // 0-based audio ordinal (ffmpeg 0:a:N)

    public init(
        enabled: Bool = false,
        targetChannels: SurroundChannelLayout = .surround51,
        sourceMode: SurroundSourceMode = .cinematic,
        model: SurroundSeparationModel = .dbsTigerDnR,
        executionMode: SurroundExecutionMode = .concurrentWithVideo,
        hardwareDevice: SurroundHardwareDevice = .auto,
        outputCodec: SurroundAudioCodec = .flac,
        keepOriginalAudioTrack: Bool = true,
        memorySafeFFmpegMix: Bool = true,
        exportSeparatedStems: Bool = true,
        multiAudioMode: MultiAudioTrackMode = .keepAllTracks,
        selectedAudioTrackIndex: Int = 0
    ) {
        self.enabled = enabled
        self.targetChannels = targetChannels
        self.sourceMode = sourceMode
        self.model = model
        self.executionMode = executionMode
        self.hardwareDevice = hardwareDevice
        self.outputCodec = outputCodec
        self.keepOriginalAudioTrack = keepOriginalAudioTrack
        self.memorySafeFFmpegMix = memorySafeFFmpegMix
        self.exportSeparatedStems = exportSeparatedStems
        self.multiAudioMode = multiAudioMode
        self.selectedAudioTrackIndex = max(0, selectedAudioTrackIndex)
    }

    enum CodingKeys: String, CodingKey {
        case enabled, targetChannels, sourceMode, model, executionMode, hardwareDevice,
             outputCodec, keepOriginalAudioTrack, memorySafeFFmpegMix, exportSeparatedStems,
             multiAudioMode, selectedAudioTrackIndex
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        self.targetChannels = try c.decodeIfPresent(SurroundChannelLayout.self, forKey: .targetChannels) ?? .surround51
        self.sourceMode = try c.decodeIfPresent(SurroundSourceMode.self, forKey: .sourceMode) ?? .cinematic
        self.model = try c.decodeIfPresent(SurroundSeparationModel.self, forKey: .model) ?? .dbsTigerDnR
        self.executionMode = try c.decodeIfPresent(SurroundExecutionMode.self, forKey: .executionMode) ?? .concurrentWithVideo
        self.hardwareDevice = try c.decodeIfPresent(SurroundHardwareDevice.self, forKey: .hardwareDevice) ?? .auto
        self.outputCodec = try c.decodeIfPresent(SurroundAudioCodec.self, forKey: .outputCodec) ?? .flac
        self.keepOriginalAudioTrack = try c.decodeIfPresent(Bool.self, forKey: .keepOriginalAudioTrack) ?? true
        self.memorySafeFFmpegMix = try c.decodeIfPresent(Bool.self, forKey: .memorySafeFFmpegMix) ?? true
        self.exportSeparatedStems = try c.decodeIfPresent(Bool.self, forKey: .exportSeparatedStems) ?? true
        self.multiAudioMode = try c.decodeIfPresent(MultiAudioTrackMode.self, forKey: .multiAudioMode) ?? .keepAllTracks
        self.selectedAudioTrackIndex = max(0, try c.decodeIfPresent(Int.self, forKey: .selectedAudioTrackIndex) ?? 0)
    }
}

public struct SVFIOptions: Codable, Sendable, Equatable {
    public var sceneDetectionEnabled: Bool
    public var sceneThreshold: Double          // 0.05 ... 0.50
    public var dedupEnabled: Bool
    public var dedupThreshold: Double          // 0.002 ... 0.030 (mean normalized pixel diff)
    public var deinterlaceEnabled: Bool
    public var preserveAudioAndSubtitles: Bool
    public var pipelineOrder: PipelineOrder

    public init(
        sceneDetectionEnabled: Bool = true,
        sceneThreshold: Double = 0.24,
        dedupEnabled: Bool = false,
        dedupThreshold: Double = 0.008,
        deinterlaceEnabled: Bool = false,
        preserveAudioAndSubtitles: Bool = true,
        pipelineOrder: PipelineOrder = .interpolateThenUpscale
    ) {
        self.sceneDetectionEnabled = sceneDetectionEnabled
        self.sceneThreshold = sceneThreshold
        self.dedupEnabled = dedupEnabled
        self.dedupThreshold = dedupThreshold
        self.deinterlaceEnabled = deinterlaceEnabled
        self.preserveAudioAndSubtitles = preserveAudioAndSubtitles
        self.pipelineOrder = pipelineOrder
    }
}

public enum VideoRateControlMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case vbr = "VBR 可變碼率 (推薦 · 畫質與體積最佳平衡)"
    case cq = "CQ 恆定品質"

    public var id: String { rawValue }
}

// MARK: - SDR2HDR Desktop (helo060228/sdr2hdr-desktop MIT Port: SDR/DV -> HDR10 PQ BT.2020)

public enum SDR2HDRStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case balanced = "balanced"
    case adaptive = "adaptive"
    case natural = "natural"
    case vivid = "vivid"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .balanced: return "影院均衡高光 (Balanced · Gamma 2.2 · 235→1000 nit · 電影推薦)"
        case .adaptive: return "自適應高光 (Adaptive · 雙 3D LUT 局部亮度混合 · 膚色/夜景保護)"
        case .natural: return "柔和暗室保護 (Natural · BT.1886 Gamma 2.4 · 190→450 nit)"
        case .vivid: return "高對比動漫風格 (Vivid · UV×0.56 對數曲線 · 1000 nit 賽璐珞動漫)"
        }
    }

    public var defaultGamma: Double {
        self == .natural ? 2.40 : 2.20
    }

    public var defaultBaseNits: Double {
        self == .natural ? 190.0 : 235.0
    }

    public var defaultPeakNits: Double {
        self == .natural ? 450.0 : 1000.0
    }
}

public enum DolbyVisionHDRMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case autoStripToHDR10 = "自動無損直剝為 HDR10 (Profile 7 / 8.1 零重編碼)"
    case disabled = "關閉杜比視界自動直剝"

    public var id: String { rawValue }
}

public enum HDRToDolbyVisionMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case dynamicSceneL1 = "動態逐場景 L1 亮度分析 (Profile 8.1 · 推薦)"
    case hdr10PlusDirect = "HDR10+ 動態元資料 1:1 直轉 (無 HDR10+ 時自動回退動態 L1)"
    case staticFast = "極速靜態 Profile 8.1 (秒級注入 L6/L2 RPU)"

    public var id: String { rawValue }
}

public enum DolbyVisionCMVersion: String, Codable, CaseIterable, Identifiable, Sendable {
    case v29 = "V29"
    case v40 = "V40"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .v29: return "CMv2.9 (相容性最佳 · Apple TV / LG / Sony / Infuse 全支援)"
        case .v40: return "CMv4.0 (最新動態映射 · 支援 L3/L8 進階微調)"
        }
    }
}

public struct HDRToDolbyVisionSettings: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var mode: HDRToDolbyVisionMode
    public var cmVersion: DolbyVisionCMVersion
    public var targetPeakNits: Int             // Default 1000 nits (or matches SDR->HDR10 peak)
    public var sceneCutThreshold: Double       // 0.05 ... 0.45 (default 0.14)
    public var cropTopBottomPx: Int            // Level 5 active area letterbox offset (0 = full frame)

    public init(
        enabled: Bool = false,
        mode: HDRToDolbyVisionMode = .dynamicSceneL1,
        cmVersion: DolbyVisionCMVersion = .v29,
        targetPeakNits: Int = 1000,
        sceneCutThreshold: Double = 0.14,
        cropTopBottomPx: Int = 0
    ) {
        self.enabled = enabled
        self.mode = mode
        self.cmVersion = cmVersion
        self.targetPeakNits = max(400, min(4000, targetPeakNits))
        self.sceneCutThreshold = max(0.05, min(0.45, sceneCutThreshold))
        self.cropTopBottomPx = max(0, cropTopBottomPx)
    }
}

public struct SDR2HDRSettings: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var style: SDR2HDRStyle
    public var useCustomCurve: Bool
    public var gamma: Double               // 2.00 ... 2.50
    public var baseNits: Double            // 140 ... 300 nits
    public var peakNits: Double            // 400 ... 1500 nits
    public var preDenoise: Bool            // Light hqdn3d before HDR tone expansion
    public var preDeband: Bool             // Anti-banding filter before 10-bit PQ mapping
    public var perSceneAdaptive: Bool      // Per-scene dynamic HDR curve calibration (dark night / high-contrast specular / bright daylight / standard)
    public var dolbyVisionMode: DolbyVisionHDRMode
    public var hdrToDolbyVision: HDRToDolbyVisionSettings

    public init(
        enabled: Bool = false,
        style: SDR2HDRStyle = .balanced,
        useCustomCurve: Bool = false,
        gamma: Double = 2.20,
        baseNits: Double = 235.0,
        peakNits: Double = 1000.0,
        preDenoise: Bool = false,
        preDeband: Bool = true,
        perSceneAdaptive: Bool = true,
        dolbyVisionMode: DolbyVisionHDRMode = .autoStripToHDR10,
        hdrToDolbyVision: HDRToDolbyVisionSettings = HDRToDolbyVisionSettings()
    ) {
        self.enabled = enabled
        self.style = style
        self.useCustomCurve = useCustomCurve
        self.gamma = min(2.50, max(2.00, gamma))
        self.baseNits = min(300.0, max(140.0, baseNits))
        self.peakNits = min(1500.0, max(400.0, peakNits))
        self.preDenoise = preDenoise
        self.preDeband = preDeband
        self.perSceneAdaptive = perSceneAdaptive
        self.dolbyVisionMode = dolbyVisionMode
        self.hdrToDolbyVision = hdrToDolbyVision
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        self.style = try c.decodeIfPresent(SDR2HDRStyle.self, forKey: .style) ?? .balanced
        self.useCustomCurve = try c.decodeIfPresent(Bool.self, forKey: .useCustomCurve) ?? false
        self.gamma = min(2.50, max(2.00, try c.decodeIfPresent(Double.self, forKey: .gamma) ?? 2.20))
        self.baseNits = min(300.0, max(140.0, try c.decodeIfPresent(Double.self, forKey: .baseNits) ?? 235.0))
        self.peakNits = min(1500.0, max(400.0, try c.decodeIfPresent(Double.self, forKey: .peakNits) ?? 1000.0))
        self.preDenoise = try c.decodeIfPresent(Bool.self, forKey: .preDenoise) ?? false
        self.preDeband = try c.decodeIfPresent(Bool.self, forKey: .preDeband) ?? true
        self.perSceneAdaptive = try c.decodeIfPresent(Bool.self, forKey: .perSceneAdaptive) ?? true
        self.dolbyVisionMode = try c.decodeIfPresent(DolbyVisionHDRMode.self, forKey: .dolbyVisionMode) ?? .autoStripToHDR10
        self.hdrToDolbyVision = try c.decodeIfPresent(HDRToDolbyVisionSettings.self, forKey: .hdrToDolbyVision) ?? HDRToDolbyVisionSettings()
    }

    public var effectiveGamma: Double {
        useCustomCurve ? min(2.50, max(2.00, gamma)) : style.defaultGamma
    }

    public var effectiveBaseNits: Double {
        useCustomCurve ? min(300.0, max(140.0, baseNits)) : style.defaultBaseNits
    }

    public var effectivePeakNits: Double {
        let raw = useCustomCurve ? min(1500.0, max(400.0, peakNits)) : style.defaultPeakNits
        return max(effectiveBaseNits + 100.0, raw)
    }
}

// MARK: - Topaz Video AI Handoff Mode (Input Handoff & Output Handoff + Model/Param Tuning Advisor)

public enum TopazHandoffDirection: String, Codable, CaseIterable, Identifiable, Sendable {
    case disabled = "關閉 Topaz 接手模式 (預設 · OmniScale 獨立全流程)"
    case inputHandoff = "Input 接手（已過 Topaz 處理 → 依已用模型與畫質自動決定二次超分 / 補幀 / HDR / 2TO5.1）"
    case outputHandoff = "Output 接手（OmniScale 預淨化/去塊/預放大 → 輸出母帶檔交 Topaz 精修）"

    public var id: String { rawValue }

    public var shortLabel: String {
        switch self {
        case .disabled: return "關閉"
        case .inputHandoff: return "Input 接手 (Topaz→OmniScale)"
        case .outputHandoff: return "Output 接手 (OmniScale→Topaz)"
        }
    }
}

public enum TopazIntermediateFormat: String, Codable, CaseIterable, Identifiable, Sendable {
    case prores422HQ = "Apple ProRes 422 HQ 10-bit (.mov · Topaz 零損解碼首選)"
    case hevc10BitHighBitrate = "HEVC 10-bit 高碼率母帶 (.mkv · 省 70% 硬碟空間)"

    public var id: String { rawValue }
}

public enum TopazKnownModel: String, Codable, CaseIterable, Identifiable, Sendable {
    case proteus = "prob4"
    case gaiaCG = "gcg5"
    case gaiaHQ = "ghq5"
    case rhea = "rhea1"
    case rheaXL = "rxl1"
    case irisMQ = "iris2"
    case irisLQ = "iris1"
    case artemisMQ = "amq13"
    case artemisLQ = "alq13"
    case artemisHQ = "ahq12"
    case nyx = "nyx3"
    case nyxFast = "nxf1"
    case starlight = "slm"
    case themis = "thm2"
    case dione = "dtv4"
    case hyperionHDR = "hyp1"
    case apollo = "apo8"
    case apolloFast = "apf1"
    case chronos = "chr2"
    case chronosFast = "chf3"
    case aion = "aion1"

    public var id: String { rawValue }

    public var fullName: String {
        switch self {
        case .proteus: return "Proteus v4"
        case .gaiaCG: return "Gaia CG v5"
        case .gaiaHQ: return "Gaia HQ v5"
        case .rhea: return "Rhea v1"
        case .rheaXL: return "Rhea XL"
        case .irisMQ: return "Iris MQ v2"
        case .irisLQ: return "Iris LQ v2"
        case .artemisMQ: return "Artemis MQ v13"
        case .artemisLQ: return "Artemis LQ v13"
        case .artemisHQ: return "Artemis HQ v12"
        case .nyx: return "Nyx v3"
        case .nyxFast: return "Nyx Fast v1"
        case .starlight: return "Starlight / Starlight Mini"
        case .themis: return "Themis (去運動模糊)"
        case .dione: return "Dione TV/DV (反交錯)"
        case .hyperionHDR: return "Hyperion HDR"
        case .apollo: return "Apollo v8 (補幀)"
        case .apolloFast: return "Apollo Fast (補幀)"
        case .chronos: return "Chronos (補幀)"
        case .chronosFast: return "Chronos Fast (補幀)"
        case .aion: return "Aion (補幀)"
        }
    }

    public var shortCode: String { rawValue }

    public var isInterpolationModel: Bool {
        switch self {
        case .apollo, .apolloFast, .chronos, .chronosFast, .aion:
            return true
        default:
            return false
        }
    }

    public var isHDRModel: Bool {
        self == .hyperionHDR
    }

    public var isUpscaleModel: Bool {
        switch self {
        case .proteus, .gaiaCG, .gaiaHQ, .rhea, .rheaXL,
             .irisMQ, .irisLQ, .artemisMQ, .artemisLQ, .artemisHQ, .starlight:
            return true
        default:
            return false
        }
    }

    public var isSoftProneModel: Bool {
        switch self {
        case .artemisLQ, .artemisMQ, .irisLQ, .gaiaCG:
            return true
        default:
            return false
        }
    }

    public var isPreprocessOnlyModel: Bool {
        switch self {
        case .nyx, .nyxFast, .themis, .dione:
            return true
        default:
            return false
        }
    }

    public var supportsManualSliders: Bool {
        switch self {
        case .proteus, .rhea, .rheaXL, .irisMQ, .irisLQ, .nyx, .nyxFast:
            return true
        default:
            return false
        }
    }

    public var badgeLabel: String {
        "\(fullName) (\(shortCode))"
    }
}

public struct TopazHandoffSettings: Codable, Sendable, Equatable {
    public var direction: TopazHandoffDirection
    public var intermediateFormat: TopazIntermediateFormat
    public var outputPreUpscale2x: Bool        // In Output Handoff: pre-clean + 2x upscale (e.g. 480p->960p) so Topaz only does crisp 2x
    public var writeTuningGuideSidecar: Bool   // Auto-save `<filename>.Topaz調校建議.txt` next to output
    public var targetTopazVersion: String      // e.g. "Topaz Video AI 6.x"
    public var usedTopazModelsInput: String    // Input Handoff: auto-parsed from filename OR manually typed (short code or full name, e.g. "prob4, apo8" or "Gaia CG")

    public init(
        direction: TopazHandoffDirection = .disabled,
        intermediateFormat: TopazIntermediateFormat = .prores422HQ,
        outputPreUpscale2x: Bool = false,
        writeTuningGuideSidecar: Bool = true,
        targetTopazVersion: String = "Topaz Video AI 6.x",
        usedTopazModelsInput: String = ""
    ) {
        self.direction = direction
        self.intermediateFormat = intermediateFormat
        self.outputPreUpscale2x = outputPreUpscale2x
        self.writeTuningGuideSidecar = writeTuningGuideSidecar
        self.targetTopazVersion = targetTopazVersion
        self.usedTopazModelsInput = usedTopazModelsInput
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.direction = try c.decodeIfPresent(TopazHandoffDirection.self, forKey: .direction) ?? .disabled
        self.intermediateFormat = try c.decodeIfPresent(TopazIntermediateFormat.self, forKey: .intermediateFormat) ?? .prores422HQ
        self.outputPreUpscale2x = try c.decodeIfPresent(Bool.self, forKey: .outputPreUpscale2x) ?? false
        self.writeTuningGuideSidecar = try c.decodeIfPresent(Bool.self, forKey: .writeTuningGuideSidecar) ?? true
        self.targetTopazVersion = try c.decodeIfPresent(String.self, forKey: .targetTopazVersion) ?? "Topaz Video AI 6.x"
        self.usedTopazModelsInput = try c.decodeIfPresent(String.self, forKey: .usedTopazModelsInput) ?? ""
    }

    public var isEnabled: Bool {
        direction != .disabled
    }
}

public struct TopazSliderPreset: Codable, Sendable, Equatable {
    public let revertCompression: Int          // 0 ... 100 (or relative delta)
    public let recoverDetails: Int             // 0 ... 100
    public let sharpen: Int                    // 0 ... 100
    public let reduceNoise: Int                // 0 ... 100
    public let dehalo: Int                     // 0 ... 100
    public let antiAliasDeblur: Int            // 0 ... 100
    public let recoverOriginalDetail: Int      // 0 ... 100 (%)
    public let addGrainAmount: Int             // 0 ... 5

    public init(
        revertCompression: Int,
        recoverDetails: Int,
        sharpen: Int,
        reduceNoise: Int,
        dehalo: Int,
        antiAliasDeblur: Int,
        recoverOriginalDetail: Int,
        addGrainAmount: Int
    ) {
        self.revertCompression = revertCompression
        self.recoverDetails = recoverDetails
        self.sharpen = sharpen
        self.reduceNoise = reduceNoise
        self.dehalo = dehalo
        self.antiAliasDeblur = antiAliasDeblur
        self.recoverOriginalDetail = recoverOriginalDetail
        self.addGrainAmount = addGrainAmount
    }
}

public struct TopazTuningAdvice: Codable, Sendable, Equatable {
    public let direction: TopazHandoffDirection
    public let detectedUsedModels: [TopazKnownModel]
    public let headline: String
    public let primaryModel: String
    public let secondaryModel: String?
    public let parameterMode: String           // "Manual" | "Relative to Auto" | "Auto"
    public let targetScaleLabel: String
    public let sliders: TopazSliderPreset
    public let frameInterpolationAdvice: String
    public let exportAdvice: String
    public let diagnosticNotes: [String]
    public let copyableSummary: String

    public init(
        direction: TopazHandoffDirection,
        detectedUsedModels: [TopazKnownModel] = [],
        headline: String,
        primaryModel: String,
        secondaryModel: String?,
        parameterMode: String,
        targetScaleLabel: String,
        sliders: TopazSliderPreset,
        frameInterpolationAdvice: String,
        exportAdvice: String,
        diagnosticNotes: [String],
        copyableSummary: String
    ) {
        self.direction = direction
        self.detectedUsedModels = detectedUsedModels
        self.headline = headline
        self.primaryModel = primaryModel
        self.secondaryModel = secondaryModel
        self.parameterMode = parameterMode
        self.targetScaleLabel = targetScaleLabel
        self.sliders = sliders
        self.frameInterpolationAdvice = frameInterpolationAdvice
        self.exportAdvice = exportAdvice
        self.diagnosticNotes = diagnosticNotes
        self.copyableSummary = copyableSummary
    }
}

public struct EncoderSettings: Codable, Sendable, Equatable {
    public var videoEncoder: VideoEncoder
    public var rateControlMode: VideoRateControlMode
    public var vbrTargetBitrateMbps: Double    // 0 = Auto adaptive VBR based on output resolution & FPS
    public var quality: Int                    // 1...100 for CQ/VideoToolbox, mapped to CRF for x264/x265
    public var tenBitEnabled: Bool
    public var outputContainer: OutputContainer
    public var chunkFrames: Int                // Chunked processing to protect SSD & RAM on macOS

    public init(
        videoEncoder: VideoEncoder = .hevcVideoToolbox,
        rateControlMode: VideoRateControlMode = .vbr,
        vbrTargetBitrateMbps: Double = 0,
        quality: Int = 72,
        tenBitEnabled: Bool = true,
        outputContainer: OutputContainer = .mp4,
        chunkFrames: Int = 180
    ) {
        self.videoEncoder = videoEncoder
        self.rateControlMode = rateControlMode
        self.vbrTargetBitrateMbps = vbrTargetBitrateMbps
        self.quality = quality
        self.tenBitEnabled = tenBitEnabled
        self.outputContainer = outputContainer
        self.chunkFrames = chunkFrames
    }

    /// Computes adaptive VBR (target kbps, maxrate kbps, bufsize kbps) based on output resolution, FPS, and quality factor.
    public func resolvedVBRBitratesKbps(outputWidth: Int, outputHeight: Int, outputFPS: Double) -> (target: Int, maxrate: Int, bufsize: Int) {
        let targetKbps: Int
        if vbrTargetBitrateMbps > 0.5 {
            targetKbps = Int((vbrTargetBitrateMbps * 1000.0).rounded())
        } else {
            let pixels = Double(max(640 * 360, outputWidth * outputHeight))
            let fpsFactor = max(0.85, min(1.8, outputFPS / 30.0))
            let qualityFactor = max(0.65, min(1.5, Double(quality) / 72.0))
            // HEVC needs ~35% less bitrate than H.264 for equivalent visual fidelity
            let codecFactor: Double = (videoEncoder == .h264VideoToolbox || videoEncoder == .libx264) ? 1.45 : 1.0
            // Baseline: ~8.5 Mbps for 1080p30 HEVC -> scales sub-linearly with pixel count
            let baseKbps = 8500.0 * pow(pixels / Double(1920 * 1080), 0.78)
            targetKbps = max(2500, min(65000, Int((baseKbps * fpsFactor * qualityFactor * codecFactor).rounded())))
        }
        let maxrate = Int((Double(targetKbps) * 1.75).rounded())
        let bufsize = maxrate * 2
        return (targetKbps, maxrate, bufsize)
    }
}

public enum OutputQCMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case preflightSample = "先剪 15–60 秒試檢，達標再跑全片 (推薦)"
    case postOutputVerify = "全片輸出後抽檢 15–60 秒，不佳自動重跑"
    case sampleOnly = "僅輸出 15–60 秒質檢樣本供預覽"
    case disabled = "關閉輸出質量檢測"

    public var id: String { rawValue }
}

public struct OutputQCSettings: Codable, Sendable, Equatable {
    public var mode: OutputQCMode
    public var sampleDurationSeconds: Int        // 15 ... 60 seconds
    public var minPassScore: Double              // Default 74.0 / 100
    public var autoReprocessIfPoor: Bool         // Automatically tune params & retry if below pass threshold (no prompt)
    public var allowModelStacking: Bool          // Automatically escalate to multi-model stacking when needed
    public var stagedQualityFirstBeforeFPS: Bool // Step 1: Reach visual QC OK first (no RIFE overhead), Step 2: Apply FPS interpolation
    public var adaptiveSegmentModelRouting: Bool // Per-segment hybrid model dispatch (clean cel -> fast single, blurry/noisy -> stacked)
    public var enableVMAFCrossCheck: Bool        // Optional FFmpeg libvmaf + SSIM objective perceptual cross-verification
    public var maxAutoRetries: Int               // 1 ... 5

    public init(
        mode: OutputQCMode = .preflightSample,
        sampleDurationSeconds: Int = 20,
        minPassScore: Double = 74.0,
        autoReprocessIfPoor: Bool = true,
        allowModelStacking: Bool = false,
        stagedQualityFirstBeforeFPS: Bool = true,
        adaptiveSegmentModelRouting: Bool = false,
        enableVMAFCrossCheck: Bool = false,
        maxAutoRetries: Int = 3
    ) {
        self.mode = mode
        self.sampleDurationSeconds = min(60, max(15, sampleDurationSeconds))
        self.minPassScore = minPassScore
        self.autoReprocessIfPoor = autoReprocessIfPoor
        self.allowModelStacking = allowModelStacking
        self.stagedQualityFirstBeforeFPS = stagedQualityFirstBeforeFPS
        self.adaptiveSegmentModelRouting = adaptiveSegmentModelRouting
        self.enableVMAFCrossCheck = enableVMAFCrossCheck
        self.maxAutoRetries = min(5, max(1, maxAutoRetries))
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.mode = try c.decodeIfPresent(OutputQCMode.self, forKey: .mode) ?? .preflightSample
        self.sampleDurationSeconds = min(60, max(15, try c.decodeIfPresent(Int.self, forKey: .sampleDurationSeconds) ?? 20))
        self.minPassScore = try c.decodeIfPresent(Double.self, forKey: .minPassScore) ?? 74.0
        self.autoReprocessIfPoor = try c.decodeIfPresent(Bool.self, forKey: .autoReprocessIfPoor) ?? true
        self.allowModelStacking = try c.decodeIfPresent(Bool.self, forKey: .allowModelStacking) ?? false
        self.stagedQualityFirstBeforeFPS = try c.decodeIfPresent(Bool.self, forKey: .stagedQualityFirstBeforeFPS) ?? true
        self.adaptiveSegmentModelRouting = try c.decodeIfPresent(Bool.self, forKey: .adaptiveSegmentModelRouting) ?? false
        self.enableVMAFCrossCheck = try c.decodeIfPresent(Bool.self, forKey: .enableVMAFCrossCheck) ?? false
        self.maxAutoRetries = min(5, max(1, try c.decodeIfPresent(Int.self, forKey: .maxAutoRetries) ?? 3))
    }
}

public enum OutputDefectKind: String, Codable, Sendable {
    case overSmoothed = "過度塗抹 / 線條發虛"
    case residualBlockiness = "殘留壓縮塊效應"
    case amplifiedNoise = "噪點 / 顆粒放大"
    case colorShift = "色彩偏移 / 分塊色差"
    case bandingDetected = "色彩斷層 (Banding)"
    case temporalGhosting = "補幀鬼影 / 轉場異常"
    case lowDetailGain = "超分清晰度提升不足"
}

public struct OutputQCReport: Codable, Sendable, Equatable {
    public let passed: Bool
    public let score: Double                      // 0 ... 100
    public let grade: QualityGrade
    public let sampleStartSeconds: Double
    public let sampleDurationSeconds: Double
    public let sourceSharpness: Double
    public let outputSharpness: Double
    public let celLineCrispness: Double           // 0 ... 100 (cel-anime ink-line sharpness)
    public let outputNoise: Double
    public let outputBlockiness: Double
    public let outputBanding: Double
    public let colorShiftDelta: Double            // 0 ... 100
    public let temporalSmoothnessScore: Double    // 0 ... 100
    public let detectedDefects: [OutputDefectKind]
    public let remediationApplied: [String]
    public let attemptIndex: Int
    public let sampleOutputPath: String?
    public let vmafScore: Double?
    public let ssimScore: Double?
    public let summary: String

    /// Unified 8-tier quality grade (S, A+, A, A-, B+, B, B-, C).
    public var detailedGrade: DetailedQualityGrade {
        DetailedQualityGrade.from(score: score)
    }

    public init(
        passed: Bool,
        score: Double,
        grade: QualityGrade,
        sampleStartSeconds: Double,
        sampleDurationSeconds: Double,
        sourceSharpness: Double,
        outputSharpness: Double,
        celLineCrispness: Double = 60.0,
        outputNoise: Double,
        outputBlockiness: Double,
        outputBanding: Double,
        colorShiftDelta: Double,
        temporalSmoothnessScore: Double,
        detectedDefects: [OutputDefectKind],
        remediationApplied: [String] = [],
        attemptIndex: Int = 1,
        sampleOutputPath: String? = nil,
        vmafScore: Double? = nil,
        ssimScore: Double? = nil,
        summary: String
    ) {
        self.passed = passed
        self.score = score
        self.grade = grade
        self.sampleStartSeconds = sampleStartSeconds
        self.sampleDurationSeconds = sampleDurationSeconds
        self.sourceSharpness = sourceSharpness
        self.outputSharpness = outputSharpness
        self.celLineCrispness = celLineCrispness
        self.outputNoise = outputNoise
        self.outputBlockiness = outputBlockiness
        self.outputBanding = outputBanding
        self.colorShiftDelta = colorShiftDelta
        self.temporalSmoothnessScore = temporalSmoothnessScore
        self.detectedDefects = detectedDefects
        self.remediationApplied = remediationApplied
        self.attemptIndex = attemptIndex
        self.sampleOutputPath = sampleOutputPath
        self.vmafScore = vmafScore
        self.ssimScore = ssimScore
        self.summary = summary
    }
}

// MARK: - Face Restoration (SVFR CVPR 2025 Unified Video Face Restoration + CodeFormer NeurIPS 2022)

public enum FaceRestorationEngine: String, Codable, CaseIterable, Identifiable, Sendable {
    case none = "關閉人臉專屬修復"
    case codeFormer = "CodeFormer (NeurIPS 2022 · 碼本高保真人臉 · 極速)"
    case svfr = "SVFR (CVPR 2025 · SVD 統一時序視訊人臉擴散 · 零閃爍)"
    case auto = "智能自動調度 (影片優先 SVFR 時序 / 圖片優先 CodeFormer)"

    public var id: String { rawValue }

    public var shortLabel: String {
        switch self {
        case .none: return "關閉"
        case .codeFormer: return "CodeFormer"
        case .svfr: return "SVFR"
        case .auto: return "Auto (SVFR/CodeFormer)"
        }
    }
}

public enum CodeFormerFaceDetector: String, Codable, CaseIterable, Identifiable, Sendable {
    case retinafaceResnet50 = "retinaface_resnet50"
    case yolov5l = "YOLOv5l"
    case yolov5n = "YOLOv5n"
    case dlib = "dlib"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .retinafaceResnet50: return "RetinaFace ResNet50 (精度最高 · 推薦)"
        case .yolov5l: return "YOLOv5l (大角度/側臉偵測佳)"
        case .yolov5n: return "YOLOv5n (極速輕量)"
        case .dlib: return "Dlib (經典正面人臉)"
        }
    }
}

public enum SVFRTaskMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case bfrOnly = "0"
    case bfrAndColorize = "0,1"
    case fullUnified = "0,1,2"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .bfrOnly: return "BFR 盲人臉時序修復 (--task_ids 0 · 推薦)"
        case .bfrAndColorize: return "BFR + 黑白老片人臉上色 (--task_ids 0,1)"
        case .fullUnified: return "BFR + 上色 + 破損遮罩修復 (--task_ids 0,1,2)"
        }
    }
}

public struct FaceRestorationSettings: Codable, Sendable, Equatable {
    public var engine: FaceRestorationEngine
    // CodeFormer (sczhou/CodeFormer)
    public var codeFormerFidelityWeight: Double      // 0.0 (max quality) ... 1.0 (max identity fidelity), sweet spot 0.5-0.7
    public var codeFormerDetector: CodeFormerFaceDetector
    public var codeFormerFaceUpsample: Bool          // --face_upsample
    public var codeFormerBackgroundUpsampler: Bool   // --bg_upsampler realesrgan
    public var codeFormerOnlyCenterFace: Bool        // --only_center_face
    public var codeFormerHasAligned: Bool            // --has_aligned (for pre-cropped 512x512 faces)
    public var codeFormerUpscale: Int                // 1, 2, 4
    // SVFR (wangzhiyaoo/SVFR - CVPR 2025)
    public var svfrTaskMode: SVFRTaskMode            // "0", "0,1", "0,1,2"
    public var svfrCropFaceRegion: Bool              // --crop_face_region (detect & paste back into full frame)
    public var svfrInferenceSteps: Int               // 10 ... 50
    public var svfrOverlapFrames: Int                // 4 ... 12 temporal window overlap
    public var svfrGuidanceScale: Double             // 1.0 ... 7.5
    public var svfrSeed: Int
    public var svfrUseFP16: Bool
    public var svfrMaskPath: String?                 // Optional inpainting mask for task 2
    public var customWeightsDir: String?

    public var isEnabled: Bool { engine != .none }

    public init(
        engine: FaceRestorationEngine = .none,
        codeFormerFidelityWeight: Double = 0.65,
        codeFormerDetector: CodeFormerFaceDetector = .retinafaceResnet50,
        codeFormerFaceUpsample: Bool = true,
        codeFormerBackgroundUpsampler: Bool = false,
        codeFormerOnlyCenterFace: Bool = false,
        codeFormerHasAligned: Bool = false,
        codeFormerUpscale: Int = 1,
        svfrTaskMode: SVFRTaskMode = .bfrOnly,
        svfrCropFaceRegion: Bool = true,
        svfrInferenceSteps: Int = 25,
        svfrOverlapFrames: Int = 6,
        svfrGuidanceScale: Double = 2.5,
        svfrSeed: Int = 42,
        svfrUseFP16: Bool = true,
        svfrMaskPath: String? = nil,
        customWeightsDir: String? = nil
    ) {
        self.engine = engine
        self.codeFormerFidelityWeight = min(1.0, max(0.0, codeFormerFidelityWeight))
        self.codeFormerDetector = codeFormerDetector
        self.codeFormerFaceUpsample = codeFormerFaceUpsample
        self.codeFormerBackgroundUpsampler = codeFormerBackgroundUpsampler
        self.codeFormerOnlyCenterFace = codeFormerOnlyCenterFace
        self.codeFormerHasAligned = codeFormerHasAligned
        self.codeFormerUpscale = [1, 2, 4].contains(codeFormerUpscale) ? codeFormerUpscale : 1
        self.svfrTaskMode = svfrTaskMode
        self.svfrCropFaceRegion = svfrCropFaceRegion
        self.svfrInferenceSteps = min(50, max(10, svfrInferenceSteps))
        self.svfrOverlapFrames = min(12, max(4, svfrOverlapFrames))
        self.svfrGuidanceScale = min(7.5, max(1.0, svfrGuidanceScale))
        self.svfrSeed = svfrSeed
        self.svfrUseFP16 = svfrUseFP16
        self.svfrMaskPath = svfrMaskPath
        self.customWeightsDir = customWeightsDir
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.engine = try c.decodeIfPresent(FaceRestorationEngine.self, forKey: .engine) ?? .none
        self.codeFormerFidelityWeight = min(1.0, max(0.0, try c.decodeIfPresent(Double.self, forKey: .codeFormerFidelityWeight) ?? 0.65))
        self.codeFormerDetector = try c.decodeIfPresent(CodeFormerFaceDetector.self, forKey: .codeFormerDetector) ?? .retinafaceResnet50
        self.codeFormerFaceUpsample = try c.decodeIfPresent(Bool.self, forKey: .codeFormerFaceUpsample) ?? true
        self.codeFormerBackgroundUpsampler = try c.decodeIfPresent(Bool.self, forKey: .codeFormerBackgroundUpsampler) ?? false
        self.codeFormerOnlyCenterFace = try c.decodeIfPresent(Bool.self, forKey: .codeFormerOnlyCenterFace) ?? false
        self.codeFormerHasAligned = try c.decodeIfPresent(Bool.self, forKey: .codeFormerHasAligned) ?? false
        let rawUp = try c.decodeIfPresent(Int.self, forKey: .codeFormerUpscale) ?? 1
        self.codeFormerUpscale = [1, 2, 4].contains(rawUp) ? rawUp : 1
        self.svfrTaskMode = try c.decodeIfPresent(SVFRTaskMode.self, forKey: .svfrTaskMode) ?? .bfrOnly
        self.svfrCropFaceRegion = try c.decodeIfPresent(Bool.self, forKey: .svfrCropFaceRegion) ?? true
        self.svfrInferenceSteps = min(50, max(10, try c.decodeIfPresent(Int.self, forKey: .svfrInferenceSteps) ?? 25))
        self.svfrOverlapFrames = min(12, max(4, try c.decodeIfPresent(Int.self, forKey: .svfrOverlapFrames) ?? 6))
        self.svfrGuidanceScale = min(7.5, max(1.0, try c.decodeIfPresent(Double.self, forKey: .svfrGuidanceScale) ?? 2.5))
        self.svfrSeed = try c.decodeIfPresent(Int.self, forKey: .svfrSeed) ?? 42
        self.svfrUseFP16 = try c.decodeIfPresent(Bool.self, forKey: .svfrUseFP16) ?? true
        self.svfrMaskPath = try c.decodeIfPresent(String.self, forKey: .svfrMaskPath)
        self.customWeightsDir = try c.decodeIfPresent(String.self, forKey: .customWeightsDir)
    }
}

// MARK: - RelayVSR (USTC ICLR 2027 · Sparse Generative Relay Video Super-Resolution)

public enum RelayVSRMemoryMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case lowMemory8GB = "low_memory"
    case balanced16GB = "balanced"
    case highFidelity24GB = "high_fidelity"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .lowMemory8GB: return "省記憶體分塊模式 (8GB M1/M2 · Tile 啟用)"
        case .balanced16GB: return "均衡雙記憶模式 (16GB M4 推薦)"
        case .highFidelity24GB: return "高保真全圖接力模式 (24GB+ 最佳細節)"
        }
    }
}

public struct RelayVSRSettings: Codable, Sendable, Equatable {
    public var relayStride: Int                  // Sparse keyframe relay interval: 8, 15 (default), 24, 30
    public var memoryMode: RelayVSRMemoryMode
    public var useFP16: Bool
    public var colorFix: Bool
    public var tileOverlap: Int                  // 0, 32, 64 px tile overlap for high-res Apple Silicon
    public var customWeightsDir: String?         // Folder containing wan.safetensors & flash.safetensors

    public init(
        relayStride: Int = 15,
        memoryMode: RelayVSRMemoryMode = .balanced16GB,
        useFP16: Bool = true,
        colorFix: Bool = true,
        tileOverlap: Int = 32,
        customWeightsDir: String? = nil
    ) {
        self.relayStride = min(30, max(4, relayStride))
        self.memoryMode = memoryMode
        self.useFP16 = useFP16
        self.colorFix = colorFix
        self.tileOverlap = min(128, max(0, tileOverlap))
        self.customWeightsDir = customWeightsDir
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.relayStride = min(30, max(4, try c.decodeIfPresent(Int.self, forKey: .relayStride) ?? 15))
        self.memoryMode = try c.decodeIfPresent(RelayVSRMemoryMode.self, forKey: .memoryMode) ?? .balanced16GB
        self.useFP16 = try c.decodeIfPresent(Bool.self, forKey: .useFP16) ?? true
        self.colorFix = try c.decodeIfPresent(Bool.self, forKey: .colorFix) ?? true
        self.tileOverlap = min(128, max(0, try c.decodeIfPresent(Int.self, forKey: .tileOverlap) ?? 32))
        self.customWeightsDir = try c.decodeIfPresent(String.self, forKey: .customWeightsDir)
    }
}

// MARK: - LTX (Lightricks LTX-2 / LTX-2.5 / LTX-Video Spatial Upscaler & IC-LoRA Detailer)

public enum LTXPipelineMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case icLoraSpatialUpscaler = "ic_lora"
    case dfrTwoStage = "dfr_pipeline"
    case latentSpatialUpscaler = "latent_upscaler"
    case ltxVideoLegacy = "ltx_video_legacy"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .icLoraSpatialUpscaler: return "LTX-2/2.5 IC-LoRA 空間超分精修 (ltx_pipelines.ic_lora · 影片超分首選)"
        case .dfrTwoStage: return "LTX-2.5 DFR 兩階段擴散保真渲染 (Spatial Upsampler + Detailing LoRA)"
        case .latentSpatialUpscaler: return "LTX 潛空間 2x 快速空間放大 (Latent Spatial Upscaler)"
        case .ltxVideoLegacy: return "LTX-Video 0.9.x 經典管線 (inference.py · 輕量 2B/13B)"
        }
    }
}

public enum LTXModelVariant: String, Codable, CaseIterable, Identifiable, Sendable {
    case ltxVideo2BDistilled = "ltxv-2b-0.9.8-distilled"
    case ltxVideo13BDistilled = "ltxv-13b-0.9.8-distilled"
    case ltx2Distilled19B = "ltx-2-19b-distilled"
    case ltx25Distilled22B = "ltx-2.5-22b-distilled"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .ltxVideo2BDistilled: return "LTX-Video 2B Distilled (極速輕量 · 8–16GB Mac 首選)"
        case .ltxVideo13BDistilled: return "LTX-Video 13B Distilled (高質感紋理 · 建議 24GB+)"
        case .ltx2Distilled19B: return "LTX-2 19B Distilled (影音融合原生架構 · 建議 32GB+)"
        case .ltx25Distilled22B: return "LTX-2.5 22B Distilled + Pixel Spatial IC-LoRA (電影級 · 建議 32–48GB+)"
        }
    }

    public var recommendedMinMemoryGB: Int {
        switch self {
        case .ltxVideo2BDistilled: return 8
        case .ltxVideo13BDistilled: return 24
        case .ltx2Distilled19B: return 32
        case .ltx25Distilled22B: return 32
        }
    }
}

public struct LTXSettings: Codable, Sendable, Equatable {
    public var pipelineMode: LTXPipelineMode
    public var modelVariant: LTXModelVariant
    public var inferenceSteps: Int               // 4 ... 40 (8 default for distilled)
    public var guidanceScale: Double             // 1.0 ... 7.5
    public var denoiseStrength: Double           // 0.10 ... 0.85 (lower preserves source structure)
    public var enableSpatialTiling: Bool         // --tile --tile-height --tile-width
    public var tilePixels: Int                   // 384 / 512 / 768
    public var useHalfPrecision: Bool            // BF16 / FP16 on Apple Silicon MPS
    public var prompt: String                    // Enhancement guidance prompt
    public var detailingLoRAPath: String?        // Optional IC-LoRA / Pixel Spatial Upscaler .safetensors
    public var spatialUpsamplerPath: String?     // Optional latent spatial upsampler .safetensors
    public var customWeightsDir: String?
    public var seed: Int

    public init(
        pipelineMode: LTXPipelineMode = .icLoraSpatialUpscaler,
        modelVariant: LTXModelVariant = .ltxVideo2BDistilled,
        inferenceSteps: Int = 8,
        guidanceScale: Double = 1.0,
        denoiseStrength: Double = 0.35,
        enableSpatialTiling: Bool = true,
        tilePixels: Int = 512,
        useHalfPrecision: Bool = true,
        prompt: String = "high resolution, razor sharp natural details, faithful video restoration, clean textures",
        detailingLoRAPath: String? = nil,
        spatialUpsamplerPath: String? = nil,
        customWeightsDir: String? = nil,
        seed: Int = 42
    ) {
        self.pipelineMode = pipelineMode
        self.modelVariant = modelVariant
        self.inferenceSteps = min(40, max(4, inferenceSteps))
        self.guidanceScale = min(7.5, max(1.0, guidanceScale))
        self.denoiseStrength = min(0.85, max(0.10, denoiseStrength))
        self.enableSpatialTiling = enableSpatialTiling
        self.tilePixels = [384, 512, 768].contains(tilePixels) ? tilePixels : 512
        self.useHalfPrecision = useHalfPrecision
        self.prompt = prompt
        self.detailingLoRAPath = detailingLoRAPath
        self.spatialUpsamplerPath = spatialUpsamplerPath
        self.customWeightsDir = customWeightsDir
        self.seed = seed
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.pipelineMode = try c.decodeIfPresent(LTXPipelineMode.self, forKey: .pipelineMode) ?? .icLoraSpatialUpscaler
        self.modelVariant = try c.decodeIfPresent(LTXModelVariant.self, forKey: .modelVariant) ?? .ltxVideo2BDistilled
        self.inferenceSteps = min(40, max(4, try c.decodeIfPresent(Int.self, forKey: .inferenceSteps) ?? 8))
        self.guidanceScale = min(7.5, max(1.0, try c.decodeIfPresent(Double.self, forKey: .guidanceScale) ?? 1.0))
        self.denoiseStrength = min(0.85, max(0.10, try c.decodeIfPresent(Double.self, forKey: .denoiseStrength) ?? 0.35))
        self.enableSpatialTiling = try c.decodeIfPresent(Bool.self, forKey: .enableSpatialTiling) ?? true
        let rawTile = try c.decodeIfPresent(Int.self, forKey: .tilePixels) ?? 512
        self.tilePixels = [384, 512, 768].contains(rawTile) ? rawTile : 512
        self.useHalfPrecision = try c.decodeIfPresent(Bool.self, forKey: .useHalfPrecision) ?? true
        self.prompt = try c.decodeIfPresent(String.self, forKey: .prompt) ?? "high resolution, razor sharp natural details, faithful video restoration, clean textures"
        self.detailingLoRAPath = try c.decodeIfPresent(String.self, forKey: .detailingLoRAPath)
        self.spatialUpsamplerPath = try c.decodeIfPresent(String.self, forKey: .spatialUpsamplerPath)
        self.customWeightsDir = try c.decodeIfPresent(String.self, forKey: .customWeightsDir)
        self.seed = try c.decodeIfPresent(Int.self, forKey: .seed) ?? 42
    }
}

// MARK: - Universal LoRA / IC-LoRA Adapter System (LTX / RelayVSR / ReCaVSR / FlashVSR / SeedVR2 / SVFR)

public enum LoRARole: String, Codable, CaseIterable, Identifiable, Sendable {
    case spatialUpscalerIC = "ic_lora_upscaler"
    case detailerEnhancer = "detailer"
    case animeLineRestore = "anime_line"
    case filmGrainRealism = "film_realism"
    case distilledStepAccel = "distilled_accel"
    case customStyle = "custom_style"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .spatialUpscalerIC: return "IC-LoRA 空間超分適配器 (LTX Pixel Spatial Upscaler)"
        case .detailerEnhancer: return "細節強化 / 紋理精修 LoRA (Detailer)"
        case .animeLineRestore: return "動漫線稿 / 賽璐珞修復 LoRA"
        case .filmGrainRealism: return "電影膠片 / 自然膚質 LoRA"
        case .distilledStepAccel: return "步數蒸餾加速 LoRA (Distilled 4–8 步)"
        case .customStyle: return "自訂風格 / 通用 LoRA"
        }
    }
}

public struct LoRAAdapterItem: Identifiable, Codable, Sendable, Equatable {
    public var id: UUID
    public var name: String
    public var filePath: String                  // Local .safetensors/.pt path OR HuggingFace repo ID
    public var strength: Double                  // 0.00 ... 2.00 (alpha / scale weight)
    public var role: LoRARole
    public var triggerPrompt: String             // Optional trigger keywords appended to diffusion prompt
    public var enabled: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        filePath: String,
        strength: Double = 0.80,
        role: LoRARole = .detailerEnhancer,
        triggerPrompt: String = "",
        enabled: Bool = true
    ) {
        self.id = id
        self.name = name.isEmpty ? URL(fileURLWithPath: filePath).deletingPathExtension().lastPathComponent : name
        self.filePath = filePath
        self.strength = min(2.0, max(0.0, strength))
        self.role = role
        self.triggerPrompt = triggerPrompt
        self.enabled = enabled
    }
}

public struct LoRASettings: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var adapters: [LoRAAdapterItem]
    public var fuseWeightsBeforeInference: Bool  // Fuse W + alpha*(B@A) on Apple Silicon MPS for zero runtime slowdown

    public var activeAdapters: [LoRAAdapterItem] {
        guard enabled else { return [] }
        return adapters.filter { $0.enabled && !$0.filePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.strength > 0.001 }
    }

    public var isActive: Bool { !activeAdapters.isEmpty }

    public var combinedTriggerPrompt: String {
        activeAdapters
            .map { $0.triggerPrompt.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }

    /// Compact JSON payload passed to MPS Python bridges (`--lora-json`) and `lora_adapter_helper.py`.
    public func serializedBridgeJSON() -> String? {
        let active = activeAdapters
        guard !active.isEmpty else { return nil }
        struct PayloadItem: Encodable {
            let name: String
            let path: String
            let strength: Double
            let role: String
            let trigger: String
            let fuse: Bool
        }
        let items = active.map {
            PayloadItem(
                name: $0.name,
                path: $0.filePath,
                strength: $0.strength,
                role: $0.role.rawValue,
                trigger: $0.triggerPrompt,
                fuse: fuseWeightsBeforeInference
            )
        }
        guard let data = try? JSONEncoder().encode(items) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public init(
        enabled: Bool = false,
        adapters: [LoRAAdapterItem] = [],
        fuseWeightsBeforeInference: Bool = true
    ) {
        self.enabled = enabled
        self.adapters = adapters
        self.fuseWeightsBeforeInference = fuseWeightsBeforeInference
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        self.adapters = try c.decodeIfPresent([LoRAAdapterItem].self, forKey: .adapters) ?? []
        self.fuseWeightsBeforeInference = try c.decodeIfPresent(Bool.self, forKey: .fuseWeightsBeforeInference) ?? true
    }
}

// MARK: - AudioSR (48 kHz Versatile Audio Super-Resolution · haoheliu/versatile_audio_super_resolution)

public enum AudioSRModelVariant: String, Codable, CaseIterable, Identifiable, Sendable {
    case basic = "basic"
    case speech = "speech"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .basic: return "AudioSR Basic (通用影視 / 音樂 / 音效 48 kHz 高頻再生)"
        case .speech: return "AudioSR Speech (人聲對白 / 粵語國語老片配音清晰修復)"
        }
    }
}

public struct AudioSRSettings: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var modelVariant: AudioSRModelVariant
    public var ddimSteps: Int                    // 20 ... 100 (default 50)
    public var guidanceScale: Double             // 1.5 ... 6.0 (default 3.5)
    public var chunkSeconds: Double              // 5.12 or 10.24 s sliding window for long videos
    public var preserveStereo: Bool              // Process L & R independently to retain stereo width
    public var device: SurroundHardwareDevice    // .auto / .mps / .cpu
    public var seed: Int

    public init(
        enabled: Bool = false,
        modelVariant: AudioSRModelVariant = .basic,
        ddimSteps: Int = 50,
        guidanceScale: Double = 3.5,
        chunkSeconds: Double = 10.24,
        preserveStereo: Bool = true,
        device: SurroundHardwareDevice = .mps,
        seed: Int = 42
    ) {
        self.enabled = enabled
        self.modelVariant = modelVariant
        self.ddimSteps = min(100, max(20, ddimSteps))
        self.guidanceScale = min(6.0, max(1.5, guidanceScale))
        self.chunkSeconds = chunkSeconds <= 7.0 ? 5.12 : 10.24
        self.preserveStereo = preserveStereo
        self.device = device
        self.seed = seed
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        self.modelVariant = try c.decodeIfPresent(AudioSRModelVariant.self, forKey: .modelVariant) ?? .basic
        self.ddimSteps = min(100, max(20, try c.decodeIfPresent(Int.self, forKey: .ddimSteps) ?? 50))
        self.guidanceScale = min(6.0, max(1.5, try c.decodeIfPresent(Double.self, forKey: .guidanceScale) ?? 3.5))
        let rawChunk = try c.decodeIfPresent(Double.self, forKey: .chunkSeconds) ?? 10.24
        self.chunkSeconds = rawChunk <= 7.0 ? 5.12 : 10.24
        self.preserveStereo = try c.decodeIfPresent(Bool.self, forKey: .preserveStereo) ?? true
        self.device = try c.decodeIfPresent(SurroundHardwareDevice.self, forKey: .device) ?? .mps
        self.seed = try c.decodeIfPresent(Int.self, forKey: .seed) ?? 42
    }
}

// MARK: - FxSound (Open-Source fxsound2/fxsound-app DfxDsp · Native macOS ARM Port)

public enum FxSoundPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case general = "General (通用均衡)"
    case movies = "Movies (影視劇院 · 強化人聲與動態)"
    case music = "Music (音樂發燒 · 通透立體聲場)"
    case voice = "Voice (老片對白清晰 · 粵語/國語推薦)"
    case animeBright = "Anime (番劇明亮通透 · 防悶糊)"
    case clarity = "Clarity (低碼率高頻救星 · 除悶提亮)"
    case bassBoost = "Bass Boost (深沉重低音震撼)"
    case gaming = "Gaming (空間定位與細節)"
    case custom = "Custom (自訂 5 滑桿 + 9 段 EQ)"

    public var id: String { rawValue }

    /// Authentic FxSound 5-slider & 9-band EQ profile (sliders 0...10; 9 EQ bands: 60,170,310,600,1k,3k,6k,12k,16k Hz in dB).
    public var defaultValues: (clarity: Double, ambience: Double, surround: Double, dynamicBoost: Double, bassBoost: Double, eq: [Double]) {
        switch self {
        case .general:
            return (4.5, 2.5, 3.0, 3.5, 3.0, [1.5, 1.0, 0.0, 0.0, 0.5, 1.5, 2.0, 2.0, 1.5])
        case .movies:
            return (5.5, 3.5, 4.0, 5.0, 4.5, [2.5, 1.5, 0.0, 1.0, 2.0, 3.0, 2.5, 2.0, 1.5])
        case .music:
            return (5.0, 3.0, 4.5, 3.5, 4.0, [2.5, 1.5, 0.5, 0.0, 0.5, 1.5, 2.5, 3.0, 2.5])
        case .voice:
            return (6.5, 1.0, 1.0, 4.5, 0.5, [-2.0, -1.0, 0.5, 2.0, 3.0, 4.0, 2.5, 1.0, 0.0])
        case .animeBright:
            return (6.0, 2.0, 3.5, 4.0, 2.5, [1.0, 0.5, 0.0, 0.5, 1.5, 2.5, 3.0, 3.0, 2.0])
        case .clarity:
            return (8.0, 1.5, 2.5, 4.0, 1.5, [0.5, 0.0, 0.0, 0.5, 1.5, 3.0, 4.0, 4.5, 3.5])
        case .bassBoost:
            return (4.0, 2.0, 3.0, 4.5, 8.0, [6.0, 4.5, 2.0, 0.0, 0.0, 1.0, 1.5, 2.0, 1.0])
        case .gaming:
            return (6.5, 4.0, 6.0, 5.0, 4.0, [2.0, 1.0, 0.0, 1.0, 1.5, 3.0, 3.5, 3.0, 2.0])
        case .custom:
            return (4.5, 2.0, 3.0, 3.5, 3.0, [0, 0, 0, 0, 0, 0, 0, 0, 0])
        }
    }
}

public struct FxSoundSettings: Codable, Sendable, Equatable {
    public static let eqBandFrequenciesHz: [Int] = [60, 170, 310, 600, 1000, 3000, 6000, 12000, 16000]

    public var enabled: Bool
    public var preset: FxSoundPreset
    public var clarity: Double                   // 0.0 ... 10.0 (harmonic clarity / de-muffle)
    public var ambience: Double                  // 0.0 ... 10.0 (spatial depth / room warmth)
    public var surroundSound: Double             // 0.0 ... 10.0 (stereo width — auto-skipped on 5.1/7.1)
    public var dynamicBoost: Double              // 0.0 ... 10.0 (punchy loudness density)
    public var bassBoost: Double                 // 0.0 ... 10.0 (deep sub-bass punch)
    public var eqBandsDB: [Double]               // 9 bands (-12.0 ... +12.0 dB)
    public var truePeakLimiterEnabled: Bool      // -1.0 dBTP anti-clipping safety limiter

    public mutating func applyPreset(_ newPreset: FxSoundPreset) {
        self.preset = newPreset
        guard newPreset != .custom else { return }
        let v = newPreset.defaultValues
        self.clarity = v.clarity
        self.ambience = v.ambience
        self.surroundSound = v.surround
        self.dynamicBoost = v.dynamicBoost
        self.bassBoost = v.bassBoost
        self.eqBandsDB = v.eq
    }

    public init(
        enabled: Bool = false,
        preset: FxSoundPreset = .movies,
        clarity: Double? = nil,
        ambience: Double? = nil,
        surroundSound: Double? = nil,
        dynamicBoost: Double? = nil,
        bassBoost: Double? = nil,
        eqBandsDB: [Double]? = nil,
        truePeakLimiterEnabled: Bool = true
    ) {
        let def = preset.defaultValues
        self.enabled = enabled
        self.preset = preset
        self.clarity = min(10.0, max(0.0, clarity ?? def.clarity))
        self.ambience = min(10.0, max(0.0, ambience ?? def.ambience))
        self.surroundSound = min(10.0, max(0.0, surroundSound ?? def.surround))
        self.dynamicBoost = min(10.0, max(0.0, dynamicBoost ?? def.dynamicBoost))
        self.bassBoost = min(10.0, max(0.0, bassBoost ?? def.bassBoost))
        let rawEQ = eqBandsDB ?? def.eq
        var padded = Array(rawEQ.prefix(9)).map { min(12.0, max(-12.0, $0)) }
        while padded.count < 9 { padded.append(0.0) }
        self.eqBandsDB = padded
        self.truePeakLimiterEnabled = truePeakLimiterEnabled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let preset = try c.decodeIfPresent(FxSoundPreset.self, forKey: .preset) ?? .movies
        let def = preset.defaultValues
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        self.preset = preset
        self.clarity = min(10.0, max(0.0, try c.decodeIfPresent(Double.self, forKey: .clarity) ?? def.clarity))
        self.ambience = min(10.0, max(0.0, try c.decodeIfPresent(Double.self, forKey: .ambience) ?? def.ambience))
        self.surroundSound = min(10.0, max(0.0, try c.decodeIfPresent(Double.self, forKey: .surroundSound) ?? def.surround))
        self.dynamicBoost = min(10.0, max(0.0, try c.decodeIfPresent(Double.self, forKey: .dynamicBoost) ?? def.dynamicBoost))
        self.bassBoost = min(10.0, max(0.0, try c.decodeIfPresent(Double.self, forKey: .bassBoost) ?? def.bassBoost))
        let rawEQ = try c.decodeIfPresent([Double].self, forKey: .eqBandsDB) ?? def.eq
        var padded = Array(rawEQ.prefix(9)).map { min(12.0, max(-12.0, $0)) }
        while padded.count < 9 { padded.append(0.0) }
        self.eqBandsDB = padded
        self.truePeakLimiterEnabled = try c.decodeIfPresent(Bool.self, forKey: .truePeakLimiterEnabled) ?? true
    }
}

// MARK: - MKVToolNix (mkvmerge / mkvpropedit Professional Matroska Muxer)

public struct MKVToolNixSettings: Codable, Sendable, Equatable {
    public var preferMKVToolNixMuxer: Bool       // Use mkvmerge automatically for .mkv outputs when installed
    public var customTitle: String?              // Optional MKV Segment Title (--title)
    public var preserveChapters: Bool            // Preserve original chapter markers
    public var preserveAttachments: Bool         // Preserve embedded ASS subtitle fonts & cover art
    public var writeTrackStatisticsTags: Bool    // Write Matroska BPS/DURATION/NUMBER_OF_FRAMES tags
    public var defaultAudioLanguageOverride: String? // Optional ISO 639-2 override (e.g. yue, chi, jpn, eng)

    public init(
        preferMKVToolNixMuxer: Bool = true,
        customTitle: String? = nil,
        preserveChapters: Bool = true,
        preserveAttachments: Bool = true,
        writeTrackStatisticsTags: Bool = true,
        defaultAudioLanguageOverride: String? = nil
    ) {
        self.preferMKVToolNixMuxer = preferMKVToolNixMuxer
        self.customTitle = customTitle
        self.preserveChapters = preserveChapters
        self.preserveAttachments = preserveAttachments
        self.writeTrackStatisticsTags = writeTrackStatisticsTags
        self.defaultAudioLanguageOverride = defaultAudioLanguageOverride
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.preferMKVToolNixMuxer = try c.decodeIfPresent(Bool.self, forKey: .preferMKVToolNixMuxer) ?? true
        self.customTitle = try c.decodeIfPresent(String.self, forKey: .customTitle)
        self.preserveChapters = try c.decodeIfPresent(Bool.self, forKey: .preserveChapters) ?? true
        self.preserveAttachments = try c.decodeIfPresent(Bool.self, forKey: .preserveAttachments) ?? true
        self.writeTrackStatisticsTags = try c.decodeIfPresent(Bool.self, forKey: .writeTrackStatisticsTags) ?? true
        self.defaultAudioLanguageOverride = try c.decodeIfPresent(String.self, forKey: .defaultAudioLanguageOverride)
    }
}

public struct ProcessingConfig: Codable, Sendable, Equatable {
    // Super-Resolution
    public var upscaleEngine: UpscaleEngine
    public var scaleFactor: Int                // 1, 2, 3, 4
    public var realCUGANModel: RealCUGANModel
    public var realCUGANDenoise: RealCUGANDenoise
    public var realCUGANSyncGap: Int           // 0, 1, 2, 3
    public var realCUGANCascade4x: Bool        // 4x uses Pro 2x -> Pro 2x (no-denoise) instead of mushy SE 4x
    public var modelStack: ModelStackPreset    // Multi-model chaining for extreme restoration
    public var sharpnessMode: UpscaleSharpnessMode
    public var waifu2xModel: Waifu2xModel
    public var waifu2xNoise: Int               // -1, 0, 1, 2, 3
    public var realESRGANModel: RealESRGANModel
    public var seedVR2: SeedVR2Settings
    public var slv: SLVSettings
    public var recaVSR: ReCaVSRSettings
    public var relayVSR: RelayVSRSettings
    public var ltx: LTXSettings
    public var flashVSR: FlashVSRSettings
    public var omniDSP: OmniDSPSettings
    public var faceRestoration: FaceRestorationSettings
    public var lora: LoRASettings
    public var customModelPath: String?        // For imported .pth or custom ncnn model folder
    public var tileSize: Int                   // 0 = auto, or 100/200/400
    public var ttaEnabled: Bool
    public var threadSpec: String              // e.g. "2:2:2"

    // Frame Interpolation (SVFI / RIFE)
    public var interpolationEngine: InterpolationEngine
    public var rifeModel: RIFEModel
    public var interpolationMultiplier: Int    // 2, 3, 4
    public var targetFPS: Double?              // Optional explicit target FPS (e.g. 60.0)
    public var rifeUHDMode: Bool

    // SVFI & Video2X Pipeline Controls
    public var svfi: SVFIOptions
    public var surround: SurroundAudioSettings
    public var audioSR: AudioSRSettings
    public var fxSound: FxSoundSettings
    public var hdr: SDR2HDRSettings
    public var topazHandoff: TopazHandoffSettings
    public var encoder: EncoderSettings
    public var mkvToolNix: MKVToolNixSettings
    public var outputQC: OutputQCSettings

    // Output directory override (nil = next to source file)
    public var outputDirectoryPath: String?

    public init(
        upscaleEngine: UpscaleEngine = .realCUGAN,
        scaleFactor: Int = 2,
        realCUGANModel: RealCUGANModel = .modelsSE,
        realCUGANDenoise: RealCUGANDenoise = .conservative,
        realCUGANSyncGap: Int = 3,
        realCUGANCascade4x: Bool = true,
        modelStack: ModelStackPreset = .none,
        sharpnessMode: UpscaleSharpnessMode = .natural,
        waifu2xModel: Waifu2xModel = .cunet,
        waifu2xNoise: Int = 1,
        realESRGANModel: RealESRGANModel = .animeVideoV3,
        seedVR2: SeedVR2Settings = SeedVR2Settings(),
        slv: SLVSettings = SLVSettings(),
        recaVSR: ReCaVSRSettings = ReCaVSRSettings(),
        relayVSR: RelayVSRSettings = RelayVSRSettings(),
        ltx: LTXSettings = LTXSettings(),
        flashVSR: FlashVSRSettings = FlashVSRSettings(),
        omniDSP: OmniDSPSettings = OmniDSPSettings(),
        faceRestoration: FaceRestorationSettings = FaceRestorationSettings(),
        lora: LoRASettings = LoRASettings(),
        customModelPath: String? = nil,
        tileSize: Int = 200,
        ttaEnabled: Bool = false,
        threadSpec: String = "2:2:2",
        interpolationEngine: InterpolationEngine = .none,
        rifeModel: RIFEModel = .rifeV46,
        interpolationMultiplier: Int = 2,
        targetFPS: Double? = nil,
        rifeUHDMode: Bool = false,
        svfi: SVFIOptions = SVFIOptions(),
        surround: SurroundAudioSettings = SurroundAudioSettings(),
        audioSR: AudioSRSettings = AudioSRSettings(),
        fxSound: FxSoundSettings = FxSoundSettings(),
        hdr: SDR2HDRSettings = SDR2HDRSettings(),
        topazHandoff: TopazHandoffSettings = TopazHandoffSettings(),
        encoder: EncoderSettings = EncoderSettings(),
        mkvToolNix: MKVToolNixSettings = MKVToolNixSettings(),
        outputQC: OutputQCSettings = OutputQCSettings(),
        outputDirectoryPath: String? = nil
    ) {
        self.upscaleEngine = upscaleEngine
        self.scaleFactor = scaleFactor
        self.realCUGANModel = realCUGANModel
        self.realCUGANDenoise = realCUGANDenoise
        self.realCUGANSyncGap = realCUGANSyncGap
        self.realCUGANCascade4x = realCUGANCascade4x
        self.modelStack = modelStack
        self.sharpnessMode = sharpnessMode
        self.waifu2xModel = waifu2xModel
        self.waifu2xNoise = waifu2xNoise
        self.realESRGANModel = realESRGANModel
        self.seedVR2 = seedVR2
        self.slv = slv
        self.recaVSR = recaVSR
        self.relayVSR = relayVSR
        self.ltx = ltx
        self.flashVSR = flashVSR
        self.omniDSP = omniDSP
        self.faceRestoration = faceRestoration
        self.lora = lora
        self.customModelPath = customModelPath
        self.tileSize = tileSize
        self.ttaEnabled = ttaEnabled
        self.threadSpec = threadSpec
        self.interpolationEngine = interpolationEngine
        self.rifeModel = rifeModel
        self.interpolationMultiplier = interpolationMultiplier
        self.targetFPS = targetFPS
        self.rifeUHDMode = rifeUHDMode
        self.svfi = svfi
        self.surround = surround
        self.audioSR = audioSR
        self.fxSound = fxSound
        self.hdr = hdr
        self.topazHandoff = topazHandoff
        self.encoder = encoder
        self.mkvToolNix = mkvToolNix
        self.outputQC = outputQC
        self.outputDirectoryPath = outputDirectoryPath
    }
}

public struct AutoRecommendation: Codable, Sendable, Equatable {
    public var profileTitle: String
    public var summary: String
    public var reasons: [String]
    public var warnings: [String]
    public var recommendedConfig: ProcessingConfig
    public var estimatedOutputResolution: String
    public var estimatedOutputFPS: String

    public init(
        profileTitle: String,
        summary: String,
        reasons: [String],
        warnings: [String],
        recommendedConfig: ProcessingConfig,
        estimatedOutputResolution: String,
        estimatedOutputFPS: String
    ) {
        self.profileTitle = profileTitle
        self.summary = summary
        self.reasons = reasons
        self.warnings = warnings
        self.recommendedConfig = recommendedConfig
        self.estimatedOutputResolution = estimatedOutputResolution
        self.estimatedOutputFPS = estimatedOutputFPS
    }
}
