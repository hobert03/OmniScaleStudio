import Foundation

public struct AutoRecommendationEngine: Sendable {
    public init() {}

    /// Full-Auto decision engine: maps QualityAnalysisReport + Apple Silicon HardwareProfile into optimal model & parameters.
    public func recommend(
        for report: QualityAnalysisReport,
        hardware: HardwareProfile = HardwareProfile.detectCurrent()
    ) -> AutoRecommendation {
        var config = ProcessingConfig()
        var reasons: [String] = []
        var warnings: [String] = []

        let meta = report.metadata
        let degradation = max(report.blockinessScore, report.noiseScore * 0.9)

        // 1. Choose Upscale Engine, Model, Denoise, and Scale Factor
        let targetScale = chooseScaleFactor(height: meta.height, mediaType: report.mediaType, hardware: hardware)
        config.scaleFactor = targetScale

        switch report.contentType {
        case .anime2D:
            let isLowResOldAnime = meta.height <= 540
            let isBlurryOrDegraded480p = isLowResOldAnime && (report.sharpnessScore < 58 || degradation >= 35 || report.qualityGrade == .c || report.qualityGrade == .d)

            if isBlurryOrDegraded480p {
                // 480p cel-shaded old anime: enable Per-Segment Adaptive Hybrid + Cel Line Restore + Staged Quality-First Gate!
                let hasESRGAN = EngineManager.shared.status(for: .realesrgan).isInstalled
                let hasSLV = EngineManager.shared.status(for: .snowLeopardVision).isInstalled
                config.scaleFactor = 4
                config.sharpnessMode = .celLineRestore
                config.outputQC.stagedQualityFirstBeforeFPS = true
                config.outputQC.adaptiveSegmentModelRouting = true
                config.nvidiaVFX.preFilterEnabled = degradation >= 40
                config.nvidiaVFX.artifactReductionLevel = degradation >= 55 ? 1 : 0
                config.nvidiaVFX.denoiseStrength = degradation >= 45 ? 0.25 : 0.14

                if hasESRGAN {
                    config.upscaleEngine = .realESRGAN
                    config.realESRGANModel = .x4plusAnime
                    config.modelStack = .celAnimeAdaptiveHybrid
                    reasons.append("識別為 480p 賽璐珞老番（清晰度 \(Int(report.sharpnessScore))、劣化 \(Int(degradation))），自動啟用「分段智能多模混合 (Cel-Adaptive)」+「賽璐珞黑線重塑」：乾淨特寫段直走極速單模保真，糊噪/複雜段自動疊加 VFX + Real-CUGAN Pro 2x + Real-ESRGAN x4plus-anime 4x 並超採樣收緊黑線。")
                } else if hasSLV {
                    config.upscaleEngine = .snowLeopardVision
                    config.slv.model = .animeJaNaiSPAN4x
                    config.modelStack = .vfxArtifactReductionThenSLV
                    config.outputQC.adaptiveSegmentModelRouting = false
                    reasons.append("識別為 480p 賽璐珞老番，啟用 NVIDIA VFX 去塊 + SLV AnimeJaNai V3 SPAN 4x 搭配「賽璐珞黑線重塑」銳化老番線稿。")
                } else {
                    config.upscaleEngine = .realESRGAN
                    config.realESRGANModel = .x4plusAnime
                    config.modelStack = .celAnimeAdaptiveHybrid
                    reasons.append("識別為 480p 賽璐珞老番，自動鎖定 Real-ESRGAN x4plus-anime 4x + 分段智能多模混合與「賽璐珞黑線重塑」。")
                }
            } else if isLowResOldAnime {
                // Clean 480p DVD cel-anime: use Per-Segment Adaptive Hybrid + Real-CUGAN Pro 2x->2x cascade + celLineRestore
                config.upscaleEngine = .realCUGAN
                config.realCUGANModel = .modelsPro
                config.realCUGANDenoise = .conservative
                config.realCUGANCascade4x = true
                config.realCUGANSyncGap = 3
                config.sharpnessMode = .celLineRestore
                config.modelStack = .celAnimeAdaptiveHybrid
                config.outputQC.stagedQualityFirstBeforeFPS = true
                config.outputQC.adaptiveSegmentModelRouting = true
                reasons.append("識別為清晰度較好的 480p 賽璐珞動漫，啟用分段智能多模混合（Real-CUGAN Pro 2x→2x 級聯 + 賽璐珞黑線重塑），避免單次 4x 發虛。")
            } else if degradation >= 42 {
                config.upscaleEngine = .realCUGAN
                config.realCUGANModel = targetScale <= 3 ? .modelsPro : .modelsSE
                config.realCUGANDenoise = degradation >= 60 ? .denoise3x : .denoise2x
                config.realCUGANCascade4x = true
                config.realCUGANSyncGap = 3
                config.sharpnessMode = report.sharpnessScore < 45 ? .animeLineCrisp : .natural
                reasons.append("識別為串流壓縮 2D 動漫（壓縮/噪點指數 \(Int(degradation))），選用 Real-CUGAN \(config.realCUGANModel == .modelsPro ? "Pro" : "SE") 搭配 \(config.realCUGANDenoise.displayName) 淨化線條。")
            } else if report.overallScore >= 76 && report.sharpnessScore >= 52 {
                config.upscaleEngine = .realCUGAN
                config.realCUGANModel = targetScale <= 3 ? .modelsPro : .modelsSE
                config.realCUGANDenoise = report.noiseScore < 15 ? .noDenoise : .conservative
                config.realCUGANCascade4x = true
                config.realCUGANSyncGap = 2
                config.sharpnessMode = .natural
                reasons.append("高畫質藍光級動漫片源，採用 Real-CUGAN Pro 保守/不降噪模式，最大化保留原始作畫筆觸與暗部細節。")
            } else {
                config.upscaleEngine = .realCUGAN
                config.realCUGANModel = targetScale <= 3 ? .modelsPro : .modelsSE
                config.realCUGANDenoise = .denoise1x
                config.realCUGANCascade4x = true
                config.realCUGANSyncGap = 3
                config.sharpnessMode = report.sharpnessScore < 45 ? .animeLineCrisp : .natural
                reasons.append("標準 2D 動漫片源，選用 B站 Real-CUGAN 輕度降噪 (1x) 平衡銳度與平滑度。")
            }

        case .illustration:
            if report.noiseScore > 30 || report.blockinessScore > 30 {
                config.upscaleEngine = .waifu2x
                config.waifu2xModel = .cunet
                config.waifu2xNoise = degradation >= 55 ? 3 : (degradation >= 35 ? 2 : 1)
                config.ttaEnabled = (meta.width * meta.height <= 1920 * 1080) && !hardware.isLowMemoryMac
                reasons.append("識別為二次元插畫且含壓縮/噪點，選用 Waifu2x CUnet (降噪等級 \(config.waifu2xNoise)) 精細還原線稿。")
            } else {
                config.upscaleEngine = .realCUGAN
                config.realCUGANModel = targetScale <= 3 ? .modelsPro : .modelsSE
                config.realCUGANDenoise = .conservative
                reasons.append("高品質二次元插畫，採用 Real-CUGAN Pro 保守模式高保真放大 \(targetScale)x。")
            }

        case .cg3D:
            if report.mediaType == .video {
                config.upscaleEngine = .realESRGAN
                config.realESRGANModel = .animeVideoV3
                reasons.append("識別為 3D CG / 遊戲錄屏，採用 Real-ESRGAN AnimeVideo v3 兼顧立體光影與 Apple Silicon 處理速度。")
            } else {
                config.upscaleEngine = .realESRGAN
                config.realESRGANModel = .x4plus
                config.scaleFactor = 4
                reasons.append("識別為 3D 靜態渲染圖，選用 Real-ESRGAN x4plus 強化材質紋理。")
            }

        case .liveAction:
            let severelyDegraded = report.overallScore < 54 || (report.sharpnessScore < 40 && degradation >= 38)
            let isOldLowRes = meta.height <= 540 && (report.sharpnessScore < 50 || degradation >= 35)

            if meta.height >= 1800 && !severelyDegraded {
                config.upscaleEngine = .none
                config.scaleFactor = 1
                reasons.append("實拍片源已達近 4K 且畫質良好，關閉超分以避免過度銳化，專注於補幀或高品質編碼。")
            } else if severelyDegraded || isOldLowRes {
                config.upscaleEngine = .seedVR2
                config.seedVR2 = hardware.recommendedSeedVR2Settings(
                    forWidth: meta.width,
                    height: meta.height,
                    mediaType: report.mediaType
                )
                let shortEdge = max(1, min(meta.width, meta.height))
                config.scaleFactor = max(1, Int((Double(config.seedVR2.targetResolution) / Double(shortEdge)).rounded()))
                reasons.append("偵測到嚴重模糊/低清劣化實拍片源（清晰度 \(Int(report.sharpnessScore))、壓縮/噪點 \(Int(degradation))），選用字節跳動 SeedVR2 一步擴散修復（\(config.seedVR2.model.rawValue) + LAB 色彩對齊）重建自然膚質與真實紋理，避免傳統 GAN 塑膠感。")
                if hardware.isLowMemoryMac {
                    warnings.append("SeedVR2 擴散模型對記憶體要求較高：在 \(hardware.totalMemoryGB)GB Mac 上已自動採用 3B Q4_K_M 量化 + Batch=1 + VAE Tiling；若追求極速批次長片處理，也可手動切換為 Real-ESRGAN。")
                }
            } else {
                config.upscaleEngine = .realESRGAN
                config.realESRGANModel = report.noiseScore > 38 ? .x4plus : .netX4plus
                config.scaleFactor = meta.height >= 1080 ? 2 : 4
                reasons.append("識別為畫質較完整的實拍影像，選用輕量快速的 Real-ESRGAN 進行自然紋理重建（如需電影級生成式細節，可在參數頁切換為 SeedVR2）。")
            }

        case .audioTrack:
            config.upscaleEngine = .none
            config.interpolationEngine = .none
            config.scaleFactor = 1
            config.encoder.outputContainer = .flac
            config.surround.enabled = true
            config.surround.sourceMode = .music
            config.surround.model = .bsRoformerSW
            config.surround.targetChannels = .surround51
            config.surround.outputCodec = .flac
            config.surround.executionMode = .sequentialInPipeline
            config.surround.hardwareDevice = .mps
            config.surround.memorySafeFFmpegMix = hardware.isLowMemoryMac
            reasons.append("識別為純音訊曲目（\(meta.audioLayoutLabel)），自動啟用 2TO5.1 音樂六軌分離（BS-RoFormer SW Fixed）+ 48kHz 參考級去相關混音輸出無損 5.1 FLAC。")
        }

        // Pre-populate Apple Silicon SeedVR2, ReCaVSR & SDR2HDR defaults
        if report.mediaType != .audio {
            config.recaVSR = ReCaVSRSettings(
                decoderMode: .flashDecoder,
                cacheBudget: hardware.isLowMemoryMac ? .lowMemory : (hardware.totalMemoryGB >= 24 ? .highConsistency : .balanced),
                blockFrames: hardware.isLowMemoryMac ? 4 : (hardware.totalMemoryGB >= 24 ? 12 : 8),
                recycledLatents: true,
                useFP16: true,
                colorFix: true
            )
            config.relayVSR = RelayVSRSettings(
                relayStride: hardware.isLowMemoryMac ? 20 : 15,
                memoryMode: hardware.isLowMemoryMac ? .lowMemory8GB : (hardware.totalMemoryGB >= 24 ? .highFidelity24GB : .balanced16GB),
                useFP16: true,
                colorFix: true,
                tileOverlap: hardware.isLowMemoryMac ? 32 : 48
            )
            config.ltx = LTXSettings(
                pipelineMode: .icLoraSpatialUpscaler,
                modelVariant: hardware.totalMemoryGB >= 32 ? .ltx25Distilled22B : (hardware.totalMemoryGB >= 24 ? .ltxVideo13BDistilled : .ltxVideo2BDistilled),
                inferenceSteps: 8,
                guidanceScale: 1.0,
                denoiseStrength: 0.35,
                enableSpatialTiling: true,
                tilePixels: hardware.isLowMemoryMac ? 384 : 512,
                useHalfPrecision: true
            )
            // Pre-select optimal SDR2HDR style by content (disabled by default until user toggles HDR10 output on)
            let suggestedHDRStyle: SDR2HDRStyle
            switch report.contentType {
            case .anime2D, .illustration: suggestedHDRStyle = .vivid
            case .liveAction: suggestedHDRStyle = .adaptive
            case .cg3D, .audioTrack: suggestedHDRStyle = .balanced
            }
            config.hdr = SDR2HDRSettings(
                enabled: false,
                style: suggestedHDRStyle,
                useCustomCurve: false,
                gamma: suggestedHDRStyle.defaultGamma,
                baseNits: suggestedHDRStyle.defaultBaseNits,
                peakNits: suggestedHDRStyle.defaultPeakNits,
                preDenoise: false,
                preDeband: report.bandingScore >= 18.0 || report.contentType == .anime2D,
                dolbyVisionMode: .autoStripToHDR10
            )
            if config.upscaleEngine != .seedVR2 {
                config.seedVR2 = hardware.recommendedSeedVR2Settings(
                    forWidth: meta.width,
                    height: meta.height,
                    mediaType: report.mediaType
                )
            }
            // Pre-populate Apple Silicon SVFR / CodeFormer Face Restoration defaults
            config.faceRestoration = FaceRestorationSettings(
                engine: .none,
                codeFormerFidelityWeight: report.mediaType == .video ? 0.70 : 0.65,
                codeFormerDetector: .retinafaceResnet50,
                codeFormerFaceUpsample: true,
                codeFormerBackgroundUpsampler: false,
                codeFormerOnlyCenterFace: false,
                codeFormerHasAligned: false,
                codeFormerUpscale: 1,
                svfrTaskMode: .bfrOnly,
                svfrCropFaceRegion: true,
                svfrInferenceSteps: hardware.isLowMemoryMac ? 15 : 25,
                svfrOverlapFrames: hardware.isLowMemoryMac ? 4 : 6,
                svfrGuidanceScale: 2.5,
                svfrSeed: 42,
                svfrUseFP16: true
            )
            // Only auto-enable SVFR / CodeFormer when BOTH source AND real model weights (.pth/.safetensors/.pt) are actually installed!
            // Prevents breaking tasks when user only downloaded the GitHub source repo without Python .venv/weights yet.
            if report.contentType == .liveAction && (report.sharpnessScore < 48 || report.overallScore < 60) {
                let svfrStatus = EngineManager.shared.status(for: .svfr)
                let cfStatus = EngineManager.shared.status(for: .codeFormer)
                let hasSVFRWeights = svfrStatus.isInstalled && svfrStatus.availableModels.contains {
                    let low = $0.lowercased()
                    return (low.hasSuffix(".pth") || low.hasSuffix(".safetensors") || low.hasSuffix(".pt")) && !low.contains(" ")
                }
                let hasCFWeights = cfStatus.isInstalled && cfStatus.availableModels.contains {
                    let low = $0.lowercased()
                    return (low.hasSuffix(".pth") || low.hasSuffix(".safetensors") || low.hasSuffix(".pt")) && !low.contains(" ")
                }
                if report.mediaType == .video {
                    if hasSVFRWeights {
                        config.faceRestoration.engine = .svfr
                        reasons.append("偵測到劣化實拍影片且本機已就緒 SVFR (CVPR 2025) 權重，已自動啟用時序一致視訊人臉擴散修復（\(config.faceRestoration.svfrInferenceSteps) 步 · 零閃爍）。")
                    } else if hasCFWeights {
                        config.faceRestoration.engine = .codeFormer
                        reasons.append("偵測到劣化實拍影片且本機已就緒 CodeFormer 權重，已自動啟用碼本高保真人臉精修（w=0.70 兼顧身份一致性與清晰五官）。")
                    }
                } else if report.mediaType == .image {
                    if hasCFWeights {
                        config.faceRestoration.engine = .codeFormer
                        reasons.append("偵測到模糊實拍人像/照片且本機已就緒 CodeFormer 權重，已自動啟用碼本人臉精修（w=0.65）。")
                    } else if hasSVFRWeights {
                        config.faceRestoration.engine = .svfr
                        reasons.append("偵測到模糊實拍照片且本機已就緒 SVFR 權重，已自動啟用擴散人臉修復。")
                    }
                }
            }
        }

        // If video is already 4K+, skip unnecessary upscaling by default
        if report.mediaType == .video && meta.height >= 2160 {
            config.upscaleEngine = .none
            config.scaleFactor = 1
            config.modelStack = .none
            reasons.append("片源已為 4K (≥2160p) 解析度，全自動模式略過超分以節省算力。")
        }

        // Strictly align QC stacking flags with recommended modelStack:
        // single-model (.none) stays 100% single-model; stacked presets enable QC escalation & adaptive routing when applicable.
        if config.modelStack == .none {
            config.outputQC.adaptiveSegmentModelRouting = false
            config.outputQC.allowModelStacking = false
        } else {
            config.outputQC.allowModelStacking = true
            config.outputQC.adaptiveSegmentModelRouting = (
                config.modelStack == .celAnimeAdaptiveHybrid || config.modelStack == .crossSeriesAutoMix
            )
        }

        // Enable NVIDIA VFX ArtifactReduction pre-filter automatically on heavily blocky/compressed videos
        if report.mediaType == .video && report.blockinessScore >= 58 {
            config.nvidiaVFX.preFilterEnabled = true
            config.nvidiaVFX.artifactReductionLevel = 1
            config.nvidiaVFX.denoiseStrength = report.noiseScore >= 30 ? 0.35 : 0.18
            reasons.append("偵測到高強度 H.264 壓縮塊效應（\(Int(report.blockinessScore))/100），自動啟用 NVIDIA VFX 前置去塊濾鏡 (ArtifactReduction Mode 1) 淨化片源。")
        }

        // Pre-populate optimal FxSound DSP preset & AudioSR model variant (disabled by default until user enables)
        let suggestedFxPreset: FxSoundPreset
        switch report.contentType {
        case .anime2D, .illustration: suggestedFxPreset = .animeBright
        case .liveAction: suggestedFxPreset = .movies
        case .cg3D: suggestedFxPreset = .gaming
        case .audioTrack: suggestedFxPreset = .music
        }
        config.fxSound = FxSoundSettings(enabled: false, preset: suggestedFxPreset)
        config.audioSR = AudioSRSettings(
            enabled: false,
            modelVariant: report.contentType == .liveAction ? .speech : .basic,
            ddimSteps: hardware.isLowMemoryMac ? 35 : 50,
            guidanceScale: 3.5,
            chunkSeconds: hardware.isLowMemoryMac ? 5.12 : 10.24,
            preserveStereo: true,
            device: .mps
        )

        // 1.5 Surround Audio Upmix (2TO5.1 / 2TO7.1) for Stereo Video Tracks
        if report.mediaType == .video && meta.isStereoAudio {
            config.surround.enabled = true
            config.surround.targetChannels = .surround51
            config.surround.sourceMode = .cinematic
            // On 8GB M2 Mac, DBS-TIGER (4MB) is ultra-fast & safe alongside video upscaling; 16GB+ defaults to Bandit v2 DnR
            config.surround.model = hardware.isLowMemoryMac ? .dbsTigerDnR : .banditV2DnR
            if hardware.isLowMemoryMac && config.upscaleEngine == .seedVR2 {
                config.surround.executionMode = .sequentialInPipeline
                config.surround.hardwareDevice = .mps
            } else {
                config.surround.executionMode = .concurrentWithVideo
                config.surround.hardwareDevice = .auto
            }
            config.surround.keepOriginalAudioTrack = true
            config.surround.memorySafeFFmpegMix = hardware.isLowMemoryMac
            reasons.append("偵測到影片為 2.0 立體聲音軌，自動啟用 2TO5.1 影視劇三軌分離（\(config.surround.model.displayName)）升級 5.1 環繞聲，採「\(config.surround.executionMode.rawValue)」與畫質超分整合封裝（保留原 2.0 音軌供切換）。")
        }

        // 2. Frame Interpolation & SVFI Intelligence (Video & Animated GIF)
        if report.mediaType == .video {
            if meta.fps > 0 && meta.fps < 45.0 {
                config.interpolationEngine = .rife
                config.rifeModel = .rifeV46
                if meta.fps <= 25.5 {
                    config.interpolationMultiplier = 2
                    config.targetFPS = meta.fps * 2.0
                } else {
                    config.interpolationMultiplier = 2
                    config.targetFPS = min(60.0, meta.fps * 2.0)
                }
                config.rifeUHDMode = meta.height >= 1080
                config.svfi.sceneDetectionEnabled = true
                config.svfi.sceneThreshold = report.suggestedSceneThreshold

                reasons.append(String(
                    format: "原片幀率 %.2f fps，啟用 RIFE v4.6 補幀至 %.1f fps，並開啟 SVFI 轉場識別（閾值 %.2f）防止切鏡果凍鬼影。",
                    meta.fps, config.targetFPS ?? (meta.fps * 2.0), config.svfi.sceneThreshold
                ))

                if report.cadence.needsDedup {
                    config.svfi.dedupEnabled = true
                    config.svfi.dedupThreshold = report.contentType == .anime2D ? 0.0085 : 0.006
                    reasons.append("偵測到動漫重複幀（\(report.cadence.rawValue)），自動啟用 SVFI 抽幀去重以獲得絲滑連續動態。")
                } else {
                    config.svfi.dedupEnabled = false
                }
            } else {
                config.interpolationEngine = .none
                reasons.append("片源已為高幀率（≥48fps），自動關閉 RIFE 補幀。")
            }

            config.svfi.deinterlaceEnabled = meta.isInterlaced
            if meta.isInterlaced {
                reasons.append("自動開啟 bwdif 反交錯濾鏡消除橫向拉絲。")
            }

            // For <=540p 2D cel-anime, ALWAYS upscale to crisp lines FIRST before RIFE FPS interpolation (with UHD mode + dedup for speed)!
            // Interpolating blurry 480p MPEG blocks first smears cel lines; upscaling first produces razor-sharp motion!
            if (meta.height <= 540 && report.contentType == .anime2D && config.upscaleEngine != .none)
                || (meta.height < 360 && config.upscaleEngine != .none) {
                config.svfi.pipelineOrder = .upscaleThenInterpolate
                config.rifeUHDMode = true
                reasons.append("480p 賽璐珞／低清源採用「先畫質超分達標，後補幀」分步管線（並啟用 RIFE UHD 模式 + 動漫去重提速），確保 RIFE 在銳利黑線上插幀、徹底杜絕補幀糊線。")
            } else {
                config.svfi.pipelineOrder = .interpolateThenUpscale
                reasons.append("採用「先補幀後超分」極速管線（在原解析度執行 RIFE 光流比超分後快 8–16 倍，且省 70% GPU 記憶體）。")
            }

            config.svfi.preserveAudioAndSubtitles = true
        } else if report.mediaType == .animatedImage {
            config.interpolationEngine = (meta.fps > 0 && meta.fps < 24.0 && meta.frameCount >= 6) ? .rife : .none
            config.rifeModel = .rifeV46
            config.interpolationMultiplier = 2
            config.encoder.outputContainer = report.metadata.codecName == "webp" ? .webp : .gif
            reasons.append("動圖模式將自動採用兩段式調色盤最佳化 (palettegen/paletteuse) 確保色彩無損。")
        } else if report.mediaType == .image {
            config.interpolationEngine = .none
            config.encoder.outputContainer = .png
        }

        // 3. Hardware-Aware Tuning for Apple Silicon
        config.tileSize = hardware.recommendedTileSize(
            forWidth: meta.width,
            height: meta.height,
            engine: config.upscaleEngine
        )
        config.threadSpec = hardware.recommendedThreadSpec
        config.encoder.chunkFrames = hardware.recommendedChunkFrames

        if hardware.isLowMemoryMac && report.mediaType != .audio {
            warnings.append("偵測到 \(hardware.chipName) (\(hardware.totalMemoryGB)GB 統一記憶體)：已自動鎖定 Tile=\(config.tileSize)、分段快取=\(config.encoder.chunkFrames) 幀與執行緒=\(config.threadSpec)，防止記憶體溢出與硬碟爆滿。")
        }

        // 4. Apple VideoToolbox Hardware VBR Encoder Selection
        if report.mediaType == .video {
            config.encoder.videoEncoder = .hevcVideoToolbox
            config.encoder.rateControlMode = .vbr
            config.encoder.vbrTargetBitrateMbps = 0 // Smart adaptive VBR
            config.encoder.tenBitEnabled = meta.bitDepth >= 10 || report.bandingScore >= 28 || report.contentType == .anime2D
            config.encoder.quality = report.overallScore >= 75 ? 78 : 72
            let needsMKV = meta.subtitleStreamCount > 0 || meta.audioStreamCount > 1 || (config.surround.enabled && config.surround.outputCodec == .flac)
            config.encoder.outputContainer = needsMKV ? .mkv : .mp4
            if config.surround.enabled {
                config.surround.outputCodec = (config.encoder.outputContainer == .mkv) ? .flac : .eac3
            }
            if meta.audioStreamCount > 1 {
                let langs = meta.audioTracks.map { $0.language.isEmpty ? "#\($0.audioIndex + 1)" : $0.language.uppercased() }.joined(separator: "/")
                reasons.append("偵測到 MKV / 影片內含 \(meta.audioStreamCount) 條音訊軌（\(langs)），已自動選用 MKV 容器並預設保留全部多聲軌與語言標籤。")
            }
            if meta.subtitleStreamCount > 0 {
                reasons.append("偵測到 \(meta.subtitleStreamCount) 條內嵌字幕軌，自動選用 MKV 容器以完整無損封裝原始音軌與字幕。")
            }
            reasons.append("啟用 Apple Silicon HEVC VideoToolbox 硬體 VBR 可變碼率編碼\(config.encoder.tenBitEnabled ? " (10-bit 抗色帶)" : "")，極速輸出並兼顧體積與高動態畫質。")
        }

        // Compute output preview strings
        let outW: Int
        let outH: Int
        if report.mediaType == .audio {
            outW = 0
            outH = 0
        } else if config.upscaleEngine == .seedVR2, meta.width > 0, meta.height > 0 {
            let shortEdge = Double(min(meta.width, meta.height))
            let ratio = Double(config.seedVR2.targetResolution) / shortEdge
            outW = (Int((Double(meta.width) * ratio).rounded()) / 2) * 2
            outH = (Int((Double(meta.height) * ratio).rounded()) / 2) * 2
        } else {
            outW = meta.width * (config.upscaleEngine == .none ? 1 : config.scaleFactor)
            outH = meta.height * (config.upscaleEngine == .none ? 1 : config.scaleFactor)
        }
        let outRes = report.mediaType == .audio
            ? "\(config.surround.targetChannels.shortLabel) 環繞聲 (\(config.surround.outputCodec.rawValue.uppercased()))"
            : "\(outW)×\(outH)"
        let outFPS: String
        if report.mediaType == .audio {
            outFPS = "48 kHz 參考級混音"
        } else if report.mediaType == .image {
            outFPS = "靜態圖像"
        } else if config.interpolationEngine != .none {
            let finalFPS = config.targetFPS ?? (meta.fps * Double(config.interpolationMultiplier))
            outFPS = String(format: "%.2f fps", finalFPS)
        } else {
            outFPS = String(format: "%.2f fps", meta.fps)
        }

        let title = buildProfileTitle(report: report, config: config)
        let summary = buildSummary(report: report, config: config, outRes: outRes, outFPS: outFPS)

        return AutoRecommendation(
            profileTitle: title,
            summary: summary,
            reasons: reasons,
            warnings: warnings,
            recommendedConfig: config,
            estimatedOutputResolution: outRes,
            estimatedOutputFPS: outFPS
        )
    }

