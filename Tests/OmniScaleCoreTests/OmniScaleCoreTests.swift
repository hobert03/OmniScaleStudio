import XCTest
import CoreGraphics
@testable import OmniScaleCore

final class OmniScaleCoreTests: XCTestCase {

    func testAutoRecommendationForLowBitrateWebAnime() {
        let meta = MediaMetadata(
            width: 1280,
            height: 720,
            fps: 23.976,
            rFrameRate: 23.976,
            isVFR: false,
            durationSeconds: 1440,
            frameCount: 34525,
            bitrateBps: 900_000,
            codecName: "h264",
            pixelFormat: "yuv420p",
            bitDepth: 8,
            colorSpace: "bt709",
            isHDR: false,
            isInterlaced: false,
            audioStreamCount: 1,
            subtitleStreamCount: 2,
            fileSizeBytes: 162_000_000
        )

        let report = QualityAnalysisReport(
            mediaType: .video,
            metadata: meta,
            contentType: .anime2D,
            animeConfidence: 0.88,
            liveActionConfidence: 0.06,
            cg3DConfidence: 0.06,
            overallScore: 48,
            qualityGrade: .c,
            sharpnessScore: 42,
            noiseScore: 34,
            blockinessScore: 65,
            bandingScore: 40,
            flatRegionRatio: 0.68,
            lineArtRatio: 0.34,
            duplicateFrameRatio: 0.46,
            cadence: .animeTwos,
            averageMotionScore: 28,
            detectedSceneCuts: 3,
            suggestedSceneThreshold: 0.22,
            diagnosticTags: ["2D 動漫"],
            summaryNotes: []
        )

        let m2_8gb = HardwareProfile(
            chipName: "Apple M2",
            architecture: "arm64",
            totalMemoryGB: 8,
            processorCount: 8,
            availableDiskGB: 70
        )

        let rec = AutoRecommendationEngine().recommend(for: report, hardware: m2_8gb)
        XCTAssertEqual(rec.recommendedConfig.upscaleEngine, .realCUGAN)
        XCTAssertEqual(rec.recommendedConfig.realCUGANDenoise, .denoise3x)
        XCTAssertEqual(rec.recommendedConfig.scaleFactor, 2)
        XCTAssertEqual(rec.recommendedConfig.interpolationEngine, .rife)
        XCTAssertTrue(rec.recommendedConfig.svfi.dedupEnabled)
        XCTAssertTrue(rec.recommendedConfig.svfi.sceneDetectionEnabled)
        XCTAssertEqual(rec.recommendedConfig.encoder.outputContainer, .mkv) // Preserves subtitles!
        XCTAssertEqual(rec.recommendedConfig.encoder.videoEncoder, .hevcVideoToolbox)
        XCTAssertTrue(rec.recommendedConfig.encoder.tenBitEnabled)
        XCTAssertGreaterThan(rec.recommendedConfig.tileSize, 0)
    }

    func testAutoRecommendationForLiveActionChoosesRealESRGAN() {
        let meta = MediaMetadata(
            width: 1280,
            height: 720,
            fps: 30.0,
            durationSeconds: 120,
            frameCount: 3600,
            bitrateBps: 4_500_000,
            codecName: "h264",
            audioStreamCount: 1,
            subtitleStreamCount: 0
        )

        let report = QualityAnalysisReport(
            mediaType: .video,
            metadata: meta,
            contentType: .liveAction,
            animeConfidence: 0.10,
            liveActionConfidence: 0.82,
            cg3DConfidence: 0.08,
            overallScore: 72,
            qualityGrade: .a,
            sharpnessScore: 68,
            noiseScore: 22,
            blockinessScore: 15,
            bandingScore: 10,
            flatRegionRatio: 0.16,
            lineArtRatio: 0.04,
            duplicateFrameRatio: 0.02,
            cadence: .fullMotion,
            averageMotionScore: 40,
            detectedSceneCuts: 1,
            suggestedSceneThreshold: 0.24,
            diagnosticTags: [],
            summaryNotes: []
        )

        let rec = AutoRecommendationEngine().recommend(for: report)
        XCTAssertEqual(rec.recommendedConfig.upscaleEngine, .realESRGAN)
        XCTAssertFalse(rec.recommendedConfig.svfi.dedupEnabled)
        XCTAssertTrue(rec.recommendedConfig.svfi.sceneDetectionEnabled)
    }

    func testAutoRecommendationForSeverelyDegradedLiveActionChoosesSeedVR2() {
        let meta = MediaMetadata(
            width: 640,
            height: 480,
            fps: 25.0,
            durationSeconds: 60,
            frameCount: 1500,
            bitrateBps: 450_000,
            codecName: "h264",
            audioStreamCount: 1,
            subtitleStreamCount: 0
        )

        let report = QualityAnalysisReport(
            mediaType: .video,
            metadata: meta,
            contentType: .liveAction,
            animeConfidence: 0.08,
            liveActionConfidence: 0.84,
            cg3DConfidence: 0.08,
            overallScore: 34,
            qualityGrade: .d,
            sharpnessScore: 24,
            noiseScore: 52,
            blockinessScore: 68,
            bandingScore: 20,
            flatRegionRatio: 0.14,
            lineArtRatio: 0.02,
            duplicateFrameRatio: 0.01,
            cadence: .fullMotion,
            averageMotionScore: 35,
            detectedSceneCuts: 2,
            suggestedSceneThreshold: 0.24,
            diagnosticTags: [],
            summaryNotes: []
        )

        let m2_8gb = HardwareProfile(
            chipName: "Apple M2",
            architecture: "arm64",
            totalMemoryGB: 8,
            processorCount: 8,
            availableDiskGB: 70
        )
        let rec8 = AutoRecommendationEngine().recommend(for: report, hardware: m2_8gb)
        XCTAssertEqual(rec8.recommendedConfig.upscaleEngine, .seedVR2)
        XCTAssertEqual(rec8.recommendedConfig.seedVR2.model, .dit3BQ4)
        XCTAssertEqual(rec8.recommendedConfig.seedVR2.batchSize, 1)
        XCTAssertTrue(rec8.recommendedConfig.seedVR2.vaeTiling)
        XCTAssertEqual(rec8.recommendedConfig.seedVR2.colorCorrection, .lab)

        let m3Max_36gb = HardwareProfile(
            chipName: "Apple M3 Max",
            architecture: "arm64",
            totalMemoryGB: 36,
            processorCount: 16,
            availableDiskGB: 500
        )
        let rec36 = AutoRecommendationEngine().recommend(for: report, hardware: m3Max_36gb)
        XCTAssertEqual(rec36.recommendedConfig.upscaleEngine, .seedVR2)
        XCTAssertEqual(rec36.recommendedConfig.seedVR2.model, .dit7BQ4)
        XCTAssertEqual(rec36.recommendedConfig.seedVR2.batchSize, 13)
        XCTAssertEqual(SeedVR2Settings.normalizeBatchSize(7), 9)
        XCTAssertEqual(SeedVR2Settings.normalizeBatchSize(1), 1)
    }

    func testAutoRecommendationEnablesConcurrentSurroundForStereoVideoAndMusicForAudio() {
        let m2_8gb = HardwareProfile(
            chipName: "Apple M2",
            architecture: "arm64",
            totalMemoryGB: 8,
            processorCount: 8,
            availableDiskGB: 70
        )

        // 1. Stereo 2.0 Video -> automatically enables concurrent 2TO5.1 DBS-TIGER
        let stereoVidMeta = MediaMetadata(
            width: 1280,
            height: 720,
            fps: 24.0,
            durationSeconds: 120,
            frameCount: 2880,
            bitrateBps: 2_000_000,
            codecName: "h264",
            audioStreamCount: 1,
            subtitleStreamCount: 0,
            audioChannels: 2,
            audioChannelLayout: "stereo",
            audioCodec: "aac",
            audioSampleRate: 48000
        )
        let vidReport = QualityAnalysisReport(
            mediaType: .video,
            metadata: stereoVidMeta,
            contentType: .anime2D,
            animeConfidence: 0.9,
            liveActionConfidence: 0.05,
            cg3DConfidence: 0.05,
            overallScore: 68,
            qualityGrade: .b,
            sharpnessScore: 55,
            noiseScore: 20,
            blockinessScore: 30,
            bandingScore: 20,
            flatRegionRatio: 0.65,
            lineArtRatio: 0.30,
            duplicateFrameRatio: 0.4,
            cadence: .animeTwos,
            averageMotionScore: 25,
            detectedSceneCuts: 2,
            suggestedSceneThreshold: 0.22,
            diagnosticTags: [],
            summaryNotes: []
        )
        let vidRec = AutoRecommendationEngine().recommend(for: vidReport, hardware: m2_8gb)
        XCTAssertTrue(vidRec.recommendedConfig.surround.enabled)
        XCTAssertEqual(vidRec.recommendedConfig.surround.targetChannels, .surround51)
        XCTAssertEqual(vidRec.recommendedConfig.surround.model, .dbsTigerDnR)
        XCTAssertEqual(vidRec.recommendedConfig.surround.executionMode, .concurrentWithVideo)
        XCTAssertEqual(vidRec.recommendedConfig.surround.hardwareDevice, .auto)

        // 2. Pure Stereo Audio -> automatically enables BS-RoFormer Music 5.1 FLAC
        let audioMeta = MediaMetadata(
            durationSeconds: 210,
            bitrateBps: 320_000,
            codecName: "mp3",
            audioStreamCount: 1,
            audioChannels: 2,
            audioChannelLayout: "stereo",
            audioCodec: "mp3",
            audioSampleRate: 44100
        )
        let audioReport = QualityAnalysisReport(
            mediaType: .audio,
            metadata: audioMeta,
            contentType: .audioTrack,
            animeConfidence: 0,
            liveActionConfidence: 0,
            cg3DConfidence: 0,
            overallScore: 78,
            qualityGrade: .a,
            sharpnessScore: 78,
            noiseScore: 15,
            blockinessScore: 10,
            bandingScore: 0,
            flatRegionRatio: 0,
            lineArtRatio: 0,
            duplicateFrameRatio: 0,
            cadence: .staticImage,
            averageMotionScore: 0,
            detectedSceneCuts: 0,
            suggestedSceneThreshold: 0.24,
            diagnosticTags: [],
            summaryNotes: []
        )
        let audioRec = AutoRecommendationEngine().recommend(for: audioReport, hardware: m2_8gb)
        XCTAssertEqual(audioRec.recommendedConfig.upscaleEngine, .none)
        XCTAssertTrue(audioRec.recommendedConfig.surround.enabled)
        XCTAssertEqual(audioRec.recommendedConfig.surround.model, .bsRoformerSW)
        XCTAssertEqual(audioRec.recommendedConfig.surround.outputCodec, .flac)
    }

    func testRealCUGANParamNormalizationPreventsInvalidWeights() {
        let pipeline = ProcessingPipeline()
        // models-pro does not ship 4x; must normalize to models-se 4x
        let (m1, s1, n1) = pipeline.normalizeRealCUGANParams(model: .modelsPro, scale: 4, denoise: .denoise2x)
        XCTAssertEqual(m1, .modelsSE)
        XCTAssertEqual(s1, 4)
        XCTAssertEqual(n1, .denoise3x)

        // models-pro 2x denoise1x normalizes to conservative (0)
        let (m2, s2, n2) = pipeline.normalizeRealCUGANParams(model: .modelsPro, scale: 2, denoise: .denoise1x)
        XCTAssertEqual(m2, .modelsPro)
        XCTAssertEqual(s2, 2)
        XCTAssertEqual(n2, .conservative)
    }

