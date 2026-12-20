import Foundation

public struct MediaQualityAnalyzer: Sendable {
    private let ffprobe: FFprobeService
    private let audioInspector: AudioQualityInspector

    public init(ffprobe: FFprobeService = FFprobeService()) {
        self.ffprobe = ffprobe
        self.audioInspector = AudioQualityInspector(ffprobe: ffprobe)
    }

    public func analyze(
        url: URL,
        onProgress: (@Sendable (String) -> Void)? = nil
    ) async throws -> QualityAnalysisReport {
        let mediaType = MediaType.detect(from: url)
        onProgress?("正在讀取媒體串流與編碼資訊...")
        let metadata = try await ffprobe.probeMetadata(for: url)

        var audioInputTracks: [AudioQualityReport] = []
        var audioInputQC: AudioQualityReport? = nil
        if metadata.audioStreamCount > 0 {
            onProgress?(metadata.audioStreamCount > 1
                ? "正在並行執行 \(metadata.audioStreamCount) 條音訊軌的 EBU R128 DSP 質量檢測..."
                : "正在執行輸入音訊 DSP 質量檢測 (LUFS / True Peak / 動態範圍)...")
            audioInputTracks = await audioInspector.inspectAllInputAudioTracks(url: url, metadata: metadata)
            audioInputQC = audioInputTracks.first
        }

        if mediaType == .audio {
            let overall = audioInputQC?.score ?? 80.0
            let grade = audioInputQC?.grade ?? (overall >= 85 ? .s : (overall >= 70 ? .a : .b))
            var tags = ["純音訊", metadata.audioLayoutLabel, "\(metadata.audioSampleRate / 1000)kHz", metadata.audioCodec.uppercased()]
            var notes: [String] = []
            if let aqc = audioInputQC {
                notes.append(aqc.summary)
            }
            if metadata.isStereoAudio {
                tags.append("支援 AI 2.0→5.1/7.1 升混")
                notes.append("偵測到立體聲（\(metadata.audioLayoutLabel)）音訊，推薦使用 2TO5.1/2TO7.1（BS-RoFormer 音樂六軌分離 + 參考級去相關混音）升級為 5.1 / 7.1 無損 48kHz FLAC 環繞聲。")
            } else {
                notes.append("此音訊已為多聲道（\(metadata.audioLayoutLabel)），可視需求自訂轉碼或重新混音。")
            }
            return QualityAnalysisReport(
                mediaType: .audio,
                metadata: metadata,
                contentType: .audioTrack,
                animeConfidence: 0,
                liveActionConfidence: 0,
                cg3DConfidence: 0,
                overallScore: overall,
                qualityGrade: grade,
                sharpnessScore: overall,
                noiseScore: max(0, 100 - overall) * 0.3,
                blockinessScore: 0,
                bandingScore: 0,
                flatRegionRatio: 0,
                lineArtRatio: 0,
                duplicateFrameRatio: 0,
                cadence: .staticImage,
                averageMotionScore: 0,
                detectedSceneCuts: 0,
                suggestedSceneThreshold: 0.24,
                audioInputQuality: audioInputQC,
                audioInputTracks: audioInputTracks,
                diagnosticTags: tags,
                summaryNotes: notes
            )
        }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("omniscale_analyze_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        var spatialSamples: [FrameSpatialMetrics] = []
        var duplicateRatio: Double = 0
        var trueZeroDuplicateRatio: Double = 0
        var avgMotion: Double = 0
        var detectedCuts = 0

        if mediaType == .image {
            onProgress?("正在執行空間頻域與紋理特徵分析...")
            if let img = FrameMetricsEngine.loadCGImage(from: url) {
                spatialSamples.append(FrameMetricsEngine.analyzeSpatialMetrics(image: img))
            }
        } else {
            // 1. Sample 8 evenly spaced frames across video/GIF for spatial & content analysis
            onProgress?("正在抽樣關鍵幀並分析畫質劣化指標...")
            let spatialDir = tempDir.appendingPathComponent("spatial")
            try FileManager.default.createDirectory(at: spatialDir, withIntermediateDirectories: true)
            let extractedSpatial = try await extractSpatialSamples(url: url, metadata: metadata, to: spatialDir)

            for frameURL in extractedSpatial {
                if let img = FrameMetricsEngine.loadCGImage(from: frameURL) {
                    spatialSamples.append(FrameMetricsEngine.analyzeSpatialMetrics(image: img))
                }
            }

            // 2. Sample a continuous 36-frame burst for SVFI cadence (duplicate frames) & motion analysis
            onProgress?("正在檢測動態幀律、動漫重複幀比例與轉場特徵...")
            let burstDir = tempDir.appendingPathComponent("burst")
            try FileManager.default.createDirectory(at: burstDir, withIntermediateDirectories: true)
            let burstFrames = try await extractContinuousBurst(url: url, metadata: metadata, to: burstDir)

            if burstFrames.count >= 4 {
                let signatures = burstFrames.compactMap { FrameMetricsEngine.buildFrameSignature(from: $0) }
                if signatures.count >= 4 {
                    var dupPairs = 0
                    var trueZeroDupPairs = 0
                    var motionDiffSum: Double = 0
                    var validPairs = 0
                    for i in 1..<signatures.count {
                        let pDiff = FrameMetricsEngine.normalizedPixelDiff(signatures[i - 1], signatures[i])
                        let cutScore = FrameMetricsEngine.sceneCutScore(signatures[i - 1], signatures[i])
                        if cutScore > 0.28 {
                            detectedCuts += 1
                        } else {
                            validPairs += 1
                            motionDiffSum += pDiff
                            if pDiff < 0.0085 {
                                dupPairs += 1
                            }
                            // True anime cel-hold duplicate (identical exposure, unlike tripod live-action camera noise!)
                            if pDiff < 0.0024 {
                                trueZeroDupPairs += 1
                            }
                        }
                    }
                    if validPairs > 0 {
                        duplicateRatio = Double(dupPairs) / Double(validPairs)
                        trueZeroDuplicateRatio = Double(trueZeroDupPairs) / Double(validPairs)
                        avgMotion = min(100.0, (motionDiffSum / Double(validPairs)) * 950.0)
                    }
                }
            }
        }

        // Aggregate spatial metrics
        let avgFlat = mean(spatialSamples.map(\.flatRegionRatio), fallback: 0.35)
        let avgLineArt = mean(spatialSamples.map(\.lineArtRatio), fallback: 0.15)
        let avgColorQuant = mean(spatialSamples.map(\.colorQuantizationScore), fallback: 0.35)
        let avgSat = mean(spatialSamples.map(\.saturationVividness), fallback: 0.35)
        let avgNoise = mean(spatialSamples.map(\.noiseScore), fallback: 15.0)
        let measuredBlockiness = mean(spatialSamples.map(\.blockinessScore), fallback: 12.0)
        let avgSharpness = mean(spatialSamples.map(\.sharpnessScore), fallback: 55.0)
        let avgCelCrispness = mean(spatialSamples.map(\.celLineCrispness), fallback: avgSharpness)
        let avgBanding = mean(spatialSamples.map(\.bandingScore), fallback: 15.0)
        let avgPhotoSkin = mean(spatialSamples.map(\.photographicSkinRatio), fallback: 0.0)
        let humanFaceFrameRatio: Double = spatialSamples.isEmpty
            ? 0.0
            : Double(spatialSamples.filter(\.humanFaceDetected).count) / Double(spatialSamples.count)

        // Content Type Classification FIRST (so BPPF compression & sharpness scoring respect 2D Anime vs Live-Action!)
        let classification = Self.classifyContent(
            mediaType: mediaType,
            avgFlat: avgFlat,
            avgLineArt: avgLineArt,
            avgColorQuant: avgColorQuant,
            avgSat: avgSat,
            avgNoise: avgNoise,
            avgSharpness: avgSharpness,
            avgPhotoSkin: avgPhotoSkin,
            humanFaceFrameRatio: humanFaceFrameRatio,
            trueZeroDuplicateRatio: trueZeroDuplicateRatio,
            fps: metadata.fps
        )
        let contentType = classification.contentType
        let animeConf = classification.animeConfidence
        let cgConf = classification.cg3DConfidence
        let liveConf = classification.liveActionConfidence

        let bppf = metadata.bitsPerPixelPerFrame
        let scoreResult = Self.computeSourceQualityScore(
            mediaType: mediaType,
            metadata: metadata,
            contentType: contentType,
            avgSharpness: avgSharpness,
            avgCelCrispness: avgCelCrispness,
            avgNoise: avgNoise,
            measuredBlockiness: measuredBlockiness,
            avgBanding: avgBanding
        )
        let avgBlockiness = scoreResult.effectiveBlockiness
        let overall = scoreResult.overallScore
        let grade = scoreResult.qualityGrade

        // Animation cadence classification (only trigger anime duplicate cadence on true cel-holds, never tripod live-action!)
        let cadence: AnimationCadence
        if mediaType == .image {
            cadence = .staticImage
        } else if metadata.fps >= 48.0 {
            cadence = .highFPS
        } else if contentType == .anime2D && trueZeroDuplicateRatio >= 0.45 {
            cadence = .animeThrees
        } else if (contentType == .anime2D || contentType == .cg3D) && trueZeroDuplicateRatio >= 0.22 {
            cadence = .animeTwos
        } else {
            cadence = .fullMotion
        }

        // Suggested SVFI scene cut threshold
        let suggestedSceneThreshold: Double
        if contentType == .anime2D {
            suggestedSceneThreshold = avgMotion > 45 ? 0.26 : 0.22
        } else {
            suggestedSceneThreshold = avgMotion > 45 ? 0.28 : 0.24
        }

        // Build Diagnostic Tags & Notes
        var tags: [String] = [contentType.displayName, metadata.resolutionLabel]
        var notes: [String] = []

        if mediaType == .video {
            tags.append(String(format: "%.2f fps", metadata.fps))
            if metadata.isVFR {
                tags.append("VFR 可變幀率")
                notes.append("偵測到可變幀率 (VFR)，處理管線將自動正規化時間軸以防止音畫不同步。")
            }
            if metadata.isInterlaced {
                tags.append("隔行掃描")
                notes.append("偵測到隔行掃描 (Interlaced)，必須先進行 bwdif 反交錯再超分或補幀。")
            }
            if metadata.bitDepth >= 10 {
                tags.append("10-bit 色深")
            }
            if metadata.isHDR {
                tags.append("HDR 廣色域")
                notes.append("偵測到 HDR 片源，建議保持 10-bit HEVC 編碼輸出。")
            }
            if bppf > 0 && bppf < 0.08 {
                tags.append("低碼率壓縮")
                notes.append(String(format: "片源壓縮密度偏低 (BPPF=%.3f，%.2f Mbps)，建議開啟中高度降噪以消除塊效應。", bppf, Double(metadata.bitrateBps) / 1_000_000.0))
            }
            if cadence.needsDedup {
                tags.append(cadence.rawValue)
                notes.append(String(format: "偵測到約 %.0f%% 重複幀（典型動漫一拍二/一拍三），強烈建議啟用 SVFI 抽幀去重以消除補幀頓挫。", duplicateRatio * 100))
            }
        }

        if avgBlockiness >= 45 {
            tags.append("明顯壓縮塊效應")
            notes.append(String(format: "8×8 DCT 區塊效應評分 %.0f/100，建議使用具去壓縮能力的 Real-CUGAN denoise2x/3x 或 Waifu2x CUnet。", avgBlockiness))
        }
        if avgNoise >= 40 {
            tags.append("中高噪點/顆粒")
            notes.append(String(format: "畫面噪點評分 %.0f/100，需適度降噪避免放大後顆粒惡化。", avgNoise))
        }
        if avgSharpness < 35 {
            tags.append("畫面偏模糊")
            notes.append("原始邊緣銳度偏低，建議選擇具細節重建能力的超分模型。")
        }
        if avgBanding >= 35 {
            tags.append("色彩斷層 (Banding)")
            notes.append("暗部/漸層區域出現 8-bit 色彩斷層，建議輸出 10-bit HEVC 以改善平順度。")
        }

        if notes.isEmpty {
            notes.append("片源畫面乾淨、線條與紋理完整，適合採用保守或無降噪的高保真模型。")
        }

        return QualityAnalysisReport(
            mediaType: mediaType,
            metadata: metadata,
            contentType: contentType,
            animeConfidence: animeConf,
            liveActionConfidence: liveConf,
            cg3DConfidence: cgConf,
            overallScore: overall,
            qualityGrade: grade,
            sharpnessScore: avgSharpness,
            noiseScore: avgNoise,
            blockinessScore: avgBlockiness,
            bandingScore: avgBanding,
            flatRegionRatio: avgFlat,
            lineArtRatio: avgLineArt,
            duplicateFrameRatio: duplicateRatio,
            cadence: cadence,
            averageMotionScore: avgMotion,
            detectedSceneCuts: detectedCuts,
            suggestedSceneThreshold: suggestedSceneThreshold,
            audioInputQuality: audioInputQC,
            audioInputTracks: audioInputTracks,
            diagnosticTags: tags,
            summaryNotes: notes
        )
    }

    /// Pure, unit-testable content-aware & codec-aware source quality scorer (aligned with 8-tier S..C scale).
    /// Accounts for HEVC/AV1 coding efficiency and 2D anime cel-line crispness so clean 1080p/4K HEVC anime
    /// isn't falsely crushed by raw H.264 BPPF thresholds or flat-cel global Laplacian dilution!
    public static func computeSourceQualityScore(
        mediaType: MediaType,
        metadata: MediaMetadata,
        contentType: ContentType,
        avgSharpness: Double,
        avgCelCrispness: Double,
        avgNoise: Double,
        measuredBlockiness: Double,
        avgBanding: Double
    ) -> (overallScore: Double, qualityGrade: QualityGrade, effectiveBlockiness: Double) {
        let lowerCodec = metadata.codecName.lowercased()
        let codecEfficiency: Double
        if lowerCodec.contains("av1") || lowerCodec == "av01" {
            codecEfficiency = 2.30
        } else if lowerCodec.contains("hevc") || lowerCodec.contains("265") || lowerCodec.contains("vp9") {
            codecEfficiency = 1.85
        } else if lowerCodec.contains("prores") || lowerCodec.contains("dnx") || lowerCodec.contains("ffv1") {
            codecEfficiency = 3.00
        } else {
            codecEfficiency = 1.00
        }

        let isAnime = (contentType == .anime2D || contentType == .illustration)
        let contentCompressionFactor: Double = isAnime ? 1.55 : 1.00

        var effectiveBlockiness = measuredBlockiness
        let rawBPPF = metadata.bitsPerPixelPerFrame
        if mediaType == .video && rawBPPF > 0 {
            let effectiveBPPF = rawBPPF * codecEfficiency * contentCompressionFactor
            // Only apply BPPF floor when effective coding density is genuinely starved for that codec + content type
            if effectiveBPPF < 0.035 {
                effectiveBlockiness = max(effectiveBlockiness, 58.0)
            } else if effectiveBPPF < 0.065 {
                effectiveBlockiness = max(effectiveBlockiness, 32.0)
            } else if effectiveBPPF < 0.095 {
                effectiveBlockiness = max(effectiveBlockiness, 18.0)
            }
        }

        // For 2D anime, 70%+ flat cel areas naturally dilute whole-frame Laplacian variance -> use ink-line crispness!
        let effectiveSharpness = isAnime
            ? max(avgSharpness, avgCelCrispness * 0.85 + avgSharpness * 0.15)
            : avgSharpness

        let resBonus: Double
        let resCeiling: Double
        let effectiveMasterMbps = (Double(metadata.bitrateBps) / 1_000_000.0) * codecEfficiency
        if metadata.height >= 2160 {
            resBonus = 18
            resCeiling = 100.0
        } else if metadata.height >= 1080 {
            let isHighQualityMaster = (metadata.bitDepth >= 10 || effectiveMasterMbps >= 14.0 || mediaType == .image)
            resBonus = isHighQualityMaster ? 14 : 10
            resCeiling = isHighQualityMaster ? 95.0 : 90.0
        } else if metadata.height >= 720 {
            resBonus = 2
            resCeiling = 80.0
        } else {
            resBonus = -12
            resCeiling = 69.0
        }

        let rawOverall = 68.5 +
            resBonus +
            (effectiveSharpness - 50.0) * 0.35 -
            avgNoise * 0.34 -
            effectiveBlockiness * 0.38 -
            avgBanding * 0.16 -
            (metadata.isInterlaced ? 15.0 : 0.0)
        let overall = min(resCeiling, min(100.0, max(5.0, rawOverall)))

        let grade: QualityGrade
        switch overall {
        case 92...: grade = .s
        case 76..<92: grade = .a
        case 55..<76: grade = .b
        case 42..<55: grade = .c
        default: grade = .d
        }
        return (overall, grade, effectiveBlockiness)
    }

    /// Pure, unit-testable content classifier combining Apple Vision real human face ratio,
    /// natural YCbCr photographic skin micro-gradients, 6-bit cel-quantization, dark ink outlines,
    /// and true near-zero anime cel-hold duplicate cadence.
    public static func classifyContent(
        mediaType: MediaType,
        avgFlat: Double,
        avgLineArt: Double,
        avgColorQuant: Double,
        avgSat: Double,
        avgNoise: Double,
        avgSharpness: Double,
        avgPhotoSkin: Double,
        humanFaceFrameRatio: Double,
        trueZeroDuplicateRatio: Double,
        fps: Double
    ) -> (contentType: ContentType, animeConfidence: Double, liveActionConfidence: Double, cg3DConfidence: Double) {
        // Real 2D cel/digital anime combines flat cel regions, ink outlines, vivid palette, and/or cel-hold cadence.
        // Live-action TV dramas have continuous photographic shading, lower saturation, near-zero true duplicates, and photographic faces.
        let animeCadenceBoost: Double = trueZeroDuplicateRatio >= 0.28 ? 0.34 : (trueZeroDuplicateRatio >= 0.16 ? 0.22 : 0.0)
        let isLikelyAnimePalette = (avgSat >= 0.38 || trueZeroDuplicateRatio >= 0.16 || avgLineArt >= 0.20)
        let skinPenaltyForAnime = isLikelyAnimePalette ? min(0.25, avgPhotoSkin) * 0.25 : min(0.35, avgPhotoSkin) * 0.78

        var rawAnime =
            avgColorQuant * 0.46 +
            avgLineArt * 0.62 +
            avgFlat * 0.26 +
            animeCadenceBoost +
            (avgSat > 0.38 ? 0.14 : 0.0) -
            (isLikelyAnimePalette ? humanFaceFrameRatio * 0.25 : humanFaceFrameRatio * 0.55) -
            skinPenaltyForAnime

        // Only penalize anime when BOTH ink outlines AND cel-flat quantization are genuinely absent AND no anime cadence/saturation
        if avgLineArt < 0.11 && avgColorQuant < 0.44 && trueZeroDuplicateRatio < 0.12 && avgSat < 0.36 {
            rawAnime -= 0.24
        }
        rawAnime = min(1.0, max(0.01, rawAnime))

        let rawCG = min(1.0, max(0.01,
            (1.0 - abs(avgFlat - 0.36) * 1.8) * 0.24 +
            (avgSharpness / 100.0) * 0.24 +
            avgSat * 0.26 +
            (fps >= 48 ? 0.20 : 0.0) -
            avgLineArt * 0.30 -
            humanFaceFrameRatio * 0.32 -
            (trueZeroDuplicateRatio >= 0.18 ? 0.20 : 0.0)
        ))

        let rawLive = min(1.0, max(0.01,
            (1.0 - avgColorQuant) * 0.46 +
            (1.0 - avgFlat) * 0.28 +
            humanFaceFrameRatio * 0.62 +
            (isLikelyAnimePalette ? min(0.25, avgPhotoSkin) * 0.35 : min(0.35, avgPhotoSkin) * 1.10) +
            (avgNoise > 12 && !isLikelyAnimePalette ? 0.10 : 0.0) -
            max(0.0, avgLineArt - 0.14) * 0.72 -
            (trueZeroDuplicateRatio >= 0.20 ? 0.28 : 0.0) -
            (avgSat > 0.44 ? 0.14 : 0.0)
        ))

        let normSum = max(0.001, rawAnime + rawCG + rawLive)
        let animeConf = rawAnime / normSum
        let cgConf = rawCG / normSum
        let liveConf = rawLive / normSum

        let contentType: ContentType
        if trueZeroDuplicateRatio >= 0.24 && (avgFlat >= 0.48 || avgColorQuant >= 0.38 || avgLineArt >= 0.14) {
            // Definitive 2D anime cel-hold cadence (on 2s/3s) -> NEVER misclassify as Live-Action!
            contentType = (mediaType == .image) ? .illustration : .anime2D
        } else if humanFaceFrameRatio >= 0.25 && avgLineArt < 0.18 && avgColorQuant < 0.52 && trueZeroDuplicateRatio < 0.12 && avgSat < 0.42 {
            // Definitive photographic human faces without anime ink/cadence/vividness -> Live-Action TV Drama / Movie!
            contentType = .liveAction
        } else if animeConf >= liveConf && animeConf >= cgConf {
            contentType = (mediaType == .image) ? .illustration : .anime2D
        } else if cgConf > liveConf && cgConf >= 0.42 {
            contentType = .cg3D
        } else {
            contentType = .liveAction
        }

        return (contentType, animeConf, liveConf, cgConf)
    }

    private func extractSpatialSamples(url: URL, metadata: MediaMetadata, to dir: URL) async throws -> [URL] {
        guard let ffmpeg = ffprobe.ffmpegURL else { return [] }
        let duration = metadata.durationSeconds
        let sampleCount = min(8, max(2, metadata.frameCount))

        if duration > 2.5 {
            // Fast seek extraction at 8 percentages (avoiding black intro/outro)
            var urls: [URL] = []
            for i in 0..<sampleCount {
                let frac = 0.10 + (0.80 * Double(i) / Double(max(1, sampleCount - 1)))
                let ts = duration * frac
                let outFile = dir.appendingPathComponent(String(format: "sample_%02d.png", i))
                let res = try? await ProcessRunner.run(
                    executableURL: ffmpeg,
                    arguments: [
                        "-y",
                        "-ss", String(format: "%.3f", ts),
                        "-i", url.path,
                        "-frames:v", "1",
                        "-an", "-sn",
                        outFile.path
                    ]
                )
                if res?.exitCode == 0, FileManager.default.fileExists(atPath: outFile.path) {
                    urls.append(outFile)
                }
            }
            return urls
        } else {
            // Short clip or GIF: extract up to 8 frames directly
            let pattern = dir.appendingPathComponent("sample_%02d.png").path
            _ = try? await ProcessRunner.run(
                executableURL: ffmpeg,
                arguments: [
                    "-y",
                    "-i", url.path,
                    "-frames:v", "\(sampleCount)",
                    "-an", "-sn",
                    pattern
                ]
            )
            return listPNGs(in: dir)
        }
    }

    private func extractContinuousBurst(url: URL, metadata: MediaMetadata, to dir: URL) async throws -> [URL] {
        guard let ffmpeg = ffprobe.ffmpegURL else { return [] }
        let startSec = metadata.durationSeconds > 6.0 ? metadata.durationSeconds * 0.30 : 0.0
        let pattern = dir.appendingPathComponent("burst_%03d.png").path
        var args = ["-y"]
        if startSec > 0.2 {
            args += ["-ss", String(format: "%.2f", startSec)]
        }
        args += [
            "-i", url.path,
            "-frames:v", "36",
            "-vf", "scale=160:90:flags=fast_bilinear",
            "-an", "-sn",
            pattern
        ]
        _ = try? await ProcessRunner.run(executableURL: ffmpeg, arguments: args)
        return listPNGs(in: dir)
    }

    private func listPNGs(in dir: URL) -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return items.filter { $0.pathExtension.lowercased() == "png" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func mean(_ values: [Double], fallback: Double) -> Double {
        guard !values.isEmpty else { return fallback }
        return values.reduce(0, +) / Double(values.count)
    }
}