    private func chooseScaleFactor(height: Int, mediaType: MediaType, hardware: HardwareProfile) -> Int {
        if mediaType == .audio { return 1 }
        if mediaType == .image {
            if height <= 600 { return 4 }
            if height <= 1440 { return 2 }
            return 2
        }
        if height <= 480 {
            return hardware.isLowMemoryMac ? 3 : 4
        } else if height <= 720 {
            return 2
        } else if height <= 1080 {
            return 2
        } else {
            return 1
        }
    }

    private func buildProfileTitle(report: QualityAnalysisReport, config: ProcessingConfig) -> String {
        switch (report.contentType, report.qualityGrade) {
        case (.anime2D, .s), (.anime2D, .a):
            return "藍光動漫高保真 4K / 高幀方案"
        case (.anime2D, .b):
            return "番劇串流增強 · 去壓縮超分補幀方案"
        case (.anime2D, .c), (.anime2D, .d):
            return "老番 / 低清動漫深度修復方案"
        case (.illustration, _):
            return "二次元插畫精細修復放大方案"
        case (.cg3D, _):
            return "3D CG / 遊戲高幀銳化方案"
        case (.liveAction, .c), (.liveAction, .d):
            return "SeedVR2 擴散級實拍深度修復方案"
        case (.liveAction, _):
            return "實拍影像自然紋理重建方案"
        case (.audioTrack, _):
            return "2TO5.1 / 2TO7.1 AI 音訊環繞聲升混方案"
        }
    }