    func testSyntheticAnimeImageSpatialMetrics() {
        // Create a synthetic 256x256 cel-shaded anime-like image: large flat bright sky + crisp dark outlines
        let w = 256, h = 256
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                let idx = (y * w + x) * 4
                let isLine = (x == 128 || x == 129 || y == 128 || y == 129)
                if isLine {
                    pixels[idx] = 15; pixels[idx + 1] = 15; pixels[idx + 2] = 20; pixels[idx + 3] = 255
                } else if y < 128 {
                    pixels[idx] = 110; pixels[idx + 1] = 190; pixels[idx + 2] = 245; pixels[idx + 3] = 255
                } else {
                    pixels[idx] = 250; pixels[idx + 1] = 215; pixels[idx + 2] = 195; pixels[idx + 3] = 255
                }
            }
        }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: &pixels,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        let cgImg = ctx.makeImage()!

        let metrics = FrameMetricsEngine.analyzeSpatialMetrics(image: cgImg)
        XCTAssertGreaterThan(metrics.flatRegionRatio, 0.85)
        XCTAssertGreaterThan(metrics.colorQuantizationScore, 0.85)
        XCTAssertLessThan(metrics.noiseScore, 5.0)
        XCTAssertLessThan(metrics.blockinessScore, 10.0)
    }

    func testOutputQualityInspectorDetectsDefectsAndAutoRemediates() {
        let inspector = OutputQualityInspector()

        // Case 1: Over-smoothed anime output -> should fail QC and step down Real-CUGAN denoise + upgrade to Pro
        var cfg = ProcessingConfig()
        cfg.upscaleEngine = .realCUGAN
        cfg.realCUGANModel = .modelsSE
        cfg.realCUGANDenoise = .denoise3x
        cfg.scaleFactor = 2
        cfg.outputQC = OutputQCSettings(mode: .preflightSample, sampleDurationSeconds: 20, minPassScore: 72, autoReprocessIfPoor: true)

        let blurryReport = inspector.evaluateMetrics(
            sampleStartSeconds: 120,
            sampleDurationSeconds: 20,
            sourceSharpness: 52,
            sourceNoise: 18,
            outputSharpness: 28,
            outputNoise: 6,
            outputBlockiness: 8,
            outputBanding: 35,
            colorShiftDelta: 5,
            temporalSmoothnessScore: 88,
            config: cfg
        )
        XCTAssertFalse(blurryReport.passed)
        XCTAssertTrue(blurryReport.detectedDefects.contains(.overSmoothed))
        XCTAssertTrue(blurryReport.detectedDefects.contains(.bandingDetected))

        let (fixedCfg, changes) = inspector.remediate(config: cfg, basedOn: blurryReport, contentType: .anime2D)
        XCTAssertEqual(fixedCfg.realCUGANDenoise, .denoise1x)
        XCTAssertEqual(fixedCfg.realCUGANModel, .modelsPro)
        XCTAssertTrue(fixedCfg.encoder.tenBitEnabled)
        XCTAssertGreaterThanOrEqual(fixedCfg.encoder.quality, 80)
        XCTAssertFalse(changes.isEmpty)

        // Case 2: Temporal ghosting + residual blockiness -> tightens scene threshold & boosts denoise
        var ghostCfg = ProcessingConfig()
        ghostCfg.upscaleEngine = .realCUGAN
        ghostCfg.realCUGANDenoise = .noDenoise
        ghostCfg.interpolationEngine = .rife
        ghostCfg.svfi.sceneThreshold = 0.24
        let ghostReport = inspector.evaluateMetrics(
            sampleStartSeconds: 60,
            sampleDurationSeconds: 30,
            sourceSharpness: 45,
            sourceNoise: 15,
            outputSharpness: 58,
            outputNoise: 16,
            outputBlockiness: 42,
            outputBanding: 10,
            colorShiftDelta: 4,
            temporalSmoothnessScore: 48,
            config: ghostCfg
        )
        XCTAssertFalse(ghostReport.passed)
        XCTAssertTrue(ghostReport.detectedDefects.contains(.residualBlockiness))
        XCTAssertTrue(ghostReport.detectedDefects.contains(.temporalGhosting))

        let (fixedGhostCfg, _) = inspector.remediate(config: ghostCfg, basedOn: ghostReport, contentType: .anime2D)
        XCTAssertEqual(fixedGhostCfg.realCUGANDenoise, .denoise3x)
        XCTAssertLessThan(fixedGhostCfg.svfi.sceneThreshold, 0.24)

        // Case 3: Crisp, clean, color-faithful output passes QC!
        let passReport = inspector.evaluateMetrics(
            sampleStartSeconds: 120,
            sampleDurationSeconds: 20,
            sourceSharpness: 42,
            sourceNoise: 25,
            outputSharpness: 68,
            outputNoise: 8,
            outputBlockiness: 6,
            outputBanding: 8,
            colorShiftDelta: 3,
            temporalSmoothnessScore: 90,
            config: fixedCfg
        )
        XCTAssertTrue(passReport.passed)
        XCTAssertGreaterThanOrEqual(passReport.score, 72.0)
        XCTAssertTrue(passReport.detectedDefects.isEmpty)
    }

    func testVBRBitrateCalculationAndM4SpeedTuning() {
        let enc = EncoderSettings(videoEncoder: .hevcVideoToolbox, rateControlMode: .vbr, vbrTargetBitrateMbps: 0, quality: 72)
        let vbr1080 = enc.resolvedVBRBitratesKbps(outputWidth: 1920, outputHeight: 1080, outputFPS: 30)
        let vbr4k60 = enc.resolvedVBRBitratesKbps(outputWidth: 3840, outputHeight: 2160, outputFPS: 60)
        XCTAssertGreaterThan(vbr1080.target, 5000)
        XCTAssertGreaterThan(vbr4k60.target, vbr1080.target * 2)
        XCTAssertEqual(vbr1080.maxrate, Int((Double(vbr1080.target) * 1.75).rounded()))

        let customEnc = EncoderSettings(videoEncoder: .hevcVideoToolbox, rateControlMode: .vbr, vbrTargetBitrateMbps: 18.0)
        let customVBR = customEnc.resolvedVBRBitratesKbps(outputWidth: 1920, outputHeight: 1080, outputFPS: 60)
        XCTAssertEqual(customVBR.target, 18000)
        XCTAssertEqual(customVBR.maxrate, 31500)

        let m4_16gb = HardwareProfile(
            chipName: "Apple M4",
            architecture: "arm64",
            totalMemoryGB: 16,
            processorCount: 10,
            availableDiskGB: 200
        )
        XCTAssertEqual(m4_16gb.recommendedTileSize(forWidth: 640, height: 480, engine: .realCUGAN), 0)
        XCTAssertEqual(m4_16gb.recommendedThreadSpec, "4:4:4")
        XCTAssertEqual(m4_16gb.recommendedChunkFrames, 300)
    }

    func testAudioQualityInspectorInputOutputScoringAndRemediation() {
        let inspector = AudioQualityInspector()

        let inputGood = inspector.evaluateAudioMetrics(
            isOutputCheck: false,
            channels: 2,
            channelLayout: "2.0 立體聲",
            sampleRate: 48000,
            codecName: "flac",
            bitrateKbps: 1100,
            integratedLUFS: -16.2,
            loudnessRangeLU: 8.5,
            truePeakDBTP: -1.2,
            dynamicRangeDB: 13.5,
            activeChannelCount: 2,
            expectedChannels: nil,
            referenceInputReport: nil
        )
        XCTAssertTrue(inputGood.passed)
        XCTAssertGreaterThanOrEqual(inputGood.score, 90.0)

        // Poor 5.1 output: clipping + dead surround channels + loudness drop
        let outputPoor = inspector.evaluateAudioMetrics(
            isOutputCheck: true,
            channels: 6,
            channelLayout: "5.1 環繞聲",
            sampleRate: 48000,
            codecName: "aac",
            bitrateKbps: 192,
            integratedLUFS: -26.0,
            loudnessRangeLU: 5.0,
            truePeakDBTP: 0.4,
            dynamicRangeDB: 9.0,
            activeChannelCount: 3,
            expectedChannels: 6,
            referenceInputReport: inputGood
        )
        XCTAssertFalse(outputPoor.passed)
        XCTAssertTrue(outputPoor.detectedDefects.contains(.clippingDistortion))
        XCTAssertTrue(outputPoor.detectedDefects.contains(.deadSurroundChannel))
        XCTAssertTrue(outputPoor.detectedDefects.contains(.loudnessDrop))

        var cfg = ProcessingConfig()
        cfg.surround.enabled = true
        cfg.surround.model = .dbsTigerDnR
        cfg.surround.outputCodec = .aac
        cfg.surround.memorySafeFFmpegMix = true
        let (fixed, changes) = inspector.remediateAudioConfig(current: cfg, report: outputPoor, mediaType: .video)
        XCTAssertEqual(fixed.surround.model, .banditV2DnR)
        XCTAssertEqual(fixed.surround.outputCodec, .flac)
        XCTAssertFalse(fixed.surround.memorySafeFFmpegMix)
        XCTAssertFalse(changes.isEmpty)

        // Clean 5.1 FLAC output passes cleanly
        let outputGood = inspector.evaluateAudioMetrics(
            isOutputCheck: true,
            channels: 6,
            channelLayout: "5.1 環繞聲",
            sampleRate: 48000,
            codecName: "flac",
            bitrateKbps: 2800,
            integratedLUFS: -17.0,
            loudnessRangeLU: 8.2,
            truePeakDBTP: -1.0,
            dynamicRangeDB: 13.0,
            activeChannelCount: 6,
            expectedChannels: 6,
            referenceInputReport: inputGood
        )
        XCTAssertTrue(outputGood.passed)
        XCTAssertGreaterThanOrEqual(outputGood.score, 90.0)

        // Quiet Blu-ray 5.1 dialogue (-31 LUFS, -2.5 dBTP, DR 14 dB) passes as Grade A (not falsely flagged as loudnessDrop!)
        let cinemaDialogue = inspector.evaluateAudioMetrics(
            isOutputCheck: false, channels: 6, channelLayout: "5.1", sampleRate: 48000,
            codecName: "ac3", bitrateKbps: 640, integratedLUFS: -31.0, loudnessRangeLU: 10.0,
            truePeakDBTP: -2.5, dynamicRangeDB: 14.0, activeChannelCount: 6,
            expectedChannels: nil, referenceInputReport: nil, minPassScore: 65.0
        )
        XCTAssertTrue(cinemaDialogue.passed)
        XCTAssertFalse(cinemaDialogue.detectedDefects.contains(.loudnessDrop))
        XCTAssertEqual(cinemaDialogue.grade, .a)

        // Legacy lossy Dolby Digital 2.0 (AC-3 2.0 192k = B+, 256k = A-) MUST NEVER reach S / A+ / A!
        let dd20_192 = inspector.evaluateAudioMetrics(
            isOutputCheck: false, channels: 2, channelLayout: "2.0", sampleRate: 48000,
            codecName: "ac3", bitrateKbps: 192, integratedLUFS: -18.0, loudnessRangeLU: 7.5,
            truePeakDBTP: -1.5, dynamicRangeDB: 12.0, activeChannelCount: 2,
            expectedChannels: nil, referenceInputReport: nil, minPassScore: 65.0
        )
        XCTAssertTrue(dd20_192.passed)
        XCTAssertEqual(dd20_192.audioGrade, .bPlus)

        let dd20_256 = inspector.evaluateAudioMetrics(
            isOutputCheck: false, channels: 2, channelLayout: "2.0", sampleRate: 48000,
            codecName: "ac3", bitrateKbps: 256, integratedLUFS: -18.0, loudnessRangeLU: 7.5,
            truePeakDBTP: -1.5, dynamicRangeDB: 12.0, activeChannelCount: 2,
            expectedChannels: nil, referenceInputReport: nil, minPassScore: 65.0
        )
        XCTAssertTrue(dd20_256.passed)
        XCTAssertEqual(dd20_256.audioGrade, .aMinus)

        // High-tier lossy E-AC-3 5.1 640k reaches A+ (86-91), while lossless FLAC 5.1 reaches S (>=92)
        let eac3_51 = inspector.evaluateAudioMetrics(
            isOutputCheck: false, channels: 6, channelLayout: "5.1", sampleRate: 48000,
            codecName: "eac3", bitrateKbps: 640, integratedLUFS: -20.0, loudnessRangeLU: 8.5,
            truePeakDBTP: -1.5, dynamicRangeDB: 13.0, activeChannelCount: 6,
            expectedChannels: nil, referenceInputReport: nil, minPassScore: 65.0
        )
        XCTAssertEqual(eac3_51.audioGrade, .aPlus)
        XCTAssertEqual(outputGood.audioGrade, .s)
        XCTAssertEqual(outputPoor.audioGrade, .c)
    }

    func testBlurry480pAnimeChoosesRealESRGANx4plusAnimeWithCASAntiBlur() {
        let meta = MediaMetadata(
            width: 640,
            height: 480,
            fps: 25.0,
            durationSeconds: 1311,
            frameCount: 32781,
            bitrateBps: 750_000,
            codecName: "h264",
            audioStreamCount: 1,
            subtitleStreamCount: 0,
            audioChannels: 2,
            audioChannelLayout: "stereo",
            audioCodec: "aac",
            audioSampleRate: 48000
        )
        let report = QualityAnalysisReport(
            mediaType: .video,
            metadata: meta,
            contentType: .anime2D,
            animeConfidence: 0.90,
            liveActionConfidence: 0.05,
            cg3DConfidence: 0.05,
            overallScore: 35,
            qualityGrade: .d,
            sharpnessScore: 36,
            noiseScore: 22,
            blockinessScore: 68,
            bandingScore: 25,
            flatRegionRatio: 0.72,
            lineArtRatio: 0.30,
            duplicateFrameRatio: 0.48,
            cadence: .animeTwos,
            averageMotionScore: 26,
            detectedSceneCuts: 2,
            suggestedSceneThreshold: 0.22,
            diagnosticTags: [],
            summaryNotes: []
        )

        let m4_16gb = HardwareProfile(chipName: "Apple M4", architecture: "arm64", totalMemoryGB: 16, processorCount: 10, availableDiskGB: 200)
        let rec = AutoRecommendationEngine().recommend(for: report, hardware: m4_16gb)
        XCTAssertEqual(rec.recommendedConfig.upscaleEngine, .realESRGAN)
        XCTAssertEqual(rec.recommendedConfig.realESRGANModel, .x4plusAnime)
        XCTAssertEqual(rec.recommendedConfig.modelStack, .celAnimeAdaptiveHybrid)
        XCTAssertEqual(rec.recommendedConfig.scaleFactor, 4)
        XCTAssertEqual(rec.recommendedConfig.sharpnessMode, .celLineRestore)
        XCTAssertEqual(rec.recommendedConfig.svfi.pipelineOrder, .upscaleThenInterpolate)
        XCTAssertTrue(rec.recommendedConfig.rifeUHDMode)
        XCTAssertTrue(rec.recommendedConfig.outputQC.stagedQualityFirstBeforeFPS)
        XCTAssertTrue(rec.recommendedConfig.outputQC.adaptiveSegmentModelRouting)
        XCTAssertEqual(rec.recommendedConfig.encoder.rateControlMode, .vbr)
        XCTAssertTrue(rec.recommendedConfig.nvidiaVFX.preFilterEnabled)
    }

    func testCelAnimeStrictQCCatchesSoftInkLinesAndEscalates() {
        let inspector = OutputQualityInspector()
        var cfg = ProcessingConfig()
        cfg.upscaleEngine = .realCUGAN
        cfg.scaleFactor = 4
        cfg.modelStack = .none
        cfg.sharpnessMode = .natural
        cfg.outputQC.allowModelStacking = true

        // Generic sharpness looks okay (52), but actual cel ink lines are soft/mushy (41) -> MUST fail QC!
        let softCelReport = inspector.evaluateMetrics(
            sampleStartSeconds: 60,
            sampleDurationSeconds: 20,
            sourceSharpness: 44,
            sourceNoise: 14,
            outputSharpness: 52,
            celLineCrispness: 41,
            outputNoise: 10,
            outputBlockiness: 12,
            outputBanding: 10,
            colorShiftDelta: 3,
            temporalSmoothnessScore: 88,
            config: cfg
        )
        XCTAssertFalse(softCelReport.passed)
        XCTAssertTrue(softCelReport.detectedDefects.contains(.overSmoothed))

        let (rem1, changes1) = inspector.remediate(config: cfg, basedOn: softCelReport, contentType: .anime2D)
        XCTAssertEqual(rem1.modelStack, .celAnimeAdaptiveHybrid)
        XCTAssertEqual(rem1.sharpnessMode, .celLineRestore)
        XCTAssertFalse(changes1.isEmpty)
    }

    func testSLVFlashVSRAndNVIDIAVFXCoreSettings() {
        let slv = SLVSettings(model: .nomosUniSPAN4x, useCoreMLONNX: true, halfPrecisionFP16: true)
        XCTAssertEqual(slv.model.nativeScale, 4)

        let fv = FlashVSRSettings(preset: .turbo, temporalCompression: 3, colorFix: true, decodeEvery: 24)
        XCTAssertEqual(fv.temporalCompression, 4) // Clamped to valid {1, 2, 4}

        let vfx = NVIDIAVFXSettings(preFilterEnabled: true, effectMode: .artifactReductionAndSuperRes, artifactReductionLevel: 1, strength: 0.7, denoiseStrength: 0.4)
        let graph = vfx.macOSPreFilterGraph ?? ""
        XCTAssertTrue(graph.contains("deblock=filter=strong"))
        XCTAssertTrue(graph.contains("hqdn3d="))

        let rc = ReCaVSRSettings(decoderMode: .flashDecoder, cacheBudget: .balanced, blockFrames: 8, recycledLatents: true, useFP16: true, colorFix: true)
        XCTAssertEqual(rc.blockFrames, 8)
        XCTAssertEqual(rc.decoderMode, .flashDecoder)
        XCTAssertEqual(EngineKind.recaVSR.downloadURL?.absoluteString, "https://github.com/kopperx/ReCaVSR/archive/refs/heads/main.zip")
        XCTAssertTrue(ModelStackPreset.allCases.contains(.crossSeriesAutoMix))
        XCTAssertTrue(ModelStackPreset.allCases.contains(.recaVSRThenESRGANAnime))
        XCTAssertTrue(ModelStackPreset.allCases.contains(.recaVSRThenSLVSpan))
        XCTAssertTrue(ModelStackPreset.allCases.contains(.cuganProThenReCaVSR))
    }

    func testSDR2HDREngineCurvesLUTsAndFiltergraphs() throws {
        let engine = SDR2HDREngine()
        // Verify SMPTE ST.2084 PQ anchor points: 0 nits -> 0, 1000 nits -> ~0.7518, 10000 nits -> 1.0
        XCTAssertEqual(SDR2HDREngine.pqEncode(nits: 0), 0.0, accuracy: 1e-6)
        XCTAssertEqual(SDR2HDREngine.pqEncode(nits: 1000), 0.7518, accuracy: 0.002)
        XCTAssertEqual(SDR2HDREngine.pqEncode(nits: 10000), 1.0, accuracy: 1e-5)

        // Verify all 4 styles generate valid LUTs & FFmpeg filtergraphs cleanly
        for style in SDR2HDRStyle.allCases {
            let hdr = SDR2HDRSettings(enabled: true, style: style)
            let spec = try engine.buildFilterSpec(
                settings: hdr,
                preFilters: [],
                outputWidth: 1920,
                outputHeight: 1080,
                outputPixFmt: "p010le"
            )
            if style == .adaptive {
                XCTAssertTrue(spec.isComplexGraph)
                XCTAssertTrue(spec.filterArgument.contains("maskedmerge"))
                XCTAssertEqual(spec.outputStreamLabel, "[hdrout]")
            } else {
                XCTAssertFalse(spec.isComplexGraph)
                XCTAssertTrue(spec.filterArgument.contains("smpte2084"))
                XCTAssertTrue(spec.filterArgument.contains("bt2020"))
            }
        }
    }

    func testTopazVideoAIInputAndOutputHandoffAdvisor() {
        let advisor = TopazAdvisorEngine()
        let meta = MediaMetadata(
            width: 640, height: 480, fps: 25.0, durationSeconds: 600, frameCount: 15000,
            bitrateBps: 800_000, codecName: "h264", audioStreamCount: 1, subtitleStreamCount: 0,
            audioChannels: 2, audioChannelLayout: "stereo", audioCodec: "aac", audioSampleRate: 48000
        )
        let report = QualityAnalysisReport(
            mediaType: .video, metadata: meta, contentType: .anime2D,
            animeConfidence: 0.92, liveActionConfidence: 0.04, cg3DConfidence: 0.04,
            overallScore: 40, qualityGrade: .d, sharpnessScore: 38, noiseScore: 24,
            blockinessScore: 62, bandingScore: 26, flatRegionRatio: 0.72, lineArtRatio: 0.30,
            duplicateFrameRatio: 0.45, cadence: .animeTwos, averageMotionScore: 24,
            detectedSceneCuts: 2, suggestedSceneThreshold: 0.22, diagnosticTags: [], summaryNotes: []
        )

        // 1. Input Handoff (Topaz -> OmniScale): clip is still 480p & soft (sharpness 38, blockiness 62) -> smartly enables 2x secondary super-res + keeps RIFE & 2TO5.1
        let inConfig = advisor.applyHandoffPreset(to: ProcessingConfig(), direction: .inputHandoff, report: report)
        XCTAssertEqual(inConfig.topazHandoff.direction, .inputHandoff)
        XCTAssertEqual(inConfig.upscaleEngine, .realESRGAN)
        XCTAssertEqual(inConfig.scaleFactor, 2)
        XCTAssertEqual(inConfig.sharpnessMode, .celLineRestore)
        XCTAssertEqual(inConfig.interpolationEngine, .rife)
        XCTAssertTrue(inConfig.surround.enabled)

        let inAdvice = advisor.advise(for: report, direction: .inputHandoff, config: inConfig)
        XCTAssertEqual(inAdvice.direction, .inputHandoff)
        XCTAssertTrue(inAdvice.copyableSummary.contains("Sharpen"))
        XCTAssertGreaterThan(inAdvice.sliders.antiAliasDeblur, 30)

        // 2. Output Handoff (OmniScale -> Topaz): sets ProRes 422 HQ .mov master & VFX pre-clean, gives exact Topaz recipe
        var baseOut = ProcessingConfig()
        baseOut.topazHandoff.outputPreUpscale2x = true
        let outConfig = advisor.applyHandoffPreset(to: baseOut, direction: .outputHandoff, report: report)
        XCTAssertEqual(outConfig.topazHandoff.direction, .outputHandoff)
        XCTAssertEqual(outConfig.encoder.videoEncoder, .prores)
        XCTAssertEqual(outConfig.encoder.outputContainer, .mov)
        XCTAssertTrue(outConfig.nvidiaVFX.preFilterEnabled)

        let outAdvice = advisor.advise(for: report, direction: .outputHandoff, config: outConfig)
        XCTAssertEqual(outAdvice.direction, .outputHandoff)
        XCTAssertTrue(outAdvice.primaryModel.contains("Gaia CG") || outAdvice.primaryModel.contains("Proteus"))
        XCTAssertLessThan(outAdvice.sliders.revertCompression, 30) // Reduced because OmniScale pre-cleaned!
    }

    func testHDRToDolbyVisionDynamicL1AnalysisAndJSON() throws {
        // Verify 12-bit PQ <-> nits round-trip
        let pq1000 = DolbyVisionEncoder.nitsToPQ12(1000.0)
        XCTAssertEqual(pq1000, 3079, accuracy: 8)
        XCTAssertEqual(DolbyVisionEncoder.pq12ToNits(pq1000), 1000.0, accuracy: 25.0)

        // Synthetic FFmpeg signalstats + scdet dump with 2 scenes (dark scene 15 frames + bright scene 15 frames)
        var lines: [String] = []
        for f in 0..<15 {
            lines.append("frame:\(f) pts:\(f)")
            lines.append("lavfi.scd.score=\(f == 0 ? "0.0" : "2.1")")
            lines.append("lavfi.signalstats.YMIN=70")
            lines.append("lavfi.signalstats.YAVG=240")
            lines.append("lavfi.signalstats.YMAX=500")
        }
        for f in 15..<30 {
            lines.append("frame:\(f) pts:\(f)")
            lines.append("lavfi.scd.score=\(f == 15 ? "38.5" : "1.8")")
            lines.append("lavfi.signalstats.YMIN=100")
            lines.append("lavfi.signalstats.YAVG=460")
            lines.append("lavfi.signalstats.YMAX=720")
        }

        let enc = DolbyVisionEncoder()
        let result = enc.parseSignalstatsMetadata(text: lines.joined(separator: "\n"), sceneCutThresholdPct: 14.0, fallbackPeakNits: 1000)
        XCTAssertEqual(result.totalFrames, 30)
        XCTAssertEqual(result.shots.count, 2)
        XCTAssertEqual(result.shots[0].startFrame, 0)
        XCTAssertEqual(result.shots[0].durationFrames, 15)
        XCTAssertEqual(result.shots[1].startFrame, 15)
        XCTAssertEqual(result.shots[1].durationFrames, 15)
        XCTAssertGreaterThan(result.shots[1].maxPQ12, result.shots[0].maxPQ12)

        let dvCfg = HDRToDolbyVisionSettings(enabled: true, mode: .dynamicSceneL1, cmVersion: .v40, targetPeakNits: 1000, cropTopBottomPx: 140)
        let jsonData = try enc.buildDoviGenerateJSON(settings: dvCfg, analysis: result, useDynamicShots: true)
        let jsonStr = String(data: jsonData, encoding: .utf8) ?? ""
        XCTAssertTrue(jsonStr.contains("\"cm_version\" : \"V40\""))
        XCTAssertTrue(jsonStr.contains("\"shots\""))
        XCTAssertTrue(jsonStr.contains("\"Level1\""))
        XCTAssertTrue(jsonStr.contains("\"active_area_top_offset\" : 140"))
        XCTAssertEqual(EngineKind.doviTool.downloadURL?.absoluteString, "https://github.com/quietvoid/dovi_tool/releases/download/2.3.4/dovi_tool-2.3.4-universal-macOS.zip")
    }

    func testTVDramaNotMisclassifiedAs2DAnime() {
        // Case 1: Typical compressed 480p/720p live-action TV drama (bokeh walls, smooth skin, tripod slow shot, NO Vision face needed)
        let dramaNoFace = MediaQualityAnalyzer.classifyContent(
            mediaType: .video,
            avgFlat: 0.62,
            avgLineArt: 0.08,
            avgColorQuant: 0.36, // 6-bit quantization separates smooth photographic lighting from cel flat paint
            avgSat: 0.24,
            avgNoise: 18.0,
            avgSharpness: 42.0,
            avgPhotoSkin: 0.16,
            humanFaceFrameRatio: 0.0,
            trueZeroDuplicateRatio: 0.02, // Tripod shot has small camera noise diff, NOT true zero-diff cel holds
            fps: 25.0
        )
        XCTAssertEqual(dramaNoFace.contentType, .liveAction)

        // Case 2: Low-res compressed TV drama WITH real human faces detected by Apple Vision
        let dramaWithFaces = MediaQualityAnalyzer.classifyContent(
            mediaType: .video,
            avgFlat: 0.68,
            avgLineArt: 0.12,
            avgColorQuant: 0.48,
            avgSat: 0.28,
            avgNoise: 14.0,
            avgSharpness: 38.0,
            avgPhotoSkin: 0.20,
            humanFaceFrameRatio: 0.50,
            trueZeroDuplicateRatio: 0.04,
            fps: 25.0
        )
        XCTAssertEqual(dramaWithFaces.contentType, .liveAction)

        // Case 3: Genuine 480p cel-shaded 2D anime (flat 6-bit cel regions + dark ink outlines + true cel-hold duplicates)
        let celAnime = MediaQualityAnalyzer.classifyContent(
            mediaType: .video,
            avgFlat: 0.72,
            avgLineArt: 0.34,
            avgColorQuant: 0.74,
            avgSat: 0.52,
            avgNoise: 10.0,
            avgSharpness: 45.0,
            avgPhotoSkin: 0.02,
            humanFaceFrameRatio: 0.0,
            trueZeroDuplicateRatio: 0.42,
            fps: 24.0
        )
        XCTAssertEqual(celAnime.contentType, .anime2D)

        // Case 4: Modern soft-shaded / compressed 2D anime (lower 6-bit quantization ~0.46, peach anime skin, and Vision false face hit!) -> MUST stay .anime2D!
        let modernAnime = MediaQualityAnalyzer.classifyContent(
            mediaType: .video,
            avgFlat: 0.60,
            avgLineArt: 0.20,
            avgColorQuant: 0.46,
            avgSat: 0.46,
            avgNoise: 14.0,
            avgSharpness: 48.0,
            avgPhotoSkin: 0.18,
            humanFaceFrameRatio: 0.35, // Vision false-positive on big anime face
            trueZeroDuplicateRatio: 0.30,
            fps: 24.0
        )
        XCTAssertEqual(modernAnime.contentType, .anime2D)

        // Case 5: Noisy 480p 2D anime WITHOUT duplicate cadence (e.g. panning scene / 25fps PAL) -> MUST stay .anime2D!
        let noisyPalAnime = MediaQualityAnalyzer.classifyContent(
            mediaType: .video,
            avgFlat: 0.62,
            avgLineArt: 0.22,
            avgColorQuant: 0.48,
            avgSat: 0.44,
            avgNoise: 20.0,
            avgSharpness: 42.0,
            avgPhotoSkin: 0.14,
            humanFaceFrameRatio: 0.0,
            trueZeroDuplicateRatio: 0.10,
            fps: 25.0
        )
        XCTAssertEqual(noisyPalAnime.contentType, .anime2D)

        // Case 6: Clean 1080p 10-bit HEVC 2D Anime (3.5 Mbps, crisp cel ink lines 78, global sharpness 36) MUST score A+/A (>=82), NOT crushed by H.264 BPPF!
        let cleanHEVCAnimeMeta = MediaMetadata(
            width: 1920, height: 1080, fps: 23.976, durationSeconds: 1440, frameCount: 34525,
            bitrateBps: 3_500_000, codecName: "hevc", bitDepth: 10, audioStreamCount: 1, subtitleStreamCount: 1
        )
        let hevcAnimeScore = MediaQualityAnalyzer.computeSourceQualityScore(
            mediaType: .video,
            metadata: cleanHEVCAnimeMeta,
            contentType: .anime2D,
            avgSharpness: 36.0,
            avgCelCrispness: 78.0,
            avgNoise: 6.0,
            measuredBlockiness: 6.0,
            avgBanding: 8.0
        )
        XCTAssertGreaterThanOrEqual(hevcAnimeScore.overallScore, 82.0)
        XCTAssertLessThanOrEqual(hevcAnimeScore.effectiveBlockiness, 10.0)
    }

    func testTopazInputHandoffFilenameAndManualModelDetection() {
        // 1. Filename auto-detection (short codes used by Topaz Video AI exports)
        let f1 = TopazAdvisorEngine.parseModels(from: "哆啦A夢_prob4_apo8_2x", isFilename: true)
        XCTAssertEqual(f1, [.proteus, .apollo])

        let f2 = TopazAdvisorEngine.parseModels(from: "Drama_EP01_iris2_nyx3_4k", isFilename: true)
        XCTAssertEqual(f2, [.irisMQ, .nyx])

        let f3 = TopazAdvisorEngine.parseModels(from: "AnimeClip_gcg5_chf3_hyp1", isFilename: true)
        XCTAssertEqual(f3, [.gaiaCG, .hyperionHDR, .chronosFast])

        // Everyday filename without version digits should NOT trigger false positives
        let fFalse = TopazAdvisorEngine.parseModels(from: "my_prob_problem_video_clip", isFilename: true)
        XCTAssertTrue(fFalse.isEmpty)

        // 2. Manual user input (both short codes and full names)
        let m1 = TopazAdvisorEngine.parseModels(from: "Proteus v4 + Chronos Fast", isFilename: false)
        XCTAssertEqual(m1, [.proteus, .chronosFast])

        let m2 = TopazAdvisorEngine.parseModels(from: "Rhea XL, Starlight Mini, aion", isFilename: false)
        XCTAssertEqual(m2, [.rheaXL, .starlight, .aion])

        let m3 = TopazAdvisorEngine.parseModels(from: "gcg5 / amq13 / hyp1", isFilename: false)
        XCTAssertEqual(m3, [.gaiaCG, .artemisMQ, .hyperionHDR])

        // 3. Input Handoff auto-preset disables duplicate RIFE if Topaz already interpolated & disables SDR->HDR10 if Hyperion was used
        let meta = MediaMetadata(
            width: 3840,
            height: 2160,
            fps: 50.0,
            durationSeconds: 120,
            frameCount: 6000,
            bitrateBps: 35_000_000,
            codecName: "hevc",
            audioStreamCount: 1,
            subtitleStreamCount: 0,
            audioChannels: 2,
            audioChannelLayout: "stereo",
            audioCodec: "aac",
            audioSampleRate: 48000
        )
        let report = QualityAnalysisReport(
            mediaType: .video,
            metadata: meta,
            contentType: .liveAction,
            animeConfidence: 0.05,
            liveActionConfidence: 0.90,
            cg3DConfidence: 0.05,
            overallScore: 76,
            qualityGrade: .b,
            sharpnessScore: 68,
            noiseScore: 10,
            blockinessScore: 8,
            bandingScore: 12,
            flatRegionRatio: 0.30,
            lineArtRatio: 0.08,
            duplicateFrameRatio: 0.02,
            cadence: .fullMotion,
            averageMotionScore: 22,
            detectedSceneCuts: 4,
            suggestedSceneThreshold: 0.25,
            diagnosticTags: [],
            summaryNotes: []
        )

        let advisor = TopazAdvisorEngine()
        var cfg = ProcessingConfig()
        cfg.upscaleEngine = .realESRGAN
        cfg.interpolationEngine = .rife
        cfg.hdr.enabled = true

        let handoffCfg = advisor.applyHandoffPreset(
            to: cfg,
            direction: .inputHandoff,
            report: report,
            inputFileName: "Drama_prob4_apo8_hyp1"
        )
        XCTAssertEqual(handoffCfg.upscaleEngine, .none)
        XCTAssertEqual(handoffCfg.interpolationEngine, .none) // Apollo already interpolated in Topaz!
        XCTAssertFalse(handoffCfg.hdr.enabled)                // Hyperion already converted to HDR in Topaz!
        XCTAssertTrue(handoffCfg.topazHandoff.usedTopazModelsInput.contains("prob4"))

        let advice = advisor.advise(
            for: report,
            direction: .inputHandoff,
            config: handoffCfg,
            inputFileName: "Drama_prob4_apo8_hyp1"
        )
        XCTAssertEqual(advice.detectedUsedModels, [.proteus, .hyperionHDR, .apollo])
        XCTAssertTrue(advice.copyableSummary.contains("已識別 / 輸入使用過的 Topaz 模型"))
        XCTAssertTrue(advice.frameInterpolationAdvice.contains("Apollo"))

        // 4. Default Handoff Mode MUST be disabled
        XCTAssertEqual(ProcessingConfig().topazHandoff.direction, .disabled)

        // 5. Input Handoff ALLOWS super-resolution when Topaz only ran denoise/deinterlace (nyx3/dtv4) OR when Topaz output is still soft / low-res!
        // Case A: Topaz only ran Nyx v3 denoise on 480p anime -> OmniScale MUST enable 4x anime super-res!
        let lowAnimeMeta = MediaMetadata(
            width: 640, height: 480, fps: 24.0, durationSeconds: 120, frameCount: 2880,
            bitrateBps: 2_500_000, codecName: "hevc", audioStreamCount: 1, subtitleStreamCount: 0,
            audioChannels: 2, audioChannelLayout: "stereo", audioCodec: "aac", audioSampleRate: 48000
        )
        let lowAnimeReport = QualityAnalysisReport(
            mediaType: .video, metadata: lowAnimeMeta, contentType: .anime2D,
            animeConfidence: 0.90, liveActionConfidence: 0.05, cg3DConfidence: 0.05,
            overallScore: 52, qualityGrade: .c, sharpnessScore: 44, noiseScore: 10,
            blockinessScore: 18, bandingScore: 15, flatRegionRatio: 0.72, lineArtRatio: 0.30,
            duplicateFrameRatio: 0.40, cadence: .animeTwos, averageMotionScore: 20,
            detectedSceneCuts: 2, suggestedSceneThreshold: 0.22, diagnosticTags: [], summaryNotes: []
        )
        let nyxOnlyCfg = advisor.applyHandoffPreset(
            to: ProcessingConfig(),
            direction: .inputHandoff,
            report: lowAnimeReport,
            inputFileName: "Anime_nyx3"
        )
        XCTAssertEqual(nyxOnlyCfg.upscaleEngine, .realESRGAN)
        XCTAssertEqual(nyxOnlyCfg.scaleFactor, 4)

        // Case B: Topaz ran Artemis LQ on 1080p drama, but output is noticeably soft (sharpness 41) -> OmniScale enables 2x gentle secondary super-res!
        let soft1080Meta = MediaMetadata(
            width: 1920, height: 1080, fps: 25.0, durationSeconds: 120, frameCount: 3000,
            bitrateBps: 12_000_000, codecName: "hevc", audioStreamCount: 1, subtitleStreamCount: 0,
            audioChannels: 2, audioChannelLayout: "stereo", audioCodec: "aac", audioSampleRate: 48000
        )
        let soft1080Report = QualityAnalysisReport(
            mediaType: .video, metadata: soft1080Meta, contentType: .liveAction,
            animeConfidence: 0.05, liveActionConfidence: 0.90, cg3DConfidence: 0.05,
            overallScore: 54, qualityGrade: .c, sharpnessScore: 41, noiseScore: 12,
            blockinessScore: 16, bandingScore: 14, flatRegionRatio: 0.32, lineArtRatio: 0.08,
            duplicateFrameRatio: 0.02, cadence: .fullMotion, averageMotionScore: 22,
            detectedSceneCuts: 4, suggestedSceneThreshold: 0.25, diagnosticTags: [], summaryNotes: []
        )
        let softArtemisCfg = advisor.applyHandoffPreset(
            to: ProcessingConfig(),
            direction: .inputHandoff,
            report: soft1080Report,
            inputFileName: "Drama_alq13"
        )
        XCTAssertEqual(softArtemisCfg.upscaleEngine, .realESRGAN)
        XCTAssertEqual(softArtemisCfg.realESRGANModel, .netX4plus)
        XCTAssertEqual(softArtemisCfg.scaleFactor, 2)
    }

    func testMKVMultiAudioTrackRemuxAndLiveActionQCOptimization() {
        let tracks = [
            AudioTrackInfo(audioIndex: 0, streamIndex: 1, codecName: "aac", channels: 2, channelLayout: "stereo", sampleRate: 48000, language: "yue", title: "粵語配音", isDefault: true),
            AudioTrackInfo(audioIndex: 1, streamIndex: 2, codecName: "aac", channels: 2, channelLayout: "stereo", sampleRate: 48000, language: "chi", title: "國語配音", isDefault: false),
            AudioTrackInfo(audioIndex: 2, streamIndex: 3, codecName: "ac3", channels: 6, channelLayout: "5.1(side)", sampleRate: 48000, language: "jpn", title: "日語原聲", isDefault: false)
        ]
        let meta = MediaMetadata(
            width: 1920, height: 1080, fps: 24.0, durationSeconds: 1400, frameCount: 33600,
            bitrateBps: 8_000_000, codecName: "h264", audioStreamCount: 3, subtitleStreamCount: 1,
            audioChannels: 2, audioChannelLayout: "stereo", audioCodec: "aac", audioSampleRate: 48000,
            audioTracks: tracks
        )

        // 1. AutoRecommendation picks MKV container automatically for multi-audio sources
        let report = QualityAnalysisReport(
            mediaType: .video, metadata: meta, contentType: .liveAction,
            animeConfidence: 0.05, liveActionConfidence: 0.92, cg3DConfidence: 0.03,
            overallScore: 76, qualityGrade: .b, sharpnessScore: 62, noiseScore: 12,
            blockinessScore: 14, bandingScore: 12, flatRegionRatio: 0.30, lineArtRatio: 0.08,
            duplicateFrameRatio: 0.02, cadence: .fullMotion, averageMotionScore: 24,
            detectedSceneCuts: 4, suggestedSceneThreshold: 0.25, diagnosticTags: [], summaryNotes: []
        )
        let hw = HardwareProfile(chipName: "Apple M4", architecture: "arm64", totalMemoryGB: 16, processorCount: 10, availableDiskGB: 200)
        let rec = AutoRecommendationEngine().recommend(for: report, hardware: hw)
        XCTAssertEqual(rec.recommendedConfig.encoder.outputContainer, .mkv)

        // 2. Target track resolution: upmixAllStereoTracks picks ONLY the 2 stereo tracks (#0, #1), skipping #2 (already 5.1)
        var allStereoSettings = SurroundAudioSettings(enabled: true, multiAudioMode: .upmixAllStereoTracks)
        XCTAssertEqual(ProcessingPipeline.targetSurroundTrackIndices(metadata: meta, settings: allStereoSettings), [0, 1])

        // Single selected track (#1 Mandarin)
        allStereoSettings.multiAudioMode = .upmixSelectedKeepOthers
        allStereoSettings.selectedAudioTrackIndex = 1
        XCTAssertEqual(ProcessingPipeline.targetSurroundTrackIndices(metadata: meta, settings: allStereoSettings), [1])

        // 3. Multi-track remux arguments preserve language tags, titles & all other original tracks
        var cfg = ProcessingConfig()
        cfg.surround = allStereoSettings
        cfg.surround.keepOriginalAudioTrack = true
        let args = ProcessingPipeline.buildMultiTrackRemuxArguments(
            videoInputArgs: ["-i", "/tmp/video.mkv"],
            originalInputURL: URL(fileURLWithPath: "/tmp/source.mkv"),
            generatedSurroundTracks: [
                ProcessingPipeline.GeneratedSurroundTrack(sourceAudioIndex: 1, url: URL(fileURLWithPath: "/tmp/surr_1.flac"))
            ],
            metadata: meta,
            config: cfg,
            outputURL: URL(fileURLWithPath: "/tmp/out.mkv")
        )
        XCTAssertTrue(args.contains("language=chi"))
        XCTAssertTrue(args.contains("2:a:0?"))
        XCTAssertTrue(args.contains("2:a:1?"))
        XCTAssertTrue(args.contains("2:a:2?"))
        XCTAssertTrue(args.contains("2:s?"))

        // 4. Live-Action QC does NOT falsely fail on soft bokeh celLineCrispness (44) when photographic sharpness is solid (64)
        let inspector = OutputQualityInspector()
        var liveCfg = ProcessingConfig()
        liveCfg.upscaleEngine = .realESRGAN
        liveCfg.scaleFactor = 4
        let liveQC = inspector.evaluateMetrics(
            sampleStartSeconds: 30, sampleDurationSeconds: 20,
            sourceSharpness: 48, sourceNoise: 14,
            outputSharpness: 64, celLineCrispness: 44,
            outputNoise: 9, outputBlockiness: 8, outputBanding: 8,
            colorShiftDelta: 3, temporalSmoothnessScore: 90,
            config: liveCfg, contentType: .liveAction
        )
        XCTAssertTrue(liveQC.passed)
        XCTAssertFalse(liveQC.detectedDefects.contains(.overSmoothed))

        // 5. STRICT Noise Gate: heavy detail-region noise MUST FAIL QC even if sharpness looks superficially high (82)!
        var noisyCfg = ProcessingConfig()
        noisyCfg.upscaleEngine = .realESRGAN
        noisyCfg.scaleFactor = 4
        noisyCfg.sharpnessMode = .strongRestore
        let noisyQC = inspector.evaluateMetrics(
            sampleStartSeconds: 30, sampleDurationSeconds: 20,
            sourceSharpness: 46, sourceNoise: 14,
            outputSharpness: 82, celLineCrispness: 76,
            outputNoise: 23, outputBlockiness: 8, outputBanding: 8,
            colorShiftDelta: 3, temporalSmoothnessScore: 90,
            config: noisyCfg, contentType: .liveAction
        )
        XCTAssertFalse(noisyQC.passed)
        XCTAssertTrue(noisyQC.detectedDefects.contains(.amplifiedNoise))

        let (remNoisy, remChanges) = inspector.remediate(config: noisyCfg, basedOn: noisyQC, contentType: .liveAction)
        XCTAssertEqual(remNoisy.sharpnessMode, .natural)
        XCTAssertTrue(remNoisy.nvidiaVFX.preFilterEnabled)
        XCTAssertGreaterThanOrEqual(remNoisy.nvidiaVFX.denoiseStrength, 0.36)
        XCTAssertFalse(remChanges.isEmpty)

        // 6. FrameMetricsEngine catches high-frequency speckle/grain noise INSIDE detail/textured regions (not just flat areas)!
        let w = 128, h = 128
        var rgba = [UInt8](repeating: 255, count: w * h * 4)
        var rng: UInt64 = 0x123456789ABCDEF
        for y in 0..<h {
            for x in 0..<w {
                // Base textured gradient + strong pseudo-random detail noise
                rng = rng &* 6364136223846793005 &+ 1442695040888963407
                let jitter = Int((rng >> 56) % 45) - 22
                let base = ((x * 2 + y * 3) % 160) + 45
                let v = UInt8(max(0, min(255, base + jitter)))
                let idx = (y * w + x) * 4
                rgba[idx] = v; rgba[idx + 1] = v; rgba[idx + 2] = v; rgba[idx + 3] = 255
            }
        }
        let cs = CGColorSpaceCreateDeviceRGB()
        if let ctx = CGContext(
            data: &rgba, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let noisyImg = ctx.makeImage() {
            let m = FrameMetricsEngine.analyzeSpatialMetrics(image: noisyImg)
            XCTAssertGreaterThan(m.noiseScore, 24.0)
        }

        // 7. 5-Region Multi-Crop catches localized heavy noise in quadrant/corner even when the center of a 1280x720 frame is clean!
        let hdW = 1280, hdH = 720
        var hdRGBA = [UInt8](repeating: 140, count: hdW * hdH * 4)
        for y in 0..<hdH {
            for x in 0..<hdW {
                let idx = (y * hdW + x) * 4
                hdRGBA[idx + 3] = 255
                if x < 500 && y < 340 {
                    rng = rng &* 6364136223846793005 &+ 1442695040888963407
                    let jitter = Int((rng >> 56) % 49) - 24
                    let v = UInt8(max(0, min(255, 120 + jitter)))
                    hdRGBA[idx] = v; hdRGBA[idx + 1] = v; hdRGBA[idx + 2] = v
                }
            }
        }
        if let ctx2 = CGContext(
            data: &hdRGBA, width: hdW, height: hdH, bitsPerComponent: 8, bytesPerRow: hdW * 4,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let cornerNoisyImg = ctx2.makeImage() {
            let m2 = FrameMetricsEngine.analyzeSpatialMetrics(image: cornerNoisyImg)
            XCTAssertGreaterThan(m2.noiseScore, 22.0)
        }
    }

    func testStreamEyeBitstreamCSVParser() {
        let sampleCSV = """
        1,0.000000,120000,I
        0,0.041667,42000,P
        0,0.083333,18000,B
        0,0.125000,16000,B
        1,0.166667,110000,I
        0,0.208333,38000,P
        """
        let rep = VisualCompareStreamEyeEngine.parseStreamEyeCSV(sampleCSV)
        XCTAssertEqual(rep.frames.count, 6)
        XCTAssertEqual(rep.iFrameCount, 2)
        XCTAssertEqual(rep.pFrameCount, 2)
        XCTAssertEqual(rep.bFrameCount, 2)
        XCTAssertEqual(rep.averageGOPSize, 4.0, accuracy: 0.01)
        XCTAssertEqual(rep.maxFrameBytes, 120000)
        XCTAssertTrue(rep.summary.contains("I=2 / P=2 / B=2"))
    }

    func testVMAFMediaInfoAndOfflineMPSAnomalyParsers() {
        // 1. VMAF JSON & SSIM/PSNR log parser
        let vmafJSON = #"{"pooled_metrics":{"vmaf":{"mean":93.45,"min":88.1}}}"#
        XCTAssertEqual(VisualCompareStreamEyeEngine.parseVMAFJSON(vmafJSON) ?? 0, 93.45, accuracy: 0.01)

        let ssimPsnrLog = "[Parsed_ssim_4] SSIM Y:0.9712 U:0.9850 V:0.9860 All:0.9760 (16.20)\n[Parsed_psnr_5] PSNR y:39.42 u:43.10 v:44.00 average:40.65 min:36.10"
        let (ssim, psnr) = VisualCompareStreamEyeEngine.parseSSIMPSNRLog(ssimPsnrLog)
        XCTAssertEqual(ssim ?? 0, 0.9760, accuracy: 0.0001)
        XCTAssertEqual(psnr ?? 0, 40.65, accuracy: 0.01)

        // 2. MediaInfo JSON parser
        let miJSON = """
        {"media":{"track":[
          {"@type":"General","Format":"Matroska","Encoded_Application":"mkvmerge v86.0"},
          {"@type":"Video","Format":"HEVC","Format_Profile":"Main 10@L5.1","Width":"3840","Height":"2160","FrameRate":"23.976","BitDepth":"10","HDR_Format_String":"Dolby Vision, Version 1.0, Profile 8.1"},
          {"@type":"Audio","Format":"MLP FBA","Format_Commercial_IfAny":"Dolby TrueHD with Dolby Atmos","Language":"yue","Title":"粵語全景聲","Channels":"8","BitRate":"4200000"}
        ]}}
        """
        let mi = VisualCompareStreamEyeEngine.parseMediaInfoJSON(miJSON)
        XCTAssertNotNil(mi)
        XCTAssertEqual(mi?.usedMediaInfoCLI, true)
        XCTAssertTrue(mi?.hdrFormat.contains("Dolby Vision") == true)
        XCTAssertTrue(mi?.audioSummaries.first?.contains("Dolby TrueHD") == true)

        // 3. Offline Tencent MPS-style FFmpeg anomaly log parser (blackdetect / freezedetect / cropdetect / signalstats YAVG / silencedetect)
        let mpsLog = """
        [blackdetect @ 0x1] black_start:0.00 black_end:1.50 black_duration:1.50
        [freezedetect @ 0x2] lavfi.freezedetect.freeze_start: 14.20
        [freezedetect @ 0x2] lavfi.freezedetect.freeze_duration: 2.40
        [Parsed_metadata_4 @ 0x4] frame:480 pts:48000 pts_time:20.000
        [Parsed_metadata_4 @ 0x4] lavfi.signalstats.YAVG=241.80
        [Parsed_metadata_4 @ 0x4] frame:481 pts:48100 pts_time:20.500
        [Parsed_metadata_4 @ 0x4] lavfi.signalstats.YAVG=243.10
        [silencedetect @ 0x3] silence_end: 36.50 | silence_duration: 3.10
        [Parsed_cropdetect_2] x1:0 x2:3839 y1:276 y2:1883 w:3840 h:1600 x:0 y:280 crop=3840:1600:0:280
        """
        let mps = VisualCompareStreamEyeEngine.parseMPSFilterLog(mpsLog, sourceHeight: 2160)
        XCTAssertEqual(mps.blackFrameCount, 1)
        XCTAssertEqual(mps.freezeFrameCount, 1)
        XCTAssertEqual(mps.silenceSegmentCount, 1)
        XCTAssertEqual(mps.suggestedCropTopBottomPx, 280)
        XCTAssertEqual(mps.events.filter { $0.kind == .exposureAbnormal }.count, 1) // Debounced 4s!
        XCTAssertEqual(mps.events.count, 5)
    }

    func testSingleModelNeverHijackedByAdaptiveSegmentStacking() {
        // Default config uses single-model (.none) with BOTH adaptiveSegmentModelRouting AND allowModelStacking OFF
        let defaultCfg = ProcessingConfig()
        XCTAssertEqual(defaultCfg.modelStack, .none)
        XCTAssertFalse(defaultCfg.outputQC.adaptiveSegmentModelRouting)
        XCTAssertFalse(defaultCfg.outputQC.allowModelStacking)

        // Even if adaptiveSegmentModelRouting is manually toggled true on a single-model config,
        // resolveSegmentAdaptiveConfig MUST NOT mutate .none into a dual/triple model stack!
        var singleCfg = ProcessingConfig()
        singleCfg.upscaleEngine = .realESRGAN
        singleCfg.modelStack = .none
        singleCfg.outputQC.adaptiveSegmentModelRouting = true

        let pipeline = ProcessingPipeline()
        let dummyFrame = URL(fileURLWithPath: "/tmp/nonexistent_frame.png")
        let (routed, note) = pipeline.resolveSegmentAdaptiveConfig(
            baseConfig: singleCfg,
            chunkFrames: [dummyFrame],
            chunkIndex: 0,
            chunkCount: 1
        )
        XCTAssertEqual(routed.modelStack, .none)
        XCTAssertEqual(routed.upscaleEngine, .realESRGAN)
        XCTAssertNil(note)

        // When user locks single model (allowModelStacking = false), QC remediation MUST keep modelStack == .none!
        var strictSingleCfg = ProcessingConfig()
        strictSingleCfg.upscaleEngine = .realCUGAN
        strictSingleCfg.scaleFactor = 4
        strictSingleCfg.modelStack = .none
        strictSingleCfg.outputQC.allowModelStacking = false
        strictSingleCfg.outputQC.adaptiveSegmentModelRouting = false

        let inspector = OutputQualityInspector()
        let softRep = inspector.evaluateMetrics(
            sampleStartSeconds: 30,
            sampleDurationSeconds: 20,
            sourceSharpness: 44,
            sourceNoise: 14,
            outputSharpness: 48,
            celLineCrispness: 39,
            outputNoise: 10,
            outputBlockiness: 12,
            outputBanding: 8,
            colorShiftDelta: 3,
            temporalSmoothnessScore: 90,
            config: strictSingleCfg,
            contentType: .anime2D
        )
        let (remediated, _) = inspector.remediate(config: strictSingleCfg, basedOn: softRep, contentType: .anime2D)
        XCTAssertEqual(remediated.modelStack, .none)
        XCTAssertFalse(remediated.outputQC.adaptiveSegmentModelRouting)

        // Verify chained SDR -> HDR10 -> Dolby Vision 8.1 output naming & settings alignment
        var chainedHDRDV = ProcessingConfig()
        chainedHDRDV.upscaleEngine = .none
        chainedHDRDV.interpolationEngine = .none
        chainedHDRDV.hdr.enabled = true
        chainedHDRDV.hdr.style = .balanced
        chainedHDRDV.hdr.hdrToDolbyVision.enabled = true
        chainedHDRDV.encoder.outputContainer = .mkv
        let chainedOut = pipeline.buildOutputURL(
            for: URL(fileURLWithPath: "/tmp/demo_sdr.mp4"),
            mediaType: .video,
            config: chainedHDRDV
        )
        XCTAssertTrue(chainedOut.lastPathComponent.contains("_HDR10_DV81"))
        XCTAssertEqual(chainedOut.pathExtension, "mkv")

        // Verify 7.1 FLAC remux in MKV keeps lossless FLAC + -max_interleave_delta 0 + -cues_to_front 1,
        // while MP4 auto-encodes FLAC 7.1 to AAC 640k (fixing mid-playback silence on Apple/IINA/Infuse!)
        var cfg71 = ProcessingConfig()
        cfg71.surround.enabled = true
        cfg71.surround.targetChannels = .surround71
        cfg71.surround.outputCodec = .flac
        let metaStub = MediaMetadata(width: 1920, height: 1080, fps: 24, durationSeconds: 60, frameCount: 1440, bitrateBps: 8_000_000, codecName: "hevc", audioStreamCount: 1)
        let surrTrack = ProcessingPipeline.GeneratedSurroundTrack(sourceAudioIndex: 0, url: URL(fileURLWithPath: "/tmp/s71.flac"))
        let mkvArgs = ProcessingPipeline.buildMultiTrackRemuxArguments(
            videoInputArgs: ["-i", "/tmp/v.mkv"],
            originalInputURL: URL(fileURLWithPath: "/tmp/in.mkv"),
            generatedSurroundTracks: [surrTrack],
            metadata: metaStub,
            config: cfg71,
            outputURL: URL(fileURLWithPath: "/tmp/out.mkv")
        )
        XCTAssertTrue(mkvArgs.contains("-max_interleave_delta"))
        XCTAssertTrue(mkvArgs.contains("-cues_to_front"))
        XCTAssertFalse(mkvArgs.contains("aac"))

        let mp4Args = ProcessingPipeline.buildMultiTrackRemuxArguments(
            videoInputArgs: ["-i", "/tmp/v.mp4"],
            originalInputURL: URL(fileURLWithPath: "/tmp/in.mp4"),
            generatedSurroundTracks: [surrTrack],
            metadata: metaStub,
            config: cfg71,
            outputURL: URL(fileURLWithPath: "/tmp/out.mp4")
        )
        XCTAssertTrue(mp4Args.contains("-max_interleave_delta"))
        XCTAssertTrue(mp4Args.contains("-c:a:0"))
        XCTAssertTrue(mp4Args.contains("aac"))
        XCTAssertTrue(mp4Args.contains("640k"))

        // Verify Dolby Vision level calculation & JSON default_metadata_blocks (no invalid top-level level2)
        XCTAssertEqual(DolbyVisionEncoder.computeDolbyVisionLevel(width: 1920, height: 1080, fps: 24), 3)
        XCTAssertEqual(DolbyVisionEncoder.computeDolbyVisionLevel(width: 3840, height: 2160, fps: 24), 6)
        XCTAssertEqual(DolbyVisionEncoder.computeDolbyVisionLevel(width: 3840, height: 2160, fps: 60), 9)
    }

    func testDolbyVisionMP4AndMKVBoxInjectionVerifiedByFFprobe() async throws {
        let ffprobe = FFprobeService()
        guard let ffmpeg = ffprobe.ffmpegURL, let ffprobeBin = ffprobe.ffprobeURL else { return }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("omniscale_dvbox_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let mp4 = dir.appendingPathComponent("dv_test.mp4")
        let mkv = dir.appendingPathComponent("dv_test.mkv")

        // Create tiny 1s 10-bit HEVC HDR10 MP4 (hvc1)
        let enc = try await ProcessRunner.run(
            executableURL: ffmpeg,
            arguments: [
                "-y", "-v", "error",
                "-f", "lavfi", "-i", "testsrc2=size=640x360:rate=24:duration=1",
                "-c:v", "libx265", "-preset", "ultrafast", "-pix_fmt", "yuv420p10le",
                "-x265-params", "colorprim=bt2020:transfer=smpte2084:colormatrix=bt2020nc",
                "-color_primaries", "bt2020", "-color_trc", "smpte2084", "-colorspace", "bt2020nc", "-color_range", "tv",
                "-strict", "unofficial", "-tag:v", "hvc1", "-movflags", "+faststart+write_colr",
                mp4.path
            ]
        )
        XCTAssertEqual(enc.exitCode, 0)

        // Inject 32-byte Profile 8.1 dvcC atom (keep hvc1 first so FFmpeg propagates DOVI side_data to MKV!)
        let injectedForMKV = try DolbyVisionEncoder.injectMP4DolbyVisionBox(
            mp4URL: mp4, width: 3840, height: 2160, fps: 24.0, upgradeTagToDVH1: false
        )
        XCTAssertTrue(injectedForMKV)

        let remuxMKV = try await ProcessRunner.run(
            executableURL: ffmpeg,
            arguments: ["-y", "-v", "error", "-i", mp4.path, "-c:v", "copy", "-strict", "unofficial", "-cues_to_front", "1", mkv.path]
        )
        XCTAssertEqual(remuxMKV.exitCode, 0)

        // Upgrade MP4 tag to Apple/Dolby standard `dvh1`
        let upgradedMP4 = try DolbyVisionEncoder.injectMP4DolbyVisionBox(
            mp4URL: mp4, width: 3840, height: 2160, fps: 24.0, upgradeTagToDVH1: true
        )
        XCTAssertTrue(upgradedMP4)

        let hdrEngine = SDR2HDREngine()
        let mp4Profile = await hdrEngine.detectDolbyVisionProfile(for: mp4, ffprobeURL: ffprobeBin)
        let mkvProfile = await hdrEngine.detectDolbyVisionProfile(for: mkv, ffprobeURL: ffprobeBin)
        XCTAssertEqual(mp4Profile, 8)
        XCTAssertEqual(mkvProfile, 8)

        // Verify Per-Scene Adaptive SDR -> HDR10 scene classification, curve adaptation & consecutive-scene merging
        let baseHDR = SDR2HDRSettings(enabled: true, style: .balanced, gamma: 2.20, baseNits: 235, peakNits: 1000, perSceneAdaptive: true)
        XCTAssertEqual(SDR2HDREngine.classifySceneLuma(avgY8: 42, maxY8: 150), .darkNight)
        XCTAssertEqual(SDR2HDREngine.classifySceneLuma(avgY8: 72, maxY8: 235), .highContrastSpecular)
        XCTAssertEqual(SDR2HDREngine.classifySceneLuma(avgY8: 168, maxY8: 245), .brightDaylight)
        XCTAssertEqual(SDR2HDREngine.classifySceneLuma(avgY8: 108, maxY8: 205), .standardBalanced)

        let darkAdapted = SDR2HDREngine.adaptedSettings(for: .darkNight, base: baseHDR)
        XCTAssertGreaterThanOrEqual(darkAdapted.effectiveGamma, 2.38)
        XCTAssertLessThanOrEqual(darkAdapted.effectiveBaseNits, 175.0)
        XCTAssertLessThanOrEqual(darkAdapted.effectivePeakNits, 520.0)

        let specAdapted = SDR2HDREngine.adaptedSettings(for: .highContrastSpecular, base: baseHDR)
        XCTAssertEqual(specAdapted.style, .adaptive)
        XCTAssertGreaterThanOrEqual(specAdapted.effectivePeakNits, 1100.0)

        let dayAdapted = SDR2HDREngine.adaptedSettings(for: .brightDaylight, base: baseHDR)
        XCTAssertLessThanOrEqual(dayAdapted.effectivePeakNits, 850.0)

        let mockSceneLog = """
        frame:0 pts:0 pts_time:0.0
        lavfi.scd.score=0.0
        lavfi.signalstats.YAVG=40.0
        lavfi.signalstats.YMAX=140.0
        frame:1 pts:1 pts_time:1.0
        lavfi.scd.score=1.0
        lavfi.signalstats.YAVG=45.0
        lavfi.signalstats.YMAX=145.0
        frame:2 pts:2 pts_time:2.5
        lavfi.scd.score=25.0
        lavfi.signalstats.YAVG=75.0
        lavfi.signalstats.YMAX=240.0
        frame:3 pts:3 pts_time:4.0
        lavfi.scd.score=2.0
        lavfi.signalstats.YAVG=78.0
        lavfi.signalstats.YMAX=238.0
        frame:4 pts:4 pts_time:6.0
        lavfi.scd.score=30.0
        lavfi.signalstats.YAVG=170.0
        lavfi.signalstats.YMAX=248.0
        frame:5 pts:5 pts_time:8.0
        lavfi.scd.score=1.0
        lavfi.signalstats.YAVG=165.0
        lavfi.signalstats.YMAX=244.0
        """
        let parsedScenes = SDR2HDREngine.parsePerSceneHDRMetadata(mockSceneLog, baseSettings: baseHDR, totalDuration: 9.0)
        XCTAssertEqual(parsedScenes.count, 3)
        XCTAssertEqual(parsedScenes[0].profile, .darkNight)
        XCTAssertEqual(parsedScenes[1].profile, .highContrastSpecular)
        XCTAssertEqual(parsedScenes[2].profile, .brightDaylight)

        // Verify upgraded Vivid style uses true 49^3 BT.709->BT.2020 3D LUT + accurate_rnd+full_chroma_int (zero shadow washout)
        let vividSpec = try hdrEngine.buildFilterSpec(
            settings: SDR2HDRSettings(enabled: true, style: .vivid, peakNits: 1000),
            preFilters: [],
            outputWidth: 640,
            outputHeight: 360,
            outputPixFmt: "yuv420p10le"
        )
        XCTAssertTrue(vividSpec.filterArgument.contains("lut3d="))
        XCTAssertTrue(vividSpec.filterArgument.contains("accurate_rnd+full_chroma_int"))
        XCTAssertTrue(vividSpec.filterArgument.contains("bt2020nc"))

        // Verify optional VMAF QC flag default & Codable persistence
        let qcDef = OutputQCSettings()
        XCTAssertFalse(qcDef.enableVMAFCrossCheck)
    }

    func testSVFRAndCodeFormerSettingsEnginesAndStacking() throws {
        // 1. EngineKind definitions & official GitHub URLs
        XCTAssertEqual(EngineKind.svfr.rawValue, "svfr-mps")
        XCTAssertEqual(EngineKind.svfr.expectedExecutableName, "infer.py")
        XCTAssertEqual(EngineKind.svfr.downloadURL?.absoluteString, "https://github.com/wangzhiyaoo/SVFR/archive/refs/heads/main.zip")

        XCTAssertEqual(EngineKind.codeFormer.rawValue, "codeformer-mps")
        XCTAssertEqual(EngineKind.codeFormer.expectedExecutableName, "inference_codeformer.py")
        XCTAssertEqual(EngineKind.codeFormer.downloadURL?.absoluteString, "https://github.com/sczhou/CodeFormer/archive/refs/heads/master.zip")

        // 2. FaceRestorationSettings clamping & backwards-compatible Codable round-trip
        let clamped = FaceRestorationSettings(
            engine: .svfr,
            codeFormerFidelityWeight: 1.8,
            codeFormerDetector: .yolov5l,
            codeFormerFaceUpsample: true,
            codeFormerBackgroundUpsampler: true,
            codeFormerOnlyCenterFace: true,
            codeFormerHasAligned: false,
            codeFormerUpscale: 3, // invalid -> defaults to 1
            svfrTaskMode: .bfrAndColorize,
            svfrCropFaceRegion: true,
            svfrInferenceSteps: 99, // clamped to 50
            svfrOverlapFrames: 1,   // clamped to 4
            svfrGuidanceScale: 12.0, // clamped to 7.5
            svfrSeed: 77,
            svfrUseFP16: true
        )
        XCTAssertTrue(clamped.isEnabled)
        XCTAssertEqual(clamped.codeFormerFidelityWeight, 1.0, accuracy: 0.0001)
        XCTAssertEqual(clamped.codeFormerUpscale, 1)
        XCTAssertEqual(clamped.svfrInferenceSteps, 50)
        XCTAssertEqual(clamped.svfrOverlapFrames, 4)
        XCTAssertEqual(clamped.svfrGuidanceScale, 7.5, accuracy: 0.0001)

        let encoded = try JSONEncoder().encode(clamped)
        let decoded = try JSONDecoder().decode(FaceRestorationSettings.self, from: encoded)
        XCTAssertEqual(decoded, clamped)

        let emptyDecoded = try JSONDecoder().decode(FaceRestorationSettings.self, from: Data("{}".utf8))
        XCTAssertFalse(emptyDecoded.isEnabled)
        XCTAssertEqual(emptyDecoded.engine, .none)
        XCTAssertEqual(emptyDecoded.codeFormerFidelityWeight, 0.65, accuracy: 0.0001)
        XCTAssertEqual(emptyDecoded.svfrTaskMode, .bfrOnly)

        // 3. Cross-series face stack presets & buildOutputURL suffix naming
        XCTAssertTrue(ModelStackPreset.realesrganThenCodeFormer.shortLabel.contains("CodeFormer"))
        XCTAssertTrue(ModelStackPreset.seedvr2ThenSVFR.shortLabel.contains("SVFR"))

        let pipeline = ProcessingPipeline()
        let sampleIn = URL(fileURLWithPath: "/tmp/portrait_test.mp4")

        var cfCfg = ProcessingConfig()
        cfCfg.upscaleEngine = .none
        cfCfg.faceRestoration.engine = .codeFormer
        let cfOut = pipeline.buildOutputURL(for: sampleIn, mediaType: .video, config: cfCfg)
        XCTAssertTrue(cfOut.lastPathComponent.contains("_CodeFormer."))

        var svfrCfg = ProcessingConfig()
        svfrCfg.upscaleEngine = .realESRGAN
        svfrCfg.scaleFactor = 2
        svfrCfg.faceRestoration.engine = .svfr
        let svfrOut = pipeline.buildOutputURL(for: sampleIn, mediaType: .video, config: svfrCfg)
        XCTAssertTrue(svfrOut.lastPathComponent.contains("_2x_SVFR."))

        var stackCfg = ProcessingConfig()
        stackCfg.upscaleEngine = .realESRGAN
        stackCfg.scaleFactor = 2
        stackCfg.modelStack = .realesrganThenCodeFormer
        let stackOut = pipeline.buildOutputURL(for: sampleIn, mediaType: .video, config: stackCfg)
        XCTAssertTrue(stackOut.lastPathComponent.contains("_CodeFormer."))

        // 4. Hardware-aware SVFR step pre-population in AutoRecommendationEngine
        let meta = MediaMetadata(
            width: 640, height: 480, fps: 24.0, durationSeconds: 30, frameCount: 720,
            bitrateBps: 1_500_000, codecName: "h264", audioStreamCount: 1, subtitleStreamCount: 0,
            audioChannels: 2, audioChannelLayout: "stereo", audioCodec: "aac", audioSampleRate: 48000
        )
        let liveReport = QualityAnalysisReport(
            mediaType: .video, metadata: meta, contentType: .liveAction,
            animeConfidence: 0.05, liveActionConfidence: 0.90, cg3DConfidence: 0.05,
            overallScore: 48, qualityGrade: .d, sharpnessScore: 36, noiseScore: 40,
            blockinessScore: 38, bandingScore: 20, flatRegionRatio: 0.25, lineArtRatio: 0.06,
            duplicateFrameRatio: 0.01, cadence: .fullMotion, averageMotionScore: 18,
            detectedSceneCuts: 2, suggestedSceneThreshold: 0.25, diagnosticTags: [], summaryNotes: []
        )
        let hw8GB = HardwareProfile(chipName: "Apple M2", architecture: "arm64", totalMemoryGB: 8, processorCount: 8, availableDiskGB: 80)
        let hw24GB = HardwareProfile(chipName: "Apple M4 Pro", architecture: "arm64", totalMemoryGB: 24, processorCount: 12, availableDiskGB: 400)
        let rec8 = AutoRecommendationEngine().recommend(for: liveReport, hardware: hw8GB)
        let rec24 = AutoRecommendationEngine().recommend(for: liveReport, hardware: hw24GB)
        XCTAssertEqual(rec8.recommendedConfig.faceRestoration.svfrInferenceSteps, 15)
        XCTAssertEqual(rec8.recommendedConfig.faceRestoration.svfrOverlapFrames, 4)
        XCTAssertEqual(rec24.recommendedConfig.faceRestoration.svfrInferenceSteps, 25)
        XCTAssertEqual(rec24.recommendedConfig.faceRestoration.svfrOverlapFrames, 6)
    }

    func testRelayVSRLTXAndLoRAAdapterIntegration() throws {
        // 1. Official GitHub repository URLs & expected entrypoints
        XCTAssertEqual(EngineKind.relayVSR.rawValue, "relayvsr-mps")
        XCTAssertEqual(EngineKind.relayVSR.expectedExecutableName, "inference.py")
        XCTAssertEqual(EngineKind.relayVSR.downloadURL?.absoluteString, "https://github.com/kopperx/RelayVSR/archive/refs/heads/main.zip")

        XCTAssertEqual(EngineKind.ltx.rawValue, "ltx-mps")
        XCTAssertEqual(EngineKind.ltx.expectedExecutableName, "README.md")
        XCTAssertEqual(EngineKind.ltx.downloadURL?.absoluteString, "https://github.com/Lightricks/LTX-2/archive/refs/heads/main.zip")

        // 2. RelayVSRSettings & LTXSettings clamping + Codable round-trip
        let relay = RelayVSRSettings(relayStride: 99, memoryMode: .lowMemory8GB, useFP16: true, colorFix: true, tileOverlap: 999)
        XCTAssertEqual(relay.relayStride, 30)
        XCTAssertEqual(relay.tileOverlap, 128)
        let relayDecoded = try JSONDecoder().decode(RelayVSRSettings.self, from: JSONEncoder().encode(relay))
        XCTAssertEqual(relayDecoded, relay)

        let ltx = LTXSettings(
            pipelineMode: .dfrTwoStage,
            modelVariant: .ltx25Distilled22B,
            inferenceSteps: 2,      // clamped to 4
            guidanceScale: 12.0,    // clamped to 7.5
            denoiseStrength: 0.99,  // clamped to 0.85
            enableSpatialTiling: true,
            tilePixels: 600         // invalid -> defaults to 512
        )
        XCTAssertEqual(ltx.inferenceSteps, 4)
        XCTAssertEqual(ltx.guidanceScale, 7.5, accuracy: 0.0001)
        XCTAssertEqual(ltx.denoiseStrength, 0.85, accuracy: 0.0001)
        XCTAssertEqual(ltx.tilePixels, 512)
        let ltxDecoded = try JSONDecoder().decode(LTXSettings.self, from: JSONEncoder().encode(ltx))
        XCTAssertEqual(ltxDecoded, ltx)

        // 3. Universal LoRASettings multi-adapter filtering, trigger prompts & bridge JSON serialization
        let lora = LoRASettings(
            enabled: true,
            adapters: [
                LoRAAdapterItem(name: "PixelUpscaler", filePath: "/tmp/ltx_ic_lora.safetensors", strength: 1.0, role: .spatialUpscalerIC, triggerPrompt: "razor sharp", enabled: true),
                LoRAAdapterItem(name: "DisabledOne", filePath: "/tmp/disabled.safetensors", strength: 0.8, role: .detailerEnhancer, triggerPrompt: "ignored", enabled: false),
                LoRAAdapterItem(name: "ZeroStrength", filePath: "/tmp/zero.safetensors", strength: 0.0, role: .customStyle, triggerPrompt: "ignored2", enabled: true),
                LoRAAdapterItem(name: "FilmSkin", filePath: "/tmp/film_skin.safetensors", strength: 0.65, role: .filmGrainRealism, triggerPrompt: "natural skin texture", enabled: true)
            ],
            fuseWeightsBeforeInference: true
        )
        XCTAssertTrue(lora.isActive)
        XCTAssertEqual(lora.activeAdapters.count, 2)
        XCTAssertEqual(lora.combinedTriggerPrompt, "razor sharp, natural skin texture")
        let jsonStr = try XCTUnwrap(lora.serializedBridgeJSON())
        XCTAssertTrue(jsonStr.contains("ltx_ic_lora.safetensors"))
        XCTAssertTrue(jsonStr.contains("film_skin.safetensors"))
        XCTAssertFalse(jsonStr.contains("disabled.safetensors"))
        XCTAssertFalse(jsonStr.contains("zero.safetensors"))

        let emptyLora = try JSONDecoder().decode(LoRASettings.self, from: Data("{}".utf8))
        XCTAssertFalse(emptyLora.isActive)

        // 4. ModelStackPreset & buildOutputURL suffixes
        XCTAssertTrue(ModelStackPreset.relayVSRThenESRGANAnime.shortLabel.contains("RelayVSR"))
        XCTAssertTrue(ModelStackPreset.ltxICLoRAThenCodeFormer.shortLabel.contains("LTX"))

        let pipeline = ProcessingPipeline()
        let sampleIn = URL(fileURLWithPath: "/tmp/cinema_test.mp4")

        var relayCfg = ProcessingConfig()
        relayCfg.upscaleEngine = .relayVSR
        relayCfg.scaleFactor = 4
        relayCfg.lora = lora
        let relayOut = pipeline.buildOutputURL(for: sampleIn, mediaType: .video, config: relayCfg)
        XCTAssertTrue(relayOut.lastPathComponent.contains("_RelayVSR_4x_LoRA."))

        var ltxCfg = ProcessingConfig()
        ltxCfg.upscaleEngine = .ltx
        ltxCfg.scaleFactor = 2
        ltxCfg.lora = lora
        let ltxOut = pipeline.buildOutputURL(for: sampleIn, mediaType: .video, config: ltxCfg)
        XCTAssertTrue(ltxOut.lastPathComponent.contains("_LTX_2x_LoRA."))

        // 5. Hardware-aware AutoRecommendationEngine pre-population for RelayVSR & LTX
        let meta = MediaMetadata(
            width: 1280, height: 720, fps: 24.0, durationSeconds: 20, frameCount: 480,
            bitrateBps: 4_000_000, codecName: "h264", audioStreamCount: 1, subtitleStreamCount: 0,
            audioChannels: 2, audioChannelLayout: "stereo", audioCodec: "aac", audioSampleRate: 48000
        )
        let report = QualityAnalysisReport(
            mediaType: .video, metadata: meta, contentType: .liveAction,
            animeConfidence: 0.05, liveActionConfidence: 0.90, cg3DConfidence: 0.05,
            overallScore: 70, qualityGrade: .b, sharpnessScore: 58, noiseScore: 18,
            blockinessScore: 15, bandingScore: 12, flatRegionRatio: 0.28, lineArtRatio: 0.08,
            duplicateFrameRatio: 0.01, cadence: .fullMotion, averageMotionScore: 20,
            detectedSceneCuts: 2, suggestedSceneThreshold: 0.25, diagnosticTags: [], summaryNotes: []
        )
        let hw8 = HardwareProfile(chipName: "Apple M2", architecture: "arm64", totalMemoryGB: 8, processorCount: 8, availableDiskGB: 80)
        let hw32 = HardwareProfile(chipName: "Apple M4 Max", architecture: "arm64", totalMemoryGB: 36, processorCount: 14, availableDiskGB: 500)
        let rec8 = AutoRecommendationEngine().recommend(for: report, hardware: hw8)
        let rec32 = AutoRecommendationEngine().recommend(for: report, hardware: hw32)
        XCTAssertEqual(rec8.recommendedConfig.relayVSR.memoryMode, .lowMemory8GB)
        XCTAssertEqual(rec8.recommendedConfig.relayVSR.relayStride, 20)
        XCTAssertEqual(rec8.recommendedConfig.ltx.modelVariant, .ltxVideo2BDistilled)
        XCTAssertEqual(rec8.recommendedConfig.ltx.tilePixels, 384)
        XCTAssertEqual(rec32.recommendedConfig.relayVSR.memoryMode, .highFidelity24GB)
        XCTAssertEqual(rec32.recommendedConfig.ltx.modelVariant, .ltx25Distilled22B)
    }

    func testAudioSRFxSoundLiveDSPAndMKVToolNixMuxer() async throws {
        // 1. AudioSR & FxSound EngineKind + Settings clamping & Codable
        XCTAssertEqual(EngineKind.audioSR.rawValue, "audiosr-mps")
        XCTAssertEqual(EngineKind.audioSR.downloadURL?.absoluteString, "https://github.com/haoheliu/versatile_audio_super_resolution/archive/refs/heads/main.zip")
        XCTAssertTrue(EngineManager.shared.status(for: .fxSound).isInstalled == EngineManager.shared.ffmpegAvailable())

        let sr = AudioSRSettings(enabled: true, modelVariant: .speech, ddimSteps: 200, guidanceScale: 9.0, chunkSeconds: 4.0)
        XCTAssertEqual(sr.ddimSteps, 100)
        XCTAssertEqual(sr.guidanceScale, 6.0, accuracy: 0.0001)
        XCTAssertEqual(sr.chunkSeconds, 5.12, accuracy: 0.001)
        let srDecoded = try JSONDecoder().decode(AudioSRSettings.self, from: JSONEncoder().encode(sr))
        XCTAssertEqual(srDecoded, sr)

        var fx = FxSoundSettings(enabled: true, preset: .movies)
        XCTAssertEqual(fx.eqBandsDB.count, 9)
        fx.applyPreset(.voice)
        XCTAssertEqual(fx.preset, .voice)
        XCTAssertGreaterThan(fx.clarity, 5.0)

        let dsp = FxSoundDSPEngine()
        let stereoGraph = try XCTUnwrap(dsp.buildFFmpegAudioFilterGraph(settings: fx, isMultichannel: false))
        XCTAssertTrue(stereoGraph.contains("crystalizer="))
        XCTAssertTrue(stereoGraph.contains("equalizer="))
        XCTAssertTrue(stereoGraph.contains("extrastereo="))
        XCTAssertTrue(stereoGraph.contains("acompressor="))
        XCTAssertTrue(stereoGraph.contains("alimiter="))

        // Multichannel (5.1 / 7.1) MUST omit stereo widener (`extrastereo`) to protect discrete surround localization
        let multiGraph = try XCTUnwrap(dsp.buildFFmpegAudioFilterGraph(settings: fx, isMultichannel: true))
        XCTAssertFalse(multiGraph.contains("extrastereo="))
        XCTAssertTrue(multiGraph.contains("alimiter="))

        // 2. Live FFmpeg execution test of FxSound macOS ARM DSP filtergraph on a real 1s stereo WAV!
        if let ffmpeg = FFprobeService.locateBinary("ffmpeg") {
            let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("omniscale_fxsound_test_\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tmpDir) }

            let srcWav = tmpDir.appendingPathComponent("in.wav")
            let dstFlac = tmpDir.appendingPathComponent("out_fx.flac")
            let gen = try await ProcessRunner.run(
                executableURL: ffmpeg,
                arguments: ["-y", "-v", "error", "-f", "lavfi", "-i", "sine=frequency=440:duration=1.0", "-ac", "2", "-ar", "44100", srcWav.path]
            )
            XCTAssertEqual(gen.exitCode, 0)

            let fullFx = FxSoundSettings(enabled: true, preset: .movies)
            let produced = try await dsp.processAudio(
                inputURL: srcWav,
                outputURL: dstFlac,
                settings: fullFx,
                isMultichannel: false,
                ffmpegURL: ffmpeg
            )
            XCTAssertTrue(FileManager.default.fileExists(atPath: produced.path))
            let attrs = try FileManager.default.attributesOfItem(atPath: produced.path)
            XCTAssertGreaterThan((attrs[.size] as? Int ?? 0), 1000)
        }

        // 3. MKVToolNix argument builder & ordering verification
        let mkvCfg = MKVToolNixSettings(
            preferMKVToolNixMuxer: true,
            customTitle: "Doraemon Remastered 4K",
            preserveChapters: true,
            preserveAttachments: true,
            writeTrackStatisticsTags: true,
            defaultAudioLanguageOverride: "yue"
        )
        let mkvArgs = MKVToolNixMuxer.buildMKVMergeArguments(
            videoInputURL: URL(fileURLWithPath: "/tmp/vid.mkv"),
            originalMediaURL: URL(fileURLWithPath: "/tmp/orig.mkv"),
            additionalAudioTracks: [
                MKVToolNixMuxer.AdditionalAudioTrack(
                    fileURL: URL(fileURLWithPath: "/tmp/surround.flac"),
                    language: "yue",
                    trackName: "粵語 · AudioSR 48kHz + 7.1 + FxSound",
                    isDefault: true
                )
            ],
            outputMKVURL: URL(fileURLWithPath: "/tmp/final.mkv"),
            settings: mkvCfg,
            keepOriginalAudio: true,
            keepOriginalSubtitles: true
        )
        XCTAssertEqual(mkvArgs.prefix(4), ["-o", "/tmp/final.mkv", "--title", "Doraemon Remastered 4K"])
        XCTAssertTrue(mkvArgs.contains("--language"))
        XCTAssertTrue(mkvArgs.contains("0:yue"))
        XCTAssertTrue(mkvArgs.contains("--default-track-flag"))
        XCTAssertTrue(mkvArgs.contains("0:yes"))
        // Per-file flags right before originalMediaURL MUST NOT strip chapters or attachments when preserveChapters/preserveAttachments are true
        let surrIdx = try XCTUnwrap(mkvArgs.firstIndex(of: "/tmp/surround.flac"))
        let origIdx = try XCTUnwrap(mkvArgs.firstIndex(of: "/tmp/orig.mkv"))
        let origFlags = Array(mkvArgs[(surrIdx + 1)..<origIdx])
        XCTAssertTrue(origFlags.contains("--no-video"))
        XCTAssertFalse(origFlags.contains("--no-chapters"))
        XCTAssertFalse(origFlags.contains("--no-attachments"))

        // 4. Output filename suffixes for AudioSR & FxSound
        let pipeline = ProcessingPipeline()
        var cfg = ProcessingConfig()
        cfg.audioSR.enabled = true
        cfg.fxSound.enabled = true
        cfg.surround.enabled = false
        let outURL = pipeline.buildOutputURL(for: URL(fileURLWithPath: "/tmp/drama_ep01.mkv"), mediaType: .video, config: cfg)
        XCTAssertTrue(outURL.lastPathComponent.contains("_AudioSR48k_"))
        XCTAssertTrue(outURL.lastPathComponent.contains("_FxSound."))
    }
}