    private func buildSummary(report: QualityAnalysisReport, config: ProcessingConfig, outRes: String, outFPS: String) -> String {
        var parts: [String] = []
        if config.upscaleEngine == .seedVR2 {
            parts.append("SeedVR2 (\(config.seedVR2.model.rawValue)) → \(outRes)")
        } else if config.upscaleEngine != .none {
            parts.append("\(config.upscaleEngine.rawValue) \(config.scaleFactor)x → \(outRes)")
        }
        if config.faceRestoration.isEnabled {
            parts.append("人臉修復 (\(config.faceRestoration.engine.shortLabel))")
        }
        if config.lora.isActive {
            parts.append("LoRA ×\(config.lora.activeAdapters.count)")
        }
        if config.interpolationEngine != .none {
            var interp = "\(config.rifeModel.rawValue) → \(outFPS)"
            if config.svfi.dedupEnabled { interp += " (含去重+轉場保護)" }
            else if config.svfi.sceneDetectionEnabled { interp += " (含轉場保護)" }
            parts.append(interp)
        }
        if config.audioSR.enabled {
            parts.append("AudioSR 48kHz (\(config.audioSR.modelVariant.rawValue))")
        }
        if config.surround.enabled {
            parts.append("2TO\(config.surround.targetChannels.shortLabel) (\(config.surround.model.rawValue) · \(config.surround.outputCodec.rawValue.uppercased()))")
        }
        if config.fxSound.enabled {
            parts.append("FxSound (\(config.fxSound.preset.rawValue))")
        }
        if parts.isEmpty {
            return "保持原始解析度與幀率，進行 Apple 硬體高品質重編碼。"
        }
        return parts.joined(separator: "  +  ")
    }
}
